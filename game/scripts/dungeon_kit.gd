class_name DungeonKit
extends RefCounted
## Builds a generated dungeon layout (dungeon_gen.gd) as real geometry: rooms and corridors with
## the building shader, arched doorways with voussoirs, cloister vaults, cave walls that bulge,
## stairs, pillars, and a hand-tuned prop kit per theme (crypt, caves, ruins). Collision is a
## trimesh of the same shell plus boxes for big props. Every room and corridor is its own node,
## so the runtime can show only the rooms around the party.
##
## Moving parts (door barriers, traps, chests, the portal, the loose wall of a secret room, the
## lids of ambush coffins) are returned in `parts` for dungeon.gd to drive.

const Geo := preload("res://scripts/geo.gd")
const G = preload("res://scripts/dungeon_gen.gd")

var gen: DungeonGen
var theme := "crypt"
var q := 2
var root: Node3D
var body: StaticBody3D
var geo: Geo
var col := PackedVector3Array()
var rng := RandomNumberGenerator.new()
var site: Node3D                 # node of the room or corridor being built
var parts := {
	rooms = [], cors = [], barriers = {}, traps = {}, chests = {}, lids = {}, portal = null, loose = {},
	lights = [], exit_glow = null, drips = [],
}
var _mm := {}                    # mesh key -> Array[Transform3D] for the current site
var _mm_mat := {}

static var _mats := {}
static var _tex := {}


# ================================================================ materials
static func mat(th: String, name: String) -> Material:
	var key := th + ":" + name
	if _mats.has(key):
		return _mats[key]
	var m: Material = _make_mat(th, name)
	_mats[key] = m
	return m


static func _make_mat(th: String, name: String) -> Material:
	match name:
		"wall":
			match th:
				"crypt": return Mats.bld("castle_wall_slates", {uv = 0.36, tint = Color(0.56, 0.54, 0.52), moss = 0.12, streaks = 0.55, grime = 0.9, moss_color = Color(0.16, 0.2, 0.12)})
				"caves": return Mats.bld("rock_face", {uv = 0.2, tint = Color(0.52, 0.47, 0.42), moss = 0.25, streaks = 0.35, grime = 0.6, moss_color = Color(0.13, 0.15, 0.1), nstr = 1.4})
				_: return Mats.bld("castle_wall_varriation", {uv = 0.3, tint = Color(0.62, 0.68, 0.64), moss = 0.95, streaks = 0.85, grime = 0.9, moss_color = Color(0.16, 0.25, 0.14)})
		"ceil":
			match th:
				"crypt": return Mats.bld("castle_wall_varriation", {uv = 0.34, tint = Color(0.45, 0.44, 0.43), moss = 0.0, streaks = 0.2, grime = 0.0})
				"caves": return Mats.bld("rock_face", {uv = 0.18, tint = Color(0.42, 0.39, 0.36), moss = 0.0, streaks = 0.2, grime = 0.0, nstr = 1.4})
				_: return Mats.bld("mossy_rock", {uv = 0.25, tint = Color(0.55, 0.6, 0.55), moss = 0.6, streaks = 0.5, grime = 0.0, moss_color = Color(0.14, 0.22, 0.12)})
		"floor":
			match th:
				"crypt": return Mats.bld("medieval_blocks_02", {uv = 0.42, tint = Color(0.55, 0.53, 0.5), moss = 0.0, streaks = 0.0, grime = 0.6, rough = 0.85})
				"caves": return Mats.bld("rocks_ground_01", {uv = 0.3, tint = Color(0.6, 0.55, 0.5), moss = 0.1, streaks = 0.0, grime = 0.3, rough = 0.9})
				_: return Mats.bld("cobblestone_floor_01", {uv = 0.5, tint = Color(0.62, 0.66, 0.6), moss = 0.7, streaks = 0.0, grime = 0.6, rough = 0.45, moss_color = Color(0.15, 0.24, 0.12)})
		"trim":
			match th:
				"crypt": return Mats.bld("medieval_blocks_03", {uv = 0.45, tint = Color(0.66, 0.63, 0.58), moss = 0.08, streaks = 0.4, wear = 0.35})
				"caves": return Mats.bld("rock_face", {uv = 0.3, tint = Color(0.5, 0.46, 0.42), moss = 0.15, streaks = 0.2, nstr = 1.4})
				_: return Mats.bld("medieval_blocks_03", {uv = 0.45, tint = Color(0.68, 0.72, 0.66), moss = 0.85, streaks = 0.7, wear = 0.3, moss_color = Color(0.16, 0.25, 0.13)})
		"stone_light": return Mats.bld("medieval_blocks_03", {uv = 0.55, tint = Color(0.78, 0.75, 0.7), moss = 0.15 if th != "ruins" else 0.7, streaks = 0.3, wear = 0.5})
		"wood": return Mats.bld("weathered_planks", {uv = 0.6, tint = Color(0.42, 0.34, 0.27), moss = 0.1, streaks = 0.2, wear = 0.3, tv = 0.25})
		"iron": return Mats.bld("metal_plate", {uv = 0.9, tint = Color(0.26, 0.25, 0.25), moss = 0.0, streaks = 0.4, grime = 0.5, metal = 0.85, rough = 0.85})
		"steel": return Mats.plain(Color(0.6, 0.6, 0.62), 0.28, 1.0)
		"bronze": return Mats.plain(Color(0.45, 0.32, 0.18), 0.4, 1.0)
		"gold": return Mats.plain(Color(0.95, 0.72, 0.3), 0.25, 1.0)
		"bone": return Mats.bld("white_plaster_rough_01", {uv = 1.5, tint = Color(0.82, 0.76, 0.62), moss = 0.0, streaks = 0.0, grime = 0.6, tv = 0.25})
		"dark": return Mats.plain(Color(0.015, 0.013, 0.012), 1.0)
		"coal": return Mats.plain(Color(0.08, 0.04, 0.02), 0.9, 0.0, Color(1.0, 0.35, 0.08), 2.5)
		"candle": return Mats.plain(Color(0.88, 0.82, 0.66), 0.6, 0.0, Color(0.5, 0.35, 0.15), 0.25)
		"flame": return Mats.plain(Color(1.0, 0.7, 0.3), 1.0, 0.0, Color(1.0, 0.62, 0.22), 7.0)
		"egg": return Mats.plain(Color(0.78, 0.76, 0.66), 0.45, 0.0, Color(0.35, 0.42, 0.2), 0.12)
		"shroom": return Mats.plain(Color(0.25, 0.7, 0.55), 0.5, 0.0, Color(0.2, 1.0, 0.7), 1.6)
		"stem": return Mats.plain(Color(0.6, 0.62, 0.55), 0.8)
		"root": return Mats.bld("bark_brown_02", {uv = 1.2, tint = Color(0.45, 0.38, 0.3), moss = 0.4, streaks = 0.0, grime = 0.0, moss_color = Color(0.15, 0.22, 0.1)})
		"crystal":
			var c := StandardMaterial3D.new()
			var col := {"crypt": Color(0.5, 1.0, 0.75), "caves": Color(0.55, 0.45, 1.0), "ruins": Color(0.3, 0.95, 0.9)}.get(th, Color(0.5, 0.8, 1.0)) as Color
			c.albedo_color = col.darkened(0.4)
			c.metallic = 0.2
			c.roughness = 0.12
			c.emission_enabled = true
			c.emission = col
			c.emission_energy_multiplier = 2.4
			c.rim_enabled = true
			c.rim = 0.6
			return c
		"rune":
			var r := StandardMaterial3D.new()
			r.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			r.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			r.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			r.albedo_texture = rune_tex()
			r.albedo_color = {"crypt": Color(0.4, 1.0, 0.6), "caves": Color(0.7, 0.4, 1.0), "ruins": Color(0.3, 0.9, 1.0)}.get(th, Color.WHITE) * 1.6
			r.cull_mode = BaseMaterial3D.CULL_DISABLED
			return r
		"web":
			var w := StandardMaterial3D.new()
			w.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			w.albedo_texture = web_tex()
			w.albedo_color = Color(0.72, 0.72, 0.7, 0.55)
			w.cull_mode = BaseMaterial3D.CULL_DISABLED
			w.roughness = 0.6
			w.backlight_enabled = true
			w.backlight = Color(0.4, 0.4, 0.4)
			return w
		"glow":
			var g := StandardMaterial3D.new()
			g.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			g.albedo_color = Color(1.0, 0.92, 0.75) * 3.0
			return g
		"shadow":
			var s := StandardMaterial3D.new()
			s.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			s.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			s.albedo_texture = Fx.soft_dot()
			s.albedo_color = Color(0, 0, 0, 0.0)
			return s
		"water": return water_mat(th)
	return Mats.building(name)


static func water_mat(th: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, specular_schlick_ggx;
uniform sampler2D nmap : hint_normal, repeat_enable, filter_linear_mipmap;
uniform vec3 deep : source_color = vec3(0.02, 0.05, 0.05);
uniform float alpha = 0.86;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 uv = wp.xz * 0.12;
	vec3 n1 = texture(nmap, uv + vec2(TIME * 0.011, TIME * 0.007)).rgb;
	vec3 n2 = texture(nmap, uv * 1.7 - vec2(TIME * 0.009, -TIME * 0.013)).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5));
	NORMAL_MAP_DEPTH = 0.35;
	ALBEDO = deep;
	ROUGHNESS = 0.03;
	SPECULAR = 0.7;
	METALLIC = 0.0;
	ALPHA = alpha;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var nt := NoiseTexture2D.new()
	nt.width = 256
	nt.height = 256
	nt.seamless = true
	nt.as_normal_map = true
	nt.bump_strength = 6.0
	var fn := FastNoiseLite.new()
	fn.frequency = 0.03
	nt.noise = fn
	m.set_shader_parameter("nmap", nt)
	m.set_shader_parameter("deep", Color(0.02, 0.05, 0.045) if th == "ruins" else Color(0.02, 0.03, 0.05))
	return m


## A quarter spider web, drawn in code (corner at the top left).
static func web_tex() -> ImageTexture:
	if _tex.has("web"):
		return _tex.web
	var n := 256
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var r := RandomNumberGenerator.new()
	r.seed = 77
	var rays: Array = []
	var k := 9
	for i in k:
		rays.append(lerpf(0.02, PI / 2.0 - 0.02, float(i) / (k - 1)) + r.randf_range(-0.04, 0.04))
	var plot := func(x: float, y: float, a: float) -> void:
		var ix := int(x)
		var iy := int(y)
		if ix >= 0 and iy >= 0 and ix < n and iy < n:
			var c := img.get_pixel(ix, iy)
			img.set_pixel(ix, iy, Color(1, 1, 1, maxf(c.a, a)))
	for a in rays:
		var len := n * r.randf_range(0.85, 1.0)
		for s in int(len):
			plot.call(cos(a) * s, sin(a) * s, 0.95)
			plot.call(cos(a) * s + 0.6, sin(a) * s + 0.6, 0.5)
	var rad := 14.0
	while rad < n * 0.95:
		for i in k - 1:
			var a0: float = rays[i]
			var a1: float = rays[i + 1]
			var r0 := rad * r.randf_range(0.96, 1.04)
			var r1 := rad * r.randf_range(0.96, 1.04)
			var p0 := Vector2(cos(a0), sin(a0)) * r0
			var p1 := Vector2(cos(a1), sin(a1)) * r1
			var mid := (p0 + p1) * 0.5 * 0.93   # sags toward the corner
			var steps := int(p0.distance_to(p1) * 1.5) + 2
			for s in steps + 1:
				var t := float(s) / steps
				var q := p0.lerp(mid, t).lerp(mid.lerp(p1, t), t)
				plot.call(q.x, q.y, 0.85)
		rad *= 1.0 + r.randf_range(0.09, 0.15)
		rad += 3.0
	img.generate_mipmaps()
	var t2 := ImageTexture.create_from_image(img)
	_tex.web = t2
	return t2


## A rune circle (white on transparent), drawn in code.
static func rune_tex() -> ImageTexture:
	if _tex.has("rune"):
		return _tex.rune
	var n := 512
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var c := Vector2(n, n) * 0.5
	var plot := func(p: Vector2, a: float, w: float) -> void:
		for dx in range(-int(w), int(w) + 1):
			for dy in range(-int(w), int(w) + 1):
				var ix := int(p.x) + dx
				var iy := int(p.y) + dy
				if ix >= 0 and iy >= 0 and ix < n and iy < n:
					var f := clampf(1.0 - Vector2(dx, dy).length() / (w + 0.5), 0.0, 1.0)
					var o := img.get_pixel(ix, iy)
					img.set_pixel(ix, iy, Color(1, 1, 1, maxf(o.a, a * f)))
	var circle := func(r: float, a: float, w: float) -> void:
		var steps := int(TAU * r * 1.2)
		for s in steps:
			var ang := TAU * s / steps
			plot.call(c + Vector2(cos(ang), sin(ang)) * r, a, w)
	circle.call(n * 0.47, 1.0, 2.0)
	circle.call(n * 0.44, 0.8, 1.0)
	circle.call(n * 0.33, 0.9, 1.5)
	circle.call(n * 0.12, 0.8, 1.5)
	# a seven pointed star
	var pts: Array = []
	for i in 7:
		var a2 := -PI / 2.0 + i * TAU / 7.0
		pts.append(c + Vector2(cos(a2), sin(a2)) * n * 0.33)
	for i in 7:
		var p0: Vector2 = pts[i]
		var p1: Vector2 = pts[(i + 3) % 7]
		var steps2 := int(p0.distance_to(p1))
		for s in steps2:
			plot.call(p0.lerp(p1, float(s) / steps2), 0.85, 1.2)
	# glyphs in the outer band
	var r2 := RandomNumberGenerator.new()
	r2.seed = 5
	for i in 28:
		var a3 := i * TAU / 28.0
		var base := c + Vector2(cos(a3), sin(a3)) * n * 0.395
		var tng := Vector2(-sin(a3), cos(a3))
		var nrm := Vector2(cos(a3), sin(a3))
		for sidx in 3:
			var o1 := tng * r2.randf_range(-9, 9) + nrm * r2.randf_range(-13, 13)
			var o2 := tng * r2.randf_range(-9, 9) + nrm * r2.randf_range(-13, 13)
			for s in 16:
				plot.call(base + o1.lerp(o2, s / 15.0), 0.9, 1.0)
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_tex.rune = t
	return t


static func barrier_mat(color: Color, w: float, top: float, spring: float) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform vec4 color : source_color;
uniform float w = 3.2;
uniform float top = 4.2;
uniform float spring = 2.6;
uniform float fade = 1.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 p = vec2((UV.x - 0.5) * w, (1.0 - UV.y) * top);
	if (p.y > spring && length(vec2(p.x, p.y - spring)) > w * 0.5) { discard; }
	float edge = 0.0;
	float dside = w * 0.5 - abs(p.x);
	float darc = p.y > spring ? w * 0.5 - length(vec2(p.x, p.y - spring)) : 9.0;
	edge = 1.0 - smoothstep(0.0, 0.35, min(dside, min(darc, p.y + 0.3)));
	float n = vn(p * 2.2 + vec2(0.0, -TIME * 1.3)) * 0.6 + vn(p * 5.0 + vec2(TIME * 0.7, -TIME * 2.1)) * 0.4;
	float hexes = smoothstep(0.86, 0.98, abs(sin(p.x * 6.0 + sin(p.y * 5.0 + TIME))) * abs(sin(p.y * 6.0 - TIME * 0.6)));
	float a = (0.12 + n * 0.35 + hexes * 0.35 + edge * 0.9) * fade;
	ALBEDO = color.rgb * a * 1.6;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("w", w)
	m.set_shader_parameter("top", top)
	m.set_shader_parameter("spring", spring)
	return m


static func portal_mat(color: Color) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform vec4 color : source_color;
uniform float open = 1.0;
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	if (r > 1.0) { discard; }
	float a = atan(p.y, p.x);
	float sw = sin(a * 5.0 + r * 9.0 - TIME * 3.5) * 0.5 + 0.5;
	float sw2 = sin(a * 3.0 - r * 14.0 + TIME * 2.0) * 0.5 + 0.5;
	float core = smoothstep(0.7, 0.0, r);
	float rim = smoothstep(0.75, 0.97, r) * smoothstep(1.0, 0.95, r);
	float v = (sw * 0.45 + sw2 * 0.3) * smoothstep(1.0, 0.2, r) + core * 0.9 + rim * 2.0;
	ALBEDO = mix(color.rgb, vec3(1.0), core * 0.5) * v * open * 1.4;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("color", color)
	return m


# ================================================================ build
func build(g: DungeonGen, parent: Node3D, quality: int) -> Node3D:
	gen = g
	theme = g.theme
	q = quality
	rng.seed = g.seed_v * 31 + 7
	root = Node3D.new()
	root.name = "Dungeon_" + theme
	parent.add_child(root)
	body = StaticBody3D.new()
	body.name = "Colliders"
	root.add_child(body)
	for r in gen.rooms:
		_begin("Room%d" % r.id)
		_room(r)
		parts.rooms.append(_end())
	for c in gen.cors:
		_begin("Cor%d" % c.id)
		_corridor(c)
		parts.cors.append(_end())
	for t in gen.traps:
		_trap(t)
	return root


func _begin(nm: String) -> void:
	site = Node3D.new()
	site.name = nm
	root.add_child(site)
	geo = Geo.new(rng.randi())
	col = PackedVector3Array()
	_mm = {}


func _end() -> Node3D:
	var th := theme
	geo.commit(site, func(n: String) -> Material: return DungeonKit.mat(th, n), 0.0, true)
	for mi in site.get_children():
		if mi is MeshInstance3D:
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	for key in _mm:
		var xfs: Array = _mm[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _mm_mat[key]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = "mm_" + key
		site.add_child(mmi)
	if not col.is_empty():
		var cs := CollisionShape3D.new()
		var sh := ConcavePolygonShape3D.new()
		sh.backface_collision = true
		sh.set_faces(col)
		cs.shape = sh
		cs.name = site.name
		body.add_child(cs)
	return site


# ---------------------------------------------------------------- primitives
func _quad(m: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, inward: Vector3, collide := true, occl := 1.0) -> void:
	var n := (b - a).cross(d - a)
	if n.length_squared() < 1e-10:
		n = (c - b).cross(a - b)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	if n.dot(inward - (a + c) * 0.5) < 0.0:
		n = -n
	var t := b - a
	t.y = 0.0
	if t.length_squared() < 1e-6 or absf(n.y) > 0.85:
		t = Geo.tangent_for(n, Vector3.RIGHT)
	else:
		t = (t - n * t.dot(n)).normalized()
	geo.poly(m, [a, b, c, d], n, t, occl)
	if collide:
		col.append_array([a, b, c, a, c, d])


func _tri(m: String, a: Vector3, b: Vector3, c: Vector3, inward: Vector3, collide := true) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	if n.dot(inward - (a + b + c) / 3.0) < 0.0:
		n = -n
	geo.poly(m, [a, b, c], n, Geo.tangent_for(n, Vector3.RIGHT))
	if collide:
		col.append_array([a, b, c])


func _cbox(xf: Transform3D, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	cs.transform = xf
	body.add_child(cs)


func _ccyl(pos: Vector3, r: float, h: float) -> void:
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r
	sh.height = h
	cs.shape = sh
	cs.position = pos + Vector3(0, h / 2.0, 0)
	body.add_child(cs)


## Box from its bottom center, with yaw (and optional tilt), into the merged site mesh.
func _box(m: String, pos: Vector3, size: Vector3, yaw := 0.0, bev := 0.04, rx := 0.0, rz := 0.0) -> void:
	geo.boxb(m, pos, size, yaw, bev, rx, rz)


func _mesh_inst(key: String, mesh: Mesh, xf: Transform3D) -> void:
	if not _mm.has(key):
		_mm[key] = []
		_mm_mat[key] = mesh
	_mm[key].append(xf)


func _model(file: String, xf: Transform3D) -> void:
	_mesh_inst(file, Mats.merged_mesh("res://assets/models/%s.glb" % file), xf)


func R(a: float, b: float) -> float:
	return rng.randf_range(a, b)


func _noise3(p: Vector3) -> float:
	return gen.noise.get_noise_3d(p.x, p.y, p.z)


# ---------------------------------------------------------------- rooms
func _room(r: Dictionary) -> void:
	var y0: float = r.c.y
	geo.ground = y0
	geo.grime_h = 1.4
	var cave: bool = r.shape == "cave"
	var pts: Array = r.bnd[0]
	var gap: Array = r.bnd[1]
	var amp: Array = r.bnd[2]
	var n := pts.size()
	var H: float = r.H
	var rows: Array = [0.0, G.DOOR_TOP]
	var hh := G.DOOR_TOP
	while hh < H - 0.05:
		hh = minf(H, hh + (1.5 if cave else 2.4))
		rows.append(hh)
	var c2 := Vector2(r.c.x, r.c.z)
	var grid: Array = []
	for i in n:
		var p: Vector2 = pts[i]
		var radial := (p - c2).normalized()
		var column: Array = []
		for k in rows.size():
			var h: float = rows[k]
			var d := 0.0
			if cave:
				var env := smoothstep(0.0, 2.2, h)
				d = float(amp[i]) * env * (_noise3(Vector3(p.x, y0 + h, p.y) * 0.9) * 2.4 + 0.5)
			column.append(Vector3(p.x + radial.x * d, y0 + h, p.y + radial.y * d))
		grid.append(column)
	var wall_m := "wall"
	# walls
	for i in n:
		var j := (i + 1) % n
		for k in rows.size() - 1:
			if int(gap[i]) >= 0 and float(rows[k + 1]) <= G.DOOR_TOP + 0.01:
				continue
			var inward := Vector3(r.c.x, y0 + (rows[k] + rows[k + 1]) * 0.5, r.c.z)
			_quad(wall_m, grid[i][k], grid[j][k], grid[j][k + 1], grid[i][k + 1], inward)
	# door arches: fill above the round arch inside the square hole
	for i in n:
		if int(gap[i]) < 0:
			continue
		var dr: Dictionary = r.doors[int(gap[i])]
		_door_arch(pts[i], pts[(i + 1) % n], y0, -(dr.n as Vector3), wall_m, not cave and not dr.secret)
		if dr.secret:
			_loose_wall(r, dr, pts[i], pts[(i + 1) % n], y0)
	# floor
	_cap("floor", r.poly, y0, true)
	# ceiling
	var top: Array = []
	for i in n:
		top.append(grid[i][rows.size() - 1])
	_ceiling(r, top)
	# decoration and lights per theme
	match theme:
		"crypt": _crypt_room(r, pts, gap)
		"caves": _cave_room(r, pts, gap)
		_: _ruin_room(r, pts, gap)
	for pl in r.pillars:
		_pillar(r, pl)
	if not r.chest.is_empty() and not r.chest.get("boss", false):
		_chest(r.id, r.chest.pos, r.chest.yaw, r.chest.get("rich", false))
	if r.kind == "boss":
		_arena(r)
	if r.kind == "start":
		_start_hall(r)
	for a in r.ambush:
		_ambush_prop(r, a)
	if r.water > 0.0:
		_water(r)


func _cap(m: String, poly: PackedVector2Array, y: float, up: bool) -> void:
	var idx := Geometry2D.triangulate_polygon(poly)
	var nrm := Vector3.UP if up else Vector3.DOWN
	for t in range(0, idx.size(), 3):
		var a := Vector3(poly[idx[t]].x, y, poly[idx[t]].y)
		var b := Vector3(poly[idx[t + 1]].x, y, poly[idx[t + 1]].y)
		var c := Vector3(poly[idx[t + 2]].x, y, poly[idx[t + 2]].y)
		geo.poly(m, [a, b, c], nrm, Vector3.RIGHT)
		col.append_array([a, b, c])


func _ceiling(r: Dictionary, top: Array) -> void:
	var y0: float = r.c.y
	var H: float = r.H
	var ctr := Vector3(r.c.x, y0 + H, r.c.z)
	var m := "ceil"
	if r.ceil == "flat" or r.rise <= 0.05:
		var poly := PackedVector2Array()
		for p in top:
			poly.append(Vector2(p.x, p.z))
		_cap(m, poly, y0 + H, false)
		return
	var cave: bool = r.ceil == "cave"
	var K := 5 if not cave else 6
	var rings: Array = [top]
	for k in range(1, K + 1):
		var th := float(k) / K * (PI / 2.0) * 0.92
		var s := cos(th)
		var up: float = r.rise * sin(th) / sin(PI / 2.0 * 0.92)
		var ring: Array = []
		for p in top:
			var v: Vector3 = ctr + (p - ctr) * s
			v.y = y0 + H + up
			if cave:
				v.y += _noise3(v * 0.7) * 1.2 * s
			ring.append(v)
		rings.append(ring)
	var n := top.size()
	for k in K:
		var ra: Array = rings[k]
		var rb: Array = rings[k + 1]
		for i in n:
			var j := (i + 1) % n
			_quad(m, ra[i], ra[j], rb[j], rb[i], ctr + Vector3(0, -2.0, 0), true)
	var last: Array = rings[K]
	var apex: Vector3 = ctr + Vector3(0, r.rise + (0.4 if cave else 0.15), 0)
	for i in n:
		_tri(m, last[i], last[(i + 1) % n], apex, ctr + Vector3(0, -3.0, 0), true)
	r.dome = rings


## Fill the corners of a square door hole above a round arch, and a ring of voussoirs.
func _door_arch(pa: Vector2, pb: Vector2, y0: float, inward: Vector3, m: String, frame: bool) -> void:
	var a := Vector3(pa.x, y0, pa.y)
	var b := Vector3(pb.x, y0, pb.y)
	var along := (b - a).normalized()
	var mid := (a + b) * 0.5
	var hw := G.DOOR_W / 2.0
	var segs := 10
	var into := mid + inward * 3.0 + Vector3(0, G.SPRING, 0)
	for s in segs:
		var f0 := PI - PI * s / segs
		var f1 := PI - PI * (s + 1) / segs
		var p0 := mid + along * cos(f0) * hw + Vector3(0, G.SPRING + sin(f0) * hw, 0)
		var p1 := mid + along * cos(f1) * hw + Vector3(0, G.SPRING + sin(f1) * hw, 0)
		var t0 := Vector3(p0.x, y0 + G.DOOR_TOP, p0.z)
		var t1 := Vector3(p1.x, y0 + G.DOOR_TOP, p1.z)
		if p0.distance_to(t0) < 0.01:
			_tri(m, p0, p1, t1, into, false)
		elif p1.distance_to(t1) < 0.01:
			_tri(m, p0, p1, t0, into, false)
		else:
			_quad(m, p0, p1, t1, t0, into, false)
	if not frame:
		return
	# voussoirs and jambs stand a little proud of the wall
	var yaw := atan2(along.x, along.z) - PI / 2.0
	var bs := Basis(Vector3.UP, yaw)
	var nv := 9
	for s in nv:
		var f := PI - PI * (s + 0.5) / nv
		var c := mid + along * cos(f) * (hw + 0.24) + Vector3(0, G.SPRING + sin(f) * (hw + 0.24), 0) + inward * 0.06
		var radial := along * cos(f) + Vector3.UP * sin(f)
		var tang := along * -sin(f) + Vector3.UP * cos(f)
		var big := s == nv / 2
		var xf := Transform3D(Basis(tang, radial, tang.cross(radial)).orthonormalized(), c)
		geo.box("trim", xf, Vector3(0.5 if not big else 0.62, 0.46 if not big else 0.7, 0.3 if not big else 0.4), 0.04)
	for sd in [-1.0, 1.0]:
		var jp: Vector3 = mid + along * sd * (hw + 0.24) + inward * 0.06
		for k in 3:
			var hgt := G.SPRING / 3.0
			geo.box("trim", Transform3D(bs, jp + Vector3(0, hgt * (k + 0.5), 0)), Vector3(0.5 if k % 2 == 0 else 0.42, hgt - 0.02, 0.3), 0.04)
		# impost block at the spring line
		geo.box("trim", Transform3D(bs, jp + Vector3(0, G.SPRING - 0.05, 0) + inward * 0.04), Vector3(0.66, 0.16, 0.38), 0.03)


# ---------------------------------------------------------------- crypt
func _crypt_room(r: Dictionary, pts: Array, gap: Array) -> void:
	var y0: float = r.c.y
	var H: float = r.H
	var ctr := Vector3(r.c.x, y0 + 1.0, r.c.z)
	_trims(r, pts, gap, "trim")
	# pilasters at the corners of the polygon and ribs up the vault
	_corner_ribs(r, "trim")
	var e: Vector2 = r.ext
	var light: String = r.light
	var k: String = r.kind
	# sarcophagi in the middle of rotundas, rows of coffins in halls, bones everywhere
	if k != "start" and k != "boss":
		if r.shape in ["oct", "circle"] and k != "treasure" and k != "secret":
			_sarcophagus(r.c, R(0, PI), true)
		elif r.shape == "cross":
			_sarcophagus(r.c + Vector3(0, 0, 0), 0.0 if e.x > e.y else PI / 2.0, true)
	_bones(r, 6 + rng.randi_range(0, 6))
	_webs(r, pts, gap, 3)
	_rubble(r, rng.randi_range(1, 3))
	_chains(r, rng.randi_range(1, 3))
	_lights(r, pts, gap, light)


func _trims(r: Dictionary, pts: Array, gap: Array, m: String) -> void:
	var y0: float = r.c.y
	var H: float = r.H
	var n := pts.size()
	for i in n:
		if int(gap[i]) >= 0:
			continue
		var a2: Vector2 = pts[i]
		var b2: Vector2 = pts[(i + 1) % n]
		var a := Vector3(a2.x, y0, a2.y)
		var b := Vector3(b2.x, y0, b2.y)
		var ln := a.distance_to(b)
		if ln < 0.05:
			continue
		var along := (b - a) / ln
		var inward := Vector3(r.c.x - (a.x + b.x) * 0.5, 0, r.c.z - (a.z + b.z) * 0.5)
		var nrm := Vector3(-along.z, 0, along.x)
		if nrm.dot(inward) < 0.0:
			nrm = -nrm
		var yaw := atan2(along.x, along.z) - PI / 2.0
		var mid := (a + b) * 0.5
		# plinth and cornice
		_box(m, mid + nrm * 0.12, Vector3(ln + 0.02, 0.42, 0.26), yaw, 0.03)
		_box(m, mid + nrm * 0.16 + Vector3(0, H - 0.34, 0), Vector3(ln + 0.02, 0.24, 0.34), yaw, 0.03)
		_box(m, mid + nrm * 0.08 + Vector3(0, H - 0.1, 0), Vector3(ln + 0.02, 0.1, 0.2), yaw, 0.02)


func _corner_ribs(r: Dictionary, m: String) -> void:
	var y0: float = r.c.y
	var H: float = r.H
	var poly: PackedVector2Array = r.poly
	for i in poly.size():
		var p := poly[i]
		var prv := poly[(i - 1 + poly.size()) % poly.size()]
		var nxt := poly[(i + 1) % poly.size()]
		var e1 := (p - prv).normalized()
		var e2 := (nxt - p).normalized()
		if absf(e1.cross(e2)) < 0.05:
			continue
		var inward2 := (Vector2(r.c.x, r.c.z) - p).normalized()
		var convex := e1.cross(e2) * (1.0 if not Geometry2D.is_polygon_clockwise(poly) else -1.0) > 0.0
		var pos := Vector3(p.x, y0, p.y) + Vector3(inward2.x, 0, inward2.y) * (0.28 if convex else -0.05)
		var yaw := atan2(inward2.x, inward2.y)
		_box(m, pos, Vector3(0.62, H - 0.3, 0.42), yaw, 0.04)
		_box(m, pos, Vector3(0.82, 0.55, 0.6), yaw, 0.04)
		_box(m, pos + Vector3(0, H - 0.75, 0), Vector3(0.82, 0.4, 0.58), yaw, 0.04)
		# a rib up the vault from this corner (crypt and ruins domes)
		if r.ceil == "dome" and r.has("dome") and convex:
			var rings: Array = r.dome
			var idx := _nearest_top(r, Vector3(p.x, y0 + H, p.y))
			if idx < 0:
				continue
			for k in rings.size() - 1:
				var q0: Vector3 = rings[k][idx]
				var q1: Vector3 = rings[k + 1][idx]
				var d := q1 - q0
				var c := (q0 + q1) * 0.5 + (Vector3(r.c.x, c_y(r), r.c.z) - (q0 + q1) * 0.5).normalized() * 0.12
				var bs := Basis.looking_at(d.normalized(), Vector3.UP if absf(d.normalized().y) < 0.98 else Vector3.RIGHT)
				geo.box(m, Transform3D(bs, c), Vector3(0.36, 0.26, d.length() + 0.12), 0.03)


func c_y(r: Dictionary) -> float:
	return float(r.c.y) + float(r.H) * 0.5


func _nearest_top(r: Dictionary, p: Vector3) -> int:
	if not r.has("dome"):
		return -1
	var top: Array = r.dome[0]
	var best := -1
	var bd := 1.2
	for i in top.size():
		var d: float = (top[i] as Vector3).distance_to(p)
		if d < bd:
			bd = d
			best = i
	return best


func _sarcophagus(p: Vector3, yaw: float, lid := true) -> void:
	var bs := Basis(Vector3.UP, yaw)
	_box("trim", p, Vector3(2.7, 0.22, 1.35), yaw, 0.04)
	_box("stone_light", p + Vector3(0, 0.22, 0), Vector3(2.4, 0.78, 1.05), yaw, 0.05)
	# carved panels
	for s in [-1.0, 1.0]:
		for k in 3:
			var off := bs * Vector3(-0.75 + k * 0.75, 0.42, s * 0.53)
			_box("trim", p + off, Vector3(0.5, 0.4, 0.04), yaw, 0.01)
	if lid:
		_box("stone_light", p + Vector3(0, 1.0, 0), Vector3(2.55, 0.18, 1.2), yaw, 0.05)
		_box("stone_light", p + Vector3(0, 1.18, 0), Vector3(2.35, 0.08, 1.0), yaw, 0.03)
		# effigy: body, hands and head
		_box("stone_light", p + bs * Vector3(-0.15, 1.26, 0), Vector3(1.5, 0.18, 0.52), yaw, 0.08)
		_box("stone_light", p + bs * Vector3(0.25, 1.42, 0), Vector3(0.26, 0.1, 0.22), yaw, 0.04)
		geo.lathe("stone_light", Transform3D(bs, p + bs * Vector3(0.85, 1.38, 0)), [Vector2(0.0, -0.13), Vector2(0.15, -0.08), Vector2(0.17, 0.02), Vector2(0.12, 0.12), Vector2(0.0, 0.16)], 10)
	_cbox(Transform3D(bs, p + Vector3(0, 0.6, 0)), Vector3(2.55, 1.2, 1.25))


func _bones(r: Dictionary, n: int) -> void:
	var y0: float = r.c.y
	for i in n:
		var p := _wall_spot(r, R(0.6, 1.4))
		if p == Vector3.INF:
			continue
		# a little pile: skull plus a few long bones
		_skull(p + Vector3(R(-0.2, 0.2), 0, R(-0.2, 0.2)), R(0, TAU))
		for k in rng.randi_range(2, 5):
			var bp := p + Vector3(R(-0.6, 0.6), 0.04, R(-0.6, 0.6))
			_bone(bp, R(0, TAU), R(0.32, 0.48))


func _skull(p: Vector3, yaw: float) -> void:
	var bs := Basis(Vector3.UP, yaw)
	geo.lathe("bone", Transform3D(bs.rotated(bs.x, -0.25), p + Vector3(0, 0.11, 0)),
		[Vector2(0.0, -0.1), Vector2(0.075, -0.09), Vector2(0.105, -0.02), Vector2(0.11, 0.04), Vector2(0.08, 0.1), Vector2(0.0, 0.125)], 9)
	geo.box("bone", Transform3D(bs, p + bs * Vector3(0, 0.03, -0.07)), Vector3(0.12, 0.06, 0.08), 0.02)
	for s in [-1.0, 1.0]:
		geo.box("dark", Transform3D(bs, p + bs * Vector3(s * 0.04, 0.12, -0.1)), Vector3(0.045, 0.04, 0.02), 0.005)


func _bone(p: Vector3, yaw: float, ln: float) -> void:
	var bs := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, PI / 2.0 + R(-0.15, 0.15))
	geo.lathe("bone", Transform3D(bs, p + Vector3(0, 0.03, 0)),
		[Vector2(0.0, -ln / 2.0), Vector2(0.032, -ln / 2.0 + 0.01), Vector2(0.034, -ln / 2.0 + 0.05), Vector2(0.018, -ln / 2.0 + 0.09),
		Vector2(0.016, ln / 2.0 - 0.09), Vector2(0.034, ln / 2.0 - 0.05), Vector2(0.032, ln / 2.0 - 0.01), Vector2(0.0, ln / 2.0)], 6)


## A free spot near a wall (inside the room, d meters from the wall), or INF.
func _wall_spot(r: Dictionary, d: float) -> Vector3:
	var poly: PackedVector2Array = r.poly
	for t in 20:
		var i := rng.randi_range(0, poly.size() - 1)
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var p := a.lerp(b, R(0.15, 0.85))
		var inw := (Vector2(r.c.x, r.c.z) - p).normalized()
		p += inw * d
		var ok := Geometry2D.is_point_in_polygon(p, poly)
		for dr in r.doors:
			if Vector2(dr.p.x, dr.p.z).distance_to(p) < 3.4:
				ok = false
		for pl in r.pillars:
			if Vector2(pl.x, pl.z).distance_to(p) < 1.4:
				ok = false
		if not r.chest.is_empty() and Vector2(r.chest.pos.x, r.chest.pos.z).distance_to(p) < 1.8:
			ok = false
		if ok:
			return Vector3(p.x, r.c.y, p.y)
	return Vector3.INF


func _webs(r: Dictionary, pts: Array, gap: Array, n: int) -> void:
	var poly: PackedVector2Array = r.poly
	var y0: float = r.c.y
	var H: float = r.H
	var made := 0
	for i in poly.size():
		if made >= n:
			break
		if rng.randf() < 0.45:
			continue
		var p := poly[i]
		var prv := poly[(i - 1 + poly.size()) % poly.size()]
		var nxt := poly[(i + 1) % poly.size()]
		var e1 := (prv - p).normalized()
		var e2 := (nxt - p).normalized()
		if absf(e1.cross(e2)) < 0.2:
			continue
		var s := R(1.4, 2.6)
		# web spanning the corner just under the cornice
		var top := y0 + H - 0.3
		var a := Vector3(p.x, top, p.y)
		var b := Vector3(p.x + e1.x * s, top, p.y + e1.y * s)
		var c := Vector3(p.x + e2.x * s, top, p.y + e2.y * s)
		var d := Vector3(p.x, top - s * 0.9, p.y)
		_web_quad(a, b, c, d)
		made += 1


## A web stretched over a corner: corner a, two points along the walls (b, c) and one down (d).
func _web_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mid := (b + c) * 0.5 + (d - a) * 0.3
	# corner at UV (0,0): fan of two triangles so the web sags toward the room
	var quads := [[a, b, mid, Vector2(0, 0), Vector2(1, 0), Vector2(0.8, 0.8)], [a, mid, c, Vector2(0, 0), Vector2(0.8, 0.8), Vector2(0, 1)],
		[a, c, d, Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)], [a, d, b, Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]]
	for qd in quads:
		var n: Vector3 = ((qd[1] as Vector3) - (qd[0] as Vector3)).cross((qd[2] as Vector3) - (qd[0] as Vector3)).normalized()
		for k in 3:
			st.set_normal(n)
			st.set_uv(qd[3 + k])
			st.add_vertex(qd[k])
	mi.mesh = st.commit()
	mi.material_override = DungeonKit.mat(theme, "web")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(mi)


func _rubble(r: Dictionary, n: int) -> void:
	for i in n:
		var p := _wall_spot(r, R(0.5, 1.2))
		if p == Vector3.INF:
			continue
		for k in rng.randi_range(5, 10):
			var s := R(0.18, 0.55)
			var q2 := p + Vector3(R(-1.0, 1.0), 0, R(-1.0, 1.0)) * (1.2 - s)
			_box("trim" if theme != "caves" else "wall", q2 + Vector3(0, -s * 0.2, 0), Vector3(s * R(0.8, 1.6), s, s * R(0.8, 1.4)), R(0, TAU), 0.04, R(-0.4, 0.4), R(-0.4, 0.4))
		if rng.randf() < 0.6:
			_model(["rock_moss_set_01", "rock_07", "boulder_01"][rng.randi() % 3] if theme != "crypt" else "rock_07",
				Transform3D(Basis(Vector3.UP, R(0, TAU)).scaled(Vector3.ONE * R(0.5, 0.9)), p + Vector3(R(-0.6, 0.6), -0.1, R(-0.6, 0.6))))


func _chains(r: Dictionary, n: int) -> void:
	var tm := TorusMesh.new()
	tm.inner_radius = 0.035
	tm.outer_radius = 0.07
	tm.rings = 8
	tm.ring_segments = 5
	tm.material = DungeonKit.mat(theme, "iron") if theme != "crypt" else Mats.building("b_iron")
	for i in n:
		var p := _wall_spot(r, R(1.5, 3.5))
		if p == Vector3.INF:
			continue
		var top: float = r.c.y + _ceil_h(r, p)
		var len := R(1.5, minf(4.5, r.H - 2.2))
		var links := int(len / 0.1)
		for k in links:
			var y := top - k * 0.1
			var sway := Vector3(sin(k * 0.13) * 0.02, 0, 0)
			var bs := Basis(Vector3.RIGHT, PI / 2.0) if k % 2 == 0 else Basis(Vector3.UP, PI / 2.0) * Basis(Vector3.RIGHT, PI / 2.0)
			_mesh_inst("chain", tm, Transform3D(bs, p + sway + Vector3(0, y - r.c.y, 0)))
		# a hook or a manacle at the end
		var endp: Vector3 = p + Vector3(0, top - r.c.y - len - 0.08, 0)
		geo.box("iron", Transform3D(Basis(), endp), Vector3(0.18, 0.06, 0.18), 0.02)


## Height of the ceiling above the floor at p (dome aware).
func _ceil_h(r: Dictionary, p: Vector3) -> float:
	if r.ceil == "flat" or r.rise <= 0.05:
		return r.H
	var f := clampf(Vector2(p.x - r.c.x, p.z - r.c.z).length() / maxf(1.0, minf(r.ext.x, r.ext.y)), 0.0, 1.0)
	return r.H + r.rise * sqrt(maxf(0.0, 1.0 - f * f)) * 0.92


# ---------------------------------------------------------------- caves
func _cave_room(r: Dictionary, pts: Array, gap: Array) -> void:
	var k: String = r.kind
	# stalactites and stalagmites
	var nst := rng.randi_range(6, 12) if k != "start" else 4
	for i in nst:
		var p := _wall_spot(r, R(0.8, 3.0))
		if p == Vector3.INF:
			continue
		var h := R(0.6, 2.2)
		_spike_rock(p, h, R(0.25, 0.6), true)
		var p2 := _wall_spot(r, R(1.0, 4.0))
		if p2 != Vector3.INF:
			_spike_rock(p2 + Vector3(0, _ceil_h(r, p2) - 0.2, 0), R(0.6, 2.4), R(0.2, 0.5), false)
	# boulders along the walls hide the straight floor edge
	for i in rng.randi_range(5, 9):
		var p3 := _wall_spot(r, R(0.2, 0.9))
		if p3 == Vector3.INF:
			continue
		_model(["rock_moss_set_02", "boulder_01", "namaqualand_boulder_02", "rock_07"][rng.randi() % 4],
			Transform3D(Basis(Vector3.UP, R(0, TAU)).scaled(Vector3.ONE * R(0.6, 1.4)), p3 + Vector3(0, -0.15, 0)))
	_bones(r, rng.randi_range(2, 6))
	# webs between walls and over corners; egg sacs and cocoons
	var poly: PackedVector2Array = r.poly
	for i in rng.randi_range(3, 6):
		var p4 := _wall_spot(r, 0.1)
		if p4 == Vector3.INF:
			continue
		var top: float = r.c.y + minf(r.H, _ceil_h(r, p4)) - 0.4
		var inw := (Vector3(r.c.x, p4.y, r.c.z) - p4).normalized()
		var sd := Vector3(-inw.z, 0, inw.x)
		var s := R(2.0, 3.5)
		_web_quad(Vector3(p4.x, top, p4.z), Vector3(p4.x, top, p4.z) + sd * s, Vector3(p4.x, top, p4.z) - sd * s,
			Vector3(p4.x, top - s, p4.z) + inw * s * 0.5)
	for i in rng.randi_range(1, 3):
		var p5 := _wall_spot(r, R(0.4, 1.0))
		if p5 == Vector3.INF:
			continue
		for e in rng.randi_range(4, 9):
			var s2 := R(0.18, 0.38)
			geo.lathe("egg", Transform3D(Basis(), p5 + Vector3(R(-0.5, 0.5), s2 * 0.8, R(-0.5, 0.5))),
				[Vector2(0, -s2), Vector2(s2 * 0.7, -s2 * 0.6), Vector2(s2, 0), Vector2(s2 * 0.7, s2 * 0.75), Vector2(0, s2 * 1.1)], 9)
	if rng.randf() < 0.6:
		var p6 := _wall_spot(r, R(1.0, 2.0))
		if p6 != Vector3.INF:
			_cocoon(p6 + Vector3(0, _ceil_h(r, p6) - 2.4, 0))
	if r.light == "fungus" or rng.randf() < 0.4:
		for i in rng.randi_range(2, 4):
			var p7 := _wall_spot(r, R(0.4, 1.2))
			if p7 != Vector3.INF:
				_mushrooms(p7)
	_lights(r, pts, gap, r.light)


func _spike_rock(p: Vector3, h: float, rad: float, up: bool) -> void:
	var prof: Array = []
	var n := 6
	for k in n + 1:
		var f := float(k) / n
		var rr := rad * pow(1.0 - f, 1.3) * (1.0 + 0.15 * sin(k * 2.3 + p.x))
		prof.append(Vector2(maxf(rr, 0.0), f * h * (1.0 if up else -1.0)))
	if not up:
		prof.reverse()
	geo.lathe("wall", Transform3D(Basis(Vector3.UP, R(0, TAU)), p + Vector3(0, -0.05 if up else 0.05, 0)), prof, 7)
	if up and h > 1.2:
		_ccyl(p, rad * 0.7, h * 0.6)


func _cocoon(p: Vector3) -> void:
	var prof := [Vector2(0, -0.95), Vector2(0.18, -0.8), Vector2(0.28, -0.3), Vector2(0.3, 0.2), Vector2(0.22, 0.7), Vector2(0.08, 0.95), Vector2(0.02, 1.6)]
	geo.lathe("egg", Transform3D(Basis(Vector3.FORWARD, R(-0.1, 0.1)), p), prof, 10)


func _mushrooms(p: Vector3) -> void:
	for i in rng.randi_range(4, 8):
		var s := R(0.12, 0.35)
		var q2 := p + Vector3(R(-0.6, 0.6), 0, R(-0.6, 0.6))
		geo.lathe("stem", Transform3D(Basis(), q2), [Vector2(s * 0.25, 0), Vector2(s * 0.2, s * 1.2)], 6)
		geo.lathe("shroom", Transform3D(Basis(), q2 + Vector3(0, s * 1.2, 0)), [Vector2(s * 0.2, 0), Vector2(s, s * 0.1), Vector2(s * 0.85, s * 0.35), Vector2(0, s * 0.5)], 8)
	var l := _light(p + Vector3(0, 0.6, 0), Color(0.3, 1.0, 0.75), 0.9, 4.5, false)
	l.light_volumetric_fog_energy = 2.0


# ---------------------------------------------------------------- ruins
func _ruin_room(r: Dictionary, pts: Array, gap: Array) -> void:
	_trims(r, pts, gap, "trim")
	_corner_ribs(r, "trim")
	_rubble(r, rng.randi_range(2, 5))
	_roots(r, rng.randi_range(2, 5))
	_bones(r, rng.randi_range(1, 3))
	# fallen column drums and a collapsed corner
	if r.kind != "start" and rng.randf() < 0.7:
		var p := _wall_spot(r, R(1.5, 3.0))
		if p != Vector3.INF:
			for k in 3:
				var yaw := R(0, TAU)
				geo.lathe("trim", Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.FORWARD, PI / 2.0), p + Vector3(R(-1.0, 1.0) + k * 0.9, 0.45, R(-1.0, 1.0))),
					[Vector2(0.45, -0.4), Vector2(0.45, 0.4)], 12)
			_ccyl(p, 1.0, 0.9)
	if r.kind != "boss" and r.kind != "start":
		for i in rng.randi_range(0, 2):
			var p2 := _wall_spot(r, R(0.6, 1.6))
			if p2 != Vector3.INF:
				_model(["wooden_crate_01", "barrel_01", "wine_barrel_01"][rng.randi() % 3], Transform3D(Basis(Vector3.UP, R(0, TAU)).rotated(Vector3.FORWARD, R(-0.3, 0.3) if rng.randf() < 0.3 else 0.0), p2))
	_lights(r, pts, gap, r.light)


func _roots(r: Dictionary, n: int) -> void:
	for i in n:
		var p := _wall_spot(r, R(0.4, 2.5))
		if p == Vector3.INF:
			continue
		var top: float = r.c.y + _ceil_h(r, p)
		var strands := rng.randi_range(2, 5)
		for s in strands:
			var cur := Vector3(p.x + R(-0.6, 0.6), top + 0.2, p.z + R(-0.6, 0.6))
			var rad := R(0.05, 0.11)
			var len := R(1.2, minf(4.0, r.H - 1.5))
			var segs := 5
			var dirv := Vector3(R(-0.3, 0.3), -1.0, R(-0.3, 0.3)).normalized()
			for k in segs:
				var seg_len := len / segs
				var nxt := cur + dirv * seg_len
				var d := nxt - cur
				var bs := Basis.looking_at(d.normalized(), Vector3.RIGHT if absf(d.normalized().y) > 0.95 else Vector3.UP) * Basis(Vector3.RIGHT, PI / 2.0)
				var r0 := rad * (1.0 - float(k) / segs)
				var r1 := rad * (1.0 - float(k + 1) / segs) + 0.005
				geo.lathe("root", Transform3D(bs, (cur + nxt) * 0.5), [Vector2(r0, seg_len * 0.5 + 0.02), Vector2(r1, -seg_len * 0.5)], 5)
				cur = nxt
				dirv = (dirv + Vector3(R(-0.35, 0.35), 0, R(-0.35, 0.35))).normalized()


func _water(r: Dictionary) -> void:
	var y: float = r.c.y + r.water
	var mi := MeshInstance3D.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var poly: PackedVector2Array = r.poly
	var idx := Geometry2D.triangulate_polygon(poly)
	for t in range(0, idx.size(), 3):
		for k in [0, 2, 1]:
			var p := poly[idx[t + k]]
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(p.x, p.y) * 0.1)
			st.add_vertex(Vector3(p.x, y, p.y))
	st.generate_tangents()
	mi.mesh = st.commit()
	mi.material_override = DungeonKit.mat(theme, "water")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.name = "Water"
	site.add_child(mi)
	# a few drips into the pool
	for i in 3:
		var p2 := _wall_spot(r, R(1.5, 4.0))
		if p2 != Vector3.INF:
			parts.drips.append({pos = Vector3(p2.x, r.c.y + _ceil_h(r, p2) - 0.2, p2.z), floor = y, room = r.id, t = R(0.0, 3.0)})


# ---------------------------------------------------------------- pillars
func _pillar(r: Dictionary, p: Vector3) -> void:
	var top := _ceil_h(r, p)
	match theme:
		"crypt":
			var yaw := 0.0 if r.shape in ["rect", "cross"] else atan2(p.x - r.c.x, p.z - r.c.z)
			_box("trim", p, Vector3(1.3, 0.5, 1.3), yaw, 0.05)
			_box("trim", p + Vector3(0, 0.5, 0), Vector3(1.1, 0.18, 1.1), yaw, 0.04)
			_box("stone_light", p + Vector3(0, 0.68, 0), Vector3(0.82, top - 1.4, 0.82), yaw, 0.06)
			_box("trim", p + Vector3(0, top - 0.72, 0), Vector3(1.05, 0.22, 1.05), yaw, 0.04)
			_box("trim", p + Vector3(0, top - 0.5, 0), Vector3(1.3, 0.5, 1.3), yaw, 0.05)
			_cbox(Transform3D(Basis(Vector3.UP, yaw), p + Vector3(0, top / 2.0, 0)), Vector3(1.0, top, 1.0))
			# a sconce on the pillar facing the room middle
			if r.light in ["torch", "brazier"] and rng.randf() < 0.35:
				var d := (Vector3(r.c.x, p.y, r.c.z) - p).normalized()
				_sconce(p + d * 0.42 + Vector3(0, 2.4, 0), d)
		"caves":
			# stalagmite meets stalactite
			var prof: Array = []
			var n := 9
			for k in n + 1:
				var f := float(k) / n
				var w := 0.55 + 0.9 * pow(absf(f - 0.5) * 2.0, 2.2) + 0.12 * sin(k * 1.9 + p.z)
				prof.append(Vector2(w, f * top))
			geo.lathe("wall", Transform3D(Basis(Vector3.UP, R(0, TAU)), p), prof, 9)
			_ccyl(p, 0.75, top)
		_:
			var broken: bool = rng.randf() < 0.4 and r.kind != "boss"
			var h := top if not broken else R(1.8, top * 0.6)
			geo.lathe("trim", Transform3D(Basis(), p), [Vector2(0.78, 0.0), Vector2(0.78, 0.3), Vector2(0.62, 0.42), Vector2(0.56, 0.5)], 14)
			geo.lathe("stone_light", Transform3D(Basis(), p), [Vector2(0.5, 0.5), Vector2(0.46, h - (0.6 if not broken else 0.0))], 14)
			if not broken:
				geo.lathe("trim", Transform3D(Basis(), p), [Vector2(0.5, h - 0.6), Vector2(0.66, h - 0.35), Vector2(0.8, h - 0.3), Vector2(0.8, h)], 14)
			else:
				geo.disc("stone_light", Transform3D(Basis(), p), 0.46, h, 14, true)
				for k in 4:
					_box("trim", p + Vector3(R(-1.4, 1.4), 0, R(-1.4, 1.4)), Vector3(R(0.2, 0.5), R(0.2, 0.4), R(0.2, 0.5)), R(0, TAU), 0.04, R(-0.3, 0.3))
			_ccyl(p, 0.6, h)


# ---------------------------------------------------------------- lights
func _light(pos: Vector3, color: Color, energy: float, rng_m: float, flicker := true) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = rng_m
	l.omni_attenuation = 1.3
	l.light_volumetric_fog_energy = 1.6
	l.shadow_bias = 0.06
	l.light_specular = 0.7
	l.distance_fade_enabled = true
	l.distance_fade_begin = 38.0
	l.distance_fade_length = 10.0
	if flicker:
		l.set_script(preload("res://scripts/flicker.gd"))
	site.add_child(l)
	parts.lights.append(l)
	return l


func _fire(pos: Vector3, scale := 1.0) -> void:
	var t := Fx.torch(Vector3.ZERO, 0.0, false)
	t.position = pos
	for c in t.get_children():
		if c is OmniLight3D:
			c.queue_free()
		elif c is GPUParticles3D:
			(c as GPUParticles3D).scale = Vector3.ONE * scale
	site.add_child(t)


func _sconce(pos: Vector3, out: Vector3) -> void:
	var yaw := atan2(out.x, out.z)
	var bs := Basis(Vector3.UP, yaw)
	geo.box("iron", Transform3D(bs, pos + out * -0.18 + Vector3(0, -0.25, 0)), Vector3(0.14, 0.42, 0.05), 0.01)
	geo.box("iron", Transform3D(bs * Basis(Vector3.RIGHT, -0.6), pos + out * -0.08 + Vector3(0, -0.2, 0)), Vector3(0.05, 0.05, 0.3), 0.01)
	geo.lathe("iron", Transform3D(bs, pos + Vector3(0, -0.12, 0)), [Vector2(0.03, -0.06), Vector2(0.09, 0.04), Vector2(0.1, 0.08)], 8)
	geo.lathe("wood", Transform3D(bs * Basis(Vector3.RIGHT, -0.25), pos + Vector3(0, -0.12, 0)), [Vector2(0.035, -0.3), Vector2(0.05, 0.1)], 6)
	geo.lathe("coal", Transform3D(bs, pos + Vector3(0, 0.02, 0)), [Vector2(0.06, -0.06), Vector2(0.065, 0.0), Vector2(0.0, 0.05)], 6)
	_fire(pos + Vector3(0, 0.05, 0), 0.7)
	var l := _light(pos + out * 0.25 + Vector3(0, 0.25, 0), Color(1.0, 0.58, 0.26), 2.6, 12.5)
	l.omni_attenuation = 1.05


func _brazier(pos: Vector3, color := Color(1.0, 0.55, 0.22)) -> void:
	geo.lathe("iron", Transform3D(Basis(), pos), [Vector2(0.3, 0.0), Vector2(0.24, 0.08), Vector2(0.09, 0.2), Vector2(0.07, 0.85), Vector2(0.14, 0.95)], 10)
	geo.lathe("iron", Transform3D(Basis(), pos + Vector3(0, 0.9, 0)), [Vector2(0.12, 0.0), Vector2(0.42, 0.2), Vector2(0.52, 0.38), Vector2(0.48, 0.4)], 12)
	geo.disc("coal", Transform3D(Basis(), pos + Vector3(0, 1.22, 0)), 0.46, 0.0, 12, true)
	_fire(pos + Vector3(0, 1.3, 0), 1.15)
	var l := _light(pos + Vector3(0, 1.9, 0), color, 3.4, 14.0)
	l.omni_attenuation = 1.05
	l.set_meta("brazier", true)
	_ccyl(pos, 0.45, 1.3)


func _candles(pos: Vector3) -> void:
	for i in rng.randi_range(4, 9):
		var p := pos + Vector3(R(-0.35, 0.35), 0, R(-0.35, 0.35))
		var h := R(0.08, 0.32)
		geo.lathe("candle", Transform3D(Basis(), p), [Vector2(0.035, 0.0), Vector2(0.03, h), Vector2(0.0, h + 0.01)], 6)
		geo.lathe("flame", Transform3D(Basis(), p + Vector3(0, h + 0.015, 0)), [Vector2(0.0, 0.0), Vector2(0.016, 0.02), Vector2(0.0, 0.06)], 5)
	_light(pos + Vector3(0, 0.6, 0), Color(1.0, 0.68, 0.36), 0.9, 5.0)


func _crystals(pos: Vector3, up := true, big := 1.0) -> void:
	var n := rng.randi_range(3, 7)
	for i in n:
		var h := R(0.4, 1.4) * big
		var rad := h * R(0.12, 0.2)
		var tilt := Basis(Vector3(R(-1, 1), 0, R(-1, 1)).normalized(), R(0.1, 0.6))
		var bs := tilt if up else Basis(Vector3.RIGHT, PI) * tilt
		geo.lathe("crystal", Transform3D(bs, pos + Vector3(R(-0.3, 0.3), 0, R(-0.3, 0.3))),
			[Vector2(rad * 0.7, -0.1), Vector2(rad, 0.05), Vector2(rad * 0.92, h * 0.75), Vector2(0.0, h)], 6)
	var col := {"crypt": Color(0.5, 1.0, 0.75), "caves": Color(0.6, 0.45, 1.0), "ruins": Color(0.35, 0.95, 0.95)}.get(theme, Color.WHITE) as Color
	_light(pos + Vector3(0, 0.9 if up else -0.9, 0), col, 1.6 * big, 7.0 * big, false)


func _rune_circle(pos: Vector3, rad: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(rad * 2.0, rad * 2.0)
	mi.mesh = pm
	mi.material_override = DungeonKit.mat(theme, "rune")
	mi.position = pos + Vector3(0, 0.03, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(mi)
	return mi


## Lights by the room's light style.
func _lights(r: Dictionary, pts: Array, gap: Array, style: String) -> void:
	var y0: float = r.c.y
	var poly: PackedVector2Array = r.poly
	# a soft fill high in the room so walls and vault read beyond the pools of firelight
	if style in ["torch", "brazier", "shaft", "candles", "crystal", "fungus", "boss", "dark"]:
		var warm := style in ["torch", "brazier", "candles"]
		var fc := Color(1.0, 0.62, 0.34) if warm else ({"crypt": Color(0.5, 0.9, 0.7), "caves": Color(0.6, 0.48, 1.0), "ruins": Color(0.45, 0.85, 0.95)}[theme] as Color)
		# dark rooms keep only a breath of it: shapes read, but you want a light spell
		var fe: float = {"boss": 0.5, "dark": 0.07}.get(style, 0.32)
		var fill := _light(r.c + Vector3(0, r.H * 0.75, 0), fc, fe, maxf(r.ext.x, r.ext.y) * 1.7 + r.H * 0.5, false)
		fill.omni_attenuation = 0.6
		fill.light_specular = 0.15
		fill.light_volumetric_fog_energy = 0.4
		fill.set_meta("fill", true)
	match style:
		"torch":
			var n := maxi(3, int(_perimeter(poly) / 9.0))
			for i in n:
				var p := _wall_spot(r, 0.02)
				if p == Vector3.INF:
					continue
				var inw := (Vector3(r.c.x, p.y, r.c.z) - p).normalized()
				_sconce(p + inw * 0.3 + Vector3(0, 2.5, 0), inw)
		"brazier":
			var e: Vector2 = r.ext
			for s in [Vector3(0.45, 0, 0.45), Vector3(-0.45, 0, -0.45)]:
				var p2: Vector3 = r.c + Vector3(s.x * e.x, 0, s.z * e.y)
				if _spot_ok(r, p2, 1.0):
					_brazier(p2)
			var p3 := _wall_spot(r, 0.02)
			if p3 != Vector3.INF:
				var inw2 := (Vector3(r.c.x, p3.y, r.c.z) - p3).normalized()
				_sconce(p3 + inw2 * 0.3 + Vector3(0, 2.5, 0), inw2)
		"candles":
			for i in 4:
				var p4 := _wall_spot(r, R(0.4, 0.8))
				if p4 != Vector3.INF:
					_candles(p4)
			_rune_circle(r.c, minf(r.ext.x, r.ext.y) * 0.5)
			_light(r.c + Vector3(0, 0.5, 0), Color(0.35, 1.0, 0.55), 0.8, 7.0, false)
		"dark":
			# almost nothing: a cold glow from a rune or a crystal; bring your own light
			if theme == "crypt":
				var p5 := _wall_spot(r, R(0.6, 1.0))
				if p5 != Vector3.INF:
					_candles(p5)
			else:
				for i in 3:
					var p6 := _wall_spot(r, R(0.3, 0.8))
					if p6 != Vector3.INF:
						_crystals(p6, true, 0.6 if i == 0 else 0.4)
		"crystal", "fungus":
			var n2 := rng.randi_range(3, 5)
			for i in n2:
				var p7 := _wall_spot(r, R(0.3, 1.0))
				if p7 == Vector3.INF:
					continue
				_crystals(p7, true, R(0.8, 1.3))
			var p8 := _wall_spot(r, R(2.0, 4.0))
			if p8 != Vector3.INF:
				_crystals(p8 + Vector3(0, _ceil_h(r, p8) - 0.1, 0), false, 0.8)
		"shaft":
			# daylight falls through a break in the vault
			var top := Vector3(r.c.x, y0 + _ceil_h(r, r.c) - 0.05, r.c.z)
			var glow := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 1.2
			cm.bottom_radius = 1.4
			cm.height = 0.08
			glow.mesh = cm
			glow.material_override = DungeonKit.mat(theme, "glow")
			glow.position = top
			site.add_child(glow)
			var sp := SpotLight3D.new()
			sp.position = top - Vector3(0, 0.2, 0)
			sp.rotation = Vector3(-PI / 2.0, 0, 0)
			sp.light_color = Color(0.75, 0.88, 1.0)
			sp.light_energy = 5.0
			sp.spot_range = r.H + 6.0
			sp.spot_angle = 22.0
			sp.spot_attenuation = 0.6
			sp.light_volumetric_fog_energy = 4.0
			sp.shadow_enabled = q >= 2
			site.add_child(sp)
			parts.lights.append(sp)
			for k in 6:
				_box("trim", r.c + Vector3(R(-1.5, 1.5), 0, R(-1.5, 1.5)), Vector3(R(0.3, 0.8), R(0.2, 0.5), R(0.3, 0.8)), R(0, TAU), 0.05, R(-0.3, 0.3))
			var p9 := _wall_spot(r, 0.02)
			if p9 != Vector3.INF:
				var inw3 := (Vector3(r.c.x, p9.y, r.c.z) - p9).normalized()
				_sconce(p9 + inw3 * 0.3 + Vector3(0, 2.5, 0), inw3)
		"boss":
			pass


func _spot_ok(r: Dictionary, p: Vector3, m: float) -> bool:
	var q2 := Vector2(p.x, p.z)
	if not Geometry2D.is_point_in_polygon(q2, r.poly):
		return false
	for pl in r.pillars:
		if Vector2(pl.x, pl.z).distance_to(q2) < m + 0.8:
			return false
	for dr in r.doors:
		var dp := Vector2(dr.p.x, dr.p.z)
		var cp := Geometry2D.get_closest_point_to_segment(q2, dp, Vector2(r.c.x, r.c.z))
		if q2.distance_to(cp) < 2.4:
			return false
	return true


static func _perimeter(poly: PackedVector2Array) -> float:
	var s := 0.0
	for i in poly.size():
		s += poly[i].distance_to(poly[(i + 1) % poly.size()])
	return s


# ---------------------------------------------------------------- special rooms
func _start_hall(r: Dictionary) -> void:
	# a worn rune stone that marks where fallen heroes rise again
	_rune_circle(r.c + (r.exit.n as Vector3) * (minf(r.ext.x, r.ext.y) * 0.4), 1.6)


func _arena(r: Dictionary) -> void:
	var c: Vector3 = r.c
	var e: float = r.ext.x
	# raised ring, braziers, a dais at the far side
	_rune_circle(c, e * 0.42)
	var col := {"crypt": Color(0.4, 1.0, 0.55), "caves": Color(0.75, 0.45, 1.0), "ruins": Color(0.35, 0.95, 1.0)}[theme] as Color
	for i in 6:
		var a := i * TAU / 6.0 + PI / 6.0
		var p := c + Vector3(cos(a), 0, sin(a)) * e * 0.8
		if _spot_ok(r, p, 1.0):
			_brazier(p, col.lerp(Color(1.0, 0.6, 0.3), 0.3 if theme == "crypt" else 0.0))
	var back := -(r.doors[0].n as Vector3)
	var dais := c + back * (e - 3.0)
	_box("trim", dais, Vector3(7.0, 0.35, 3.6), atan2(back.x, back.z), 0.05)
	_box("trim", dais + back * 0.4 + Vector3(0, 0.35, 0), Vector3(5.6, 0.3, 2.6), atan2(back.x, back.z), 0.05)
	_cbox(Transform3D(Basis(Vector3.UP, atan2(back.x, back.z)), dais + Vector3(0, 0.33, 0)), Vector3(7.0, 0.66, 3.6))
	if theme == "caves":
		for k in 8:
			var p2 := _wall_spot(r, R(0.4, 1.5))
			if p2 != Vector3.INF:
				_crystals(p2, true, 1.3)
		for k in 6:
			var p3 := _wall_spot(r, 0.1)
			if p3 != Vector3.INF:
				var inw := (Vector3(c.x, p3.y, c.z) - p3).normalized()
				var sd := Vector3(-inw.z, 0, inw.x)
				var t := p3.y + R(3.0, 7.0)
				_web_quad(Vector3(p3.x, t, p3.z), Vector3(p3.x, t, p3.z) + sd * 4.0, Vector3(p3.x, t, p3.z) - sd * 4.0, Vector3(p3.x, t - 4.0, p3.z) + inw * 2.5)
	else:
		_trims(r, r.bnd[0], r.bnd[1], "trim")
		_corner_ribs(r, "trim")
		_chains(r, 5)
		_bones(r, 10)
	if theme == "ruins":
		_roots(r, 6)
	var l := _light(c + Vector3(0, r.H, 0), col, 1.2, r.H + 8.0, false)
	l.set_meta("arena", true)


## The lid of an ambush coffin (or the web or ripple marker) is a node of its own.
func _ambush_prop(r: Dictionary, a: Dictionary) -> void:
	var p: Vector3 = a.pos
	match a.src:
		"coffin":
			var yaw: float = a.yaw + PI / 2.0
			var bs := Basis(Vector3.UP, yaw)
			# coffin box: six sided outline
			var outline := [Vector2(-1.0, 0.0), Vector2(-0.75, -0.33), Vector2(0.95, -0.24), Vector2(1.0, 0.0), Vector2(0.95, 0.24), Vector2(-0.75, 0.33)]
			_prism("wood", p, bs, outline, 0.0, 0.55)
			var lid := Node3D.new()
			lid.position = p + Vector3(0, 0.55, 0)
			lid.rotation.y = yaw
			site.add_child(lid)
			var g2 := Geo.new(rng.randi())
			g2.ground = p.y
			var saved := geo
			geo = g2
			_prism("wood", Vector3.ZERO, Basis(), outline, 0.0, 0.1)
			geo.box("iron", Transform3D(Basis(), Vector3(0.2, 0.11, 0)), Vector3(0.05, 0.02, 0.5), 0.005)
			geo.box("iron", Transform3D(Basis(), Vector3(0.0, 0.11, 0)), Vector3(0.6, 0.02, 0.05), 0.005)
			var th := theme
			g2.commit(lid, func(n: String) -> Material: return DungeonKit.mat(th, n))
			geo = saved
			_cbox(Transform3D(bs, p + Vector3(0, 0.33, 0)), Vector3(1.9, 0.66, 0.6))
			parts.lids[_key(r.id, p)] = lid
		"web":
			var top: float = r.c.y + _ceil_h(r, p) - 0.2
			_web_quad(Vector3(p.x, top, p.z), Vector3(p.x + 1.6, top - 0.4, p.z), Vector3(p.x, top - 0.3, p.z + 1.6), Vector3(p.x - 0.4, top - 2.0, p.z - 0.4))
			_cocoon(p + Vector3(0, top - p.y - 2.3, 0))
		"ceiling":
			var top2: float = r.c.y + _ceil_h(r, p) - 0.3
			for k in 3:
				geo.lathe("egg", Transform3D(Basis(), Vector3(p.x + R(-0.4, 0.4), top2, p.z + R(-0.4, 0.4))), [Vector2(0, -0.3), Vector2(0.25, -0.15), Vector2(0.3, 0.1), Vector2(0, 0.3)], 8)
		"rubble":
			for k in 5:
				_box("trim", p + Vector3(R(-0.7, 0.7), 0, R(-0.7, 0.7)), Vector3(R(0.3, 0.6), R(0.2, 0.45), R(0.3, 0.6)), R(0, TAU), 0.05, R(-0.3, 0.3))
		"water":
			pass


static func _key(rid: int, p: Vector3) -> String:
	return "%d:%d:%d" % [rid, roundi(p.x * 10.0), roundi(p.z * 10.0)]


## Vertical prism from a 2D outline (local x along, y across), bottom at y0, height h.
func _prism(m: String, p: Vector3, bs: Basis, outline: Array, y0: float, h: float) -> void:
	geo.new_piece()
	var n := outline.size()
	var W := func(v: Vector2, y: float) -> Vector3: return p + bs * Vector3(v.x, y, v.y)
	var ctr := p + bs * Vector3(0, y0 + h * 0.5, 0)
	for i in n:
		var a: Vector2 = outline[i]
		var b: Vector2 = outline[(i + 1) % n]
		var pa: Vector3 = W.call(a, y0)
		var pb: Vector3 = W.call(b, y0)
		var pc: Vector3 = W.call(b, y0 + h)
		var pd: Vector3 = W.call(a, y0 + h)
		var nrm := (pb - pa).cross(pd - pa).normalized()
		if nrm.dot((pa + pc) * 0.5 - ctr) < 0.0:
			nrm = -nrm
		geo.poly(m, [pa, pb, pc, pd], nrm, (pb - pa).normalized())
	var poly := PackedVector2Array(outline)
	var idx := Geometry2D.triangulate_polygon(poly)
	for t in range(0, idx.size(), 3):
		var a3: Vector3 = W.call(poly[idx[t]], y0 + h)
		var b3: Vector3 = W.call(poly[idx[t + 1]], y0 + h)
		var c3: Vector3 = W.call(poly[idx[t + 2]], y0 + h)
		geo.poly(m, [a3, b3, c3], bs.y, bs.x)


func _loose_wall(r: Dictionary, dr: Dictionary, pa: Vector2, pb: Vector2, y0: float) -> void:
	var a := Vector3(pa.x, y0, pa.y)
	var b := Vector3(pb.x, y0, pb.y)
	var mid := (a + b) * 0.5
	var along := (b - a).normalized()
	var yaw := atan2(along.x, along.z) - PI / 2.0
	var node := StaticBody3D.new()
	node.position = mid
	site.add_child(node)
	var g2 := Geo.new(rng.randi())
	g2.ground = y0
	var bs := Basis(Vector3.UP, yaw)
	# cracked, uneven blocks: one stands out (the tell)
	var rows := 7
	for k in rows:
		var bh := G.DOOR_TOP / rows
		var x := -G.DOOR_W / 2.0
		while x < G.DOOR_W / 2.0 - 0.05:
			var bw := minf(randf_range(0.5, 0.9), G.DOOR_W / 2.0 - x)
			var off := Vector3(x + bw / 2.0, k * bh, 0.0)
			var stick := 0.08 if (k == 2 and absf(x) < 0.6) else randf_range(-0.03, 0.02)
			g2.boxb("trim", bs * off + (-(dr.n as Vector3)) * stick, Vector3(bw - 0.03, bh - 0.03, 0.5), yaw, 0.04)
			x += bw
	var th := theme
	g2.commit(node, func(n: String) -> Material: return DungeonKit.mat(th, n))
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(G.DOOR_W, G.DOOR_TOP, 0.6)
	cs.shape = sh
	cs.position = Vector3(0, G.DOOR_TOP / 2.0, 0)
	cs.rotation.y = yaw
	node.add_child(cs)
	parts.loose[dr.cor] = node


# ---------------------------------------------------------------- corridors
func _corridor(c: Dictionary) -> void:
	var w: float = c.w
	var hw := w / 2.0
	var dir: Vector3 = c.dir
	var side := Vector3(-dir.z, 0, dir.x)
	var len: float = c.len
	var cave := theme == "caves"
	geo.ground = (c.p0 as Vector3).y
	geo.grime_h = 1.2
	# ring positions along the corridor
	var ts: Array = [0.0]
	var step := 1.6 if cave else 3.0
	var t := 0.0
	while t < len - 0.1:
		t = minf(len, t + step)
		ts.append(t)
	if not c.ramp.is_empty():
		for rt in c.ramp:
			if not ts.has(rt):
				ts.append(rt)
		ts.sort()
	# profile: (side offset, height)
	var prof: Array = [Vector2(-hw, 0.0), Vector2(-hw, G.SPRING * 0.5), Vector2(-hw, G.SPRING)]
	var segs := 8
	for s in range(1, segs):
		var f := PI - PI * s / segs
		prof.append(Vector2(cos(f) * hw, G.SPRING + sin(f) * hw))
	prof.append(Vector2(hw, G.SPRING))
	prof.append(Vector2(hw, G.SPRING * 0.5))
	prof.append(Vector2(hw, 0.0))
	var rings: Array = []
	for ti in ts.size():
		var tt: float = ts[ti]
		var base := gen.cor_point(c, tt)
		var env := clampf(minf(tt, len - tt) / 1.6, 0.0, 1.0) if not c.exit else clampf(tt / 1.6, 0.0, 1.0)
		var ring: Array = []
		for pi in prof.size():
			var pp: Vector2 = prof[pi]
			var off := Vector2.ZERO
			if cave and pi > 0 and pi < prof.size() - 1:
				var radial := (pp - Vector2(0, 1.6)).normalized()
				off = radial * env * (_noise3(base * 0.8 + Vector3(pi, 0, 0)) * 1.1 + 0.25)
			ring.append(base + side * (pp.x + off.x) + Vector3(0, pp.y + off.y, 0))
		rings.append(ring)
	for k in rings.size() - 1:
		var ra: Array = rings[k]
		var rb: Array = rings[k + 1]
		var ca := gen.cor_point(c, (ts[k] + ts[k + 1]) * 0.5) + Vector3(0, 1.6, 0)
		for pi in prof.size() - 1:
			var m := "wall" if pi < 2 or pi >= prof.size() - 3 else "ceil"
			_quad(m, ra[pi], ra[pi + 1], rb[pi + 1], rb[pi], ca)
		# floor: flat, or a ramp under visible steps
		var f0: Vector3 = ra[0]
		var f1: Vector3 = ra[prof.size() - 1]
		var f2: Vector3 = rb[prof.size() - 1]
		var f3: Vector3 = rb[0]
		var sloped := absf(f0.y - f3.y) > 0.01
		if sloped:
			col.append_array([f0, f1, f2, f0, f2, f3])
			_steps(f0, f1, f2, f3, dir)
		else:
			_quad("floor", f0, f1, f2, f3, ca)
	# the far end of the exit stairs glows with daylight
	if c.exit:
		var last: Array = rings[-1]
		var ctrp := gen.cor_point(c, len) + Vector3(0, 1.6, 0)
		var glow_m := "glow"
		for pi in prof.size() - 1:
			_tri(glow_m, last[pi], last[pi + 1], ctrp, ctrp - dir * 2.0, true)
		_tri(glow_m, last[0], last[prof.size() - 1], ctrp, ctrp - dir * 2.0, true)
		var l := OmniLight3D.new()
		l.position = ctrp - dir * 1.2 + Vector3(0, 0.8, 0)
		l.light_color = Color(1.0, 0.92, 0.75)
		l.light_energy = 3.0
		l.omni_range = 11.0
		l.light_volumetric_fog_energy = 3.0
		site.add_child(l)
		parts.lights.append(l)
		parts.exit_glow = l
	# torches along architecture corridors; crystals in caves
	if not c.exit:
		var nt := int(len / 8.0)
		for i in nt:
			var tt2 := (i + 0.5) * len / nt
			var sd := 1.0 if i % 2 == 0 else -1.0
			var bp := gen.cor_point(c, tt2)
			if c.has("trap") and absf(tt2 - len * 0.5) < 2.0:
				continue
			if cave:
				if rng.randf() < 0.6:
					_crystals(bp + side * sd * (hw - 0.3), true, 0.6)
			else:
				_sconce(bp + side * sd * (hw - 0.28) + Vector3(0, 2.3, 0), -side * sd)
				c.torches.append(bp)
		if theme == "ruins" and rng.randf() < 0.6:
			for k in 2:
				var rp := gen.cor_point(c, R(1.0, len - 1.0))
				var cur := rp + Vector3(R(-0.8, 0.8) * side.x, G.DOOR_TOP - 0.1, R(-0.8, 0.8) * side.z)
				for s2 in 3:
					var nx := cur + Vector3(R(-0.2, 0.2), -0.5, R(-0.2, 0.2))
					var d := nx - cur
					var bs := Basis.looking_at(d.normalized(), Vector3.RIGHT) * Basis(Vector3.RIGHT, PI / 2.0)
					geo.lathe("root", Transform3D(bs, (cur + nx) * 0.5), [Vector2(0.06 - s2 * 0.015, 0.27), Vector2(0.045 - s2 * 0.015, -0.27)], 5)
					cur = nx
	# door barrier at both ends (fights lock the doors)
	if not c.exit:
		for e in [0, 1]:
			_barrier(c, e)


func _steps(f0: Vector3, f1: Vector3, f2: Vector3, f3: Vector3, dir: Vector3) -> void:
	var dy := f3.y - f0.y
	var n := maxi(1, ceili(absf(dy) / 0.21))
	var w := f0.distance_to(f1)
	var run := Vector2(f3.x - f0.x, f3.z - f0.z).length()
	var mid0 := (f0 + f1) * 0.5
	var yaw := atan2(dir.x, dir.z)
	var low := minf(f0.y, f3.y) - 0.05
	for k in n:
		var top := f0.y + dy * (k + 0.5) / n + 0.08
		var a := mid0 + dir * (run * (k + 0.5) / n)
		var hgt := top - low
		_box("trim" if theme != "caves" else "floor", Vector3(a.x, low, a.z), Vector3(w + 0.02, hgt, run / n + 0.02), yaw, 0.03)


func _barrier(c: Dictionary, end: int) -> void:
	var p: Vector3 = c.p0 if end == 0 else c.p1
	var dir: Vector3 = c.dir if end == 0 else -c.dir
	var node := Node3D.new()
	node.position = p + dir * 0.35
	node.rotation.y = atan2(dir.x, dir.z)
	node.visible = false
	site.add_child(node)
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(G.DOOR_W, G.DOOR_TOP)
	mi.mesh = qm
	mi.position.y = G.DOOR_TOP / 2.0
	var col_c := {"crypt": Color(0.35, 1.0, 0.5), "caves": Color(0.75, 0.4, 1.0), "ruins": Color(0.3, 0.9, 1.0)}[theme] as Color
	mi.material_override = DungeonKit.barrier_mat(col_c, G.DOOR_W, G.DOOR_TOP, G.SPRING)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mi)
	var sb := StaticBody3D.new()
	sb.collision_layer = 0
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(G.DOOR_W, G.DOOR_TOP, 0.3)
	cs.shape = sh
	cs.position.y = G.DOOR_TOP / 2.0
	sb.add_child(cs)
	node.add_child(sb)
	var l := OmniLight3D.new()
	l.light_color = col_c
	l.light_energy = 0.0
	l.omni_range = 5.0
	l.position = Vector3(0, 2.0, 0)
	node.add_child(l)
	var room_id: int = c.a if end == 0 else c.b
	if not parts.barriers.has(room_id):
		parts.barriers[room_id] = []
	parts.barriers[room_id].append({node = node, body = sb, mat = mi.material_override, light = l, cor = c.id})


# ---------------------------------------------------------------- chests and the portal
func _chest(id: int, p: Vector3, yaw: float, rich: bool) -> void:
	var node := Node3D.new()
	node.position = p
	node.rotation.y = yaw
	node.name = "Chest%d" % id
	site.add_child(node)
	var g2 := Geo.new(rng.randi())
	g2.ground = p.y
	var W := 1.25 if rich else 1.0
	var D := 0.72 if rich else 0.62
	var Hb := 0.58 if rich else 0.5
	var wood := "wood"
	g2.boxb(wood, Vector3.ZERO, Vector3(W, Hb, D), 0.0, 0.03)
	for x in [-W * 0.38, W * 0.38]:
		g2.boxb("iron" if not rich else "gold", Vector3(x, -0.01, 0), Vector3(0.08, Hb + 0.02, D + 0.03), 0.0, 0.01)
	g2.boxb("iron", Vector3(0, 0, -D / 2.0), Vector3(W + 0.03, 0.08, 0.04), 0.0, 0.01)
	var th := theme
	g2.commit(node, func(n: String) -> Material: return DungeonKit.mat(th, n))
	var lid := Node3D.new()
	lid.position = Vector3(0, Hb, -D / 2.0)
	node.add_child(lid)
	var g3 := Geo.new(rng.randi())
	g3.ground = p.y
	# the lid hinges at the back: its half barrel sits D/2 in front of the hinge
	var xf := Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(0, 0, D / 2.0))
	g3.lathe(wood, xf, [Vector2(D / 2.0, -W / 2.0), Vector2(D / 2.0, W / 2.0)], 8, PI / 2.0, PI * 1.5)
	for sx in [-1.0, 1.0]:
		var cap := Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(sx * W / 2.0, 0, D / 2.0))
		g3.lathe(wood, cap, [Vector2(0.0, 0.0), Vector2(D / 2.0, 0.0)], 8, PI / 2.0, PI * 1.5, -1.0, sx > 0.0)
	for x in [-W * 0.38, W * 0.38]:
		g3.lathe("iron" if not rich else "gold", Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(x, 0, D / 2.0)), [Vector2(D / 2.0 + 0.012, -0.045), Vector2(D / 2.0 + 0.012, 0.045)], 8, PI / 2.0, PI * 1.5)
	g3.boxb("gold" if rich else "iron", Vector3(0, -0.12, D + 0.005), Vector3(0.14, 0.16, 0.05), 0.0, 0.01)
	g3.commit(lid, func(n: String) -> Material: return DungeonKit.mat(th, n))
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.8, 0.4)
	l.light_energy = 0.0
	l.omni_range = 4.0
	l.position = Vector3(0, 0.9, 0)
	node.add_child(l)
	_cbox(Transform3D(Basis(Vector3.UP, yaw), p + Vector3(0, Hb / 2.0, 0)), Vector3(W, Hb + 0.1, D))
	parts.chests[id] = {node = node, lid = lid, light = l, pos = p, rich = rich}


## The boss chest and the exit portal are built hidden in the arena (they appear after the fight).
func boss_extras(r: Dictionary) -> void:
	var saved := site
	site = parts.rooms[r.id]
	_chest(r.id, r.chest.pos, r.chest.yaw, true)
	var ch: Dictionary = parts.chests[r.id]
	(ch.node as Node3D).visible = false
	var pn := Node3D.new()
	pn.position = r.portal
	var back := -(r.doors[0].n as Vector3)
	pn.rotation.y = atan2(back.x, back.z)
	pn.visible = false
	site.add_child(pn)
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(3.0, 3.6)
	mi.mesh = qm
	mi.position.y = 2.1
	var col_c := {"crypt": Color(0.35, 1.0, 0.6), "caves": Color(0.7, 0.45, 1.0), "ruins": Color(0.35, 0.9, 1.0)}[theme] as Color
	mi.material_override = DungeonKit.portal_mat(col_c)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pn.add_child(mi)
	# a stone frame around it
	var g2 := Geo.new(5)
	g2.ground = r.c.y
	g2.boxb("trim", Vector3(-1.85, 0, 0), Vector3(0.6, 4.2, 0.7), 0.0, 0.05)
	g2.boxb("trim", Vector3(1.85, 0, 0), Vector3(0.6, 4.2, 0.7), 0.0, 0.05)
	g2.boxb("trim", Vector3(0, 4.2, 0), Vector3(4.4, 0.6, 0.8), 0.0, 0.05)
	g2.boxb("trim", Vector3(0, -0.02, 0), Vector3(4.6, 0.2, 1.4), 0.0, 0.04)
	var th := theme
	g2.commit(pn, func(n: String) -> Material: return DungeonKit.mat(th, n))
	var l := OmniLight3D.new()
	l.light_color = col_c
	l.light_energy = 3.0
	l.omni_range = 10.0
	l.position = Vector3(0, 2.2, -0.8)
	pn.add_child(l)
	parts.portal = pn
	site = saved


# ---------------------------------------------------------------- traps
func _trap(t: Dictionary) -> void:
	var host: Node3D = parts.cors[t.cor] if t.cor >= 0 else parts.rooms[t.room]
	site = host
	var node := Node3D.new()
	node.position = t.p
	node.rotation.y = atan2((t.dir as Vector3).x, (t.dir as Vector3).z)
	host.add_child(node)
	var d := {node = node, kind = t.kind}
	match t.kind:
		"spikes":
			# an iron grate in the floor; spikes wait below it
			var g2 := Geo.new(rng.randi())
			g2.ground = t.p.y
			var w: float = t.w - 0.2
			g2.boxb("iron", Vector3(0, -0.04, 0), Vector3(w, 0.07, 2.4), 0.0, 0.02)
			for i in 6:
				for k in 5:
					g2.boxb("dark", Vector3(-w / 2.0 + (i + 0.5) * w / 6.0, 0.0, -1.2 + (k + 0.5) * 2.4 / 5.0), Vector3(0.12, 0.04, 0.12), 0.0, 0.0)
			var th := theme
			g2.commit(node, func(n: String) -> Material: return DungeonKit.mat(th, n))
			var cm := CylinderMesh.new()
			cm.top_radius = 0.0
			cm.bottom_radius = 0.06
			cm.height = 0.85
			cm.radial_segments = 6
			cm.material = DungeonKit.mat(theme, "steel")
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = cm
			mm.instance_count = 30
			var k2 := 0
			for i in 6:
				for k in 5:
					mm.set_instance_transform(k2, Transform3D(Basis(), Vector3(-w / 2.0 + (i + 0.5) * w / 6.0, 0.0, -1.2 + (k + 0.5) * 2.4 / 5.0)))
					k2 += 1
			var spikes := MultiMeshInstance3D.new()
			spikes.multimesh = mm
			spikes.position.y = -0.5
			node.add_child(spikes)
			d.spikes = spikes
		"blade":
			# a pendulum from the vault crown, swinging across the corridor
			var pivot := Node3D.new()
			pivot.position = Vector3(0, G.DOOR_TOP - 0.15, 0)
			node.add_child(pivot)
			var g3 := Geo.new(rng.randi())
			g3.ground = t.p.y
			g3.boxb("iron", Vector3(0, -0.25, 0), Vector3(0.3, 0.3, 0.3), 0.0, 0.03)
			g3.box("iron", Transform3D(Basis(), Vector3(0, -1.45, 0)), Vector3(0.07, 2.4, 0.07), 0.01)
			var th2 := theme
			g3.commit(pivot, func(n: String) -> Material: return DungeonKit.mat(th2, n))
			var blade := MeshInstance3D.new()
			blade.mesh = _crescent_mesh()
			blade.material_override = DungeonKit.mat(theme, "steel")
			blade.position = Vector3(0, -2.75, 0)
			pivot.add_child(blade)
			# the swing runs across the corridor: pivot turns about the corridor axis
			d.pivot = pivot
			var anchor := Node3D.new()
			anchor.position = Vector3(0, G.DOOR_TOP - 0.05, 0)
			node.add_child(anchor)
		"fire":
			# nozzles in both walls
			var nz: Array = []
			for sd in [-1.0, 1.0]:
				var pos := Vector3(sd * (G.DOOR_W / 2.0 - 0.05), 1.0, 0)
				var g4 := Geo.new(rng.randi())
				g4.ground = t.p.y
				var noz := Node3D.new()
				noz.position = pos
				noz.rotation.y = PI / 2.0 if sd < 0 else -PI / 2.0
				node.add_child(noz)
				g4.lathe("bronze", Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, 0, 0.1)), [Vector2(0.22, -0.1), Vector2(0.16, 0.05), Vector2(0.1, 0.18), Vector2(0.12, 0.22)], 10)
				g4.lathe("dark", Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, 0, 0.1)), [Vector2(0.09, 0.225), Vector2(0.0, 0.226)], 8)
				var th3 := theme
				g4.commit(noz, func(n: String) -> Material: return DungeonKit.mat(th3, n))
				nz.append(noz)
			d.nozzles = nz
			var l := OmniLight3D.new()
			l.light_color = Color(1.0, 0.5, 0.15)
			l.light_energy = 0.0
			l.omni_range = 8.0
			l.position = Vector3(0, 1.2, 0)
			node.add_child(l)
			d.light = l
		"rocks", "vent":
			if t.kind == "rocks":
				var top: float = 0.0
				if t.room >= 0:
					var r: Dictionary = gen.rooms[t.room]
					top = _ceil_h(r, t.p) - 0.15
				# a cracked patch in the ceiling
				var crack := MeshInstance3D.new()
				var pm := PlaneMesh.new()
				pm.size = Vector2(2.6, 2.6)
				pm.flip_faces = true
				crack.mesh = pm
				var cm2 := StandardMaterial3D.new()
				cm2.albedo_texture = web_tex()
				cm2.albedo_color = Color(0.05, 0.04, 0.03, 0.85)
				cm2.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				crack.material_override = cm2
				crack.position.y = top
				node.add_child(crack)
				d.top = top
				var rocks: Array = []
				for i in 6:
					var rm := MeshInstance3D.new()
					rm.mesh = Mats.merged_mesh("res://assets/models/rock_07.glb")
					rm.scale = Vector3.ONE * randf_range(0.22, 0.4)
					rm.visible = false
					node.add_child(rm)
					rocks.append(rm)
				d.rocks = rocks
			else:
				var g5 := Geo.new(rng.randi())
				g5.ground = t.p.y
				g5.lathe("iron", Transform3D(), [Vector2(0.75, 0.0), Vector2(0.75, 0.06), Vector2(0.6, 0.09)], 12)
				g5.disc("dark", Transform3D(), 0.6, 0.085, 12, true)
				var th4 := theme
				g5.commit(node, func(n: String) -> Material: return DungeonKit.mat(th4, n))
				var l2 := OmniLight3D.new()
				l2.light_color = Color(1.0, 0.45, 0.12)
				l2.light_energy = 0.0
				l2.omni_range = 9.0
				l2.position = Vector3(0, 1.5, 0)
				node.add_child(l2)
				d.light = l2
			var sh := MeshInstance3D.new()
			var pm2 := PlaneMesh.new()
			pm2.size = Vector2(5.0, 5.0)
			sh.mesh = pm2
			var smat := DungeonKit.mat(theme, "shadow").duplicate() as StandardMaterial3D
			sh.material_override = smat
			sh.position.y = 0.04
			sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(sh)
			d.shadow = sh
	parts.traps[t.id] = d


func _crescent_mesh() -> ArrayMesh:
	var outline: Array = []
	var n := 14
	for i in n + 1:
		var a := lerpf(-1.05, 1.05, float(i) / n)
		outline.append(Vector2(sin(a) * 1.05, -cos(a) * 0.55))
	for i in range(n, -1, -1):
		var a := lerpf(-0.95, 0.95, float(i) / n)
		outline.append(Vector2(sin(a) * 0.82, -cos(a) * 0.2 + 0.1))
	var g2 := Geo.new(3)
	var bs := Basis(Vector3.RIGHT, PI / 2.0)
	var saved := geo
	geo = g2
	_prism("steel", Vector3(0, 0, -0.025), Basis(Vector3.RIGHT, -PI / 2.0), outline, 0.0, 0.05)
	geo = saved
	var tmp := Node3D.new()
	var th := theme
	g2.commit(tmp, func(n: String) -> Material: return DungeonKit.mat(th, n))
	var mi: MeshInstance3D = tmp.get_child(0)
	var mesh: ArrayMesh = mi.mesh
	tmp.free()
	return mesh
