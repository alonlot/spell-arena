class_name MorphParts
extends RefCounted
## Geometry and materials of the body parts a morph spell grows (see Morph): feathered or membrane
## wings, a segmented scorpion tail, claws, horns, spider legs, tentacles and a second pair of arms.
## Everything is built in code: static parts as tapered tubes along curves (SurfaceTool), moving
## parts as chains of rigid segments or as surfaces rebuilt every frame (wings, tentacles).
## The body frame of all parts: +X right, +Y up, +Z back (the game's forward is -Z).

const PATTERN := {plain = 0.0, feather = 1.0, membrane = 2.0, chitin = 3.0, horn = 4.0, skin = 5.0}

static var _shader: Shader
static var _shader_a: Shader


static func _code(transparent: bool) -> String:
	return """
shader_type spatial;
render_mode cull_disabled%s;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec4 rim_color : source_color = vec4(1.0);
uniform float glow = 0.0;
uniform float rim = 0.35;
uniform float metal = 0.0;
uniform float rough = 0.6;
uniform float alpha = 1.0;
uniform float pattern = 0.0;
uniform float dissolve = 0.0;
uniform float flicker = 0.0;
uniform float coat = 0.0;
uniform float backlight = 0.0;
// multimesh feathers: the instance color is the base, INSTANCE_CUSTOM the tip color (rgb) and the heat (a)
uniform float mm_grad = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
varying vec4 v_custom;
void vertex() {
	v_custom = INSTANCE_CUSTOM;
}
void fragment() {
	vec3 col = COLOR.rgb;
	float heat = 1.0 - COLOR.a;   // vertex alpha below 1 marks hot parts (joint membranes, stinger tip)
	if (mm_grad > 0.5) {
		col = mix(COLOR.rgb, v_custom.rgb, smoothstep(0.08, 1.0, UV.y));
		heat = v_custom.a;
	}
	// vertex colors hold sRGB palette colors: to linear, or everything comes out pale
	vec3 c = pow(col, vec3(2.2)) * tint.rgb;
	float n = texture(noise_tex, UV * vec2(1.7, 3.1)).r;
	float pat = 1.0;
	float edge = 0.0;
	float cut = 1.0;
	if (pattern > 0.5 && pattern < 1.5) {
		// feather: a pale shaft, fine barbs slanting toward the tip, a frayed edge
		float dx = abs(UV.x - 0.5);
		float shaft = smoothstep(0.035, 0.0, dx) * smoothstep(1.0, 0.55, UV.y);
		float nb = texture(noise_tex, UV * vec2(2.0, 22.0)).r;
		float barbs = 0.84 + 0.16 * sin(UV.y * 140.0 - dx * 90.0 + nb * 3.0);
		pat = barbs * (1.0 + shaft * 0.35) * (0.9 + 0.2 * nb);
		edge = smoothstep(0.3, 0.5, dx);
		// a few splits in the vane and a ragged rim
		cut = step(dx, 0.5 - 0.09 * nb * smoothstep(0.2, 0.9, UV.y));
	} else if (pattern > 1.5 && pattern < 2.5) {
		// membrane: veins and a thin translucent glow
		float v = abs(sin(UV.x * 18.0 + n * 6.0)) ;
		pat = 0.75 + 0.25 * smoothstep(0.0, 0.25, v);
		edge = 1.0 - smoothstep(0.0, 0.15, v);
	} else if (pattern > 2.5 && pattern < 3.5) {
		// chitin: glossy plates with fine pits and a darker seam at each end
		float s = fract(UV.y * 1.0);
		pat = 0.72 + 0.28 * smoothstep(0.0, 0.12, s) * smoothstep(1.0, 0.85, s);
		float pits = texture(noise_tex, UV * vec2(6.0, 9.0)).r;
		pat *= 0.88 + 0.12 * n + 0.08 * smoothstep(0.55, 0.75, pits);
	} else if (pattern > 3.5 && pattern < 4.5) {
		// horn: growth rings
		pat = 0.8 + 0.2 * sin(UV.y * 70.0 + n * 4.0);
	} else if (pattern > 4.5) {
		// skin: soft mottling and suckers along one side
		pat = 0.8 + 0.2 * n;
		float suck = smoothstep(0.3, 0.0, length(vec2(fract(UV.y * 14.0) - 0.5, (UV.x - 0.5) * 3.0)));
		pat -= suck * 0.25 * step(0.5, UV.x);
	}
	vec3 albedo = c * pat * (0.82 + 0.36 * n);
	ALBEDO = albedo;
	METALLIC = metal;
	ROUGHNESS = rough;
	if (coat > 0.0) {
		CLEARCOAT = coat;
		CLEARCOAT_ROUGHNESS = 0.12;
	}
	if (backlight > 0.0) {
		BACKLIGHT = c * backlight;
	}
	float f = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	float fl = 1.0 + flicker * (0.35 * sin(TIME * 13.0 + UV.y * 9.0 + n * 6.0));
	EMISSION = (c * pat * glow * fl + rim_color.rgb * f * rim * 0.6 + rim_color.rgb * edge * glow * 0.3);
	// hot parts: fiery feather edges and tips, glowing joints
	// feathers: only the vane edges burn (in the rim color, so dark tips still glow at the rim)
	float hz = (mm_grad > 0.5) ? (1.7 * edge * smoothstep(0.3, 0.95, UV.y) + 0.5 * smoothstep(0.85, 1.0, UV.y)) : 1.6;
	vec3 hcol = (mm_grad > 0.5) ? max(rim_color.rgb, c) : c;
	EMISSION += hcol * heat * hz * fl * (0.85 + 0.3 * n);
	%s
}
""" % [", depth_draw_always" if transparent else "",
		"ALPHA = alpha * (0.55 + 0.45 * f) * step(dissolve, n * 0.999 + 0.001) * cut;" if transparent
		else "ALPHA_SCISSOR_THRESHOLD = 0.5; ALPHA = step(dissolve, n * 0.999 + 0.001) * cut;"]


## Material of a part. kind: core (glows), solid, glass, metal, stone. The vertex colors carry the palette.
static func material(kind: String, pattern: String, rim_c: Color, glow := 0.0, flicker := 0.0) -> ShaderMaterial:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = _code(false)
		_shader_a = Shader.new()
		_shader_a.code = _code(true)
	var m := ShaderMaterial.new()
	m.shader = _shader_a if kind == "glass" else _shader
	m.set_shader_parameter("noise_tex", Vfx.noise())
	m.set_shader_parameter("pattern", PATTERN.get(pattern, 0.0))
	m.set_shader_parameter("rim_color", rim_c)
	m.set_shader_parameter("flicker", flicker)
	match kind:
		"core":
			m.set_shader_parameter("glow", 1.6 + glow)
			m.set_shader_parameter("rim", 1.2)
			m.set_shader_parameter("rough", 0.5)
		"glass":
			m.set_shader_parameter("glow", 0.5 + glow * 0.5)
			m.set_shader_parameter("rim", 1.5)
			m.set_shader_parameter("rough", 0.05)
			m.set_shader_parameter("alpha", 0.5)
		"metal":
			m.set_shader_parameter("metal", 0.95)
			m.set_shader_parameter("rough", 0.28)
			m.set_shader_parameter("glow", glow * 0.3)
			m.set_shader_parameter("rim", 0.4)
		"stone":
			m.set_shader_parameter("rough", 0.95)
			m.set_shader_parameter("glow", glow * 0.2)
			m.set_shader_parameter("rim", 0.1)
		_:
			m.set_shader_parameter("rough", 0.55 if pattern != "chitin" else 0.26)
			m.set_shader_parameter("glow", 0.06 + glow * 0.5)
			m.set_shader_parameter("rim", 0.35)
	if pattern in ["chitin", "horn"] and kind != "stone":
		m.set_shader_parameter("coat", 0.8 if pattern == "chitin" else 0.4)
	if pattern in ["feather", "membrane"]:
		m.set_shader_parameter("backlight", 0.45)
	return m


static func _basis_y(d: Vector3) -> Basis:
	var y := d.normalized()
	var ref := Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT
	var x := y.cross(ref).normalized()
	return Basis(x, y, x.cross(y))


## A tapered tube along a curve (points with radii), with UV.y along the tube and colors from c0 to c1.
## flat: radius multiplier on the local X axis (1 = round).
static func tube(points: Array, radii: Array, segs: int, c0: Color, c1: Color, cap := true, flat := 1.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := points.size()
	var rings: Array = []
	var prev_side := Vector3.ZERO
	for i in n:
		var p: Vector3 = points[i]
		var tan: Vector3
		if i == 0:
			tan = (points[1] - p)
		elif i == n - 1:
			tan = (p - points[i - 1])
		else:
			tan = (points[i + 1] - points[i - 1])
		tan = tan.normalized()
		var side := prev_side
		if side == Vector3.ZERO or absf(side.dot(tan)) > 0.95:
			side = tan.cross(Vector3.UP if absf(tan.y) < 0.9 else Vector3.RIGHT).normalized()
		side = (side - tan * side.dot(tan)).normalized()
		prev_side = side
		var up := tan.cross(side).normalized()
		var ring: Array = []
		for k in segs:
			var a := TAU * k / segs
			ring.append(p + (side * cos(a) * flat + up * sin(a)) * float(radii[i]))
		rings.append(ring)
	for i in n - 1:
		var v0 := float(i) / (n - 1)
		var v1 := float(i + 1) / (n - 1)
		var ca := c0.lerp(c1, v0)
		var cb := c0.lerp(c1, v1)
		for k in segs:
			var k2 := (k + 1) % segs
			var u0 := float(k) / segs
			var u1 := float(k + 1) / segs
			var a: Vector3 = rings[i][k]
			var b: Vector3 = rings[i][k2]
			var c: Vector3 = rings[i + 1][k]
			var d: Vector3 = rings[i + 1][k2]
			_v(st, a, Vector2(u0, v0), ca); _v(st, c, Vector2(u0, v1), cb); _v(st, b, Vector2(u1, v0), ca)
			_v(st, b, Vector2(u1, v0), ca); _v(st, c, Vector2(u0, v1), cb); _v(st, d, Vector2(u1, v1), cb)
	if cap:
		var p0: Vector3 = points[0]
		for k in segs:
			_v(st, p0, Vector2(0.5, 0.0), c0); _v(st, rings[0][k], Vector2(0, 0), c0); _v(st, rings[0][(k + 1) % segs], Vector2(1, 0), c0)
	st.generate_normals()
	return st.commit()


static func _v(st: SurfaceTool, p: Vector3, uv: Vector2, c: Color) -> void:
	st.set_color(c)
	st.set_uv(uv)
	st.add_vertex(p)


## A curved claw (or stinger) from the origin along +Y bending toward -Z: length l, base radius r.
static func claw(l: float, r: float, bend: float, c0: Color, c1: Color) -> ArrayMesh:
	var pts: Array = []
	var rad: Array = []
	var n := 9
	for i in n:
		var t := float(i) / (n - 1)
		var a := t * bend
		pts.append(Vector3(0, sin(a) / maxf(bend, 0.01) * l, -(1.0 - cos(a)) / maxf(bend, 0.01) * l))
		rad.append(r * pow(1.0 - t, 0.85) + 0.002)
	return tube(pts, rad, 7, c0, c1, true, 0.7)


## A horn that sweeps back from the brow and curls (ram or demon). side 1 right, -1 left.
static func horn(side: float, curl: float, l: float, r: float, c0: Color, c1: Color) -> ArrayMesh:
	var pts: Array = []
	var rad: Array = []
	var n := 40
	for i in n:
		var t := float(i) / (n - 1)
		var a := t * curl
		# out first (past a hat's brim), up a little, then back and down around in a ram's curl
		var out := 0.42 * l * pow(t, 0.85) + 0.08 * l * sin(a)
		var p := Vector3(side * (0.07 + out), sin(a) * l * 0.3 + t * 0.06 * l, (1.0 - cos(a)) * l * 0.34)
		pts.append(p)
		# growth ridges, fading toward the smooth tip
		var ridge := 1.0 + 0.07 * maxf(0.0, sin(t * 70.0)) * (1.0 - t)
		rad.append((r * pow(1.0 - t, 0.85) + 0.004) * ridge)
	return tube(pts, rad, 12, c0, c1, true, 0.8)


# ================================================================ wings
## A wing that follows the morph every frame. "feather": layered feathers (primaries, secondaries, tertials,
## greater, median and lesser coverts, the alula), each a cambered, curved feather drawn as a multimesh
## instance, so a pose only moves ~90 transforms. "membrane": skin between fingers (ImmediateMesh).
## The arm is a bird's: shoulder, elbow, wrist and hand. At rest it folds in a Z against the back (the
## wrist a little above the shoulder, the hand pointing down) and the feathers lie flat along the back,
## tips about the calves. In flight it spreads (a glide, and the strokes of a flap: the upstroke bends
## the wrist and sweeps the hand back, the downstroke spreads and the primaries fan out, the hand lagging
## behind the arm). Colors: light coverts, flight feathers darkening to their tips. side 1 right, -1 left.
class Wing:
	var node := Node3D.new()
	var mesh := ImmediateMesh.new()     # membrane wings
	var skin: MeshInstance3D
	var side := 1.0
	var style := "feather"
	var c1 := Color.WHITE
	var c2 := Color.WHITE
	var c3 := Color.WHITE
	var span := 1.0
	var heat := 0.0                     # fiery edges (fire 1, glowing styles less)
	var tips: Array = []                # tip points of the last pose (node space), for particles
	var mm_flight: MultiMesh
	var mm_cov: MultiMesh
	var bones: Array = []               # leading-edge arm segments
	var feathers: Array = []            # [layer, t, length, width, lift, jitter] per instance
	var cov_start := 0
	var cols: Array = []                # [base, tip] per feather
	var record := false                 # tools: keep the last pose's feather transforms in rec
	var rec: Array = []
	const L := [0.42, 0.58, 0.62]
	## Joint positions (right wing, metres at span 1, from the shoulder; +X out, +Y up, +Z back) and the
	## way the feathers trail at the shoulder, elbow, wrist and hand tip.
	## [elbow, wrist, hand tip, then the trailing directions at the shoulder, elbow, wrist and tip, then the
	## surface normal (the upper side) at the same four points]
	const REST := [Vector3(0.12, -0.1, 0.12), Vector3(0.21, 0.22, 0.16), Vector3(0.06, -0.3, 0.24),
		Vector3(-0.1, -1.0, 0.16), Vector3(-0.05, -1.0, 0.2), Vector3(-0.06, -1.0, 0.16), Vector3(-0.2, -1.0, 0.18),
		Vector3(0.3, 0.0, 1.0), Vector3(0.35, 0.0, 1.0), Vector3(0.45, 0.05, 1.0), Vector3(0.2, 0.0, 1.0)]
	const GLIDE := [Vector3(0.42, 0.1, 0.05), Vector3(0.92, 0.2, 0.12), Vector3(1.48, 0.16, 0.34),
		Vector3(0.0, -0.06, 1.0), Vector3(0.05, -0.06, 1.0), Vector3(0.2, -0.04, 1.0), Vector3(0.95, -0.02, 0.4),
		Vector3(-0.08, 1.0, 0.0), Vector3(-0.1, 1.0, 0.05), Vector3(-0.08, 1.0, 0.05), Vector3(-0.05, 1.0, 0.0)]
	const UP := [Vector3(0.28, 0.36, 0.12), Vector3(0.5, 0.74, 0.24), Vector3(0.66, 1.02, 0.62),
		Vector3(0.0, -0.2, 1.0), Vector3(0.05, -0.25, 1.0), Vector3(0.3, -0.3, 1.0), Vector3(0.7, 0.35, 0.8),
		Vector3(-0.7, 0.7, 0.1), Vector3(-0.8, 0.6, 0.15), Vector3(-0.85, 0.5, 0.2), Vector3(-0.7, 0.5, 0.3)]
	const DOWN := [Vector3(0.4, -0.1, -0.06), Vector3(0.86, -0.38, -0.14), Vector3(1.26, -0.7, -0.05),
		Vector3(0.0, 0.2, 1.0), Vector3(0.05, 0.25, 1.0), Vector3(0.25, 0.25, 1.0), Vector3(0.85, -0.45, 0.35),
		Vector3(0.3, 1.0, 0.05), Vector3(0.4, 0.9, 0.1), Vector3(0.5, 0.85, 0.1), Vector3(0.55, 0.8, 0.0)]

	func _init(s: float, st: String, a: Color, b: Color, c: Color, mat: Material, sp: float) -> void:
		side = s
		style = st
		c1 = a
		c2 = b
		c3 = c
		span = sp
		node.name = "Wing"
		if style == "membrane":
			skin = MeshInstance3D.new()
			skin.mesh = mesh
			skin.material_override = mat
			skin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			node.add_child(skin)
		else:
			_build_feathers(mat)
		for k in 3:
			var bm := MeshInstance3D.new()
			var r0: float = [0.05, 0.036, 0.024][k] * span
			var r1: float = [0.036, 0.024, 0.008][k] * span
			var lead := c2.lerp(Color(1.0, 0.97, 0.9), 0.1)
			bm.mesh = MorphParts.tube([Vector3.ZERO, Vector3(0, 0.5, 0), Vector3(0, 1.0, 0)], [r0, (r0 + r1) * 0.55, r1], 8,
				lead.darkened(0.15) if style != "membrane" else c1.darkened(0.25), lead if style != "membrane" else c1.darkened(0.1))
			bm.material_override = mat
			node.add_child(bm)
			bones.append(bm)

	## Heat of the feather edges (emission): set by the morph from its style.
	func set_heat(h: float) -> void:
		heat = h

	func _build_feathers(mat: Material) -> void:
		var m2: Material = mat
		if mat is ShaderMaterial and (mat as ShaderMaterial).shader != null and "mm_grad" in (mat as ShaderMaterial).shader.code:
			m2 = (mat as ShaderMaterial).duplicate()
			(m2 as ShaderMaterial).set_shader_parameter("mm_grad", 1.0)
			# the feathers are lit and shaded; only their hot edges and tips glow (heat)
			var g0: float = (m2 as ShaderMaterial).get_shader_parameter("glow")
			(m2 as ShaderMaterial).set_shader_parameter("glow", minf(g0, 0.08))
			(m2 as ShaderMaterial).set_shader_parameter("rim", 0.2)
		# [layer, t from the shoulder (0) to the hand tip (1), length, width, lift above the wing]
		# flight feathers: tertials, secondaries, primaries (lift grows outward: each overlaps the next)
		for i in 3:
			feathers.append(["tert", lerpf(0.03, 0.17, i / 2.0), lerpf(0.4, 0.48, i / 2.0), 0.17, 0.0])
		for i in 12:
			var f := i / 11.0
			# the trailing edge bows out a little between the body and the wrist
			feathers.append(["sec", lerpf(0.21, 0.6, f), lerpf(0.5, 0.58, f) + 0.05 * sin(f * PI), 0.15, 0.003 * i])
		for i in 10:
			var f := i / 9.0
			var ln := lerpf(0.62, 0.86, smoothstep(0.0, 0.75, f)) - 0.08 * smoothstep(0.8, 1.0, f)
			feathers.append(["pri", lerpf(0.64, 0.99, f), ln, lerpf(0.13, 0.1, f), 0.036 + 0.003 * i])
		cov_start = feathers.size()
		for i in 20:
			var f := i / 19.0
			feathers.append(["gc", lerpf(0.04, 0.97, f), lerpf(0.24, 0.3, f), 0.13, 0.075])
		for i in 17:
			var f := i / 16.0
			feathers.append(["mc", lerpf(0.03, 0.9, f), 0.15, 0.11, 0.095])
		for i in 24:
			var f := i / 23.0
			feathers.append(["lc", lerpf(0.0, 0.85, f), 0.085, 0.075, 0.11 + 0.002 * (i % 2)])
		for i in 3:
			feathers.append(["alula", 0.62 + i * 0.012, 0.16 - i * 0.025, 0.06, 0.12])
		var narrow := -side
		mm_flight = _mm(MorphParts.feather_mesh(narrow, 0.32, false), cov_start)
		mm_cov = _mm(MorphParts.feather_mesh(narrow, 0.45, true), feathers.size() - cov_start)
		for mm in [mm_flight, mm_cov]:
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = m2
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			node.add_child(mi)
		# colors do not change with the pose: set them once
		for i in feathers.size():
			var fe: Array = feathers[i]
			var lay: String = fe[0]
			var j := 0.92 + 0.16 * fposmod(sin(i * 12.9898) * 43758.5453, 1.0)
			var base: Color
			var tip: Color
			var h := heat
			# rows read apart like a bird's: light small coverts along the leading edge, warmer greater
			# coverts, flight feathers in the main color darkening to near-black tips (the primaries most)
			var lite := c2.lerp(Color(1.0, 0.97, 0.9), 0.18)
			match lay:
				"pri":
					base = c1.lerp(c2, 0.15)
					tip = c1.darkened(0.68).lerp(c3.darkened(0.6), 0.15)
				"sec", "tert":
					base = c1.lerp(c2, 0.3 if lay == "sec" else 0.45)
					tip = c1.darkened(0.45 if lay == "sec" else 0.3)
				"gc":
					base = c1.lerp(c2, 0.45)
					tip = c1.lerp(c2, 0.7).darkened(0.12)
				"mc":
					base = c2.lerp(c1, 0.3)
					tip = lite.darkened(0.08)
				_:
					base = lite.darkened(0.1)
					tip = lite
			# a little variety between neighbours (bars and odd feathers)
			if lay in ["pri", "sec"] and i % 3 == 1:
				tip = tip.darkened(0.15)
			fe.append(j)
			cols.append([Color(base.r * j, base.g * j, base.b * j), Color(minf(1.0, tip.r * j), minf(1.0, tip.g * j), minf(1.0, tip.b * j))])
			var mm: MultiMesh = mm_flight if i < cov_start else mm_cov
			var k := i if i < cov_start else i - cov_start
			mm.set_instance_color(k, Color(base.r * j, base.g * j, base.b * j, 1.0))
			mm.set_instance_custom_data(k, Color(minf(1.0, tip.r * j), minf(1.0, tip.g * j), minf(1.0, tip.b * j), 0.0))

	func _mm(m: Mesh, n: int) -> MultiMesh:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = m
		mm.instance_count = n
		return mm

	## Heat goes into the custom data's alpha (per layer: flight feathers burn most).
	func _apply_heat() -> void:
		if mm_flight == null:
			return
		for i in feathers.size():
			var mm: MultiMesh = mm_flight if i < cov_start else mm_cov
			var k := i if i < cov_start else i - cov_start
			var cd := mm.get_instance_custom_data(k)
			var lay: String = feathers[i][0]
			var hk := 1.0 if lay == "pri" else (0.65 if lay == "sec" or lay == "tert" else (0.25 if lay == "gc" else 0.08))
			cd.a = heat * hk
			mm.set_instance_custom_data(k, cd)

	var _heat_set := -1.0
	var _fold := 1.0                    # 0 at rest: the inner flight feathers tuck under the primaries
	var _nrm: Array = []                # the surface normal at the shoulder, elbow, wrist and tip

	static func _mix(a: Array, b: Array, k: float) -> Array:
		var out: Array = []
		for i in a.size():
			out.append((a[i] as Vector3).lerp(b[i], k))
		return out

	## open: 0 folded rest .. 1 flight; beat: how far the flap swings (0 = glide); phase: the flap's angle;
	## t: time (breathing and flutter).
	## reach: 0..1 sweeps the downstroke forward (the player's own view, so the tips come into it).
	func pose_flight(open: float, beat: float, phase: float, t: float, reach := 0.0) -> void:
		var sw := sin(phase)
		var sl := sin(phase - 0.75)      # the hand lags behind the arm
		var down: Array = DOWN
		if reach > 0.0:
			down = DOWN.duplicate()
			down[0] = (DOWN[0] as Vector3) + Vector3(0, 0.1, -0.35) * reach
			down[1] = (DOWN[1] as Vector3) + Vector3(0, 0.25, -0.85) * reach
			down[2] = (DOWN[2] as Vector3) + Vector3(-0.1, 0.4, -1.2) * reach
			down[6] = (DOWN[6] as Vector3).lerp(Vector3(0.5, -0.3, -0.8), reach)
		var f1: Array = _mix(GLIDE, UP if sw > 0.0 else down, absf(sw) * beat)
		var f2: Array = _mix(GLIDE, UP if sl > 0.0 else down, absf(sl) * beat)
		f1[2] = f2[2]
		f1[6] = f2[6]
		var rest: Array = REST.duplicate()
		var br := sin(t * 1.7) * 0.015
		rest[1] = (rest[1] as Vector3) + Vector3(br * 0.5, br, -br * 0.5)
		rest[2] = (rest[2] as Vector3) + Vector3(br, br * 0.4, 0.0)
		var p: Array = _mix(rest, f1, open)
		var m := Vector3(side, 1, 1)
		var j0 := Vector3.ZERO
		var j1: Vector3 = (p[0] as Vector3) * m * span
		var j2: Vector3 = (p[1] as Vector3) * m * span
		var j3: Vector3 = (p[2] as Vector3) * m * span
		var tr: Array = []
		for k in 4:
			tr.append(((p[3 + k] as Vector3) * m).normalized())
		_nrm.clear()
		for k in 4:
			_nrm.append(((p[7 + k] as Vector3) * Vector3(side, 1, 1)).normalized())
		_fold = open
		_draw(j0, j1, j2, j3, tr, t, beat * open)

	## Old pose call (elev, sweep, elbow, wrist folds, ripple, twist): mapped onto the new poses.
	func pose(elev: float, _sweep: float, _f1: float, _f2: float, ripple: float, _twist := 0.0) -> void:
		pose_flight(clampf(1.0 - elev / 1.45, 0.0, 1.0), 0.0, 0.0, ripple)

	## A point on the leading edge and the trailing direction there, t 0 (shoulder) .. 1 (hand tip).
	func _edge(t: float, j: Array, tr: Array) -> Array:
		var seg := 0
		var u := 0.0
		if t < 0.28:
			seg = 0
			u = t / 0.28
		elif t < 0.62:
			seg = 1
			u = (t - 0.28) / 0.34
		else:
			seg = 2
			u = (t - 0.62) / 0.38
		var a: Vector3 = j[seg]
		var b: Vector3 = j[seg + 1]
		var ta: Vector3 = tr[seg]
		var tb: Vector3 = tr[seg + 1]
		var along := (b - a).normalized()
		var nn := Vector3.UP
		if _nrm.size() == 4:
			nn = (_nrm[seg] as Vector3).lerp(_nrm[seg + 1], u).normalized()
		return [a.lerp(b, u), ta.lerp(tb, u).normalized(), along, nn]

	func _draw(j0: Vector3, j1: Vector3, j2: Vector3, j3: Vector3, tr: Array, t: float, flying: float) -> void:
		var js: Array = [j0, j1, j2, j3]
		for k in 3:
			MorphParts.span_local(bones[k], js[k], js[k + 1], 1.0)
		tips.clear()
		if style == "membrane":
			var d1 := (j2 - j1).normalized()
			var d2 := (j3 - j2).normalized()
			var w: Vector3 = tr[1]
			var nrm := w.cross(d1).normalized() * side
			if _nrm.size() == 4:
				nrm = ((_nrm[1] as Vector3) + (_nrm[2] as Vector3)).normalized()
			mesh.clear_surfaces()
			mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			_membrane(j0, j1, j2, j3, d1, d2, (j1 - j0).normalized(), w, nrm, t)
			mesh.surface_end()
			return
		if _heat_set != heat:
			_heat_set = heat
			_apply_heat()
		var hand := (j3 - j2).normalized()
		if record:
			rec.clear()
		for i in feathers.size():
			var fe: Array = feathers[i]
			var lay: String = fe[0]
			var ft: float = fe[1]
			var e := _edge(ft, js, tr)
			var p: Vector3 = e[0]
			var dir: Vector3 = e[1]
			var along: Vector3 = e[2]
			var ln: float = float(fe[2]) * span * (0.5 + 0.5 * float(fe[5]))
			var wd: float = float(fe[3]) * span
			var back := 0.0
			match lay:
				"pri":
					# the primaries fan from the trailing direction toward the hand, spreading like fingers
					# in flight; folded they lie shorter, stacked under the secondaries
					var f := clampf((ft - 0.64) / 0.35, 0.0, 1.0)
					dir = dir.lerp(hand, (0.15 + 0.75 * f * f) * lerpf(0.35, 1.0, _fold)).normalized()
					ln *= lerpf(0.95, 1.0, _fold)
					back = 0.1
				"sec", "tert":
					back = 0.1
					ln *= lerpf(0.7, 1.0, _fold)
				"gc":
					back = 0.07
				"mc":
					back = 0.035
				"lc":
					back = 0.0
				"alula":
					var t2: Vector3 = tr[2]
					dir = (along * 0.7 - t2 * 0.1 + hand * 0.2).normalized()
			# the feather's upper side: from the wing's surface normal, kept square to the feather
			var nrm: Vector3 = e[3]
			nrm = nrm - dir * nrm.dot(dir)
			if nrm.length_squared() < 1e-6:
				nrm = dir.cross(along) * side
			if nrm.length_squared() < 1e-6:
				nrm = Vector3.BACK
			nrm = nrm.normalized()
			# flutter in flight: the outer feathers bend with the air
			if flying > 0.01:
				dir = (dir + nrm * sin(t * 23.0 + ft * 9.0 + i) * 0.04 * flying * ft).normalized()
			var base := p + dir * back * span + nrm * float(fe[4]) * span
			var y := dir
			var z := (nrm - y * nrm.dot(y)).normalized()
			var x := y.cross(z)
			var tf := Transform3D(Basis(x * wd, y * ln, z * wd), base)
			if record:
				rec.append(tf)
			if i < cov_start:
				mm_flight.set_instance_transform(i, tf)
				if lay == "pri" and ft > 0.8:
					tips.append(base + y * ln)
			else:
				mm_cov.set_instance_transform(i - cov_start, tf)

	func _membrane(j0: Vector3, j1: Vector3, j2: Vector3, j3: Vector3, d1: Vector3, d2: Vector3, u: Vector3, w: Vector3,
			nrm: Vector3, ripple: float) -> void:
		# fingers spread from the wrist; the skin hangs between them, scalloped
		var fingers: Array = [j3]
		var back := d2.cross(nrm).normalized()
		if back.dot(w) < 0.0:
			back = -back
		for k in 3:
			var f := float(k + 1) / 3.0
			var dir := d2.lerp(back, f * 0.95).normalized()
			fingers.append(j2 + dir * L[2] * span * lerpf(0.95, 0.7, f))
		var root_low := j0 + w * 0.25 * span - u * 0.1 * span
		var pts: Array = fingers.duplicate()
		pts.append(j1 + (root_low - j1) * 0.0 + w * 0.42 * span)
		pts.append(root_low)
		var anchors: Array = [j2, j2, j2, j2, j1, j0]
		var cm := c1.lerp(c2, 0.5)
		for i in pts.size() - 1:
			var a: Vector3 = pts[i]
			var b: Vector3 = pts[i + 1]
			var hub: Vector3 = anchors[i] if i < 3 else (j1 if i == 3 else j0)
			# the trailing edge sags between two tips
			var mid := (a + b) * 0.5
			var sag := (hub - mid) * 0.22 + nrm * sin(ripple * 6.0 + i) * 0.03 * span
			var m := mid + sag
			var t0 := float(i) / pts.size()
			var t1 := float(i + 1) / pts.size()
			_tri(hub, a, m, Vector2(t0, 0), Vector2(t0, 1), Vector2((t0 + t1) * 0.5, 0.85), c1, c2, cm)
			_tri(hub, m, b, Vector2(t0, 0), Vector2((t0 + t1) * 0.5, 0.85), Vector2(t1, 1), c1, cm, c2)
			if i < 3:
				tips.append(a)
		_tri(j0, j1, j2, Vector2(0, 0), Vector2(0.3, 0.1), Vector2(0.6, 0.1), c1, c1, c1)
		_tri(j0, j2, root_low, Vector2(0, 0), Vector2(0.6, 0.1), Vector2(0, 0.6), c1, c1, cm)
		for k in range(1, fingers.size()):
			_bone(j2, fingers[k], 0.02 * span, 0.006 * span)


	func _tri(a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ca: Color, cb: Color, cc: Color) -> void:
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-10:
			return
		n = n.normalized()
		mesh.surface_set_normal(n); mesh.surface_set_color(ca); mesh.surface_set_uv(ua); mesh.surface_add_vertex(a)
		mesh.surface_set_normal(n); mesh.surface_set_color(cb); mesh.surface_set_uv(ub); mesh.surface_add_vertex(b)
		mesh.surface_set_normal(n); mesh.surface_set_color(cc); mesh.surface_set_uv(uc); mesh.surface_add_vertex(c)

	func _bone(a: Vector3, b: Vector3, ra: float, rb: float) -> void:
		var d := (b - a).normalized()
		var s := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
		var t := d.cross(s)
		var k := 5
		var col := c1.darkened(0.35)
		for i in k:
			var a0 := TAU * i / k
			var a1 := TAU * (i + 1) / k
			var p0 := a + (s * cos(a0) + t * sin(a0)) * ra
			var p1 := a + (s * cos(a1) + t * sin(a1)) * ra
			var q0 := b + (s * cos(a0) + t * sin(a0)) * rb
			var q1 := b + (s * cos(a1) + t * sin(a1)) * rb
			_tri(p0, q0, p1, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), col, col, col)
			_tri(p1, q0, q1, Vector2(1, 0), Vector2(0, 1), Vector2(1, 1), col, col, col)


## One feather along +Y (length 1), across X (width 1), cambered toward +Z (the upper side), its tip
## bending a little down. narrow: the side (+1 / -1 on X) of the narrow leading vane; share: that vane's
## part of the width. covert: shorter, rounder and more cupped.
static func feather_mesh(narrow: float, share: float, covert: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows: Array = [0.0, 0.06, 0.25, 0.5, 0.72, 0.88, 0.96, 1.0]
	var wid: Array = [0.16, 0.55, 0.9, 1.0, 0.95, 0.75, 0.45, 0.0] if not covert else [0.3, 0.8, 1.0, 1.0, 0.92, 0.7, 0.4, 0.0]
	var cols := [-1.0, -0.55, 0.0, 0.55, 1.0]
	var camber := 0.09 if not covert else 0.16
	var nr := rows.size()
	var nc := cols.size()
	for i in nr:
		var y: float = rows[i]
		for k in nc:
			var u: float = cols[k]
			var half := (share if signf(u) == signf(narrow) else 1.0 - share)
			var x: float = u * half * float(wid[i])
			var z: float = camber * (1.0 - u * u) * float(wid[i]) - 0.07 * y * y
			if covert:
				z += 0.05 * (1.0 - y)
			st.set_color(Color(1, 1, 1, 1))
			st.set_uv(Vector2(0.5 + 0.5 * u, y))
			st.add_vertex(Vector3(x, y, z))
	for i in nr - 1:
		for k in nc - 1:
			var a := i * nc + k
			var b := a + 1
			var c := a + nc
			var d := c + 1
			st.add_index(a); st.add_index(c); st.add_index(b)
			st.add_index(b); st.add_index(c); st.add_index(d)
	st.generate_normals()
	return st.commit()


# ================================================================ scorpion tail
## One tail segment along +Y (length l, radius r0 at the front to r1 at the back end): a chitin ring that
## swells to a flared rim and nests into the next one. Its cross-section is flattened, with a raised
## median keel and two side keels on the outer side (+Z, the top of the curl) and a flatter, lighter
## inner side (-Z, the underside when the tail arches over the head). The front neck is a narrow, dark
## joint membrane, so the segments read as separate beads; only the last joints (f > 0.7) keep a faint
## glow (vertex alpha < 1), never a row of glowing rings.
static func tail_segment(l: float, r0: float, r1: float, shell: Color, tintc: Color, f: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# [s along the segment, radius factor, membrane]
	var prof := [[-0.12, 0.5, 1.0], [0.0, 0.56, 1.0], [0.04, 0.7, 0.5], [0.08, 0.9, 0.0], [0.18, 1.0, 0.0], [0.45, 1.06, 0.0],
		[0.72, 1.14, 0.0], [0.88, 1.24, 0.0], [0.95, 1.24, 0.0], [0.99, 1.08, 0.0], [1.0, 0.8, 0.0]]
	var segs := 18
	var dark := shell.darkened(0.15)
	var belly := shell.lerp(tintc, 0.55)
	var mem := shell.lerp(tintc, 0.35)
	var nr := prof.size()
	for i in nr:
		var pr: Array = prof[i]
		var sy: float = pr[0]
		var r := lerpf(r0, r1, clampf(sy, 0.0, 1.0)) * float(pr[1])
		var memk: float = pr[2]
		for k in segs + 1:
			var a := TAU * k / segs
			var cz := cos(a)      # +1 outer (top), -1 inner
			var sx := sin(a)
			var rz := r * (0.9 if cz > 0.0 else 0.74)
			var bump := 0.0
			if memk < 0.5:
				# keels: a median ridge on top, two on the flanks, rising toward the rim
				var ridge := pow(maxf(0.0, cz), 14.0) * 0.24 + pow(maxf(0.0, cos(a - 1.05)), 30.0) * 0.12 + pow(maxf(0.0, cos(a + 1.05)), 30.0) * 0.12
				bump = ridge * smoothstep(0.1, 0.8, sy)
			var px := sx * r * 1.06 * (1.0 + bump * 0.3)
			var pz := cz * rz * (1.0 + bump)
			var under := smoothstep(0.1, -0.7, cz)
			var col := dark.lerp(belly, under * 0.85)
			# the rim and the keel tops catch a little of the tint
			col = col.lerp(tintc, 0.18 * smoothstep(0.85, 1.0, sy) + bump * 0.6)
			var alpha := 1.0
			if memk > 0.0:
				col = col.lerp(mem, memk)
				alpha = 1.0 - 0.22 * memk * smoothstep(0.7, 0.9, f)
			col.a = alpha
			st.set_color(col)
			st.set_uv(Vector2(float(k) / segs, clampf(sy, 0.0, 1.0)))
			st.add_vertex(Vector3(px, sy * l, pz))
	for i in nr - 1:
		for k in segs:
			var a := i * (segs + 1) + k
			var b := a + 1
			var c := a + segs + 1
			var d := c + 1
			st.add_index(a); st.add_index(b); st.add_index(c)
			st.add_index(b); st.add_index(d); st.add_index(c)
	st.generate_normals()
	return st.commit()


## The telson: a swollen venom bulb and a curved, glowing sting (along +Y, bending toward -Z, the way
## the tail curls). Returns the holder; its "tip" meta is the sting's point (holder space).
static func stinger(sc: float, shell: Color, tintc: Color, glow_c: Color, mat_shell: Material, mat_sting: Material) -> Node3D:
	var h := Node3D.new()
	var bulb := MeshInstance3D.new()
	var bp: Array = []
	var br: Array = []
	var prof := [[-0.03, 0.058], [0.0, 0.072], [0.05, 0.106], [0.12, 0.124], [0.19, 0.118], [0.25, 0.09], [0.3, 0.055], [0.33, 0.028]]
	for pr in prof:
		# the bulb sags to the underside (-Z) as it swells
		bp.append(Vector3(0, float(pr[0]) * sc, -0.022 * sc * sin(clampf(float(pr[0]) / 0.3, 0.0, 1.0) * PI)))
		br.append(float(pr[1]) * sc)
	bulb.mesh = tube(bp, br, 16, shell.darkened(0.1), shell.lerp(tintc, 0.45), true, 0.9)
	bulb.material_override = mat_shell
	h.add_child(bulb)
	# the aculeus: from the end of the bulb, curving down and forward
	var sting := MeshInstance3D.new()
	var pts: Array = []
	var rad: Array = []
	var n := 14
	var l := 0.42 * sc
	for i in n:
		var t := float(i) / (n - 1)
		var a := t * 2.25
		pts.append(Vector3(0, sin(a) / 2.25 * l, -(1.0 - cos(a)) / 2.25 * l))
		rad.append(0.046 * sc * pow(1.0 - t, 0.8) + 0.0015)
	# dark at the root, the element's color only on the last third of the point
	var sm := tube(pts, rad, 10, shell.darkened(0.2), glow_c, true, 0.85)
	sting.mesh = sm
	sting.material_override = mat_sting
	sting.position = Vector3(0, 0.29 * sc, -0.035 * sc)
	sting.rotation.x = -0.35
	h.add_child(sting)
	var tip: Vector3 = sting.transform * (pts[n - 1] as Vector3)
	# a drop of glowing venom on the point
	var drop := MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = 0.016 * sc
	sp.height = 0.032 * sc
	sp.radial_segments = 10
	sp.rings = 5
	drop.mesh = sp
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.albedo_color = glow_c.lerp(Color.WHITE, 0.35)
	drop.material_override = dm
	drop.position = tip
	drop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	h.add_child(drop)
	h.set_meta("tip", tip)
	h.set_meta("drop", drop)
	return h


# ================================================================ chains
## A chain of rigid segments (tail, spider leg, arm): each joint is a Node3D child of the one before,
## its segment points along the joint's local +Y.
class Chain:
	var root := Node3D.new()
	var joints: Array = []
	var lengths: Array = []

	func _init(lens: Array, radii: Array, mat: Material, c0: Color, c1: Color, seg_shape := "round", knob := 0.0) -> void:
		var parent: Node3D = root
		var n := lens.size()
		for i in n:
			var j := Node3D.new()
			parent.add_child(j)
			if i > 0:
				j.position = Vector3(0, float(lens[i - 1]), 0)
			var mi := MeshInstance3D.new()
			var r0: float = radii[i]
			var r1: float = radii[i + 1] if i + 1 < radii.size() else r0 * 0.6
			var l: float = lens[i]
			var ca := c0.lerp(c1, float(i) / n)
			var cb := c0.lerp(c1, float(i + 1) / n)
			var pts: Array
			var rad: Array
			if seg_shape == "scorpion":
				mi.mesh = MorphParts.tail_segment(l, r0, r1, c0, c1, float(i) / n)
				mi.material_override = mat
				j.add_child(mi)
				joints.append(j)
				lengths.append(l)
				parent = j
				continue
			if seg_shape == "plate":
				# a chitin plate: swollen in the middle, a little flat
				pts = [Vector3(0, -r0 * 0.3, 0), Vector3(0, l * 0.15, 0), Vector3(0, l * 0.55, 0), Vector3(0, l * 0.92, 0), Vector3(0, l + r1 * 0.2, 0)]
				rad = [r0 * 0.55, r0 * 1.0, maxf(r0, r1) * 1.08, r1 * 0.95, r1 * 0.6]
			else:
				pts = [Vector3(0, 0, 0), Vector3(0, l * 0.5, 0), Vector3(0, l, 0)]
				rad = [r0, (r0 + r1) * 0.5 * 1.05, r1]
			mi.mesh = MorphParts.tube(pts, rad, 9, ca, cb, true, 0.85 if seg_shape == "plate" else 1.0)
			mi.material_override = mat
			j.add_child(mi)
			if knob > 0.0:
				var k := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = r0 * knob
				sm.height = r0 * knob * 2.0
				sm.radial_segments = 10
				sm.rings = 5
				k.mesh = sm
				k.material_override = mat
				j.add_child(k)
			joints.append(j)
			lengths.append(l)
			parent = j

	func set_shadow(mode: int) -> void:
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).cast_shadow = mode

	func tip() -> Vector3:
		var last: Node3D = joints[joints.size() - 1]
		return last.global_transform * Vector3(0, float(lengths[lengths.size() - 1]), 0)


## A tentacle drawn every frame along a curve (ImmediateMesh): base radius r, length l.
class Tentacle:
	var mesh := ImmediateMesh.new()
	var node := MeshInstance3D.new()
	var c0 := Color.WHITE
	var c1 := Color.WHITE
	var r := 0.07
	var pts: Array = []
	const RINGS := 14
	const SEGS := 7

	func _init(a: Color, b: Color, rad: float, mat: Material) -> void:
		c0 = a
		c1 = b
		r = rad
		node.mesh = mesh
		node.material_override = mat

	## points: the curve in the node's space (RINGS points).
	func draw(points: Array) -> void:
		pts = points
		mesh.clear_surfaces()
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		var rings: Array = []
		var norms: Array = []
		var side := Vector3.ZERO
		var n := points.size()
		for i in n:
			var p: Vector3 = points[i]
			var tan: Vector3 = ((points[mini(i + 1, n - 1)] as Vector3) - (points[maxi(i - 1, 0)] as Vector3)).normalized()
			if side == Vector3.ZERO or absf(side.dot(tan)) > 0.95:
				side = tan.cross(Vector3.UP if absf(tan.y) < 0.9 else Vector3.RIGHT).normalized()
			side = (side - tan * side.dot(tan)).normalized()
			var up := tan.cross(side)
			var t := float(i) / (n - 1)
			var rr := r * (1.0 - t * 0.92)
			var ring: Array = []
			var nr: Array = []
			for k in SEGS:
				var a := TAU * k / SEGS
				var o := side * cos(a) + up * sin(a)
				ring.append(p + o * rr)
				nr.append(o)
			rings.append(ring)
			norms.append(nr)
		for i in n - 1:
			var v0 := float(i) / (n - 1)
			var v1 := float(i + 1) / (n - 1)
			var ca := c0.lerp(c1, v0)
			var cb := c0.lerp(c1, v1)
			for k in SEGS:
				var k2 := (k + 1) % SEGS
				var u0 := float(k) / SEGS
				var u1 := float(k + 1) / SEGS
				_vx(rings[i][k], norms[i][k], Vector2(u0, v0), ca)
				_vx(rings[i + 1][k], norms[i + 1][k], Vector2(u0, v1), cb)
				_vx(rings[i][k2], norms[i][k2], Vector2(u1, v0), ca)
				_vx(rings[i][k2], norms[i][k2], Vector2(u1, v0), ca)
				_vx(rings[i + 1][k], norms[i + 1][k], Vector2(u0, v1), cb)
				_vx(rings[i + 1][k2], norms[i + 1][k2], Vector2(u1, v1), cb)
		mesh.surface_end()

	func _vx(p: Vector3, nrm: Vector3, uv: Vector2, c: Color) -> void:
		mesh.surface_set_normal(nrm)
		mesh.surface_set_color(c)
		mesh.surface_set_uv(uv)
		mesh.surface_add_vertex(p)


## Points a rigid segment node from a to b (its +Y axis), in its parent's space.
static func span_local(node: Node3D, a: Vector3, b: Vector3, length: float) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-4:
		return
	# scale along the segment's own axis (Basis.scaled would scale in the parent's axes)
	node.transform = Transform3D(_basis_y(d) * Basis.from_scale(Vector3(1, l / length, 1)), a)


## Points a rigid segment node from a to b (its +Y axis).
static func span(node: Node3D, a: Vector3, b: Vector3, length: float) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-4:
		return
	var bs := _basis_y(d)
	node.global_transform = Transform3D(bs.scaled(Vector3(1, l / length, 1)), a)


## Two-bone IK in a plane: the knee between root a and foot c with segment lengths l1, l2; pole = where the knee bends to.
static func knee(a: Vector3, c: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d := c - a
	var dist := clampf(d.length(), 0.01, l1 + l2 - 0.001)
	var dir := d.normalized()
	var x := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(0.0, l1 * l1 - x * x))
	var side := (pole - a) - dir * (pole - a).dot(dir)
	side = side.normalized() if side.length_squared() > 1e-6 else Vector3.UP
	return a + dir * x + side * h
