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
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
void fragment() {
	// vertex colors hold sRGB palette colors: to linear, or everything comes out pale
	vec3 c = pow(COLOR.rgb, vec3(2.2)) * tint.rgb;
	float n = texture(noise_tex, UV * vec2(1.7, 3.1)).r;
	float pat = 1.0;
	float edge = 0.0;
	if (pattern > 0.5 && pattern < 1.5) {
		// feather: a dark shaft, fine barbs, a lighter edge
		float dx = abs(UV.x - 0.5);
		float shaft = smoothstep(0.05, 0.0, dx) * smoothstep(1.0, 0.6, UV.y);
		float barbs = 0.82 + 0.18 * sin(UV.y * 90.0 - dx * 60.0);
		pat = barbs * (1.0 - shaft * 0.45);
		edge = smoothstep(0.35, 0.5, dx);
	} else if (pattern > 1.5 && pattern < 2.5) {
		// membrane: veins and a thin translucent glow
		float v = abs(sin(UV.x * 18.0 + n * 6.0)) ;
		pat = 0.75 + 0.25 * smoothstep(0.0, 0.25, v);
		edge = 1.0 - smoothstep(0.0, 0.15, v);
	} else if (pattern > 2.5 && pattern < 3.5) {
		// chitin: glossy plates with dark seams across the length
		float s = fract(UV.y * 1.0);
		pat = 0.7 + 0.3 * smoothstep(0.0, 0.18, s) * smoothstep(1.0, 0.8, s);
		pat *= 0.85 + 0.15 * n;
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
	float f = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	float fl = 1.0 + flicker * (0.35 * sin(TIME * 13.0 + UV.y * 9.0 + n * 6.0));
	EMISSION = (c * pat * glow * fl + rim_color.rgb * f * rim * 0.6 + rim_color.rgb * edge * glow * 0.3);
	%s
}
""" % [", depth_draw_always" if transparent else "",
		"ALPHA = alpha * (0.55 + 0.45 * f) * step(dissolve, n * 0.999 + 0.001);" if transparent
		else "ALPHA_SCISSOR_THRESHOLD = 0.5; ALPHA = step(dissolve, n * 0.999 + 0.001);"]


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
			m.set_shader_parameter("rough", 0.55 if pattern != "chitin" else 0.3)
			m.set_shader_parameter("glow", 0.06 + glow * 0.5)
			m.set_shader_parameter("rim", 0.35)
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
	var n := 16
	for i in n:
		var t := float(i) / (n - 1)
		var a := t * curl
		# out and up first, then back and around
		var out := 0.25 * l * t + 0.1 * l * sin(a)
		var p := Vector3(side * (0.05 + out), sin(a) * l * 0.42 + t * 0.12 * l, (1.0 - cos(a)) * l * 0.42)
		pts.append(p)
		rad.append(r * pow(1.0 - t, 0.9) + 0.004)
	return tube(pts, rad, 10, c0, c1, true)


# ================================================================ wings
## A wing drawn every frame from its pose (ImmediateMesh). style "feather" or "membrane". side 1 right, -1 left.
class Wing:
	var mesh := ImmediateMesh.new()
	var node := MeshInstance3D.new()
	var side := 1.0
	var style := "feather"
	var c1 := Color.WHITE
	var c2 := Color.WHITE
	var c3 := Color.WHITE
	var span := 1.0
	var tips: Array = []          # world-ish tip points of the last pose (body frame), for particles
	const L := [0.42, 0.58, 0.62]

	func _init(s: float, st: String, a: Color, b: Color, c: Color, mat: Material, sp: float) -> void:
		side = s
		style = st
		c1 = a
		c2 = b
		c3 = c
		span = sp
		node.mesh = mesh
		node.material_override = mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	## elev: how far the arm is raised (radians, 0 = level), sweep: arm back angle, f1 and f2: elbow and wrist folds.
	## twist: 0 = the feathers trail back (flight), up to ~1.3 = they hang down and out (a wing held open at rest,
	## whose face shows from behind).
	func pose(elev: float, sweep: float, f1: float, f2: float, ripple: float, twist := 0.0) -> void:
		var u := Vector3(cos(elev) * side, sin(elev), 0.0)        # outward-up
		var wd := Vector3(sin(elev) * side, -cos(elev), 0.0)       # across the arm, downward
		var w := (Vector3(0, 0, 1) * cos(twist) + wd * sin(twist)).normalized()   # the trailing side
		var nrm := u.cross(w).normalized() * side
		var a0 := sweep
		var a1 := a0 + f1
		var a2 := a1 + f2
		var d0 := (u * cos(a0) + w * sin(a0))
		var d1 := (u * cos(a1) + w * sin(a1))
		var d2 := (u * cos(a2) + w * sin(a2))
		var j0 := Vector3.ZERO
		var j1 := j0 + d0 * L[0] * span
		var j2 := j1 + d1 * L[1] * span
		var j3 := j2 + d2 * L[2] * span
		mesh.clear_surfaces()
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		tips.clear()
		if style == "membrane":
			_membrane(j0, j1, j2, j3, d1, d2, u, w, nrm, ripple)
		else:
			_feathers(j0, j1, j2, j3, d0, d1, d2, u, w, nrm, ripple)
		# the bones of the arm on top
		_bone(j0, j1, 0.045 * span, 0.035 * span)
		_bone(j1, j2, 0.035 * span, 0.026 * span)
		_bone(j2, j3, 0.026 * span, 0.008 * span)
		mesh.surface_end()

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

	## One feather: a pointed leaf from base along dir, width w, lying in the wing plane (normal nrm).
	func _feather(base: Vector3, dir: Vector3, length: float, width: float, nrm: Vector3, lift: float, ca: Color, cb: Color) -> void:
		var d := dir.normalized()
		var s := d.cross(nrm).normalized()
		var b := base + nrm * lift
		var m1 := b + d * length * 0.35 + s * width * 0.5
		var m2 := b + d * length * 0.35 - s * width * 0.5
		var m3 := b + d * length * 0.75 + s * width * 0.42
		var m4 := b + d * length * 0.75 - s * width * 0.42
		var tip := b + d * length + nrm * lift * 0.5
		var mid := b + d * length * 0.5
		var cm := ca.lerp(cb, 0.5)
		_tri(b, m1, mid, Vector2(0.5, 0), Vector2(1, 0.35), Vector2(0.5, 0.5), ca, cm, cm)
		_tri(b, mid, m2, Vector2(0.5, 0), Vector2(0.5, 0.5), Vector2(0, 0.35), ca, cm, cm)
		_tri(m1, m3, mid, Vector2(1, 0.35), Vector2(1, 0.75), Vector2(0.5, 0.5), cm, cb, cm)
		_tri(mid, m4, m2, Vector2(0.5, 0.5), Vector2(0, 0.75), Vector2(0, 0.35), cm, cb, cm)
		_tri(mid, m3, tip, Vector2(0.5, 0.5), Vector2(1, 0.75), Vector2(0.5, 1), cm, cb, cb)
		_tri(mid, tip, m4, Vector2(0.5, 0.5), Vector2(0.5, 1), Vector2(0, 0.75), cm, cb, cb)

	func _feathers(j0: Vector3, j1: Vector3, j2: Vector3, j3: Vector3, d0: Vector3, d1: Vector3, d2: Vector3, u: Vector3, w: Vector3,
			nrm: Vector3, ripple: float) -> void:
		# the trailing direction: back, a little outward
		var n := 22
		for i in n:
			var t := float(i) / (n - 1)
			var base: Vector3
			var along: Vector3
			if t < 0.3:
				base = j0.lerp(j1, t / 0.3)
				along = d0
			elif t < 0.65:
				base = j1.lerp(j2, (t - 0.3) / 0.35)
				along = d1
			else:
				base = j2.lerp(j3, (t - 0.65) / 0.35)
				along = d2
			# secondaries trail straight back from the arm, primaries fan out along the hand
			var back := along.cross(nrm).normalized()
			if back.dot(w) < 0.0:
				back = -back
			var k := smoothstep(0.6, 1.0, t)
			var dir := back.lerp(along, k * 0.85).normalized()
			var flut := sin(t * 9.0 + ripple * 7.0) * 0.06 * (0.3 + t)
			dir = (dir + nrm * flut).normalized()
			var length := lerpf(0.45, 0.72, smoothstep(0.1, 0.8, t)) * span * (1.0 - 0.25 * smoothstep(0.92, 1.0, t))
			if t < 0.08:
				length *= 0.6 + t * 5.0
			var width := lerpf(0.16, 0.12, t) * span
			var ca := c1.lerp(c2, t * 0.4)
			var cb := c2.lerp(c3, smoothstep(0.55, 1.0, t) * 0.45)
			_feather(base, dir, length, width, nrm, 0.004 * i * 0.3, ca, cb)
			if t > 0.9:
				tips.append(base + dir * length)
		# coverts: a shorter layer on top near the arm
		var m := 14
		for i in m:
			var t := float(i) / (m - 1)
			var base := j0.lerp(j1, minf(1.0, t / 0.45)) if t < 0.45 else j1.lerp(j2, (t - 0.45) / 0.55)
			var along := d0 if t < 0.45 else d1
			var back := along.cross(nrm).normalized()
			if back.dot(w) < 0.0:
				back = -back
			_feather(base, back.lerp(along, 0.25).normalized(), 0.26 * span, 0.13 * span, nrm, 0.03 * side, c1.darkened(0.1), c1.lerp(c2, 0.35))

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
