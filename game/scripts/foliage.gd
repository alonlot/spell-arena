class_name Foliage
extends Node3D
## Trees, bushes, ferns, rocks and grass. Instances go into MultiMesh chunks so the
## renderer can cull and fade them by distance.

const GRASS_SHADER := preload("res://shaders/grass.gdshader")
const MODELS := "res://assets/models/%s.glb"
const CHUNK := 32.0

var rng := RandomNumberGenerator.new()
var trees: Array = []       # {x, z, kind} for the minimap and AI
var macro_noise: Texture2D
var quality := 2
var _body: StaticBody3D
## Plants that fire can burn (world_fire.gd): one entry per instance, {pos, kind ("tree", "bush", "small"),
## model, r (crown radius), h (height), mm (its MultiMesh), i (instance index), xf (its transform)}.
var plants: Array = []
var plant_grid := {}        # Vector2i (PLANT_CELL m) -> Array of plant indices
var grass_chunks := {}      # Vector2i (16 m) -> {mm, xfs}: the grass clumps, for scorched patches
var _grass_dirty := {}      # chunks with burnt clumps
const PLANT_CELL := 8.0
const BURN_KIND := {"oak_a": "tree", "oak_b": "tree", "oak_c": "tree", "pine_a": "tree", "pine_b": "tree", "pine_c": "tree",
	"bush": "bush", "shrub_02": "bush", "shrub_04": "bush", "fern": "small", "celandine_01": "small", "grass_medium_02": "small"}


func build(noise: Texture2D, q: int) -> void:
	rng.seed = 4242
	macro_noise = noise
	quality = q
	_body = StaticBody3D.new()
	_body.name = "FoliageColliders"
	add_child(_body)
	_trees()
	_ground_cover()
	_grass()


# ---------------------------------------------------------------- helpers
func R(a: float, b: float) -> float:
	return rng.randf_range(a, b)


func _chunk_key(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CHUNK), floori(z / CHUNK))


## lists: chunk key -> Array[Transform3D]. Makes one MultiMeshInstance3D per chunk.
func _emit(mesh: Mesh, lists: Dictionary, vis_end: float, shadows := true, name_prefix := "mm") -> void:
	for key in lists:
		var xfs: Array = lists[key]
		if xfs.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = "%s_%d_%d" % [name_prefix, key.x, key.y]
		mmi.visibility_range_end = vis_end
		mmi.visibility_range_end_margin = vis_end * 0.12
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		if BURN_KIND.has(name_prefix):
			_register_plants(name_prefix, mesh, mm, xfs)
		elif name_prefix == "grass":
			grass_chunks[key] = {mm = mm, xfs = xfs}


func _register_plants(model: String, mesh: Mesh, mm: MultiMesh, xfs: Array) -> void:
	var ab := mesh.get_aabb()
	var kind: String = BURN_KIND[model]
	for i in xfs.size():
		var xf: Transform3D = xfs[i]
		if not TD.in_play(xf.origin.x, xf.origin.z):
			continue
		var sc := xf.basis.get_scale()
		var cell := Vector2i(floori(xf.origin.x / PLANT_CELL), floori(xf.origin.z / PLANT_CELL))
		if not plant_grid.has(cell):
			plant_grid[cell] = []
		plant_grid[cell].append(plants.size())
		plants.append({pos = xf.origin, kind = kind, model = model, mm = mm, i = i, xf = xf,
			r = maxf(ab.size.x, ab.size.z) * 0.5 * sc.x * (0.7 if kind == "tree" else 1.0), h = ab.end.y * sc.y})


## Indices of the plants within r of p (on the ground of the valley).
func plants_near(p: Vector3, r: float) -> Array:
	var out: Array = []
	if p.y > 60.0:
		return out
	var c0 := Vector2i(floori((p.x - r) / PLANT_CELL), floori((p.z - r) / PLANT_CELL))
	var c1 := Vector2i(floori((p.x + r) / PLANT_CELL), floori((p.z + r) / PLANT_CELL))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			for i in plant_grid.get(Vector2i(cx, cz), []):
				var q: Vector3 = plants[i].pos
				if Vector2(q.x - p.x, q.z - p.z).length() <= r and absf(q.y - p.y) < 12.0:
					out.append(i)
	return out


## Shows or hides one plant (a burnt bush, a tree swapped for its burning or charred copy).
func set_plant_visible(i: int, on: bool) -> void:
	var pl: Dictionary = plants[i]
	var xf: Transform3D = pl.xf
	(pl.mm as MultiMesh).set_instance_transform(pl.i, xf if on else Transform3D(Basis.from_scale(Vector3(0.001, 0.001, 0.001)), xf.origin - Vector3(0, 50, 0)))


## Grass clumps within r of p: how many there are; hide = burn them away (a scorched patch).
func grass_near(p: Vector3, r: float, hide := false) -> int:
	if p.y > 60.0:
		return 0
	var n := 0
	var c0 := Vector2i(floori((p.x - r) / 16.0), floori((p.z - r) / 16.0))
	var c1 := Vector2i(floori((p.x + r) / 16.0), floori((p.z + r) / 16.0))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			var ch = grass_chunks.get(Vector2i(cx, cz))
			if ch == null:
				continue
			var xfs: Array = ch.xfs
			for i in xfs.size():
				var o: Vector3 = (xfs[i] as Transform3D).origin
				if absf(o.x - p.x) <= r and absf(o.z - p.z) <= r and Vector2(o.x - p.x, o.z - p.z).length() <= r:
					n += 1
					if hide:
						_grass_dirty[Vector2i(cx, cz)] = true
						(ch.mm as MultiMesh).set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(0.001, 0.001, 0.001)), o - Vector3(0, 50, 0)))
	return n


## Every plant and grass clump back as it was built (a new match).
func restore_plants(list: Array) -> void:
	for i in list:
		set_plant_visible(i, true)


func restore_grass() -> void:
	for k in _grass_dirty:
		var ch: Dictionary = grass_chunks[k]
		var xfs: Array = ch.xfs
		for i in xfs.size():
			(ch.mm as MultiMesh).set_instance_transform(i, xfs[i])
	_grass_dirty.clear()


func _push(lists: Dictionary, xf: Transform3D) -> void:
	var k := _chunk_key(xf.origin.x, xf.origin.z)
	if not lists.has(k):
		lists[k] = []
	lists[k].append(xf)


func _collider_cyl(x: float, y: float, z: float, r: float, h: float) -> void:
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r
	sh.height = h
	cs.shape = sh
	cs.position = Vector3(x, y + h / 2.0, z)
	_body.add_child(cs)


# ---------------------------------------------------------------- trees
func _trees() -> void:
	var kinds := ["oak_a", "oak_b", "oak_c", "pine_a", "pine_b", "pine_c"]
	var lists := {}
	for k in kinds:
		lists[k] = {}
	var step := 4.2
	var x := -TD.PLAY_HALF - 16.0
	while x < TD.PLAY_HALF + 16.0:
		var z := -TD.PLAY_HALF - 16.0
		while z < TD.PLAY_HALF + 16.0:
			var px := x + R(-1.6, 1.6)
			var pz := z + R(-1.6, 1.6)
			z += step
			var fm := TD.forest_mask(px, pz)
			var edge := maxf(absf(px), absf(pz)) > 98.0
			var p := fm * 0.8 + 0.02 + (0.3 if edge else 0.0)
			if rng.randf() > p:
				continue
			var h := TD.height_at(px, pz)
			if h < TD.WATER_Y + 0.5 or h > 34.0 or TD.slope_at(px, pz) > 0.35:
				continue
			if TD.road_dist(px, pz) < 4.0 or TD.lake_dist(px, pz) < 1.15 or Structures.blocked(px, pz):
				continue
			var pine := h > 14.0 or (fm > 0.6 and rng.randf() < 0.6)
			var kind: String = kinds[3 + rng.randi() % 3] if pine else kinds[rng.randi() % 3]
			var s := R(0.65, 1.05)
			var b := Basis(Vector3.UP, R(0.0, TAU)).scaled(Vector3(s, s * R(0.9, 1.12), s))
			b = Basis(Vector3(1, 0, 0), R(-0.04, 0.04)) * b
			_push(lists[kind], Transform3D(b, Vector3(px, h - 0.25, pz)))
			trees.append({x = px, z = pz, kind = "pine" if pine else "oak"})
			if maxf(absf(px), absf(pz)) < TD.PLAY_HALF + 1.0:
				_collider_cyl(px, h - 1.0, pz, 0.45 * s, 8.0 * s)
		x += step
	for k in kinds:
		var mesh := Mats.mesh_of(MODELS % k)
		_emit(mesh, lists[k], 260.0, true, k)


# ---------------------------------------------------------------- rocks, bushes, ferns, logs
func _ground_cover() -> void:
	var rock_kinds := ["boulder_01", "namaqualand_boulder_02", "rock_07"]
	var rocks := {}
	for k in rock_kinds:
		rocks[k] = {}
	var bushes := {}
	var ferns := {}
	var logs := {}
	var extra := {"celandine_01": {}, "grass_medium_02": {}, "shrub_02": {}, "shrub_04": {}, "tree_stump_01": {},
		"rock_moss_set_01": {}, "rock_moss_set_02": {}, "moss_01": {}}
	for tries in 6000:
		var x := R(-TD.PLAY_HALF, TD.PLAY_HALF)
		var z := R(-TD.PLAY_HALF, TD.PLAY_HALF)
		var h := TD.height_at(x, z)
		if h < TD.WATER_Y + 0.3 or h > 26.0 or TD.road_dist(x, z) < 2.4 or Structures.blocked(x, z, -1.5):
			continue
		var sl := TD.slope_at(x, z)
		if sl > 0.3:
			continue
		var fm := TD.forest_mask(x, z)
		var r := rng.randf()
		var yaw := Basis(Vector3.UP, R(0.0, TAU))
		if fm > 0.35:
			# forest floor: stumps, mossy rocks, moss, shrubs
			if r < 0.08:
				var s := R(0.8, 1.2)
				_push(extra["tree_stump_01"], Transform3D(yaw.scaled(Vector3.ONE * s), Vector3(x, h - 0.08, z)))
				if maxf(absf(x), absf(z)) < TD.PLAY_HALF:
					_collider_cyl(x, h - 0.5, z, 0.4 * s, 1.2)
			elif r < 0.2:
				var k := "rock_moss_set_01" if rng.randf() < 0.5 else "rock_moss_set_02"
				_push(extra[k], Transform3D(yaw.scaled(Vector3.ONE * R(0.7, 1.4)), Vector3(x, h - 0.1, z)))
			elif r < 0.45:
				_push(extra["moss_01"], Transform3D(yaw.scaled(Vector3.ONE * R(1.0, 2.0)), Vector3(x, h - 0.02, z)))
			elif r < 0.7:
				var k := "shrub_02" if rng.randf() < 0.5 else "shrub_04"
				_push(extra[k], Transform3D(yaw.scaled(Vector3.ONE * R(0.7, 1.2)), Vector3(x, h - 0.05, z)))
			else:
				_push(extra["celandine_01"], Transform3D(yaw.scaled(Vector3.ONE * R(0.9, 1.4)), Vector3(x, h - 0.02, z)))
		elif fm > 0.08 or TD.road_dist(x, z) < 7.0 or TD.lake_dist(x, z) < 1.5 or absf(z - TD.river_z(x)) < 12.0:
			# meadows near woods, roads and water: tall grass tufts, flowers, a few shrubs
			if r < 0.45:
				_push(extra["grass_medium_02"], Transform3D(yaw.scaled(Vector3.ONE * R(0.8, 1.3)), Vector3(x, h - 0.03, z)))
			elif r < 0.8:
				_push(extra["celandine_01"], Transform3D(yaw.scaled(Vector3.ONE * R(0.9, 1.5)), Vector3(x, h - 0.02, z)))
			elif r < 0.9:
				var k := "shrub_02" if rng.randf() < 0.5 else "shrub_04"
				_push(extra[k], Transform3D(yaw.scaled(Vector3.ONE * R(0.6, 1.0)), Vector3(x, h - 0.05, z)))
	# rock faces on the steep mountain sides, turned to face down the slope and sunk in
	var cliffs := {}
	var placed := 0
	for tries in 4000:
		if placed >= 220:
			break
		var x := R(-TD.MAP_HALF + 4.0, TD.MAP_HALF - 4.0)
		var z := R(-TD.MAP_HALF + 4.0, TD.MAP_HALF - 4.0)
		var sl := TD.slope_at(x, z)
		var h := TD.height_at(x, z)
		if sl < 0.3 or h < 3.0 or Structures.blocked(x, z, 2.0) or TD.road_dist(x, z) < 5.0:
			continue
		var n := TD.normal_at(x, z)
		var yaw := atan2(n.x, n.z)
		var s := R(2.2, 4.5)
		var b := Basis(Vector3.UP, yaw + R(-0.3, 0.3)).scaled(Vector3(s, s * R(0.8, 1.3), s))
		_push(cliffs, Transform3D(b, Vector3(x, h - 0.6 * s, z)))
		placed += 1
	_emit(Mats.merged_mesh(MODELS % "rock_face_01"), cliffs, 220.0, true, "cliff")
	var ranges := {"celandine_01": 38.0, "grass_medium_02": 42.0, "shrub_02": 75.0, "shrub_04": 75.0,
		"tree_stump_01": 90.0, "rock_moss_set_01": 120.0, "rock_moss_set_02": 120.0, "moss_01": 45.0}
	for k in extra:
		var sh: bool = not (k in ["celandine_01", "grass_medium_02", "moss_01"])
		_emit(Mats.merged_mesh(MODELS % k), extra[k], ranges[k] * (1.0 if quality >= 2 else 0.7), sh, k)
	for tries in 14000:
		var x := R(-TD.MAP_HALF + 2.0, TD.MAP_HALF - 2.0)
		var z := R(-TD.MAP_HALF + 2.0, TD.MAP_HALF - 2.0)
		var h := TD.height_at(x, z)
		if h < TD.WATER_Y - 0.5 or h > 30.0 or TD.road_dist(x, z) < 3.0 or Structures.blocked(x, z):
			continue
		var sl := TD.slope_at(x, z)
		var fm := TD.forest_mask(x, z)
		var nrm := TD.normal_at(x, z)
		var r := rng.randf()
		if r < 0.22 and (sl > 0.12 or h > 12.0 or TD.lake_dist(x, z) < 1.4 or rng.randf() < 0.25):
			var k: String = rock_kinds[rng.randi() % 3]
			var s := R(0.5, 1.4) if k != "rock_07" else R(3.0, 9.0)
			if rng.randf() < 0.1 and k != "rock_07":
				s = R(1.8, 3.2)
			# align to the slope a bit and sink so they do not float
			var up := Vector3.UP.lerp(nrm, 0.6).normalized()
			var b := Basis(Vector3.UP, R(0.0, TAU))
			b = Basis(Vector3.UP.cross(up).normalized() if up.y < 0.999 else Vector3.RIGHT, Vector3.UP.angle_to(up)) * b
			b = b.scaled(Vector3(s * R(0.9, 1.3), s * R(0.7, 1.1), s * R(0.9, 1.3)))
			_push(rocks[k], Transform3D(b, Vector3(x, h - 0.12 * s - sl * s, z)))
			var size := s * (1.0 if k != "rock_07" else 0.12)
			if size > 1.3 and maxf(absf(x), absf(z)) < TD.PLAY_HALF + 1.0:
				_collider_cyl(x, h - 1.0, z, size * 0.7, 1.0 + size * 0.8)
		elif r < 0.55 and fm > 0.2 and sl < 0.25 and h > TD.WATER_Y + 0.5:
			var s := R(0.35, 0.7)
			_push(bushes, Transform3D(Basis(Vector3.UP, R(0.0, TAU)).scaled(Vector3(s, s * R(0.8, 1.1), s)), Vector3(x, h - 0.1, z)))
		elif r < 0.9 and fm > 0.15 and sl < 0.3 and h > TD.WATER_Y + 0.4:
			var s := R(0.8, 1.5)
			_push(ferns, Transform3D(Basis(Vector3.UP, R(0.0, TAU)).scaled(Vector3.ONE * s), Vector3(x, h - 0.05, z)))
		elif fm > 0.4 and sl < 0.15 and rng.randf() < 0.15:
			_push(logs, Transform3D(Basis(Vector3.UP, R(0.0, TAU)).scaled(Vector3.ONE * R(0.8, 1.2)), Vector3(x, h - 0.05, z)))
	for k in rock_kinds:
		_emit(_model_mesh(k), rocks[k], 200.0, true, k)
	_emit(Mats.mesh_of(MODELS % "bush_a"), bushes, 110.0, true, "bush")
	_emit(_model_mesh("fern_02"), ferns, 60.0, false, "fern")
	_emit(_model_mesh("dead_tree_trunk"), logs, 90.0, true, "log")


## Mesh of a Poly Haven model with its own materials (all meshes merged, node transforms applied).
func _model_mesh(name: String) -> Mesh:
	var n: Node3D = (load(MODELS % name) as PackedScene).instantiate()
	var st_by_mat := {}
	var out := ArrayMesh.new()
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D()
		var p: Node = mi
		while p is Node3D:
			xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			if not st_by_mat.has(mat):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				st_by_mat[mat] = st
			(st_by_mat[mat] as SurfaceTool).append_from(mesh, s, xf)
	for mat in st_by_mat:
		var st: SurfaceTool = st_by_mat[mat]
		st.set_material(mat)
		st.commit(out)
	n.free()
	return out


# ---------------------------------------------------------------- grass
func _grass() -> void:
	if quality < 1:
		return
	var mesh := _grass_clump()
	var mat := ShaderMaterial.new()
	mat.shader = GRASS_SHADER
	mat.set_shader_parameter("blade_tex", load("res://assets/textures/grass_blades.png"))
	mat.set_shader_parameter("macro_noise", macro_noise)
	var fade := 48.0 if quality >= 2 else 30.0
	mat.set_shader_parameter("fade_start", fade * 0.7)
	mat.set_shader_parameter("fade_end", fade)
	mesh.surface_set_material(0, mat)
	var lists := {}
	var density := 24.0 if quality >= 2 else 9.0    # clumps per 10 m2
	var spacing := sqrt(10.0 / density)
	var x := -TD.PLAY_HALF
	while x < TD.PLAY_HALF:
		var z := -TD.PLAY_HALF
		while z < TD.PLAY_HALF:
			var px := x + R(0.0, spacing)
			var pz := z + R(0.0, spacing)
			z += spacing
			var h := TD.height_at(px, pz)
			if h < TD.WATER_Y + 0.35 or h > 24.0:
				continue
			if TD.slope_at(px, pz) > 0.28:
				continue
			if TD.road_dist(px, pz) < 2.2 + rng.randf():
				continue
			if TD.rect_dist(px, pz, TD.CASTLE.x, TD.CASTLE.z, TD.CASTLE.hw + 1.5, TD.CASTLE.hd + 1.5) < 0.1:
				continue
			if TD.castle_dist(TD.CASTLE2, px, pz, 1.5) < 0.1:   # CTF: the second castle
				continue
			if Vector2(px - TD.VILLAGE.x, pz - TD.VILLAGE.z).length() < 10.0:
				continue
			var fm := TD.forest_mask(px, pz)
			if fm > 0.5 and rng.randf() < 0.6:
				continue
			var s := R(0.6, 1.05)
			var b := Basis(Vector3.UP, R(0.0, TAU)).scaled(Vector3(s, s * R(0.8, 1.3), s))
			_push(lists, Transform3D(b, Vector3(px, h - 0.04, pz)))
		x += spacing
	# grass uses 16 m chunks so far chunks are culled early
	var small := {}
	for k in lists:
		for xf in lists[k]:
			var kk := Vector2i(floori(xf.origin.x / 16.0), floori(xf.origin.z / 16.0))
			if not small.has(kk):
				small[kk] = []
			small[kk].append(xf)
	_emit(mesh, small, fade + 6.0, false, "grass")


## Five crossed quads of different heights, about 0.9 m across. COLOR.r = height (0 at the root).
func _grass_clump() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hs := [0.62, 0.5, 0.7, 0.45, 0.56]
	for i in 5:
		var a := float(i) / 5.0 * PI + 0.3 + (0.2 if i % 2 else -0.15)
		var off := Vector3(cos(a * 3.1), 0, sin(a * 2.3)) * 0.12
		var d := Vector3(cos(a), 0, sin(a)) * 0.45
		var n := Vector3(-d.z, 0, d.x).normalized()
		var hgt: float = hs[i]
		var lean := Vector3(n.x, 0, n.z) * 0.1 * (1.0 if i % 2 else -1.0)
		var p := [off - d, off + d, off + d + Vector3(0, hgt, 0) + lean, off - d + Vector3(0, hgt, 0) + lean]
		var fl := i % 2 == 1
		var uv := [Vector2(1 if fl else 0, 1), Vector2(0 if fl else 1, 1), Vector2(0 if fl else 1, 0), Vector2(1 if fl else 0, 0)]
		var col := [0.0, 0.0, 1.0, 1.0]
		for t in [[0, 1, 2], [0, 2, 3]]:
			for k in t:
				st.set_color(Color(col[k], 0, 0, 1))
				st.set_normal(n)
				st.set_uv(uv[k])
				st.add_vertex(p[k])
	return st.commit()
