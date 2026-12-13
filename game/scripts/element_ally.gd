class_name ElementAlly
extends RefCounted
## Summoned creatures take their spell's element (SPELLS3). The creature keeps its body; an overlay paints it in the
## element (fire: tongues of flame run up it, ice: a frosted pale rim with glints, lightning: arcs crawl over it,
## shadow and void: dark smoke, holy: a golden sheen and a halo, nature and blood: wet drips, earth: glowing cracks,
## the rest: a flowing glow) in the spell's colors, the element's particles rise from it, and a warm or cold light
## follows the bright ones. SpellKinds keeps the thin team ring at its feet so friend and foe stay readable.
## Its blows deal the element and put a light status on (status_for, on_hit), so world reactions and combos
## (world_react.gd: "Steam!", "Conducted!", ...) work with them through Actor.hint_element.

const MODES := {"fire": 0, "ice": 1, "lightning": 2, "shadow": 3, "void": 3, "holy": 4, "nature": 5, "blood": 5, "earth": 7}
## light statuses of a summoned creature's blows (lightning: a chance of a short stun, see on_hit)
const STATUS := {
	"fire": {"type": "burn", "duration": 2.0, "strength": 0.4}, "ice": {"type": "slow", "duration": 1.6, "strength": 0.45},
	"nature": {"type": "poison", "duration": 2.5, "strength": 0.4}, "shadow": {"type": "weaken", "duration": 2.0, "strength": 0.35},
	"void": {"type": "weaken", "duration": 2.0, "strength": 0.4}, "water": {"type": "slow", "duration": 1.0, "strength": 0.3},
	"holy": {"type": "blind", "duration": 0.6, "strength": 0.4},
}
## the creature itself does not suffer its own element
const IMMUNE := {"fire": ["burn"], "ice": ["freeze", "slow"], "nature": ["poison"], "lightning": ["stun"], "shadow": ["blind"], "water": ["burn"]}

static var _shader: Shader


static func body_mat(st: String, c1: Color, c2: Color) -> ShaderMaterial:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	var m := ShaderMaterial.new()
	m.shader = _shader
	m.set_shader_parameter("c1", c1)
	m.set_shader_parameter("c2", c2)
	m.set_shader_parameter("mode", int(MODES.get(st, 6)))
	m.set_shader_parameter("seed", randf() * 10.0)
	m.set_shader_parameter("noise_tex", Vfx.noise())
	return m


static func colors(st: String, color: Color, c2: Color) -> Array:
	var def: Array = Rules.ELEMENT_COLORS.get(st, Rules.ELEMENT_COLORS.arcane)
	var a := color if color.a > 0.0 else Color(def[0])
	var b := c2 if c2.a > 0.0 else Color(def[1])
	# a spell's very dark first color (shadow) still has to read on the body
	if st != "shadow" and st != "void":
		a = SpellFx.bright(a, b)
	return [a, b]


static func status_for(st: String) -> Dictionary:
	return STATUS.get(st, {})


const Rules := preload("res://scripts/spell_rules.gd")


## The extras of one creature (every computer): its light, a halo for holy ones. Returns the state tick() uses.
static func attach(sp: Spells, bot: Actor, st: String, c1: Color, c2: Color) -> Dictionary:
	var s := {st = st, c1 = c1, c2 = c2, t = randf() * 3.0, bolt_t = 0.0, light = {}, halo = null}
	var h: float = bot.height
	if st in ["fire", "lightning", "holy", "arcane", "chaos", "nature", "ice"]:
		var en: float = {"fire": 1.6, "lightning": 1.3, "holy": 1.3, "ice": 0.8}.get(st, 0.9)
		s.light = sp.lights.request(bot, Vector3(0, h * 0.6, 0), c1, en, 5.0, st, 0.0, 0.7)
	if st == "holy":
		var halo := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 0.26
		tm.outer_radius = 0.3
		tm.rings = 32
		tm.ring_segments = 6
		halo.mesh = tm
		halo.material_override = sp.glow_mat(c1, 3.0)
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		halo.position = Vector3(0, h + 0.25, 0)
		bot.add_child(halo)
		s.halo = halo
	for k in IMMUNE.get(st, []):
		if not bot.status_immune.has(k):
			bot.status_immune.append(k)
	return s


static func detach(sp: Spells, s: Dictionary) -> void:
	if not (s.light as Dictionary).is_empty():
		sp.lights.release(s.light)
	if s.halo != null and is_instance_valid(s.halo):
		s.halo.queue_free()


## Particles of the element rising from the body (cheap: a few per frame).
static func tick(sp: Spells, bot: Actor, s: Dictionary, dt: float) -> void:
	s.t += dt
	var vfx: Vfx = Game.I.vfx
	var p := bot.global_position
	var h: float = bot.height
	var r: float = bot.radius * 0.9
	var body := p + Vector3(randf_range(-r, r), randf_range(0.15, h * 0.95), randf_range(-r, r))
	var c1: Color = s.c1
	var c2: Color = s.c2
	var moving := Vector2(bot.velocity.x, bot.velocity.z).length() > 1.0
	if not (s.light as Dictionary).is_empty():
		var fl := 1.0
		match s.st:
			"fire":
				fl = 0.8 + 0.35 * sin(s.t * 13.0) * sin(s.t * 7.3)
			"lightning":
				fl = 0.5 + (1.4 if randf() < 0.2 else 0.0)
		s.light.energy = {"fire": 1.6, "lightning": 1.3, "holy": 1.3, "ice": 0.8}.get(s.st, 0.9) * fl
	match s.st:
		"fire":
			if randf() < 0.55:
				vfx.flame(body, Vector3(randf_range(-0.3, 0.3), 1.6, randf_range(-0.3, 0.3)), c1 if randf() < 0.6 else c2, randf_range(0.25, 0.45), 0.45)
			if randf() < (0.45 if moving else 0.2):
				vfx.glow(body, Vector3(randf_range(-0.6, 0.6), randf_range(1.0, 2.5), randf_range(-0.6, 0.6)) - bot.velocity * 0.15, c2, 0.05, 0.9, 0.6, -0.8)
			if randf() < 0.08:
				vfx.smoke(p + Vector3(0, h, 0), Vector3(0, 1.2, 0), Color(0.18, 0.15, 0.13), 0.8, 1.2, 0.3)
		"ice":
			if randf() < 0.3:
				vfx.smoke(p + Vector3(randf_range(-r, r), 0.15, randf_range(-r, r)), Vector3(randf_range(-0.3, 0.3), 0.15, randf_range(-0.3, 0.3)), Color(0.85, 0.93, 1.0), 0.7, 1.3, 0.22)
			if randf() < 0.25:
				vfx.glow(body, Vector3(0, -0.3, 0), Color(0.9, 0.97, 1.0), 0.05, 0.7)
		"lightning":
			s.bolt_t -= dt
			if s.bolt_t <= 0.0:
				s.bolt_t = randf_range(0.12, 0.45)
				var b2 := p + Vector3(randf_range(-r, r), randf_range(0.1, h), randf_range(-r, r))
				sp.fx.bolt(body, b2 + Vfx.rand_dir() * 0.3, c1.lerp(Color.WHITE, 0.4), 0.03, 0.12, false)
			if randf() < 0.3:
				vfx.glow(body, Vfx.rand_dir() * 1.5, Color.WHITE, 0.05, 0.15)
		"shadow", "void":
			if randf() < 0.45:
				vfx.smoke(body, Vector3(randf_range(-0.2, 0.2), 0.7, randf_range(-0.2, 0.2)) - bot.velocity * 0.2, c2.lerp(c1, 0.35).darkened(0.2), randf_range(0.5, 0.8), 0.9, 0.5)
			if s.st == "void" and randf() < 0.2:
				vfx.glow(body, Vfx.rand_dir() * 0.4, c2, 0.06, 0.5)
		"holy":
			if s.halo != null and is_instance_valid(s.halo):
				s.halo.rotation.y = s.t * 1.5
				s.halo.position.y = h + 0.25 + sin(s.t * 2.0) * 0.04
			if randf() < 0.3:
				vfx.glow(body, Vector3(0, 0.9, 0), c1.lerp(Color.WHITE, 0.3), 0.06, 0.8)
		"nature", "blood":
			if randf() < 0.22:
				vfx.drop(body, Vector3(randf_range(-0.2, 0.2), -0.5, randf_range(-0.2, 0.2)), c1, 0.07, 0.8)
			if s.st == "nature" and randf() < 0.1:
				vfx.smoke(body, Vector3(0, 0.4, 0), c1.darkened(0.3), 0.5, 0.9, 0.25)
		"water":
			if randf() < 0.25:
				vfx.drop(body, Vector3(randf_range(-0.5, 0.5), 0.3, randf_range(-0.5, 0.5)), c2, 0.06, 0.6)
		"earth":
			if moving and randf() < 0.3:
				vfx.smoke(p + Vector3(0, 0.1, 0), Vector3(0, 0.4, 0), Color(0.45, 0.38, 0.3), 0.6, 0.8, 0.35)
		"wind":
			if randf() < 0.4:
				var a: float = s.t * 6.0 + randf() * 0.5
				vfx.glow(p + Vector3(cos(a) * (r + 0.3), randf_range(0.2, h), sin(a) * (r + 0.3)), Vector3(-sin(a), 0.3, cos(a)) * 2.0, c1, 0.06, 0.4)
		_:
			if randf() < 0.3:
				var a2: float = s.t * 2.5 + randf() * TAU
				vfx.glow(p + Vector3(cos(a2) * (r + 0.25), randf_range(0.3, h), sin(a2) * (r + 0.25)), Vector3(0, 0.5, 0), c1 if randf() < 0.5 else c2, 0.07, 0.6)


## Host: a summoned creature's blow landed: its element's light status (lightning: a 25% chance of a 0.4 s stun;
## blood: the creature drinks a little of what it dealt).
static func on_hit(src: Actor, st: String, t: Actor, dealt: float) -> void:
	if t == null or not is_instance_valid(t) or not t.alive:
		return
	if st == "lightning":
		if randf() < 0.25:
			t.apply_status({"type": "stun", "duration": 0.4, "strength": 0.5}, src)
		return
	if st == "blood":
		if is_instance_valid(src) and src.alive:
			src.heal(dealt * 0.3, true)
		return
	if st == "chaos":
		var keys := STATUS.keys()
		t.apply_status(STATUS[keys[randi() % keys.size()]], src)
		return
	var s := status_for(st)
	if not s.is_empty():
		t.apply_status(s, src)


const SHADER := """
shader_type spatial;
render_mode blend_mix, unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec4 c1 : source_color = vec4(1.0, 0.4, 0.1, 1.0);
uniform vec4 c2 : source_color = vec4(1.0, 0.8, 0.2, 1.0);
uniform int mode = 0;
uniform float strength = 1.0;
uniform float seed = 0.0;
uniform sampler2D noise_tex : repeat_enable, filter_linear;
varying vec3 wp;
void vertex() {
	VERTEX += NORMAL * 0.006;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
float nz(vec2 uv) { return texture(noise_tex, uv).r; }
void fragment() {
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	vec2 uv = vec2(wp.x * 0.35 + wp.z * 0.27 + seed, wp.y * 0.35);
	vec3 col = c1.rgb;
	float a = 0.0;
	if (mode == 0) {
		float n = nz(uv * vec2(1.0, 0.6) + vec2(0.0, -TIME * 0.55));
		float n2 = nz(uv * 2.3 + vec2(0.3, -TIME * 0.9));
		float f = smoothstep(0.42, 0.78, n * 0.65 + n2 * 0.45);
		col = mix(c1.rgb, c2.rgb, f) * (1.3 + 1.7 * f);
		a = clamp(0.3 + f * 0.6 + fres * 0.6, 0.0, 0.95);
	} else if (mode == 1) {
		float n = nz(uv * 3.0);
		float g = step(0.8, nz(uv * 9.0 + vec2(TIME * 0.04)));
		col = mix(c1.rgb, vec3(0.92, 0.97, 1.0), 0.45 + 0.5 * n) * (1.0 + g * 2.0 + fres);
		a = clamp(0.32 + fres * 0.6 + g * 0.5, 0.0, 0.9);
	} else if (mode == 2) {
		float n = nz(uv * 1.7 + vec2(floor(TIME * 14.0) * 0.137, 0.0));
		float line = 1.0 - smoothstep(0.0, 0.035, abs(n - 0.5));
		float flick = step(0.35, fract(sin(floor(TIME * 18.0 + seed * 7.0) * 12.9898) * 43758.5453));
		col = mix(c1.rgb, c2.rgb, line) * (1.2 + line * 3.0);
		a = clamp(0.2 + fres * 0.55 + line * flick * 0.9, 0.0, 0.95);
	} else if (mode == 3) {
		float n = nz(uv * vec2(1.2, 0.8) + vec2(TIME * 0.05, -TIME * 0.18));
		col = mix(c2.rgb * 0.3, c1.rgb * 0.8, smoothstep(0.3, 0.7, n)) + c1.rgb * fres * 1.5;
		a = clamp(0.45 + n * 0.35 + fres * 0.3, 0.0, 0.92);
	} else if (mode == 4) {
		float band = 0.5 + 0.5 * sin(wp.y * 3.0 - TIME * 2.5);
		col = mix(c1.rgb, c2.rgb, band) * (1.3 + fres * 1.5);
		a = clamp(0.28 + band * 0.2 + fres * 0.6, 0.0, 0.9);
	} else if (mode == 5) {
		float n = nz(vec2(uv.x * 3.0, uv.y * 0.6 + TIME * 0.25));
		float drip = smoothstep(0.55, 0.75, n);
		col = mix(c1.rgb * 0.7, c2.rgb, drip) * (1.1 + drip);
		a = clamp(0.32 + drip * 0.5 + fres * 0.5, 0.0, 0.9);
	} else if (mode == 7) {
		float n = nz(uv * 2.0);
		float crack = 1.0 - smoothstep(0.0, 0.04, abs(n - 0.5));
		col = mix(c1.rgb * 0.6, c2.rgb * 2.0, crack);
		a = clamp(0.35 + crack * 0.6 + fres * 0.3, 0.0, 0.9);
	} else {
		float n = nz(uv * 1.5 + vec2(TIME * 0.12, -TIME * 0.2));
		col = mix(c1.rgb, c2.rgb, n) * (1.2 + fres * 1.6);
		a = clamp(0.28 + n * 0.3 + fres * 0.6, 0.0, 0.9);
	}
	ALBEDO = col;
	ALPHA = a * strength;
}
"""
