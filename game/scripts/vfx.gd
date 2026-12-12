class_name Vfx
extends Node3D
## Pooled visual effects. Particles are simulated here and drawn by MultiMeshes with one buffer
## upload per layer and frame:
##   GLOW   additive soft dots          SMOKE  lit noise smoke (sun and spell lights shade it)
##   FLAME  additive noise flames      STREAK additive sparks stretched along their speed
##   DROP   non-glowing dots (water, blood, dust)
## Debris (rock, ice, leaf, ember) are small meshes that tumble, fall and bounce on the ground.
## Also: pooled flash lights (two of them cast shadows), expanding shells, rings and shockwaves.

enum { GLOW, SMOKE, FLAME, STREAK, DROP }
const LAYERS := 5
const MAX_P := [2600, 900, 1400, 1400, 900]
const STRIDE := 20   # 12 transform + 4 color + 4 custom
const DEBRIS_KINDS := ["rock", "ice", "leaf", "ember"]
const MAX_DEBRIS := 200

var shake := 0.0

var _n: Array[int] = []
var _pos: Array = []
var _vel: Array = []
var _life: Array = []
var _max: Array = []
var _size: Array = []
var _grow: Array = []
var _drag: Array = []
var _grav: Array = []
var _col: Array = []
var _seed: Array = []
var _rot: Array = []
var _spin: Array = []
var _mm: Array[MultiMesh] = []
var _buf: Array = []

var _deb := {}        # kind -> {mm, n, arrays...}

var _lights: Array[OmniLight3D] = []
var _light_t := PackedFloat32Array()
var _light_max := PackedFloat32Array()
var _light_e := PackedFloat32Array()
var _shells: Array = []     # {node, t, dur, r, a, kind}

static var _fresnel_shader: Shader
static var _distort_shader: Shader
static var noise_tex: NoiseTexture2D


static func noise() -> NoiseTexture2D:
	if noise_tex == null:
		noise_tex = NoiseTexture2D.new()
		noise_tex.width = 256
		noise_tex.height = 256
		noise_tex.seamless = true
		noise_tex.generate_mipmaps = true
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.012
		n.fractal_octaves = 4
		noise_tex.noise = n
	return noise_tex


static func fresnel_mat(color: Color, energy := 2.0) -> ShaderMaterial:
	if _fresnel_shader == null:
		_fresnel_shader = Shader.new()
		_fresnel_shader.code = """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;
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


# ---------------------------------------------------------------- particle shaders
const BILLBOARD_VERTEX := """
varying float life;
varying float seed;
void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = INSTANCE_CUSTOM.x;
	float rot = INSTANCE_CUSTOM.w;
	vec2 v = VERTEX.xy;
	v = vec2(v.x * cos(rot) - v.y * sin(rot), v.x * sin(rot) + v.y * cos(rot));
	vec3 w = c + (INV_VIEW_MATRIX[0].xyz * v.x + INV_VIEW_MATRIX[1].xyz * v.y) * s;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	life = INSTANCE_CUSTOM.y;
	seed = INSTANCE_CUSTOM.z;
}
"""

const STREAK_VERTEX := """
varying float life;
varying float seed;
uniform float stretch = 0.05;
void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 vel = vec3(MODEL_MATRIX[0].x, MODEL_MATRIX[1].x, MODEL_MATRIX[2].x);
	vec3 to_cam = normalize(INV_VIEW_MATRIX[3].xyz - c);
	vec3 ax = vel - dot(vel, to_cam) * to_cam;
	float l = length(ax);
	ax = l > 0.0001 ? ax / l : INV_VIEW_MATRIX[1].xyz;
	vec3 side = normalize(cross(ax, to_cam));
	float s = INSTANCE_CUSTOM.x;
	float len = s + l * stretch;
	vec3 w = c + ax * VERTEX.y * len + side * VERTEX.x * s * 0.35;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	life = INSTANCE_CUSTOM.y;
	seed = INSTANCE_CUSTOM.z;
}
"""

# Soft particles: fade where the quad cuts into the scene.
const SOFT := """
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
float soft_fade(vec2 suv, vec3 vpos, mat4 inv_proj, float k) {
	float d = texture(depth_tex, suv).r;
	vec4 v = inv_proj * vec4(suv * 2.0 - 1.0, d, 1.0);
	float scene = -v.z / v.w;
	return clamp((scene + vpos.z) / k, 0.0, 1.0);
}
"""

func _shader_code(layer: int) -> String:
	var add_head := "shader_type spatial;\nrender_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform;\n"
	match layer:
		GLOW:
			return add_head + "uniform sampler2D dot_tex : filter_linear;\n" + BILLBOARD_VERTEX + SOFT + """
void fragment() {
	float a = texture(dot_tex, UV).a;
	ALBEDO = COLOR.rgb * a * COLOR.a * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, 0.25);
}
"""
		SMOKE:
			return "shader_type spatial;\nrender_mode blend_mix, cull_disabled, depth_draw_never, diffuse_lambert_wrap, specular_disabled, skip_vertex_transform;\n" \
				+ "uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;\n" + BILLBOARD_VERTEX + SOFT + """
void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float r = length(uv);
	float n = texture(noise_tex, UV * 0.45 + vec2(seed * 5.3, seed * 9.1 + TIME * 0.04)).r;
	float n2 = texture(noise_tex, UV * 1.1 + vec2(seed * 2.7 - TIME * 0.07, seed * 1.9)).r;
	float dens = smoothstep(1.0, 0.15, r + (n * 0.7 + n2 * 0.3 - 0.5) * 1.2);
	ALBEDO = COLOR.rgb;
	NORMAL = normalize(vec3(uv.x * 0.7 + (n - 0.5) * 0.8, uv.y * 0.7 + (n2 - 0.5) * 0.8, 1.0));
	ROUGHNESS = 1.0;
	ALPHA = dens * COLOR.a * smoothstep(1.0, 0.88, life) * smoothstep(0.0, 0.35, life) * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, 0.8);
}
"""
		FLAME:
			return add_head + "uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;\n" + BILLBOARD_VERTEX + SOFT + """
void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float r = length(uv);
	float n = texture(noise_tex, UV * 0.55 + vec2(seed * 7.3, seed * 3.1 - TIME * 0.9 - (1.0 - life) * 1.2)).r;
	float n2 = texture(noise_tex, UV * 1.3 + vec2(seed * 2.1 + TIME * 0.3, -TIME * 1.6)).r;
	float shape = smoothstep(1.0, 0.2, r + (n * 0.6 + n2 * 0.4 - 0.5) * 1.0);
	float heat = shape * (0.3 + 0.7 * life);
	vec3 c = mix(COLOR.rgb * 0.35, COLOR.rgb * 1.4, smoothstep(0.15, 0.55, heat)) + vec3(1.0, 0.95, 0.85) * pow(heat, 3.0) * 1.6;
	ALBEDO = c * shape * COLOR.a * smoothstep(0.0, 0.25, life) * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, 0.5);
}
"""
		STREAK:
			return add_head + "uniform sampler2D dot_tex : filter_linear;\n" + STREAK_VERTEX + """
void fragment() {
	float a = texture(dot_tex, UV).a;
	ALBEDO = COLOR.rgb * a * COLOR.a * (0.4 + 0.6 * life);
}
"""
		_:
			return "shader_type spatial;\nrender_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform;\n" \
				+ "uniform sampler2D dot_tex : filter_linear;\n" + BILLBOARD_VERTEX + SOFT + """
void fragment() {
	float a = texture(dot_tex, UV).a;
	ALBEDO = COLOR.rgb;
	ALPHA = a * COLOR.a * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, 0.2);
}
"""


func _ready() -> void:
	var dot := Fx.soft_dot()
	for layer in LAYERS:
		var sh := Shader.new()
		sh.code = _shader_code(layer)
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("dot_tex", dot)
		mat.set_shader_parameter("noise_tex", noise())
		var q := QuadMesh.new()
		q.size = Vector2(1, 1)
		q.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = q
		mm.instance_count = MAX_P[layer]
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(Vector3(-300, -100, -300), Vector3(600, 300, 600))
		# smoke draws first, so glow and flames add on top of it
		mmi.sorting_offset = -1.0 if layer == SMOKE else 0.0
		add_child(mmi)
		_mm.append(mm)
		_n.append(0)
		var m: int = MAX_P[layer]
		var a3 := PackedVector3Array(); a3.resize(m)
		var b3 := PackedVector3Array(); b3.resize(m)
		_pos.append(a3); _vel.append(b3)
		for arr in [_life, _max, _size, _grow, _drag, _grav, _seed, _rot, _spin]:
			var f := PackedFloat32Array(); f.resize(m)
			arr.append(f)
		var cc := PackedColorArray(); cc.resize(m)
		_col.append(cc)
		var bb := PackedFloat32Array(); bb.resize(m * STRIDE)
		_buf.append(bb)
	_build_debris()
	for i in 12:
		var l := OmniLight3D.new()
		l.visible = false
		l.shadow_enabled = i < 2
		l.omni_attenuation = 1.6
		add_child(l)
		_lights.append(l)
		_light_t.append(0.0)
		_light_max.append(1.0)
		_light_e.append(0.0)


func _build_debris() -> void:
	for kind in DEBRIS_KINDS:
		var mesh: PrimitiveMesh
		var mat: Material
		match kind:
			"rock":
				var s := SphereMesh.new()
				s.radius = 0.5; s.height = 0.8; s.radial_segments = 6; s.rings = 3
				mesh = s
				mat = Mats.get_mat("rock")
			"ice":
				var p := PrismMesh.new()
				p.size = Vector3(0.5, 1.0, 0.4)
				mesh = p
				var sm := StandardMaterial3D.new()
				sm.albedo_color = Color(0.75, 0.9, 1.0, 0.8)
				sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				sm.roughness = 0.05
				sm.emission_enabled = true
				sm.emission = Color(0.4, 0.7, 1.0)
				sm.emission_energy_multiplier = 0.6
				sm.rim_enabled = true
				sm.rim = 1.0
				mat = sm
			"leaf":
				var q := QuadMesh.new()
				q.size = Vector2(0.6, 0.6)
				mesh = q
				var lm := StandardMaterial3D.new()
				lm.albedo_texture = load("res://assets/textures/leaf_cluster.png")
				lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				lm.alpha_scissor_threshold = 0.5
				lm.cull_mode = BaseMaterial3D.CULL_DISABLED
				lm.vertex_color_use_as_albedo = true
				mat = lm
			_:
				var b := BoxMesh.new()
				b.size = Vector3(0.3, 0.3, 0.3)
				mesh = b
				var em := StandardMaterial3D.new()
				em.albedo_color = Color(0.1, 0.05, 0.03)
				em.emission_enabled = true
				em.emission = Color(1.0, 0.4, 0.1)
				em.emission_energy_multiplier = 4.0
				mat = em
		mesh.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = kind == "leaf"
		mm.mesh = mesh
		mm.instance_count = MAX_DEBRIS
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.custom_aabb = AABB(Vector3(-300, -100, -300), Vector3(600, 300, 600))
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if kind == "rock" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		_deb[kind] = {mm = mm, n = 0, pos = [], vel = [], axis = [], ang = [], spin = [], size = [], life = [], max = [], col = []}


# ---------------------------------------------------------------- emit
## One particle. grow: size multiplier at the end of life (smoke grows, flames shrink).
func add(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, layer := 0, drag := 1.5, grav := 0.0,
		grow := 1.0, spin := 0.0) -> void:
	var n: int = _n[layer]
	if n >= MAX_P[layer] or life <= 0.0:
		return
	_pos[layer][n] = pos
	_vel[layer][n] = vel
	_life[layer][n] = life
	_max[layer][n] = life
	_size[layer][n] = size
	_grow[layer][n] = grow
	_drag[layer][n] = drag
	_grav[layer][n] = grav
	_col[layer][n] = color
	_seed[layer][n] = randf()
	_rot[layer][n] = randf() * TAU
	_spin[layer][n] = spin if spin != 0.0 else randf_range(-1.0, 1.0)
	_n[layer] = n + 1


func puff(pos: Vector3, color: Color, size: float, life: float, vel := Vector3.ZERO) -> void:
	add(pos, vel, Color(color.r * 1.6, color.g * 1.6, color.b * 1.6, 0.9), size, life, GLOW, 1.0)


func glow(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, drag := 1.5, grav := 0.0) -> void:
	add(pos, vel, Color(color.r, color.g, color.b, 1.0), size, life, GLOW, drag, grav)


func flame(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, drag := 2.0, grow := 0.5) -> void:
	add(pos, vel, Color(color.r, color.g, color.b, 1.0), size, life, FLAME, drag, -1.5, grow, randf_range(-2.0, 2.0))


func smoke(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, alpha := 0.6, drag := 1.2) -> void:
	add(pos, vel, Color(color.r, color.g, color.b, alpha), size, life, SMOKE, drag, -0.4, 2.6, randf_range(-0.4, 0.4))


func streak(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, grav := 9.0, drag := 1.0) -> void:
	add(pos, vel, Color(color.r * 2.5, color.g * 2.5, color.b * 2.5, 1.0), size, life, STREAK, drag, grav, 1.0)


func drop(pos: Vector3, vel: Vector3, color: Color, size: float, life: float, grav := 12.0, alpha := 0.85) -> void:
	add(pos, vel, Color(color.r, color.g, color.b, alpha), size, life, DROP, 0.6, grav, 0.8)


static func rand_dir() -> Vector3:
	return Vector3(randf() * 2.0 - 1.0, randf() * 2.0 - 1.0, randf() * 2.0 - 1.0).normalized()


## A burst of glowing sparks (or smoke with opts.additive = false). Small effects use it.
func burst(pos: Vector3, count: int, color: Color, color2 := Color.WHITE, speed := 4.0, size := 0.5, life := 0.4,
		dir := Vector3.ZERO, cone := 1.0, opts := {}) -> void:
	var additive: bool = opts.get("additive", true)
	var up: float = opts.get("up", 0.0)
	var spread: float = opts.get("spread", 0.0)
	var gravity: float = opts.get("gravity", 0.0)
	var drag: float = opts.get("drag", 2.0)
	count = mini(count, 120)
	for i in count:
		var v := rand_dir()
		if dir != Vector3.ZERO:
			v = (dir.normalized() + v * cone).normalized()
		v *= speed * randf_range(0.3, 1.0)
		v.y += up
		var c := color if randf() < 0.6 else color2
		var p := pos + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * spread
		if additive:
			if i % 3 == 0 and speed > 2.0:
				streak(p, v * 1.4, c, size * 0.3, life * randf_range(0.6, 1.2), gravity * 0.5 + 4.0, drag)
			else:
				add(p, v, Color(c.r * 2.0, c.g * 2.0, c.b * 2.0, 1.0), size * randf_range(0.5, 1.0), life * randf_range(0.6, 1.2), GLOW, drag, gravity)
		else:
			smoke(p, v, c, size * randf_range(0.7, 1.2), life * randf_range(1.0, 1.6), 0.55, drag)


## Tumbling pieces: kind "rock", "ice", "leaf" or "ember".
func debris(kind: String, pos: Vector3, count: int, speed: float, size: float, life: float, dir := Vector3.UP,
		cone := 0.8, color := Color.WHITE) -> void:
	var d: Dictionary = _deb[kind]
	for i in count:
		if d.n >= MAX_DEBRIS:
			return
		var v := (dir.normalized() + rand_dir() * cone).normalized() * speed * randf_range(0.4, 1.0)
		var k: int = d.n
		if d.pos.size() <= k:
			for key in ["pos", "vel", "axis"]:
				d[key].append(Vector3.ZERO)
			for key in ["ang", "spin", "size", "life", "max"]:
				d[key].append(0.0)
			d.col.append(Color.WHITE)
		d.pos[k] = pos + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * size
		d.vel[k] = v
		d.axis[k] = rand_dir()
		d.ang[k] = randf() * TAU
		d.spin[k] = randf_range(4.0, 12.0) * (0.3 if kind == "leaf" else 1.0)
		d.size[k] = size * randf_range(0.5, 1.2)
		d.life[k] = life * randf_range(0.7, 1.3)
		d.max[k] = d.life[k]
		d.col[k] = color
		d.n += 1


func flash(pos: Vector3, color: Color, energy: float, rng: float, dur: float, shadow := false) -> void:
	var from := 0 if shadow else 2
	var best := from
	for i in range(from, _lights.size()):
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


func _sphere_mesh(segs: int) -> SphereMesh:
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = segs
	sm.rings = segs / 2
	return sm


## Expanding glowing sphere (explosions, shields).
func shell(pos: Vector3, color: Color, r: float, dur: float, alpha := 0.6) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _sphere_mesh(24)
	mi.material_override = fresnel_mat(color, 3.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.1
	_shells.append({node = mi, t = 0.0, dur = dur, r = r, a = alpha, kind = "shell"})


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
	_shells.append({node = mi, t = 0.0, dur = dur, r = r, a = 1.0, kind = "ring"})


## A sphere that bends the picture behind it as it grows (the air shock of a blast).
func shockwave(pos: Vector3, color: Color, r: float, dur: float, strength := 0.05) -> void:
	if _distort_shader == null:
		_distort_shader = load("res://shaders/fx/distort.gdshader")
	var mi := MeshInstance3D.new()
	mi.mesh = _sphere_mesh(32)
	var m := ShaderMaterial.new()
	m.shader = _distort_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("strength", strength)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.1
	_shells.append({node = mi, t = 0.0, dur = dur, r = r, a = 1.0, kind = "shock"})


func clear() -> void:
	for layer in LAYERS:
		_n[layer] = 0
		_mm[layer].visible_instance_count = 0
	for k in _deb:
		_deb[k].n = 0
		_deb[k].mm.visible_instance_count = 0


# ---------------------------------------------------------------- simulate and draw
func _process(dt: float) -> void:
	shake = maxf(0.0, shake - dt * 2.5)
	for layer in LAYERS:
		_tick_layer(layer, dt)
	_tick_debris(dt)
	for i in _lights.size():
		if _light_t[i] > 0.0:
			_light_t[i] -= dt
			var f := maxf(0.0, _light_t[i] / _light_max[i])
			_lights[i].light_energy = _light_e[i] * f * f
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
		if s.kind == "ring":
			mi.scale = Vector3(s.r * e, 0.3, s.r * e)
		else:
			mi.scale = Vector3.ONE * s.r * e
		(mi.material_override as ShaderMaterial).set_shader_parameter("alpha", s.a * (1.0 - k))


func _tick_layer(layer: int, dt: float) -> void:
	var n: int = _n[layer]
	if n == 0 and _mm[layer].visible_instance_count == 0:
		return
	var pos: PackedVector3Array = _pos[layer]
	var vel: PackedVector3Array = _vel[layer]
	var life: PackedFloat32Array = _life[layer]
	var mx: PackedFloat32Array = _max[layer]
	var size: PackedFloat32Array = _size[layer]
	var grow: PackedFloat32Array = _grow[layer]
	var drag: PackedFloat32Array = _drag[layer]
	var grav: PackedFloat32Array = _grav[layer]
	var col: PackedColorArray = _col[layer]
	var sd: PackedFloat32Array = _seed[layer]
	var rot: PackedFloat32Array = _rot[layer]
	var spin: PackedFloat32Array = _spin[layer]
	var i := 0
	while i < n:
		life[i] -= dt
		if life[i] <= 0.0:
			n -= 1
			pos[i] = pos[n]; vel[i] = vel[n]; life[i] = life[n]; mx[i] = mx[n]; size[i] = size[n]; grow[i] = grow[n]
			drag[i] = drag[n]; grav[i] = grav[n]; col[i] = col[n]; sd[i] = sd[n]; rot[i] = rot[n]; spin[i] = spin[n]
			continue
		var v := vel[i]
		v *= maxf(0.0, 1.0 - drag[i] * dt)
		v.y -= grav[i] * dt
		vel[i] = v
		pos[i] += v * dt
		rot[i] += spin[i] * dt
		i += 1
	_n[layer] = n
	# packed arrays are values: store the changed copies back
	_pos[layer] = pos; _vel[layer] = vel; _life[layer] = life; _max[layer] = mx; _size[layer] = size
	_grow[layer] = grow; _drag[layer] = drag; _grav[layer] = grav; _col[layer] = col; _seed[layer] = sd
	_rot[layer] = rot; _spin[layer] = spin
	var buf: PackedFloat32Array = _buf[layer]
	var is_streak := layer == STREAK
	var fade_in := layer == GLOW or layer == DROP or is_streak
	for k in n:
		var o := k * STRIDE
		var p := pos[k]
		var t: float = life[k] / mx[k]
		var c: Color = col[k]
		var s: float = size[k] * (t if layer == GLOW else lerpf(grow[k], 1.0, t))
		if is_streak:
			var vv := vel[k]
			buf[o] = vv.x; buf[o + 1] = 0.0; buf[o + 2] = 0.0; buf[o + 3] = p.x
			buf[o + 4] = vv.y; buf[o + 5] = 1.0; buf[o + 6] = 0.0; buf[o + 7] = p.y
			buf[o + 8] = vv.z; buf[o + 9] = 0.0; buf[o + 10] = 1.0; buf[o + 11] = p.z
		else:
			buf[o] = 1.0; buf[o + 1] = 0.0; buf[o + 2] = 0.0; buf[o + 3] = p.x
			buf[o + 4] = 0.0; buf[o + 5] = 1.0; buf[o + 6] = 0.0; buf[o + 7] = p.y
			buf[o + 8] = 0.0; buf[o + 9] = 0.0; buf[o + 10] = 1.0; buf[o + 11] = p.z
		buf[o + 12] = c.r; buf[o + 13] = c.g; buf[o + 14] = c.b
		buf[o + 15] = c.a * (minf(1.0, t * 2.5) if fade_in else 1.0)
		buf[o + 16] = s; buf[o + 17] = t; buf[o + 18] = sd[k]; buf[o + 19] = rot[k]
	_buf[layer] = buf
	_mm[layer].buffer = buf
	_mm[layer].visible_instance_count = n


func _tick_debris(dt: float) -> void:
	for kind in _deb:
		var d: Dictionary = _deb[kind]
		var n: int = d.n
		var mm: MultiMesh = d.mm
		if n == 0:
			if mm.visible_instance_count > 0:
				mm.visible_instance_count = 0
			continue
		var leaf: bool = kind == "leaf"
		var i := 0
		while i < n:
			d.life[i] -= dt
			if d.life[i] <= 0.0:
				n -= 1
				for key in ["pos", "vel", "axis", "ang", "spin", "size", "life", "max", "col"]:
					d[key][i] = d[key][n]
				continue
			var v: Vector3 = d.vel[i]
			if leaf:
				v *= maxf(0.0, 1.0 - 2.5 * dt)
				v.y -= 2.0 * dt
				v.x += sin(d.ang[i] * 2.0) * dt * 2.0
			else:
				v.y -= 18.0 * dt
			var p: Vector3 = d.pos[i] + v * dt
			if v.y < 0.0:
				var gy: float = TD.height_at(p.x, p.z) + d.size[i] * 0.3
				if p.y < gy:
					p.y = gy
					v = Vector3(v.x * 0.5, -v.y * 0.3, v.z * 0.5)
					d.spin[i] *= 0.6
			d.vel[i] = v
			d.pos[i] = p
			d.ang[i] += d.spin[i] * dt
			i += 1
		d.n = n
		for k in n:
			var t: float = d.life[k] / d.max[k]
			var s: float = d.size[k] * minf(1.0, t * 4.0)
			mm.set_instance_transform(k, Transform3D(Basis(d.axis[k], d.ang[k]).scaled(Vector3.ONE * s), d.pos[k]))
			if leaf:
				mm.set_instance_color(k, d.col[k])
		mm.visible_instance_count = n
