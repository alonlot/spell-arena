class_name Nav
extends Node
## Pathfinding for every walking AI (knights, wizards, monsters, summoned allies).
##
## The valley and each dungeon get a navigation mesh (Recast, through NavigationServer3D) baked from
## the same static colliders the bodies collide with: the terrain height map (deep water left out, so
## the bridge is the way over the river), the boxes and cylinders of the castle, village, bridge,
## trees and rocks, and the trimesh shell of a dungeon. The shapes are read on the main thread (a few
## ms); the triangles are built and baked on a worker thread, so the game starts as fast as before.
## Until a mesh is ready, follow() answers Vector3.INF and the AI keeps its old direct steering.
##
## The valley is baked in 32 m chunks (one region each, edges meeting exactly), so a query searches
## only the chunks around its two ends (a few hundred µs); when that finds no full way it asks the
## whole valley once. A dungeon is one region, with its room traps marked to walk around.
##
## Agents ask for paths through follow(): queries are spread over frames (a budget per frame, a
## re-path when the goal moves, every second or so while chasing, when the agent strays from its
## path or gets stuck), corners are rounded, nearby walkers push apart (separation), and a stuck
## walker re-paths, jumps (if it can) and side-steps; after a few side steps it feels its way with
## the old steering for a moment. Walls raised by spells are not in the mesh: the walker goes
## around their nearer end. Only the host runs AI in a network game, so only the host asks for
## paths; clients never bake a dungeon. Flyers (bats, wraiths) do not use it.

## Recast settings (meters). One mesh for every walker: radius 0.5 fits knights and most monsters;
## the big ones slide along the walls with move_and_slide and their stuck recovery.
const CELL := 0.25
const CELL_H := 0.125
const AGENT_R := 0.5
## Dungeons keep walkers further from the walls (corridors are 3.2 m wide): bodies pressed into the
## seam of a wall and the floor of the trimesh shell can slip through it.
const DUNGEON_R := 0.75
const AGENT_H := 1.625
const CLIMB := 0.5
const SLOPE := 46.0
## The valley is baked in square chunks (one region each); BORDER: the overlap baked around a chunk.
const CHUNK := 32.0
const BORDER := 1.0
## Path queries per physics frame at most, and their time budget (µs) per frame.
const MAX_Q := 6
const MAX_US := 2500
## Deep water (where actors swim) is not walkable: terrain triangles with a corner below this.
const DEEP := TD.WATER_Y - 0.5

## One walker's path and its follow state (Enemy.route).
class Route:
	extends RefCounted
	var pts := PackedVector3Array()
	var i := 0
	var goal := Vector3.INF
	var map := RID()
	var t_query := -100.0
	var next_t := 0.0
	var stuck := 0.0
	var side_t := 0.0
	var side := Vector3.ZERO
	var partial := false
	var last_ok := -100.0      # game time the route last moved its walker along
	var wide_until := -1.0     # search the whole valley until then (a chunked search found no full way)
	var side_steps := 0        # side steps lately (something not in the mesh blocks the way: a spell's wall)
	var steer_until := -1.0    # until then the walker steers the old way around what blocks it
	var detour: Array = []     # points around a spell's wall (not in the mesh), walked before the path
	var detour_t := 0.0

	func clear() -> void:
		pts = PackedVector3Array()
		i = 0
		goal = Vector3.INF

	## Is this walker making its way along a path (for the old "lost, teleport" rules)?
	func progressing(now: float) -> bool:
		return not pts.is_empty() and now - last_ok < 1.5


var valley_map := RID()
var dungeon_map := RID()
var _valley_regions: Array = []
var _valley_meshes: Array = []
var _chunk_of := {}              # Vector2i chunk -> region RID (valley)
var _params := NavigationPathQueryParameters3D.new()
var _result := NavigationPathQueryResult3D.new()
var _dungeon_regions: Array = []
var _valley_ok := false
var _dungeon_ok := false
var _valley_iter := -1
var _dungeon_iter := -1
var _dungeon_gen := 0
var _dungeon_probe := Vector3.ZERO
var _thread: Thread
var _dthread: Thread
var off := false
## Stats (path_test.gd and the log).
var queries := 0
var query_us := 0
var query_max_us := 0
var skipped := 0
var wide_queries := 0
var steer_fallbacks := 0
var follow_us := 0             # main-thread time in follow() and the separation, all told
var frames := 0
var bake_ms := {}
var _budget := MAX_Q
var _budget_us := MAX_US


func _ready() -> void:
	off = bool(ProjectSettings.get_setting("game/nav_off", false))
	# chunk borders can leave a few overlapping edges; the map still links them by edge connections
	ProjectSettings.set_setting("navigation/3d/warnings/navmesh_edge_merge_errors", false)
	valley_map = _new_map()
	dungeon_map = _new_map()


func _new_map() -> RID:
	var m := NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(m, CELL)
	NavigationServer3D.map_set_cell_height(m, CELL_H)
	NavigationServer3D.map_set_edge_connection_margin(m, 0.5)
	NavigationServer3D.map_set_use_edge_connections(m, true)
	NavigationServer3D.map_set_merge_rasterizer_cell_scale(m, 0.1)
	NavigationServer3D.map_set_use_async_iterations(m, true)
	NavigationServer3D.map_set_active(m, true)
	return m


func _exit_tree() -> void:
	for t in [_thread, _dthread]:
		if t and t.is_started():
			t.wait_to_finish()
	for r in _valley_regions + _dungeon_regions + [valley_map, dungeon_map]:
		if (r as RID).is_valid():
			NavigationServer3D.free_rid(r)


func valley_ready() -> bool:
	return _valley_ok


## Is there a mesh for the place p (the valley or the dungeon it is in)?
func ready_at(p: Vector3) -> bool:
	return _dungeon_ok if Dungeon.in_zone(p) else _valley_ok


func _map_at(p: Vector3) -> RID:
	if Dungeon.in_zone(p):
		return dungeon_map if _dungeon_ok else RID()
	return valley_map if _valley_ok else RID()


func _settings(aabb: AABB, radius := AGENT_R) -> NavigationMesh:
	var nm := NavigationMesh.new()
	nm.cell_size = CELL
	nm.cell_height = CELL_H
	nm.agent_radius = radius
	nm.agent_height = AGENT_H
	nm.agent_max_climb = CLIMB
	nm.agent_max_slope = SLOPE
	nm.region_min_size = 6.0
	nm.region_merge_size = 20.0
	nm.edge_max_error = 1.0
	nm.detail_sample_distance = 4.0
	nm.detail_sample_max_error = 0.5
	nm.filter_baking_aabb = aabb
	nm.filter_low_hanging_obstacles = true
	nm.filter_ledge_spans = true
	nm.filter_walkable_low_height_spans = true
	return nm


# ================================================================ baking
## The valley: called once by Game.setup after the world, structures and foliage are built.
func build_valley(world_root: Node) -> void:
	if off:
		return
	var t0 := Time.get_ticks_usec()
	var shapes := _collect(world_root, true)
	var lim := TD.PLAY_HALF + 3.0
	var aabb := AABB(Vector3(-lim, -8.0, -lim), Vector3(lim * 2.0, 70.0, lim * 2.0))
	bake_ms["valley_collect"] = (Time.get_ticks_usec() - t0) / 1000.0
	_thread = Thread.new()
	_thread.start(_bake_job.bind(shapes, aabb, true, 0, CHUNK), Thread.PRIORITY_LOW)


## A dungeon: called by Dungeon._build with its root node (the host only). avoid: places walkers go
## around when there is room (trap plates and rock falls in rooms): [{p: Vector3, r: half size}].
func bake_dungeon(droot: Node, avoid: Array = []) -> void:
	clear_dungeon()
	if off or droot == null or Game.I.mp.puppet():
		return
	var t0 := Time.get_ticks_usec()
	var shapes := _collect(droot, false)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for s in shapes:
		var o: Vector3 = (s.xf as Transform3D).origin
		if s.kind == "faces":
			var f: PackedVector3Array = s.faces
			for v in f:
				lo = lo.min(v)
				hi = hi.max(v)
		else:
			lo = lo.min(o)
			hi = hi.max(o)
	if shapes.is_empty():
		return
	var aabb := AABB(lo - Vector3(2, 2, 2), hi - lo + Vector3(4, 4, 4))
	_dungeon_probe = aabb.get_center()
	bake_ms["dungeon_collect"] = (Time.get_ticks_usec() - t0) / 1000.0
	if _dthread and _dthread.is_started():
		_dthread.wait_to_finish()
	_dthread = Thread.new()
	for a in avoid:
		shapes.append({kind = "avoid", p = a.p, r = a.r})
	_dthread.start(_bake_job.bind(shapes, aabb, false, _dungeon_gen, 0.0), Thread.PRIORITY_LOW)


## The dungeon is gone (or rebuilt): drop its mesh; a bake still running for it is thrown away.
func clear_dungeon() -> void:
	_dungeon_gen += 1
	_dungeon_ok = false
	for rg in _dungeon_regions:
		NavigationServer3D.free_rid(rg)
	_dungeon_regions.clear()
	_dungeon_iter = -1


## Static colliders under root (layer 1) as plain data for the worker thread.
func _collect(root_node: Node, valley: bool) -> Array:
	var out: Array = []
	for n in root_node.find_children("*", "CollisionShape3D", true, false):
		var cs := n as CollisionShape3D
		if cs.disabled or cs.shape == null:
			continue
		var body := cs.get_parent() as StaticBody3D
		if body == null or (body.collision_layer & 1) == 0:
			continue
		var xf := cs.global_transform
		var sh := cs.shape
		if sh is HeightMapShape3D:
			if valley:
				out.append({kind = "terrain", xf = xf})
		elif sh is BoxShape3D:
			out.append({kind = "box", xf = xf, size = (sh as BoxShape3D).size})
		elif sh is CylinderShape3D:
			out.append({kind = "cyl", xf = xf, r = (sh as CylinderShape3D).radius, h = (sh as CylinderShape3D).height})
		elif sh is CapsuleShape3D:
			out.append({kind = "cyl", xf = xf, r = (sh as CapsuleShape3D).radius, h = (sh as CapsuleShape3D).height})
		elif sh is SphereShape3D:
			var r := (sh as SphereShape3D).radius
			out.append({kind = "box", xf = xf, size = Vector3(r, r, r) * 1.6})
		elif sh is ConcavePolygonShape3D:
			var f := (sh as ConcavePolygonShape3D).get_faces()
			if not xf.is_equal_approx(Transform3D.IDENTITY):
				f = xf * f
			out.append({kind = "faces", xf = Transform3D.IDENTITY, faces = f})
		elif sh is ConvexPolygonShape3D:
			# rare: its bounding box stands in
			var pts := (sh as ConvexPolygonShape3D).points
			if pts.size() > 0:
				var bb := AABB(pts[0], Vector3.ZERO)
				for p in pts:
					bb = bb.expand(p)
				out.append({kind = "box", xf = xf * Transform3D(Basis(), bb.get_center()), size = bb.size})
	return out


## Worker thread: triangles from the shapes, then the Recast bake (in square chunks of `chunk` m
## when chunk > 0: each is its own region, their edges meet exactly, and queries search fewer polygons).
func _bake_job(shapes: Array, aabb: AABB, valley: bool, gen_id: int, chunk: float) -> void:
	var t0 := Time.get_ticks_usec()
	var tris := PackedVector3Array()
	var src := NavigationMeshSourceGeometryData3D.new()
	for s in shapes:
		match String(s.kind):
			"avoid":
				var c: Vector3 = s.p
				var hr: float = s.r
				src.add_projected_obstruction(PackedVector3Array([c + Vector3(-hr, 0, -hr), c + Vector3(hr, 0, -hr),
					c + Vector3(hr, 0, hr), c + Vector3(-hr, 0, hr)]), c.y - 1.0, 3.0, false)
			"terrain":
				_terrain_tris(tris, aabb.grow(BORDER))
			"box":
				_box_tris(tris, s.xf, s.size)
			"cyl":
				_cyl_tris(tris, s.xf, s.r, s.h)
			"faces":
				_faces_up(tris, s.faces)
	src.add_faces(tris, Transform3D.IDENTITY)
	var t1 := Time.get_ticks_usec()
	var meshes: Array = []
	if chunk <= 0.0:
		var nm := _settings(aabb, AGENT_R if valley else DUNGEON_R)
		NavigationServer3D.bake_from_source_geometry_data(nm, src)
		meshes.append(nm)
	else:
		var x0 := floorf(aabb.position.x / chunk) * chunk
		var z0 := floorf(aabb.position.z / chunk) * chunk
		var x := x0
		while x < aabb.end.x:
			var z := z0
			while z < aabb.end.z:
				var cb := AABB(Vector3(x, aabb.position.y, z), Vector3(chunk, aabb.size.y, chunk))
				var nm := _settings(cb.grow(BORDER))
				nm.border_size = BORDER
				NavigationServer3D.bake_from_source_geometry_data(nm, src)
				if nm.get_polygon_count() > 0:
					meshes.append(nm)
				z += chunk
			x += chunk
	var t2 := Time.get_ticks_usec()
	call_deferred("_baked", meshes, valley, gen_id, tris.size() / 3, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0)


func _baked(meshes: Array, valley: bool, gen_id: int, ntris: int, geo_ms: float, bake_t: float) -> void:
	var key := "valley" if valley else "dungeon"
	bake_ms[key + "_geometry"] = geo_ms
	bake_ms[key + "_bake"] = bake_t
	var npoly := 0
	for nm in meshes:
		npoly += (nm as NavigationMesh).get_polygon_count()
	print("nav: %s mesh baked from %d triangles: geometry %d ms, bake %d ms (worker thread), %d regions, %d polygons" % [key, ntris, int(geo_ms), int(bake_t), meshes.size(), npoly])
	var t := _thread if valley else _dthread
	if t:
		t.wait_to_finish()
	if valley:
		_thread = null
	else:
		_dthread = null
		if gen_id != _dungeon_gen:
			return   # the dungeon closed or changed while it baked
	var map := valley_map if valley else dungeon_map
	var regions: Array = []
	for nm in meshes:
		var rg := NavigationServer3D.region_create()
		NavigationServer3D.region_set_map(rg, map)
		NavigationServer3D.region_set_navigation_mesh(rg, nm)
		regions.append(rg)
		if valley:
			var c := (nm as NavigationMesh).filter_baking_aabb.get_center()
			_chunk_of[_chunk_key(c)] = rg
	if valley:
		_valley_regions = regions
		_valley_meshes = meshes
		_valley_iter = NavigationServer3D.map_get_iteration_id(map)
	else:
		_dungeon_regions = regions
		_dungeon_iter = NavigationServer3D.map_get_iteration_id(map)


## Terrain cells inside the bake area, the same triangles as the collision height map; cells with a
## corner in deep water are left out.
func _terrain_tris(tris: PackedVector3Array, aabb: AABB) -> void:
	var n1 := TD.N + 1
	var h := TD.heights
	var i0 := clampi(floori((aabb.position.x + TD.MAP_HALF) / TD.CELL), 0, TD.N - 1)
	var i1 := clampi(ceili((aabb.end.x + TD.MAP_HALF) / TD.CELL), 1, TD.N)
	var k0 := clampi(floori((aabb.position.z + TD.MAP_HALF) / TD.CELL), 0, TD.N - 1)
	var k1 := clampi(ceili((aabb.end.z + TD.MAP_HALF) / TD.CELL), 1, TD.N)
	var start := tris.size()
	tris.resize(start + (i1 - i0) * (k1 - k0) * 6)
	var w := start
	for iz in range(k0, k1):
		var z0 := -TD.MAP_HALF + iz * TD.CELL
		var z1 := z0 + TD.CELL
		for ix in range(i0, i1):
			var x0 := -TD.MAP_HALF + ix * TD.CELL
			var x1 := x0 + TD.CELL
			var h00 := h[iz * n1 + ix]
			var h10 := h[iz * n1 + ix + 1]
			var h01 := h[(iz + 1) * n1 + ix]
			var h11 := h[(iz + 1) * n1 + ix + 1]
			var a := Vector3(x0, h00, z0)
			var b := Vector3(x1, h10, z0)
			var c := Vector3(x0, h01, z1)
			var d := Vector3(x1, h11, z1)
			if minf(minf(h00, h10), h01) >= DEEP:
				tris[w] = a
				tris[w + 1] = b
				tris[w + 2] = c
				w += 3
			if minf(minf(h11, h10), h01) >= DEEP:
				tris[w] = d
				tris[w + 1] = c
				tris[w + 2] = b
				w += 3
	tris.resize(w)


const _BOX_FACES := [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]


func _box_tris(tris: PackedVector3Array, xf: Transform3D, size: Vector3) -> void:
	var hs := size * 0.5
	var c: Array[Vector3] = []
	for k in 8:
		c.append(xf * Vector3(hs.x if k & 1 else -hs.x, hs.y if k & 2 else -hs.y, hs.z if k & 4 else -hs.z))
	for f in _BOX_FACES:
		_quad_out(tris, c[f[0]], c[f[1]], c[f[2]], c[f[3]], xf.origin)


func _cyl_tris(tris: PackedVector3Array, xf: Transform3D, r: float, h: float) -> void:
	var seg := 10 if r > 0.6 else 8
	var top: Array[Vector3] = []
	var bot: Array[Vector3] = []
	for k in seg:
		var a := TAU * k / seg
		var p := Vector3(cos(a) * r, 0.0, sin(a) * r)
		top.append(xf * (p + Vector3(0, h * 0.5, 0)))
		bot.append(xf * (p - Vector3(0, h * 0.5, 0)))
	var ct := xf * Vector3(0, h * 0.5, 0)
	var cb := xf * Vector3(0, -h * 0.5, 0)
	for k in seg:
		var k2 := (k + 1) % seg
		_quad_out(tris, bot[k], bot[k2], top[k2], top[k], xf.origin)
		_tri_out(tris, ct, top[k], top[k2], xf.origin)
		_tri_out(tris, cb, bot[k2], bot[k], xf.origin)


## A triangle wound so its face points away from `inside` (Recast reads the winding for "walkable").
func _tri_out(tris: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, inside: Vector3) -> void:
	var n := (b - a).cross(c - a)
	# Godot's front faces wind clockwise: a walkable floor has (b - a) x (c - a) pointing down
	if n.dot((a + b + c) / 3.0 - inside) > 0.0:
		tris.append_array([a, c, b])
	else:
		tris.append_array([a, b, c])


func _quad_out(tris: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3) -> void:
	_tri_out(tris, a, b, c, inside)
	_tri_out(tris, a, c, d, inside)


## Trimesh faces of a dungeon (wound either way): every face that leans up is wound as a floor.
func _faces_up(tris: PackedVector3Array, f: PackedVector3Array) -> void:
	var i := 0
	while i + 2 < f.size():
		var a := f[i]
		var b := f[i + 1]
		var c := f[i + 2]
		var n := (b - a).cross(c - a)
		if n.y > 0.0:
			tris.append_array([a, c, b])
		else:
			tris.append_array([a, b, c])
		i += 3


# ================================================================ per frame
func _physics_process(_dt: float) -> void:
	_budget = MAX_Q
	_budget_us = MAX_US
	# a map is ready once its region answers queries (the map syncs on a server thread)
	if _valley_iter >= 0 and not _valley_ok and NavigationServer3D.map_get_iteration_id(valley_map) != _valley_iter:
		if _valley_regions.has(NavigationServer3D.map_get_closest_point_owner(valley_map, Vector3.ZERO)):
			_valley_ok = true
			_valley_iter = -1
			print("nav: valley map ready")
			if OS.get_cmdline_user_args().has("--navdebug"):
				debug_overlay()
	if _dungeon_iter >= 0 and not _dungeon_ok and not _dungeon_regions.is_empty() and NavigationServer3D.map_get_iteration_id(dungeon_map) != _dungeon_iter:
		if _dungeon_regions.has(NavigationServer3D.map_get_closest_point_owner(dungeon_map, _dungeon_probe)):
			_dungeon_ok = true
			_dungeon_iter = -1
			print("nav: dungeon map ready")
	if Game.I and not Game.I.mp.puppet() and (_valley_ok or _dungeon_ok):
		var t0 := Time.get_ticks_usec()
		_separation()
		follow_us += Time.get_ticks_usec() - t0
		frames += 1


## Walkers that stand too close push apart (written to Enemy.sep, used by the movement code).
func _separation() -> void:
	var list: Array = []
	for a in Game.I.actors:
		if a is Enemy and a.alive and a.collision_layer != 0:
			var e := a as Enemy
			e.sep = Vector3.ZERO
			if e.ai == null or e.ai.fly <= 0.0:
				list.append(e)
	var n := list.size()
	for i in n:
		var a: Enemy = list[i]
		var pa := a.global_position
		for j in range(i + 1, n):
			var b: Enemy = list[j]
			var d := pa - b.global_position
			if absf(d.y) > 1.8:
				continue
			d.y = 0.0
			var want := a.radius * a.scale_base + b.radius * b.scale_base + 0.35
			var l2 := d.length_squared()
			if l2 >= want * want:
				continue
			var l := sqrt(l2)
			var dir := d / l if l > 0.01 else Vector3(randf() - 0.5, 0, randf() - 0.5).normalized()
			var k := (want - l) / want
			a.sep += dir * k
			b.sep -= dir * k


## The wish velocity that walks `actor` along a path to dest at spd; Vector3.INF when there is no
## mesh for this place (the caller steers the old way). jump_v > 0: it may jump up ledges and when stuck.
func follow(actor: CharacterBody3D, r: Route, dest: Vector3, spd: float, dt: float, jump_v := 0.0) -> Vector3:
	var t0 := Time.get_ticks_usec()
	var w := _follow(actor, r, dest, spd, dt, jump_v)
	follow_us += Time.get_ticks_usec() - t0
	return w


func _follow(actor: CharacterBody3D, r: Route, dest: Vector3, spd: float, dt: float, jump_v: float) -> Vector3:
	var pos := actor.global_position
	var map := _map_at(pos)
	if not map.is_valid() or Dungeon.in_zone(pos) != Dungeon.in_zone(dest):
		r.clear()
		return Vector3.INF
	var now: float = Game.I.time
	if now < r.steer_until:
		return Vector3.INF
	var hs := Vector2(actor.velocity.x, actor.velocity.z).length()
	# stuck: much slower than asked
	if hs < spd * 0.3 and spd > 1.0:
		r.stuck += dt
	else:
		r.stuck = maxf(0.0, r.stuck - dt * 2.0)
	var want := false
	if r.pts.is_empty() or r.map != map:
		want = true
	elif r.goal.distance_to(dest) > maxf(1.5, 0.25 * Vector2(dest.x - pos.x, dest.z - pos.z).length()):
		want = true
	elif now > r.next_t:
		want = true
	elif r.stuck > 0.6 and now - r.t_query > 0.6:
		want = true
	elif _off_path(r, pos) > 2.2:
		want = true
	if want and now - r.t_query > 0.3:
		if _budget > 0 and _budget_us > 0:
			_query(r, map, pos, dest, now)
		else:
			skipped += 1
	if r.pts.is_empty():
		return Vector3.INF
	# advance past corners we reached (or walked by)
	while r.i < r.pts.size():
		var c := r.pts[r.i]
		var dh := Vector2(c.x - pos.x, c.z - pos.z).length()
		if dh < 0.55 + maxf(0.0, (actor as Actor).radius - 0.5) and absf(c.y - pos.y) < 1.6:
			r.i += 1
			continue
		if r.i > 0 and r.i + 1 < r.pts.size():
			var p0 := r.pts[r.i - 1]
			var seg := Vector2(c.x - p0.x, c.z - p0.z)
			if seg.length_squared() > 0.01 and Vector2(pos.x - p0.x, pos.z - p0.z).dot(seg) / seg.length_squared() > 1.0 and dh < 1.5:
				r.i += 1
				continue
		break
	var goal := Vector3.INF
	if r.i >= r.pts.size():
		# the end of the path: straight at the goal when it is near, else the mesh ends here
		var to := Vector3(dest.x - pos.x, 0, dest.z - pos.z)
		if to.length() < 0.3:
			return Vector3.ZERO
		if r.partial:
			return Vector3.INF
		goal = dest
	else:
		goal = r.pts[r.i]
	# a wall raised by a spell (not in the mesh) across the way ahead: around its nearer end, then
	# past it (the two points are kept until reached, so the path does not pull it back)
	var detour := false
	if r.detour.is_empty() and not r.pts.is_empty():
		r.detour = _wall_detour(pos, r, goal, (actor as Actor).radius)
		r.detour_t = 4.0
	if not r.detour.is_empty():
		r.detour_t -= dt
		var dp: Vector3 = r.detour[0]
		if Vector2(dp.x - pos.x, dp.z - pos.z).length() < 0.6 or r.detour_t <= 0.0:
			r.detour.remove_at(0)
			r.detour_t = 3.0
			if r.detour.is_empty():
				r.next_t = 0.0
		if not r.detour.is_empty():
			goal = r.detour[0]
			detour = true
	var dir := Vector3(goal.x - pos.x, 0, goal.z - pos.z)
	var dist := dir.length()
	if dist < 0.01:
		return Vector3.ZERO
	dir /= dist
	if detour:
		dist = 99.0   # no corner rounding toward the path's next leg
	# round the corner: lean toward the next leg as the corner nears
	if r.i + 1 < r.pts.size() and dist < 1.2:
		var nx := r.pts[r.i + 1] - goal
		nx.y = 0.0
		if nx.length_squared() > 0.01:
			dir = dir.lerp(nx.normalized(), (1.2 - dist) / 1.2 * 0.45).normalized()
	var on_floor := actor.is_on_floor()
	# a ledge or a stair ahead: hop up it
	if jump_v > 0.0 and on_floor and goal.y - pos.y > 0.35 and dist < 1.8 and hs < 1.2:
		actor.velocity.y = jump_v
	# stuck: jump, then step aside for a moment
	if r.stuck > 0.8 and jump_v > 0.0 and on_floor:
		actor.velocity.y = jump_v
	if r.stuck > 1.3 and r.side_t <= 0.0:
		r.side_t = 0.6
		r.side = Vector3(-dir.z, 0, dir.x) * (1.0 if randf() < 0.5 else -1.0)
		r.stuck = 0.0
		r.next_t = 0.0
		r.side_steps += 1
		if r.side_steps >= 3:
			# the mesh says go, the world says no (a wall a spell raised, a barrier): feel the way for a while
			r.side_steps = 0
			r.steer_until = now + 2.5
			steer_fallbacks += 1
	elif r.stuck <= 0.0 and r.side_steps > 0 and now - r.last_ok < 0.1 and randf() < dt * 0.2:
		r.side_steps -= 1
	var wish := dir * spd
	if r.side_t > 0.0:
		r.side_t -= dt
		wish = (dir * 0.3 + r.side).normalized() * spd
	var sep = actor.get("sep")
	if sep is Vector3 and (sep as Vector3).length_squared() > 0.0:
		wish += (sep as Vector3) * spd * 0.6
		wish = wish.limit_length(spd)
	if hs > spd * 0.3:
		r.last_ok = now
	return wish


## Spell walls (Spells.walls: boxes of `length` along local x) are not in the mesh. If one crosses the
## way ahead (from pos along the next few legs of the path), the points around its nearer end: one on
## this side, one past it. Else an empty array.
func _wall_detour(pos: Vector3, r: Route, goal: Vector3, radius: float) -> Array:
	var sp = Game.I.spells
	# WORLD hook: rock columns raised by earth spells (world_react.gd) are walked around like walls
	var walls: Array = sp.walls + sp.world.blockers if sp != null and sp.world != null else []
	if walls.is_empty():
		return []
	var legs: Array = [Vector2(pos.x, pos.z), Vector2(goal.x, goal.z)]
	for k in range(r.i + 1, mini(r.pts.size(), r.i + 4)):
		legs.append(Vector2(r.pts[k].x, r.pts[k].z))
	var a := legs[0] as Vector2
	for w in walls:
		if float(w.dying) > 0.0 or absf(float(w.pos.y) - pos.y) > 4.0:
			continue
		var c := Vector2(w.pos.x, w.pos.z)
		if c.distance_to(a) > 30.0:
			continue
		var yaw := float(w.yaw)
		var along := Vector2(cos(yaw), -sin(yaw))
		var half := float(w.length) * 0.5 + radius + 0.2
		var crossed := false
		var b := a
		for k in range(1, legs.size()):
			if Geometry2D.segment_intersects_segment(legs[k - 1], legs[k], c - along * half, c + along * half) != null:
				crossed = true
				b = legs[k]
				break
		if not crossed:
			continue
		var nrm := Vector2(-along.y, along.x)
		var side := 1.0 if (a - c).dot(nrm) >= 0.0 else -1.0
		var off := nrm * side * (0.7 + radius)
		var e1 := c + along * (half + 0.6)
		var e2 := c - along * (half + 0.6)
		var end := e1 if a.distance_to(e1) + e1.distance_to(b) <= a.distance_to(e2) + e2.distance_to(b) else e2
		var y := pos.y
		return [Vector3(end.x + off.x, y, end.y + off.y), Vector3(end.x - off.x, y, end.y - off.y)]
	return []


func _chunk_key(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CHUNK), floori(p.z / CHUNK))


## A path from a to b on map. In the valley the search only looks at the chunks around a and b
## (grown by `grow` m), which keeps a query cheap; wide = every chunk.
func path(map: RID, a: Vector3, b: Vector3, wide := false) -> PackedVector3Array:
	_params.map = map
	_params.start_position = a
	_params.target_position = b
	_params.path_postprocessing = NavigationPathQueryParameters3D.PATH_POSTPROCESSING_CORRIDORFUNNEL
	_params.simplify_path = true
	_params.simplify_epsilon = 0.2
	_params.metadata_flags = 0
	var inc: Array[RID] = []
	if map == valley_map and not wide and not _chunk_of.is_empty():
		var grow := clampf(Vector2(a.x - b.x, a.z - b.z).length() * 0.5, 20.0, 48.0)
		var k0 := _chunk_key(a.min(b) - Vector3(grow, 0, grow))
		var k1 := _chunk_key(a.max(b) + Vector3(grow, 0, grow))
		for x in range(k0.x, k1.x + 1):
			for z in range(k0.y, k1.y + 1):
				var rg = _chunk_of.get(Vector2i(x, z))
				if rg != null:
					inc.append(rg)
	_params.included_regions = inc
	NavigationServer3D.query_path(_params, _result)
	return _result.path


func _off_path(r: Route, pos: Vector3) -> float:
	if r.i <= 0 or r.i >= r.pts.size():
		return 0.0
	var a := r.pts[r.i - 1]
	var b := r.pts[r.i]
	var p := Vector2(pos.x, pos.z)
	var q := Geometry2D.get_closest_point_to_segment(p, Vector2(a.x, a.z), Vector2(b.x, b.z))
	return p.distance_to(q) + maxf(0.0, absf(pos.y - lerpf(a.y, b.y, 0.5)) - 3.0)


func _query(r: Route, map: RID, pos: Vector3, dest: Vector3, now: float) -> void:
	var t0 := Time.get_ticks_usec()
	var wide := now < r.wide_until
	var p := path(map, pos, dest, wide)
	r.pts = p
	# the first point is where it stands, put on the mesh: skip it unless it is off the mesh
	r.i = 1 if p.size() > 1 and Vector2(p[0].x - pos.x, p[0].z - pos.z).length() < 1.0 else 0
	r.map = map
	r.goal = dest
	r.t_query = now
	r.last_ok = now
	r.next_t = now + randf_range(0.8, 1.3)
	r.partial = p.is_empty() or Vector2(p[-1].x - dest.x, p[-1].z - dest.z).length() > 1.5 or absf(p[-1].y - dest.y) > 2.5
	if r.partial and not wide and map == valley_map:
		# the way may lead out of the chunks searched: look at the whole valley next time (soon)
		r.wide_until = now + 6.0
		r.next_t = now + 0.35
		wide_queries += 1
	var us := Time.get_ticks_usec() - t0
	_budget -= 1
	_budget_us -= us
	queries += 1
	query_us += us
	query_max_us = maxi(query_max_us, us)


## Is the rest of the route one straight leg (no corner before the goal)? For leaps and charges.
func straight(r: Route) -> bool:
	return r == null or r.pts.is_empty() or (r.i >= r.pts.size() - 1 and not r.partial)


func stats_line() -> String:
	return "queries %d (%d whole-valley retries, %d stuck fallbacks to steering), avg %.0f us, max %d us, deferred %d; nav main-thread cost %.3f ms/frame (paths, following, separation) over %d frames; bake %s" % [
		queries, wide_queries, steer_fallbacks, float(query_us) / maxf(1.0, queries), query_max_us, skipped, follow_us / 1000.0 / maxf(1.0, frames), frames, str(bake_ms)]


## Screenshots (--navdebug): the valley mesh drawn over the world in translucent cyan, and a few
## paths from hard places into the castle yard and over the bridge in red.
func debug_overlay() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for nm: NavigationMesh in _valley_meshes:
		var v := nm.get_vertices()
		for i in nm.get_polygon_count():
			var poly := nm.get_polygon(i)
			for k in range(1, poly.size() - 1):
				for idx in [poly[0], poly[k + 1], poly[k]]:
					st.add_vertex(v[idx] + Vector3(0, 0.12, 0))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.1, 0.9, 1.0, 0.45)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var c := TD.CASTLE
	var yard := Vector3(c.x + 6.0, c.ground, c.z + 10.0)
	var trips := [[Vector3(3, 0, -86), yard], [Vector3(-35, 0, -61), yard], [Vector3(36, 0, -73), yard], [Vector3(35, 0, -53), yard],
		[Vector3(22, 0, TD.river_z(22.0) + 13.0), Vector3(22, 0, TD.river_z(22.0) - 14.0)]]
	var red := StandardMaterial3D.new()
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	red.albedo_color = Color(1.0, 0.15, 0.1)
	for t in trips:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		a.y = TD.height_at(a.x, a.z)
		if b.y == 0.0:
			b.y = TD.height_at(b.x, b.z)
		var p := path(valley_map, a, b, true)
		for i in range(1, p.size()):
			var seg := p[i] - p[i - 1]
			if seg.length() < 0.05:
				continue
			var bx := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.6, 0.15, seg.length())
			bx.mesh = bm
			bx.material_override = red
			add_child(bx)
			bx.look_at_from_position((p[i] + p[i - 1]) * 0.5 + Vector3(0, 0.35, 0), p[i] + Vector3(0, 0.35, 0), Vector3.UP if absf(seg.normalized().y) < 0.95 else Vector3.RIGHT)
		print("nav debug: path ", a.snapped(Vector3.ONE), " -> ", b.snapped(Vector3.ONE), ": ", p.size(), " points")

