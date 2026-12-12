class_name SpellShapes
extends Node3D
## Composed projectile bodies ("vfx.form" in the spell JSON): up to 8 parts
##   {prim, pos [x,y,z], rot [x,y,z] degrees, scale (number or [x,y,z]), color "c1"|"c2"|"c3"|"#hex",
##    material "core"|"solid"|"glass"|"metal"|"stone", spin (turns/s around local Y, or [x,y,z]), pulse 0-1}
## built into one node. -Z is forward (the flight direction); 1 unit = the projectile size, so scale the
## returned node by the projectile size. Prims: sphere spike ring blade horn wing (a pair, flapping)
## cube torus crystal tail (wags) skull (glowing eyes) eye (looks forward) crown rune.
## "core" parts use the surface formula material when one is given, else a glowing core.
##   var body := SpellShapes.build(spell.vfx.form, palette, SpellShader.material_for(surface, palette, "sphere"), seed)

const PRIMS := ["sphere", "spike", "ring", "blade", "horn", "wing", "cube", "torus", "crystal", "tail", "skull", "eye", "crown", "rune"]
const MATERIALS := ["core", "solid", "glass", "metal", "stone"]
const MAX_PARTS := 8

static var _meshes := {}      # prim -> Array of [Mesh, role]   role: "body", "glow", "flat"
static var _mats := {}
static var _core_shader: Shader
static var _eye_shader: Shader
static var _rune_shader: Shader
static var _stone_normal: NoiseTexture2D

var _parts: Array = []        # {node, spin: Vector3 (turns/s), pulse, base: Vector3, kind, phase}
var _t := 0.0


## Builds the body. Returns null when the form has no valid part (then use the normal shape).
static func build(form, palette: Array, surface_mat: Material = null, seed := 0) -> Node3D:
	if not (form is Array) or form.is_empty():
		return null
	var root := SpellShapes.new()
	root.name = "SpellForm"
	var pal := _pal(palette)
	var i := 0
	for part in form:
		if i >= MAX_PARTS:
			break
		if not (part is Dictionary) or not str(part.get("prim", "")) in PRIMS:
			continue
		root._add_part(part, pal, surface_mat, seed, i)
		i += 1
	if i == 0:
		root.free()
		return null
	return root


# ---------------------------------------------------------------- helpers
static func _pal(p: Array) -> Array:
	var c1 := _parse(p[0] if p.size() > 0 else null, Color(1, 0.6, 0.3))
	var c2 := _parse(p[1] if p.size() > 1 else null, c1.lightened(0.4))
	var c3 := _parse(p[2] if p.size() > 2 else null, c1.lerp(Color.WHITE, 0.6))
	return [c1, c2, c3]


static func _parse(v, def: Color) -> Color:
	if v is Color:
		return v
	if v is String and v.begins_with("#") and v.length() == 7 and v.substr(1).is_valid_hex_number():
		return Color.html(v)
	return def


static func _col(v, pal: Array) -> Color:
	if v is String:
		match v:
			"c1": return pal[0]
			"c2": return pal[1]
			"c3": return pal[2]
	return _parse(v, pal[0])


static func _f(v, lo: float, hi: float, def: float) -> float:
	if not (v is float or v is int):
		return def
	var f := float(v)
	return def if is_nan(f) or is_inf(f) else clampf(f, lo, hi)


static func _v3(v, lo: float, hi: float, def: Vector3) -> Vector3:
	if not (v is Array) or v.size() < 3:
		return def
	return Vector3(_f(v[0], lo, hi, def.x), _f(v[1], lo, hi, def.y), _f(v[2], lo, hi, def.z))


func _add_part(part: Dictionary, pal: Array, surface_mat: Material, seed: int, idx: int) -> void:
	var prim := str(part.prim)
	var pivot := Node3D.new()
	pivot.name = "%s_%d" % [prim, idx]
	pivot.position = _v3(part.get("pos"), -3.0, 3.0, Vector3.ZERO)
	pivot.rotation_degrees = _v3(part.get("rot"), -360.0, 360.0, Vector3.ZERO)
	var sc = part.get("scale", 1.0)
	var s3 := _v3(sc, 0.05, 4.0, Vector3.ONE) if sc is Array else Vector3.ONE * _f(sc, 0.05, 4.0, 1.0)
	pivot.scale = s3
	add_child(pivot)
	var color := _col(part.get("color", "c1"), pal)
	var mat_name := str(part.get("material", "core"))
	if not mat_name in MATERIALS:
		mat_name = "core"
	var holder := pivot
	if prim == "wing" or prim == "tail":
		holder = pivot   # animated per mesh below
	for entry in _mesh_set(prim):
		var mesh: Mesh = entry[0]
		var role: String = entry[1]
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		match role:
			"glow":
				mi.material_override = _core_mat(pal[0] if mat_name != "core" else pal[1], 6.0)
			"dark":
				mi.material_override = _mat("solid", Color(0.02, 0.015, 0.015), false)
			"eye":
				mi.material_override = _eye_mat(color, pal)
			"rune":
				mi.material_override = _rune_mat(color, seed + idx)
			_:
				if mat_name == "core" and surface_mat != null:
					mi.material_override = surface_mat
				else:
					mi.material_override = _mat(mat_name, color, role == "flat" or role.begins_with("wing"))
		if role.begins_with("wing"):
			var wp := Node3D.new()
			wp.name = role
			holder.add_child(wp)
			wp.add_child(mi)
			_parts.append({node = wp, kind = role, phase = float(seed % 100) * 0.07 + idx, spin = Vector3.ZERO, pulse = 0.0, base = Vector3.ONE})
		else:
			holder.add_child(mi)
	var spin = part.get("spin", 0.0)
	var sv := Vector3.ZERO
	if spin is Array:
		sv = _v3(spin, -10.0, 10.0, Vector3.ZERO)
	else:
		sv = Vector3(0, _f(spin, -10.0, 10.0, 0.0), 0)
	var pulse := _f(part.get("pulse", 0.0), 0.0, 1.0, 0.0)
	var kind := "tail" if prim == "tail" else "part"
	if sv != Vector3.ZERO or pulse > 0.0 or kind == "tail":
		_parts.append({node = pivot, kind = kind, spin = sv, pulse = pulse, base = s3,
			phase = float((seed * 13 + idx * 7) % 100) * 0.0628, rot0 = pivot.rotation})


func _process(dt: float) -> void:
	_t += dt
	for p in _parts:
		var n: Node3D = p.node
		match p.kind:
			"wing_l":
				n.rotation.z = sin(_t * 9.0 + p.phase) * 0.55
			"wing_r":
				n.rotation.z = -sin(_t * 9.0 + p.phase) * 0.55
			"tail":
				n.rotation = p.rot0 + Vector3(0, sin(_t * 7.0 + p.phase) * 0.35, 0)
				if p.spin != Vector3.ZERO:
					n.rotate_object_local(Vector3.FORWARD, p.spin.y * TAU * dt)
			_:
				if p.spin != Vector3.ZERO:
					if p.spin.x != 0.0:
						n.rotate_object_local(Vector3.RIGHT, p.spin.x * TAU * dt)
					if p.spin.y != 0.0:
						n.rotate_object_local(Vector3.UP, p.spin.y * TAU * dt)
					if p.spin.z != 0.0:
						n.rotate_object_local(Vector3.BACK, p.spin.z * TAU * dt)
				if p.pulse > 0.0:
					n.scale = p.base * (1.0 + p.pulse * 0.18 * sin(_t * 7.0 + p.phase))


# ---------------------------------------------------------------- materials
const CORE := """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0);
uniform float energy = 3.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
void fragment() {
	float nv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float n = texture(noise_tex, UV * vec2(2.0, 1.0) + vec2(TIME * 0.15, -TIME * 0.3)).r;
	float core = pow(nv, 1.5);
	float rim = pow(1.0 - nv, 2.5);
	vec3 c = color.rgb * (0.5 + n) * energy * (core * 0.8 + rim * 1.4) + vec3(1.0, 0.97, 0.9) * pow(nv, 6.0) * energy * 0.45;
	ALBEDO = c;
}
"""

const EYE := """
shader_type spatial;
render_mode cull_back;
uniform vec4 iris : source_color = vec4(1.0, 0.6, 0.1, 1.0);
uniform vec4 sclera : source_color = vec4(0.9, 0.85, 0.8, 1.0);
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	vec3 d = normalize(lp);
	float k = clamp(-d.z, -1.0, 1.0);               // 1 at the front (-Z)
	float ang = acos(k);
	float pupil = smoothstep(0.08, 0.05, abs(d.x) * (1.0 + 2.0 * smoothstep(0.0, 0.45, ang))) * step(ang, 0.42);
	float irisk = smoothstep(0.62, 0.55, ang);
	float streak = 0.7 + 0.3 * sin(atan(d.y, d.x) * 28.0);
	vec3 c = mix(sclera.rgb, iris.rgb * streak, irisk);
	c = mix(c, vec3(0.01), pupil);
	float veins = smoothstep(0.9, 1.4, ang) * 0.25;
	c = mix(c, vec3(0.6, 0.05, 0.05), veins);
	ALBEDO = c;
	ROUGHNESS = 0.15;
	SPECULAR = 0.8;
	EMISSION = iris.rgb * irisk * (1.0 - pupil) * 2.5 * (0.8 + 0.2 * sin(TIME * 5.0));
}
"""

const RUNE := """
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0);
uniform sampler2D atlas : source_color, filter_linear_mipmap;
uniform float glyph = 0.0;
void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r = length(q);
	vec2 guv = clamp(UV * 1.5 - 0.25, vec2(0.0), vec2(1.0));
	float g = texture(atlas, (vec2(2.0 + glyph, 1.0) + guv) / vec2(8.0, 4.0)).a;
	float ring = smoothstep(0.05, 0.0, abs(r - 0.9)) + 0.5 * smoothstep(0.03, 0.0, abs(r - 0.78));
	float ticks = step(0.8, fract(atan(q.y, q.x) / 6.2831853 * 24.0)) * smoothstep(0.04, 0.0, abs(r - 0.84));
	float a = (g + ring + ticks) * step(r, 1.0);
	ALBEDO = color.rgb * a * (2.0 + 0.6 * sin(TIME * 4.0));
}
"""


static func _noise_tex() -> Texture2D:
	return Vfx.noise()


static func _core_mat(color: Color, energy := 3.0) -> ShaderMaterial:
	var key := "core" + color.to_html() + str(energy)
	if _mats.has(key):
		return _mats[key]
	if _core_shader == null:
		_core_shader = Shader.new()
		_core_shader.code = CORE
	var m := ShaderMaterial.new()
	m.shader = _core_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("energy", energy)
	m.set_shader_parameter("noise_tex", _noise_tex())
	_mats[key] = m
	return m


static func _eye_mat(color: Color, pal: Array) -> ShaderMaterial:
	var key := "eye" + color.to_html()
	if _mats.has(key):
		return _mats[key]
	if _eye_shader == null:
		_eye_shader = Shader.new()
		_eye_shader.code = EYE
	var m := ShaderMaterial.new()
	m.shader = _eye_shader
	m.set_shader_parameter("iris", color)
	m.set_shader_parameter("sclera", (pal[2] as Color).lerp(Color(0.92, 0.88, 0.82), 0.7))
	_mats[key] = m
	return m


static func _rune_mat(color: Color, glyph: int) -> ShaderMaterial:
	var key := "rune" + color.to_html() + str(glyph % 4)
	if _mats.has(key):
		return _mats[key]
	if _rune_shader == null:
		_rune_shader = Shader.new()
		_rune_shader.code = RUNE
	var m := ShaderMaterial.new()
	m.shader = _rune_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("atlas", load("res://assets/fx/particle_atlas.png"))
	m.set_shader_parameter("glyph", float(glyph % 4))
	_mats[key] = m
	return m


static func _mat(kind: String, color: Color, flat: bool) -> Material:
	if kind == "core":
		return _core_mat(color, 3.0)
	var key := kind + color.to_html() + str(flat)
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.cull_mode = BaseMaterial3D.CULL_DISABLED if flat else BaseMaterial3D.CULL_BACK
	match kind:
		"solid":
			m.roughness = 0.55
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = 0.08
		"glass":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color(color.r, color.g, color.b, 0.22)
			m.roughness = 0.04
			m.metallic = 0.1
			m.metallic_specular = 1.0
			m.rim_enabled = true
			m.rim = 1.0
			m.rim_tint = 0.8
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = 0.6
		"metal":
			m.metallic = 1.0
			m.roughness = 0.22
			m.albedo_color = color.lerp(Color(0.8, 0.8, 0.8), 0.15)
		"stone":
			m.roughness = 0.95
			m.albedo_color = color
			if _stone_normal == null:
				_stone_normal = NoiseTexture2D.new()
				_stone_normal.width = 256
				_stone_normal.height = 256
				_stone_normal.seamless = true
				_stone_normal.as_normal_map = true
				_stone_normal.bump_strength = 6.0
				var n := FastNoiseLite.new()
				n.noise_type = FastNoiseLite.TYPE_CELLULAR
				n.frequency = 0.03
				n.fractal_octaves = 3
				_stone_normal.noise = n
			m.normal_enabled = true
			m.normal_texture = _stone_normal
			m.normal_scale = 1.2
			m.uv1_triplanar = true
			m.uv1_scale = Vector3.ONE * 1.5
	_mats[key] = m
	return m


# ---------------------------------------------------------------- meshes
static func _mesh_set(prim: String) -> Array:
	if _meshes.has(prim):
		return _meshes[prim]
	var out: Array = []
	match prim:
		"sphere":
			var s := SphereMesh.new()
			s.radius = 1.0
			s.height = 2.0
			s.radial_segments = 24
			s.rings = 12
			out.append([s, "body"])
		"spike":
			out.append([_xf(_cone(0.35, 2.0, 12), Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(0, 0, -0.3))), "body"])
		"ring":
			var t := TorusMesh.new()
			t.inner_radius = 0.86
			t.outer_radius = 1.0
			t.rings = 32
			t.ring_segments = 8
			out.append([_xf(t, Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.ZERO)), "body"])
		"torus":
			var t := TorusMesh.new()
			t.inner_radius = 0.5
			t.outer_radius = 1.0
			t.rings = 32
			t.ring_segments = 14
			out.append([t, "body"])
		"cube":
			var b := BoxMesh.new()
			b.size = Vector3.ONE * 1.4
			out.append([b, "body"])
		"blade":
			out.append([_blade(), "flat"])
		"horn":
			out.append([_horn(), "body"])
		"wing":
			out.append([_wing(1.0), "wing_r"])
			out.append([_wing(-1.0), "wing_l"])
		"crystal":
			out.append([_crystal(), "body"])
		"tail":
			out.append([_xf(_cone(0.42, 2.6, 10), Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, 0, 1.3))), "body"])
		"skull":
			out.append([_skull(), "body"])
			var sock := SphereMesh.new()
			sock.radius = 0.2
			sock.height = 0.36
			sock.radial_segments = 12
			sock.rings = 6
			var sd := SurfaceTool.new()
			for sx in [-0.29, 0.29]:
				sd.append_from(sock, 0, Transform3D(Basis().scaled(Vector3(1.0, 0.9, 0.6)), Vector3(sx, 0.02, -0.7)))
			sd.append_from(_cone(0.09, 0.2, 3), 0, Transform3D(Basis(Vector3.RIGHT, PI).scaled(Vector3(1, 1, 0.5)), Vector3(0, -0.2, -0.86)))
			out.append([sd.commit(), "dark"])
			var e := SphereMesh.new()
			e.radius = 0.09
			e.height = 0.18
			e.radial_segments = 10
			e.rings = 6
			var st := SurfaceTool.new()
			st.append_from(e, 0, Transform3D(Basis(), Vector3(-0.28, 0.02, -0.76)))
			st.append_from(e, 0, Transform3D(Basis(), Vector3(0.28, 0.02, -0.76)))
			out.append([st.commit(), "glow"])
		"eye":
			var s := SphereMesh.new()
			s.radius = 1.0
			s.height = 2.0
			s.radial_segments = 32
			s.rings = 16
			out.append([s, "eye"])
		"crown":
			out.append([_crown(), "body"])
			var g := SphereMesh.new()
			g.radius = 0.11
			g.height = 0.22
			g.radial_segments = 8
			g.rings = 4
			var st := SurfaceTool.new()
			for i in 6:
				var an := TAU * i / 6.0
				st.append_from(g, 0, Transform3D(Basis(), Vector3(cos(an) * 0.86, 0.05, sin(an) * 0.86)))
			out.append([st.commit(), "glow"])
		"rune":
			var q := QuadMesh.new()
			q.size = Vector2(2, 2)
			out.append([q, "rune"])
	_meshes[prim] = out
	return out


static func _xf(mesh: Mesh, xf: Transform3D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.append_from(mesh, 0, xf)
	return st.commit()


static func _cone(r: float, h: float, segs: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = 0.0
	c.bottom_radius = r
	c.height = h
	c.radial_segments = segs
	c.rings = 1
	return c


## Flat crescent blade in the XZ plane, tips sweeping back (+Z), with a ridge along its middle.
static func _blade() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 24
	var outer: Array = []
	var inner: Array = []
	var top: Array = []
	var bot: Array = []
	for i in n + 1:
		var t := float(i) / n
		var an := lerpf(-1.9, 1.9, t)
		var w := sin(t * PI)                      # 0 at the tips
		var o := Vector3(sin(an), 0, -cos(an))
		var inn := o.lerp(Vector3(sin(an) * 0.72, 0, -cos(an) * 0.72 + 0.32), w)
		var m := o * 0.6 + inn * 0.4
		outer.append(o)
		inner.append(inn)
		top.append(m + Vector3(0, 0.07 * w, 0))
		bot.append(m - Vector3(0, 0.07 * w, 0))
	for i in n:
		for strip in [[outer, top], [top, inner], [inner, bot], [bot, outer]]:
			var e0: Array = strip[0]
			var e1: Array = strip[1]
			st.add_vertex(e0[i]); st.add_vertex(e0[i + 1]); st.add_vertex(e1[i])
			st.add_vertex(e0[i + 1]); st.add_vertex(e1[i + 1]); st.add_vertex(e1[i])
	st.generate_normals()
	return st.commit()


## Curved horn: a tapered tube sweeping up and back from the origin.
static func _horn() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := 12
	var segs := 10
	var pts: Array = []
	for i in rings + 1:
		var t := float(i) / rings
		var an := t * 1.6
		var c := Vector3(0, sin(an) * 1.1, 0.5 - cos(an) * 1.1 + 0.6)      # arcs up and back
		c = Vector3(0, c.y - 0.2, -c.z + 1.0)
		var r := 0.32 * (1.0 - t) + 0.005
		var tangent := Vector3(0, cos(an), -sin(an)).normalized()
		var side := Vector3.RIGHT
		var up := tangent.cross(side).normalized()
		var ring: Array = []
		for k in segs:
			var a := TAU * k / segs
			ring.append(c + (side * cos(a) + up * sin(a)) * r)
		pts.append(ring)
	for i in rings:
		for k in segs:
			var a: Vector3 = pts[i][k]
			var b: Vector3 = pts[i][(k + 1) % segs]
			var c2: Vector3 = pts[i + 1][k]
			var d: Vector3 = pts[i + 1][(k + 1) % segs]
			st.add_vertex(a); st.add_vertex(c2); st.add_vertex(b)
			st.add_vertex(b); st.add_vertex(c2); st.add_vertex(d)
	st.generate_normals()
	return st.commit()


## One wing in the XZ plane reaching out along +X (side = 1) or -X (side = -1), scalloped trailing edge.
static func _wing(side: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lead: Array = []
	var trail: Array = []
	var n := 36
	for i in n + 1:
		var t := float(i) / n
		var x := 0.12 + t * 2.0
		var y := sin(t * PI * 0.8) * 0.22 - t * t * 0.1
		var lz := -0.35 - sin(t * PI) * 0.22 + t * t * 0.45
		var chord := lerpf(1.15, 0.3, pow(t, 0.8))
		var scallop := 0.22 * pow(absf(sin(t * 6.0 * PI * 0.5)), 0.6) * smoothstep(0.15, 0.4, t)
		lead.append(Vector3(x * side, y, lz))
		trail.append(Vector3(x * side, y - 0.03, lz + chord - scallop))
	for i in n:
		var a: Vector3 = lead[i]
		var b: Vector3 = lead[i + 1]
		var c: Vector3 = trail[i]
		var d: Vector3 = trail[i + 1]
		var m0 := (a + c) * 0.5 + Vector3(0, 0.04, 0)
		var m1 := (b + d) * 0.5 + Vector3(0, 0.04, 0)
		for tri in [[a, b, m0], [b, m1, m0], [m0, m1, c], [m1, d, c]]:
			if side > 0.0:
				st.add_vertex(tri[0]); st.add_vertex(tri[1]); st.add_vertex(tri[2])
			else:
				st.add_vertex(tri[0]); st.add_vertex(tri[2]); st.add_vertex(tri[1])
	st.generate_normals()
	return st.commit()


## Hexagonal bipyramid along Z, flat shaded.
static func _crystal() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mid: Array = []
	for k in 6:
		var a := TAU * k / 6.0
		mid.append(Vector3(cos(a) * 0.42, sin(a) * 0.42, 0.0))
	var tip_f := Vector3(0, 0, -1.15)
	var tip_b := Vector3(0, 0, 0.75)
	for k in 6:
		var a: Vector3 = mid[k]
		var b: Vector3 = mid[(k + 1) % 6]
		st.set_normal((b - a).cross(tip_f - a).normalized())
		st.add_vertex(a); st.add_vertex(tip_f); st.add_vertex(b)
		st.set_normal((tip_b - a).cross(b - a).normalized())
		st.add_vertex(a); st.add_vertex(b); st.add_vertex(tip_b)
	return st.commit()


## Skull: cranium, cheeks, jaw and a row of teeth, merged into one mesh (eyes are a separate glow mesh).
static func _skull() -> ArrayMesh:
	var st := SurfaceTool.new()
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.radial_segments = 20
	sph.rings = 12
	st.append_from(sph, 0, Transform3D(Basis().scaled(Vector3(0.8, 0.78, 0.92)), Vector3(0, 0.2, 0.08)))       # cranium
	st.append_from(sph, 0, Transform3D(Basis().scaled(Vector3(0.6, 0.45, 0.5)), Vector3(0, -0.12, -0.35)))      # face
	for sx in [-1.0, 1.0]:
		st.append_from(sph, 0, Transform3D(Basis().scaled(Vector3(0.2, 0.16, 0.3)), Vector3(sx * 0.42, -0.18, -0.38)))  # cheekbones
	st.append_from(sph, 0, Transform3D(Basis().scaled(Vector3(0.42, 0.2, 0.4)), Vector3(0, -0.56, -0.3)))       # jaw
	var tooth := BoxMesh.new()
	tooth.size = Vector3(0.07, 0.12, 0.06)
	for row in [-0.38, -0.5]:
		for i in 6:
			var x := (i - 2.5) * 0.085
			st.append_from(tooth, 0, Transform3D(Basis(), Vector3(x, row, -0.66 + absf(x) * 0.5)))
	return st.commit()


## Crown: a band with six points (axis Y).
static func _crown() -> ArrayMesh:
	var st := SurfaceTool.new()
	var band := CylinderMesh.new()
	band.top_radius = 0.9
	band.bottom_radius = 0.82
	band.height = 0.32
	band.radial_segments = 24
	band.rings = 1
	band.cap_top = false
	band.cap_bottom = false
	st.append_from(band, 0, Transform3D())
	var inner := CylinderMesh.new()
	inner.top_radius = 0.84
	inner.bottom_radius = 0.76
	inner.height = 0.32
	inner.radial_segments = 24
	inner.rings = 1
	inner.cap_top = false
	inner.cap_bottom = false
	st.append_from(inner, 0, Transform3D(Basis().scaled(Vector3(-1, 1, 1)), Vector3.ZERO))
	for i in 6:
		var an := TAU * (i + 0.5) / 6.0
		var c := _cone(0.17, 0.55, 4)
		st.append_from(c, 0, Transform3D(Basis(), Vector3(cos(an) * 0.86, 0.42, sin(an) * 0.86)))
	return st.commit()
