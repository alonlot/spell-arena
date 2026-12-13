class_name ForgeMotes
extends Node3D
## The forge wait in the world: while a wizard's spell is being forged, motes gather in a slow swirl
## around the staff tip and the book (or the off hand), growing stronger the longer the forge takes.
## Their color is a guess of the element from the heard words (ElementGuess). When the spell comes, the
## swirl rushes into its centre, turns the REAL color of the spell and bursts; when the forge fails, the
## motes go grey and fall as ash. Other players see the same on that wizard (mp.gd sends the state, see
## the CASTFX section there).
## One GPUParticles3D per wizard (at most 160 motes, fewer at lower quality), one small light.
##
##   ForgeMotes.of(actor).begin(kind)   # kind: ElementGuess.KINDS
##   ForgeMotes.of(actor).bind(color)   # the spell came (its first color)
##   ForgeMotes.of(actor).fail()        # the forge failed

const LIFE := 1.3
const GROW := 7.0           # seconds until the swirl is at full strength
const COLLAPSE := 0.24
const ASH := 1.8
const TIMEOUT := 40.0       # a lost answer: the motes fade out by themselves
const AMOUNT := [48, 96, 160]

static var _shader: Shader
static var _tex: GradientTexture2D

var state := "idle"         # idle | gather | collapse | ash
var kind := "none"
var t := 0.0                # seconds in this state
var strength := 0.0         # 0..1 (tests read it)
var particles: GPUParticles3D
var light: OmniLight3D
var _pm: ShaderMaterial
var _add: StandardMaterial3D
var _mix: StandardMaterial3D
var _color := Color.WHITE
var _burst_done := false
var _fp := false


## The motes of this actor (made on first use, a child of the actor).
static func of(actor: Node) -> ForgeMotes:
	var m := actor.get_node_or_null("ForgeMotes") as ForgeMotes
	if m == null:
		m = ForgeMotes.new()
		m.name = "ForgeMotes"
		actor.add_child(m)
	return m


func _ready() -> void:
	top_level = true
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
		var g := Gradient.new()
		# a small hard core and a faint halo (a soft blob reads as an out-of-focus ball up close)
		g.offsets = PackedFloat32Array([0.0, 0.14, 0.32, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.85), Color(1, 1, 1, 0.18), Color(1, 1, 1, 0)])
		_tex = GradientTexture2D.new()
		_tex.gradient = g
		_tex.fill = GradientTexture2D.FILL_RADIAL
		_tex.fill_from = Vector2(0.5, 0.5)
		_tex.fill_to = Vector2(0.5, 0.0)
		_tex.width = 32
		_tex.height = 32
	_pm = ShaderMaterial.new()
	_pm.shader = _shader
	_add = _draw_mat(true)
	_mix = _draw_mat(false)
	particles = GPUParticles3D.new()
	particles.amount = AMOUNT[clampi(_quality(), 0, 2)]
	particles.lifetime = LIFE
	particles.local_coords = true
	particles.emitting = false
	particles.process_material = _pm
	particles.visibility_aabb = AABB(Vector3(-2, -3, -2), Vector3(4, 5, 4))
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	q.material = _add
	particles.draw_pass_1 = q
	add_child(particles)
	light = OmniLight3D.new()
	light.omni_range = 2.5
	light.light_energy = 0.0
	# it lights the world around the wizard, not the hand-held book: on the white pages it made a glare
	# that the bloom spread over the thin ink
	light.light_cull_mask &= ~Player.FP_LAYER
	light.shadow_enabled = false
	light.visible = false
	add_child(light)
	visible = false


static func _quality() -> int:
	if Game.I and Game.I.main:
		var a = Game.I.main.get("args")
		if a is Dictionary:
			return int((a as Dictionary).get("quality", "2"))
	return 2


func _draw_mat(add: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if add else BaseMaterial3D.BLEND_MODE_MIX
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _tex
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	return m


# ---------------------------------------------------------------- states
## The forge starts working (kind: the element guessed from the words).
func begin(guess: String) -> void:
	kind = ElementGuess.clean(guess)
	state = "gather"
	t = 0.0
	strength = 0.0
	_burst_done = false
	var c1 := ElementGuess.color_of(kind)
	var c2 := ElementGuess.color2_of(kind)
	_color = c1
	_pm.set_shader_parameter("c1", c1)
	_pm.set_shader_parameter("c2", c2)
	_pm.set_shader_parameter("collapse", 0.0)
	_pm.set_shader_parameter("ash", 0.0)
	_pm.set_shader_parameter("ash_t", 0.0)
	var dark := ElementGuess.ALPHA_KINDS.has(kind)
	(particles.draw_pass_1 as QuadMesh).material = _mix if dark else _add
	# a touch of the element in the motion
	_pm.set_shader_parameter("swirl_mul", {"wind": 1.7, "lightning": 1.4, "earth": 0.7, "water": 1.1}.get(kind, 1.0))
	_pm.set_shader_parameter("rise", {"fire": 0.35, "poison": 0.18, "holy": 0.12, "earth": -0.1}.get(kind, 0.0))
	_pm.set_shader_parameter("flicker", 1.0 if kind == "lightning" else 0.0)
	_pm.set_shader_parameter("size_mul", {"earth": 1.5, "wind": 1.4, "shadow": 1.5}.get(kind, 1.0))
	# (pale colors stay below white, so ice still reads as blue)
	_pm.set_shader_parameter("bright", {"holy": 1.6, "fire": 1.7, "lightning": 1.5, "shadow": 1.0, "earth": 1.0, "ice": 1.15, "wind": 1.0}.get(kind, 1.35))
	particles.emitting = true
	particles.restart()
	light.light_color = c1
	visible = true
	_place()
	_net("start")


## The spell came: the swirl rushes in and bursts in the spell's own color.
func bind(spell_color: Color) -> void:
	if state != "gather":
		return
	state = "collapse"
	t = 0.0
	_color = spell_color
	_pm.set_shader_parameter("c1", spell_color)
	_pm.set_shader_parameter("c2", spell_color.lerp(Color.WHITE, 0.5))
	(particles.draw_pass_1 as QuadMesh).material = _add
	_pm.set_shader_parameter("bright", 1.8)
	light.light_color = spell_color
	particles.emitting = false
	_net("bind")


## The forge failed: the motes turn to grey ash and fall.
func fail() -> void:
	if state != "gather":
		return
	state = "ash"
	t = 0.0
	(particles.draw_pass_1 as QuadMesh).material = _mix
	_pm.set_shader_parameter("ash", 1.0)
	particles.emitting = false
	_net("fail")


## Gone at once (death, leaving).
func stop() -> void:
	state = "idle"
	particles.emitting = false
	visible = false
	light.visible = false


func busy() -> bool:
	return state != "idle"


func _net(st: String) -> void:
	var g := Game.I
	if g and g.mp and get_parent() == g.player and g.mp.has_method("send_forging"):
		g.mp.call("send_forging", st, kind, _color)


# ---------------------------------------------------------------- per frame
func _process(dt: float) -> void:
	if state == "idle":
		return
	var actor := get_parent()
	if actor is Actor and not (actor as Actor).alive:
		stop()
		return
	t += dt
	_place()
	match state:
		"gather":
			strength = clampf(t / GROW, 0.0, 1.0)
			var k := strength
			particles.amount_ratio = 0.45 + 0.55 * k
			_pm.set_shader_parameter("k", k)
			light.visible = not _fp
			light.light_energy = 0.6 + 1.4 * k + 0.2 * sin(t * 6.0)
			if t > TIMEOUT:
				fail()
		"collapse":
			var c := clampf(t / COLLAPSE, 0.0, 1.0)
			_pm.set_shader_parameter("collapse", c * c)
			light.light_energy = 1.0 + 3.0 * c
			if c >= 1.0 and not _burst_done:
				_burst_done = true
				_burst()
			if t > COLLAPSE + 0.35:
				stop()
			elif _burst_done:
				light.light_energy = maxf(0.0, 4.0 - (t - COLLAPSE) * 12.0)
		"ash":
			_pm.set_shader_parameter("ash_t", t)
			light.light_energy = maxf(0.0, light.light_energy - dt * 3.0)
			if t > ASH:
				stop()


## The burst in the spell's real color where the swirl collapsed.
func _burst() -> void:
	var g := Game.I
	if g == null or g.vfx == null:
		return
	if _fp:
		# close to the eye: few small sparks (world-sized ones fill the view)
		g.vfx.burst(global_position, 16, _color, _color.lerp(Color.WHITE, 0.6), 1.1, 0.022, 0.35)
		return
	g.vfx.burst(global_position, 28, _color, Color.WHITE, 2.6, 0.14, 0.45)
	g.vfx.flash(global_position, _color, 3.0, 3.0, 0.3)


## Follow the hands: the swirl's centre (A) and the second centre (B), in the right render layer.
func _place() -> void:
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	var scale_k := 1.0
	var actor := get_parent()
	_fp = false
	if actor is Player:
		var pl := actor as Player
		if pl.fp_view() and pl._book:
			_fp = true
			# above the book's top edge (over the page the motes would hide the ink)
			a = pl._book.global_position + pl.camera.global_basis.y * 0.17 - pl.camera.global_basis.z * 0.04
			b = pl.tip_pos()
			scale_k = 0.3
		elif pl.body:
			a = pl.body.tip_pos()
			b = _hand_l(pl.body, a)
	else:
		var rig = actor.get("rig") if actor else null
		if rig is Rig:
			a = (rig as Rig).tip_pos()
			b = _hand_l(rig, a)
		elif actor is Node3D:
			a = (actor as Node3D).global_position + Vector3(0, 1.4, 0)
			b = a
	global_position = a
	global_basis = Basis.IDENTITY
	var lay := Player.FP_LAYER if _fp else 1
	if particles.layers != lay:
		particles.layers = lay
	_pm.set_shader_parameter("b_off", b - a)
	_pm.set_shader_parameter("radius", 0.55 * scale_k * (0.8 + 0.4 * strength))
	# (seen from a few metres away the motes must still read: bigger in the world than in the own view)
	_pm.set_shader_parameter("psize", 0.035 if _fp else 0.085)
	_pm.set_shader_parameter("fall_k", scale_k)
	_pm.set_shader_parameter("swirl", 2.6 + 3.2 * strength)


static func _hand_l(rig: Rig, fallback: Vector3) -> Vector3:
	var sk := rig.skeleton
	if sk == null or not is_instance_valid(sk) or not sk.is_inside_tree():
		return fallback
	var i := sk.find_bone("hand_l")
	return sk.global_transform * sk.get_bone_global_pose(i).origin if i >= 0 else fallback


const SHADER := """
shader_type particles;
render_mode disable_velocity, disable_force;
uniform vec4 c1 : source_color = vec4(1.0);
uniform vec4 c2 : source_color = vec4(1.0);
uniform float radius = 0.5;
uniform float swirl = 3.0;
uniform float swirl_mul = 1.0;
uniform float psize = 0.05;
uniform float size_mul = 1.0;
uniform vec3 b_off = vec3(0.0);
uniform float collapse = 0.0;
uniform float ash = 0.0;
uniform float ash_t = 0.0;
uniform float k = 0.0;
uniform float rise = 0.0;
uniform float flicker = 0.0;
uniform float bright = 1.7;
uniform float fall_k = 1.0;

float rnd(inout uint s) {
	s = s * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	w = (w >> 22u) ^ w;
	return float(w) * (1.0 / 4294967296.0);
}

void start() {
	uint s = NUMBER * 2654435761u + RANDOM_SEED * 13u + INDEX * 7u;
	vec3 ax = normalize(vec3(rnd(s) - 0.5, 1.6, rnd(s) - 0.5));
	USERDATA1 = vec4(ax, rnd(s) < 0.4 ? 1.0 : 0.0);           // tilt of its circle, around B (1) or A (0)
	CUSTOM = vec4(rnd(s) * 6.2831853, 0.55 + 0.6 * rnd(s), rnd(s), 0.0);   // phase, radius, look, age
	USERDATA2 = vec4(0.0);
	COLOR = vec4(0.0);
	TRANSFORM = mat4(vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0, 0.0, 0.0, 1.0));
}

void process() {
	float age = CUSTOM.w + DELTA;
	CUSTOM.w = age;
	float u = clamp(age / LIFETIME, 0.0, 1.0);
	vec3 ax = USERDATA1.xyz;
	vec3 B1 = normalize(cross(ax, vec3(1.0, 0.0, 0.0)));
	vec3 B2 = cross(ax, B1);
	float s = psize * size_mul * (0.6 + 0.8 * CUSTOM.z) * (1.0 + 0.6 * k);
	vec3 pos;
	vec4 col = mix(c1, c2, CUSTOM.z * 0.6);
	float a = smoothstep(0.0, 0.18, u) * (1.0 - smoothstep(0.82, 1.0, u));
	if (ash > 0.5) {
		// the forge failed: grey ash falls from where each mote was, drifting a little
		float r = CUSTOM.z;
		pos = USERDATA2.xyz + vec3(sin(ash_t * 2.0 + r * 9.0) * 0.06, -(0.25 + 0.5 * r) * ash_t - 0.8 * ash_t * ash_t, cos(ash_t * 1.7 + r * 7.0) * 0.06) * fall_k;
		col = vec4(mix(vec3(0.22), vec3(0.45), r), 1.0);
		a = max(USERDATA2.w, 0.5) * (1.0 - smoothstep(0.7, 1.7, ash_t));
		s *= 1.8;
		if (ash_t > 1.75 || USERDATA2.w <= 0.0) {
			ACTIVE = false;
		}
	} else {
		vec3 C = b_off * USERDATA1.w * (1.0 - collapse);
		// a spiral that tightens over the mote's life and over the wait
		float r = radius * CUSTOM.y * (1.0 - 0.7 * u);
		float ang = CUSTOM.x + swirl * swirl_mul * age * (1.25 - 0.5 * CUSTOM.y);
		vec3 off = (B1 * cos(ang) + B2 * sin(ang)) * r;
		off += ax * (sin(age * 3.0 + CUSTOM.z * 6.2831853) * 0.18 * r + rise * radius * (u - 0.4));
		float cl = 1.0 - collapse;
		pos = C + off * cl * cl;
		a *= (1.0 + collapse * 2.0);
		if (flicker > 0.0) {
			a *= 0.35 + 0.65 * step(0.4, fract(sin(floor(age * 22.0) * 12.9898 + CUSTOM.z * 78.233) * 43758.5453));
		}
		col.rgb *= bright * (0.8 + 0.5 * k);
		USERDATA2 = vec4(pos, a);
		if (u >= 1.0 || collapse >= 0.999) {
			ACTIVE = false;
		}
	}
	COLOR = vec4(col.rgb, clamp(a, 0.0, 1.0));
	TRANSFORM = mat4(vec4(s, 0.0, 0.0, 0.0), vec4(0.0, s, 0.0, 0.0), vec4(0.0, 0.0, s, 0.0), vec4(pos, 1.0));
}
"""
