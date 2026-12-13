extends Node3D
## Ground made by spells (the rules are in world_react.gd):
##   ice discs  ice on the river or the lake freezes a disc of the surface into walkable ice (real
##              collision). It cracks near the end of its life and breaks: whoever stands on it falls in.
##              Fire melts it at once. Swimmers caught in a new disc are lifted onto it, frozen.
##   rocks      earth blasts raise a rock column with lower blocks beside it like steps, so it can be
##              climbed (real collision). It throws up whoever stands where it rises and crumbles after a
##              while. Each block is also a nav blocker (same keys as Spells.walls) so walkers go around.
## The host makes and ends them; world_react.gd sends them to the others (and to late joiners).

const ICE_LIFE := 20.0
const CRACK_T := 4.0
const MAX_ICE := 6
const ICE_TOP := 0.1          # ice surface above the water
const ROCK_LIFE := 15.0
const MAX_ROCKS := 8
const RISE_T := 0.35
const CRUMBLE_T := 1.2

var react                     # world_react.gd
var ice: Array = []           # {id, pos, r, life, node, body, mi, cracked, dying}
var rocks: Array = []         # {id, pos, blocks: [[x, z, r, top, bottom]], life, t, node, dying}
var _ice_mats := {}
var _rock_mat: Material


# ---------------------------------------------------------------- ice
## Is there open water under p (the river or the lake, in the valley)?
static func water_under(p: Vector3) -> bool:
	return p.y < 60.0 and TD.in_play(p.x, p.z) and TD.height_at(p.x, p.z) < TD.WATER_Y - 0.15


func ice_at(p: Vector3, margin := 0.0) -> Dictionary:
	for d in ice:
		if d.dying <= 0.0 and Vector2(p.x - d.pos.x, p.z - d.pos.z).length() < float(d.r) + margin:
			return d
	return {}


## Freezes a disc of water around p (x, z). Returns the disc ({} if there is no water there).
func freeze(p: Vector3, r: float, life := ICE_LIFE, id := 0) -> Dictionary:
	if not water_under(p):
		return {}
	r = clampf(r, 2.0, 8.0)
	var c := Vector3(p.x, TD.WATER_Y, p.z)
	# the same spot again: the old disc grows and lasts longer
	for d in ice:
		if d.dying <= 0.0 and Vector2(c.x - d.pos.x, c.z - d.pos.z).length() < float(d.r) * 0.5 and r <= float(d.r) + 0.5:
			d.life = maxf(float(d.life), life)
			_set_cracked(d, false)
			return d
	if ice.size() >= MAX_ICE:
		_break_ice(ice[0], true)
	if id <= 0:
		id = react.new_id()
	var node := Node3D.new()
	node.name = "Ice%d" % id
	add_child(node)
	node.global_position = c
	var mi := MeshInstance3D.new()
	mi.mesh = _disc_mesh(r, id)
	mi.material_override = _ice_mat(false)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mi)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("ice", true)
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r * 0.94
	sh.height = 0.6
	cs.shape = sh
	cs.position.y = ICE_TOP - 0.3
	body.add_child(cs)
	node.add_child(body)
	var d := {id = id, pos = c, r = r, life = life, node = node, body = body, mi = mi, cracked = false, dying = 0.0, t = 0.0}
	ice.append(d)
	# the water snaps to ice: frost burst, mist, sound
	var vfx: Vfx = Game.I.vfx
	vfx.debris("ice", c + Vector3(0, 0.3, 0), int(6 + r * 2.0), 4.0, 0.3, 1.2, Vector3.UP, 0.9)
	for i in int(8 + r * 2.0):
		var a := randf() * TAU
		var rr := sqrt(randf()) * r
		vfx.smoke(c + Vector3(cos(a) * rr, 0.3, sin(a) * rr), Vector3(0, 0.4, 0), Color(0.9, 0.95, 1.0), randf_range(1.0, 2.0), 2.0, 0.35)
	Game.I.audio.sfx("freeze", c, 1.0)
	Game.I.audio.sfx("wall_ice", c, 0.6, 1.1, 0.05)
	_lift_swimmers(d)
	react.stats.ice = int(react.stats.get("ice", 0)) + 1
	return d


## Swimmers inside a new disc are caught: lifted onto the ice and frozen a moment. Each computer moves
## the bodies it runs (host: its wizard and the enemies; a client: its own wizard).
func _lift_swimmers(d: Dictionary) -> void:
	var host := not Game.I.mp.puppet()
	for a in Game.I.actors:
		if not a.alive or not a.outdoor:
			continue
		var ap: Vector3 = a.global_position
		if Vector2(ap.x - d.pos.x, ap.z - d.pos.z).length() > float(d.r) * 0.9 or ap.y > TD.WATER_Y + ICE_TOP - 0.05 or ap.y < TD.WATER_Y - 3.0:
			continue
		var mine: bool = a == Game.I.player or (host and a is Enemy)
		if mine:
			a.global_position.y = TD.WATER_Y + ICE_TOP + 0.05
			a.velocity = Vector3.ZERO
		if host:
			a.apply_status({type = "freeze", duration = 1.5, strength = 1.0}, null)
			react.pop(a.center() + Vector3(0, 0.8, 0), "Frozen in!", Color(0.7, 0.9, 1.0))


## Fire on the ice: discs in reach of p start to crack and break within a second or so.
func melt(p: Vector3, R: float) -> int:
	var n := 0
	for d in ice:
		if d.dying > 0.0 or float(d.life) <= 1.2:
			continue
		if Vector2(p.x - d.pos.x, p.z - d.pos.z).length() < float(d.r) + R and absf(p.y - TD.WATER_Y) < R + 3.0:
			d.life = 1.2
			n += 1
			react.emit(["icx", d.id, 1.2])
			react.fire_steam(Vector3(p.x, TD.WATER_Y + 0.3, p.z), minf(R, float(d.r)))
	return n


func set_ice_life(id: int, life: float) -> void:
	for d in ice:
		if d.id == id and d.dying <= 0.0:
			d.life = life


func _set_cracked(d: Dictionary, on: bool) -> void:
	if d.cracked == on:
		return
	d.cracked = on
	(d.mi as MeshInstance3D).material_override = _ice_mat(on)
	if on:
		Game.I.audio.sfx("crunch", d.pos, 0.7, 1.3)
		Game.I.vfx.debris("ice", d.pos + Vector3(0, 0.2, 0), 5, 2.0, 0.2, 1.0, Vector3.UP, 1.0)


func _break_ice(d: Dictionary, instant := false) -> void:
	if d.dying > 0.0:
		return
	d.dying = 0.001
	d.body.queue_free()
	var c: Vector3 = d.pos
	var r: float = d.r
	Game.I.audio.sfx("shatter", c, 1.0, 0.8)
	Game.I.audio.sfx("splash", c, 0.8)
	var vfx: Vfx = Game.I.vfx
	vfx.debris("ice", c + Vector3(0, 0.3, 0), int(10 + r * 3.0), 5.0, 0.45, 1.6, Vector3.UP, 1.0)
	for i in int(10 + r * 3.0):
		var a := randf() * TAU
		var rr := sqrt(randf()) * r
		vfx.drop(c + Vector3(cos(a) * rr, 0.1, sin(a) * rr), Vector3(randf_range(-1, 1), randf_range(2.0, 5.0), randf_range(-1, 1)),
			Color(0.75, 0.88, 1.0), 0.12, 0.8)
	if instant:
		d.node.queue_free()
		ice.erase(d)


# ---------------------------------------------------------------- rocks
## Raises rock blocks (each [x, z, radius, top y, bottom y]). The first block is the column.
func raise(blocks: Array, life := ROCK_LIFE, id := 0, t0 := 0.0) -> Dictionary:
	if blocks.is_empty():
		return {}
	if rocks.size() >= MAX_ROCKS:
		_crumble(rocks[0], true)
	if id <= 0:
		id = react.new_id()
	var b0: Array = blocks[0]
	var pos := Vector3(float(b0[0]), float(b0[3]), float(b0[1]))
	var node := Node3D.new()
	node.name = "Rock%d" % id
	add_child(node)
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 7919
	var list: Array = []
	for b in blocks:
		var x := float(b[0])
		var z := float(b[1])
		var r := float(b[2])
		var top := float(b[3])
		var bottom := float(b[4])
		var part := Node3D.new()
		node.add_child(part)
		part.global_position = Vector3(x, top, z)
		var pts := _rock_points(r, top - bottom, rng)
		var mi := MeshInstance3D.new()
		mi.mesh = _rock_mesh(pts)
		mi.material_override = _rock_material()
		part.add_child(mi)
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var sh := ConvexPolygonShape3D.new()
		sh.points = pts
		cs.shape = sh
		body.add_child(cs)
		part.add_child(body)
		list.append({x = x, z = z, r = r, top = top, bottom = bottom, part = part, body = body})
	var d := {id = id, pos = pos, blocks = blocks, parts = list, life = life, t = t0, node = node, dying = 0.0}
	rocks.append(d)
	_place_rock(d, minf(1.0, t0 / RISE_T))
	if t0 < RISE_T:
		_rock_burst(d)
	_update_blockers()
	react.stats.rocks = int(react.stats.get("rocks", 0)) + 1
	return d


func _rock_burst(d: Dictionary) -> void:
	var vfx: Vfx = Game.I.vfx
	for p in d.parts:
		var at := Vector3(p.x, p.bottom + 1.0, p.z)
		vfx.debris("rock", at, int(4 + p.r * 4.0), 6.0, 0.35, 1.6, Vector3.UP, 0.7)
		for i in 5:
			vfx.smoke(at + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)) * p.r, Vector3(randf_range(-1.5, 1.5), randf_range(0.8, 2.0),
				randf_range(-1.5, 1.5)), SpellFx.STYLES.earth.smoke, 1.6, 1.8, 0.5)
	Game.I.audio.sfx("stone_grind", d.pos, 0.9)
	Game.I.audio.sfx("rockfall", d.pos, 0.6, 1.2, 0.1)
	var pd: float = Game.I.player.global_position.distance_to(d.pos)
	vfx.shake = minf(2.0, vfx.shake + maxf(0.0, 0.5 - pd / 40.0))


## Rise (k 0..1 of RISE_T) or sink (dying): moves every block between its buried and its full height.
func _place_rock(d: Dictionary, k: float) -> void:
	var e := 1.0 - (1.0 - k) * (1.0 - k)
	for p in d.parts:
		var h: float = p.top - p.bottom
		(p.part as Node3D).global_position = Vector3(p.x, p.top - h * (1.0 - e), p.z)


## Bodies where a block rises are thrown up onto it (the host pushes; joined wizards get the push).
func launch(d: Dictionary) -> void:
	if Game.I.mp.puppet():
		return
	for a in Game.I.actors:
		if not a.alive:
			continue
		var ap: Vector3 = a.global_position
		for p in d.parts:
			if Vector2(ap.x - p.x, ap.z - p.z).length() < float(p.r) + a.radius * 0.5 and ap.y < float(p.top) + 0.3 and ap.y > float(p.bottom) - 0.5:
				a.knockback(Vector3.UP, 11.0 + (float(p.top) - ap.y) * 2.0)
				break


func crumble_id(id: int) -> void:
	for d in rocks:
		if d.id == id:
			_crumble(d)


func _crumble(d: Dictionary, instant := false) -> void:
	if d.dying > 0.0 and not instant:
		return
	d.dying = 0.001
	for p in d.parts:
		if is_instance_valid(p.body):
			p.body.queue_free()
		Game.I.vfx.debris("rock", Vector3(p.x, p.top - 0.5, p.z), int(5 + p.r * 4.0), 4.0, 0.4, 1.8, Vector3.UP, 1.0)
		Game.I.vfx.smoke(Vector3(p.x, p.top - 0.5, p.z), Vector3(0, 1.0, 0), SpellFx.STYLES.earth.smoke, 2.0, 2.0, 0.5)
	Game.I.audio.sfx("rockfall", d.pos, 0.9)
	_update_blockers()
	if instant:
		d.node.queue_free()
		rocks.erase(d)


func _update_blockers() -> void:
	var list: Array = []
	for d in rocks:
		for p in d.parts:
			# a cross of two wall-like segments, so a walker coming from any side goes around
			for yaw in [0.0, PI * 0.5]:
				list.append({pos = Vector3(p.x, p.bottom + 1.0, p.z), yaw = yaw, length = float(p.r) * 2.0, dying = float(d.dying)})
	react.blockers = list


# ---------------------------------------------------------------- per frame
func tick(dt: float, host: bool) -> void:
	for d in ice.duplicate():
		if d.dying > 0.0:
			d.dying += dt
			var nd: Node3D = d.node
			nd.position.y -= dt * 0.8
			nd.scale = Vector3.ONE * maxf(0.05, 1.0 - d.dying * 1.6)
			if d.dying > 0.6:
				nd.queue_free()
				ice.erase(d)
			continue
		d.t += dt
		d.life -= dt
		if d.life <= CRACK_T and not d.cracked:
			_set_cracked(d, true)
		if d.cracked and randf() < dt * 3.0:
			Game.I.vfx.debris("ice", d.pos + Vector3(randf_range(-d.r, d.r) * 0.6, 0.2, randf_range(-d.r, d.r) * 0.6), 1, 1.5, 0.15, 0.6)
			if randf() < 0.3:
				Game.I.audio.sfx("crunch", d.pos, 0.35, 1.4)
		if randf() < dt * 1.5:
			var a := randf() * TAU
			var rr := sqrt(randf()) * float(d.r)
			Game.I.vfx.smoke(d.pos + Vector3(cos(a) * rr, 0.25, sin(a) * rr), Vector3(0.2, 0.15, 0.1), Color(0.9, 0.95, 1.0), 1.2, 3.0, 0.2)
		# clients break their copy on their own clock too (the host sends a life change when fire melts it)
		if d.life <= 0.0:
			_break_ice(d)
	for d in rocks.duplicate():
		if d.dying > 0.0:
			d.dying += dt
			var k: float = d.dying / CRUMBLE_T
			_place_rock(d, 1.0 - k)
			for p in d.parts:
				(p.part as Node3D).position += Vector3(randf_range(-0.04, 0.04), 0, randf_range(-0.04, 0.04))
			if d.dying >= CRUMBLE_T:
				d.node.queue_free()
				rocks.erase(d)
				_update_blockers()
			continue
		var was: float = d.t
		d.t += dt
		if was < RISE_T:
			_place_rock(d, minf(1.0, d.t / RISE_T))
			if was == 0.0 or (was < RISE_T * 0.5 and d.t >= RISE_T * 0.5):
				launch(d)
		elif d.t > float(d.life) - 0.8:
			# a shiver before it falls
			for p in d.parts:
				(p.part as Node3D).global_position = Vector3(p.x + randf_range(-0.03, 0.03), p.top, p.z + randf_range(-0.03, 0.03))
		if d.t >= float(d.life):
			_crumble(d)


# ---------------------------------------------------------------- meshes
## An ice disc: a ragged round top (frost lighter at the rim) and a short skirt below the water.
func _disc_mesh(r: float, seed_v: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v * 31 + 7
	var n := 40
	var rad := PackedFloat32Array()
	var ph := rng.randf() * TAU
	for i in n:
		var a := float(i) / n * TAU
		rad.append(r * (1.0 + 0.07 * sin(a * 3.0 + ph) + 0.05 * sin(a * 7.0 + ph * 2.0) + rng.randf_range(-0.04, 0.04)))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring := 3
	# top: rings of quads from the middle to the rim (rim slightly lower, lighter frost)
	for k in ring:
		var f0 := float(k) / ring
		var f1 := float(k + 1) / ring
		for i in n:
			var a0 := float(i) / n * TAU
			var a1 := float(i + 1) / n * TAU
			var r00 := rad[i] * f0
			var r01 := rad[(i + 1) % n] * f0
			var r10 := rad[i] * f1
			var r11 := rad[(i + 1) % n] * f1
			var p00 := Vector3(cos(a0) * r00, ICE_TOP - f0 * f0 * 0.04, sin(a0) * r00)
			var p01 := Vector3(cos(a1) * r01, ICE_TOP - f0 * f0 * 0.04, sin(a1) * r01)
			var p10 := Vector3(cos(a0) * r10, ICE_TOP - f1 * f1 * 0.04, sin(a0) * r10)
			var p11 := Vector3(cos(a1) * r11, ICE_TOP - f1 * f1 * 0.04, sin(a1) * r11)
			var c0 := Color(1, 1, 1).lerp(Color(1.25, 1.25, 1.25), f0 * f0)
			var c1 := Color(1, 1, 1).lerp(Color(1.25, 1.25, 1.25), f1 * f1)
			# clockwise seen from above (Godot's front faces): the other way round the top was culled
			# and only the rim showed, with the water through the middle
			for v in [[p00, c0], [p10, c1], [p11, c1], [p00, c0], [p11, c1], [p01, c0]]:
				st.set_color(v[1])
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(v[0].x, v[0].z) * 0.18)
				st.add_vertex(v[0])
	# skirt
	for i in n:
		var a0 := float(i) / n * TAU
		var a1 := float(i + 1) / n * TAU
		var t0 := Vector3(cos(a0) * rad[i], ICE_TOP - 0.04, sin(a0) * rad[i])
		var t1 := Vector3(cos(a1) * rad[(i + 1) % n], ICE_TOP - 0.04, sin(a1) * rad[(i + 1) % n])
		var b0 := Vector3(t0.x * 0.97, -0.35, t0.z * 0.97)
		var b1 := Vector3(t1.x * 0.97, -0.35, t1.z * 0.97)
		var nm := Vector3(cos((a0 + a1) * 0.5), 0.2, sin((a0 + a1) * 0.5)).normalized()
		for v in [t0, b1, b0, t0, t1, b1]:
			st.set_color(Color(0.8, 0.85, 0.9))
			st.set_normal(nm)
			st.set_uv(Vector2(v.x + v.z, v.y) * 0.3)
			st.add_vertex(v)
	return st.commit()


func _ice_mat(cracked: bool) -> StandardMaterial3D:
	var key := "cracked" if cracked else "ice"
	if _ice_mats.has(key):
		return _ice_mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_texture = _ice_tex(cracked)
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(1.0, 1.04, 1.08)
	m.roughness = 0.38 if not cracked else 0.5     # frosted, not a mirror: glossy ice read as water
	m.metallic_specular = 0.6
	m.rim_enabled = true
	m.rim = 0.4
	m.rim_tint = 0.6
	m.clearcoat_enabled = true
	m.clearcoat = 0.35
	m.clearcoat_roughness = 0.15
	var nt := NoiseTexture2D.new()
	nt.width = 256
	nt.height = 256
	nt.seamless = true
	nt.as_normal_map = true
	nt.bump_strength = 2.0
	var nz := FastNoiseLite.new()
	nz.frequency = 0.02
	nz.seed = 41
	nt.noise = nz
	m.normal_enabled = true
	m.normal_texture = nt
	m.normal_scale = 0.4
	m.emission_enabled = true
	m.emission = Color(0.16, 0.24, 0.32)
	_ice_mats[key] = m
	return m


## Ice: pale blue with milky patches, trapped bubbles and white fracture lines (more when cracked).
static func _ice_tex(cracked: bool) -> ImageTexture:
	var S := 256
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var nz := FastNoiseLite.new()
	nz.seed = 9
	nz.frequency = 0.012
	nz.fractal_octaves = 4
	var cell := FastNoiseLite.new()
	cell.noise_type = FastNoiseLite.TYPE_CELLULAR
	cell.seed = 3 if not cracked else 4
	cell.frequency = 0.018 if not cracked else 0.03
	cell.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	var warp := FastNoiseLite.new()
	warp.seed = 17
	warp.frequency = 0.03
	for y in S:
		for x in S:
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var wx := x + warp.get_noise_2d(x, y) * 6.0
			var wy := y + warp.get_noise_2d(y, x) * 6.0
			var edge := cell.get_noise_2d(wx, wy) * 0.5 + 0.5
			var line := smoothstep(0.06 if not cracked else 0.1, 0.0, edge)
			var milk := smoothstep(0.45, 0.8, n)
			var c := Color(0.68, 0.82, 0.92).lerp(Color(0.94, 0.97, 1.0), milk * 0.85)
			if cracked:
				c = c.lerp(Color(0.25, 0.35, 0.42), line * 0.7).lerp(Color(1, 1, 1), line * 0.3)
			else:
				c = c.lerp(Color(1, 1, 1), line * 0.55)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Points of a rough rock column (base at -h, top at 0, a little narrower at the top, nearly flat).
func _rock_points(r: float, h: float, rng: RandomNumberGenerator) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var n := 8
	var ph := rng.randf() * TAU
	for ring in 4:
		var f := float(ring) / 3.0
		var y := -h + h * f
		if ring == 3:
			y = 0.0
		var rr := r * lerpf(1.08, 0.86, f)
		for i in n:
			var a := ph + float(i) / n * TAU + rng.randf_range(-0.15, 0.15)
			var k := rr * rng.randf_range(0.85, 1.1)
			var dy := rng.randf_range(-0.06, 0.02) if ring == 3 else rng.randf_range(-0.2, 0.2) * minf(1.0, h / 3.0)
			pts.append(Vector3(cos(a) * k, y + dy, sin(a) * k))
	# a slightly domed, rough top
	for i in 3:
		var a := rng.randf() * TAU
		pts.append(Vector3(cos(a) * r * 0.3, rng.randf_range(0.02, 0.1), sin(a) * r * 0.3))
	return pts


func _rock_mesh(pts: PackedVector3Array) -> Mesh:
	var sh := ConvexPolygonShape3D.new()
	sh.points = pts
	# the hull's faces, with flat normals (a chiselled look)
	var hull := sh.get_debug_mesh()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := hull.get_faces()
	if faces.size() < 3:
		var bm := CylinderMesh.new()
		return bm
	var center := Vector3.ZERO
	for p in pts:
		center += p
	center /= pts.size()
	for i in range(0, faces.size() - 2, 3):
		var a: Vector3 = faces[i]
		var b: Vector3 = faces[i + 1]
		var c: Vector3 = faces[i + 2]
		var nrm := (b - a).cross(c - a)
		if nrm.length_squared() < 1e-8:
			continue
		nrm = nrm.normalized()
		if nrm.dot((a + b + c) / 3.0 - center) < 0.0:
			var t := b
			b = c
			c = t
			nrm = -nrm
		for v in [a, c, b]:
			st.set_normal(nrm)
			st.add_vertex(v)
	return st.commit()


func _rock_material() -> Material:
	if _rock_mat == null:
		var m: ORMMaterial3D = (Mats.get_mat("rock") as ORMMaterial3D).duplicate()
		m.albedo_color = Color(0.78, 0.72, 0.66)
		_rock_mat = m
	return _rock_mat


# ---------------------------------------------------------------- network and reset
func pack() -> Dictionary:
	var i: Array = []
	for d in ice:
		if d.dying <= 0.0:
			i.append([d.id, d.pos, d.r, d.life])
	var r: Array = []
	for d in rocks:
		if d.dying <= 0.0:
			r.append([d.id, d.blocks, d.life, d.t])
	return {i = i, r = r}


func unpack(st: Dictionary) -> void:
	for x in st.get("i", []):
		if x is Array and x.size() >= 4 and x[1] is Vector3:
			freeze(x[1], float(x[2]), clampf(float(x[3]), 0.1, 60.0), int(x[0]))
	for x in st.get("r", []):
		if x is Array and x.size() >= 4 and x[1] is Array:
			raise(clean_blocks(x[1]), clampf(float(x[2]), 1.0, 60.0), int(x[0]), maxf(float(x[3]), RISE_T))


## Blocks from the network: numbers only, sizes clamped, at most four.
static func clean_blocks(list: Array) -> Array:
	var out: Array = []
	for b in list.slice(0, 4):
		if b is Array and b.size() >= 5:
			var ok := true
			for v in b:
				if not (v is float or v is int):
					ok = false
			if ok:
				var top := float(b[3])
				out.append([float(b[0]), float(b[1]), clampf(float(b[2]), 0.4, 3.0), top, clampf(float(b[4]), top - 8.0, top - 0.3)])
	return out


func clear() -> void:
	for d in ice:
		if is_instance_valid(d.node):
			d.node.queue_free()
	ice.clear()
	for d in rocks:
		if is_instance_valid(d.node):
			d.node.queue_free()
	rocks.clear()
	react.blockers = []
