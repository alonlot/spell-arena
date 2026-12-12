class_name Vfx
extends Node3D
## Pooled visual effects. Particles are simulated here and drawn by two MultiMeshes
## (additive glow and alpha smoke) with one buffer upload per frame.

const MAX_P := 3000
const STRIDE := 20   # 12 transform + 4 color + 4 custom

var shake := 0.0

# particle state (struct of arrays)
var _n := [0, 0]
var _pos := [PackedVector3Array(), PackedVector3Array()]
var _vel := [PackedVector3Array(), PackedVector3Array()]
var _life := [PackedFloat32Array(), PackedFloat32Array()]
var _max := [PackedFloat32Array(), PackedFloat32Array()]
var _size := [PackedFloat32Array(), PackedFloat32Array()]
var _drag := [PackedFloat32Array(), PackedFloat32Array()]
var _grav := [PackedFloat32Array(), PackedFloat32Array()]
var _col := [PackedColorArray(), PackedColorArray()]
var _mm: Array[MultiMesh] = []
var _buf := [PackedFloat32Array(), PackedFloat32Array()]

var _lights: Array[OmniLight3D] = []
var _light_t := PackedFloat32Array()
var _light_max := PackedFloat32Array()
var _light_e := PackedFloat32Array()
var _shells: Array = []     # {node, t, dur, r}

static var _fresnel_shader: Shader
static var _particle_shader: Shader


static func fresnel_mat(color: Color, energy := 2.0) -> ShaderMaterial:
	if _fresnel_shader == null:
		_fresnel_shader = Shader.new()
		_fresnel_shader.code = """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never;
uniform vec4 color : source_color = vec4(1.0);
uniform float energy = 2.0;
uniform float alpha = 1.0;
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	float bands = 0.75 + 0.25 * sin(UV.y * 60.0 + TIME * 4.0);
	ALBEDO = color.rgb * energy * (f * bands + 0.06) * alpha;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _fresnel_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("energy", energy)
	return m


func _ready() -> void:
	if _particle_shader == null:
		_particle_shader = Shader.new()
		_particle_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, %s;
uniform sampler2D dot_tex : filter_linear;
uniform float soft = 1.0;
void vertex() {
	// billboard, size in INSTANCE_CUSTOM.x
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = INSTANCE_CUSTOM.x;
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	vec3 w = c + (right * VERTEX.x + up * VERTEX.y) * s;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(w, 1.0);
}
void fragment() {
	float a = texture(dot_tex, UV).a;
	ALBEDO = COLOR.rgb;
	ALPHA = a * COLOR.a;
}
"""
	for i in 2:
		var sh := Shader.new()
		sh.code = _particle_shader.code % ("blend_add" if i == 0 else "blend_mix")
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("dot_tex", Fx.soft_dot())
		var q := QuadMesh.new()
		q.size = Vector2(1, 1)
		q.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = q
		mm.instance_count = MAX_P
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(Vector3(-300, -100, -300), Vector3(600, 300, 600))
		add_child(mmi)
		_mm.append(mm)
		_pos[i].resize(MAX_P); _vel[i].resize(MAX_P); _life[i].resize(MAX_P); _max[i].resize(MAX_P)
		_size[i].resize(MAX_P); _drag[i].resize(MAX_P); _grav[i].resize(MAX_P); _col[i].resize(MAX_P)
		_buf[i].resize(MAX_P * STRIDE)
	for i in 10:
		var l := OmniLight3D.new()
		l.visible = false
		l.shadow_enabled = false
		add_child(l)
		_lights.append(l)
		_light_t.append(0.0)
		_light_max.append(1.0)
		_light_e.append(0.0)


## One particle. layer 0 = additive glow, 1 = alpha (smoke, dust).
func add(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, layer := 0, drag := 1.5, grav := 0.0) -> void:
	var n: int = _n[layer]
	if n >= MAX_P:
		return
	_pos[layer][n] = pos
	_vel[layer][n] = vel
	_life[layer][n] = life
	_max[layer][n] = life
	_size[layer][n] = size
	_drag[layer][n] = drag
	_grav[layer][n] = grav
	_col[layer][n] = color
	_n[layer] = n + 1


func puff(pos: Vector3, color: Color, size: float, life: float, vel := Vector3.ZERO) -> void:
	add(pos, vel, Color(color.r * 1.6, color.g * 1.6, color.b * 1.6, 0.9), size, life, 0, 1.0)


## A burst of glowing sparks (and optional smoke).
func burst(pos: Vector3, count: int, color: Color, color2 := Color.WHITE, speed := 4.0, size := 0.5, life := 0.4,
		dir := Vector3.ZERO, cone := 1.0, opts := {}) -> void:
	var additive: bool = opts.get("additive", true)
	var up: float = opts.get("up", 0.0)
	var spread: float = opts.get("spread", 0.0)
	var gravity: float = opts.get("gravity", 0.0)
	var drag: float = opts.get("drag", 2.0)
	count = mini(count, 120)
	for i in count:
		var v := Vector3(randf() * 2.0 - 1.0, randf() * 2.0 - 1.0, randf() * 2.0 - 1.0).normalized()
		if dir != Vector3.ZERO:
			v = (dir.normalized() + v * cone).normalized()
		v *= speed * randf_range(0.3, 1.0)
		v.y += up
		var c := color if randf() < 0.6 else color2
		var p := pos + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * spread
		if additive:
			add(p, v, Color(c.r * 2.0, c.g * 2.0, c.b * 2.0, 1.0), size * randf_range(0.5, 1.0), life * randf_range(0.6, 1.2), 0, drag, gravity)
		else:
			add(p, v, Color(c.r, c.g, c.b, 0.7), size * randf_range(0.7, 1.3), life * randf_range(0.7, 1.3), 1, drag, gravity)


func flash(pos: Vector3, color: Color, energy: float, rng: float, dur: float) -> void:
	var best := 0
	for i in _lights.size():
		if _light_t[i] <= 0.0:
			best = i
			break
		if _light_t[i] < _light_t[best]:
			best = i
	var l := _lights[best]
	l.global_position = pos
	l.light_color = color
	l.omni_range = rng
	_light_e[best] = energy * 0.15
	_light_t[best] = dur
	_light_max[best] = dur
	l.light_energy = _light_e[best]
	l.visible = true


## Expanding glowing sphere (explosions, shields).
func shell(pos: Vector3, color: Color, r: float, dur: float, alpha := 0.6) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 24
	sm.rings = 12
	mi.mesh = sm
	var m := fresnel_mat(color, 3.0)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.1
	_shells.append({node = mi, t = 0.0, dur = dur, r = r, a = alpha, ring = false})


## Expanding flat ring on the ground.
func ring(pos: Vector3, color: Color, r: float, dur: float) -> void:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.9
	tm.outer_radius = 1.0
	tm.rings = 48
	tm.ring_segments = 4
	mi.mesh = tm
	mi.material_override = fresnel_mat(color, 4.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3(0.1, 0.3, 0.1)
	_shells.append({node = mi, t = 0.0, dur = dur, r = r, a = 1.0, ring = true})


func _process(dt: float) -> void:
	shake = maxf(0.0, shake - dt * 2.5)
	for layer in 2:
		var n: int = _n[layer]
		var i := 0
		var pos: PackedVector3Array = _pos[layer]
		var vel: PackedVector3Array = _vel[layer]
		var life: PackedFloat32Array = _life[layer]
		while i < n:
			life[i] -= dt
			if life[i] <= 0.0:
				n -= 1
				pos[i] = pos[n]; vel[i] = vel[n]; life[i] = life[n]
				_max[layer][i] = _max[layer][n]; _size[layer][i] = _size[layer][n]
				_drag[layer][i] = _drag[layer][n]; _grav[layer][i] = _grav[layer][n]; _col[layer][i] = _col[layer][n]
				continue
			var v := vel[i]
			v *= maxf(0.0, 1.0 - _drag[layer][i] * dt)
			v.y -= _grav[layer][i] * dt
			vel[i] = v
			pos[i] += v * dt
			i += 1
		_n[layer] = n
		_pos[layer] = pos
		_vel[layer] = vel
		_life[layer] = life
		var buf: PackedFloat32Array = _buf[layer]
		for k in n:
			var o := k * STRIDE
			var p := pos[k]
			var t: float = life[k] / _max[layer][k]
			var c: Color = _col[layer][k]
			var s: float = _size[layer][k] * (t if layer == 0 else (1.6 - t * 0.6))
			buf[o] = 1.0; buf[o + 1] = 0.0; buf[o + 2] = 0.0; buf[o + 3] = p.x
			buf[o + 4] = 0.0; buf[o + 5] = 1.0; buf[o + 6] = 0.0; buf[o + 7] = p.y
			buf[o + 8] = 0.0; buf[o + 9] = 0.0; buf[o + 10] = 1.0; buf[o + 11] = p.z
			buf[o + 12] = c.r; buf[o + 13] = c.g; buf[o + 14] = c.b; buf[o + 15] = c.a * minf(1.0, t * 2.5)
			buf[o + 16] = s; buf[o + 17] = 0.0; buf[o + 18] = 0.0; buf[o + 19] = 0.0
		_buf[layer] = buf
		_mm[layer].buffer = buf
		_mm[layer].visible_instance_count = n
	for i in _lights.size():
		if _light_t[i] > 0.0:
			_light_t[i] -= dt
			var f := maxf(0.0, _light_t[i] / _light_max[i])
			_lights[i].light_energy = _light_e[i] * f
			if _light_t[i] <= 0.0:
				_lights[i].visible = false
	for s in _shells.duplicate():
		s.t += dt
		var k: float = s.t / s.dur
		var mi: MeshInstance3D = s.node
		if k >= 1.0:
			mi.queue_free()
			_shells.erase(s)
			continue
		var e := 1.0 - pow(1.0 - k, 3.0)
		if s.ring:
			mi.scale = Vector3(s.r * e, 0.3, s.r * e)
		else:
			mi.scale = Vector3.ONE * s.r * e
		(mi.material_override as ShaderMaterial).set_shader_parameter("alpha", s.a * (1.0 - k))
