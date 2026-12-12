class_name VfxLayers
extends Node3D
## AI-composed particle emitters ("vfx.layers" in the spell JSON). Each layer is one GPUParticles3D
## whose particle shader computes motion analytically from age (no CPU work per particle), drawn with
## sprites from a procedural atlas (assets/fx/particle_atlas.png, tools/make_particle_atlas.py).
##
##   var h := VfxLayers.attach("flight", spell.vfx.layers, projectile_node, palette, seed)
##   VfxLayers.attach("impact", layers, hit_pos, palette, seed, {dir = normal, scale = 1.0})
##   VfxLayers.attach("linger", layers, zone_center, palette, seed, {duration = 6.0})
##   VfxLayers.stop(h)            # stop emitting; the set frees itself when its particles are gone
##   VfxLayers.set_line(h, a, b)  # beams: spread "flight" particles along a segment
##
## A layer: {phase, kind, motion, count | rate, life, speed, spread, radius, size [start,end],
## colors [1-3 of "c1"|"c2"|"c3"|"#hex"], alpha, fade, gravity, drag, turbulence, spin, glow,
## blend "add"|"alpha", orient, duration, light {energy, range}}. Every value is clamped here again
## (other players can send anything).
## Budgets: <= 300 particles per layer, <= 1500 per attach, <= 24000 live in total (new layers get thinner
## when the budget is used up), <= 6 layer lights; distant sets emit fewer particles (LOD).
## Layer lights go through light_provider (the game's SpellLights pool, shared with every spell light)
## when it is set; without it (tools, tests) each light is an OmniLight3D of the set.

const PHASES := ["cast", "flight", "impact", "linger"]
const MOTIONS := ["burst", "spiral", "orbit", "rise", "fall", "swirl", "trail", "swarm", "fountain", "implode", "vortex", "wave"]
# motions that stay centered on the moving emitter instead of staying where they were born
const FOLLOW := ["spiral_cast", "orbit", "swarm", "implode", "vortex", "swirl"]
const FADES := ["linear", "late", "in_out", "flicker", "pulse"]
const MAX_LAYERS := 8
const MAX_PER_LAYER := 300
const MAX_PER_SET := 1500
const MAX_LIVE := 24000
const MAX_LIGHTS := 6
const MAX_SETS := 96         # attach() returns null past this (e.g. a rain of 40 projectiles)

# kind -> atlas tile (column, row), optional second tile / variant count, default orientation, draw mode, blend
const KINDS := {
	"spark": {tile = Vector2(0, 0), orient = "streak", mode = 0, blend = "add"},
	"ember": {tile = Vector2(1, 0), orient = "billboard", mode = 0, blend = "add"},
	"flame": {tile = Vector2(2, 0), orient = "billboard", mode = 1, blend = "add"},
	"smoke": {tile = Vector2(3, 0), orient = "billboard", mode = 2, blend = "alpha"},
	"mist": {tile = Vector2(4, 0), orient = "billboard", mode = 2, blend = "alpha"},
	"petal": {tile = Vector2(5, 0), orient = "tumble", mode = 0, blend = "alpha"},
	"leaf": {tile = Vector2(6, 0), tile2 = Vector2(7, 2), orient = "tumble", mode = 0, blend = "alpha"},
	"feather": {tile = Vector2(7, 0), orient = "tumble", mode = 0, blend = "alpha"},
	"shard": {tile = Vector2(0, 1), tile2 = Vector2(0, 3), orient = "tumble", mode = 0, blend = "add"},
	"crystal": {tile = Vector2(1, 1), orient = "tumble", mode = 0, blend = "add"},
	"rune": {tile = Vector2(2, 1), nvar = 4, orient = "billboard", mode = 0, blend = "add"},
	"ash": {tile = Vector2(6, 1), orient = "tumble", mode = 0, blend = "alpha"},
	"bubble": {tile = Vector2(7, 1), orient = "billboard", mode = 0, blend = "add"},
	"droplet": {tile = Vector2(0, 2), orient = "billboard", mode = 0, blend = "add"},
	"ring": {tile = Vector2(1, 2), orient = "billboard", mode = 0, blend = "add"},
	"star": {tile = Vector2(2, 2), orient = "billboard", mode = 0, blend = "add"},
	"snowflake": {tile = Vector2(3, 2), orient = "billboard", mode = 0, blend = "add"},
	"arc": {tile = Vector2(4, 2), tile2 = Vector2(1, 3), orient = "billboard", mode = 3, blend = "add"},
	"dust": {tile = Vector2(5, 2), orient = "billboard", mode = 0, blend = "alpha"},
	"mote": {tile = Vector2(6, 2), orient = "billboard", mode = 0, blend = "add"},
}

static var _inst: VfxLayers
static var parent_node: Node = null      # optional: where sets live (default: the scene root)
static var light_provider: Object = null  # optional: SpellLights (request/release); else own OmniLights
static var _atlas: Texture2D
static var _noise: NoiseTexture2D
static var _process_shader: Shader
static var _draw_shaders := {}
static var _draw_mats := {}
static var _proc_mats := {}
static var _quad: QuadMesh
static var _live := 0
static var _lights := 0

var _sets: Array = []      # Array of Dictionary (see attach)
var _lod_t := 0.0


# ---------------------------------------------------------------- public API
## Spawns the layers of one phase. target: a Node3D to follow (projectile, hand, beam start) or a
## Vector3. palette: [c1, c2, c3] as Color or "#hex". seed: per spell (see seed_of).
## opts: dir (Vector3, emitter forward), scale (radius/speed multiplier), duration (seconds a stream
## emits; flight streams run until the target is freed or stop() is called), line (beam length),
## density (0.05-2, particle count multiplier: use about 1/sqrt(n) when n projectiles share the layers).
## Returns the set node (or null when nothing matched).
static func attach(phase: String, layers, target, palette: Array, seed := 0, opts := {}) -> Node3D:
	if not (layers is Array) or layers.is_empty():
		return null
	var picked: Array = []
	for l in layers:
		if l is Dictionary and str(l.get("phase", "impact")) == phase and KINDS.has(str(l.get("kind", ""))):
			picked.append(l)
			if picked.size() >= MAX_LAYERS:
				break
	if picked.is_empty():
		return null
	var mgr := _manager(target if target is Node else null)
	if mgr == null or mgr._sets.size() >= MAX_SETS:
		return null
	return mgr._spawn(phase, picked, target, _palette(palette, seed), seed, opts)


## Stops emitting (the particles already flying finish their life).
static func stop(set_node: Node3D) -> void:
	if is_instance_valid(_inst) and is_instance_valid(set_node):
		_inst._stop_set(set_node)


## Beams: particles of the set are spread along the segment a -> b (call every frame while it moves).
static func set_line(set_node: Node3D, a: Vector3, b: Vector3) -> void:
	if not is_instance_valid(set_node):
		return
	var d := b - a
	set_node.global_position = a
	if d.length() > 0.01:
		set_node.basis = Basis.looking_at(d.normalized(), Vector3.UP if absf(d.normalized().y) < 0.98 else Vector3.RIGHT)
	for c in set_node.get_children():
		if c is GPUParticles3D:
			var m := (c as GPUParticles3D).process_material as ShaderMaterial
			if m and m.get_meta("unique", false):
				m.set_shader_parameter("line_len", d.length())


## A stable per-spell seed from its name, so equal settings never look identical across spells.
static func seed_of(name: String) -> int:
	return absi(hash(name)) % 100003


## Builds (and so compiles) the materials of the layers ahead of the first cast.
static func prewarm(layers, palette: Array, seed := 0) -> void:
	if not (layers is Array):
		return
	_res()
	var pal := _palette(palette, seed)
	var n := 0
	for l in layers:
		if n >= MAX_LAYERS * 2:
			break
		if l is Dictionary and KINDS.has(str(l.get("kind", ""))):
			n += 1
			_draw_mat(str(l.kind), l)
			_proc_mat(str(l.get("phase", "impact")), l, pal, seed, 1.0, false)


## Total live particle budget in use (for debugging and tests).
static func live_particles() -> int:
	return _live


static func clear_all() -> void:
	if is_instance_valid(_inst):
		for s in _inst._sets:
			_inst._free_set(s)
		_inst._sets.clear()


# ---------------------------------------------------------------- setup
static func _manager(ctx: Node) -> VfxLayers:
	if is_instance_valid(_inst) and (_inst.is_inside_tree() or _inst.is_queued_for_deletion() == false and _inst.get_parent() != null):
		return _inst
	var parent := parent_node
	if not is_instance_valid(parent):
		var tree: SceneTree = ctx.get_tree() if ctx and ctx.is_inside_tree() else Engine.get_main_loop() as SceneTree
		if tree == null:
			return null
		parent = tree.current_scene if tree.current_scene else tree.root
	if not is_instance_valid(_inst):
		_inst = VfxLayers.new()
		_inst.name = "VfxLayers"
	if _inst.get_parent() == null:
		parent.add_child(_inst)
		if _inst.get_parent() == null:     # parent busy (called from its _ready): add next frame
			parent.add_child.call_deferred(_inst)
	return _inst


static func _res() -> void:
	if _atlas == null:
		_atlas = load("res://assets/fx/particle_atlas.png")
		_noise = Vfx.noise()
		_process_shader = Shader.new()
		_process_shader.code = PROCESS_SHADER
		_quad = QuadMesh.new()
		_quad.size = Vector2(1, 1)


static func _color(v, palette: Array, def: Color) -> Color:
	if v is Color:
		return v
	if v is String:
		match v:
			"c1": return palette[0]
			"c2": return palette[1]
			"c3": return palette[2]
		if v.begins_with("#") and v.length() == 7 and v.substr(1).is_valid_hex_number():
			return Color.html(v)
	return def


## [c1, c2, c3] as Colors with a tiny seed-based hue shift (two spells never match exactly).
static func _palette(p: Array, seed: int) -> Array:
	var c1 := _color(p[0] if p.size() > 0 else null, [Color(1, 0.6, 0.3), Color.WHITE, Color.WHITE], Color(1, 0.6, 0.3))
	var c2 := _color(p[1] if p.size() > 1 else null, [c1, c1, c1], c1.lightened(0.4))
	var c3 := _color(p[2] if p.size() > 2 else null, [c1, c2, c2], c1.lerp(Color.WHITE, 0.6))
	var out: Array = []
	var shift := (float(seed % 997) / 997.0 - 0.5) * 0.03
	for c in [c1, c2, c3]:
		var cc: Color = c
		if cc.s > 0.08:
			cc = Color.from_hsv(fposmod(cc.h + shift, 1.0), cc.s, cc.v, 1.0)
		out.append(cc)
	return out


# ---------------------------------------------------------------- shaders
const PROCESS_SHADER := """
shader_type particles;
render_mode disable_velocity, disable_force;

uniform int motion = 0;
uniform bool follow = false;
uniform bool axis_fwd = false;
uniform float speed = 3.0;
uniform float spread = 0.5;
uniform float radius = 0.3;
uniform float drag = 1.0;
uniform float gravity = 0.0;
uniform float turb = 0.0;
uniform float spin = 0.0;
uniform vec2 size = vec2(0.2, 0.1);
uniform vec4 col0 : source_color = vec4(1.0);
uniform vec4 col1 : source_color = vec4(1.0);
uniform vec4 col2 : source_color = vec4(1.0);
uniform int ncol = 2;
uniform float alpha = 1.0;
uniform int fade = 0;
uniform int orient = 0;
uniform float seed = 0.0;
uniform float line_len = 0.0;
uniform float stretch = 0.035;
uniform float life_var = 0.25;
uniform bool upright = false;

float rnd(inout uint s) {
	s = s * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	w = (w >> 22u) ^ w;
	return float(w) * (1.0 / 4294967296.0);
}

vec3 rand_unit(inout uint s) {
	float z = rnd(s) * 2.0 - 1.0;
	float ph = rnd(s) * 6.2831853;
	float q = sqrt(max(0.0, 1.0 - z * z));
	return vec3(q * cos(ph), q * sin(ph), z);
}

void start() {
	uint s = NUMBER * 2654435761u + uint(seed * 7919.0) * 977u + RANDOM_SEED * 13u + INDEX * 7u;
	float r0 = rnd(s);
	vec3 o = EMISSION_TRANSFORM[3].xyz - EMITTER_VELOCITY * DELTA * rnd(s);
	vec3 f = -EMISSION_TRANSFORM[2].xyz;
	f = length(f) > 0.0001 ? normalize(f) : vec3(0.0, 0.0, -1.0);
	USERDATA1 = vec4(o, 0.0);
	USERDATA2 = vec4(f, LIFETIME * (1.0 - life_var * r0));
	USERDATA3 = vec4(rand_unit(s), rnd(s));
	USERDATA4 = vec4(o, rnd(s));
	USERDATA5 = vec4(rnd(s), rnd(s), rnd(s), rnd(s));
	CUSTOM = vec4(upright ? (rnd(s) - 0.5) * 0.7 : rnd(s) * 6.2831853, 0.0, rnd(s), 0.0);
	COLOR = vec4(0.0);
	TRANSFORM = mat4(vec4(0.0), vec4(0.0), vec4(0.0), vec4(o, 1.0));
}

void process() {
	float age = USERDATA1.w + DELTA;
	USERDATA1.w = age;
	float L = max(USERDATA2.w, 0.05);
	float u = age / L;
	if (u >= 1.0) {
		ACTIVE = false;
	}
	u = clamp(u, 0.0, 1.0);
	vec3 rv = USERDATA3.xyz;
	float r1 = USERDATA3.w;
	float r2 = USERDATA4.w;
	vec4 r4 = USERDATA5;
	vec3 O = follow ? EMISSION_TRANSFORM[3].xyz : USERDATA1.xyz;
	vec3 F = USERDATA2.xyz;
	if (follow) {
		vec3 ff = -EMISSION_TRANSFORM[2].xyz;
		F = length(ff) > 0.0001 ? normalize(ff) : F;
	}
	if (line_len > 0.0) {
		O += F * line_len * r4.w;
	}
	vec3 UP = vec3(0.0, 1.0, 0.0);
	vec3 AX = axis_fwd ? F : UP;
	vec3 B1 = normalize(cross(AX, abs(AX.y) < 0.98 ? UP : vec3(1.0, 0.0, 0.0)));
	vec3 B2 = cross(AX, B1);
	float D = drag > 0.01 ? speed * (1.0 - exp(-drag * age)) / drag : speed * age;
	float ph = r1 * 6.2831853;
	vec3 pos = O;
	float g = gravity;
	if (motion == 0) {            // burst: from a small sphere along a cone around F
		vec3 dir = normalize(F * (1.0 - spread) + rv * (spread * 1.6 + 0.001));
		pos = O + rv * radius * r2 + dir * D;
	} else if (motion == 1) {     // spiral: corkscrew along the axis, widening
		float rad = radius * (0.35 + 0.65 * u) + 0.02;
		float th = ph + age * (2.0 + speed * 0.8) * (r2 < 0.5 ? 1.0 : -1.0) * (1.0 - spread * 0.5);
		pos = O + (B1 * cos(th) + B2 * sin(th)) * rad + AX * D * (axis_fwd ? -0.4 : 1.0);
	} else if (motion == 2) {     // orbit: circles around the center in tilted planes
		vec3 n = normalize(mix(AX, rv, clamp(spread, 0.0, 1.0)) + vec3(0.0001));
		vec3 b1 = normalize(cross(n, abs(n.y) < 0.98 ? UP : vec3(1.0, 0.0, 0.0)));
		vec3 b2 = cross(n, b1);
		float rad = max(radius, 0.05) * (0.8 + 0.4 * r2);
		float th = ph + age * (0.5 + speed) / rad;
		pos = O + (b1 * cos(th) + b2 * sin(th)) * rad;
		g = 0.0;
	} else if (motion == 3) {     // rise: from a disc, upward with a wobble
		float rr = radius * sqrt(r2);
		pos = O + (B1 * cos(ph) + B2 * sin(ph)) * rr + UP * D;
		pos += (B1 * sin(age * 2.3 + ph) + B2 * cos(age * 1.9 + ph)) * 0.15 * spread * age;
	} else if (motion == 4) {     // fall: from above, downward
		float rr = radius * sqrt(r2);
		float h = 2.0 + radius * 1.2;
		pos = O + (B1 * cos(ph) + B2 * sin(ph)) * rr + UP * (h - D) + F * spread * D * 0.3;
	} else if (motion == 5) {     // swirl: whirling around the axis, drifting up
		float rad = max(radius, 0.05) * (0.45 + 0.55 * r2) * (1.0 + 0.25 * sin(age * 3.0 + ph));
		float th = ph + age * (1.0 + speed) / rad;
		pos = O + (B1 * cos(th) + B2 * sin(th)) * rad + AX * (D * 0.25 + (r4.x - 0.5) * radius * 0.6);
		g *= 0.3;
	} else if (motion == 6) {     // trail: stays where it was born, drifting a little
		vec3 dir = normalize(rv * (0.3 + spread) - F * 0.5);
		pos = O + rv * radius * r2 + dir * D;
	} else if (motion == 7) {     // swarm: buzzing around the center
		vec3 fq = vec3(1.3, 1.7, 1.1) + r4.xyz * 2.0;
		fq *= 0.6 + speed * 0.35;
		vec3 w = vec3(sin(age * fq.x + ph), sin(age * fq.y + r2 * 6.28), sin(age * fq.z + r4.w * 6.28));
		pos = O + w * max(radius, 0.1) * (0.6 + 0.4 * r2);
		g = 0.0;
	} else if (motion == 8) {     // fountain: up in a cone, falling back
		vec3 dir = normalize(UP + rv * spread * 0.8);
		pos = O + rv * radius * r2 * 0.5 + dir * D;
		g = gravity != 0.0 ? gravity : 9.0;
	} else if (motion == 9) {     // implode: from a sphere into the center
		float k = u * u * (3.0 - 2.0 * u);
		pos = O + rv * max(radius, 0.1) * (0.6 + 0.4 * r2) * (1.0 - k);
		g = 0.0;
	} else if (motion == 10) {    // vortex: tornado funnel
		float hgt = D;
		float rad = max(radius, 0.1) * (0.2 + 0.8 * u) * (0.7 + 0.3 * r2);
		float th = ph + age * (3.0 + speed * 1.5);
		pos = O + (B1 * cos(th) + B2 * sin(th)) * rad + UP * hgt;
		g = 0.0;
	} else {                      // wave: a ring expanding over the ground
		float rad = radius * 0.2 + D;
		pos = O + (B1 * cos(ph) + B2 * sin(ph)) * rad + UP * (sin(u * 3.14159) * 0.25 * (0.5 + r2) + 0.05);
	}
	if (turb > 0.0) {
		float k = turb * 0.45 * min(age * 1.5, 1.0);
		pos += vec3(sin(age * 2.1 + r4.x * 9.0) + 0.5 * sin(age * 4.7 + r1 * 7.0),
				sin(age * 1.7 + r4.y * 9.0) + 0.5 * sin(age * 5.3 + r2 * 7.0),
				sin(age * 2.5 + r4.z * 9.0) + 0.5 * sin(age * 3.9 + r4.w * 7.0)) * k;
	}
	pos.y -= 0.5 * g * age * age;

	vec3 vel = (pos - USERDATA4.xyz) / max(DELTA, 0.0001);
	if (age <= DELTA * 1.5) {
		vel = vec3(0.0);
	}
	USERDATA4.xyz = pos;

	float s = mix(size.x, size.y, u) * (0.8 + 0.4 * r4.y);
	if (fade == 2) {
		s *= smoothstep(0.0, 0.15, u);
	}
	vec3 c = col0.rgb;
	if (ncol == 2) {
		c = mix(col0.rgb, col1.rgb, u);
	} else if (ncol >= 3) {
		c = u < 0.5 ? mix(col0.rgb, col1.rgb, u * 2.0) : mix(col1.rgb, col2.rgb, u * 2.0 - 1.0);
	}
	float a = 1.0;
	if (fade == 0) {
		a = (1.0 - u) * smoothstep(0.0, 0.05, u);
	} else if (fade == 1) {
		a = 1.0 - smoothstep(0.6, 1.0, u);
	} else if (fade == 2) {
		a = sin(u * 3.14159);
	} else if (fade == 3) {
		a = (1.0 - u) * (0.3 + 0.7 * step(0.45, fract(sin(floor(age * 24.0) * 12.9898 + r1 * 78.233) * 43758.5453)));
	} else {
		a = (1.0 - u * 0.6) * (0.45 + 0.55 * sin(age * 11.0 + r2 * 6.28));
	}
	COLOR = vec4(c, clamp(a * alpha, 0.0, 1.0));
	float rot = CUSTOM.x + spin * age;
	CUSTOM = vec4(CUSTOM.x, u, CUSTOM.z, rot);
	if (orient == 1) {          // tumble: a flat card turning in 3D
		vec3 ax = normalize(rv + vec3(0.0, 0.3, 0.0));
		float an = rot + age * (spin == 0.0 ? 2.5 : 0.0);
		float ca = cos(an);
		float sa = sin(an);
		mat3 R = mat3(vec3(ca + ax.x * ax.x * (1.0 - ca), ax.y * ax.x * (1.0 - ca) + ax.z * sa, ax.z * ax.x * (1.0 - ca) - ax.y * sa),
			vec3(ax.x * ax.y * (1.0 - ca) - ax.z * sa, ca + ax.y * ax.y * (1.0 - ca), ax.z * ax.y * (1.0 - ca) + ax.x * sa),
			vec3(ax.x * ax.z * (1.0 - ca) + ax.y * sa, ax.y * ax.z * (1.0 - ca) - ax.x * sa, ca + ax.z * ax.z * (1.0 - ca)));
		TRANSFORM = mat4(vec4(R[0] * s, 0.0), vec4(R[1] * s, 0.0), vec4(R[2] * s, 0.0), vec4(pos, 1.0));
	} else if (orient == 2) {   // streak: stretched along the velocity (the draw shader reads axis 1)
		TRANSFORM = mat4(vec4(s, 0.0, 0.0, 0.0), vec4(vel * stretch, 0.0), vec4(0.0, 0.0, s, 0.0), vec4(pos, 1.0));
	} else {
		TRANSFORM = mat4(vec4(s, 0.0, 0.0, 0.0), vec4(0.0, s, 0.0, 0.0), vec4(0.0, 0.0, s, 0.0), vec4(pos, 1.0));
	}
	VELOCITY = vel;
}
"""

const SOFT := """
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
float soft_fade(vec2 suv, vec3 vpos, mat4 inv_proj, float k) {
	float d = texture(depth_tex, suv).r;
	vec4 v = inv_proj * vec4(suv * 2.0 - 1.0, d, 1.0);
	float scene = -v.z / v.w;
	return clamp((scene + vpos.z) / k, 0.0, 1.0);
}
"""


## Draw shader for (blend, orient, mode). orient: 0 billboard, 1 tumble, 2 streak.
## mode: 0 sprite, 1 flame (noise-eroded, hot core), 2 smoke/mist (noise density), 3 flicker (arcs).
static func _draw_code(add: bool, orient: int, mode: int) -> String:
	var rm := "blend_add, unshaded, shadows_disabled" if add else "blend_mix, diffuse_lambert_wrap, specular_disabled, shadows_disabled"
	var code := "shader_type spatial;\nrender_mode %s, cull_disabled, depth_draw_never%s;\n" % [rm, ", skip_vertex_transform" if orient == 2 else ""]
	code += """
uniform sampler2D atlas : source_color, filter_linear_mipmap;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec2 tile = vec2(0.0);
uniform vec2 tile2 = vec2(0.0);
uniform float nvar = 1.0;
uniform float glow = 1.5;
uniform float soft = 0.3;
varying float v_u;
varying float v_r;
""" + SOFT
	code += "void vertex() {\n\tv_u = INSTANCE_CUSTOM.y;\n\tv_r = INSTANCE_CUSTOM.z;\n"
	if orient == 0:
		code += """	float rot = INSTANCE_CUSTOM.w;
	float s = length(MODEL_MATRIX[0].xyz);
	mat4 mw = mat4(normalize(INV_VIEW_MATRIX[0]), normalize(INV_VIEW_MATRIX[1]), normalize(INV_VIEW_MATRIX[2]), MODEL_MATRIX[3]);
	mw = mw * mat4(vec4(cos(rot) * s, -sin(rot) * s, 0.0, 0.0), vec4(sin(rot) * s, cos(rot) * s, 0.0, 0.0), vec4(0.0, 0.0, s, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * mw;
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
"""
	elif orient == 2:
		code += """	vec3 c = MODEL_MATRIX[3].xyz;
	vec3 vel = MODEL_MATRIX[1].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 to_cam = normalize(INV_VIEW_MATRIX[3].xyz - c);
	vec3 ax = vel - dot(vel, to_cam) * to_cam;
	float l = length(ax);
	ax = l > 0.0001 ? ax / l : INV_VIEW_MATRIX[1].xyz;
	vec3 side = normalize(cross(ax, to_cam));
	vec3 w = c + ax * VERTEX.y * (s + l) + side * VERTEX.x * s * 0.45;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
"""
	code += "}\n"
	code += """void fragment() {
	vec2 t = tile;
	if (nvar > 2.5) {
		t.x += floor(v_r * nvar);
	} else if (nvar > 1.5 && v_r > 0.5) {
		t = tile2;
	}
	vec4 tx = texture(atlas, (t + clamp(UV, vec2(0.01), vec2(0.99))) / vec2(8.0, 4.0));
	float a = tx.a * COLOR.a;
	vec3 col = COLOR.rgb * tx.rgb;
"""
	match mode:
		1:
			code += """	vec2 q = UV * 2.0 - 1.0;
	float life = 1.0 - v_u;
	float n = texture(noise_tex, UV * 0.55 + vec2(v_r * 7.3, v_r * 3.1 - TIME * 0.9 - v_u * 1.2)).r;
	float n2 = texture(noise_tex, UV * 1.3 + vec2(v_r * 2.1 + TIME * 0.3, -TIME * 1.6)).r;
	float shape = smoothstep(1.0, 0.2, length(q) + (n * 0.6 + n2 * 0.4 - 0.5) * 1.0);
	float heat = shape * (0.3 + 0.7 * life);
	col = mix(COLOR.rgb * 0.35, COLOR.rgb * 1.4, smoothstep(0.15, 0.55, heat)) + vec3(1.0, 0.95, 0.85) * pow(heat, 3.0) * 1.2;
	a = shape * COLOR.a * smoothstep(0.0, 0.25, life);
"""
		2:
			code += """	float n = texture(noise_tex, UV * 0.5 + vec2(v_r * 5.3, v_r * 9.1 + TIME * 0.03)).r;
	a *= smoothstep(0.2, 0.75, n + tx.a * 0.5) * smoothstep(0.0, 0.2, v_u);
"""
		3:
			code += "\ta *= step(0.3, fract(sin(floor(TIME * 30.0) + v_r * 91.7) * 43758.5)) * 0.8 + 0.2;\n"
	if add:
		code += "\tALBEDO = col * a * glow * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, soft);\n}\n"
	else:
		code += """	ALBEDO = col;
	EMISSION = col * max(glow - 1.0, 0.0) * 0.5;
	ALPHA = a * soft_fade(SCREEN_UV, VERTEX, INV_PROJECTION_MATRIX, soft);
}
"""
	return code


static func _draw_mat(kind: String, layer: Dictionary) -> ShaderMaterial:
	var k: Dictionary = KINDS[kind]
	var add: bool = str(layer.get("blend", k.blend)) != "alpha"
	var o := str(layer.get("orient", "auto"))
	if not o in ["billboard", "tumble", "streak"]:
		o = k.orient
	var orient: int = ["billboard", "tumble", "streak"].find(o)
	var mode: int = k.mode
	var glow := clampf(float(layer.get("glow", 1.5)), 0.0, 8.0)
	var key := "%s|%d|%d|%.2f" % [kind, int(add), orient, glow]
	if _draw_mats.has(key):
		return _draw_mats[key]
	var skey := "%d%d%d" % [int(add), orient, mode]
	if not _draw_shaders.has(skey):
		var sh := Shader.new()
		sh.code = _draw_code(add, orient, mode)
		_draw_shaders[skey] = sh
	var m := ShaderMaterial.new()
	m.shader = _draw_shaders[skey]
	m.set_shader_parameter("atlas", _atlas)
	m.set_shader_parameter("noise_tex", _noise)
	m.set_shader_parameter("tile", k.tile)
	m.set_shader_parameter("tile2", k.get("tile2", k.tile))
	m.set_shader_parameter("nvar", float(k.get("nvar", 2 if k.has("tile2") else 1)))
	m.set_shader_parameter("glow", glow if add else maxf(glow, 0.0))
	m.set_shader_parameter("soft", 0.15 if orient == 2 else (0.6 if mode == 2 else 0.3))
	m.set_meta("orient", orient)
	_draw_mats[key] = m
	return m


static func _num(l: Dictionary, key: String, lo: float, hi: float, def: float) -> float:
	var v = l.get(key, def)
	if not (v is float or v is int):
		return def
	var f := float(v)
	return def if is_nan(f) or is_inf(f) else clampf(f, lo, hi)


## Particle process material for one layer (cached when it does not depend on the instance).
static func _proc_mat(phase: String, l: Dictionary, palette: Array, seed: int, scale: float, unique: bool) -> ShaderMaterial:
	var motion := maxi(0, MOTIONS.find(str(l.get("motion", "burst"))))
	var mname: String = MOTIONS[motion]
	var follow := mname in FOLLOW or (mname == "spiral" and phase != "flight")
	var cols: Array = []
	var src = l.get("colors", ["c1", "c2"])
	if not (src is Array):
		src = [src]
	for c in src:
		if cols.size() < 3:
			cols.append(_color(c, palette, palette[0]))
	if cols.is_empty():
		cols.append(palette[0])
	var sz = l.get("size", [0.2, 0.1])
	var s0 := 0.2
	var s1 := 0.1
	if sz is Array and sz.size() >= 2 and (sz[0] is float or sz[0] is int) and (sz[1] is float or sz[1] is int):
		s0 = clampf(float(sz[0]), 0.01, 4.0)
		s1 = clampf(float(sz[1]), 0.0, 4.0)
	elif sz is float or sz is int:
		s0 = clampf(float(sz), 0.01, 4.0)
		s1 = s0 * 0.5
	var jit := float((seed * 31 + motion * 7) % 100) / 100.0 - 0.5   # -0.5..0.5, per spell and layer
	var params := {
		motion = motion, follow = follow, axis_fwd = phase == "flight" and mname == "spiral",
		speed = _num(l, "speed", 0.0, 30.0, 3.0) * scale * (1.0 + jit * 0.12),
		spread = _num(l, "spread", 0.0, 1.0, 0.5), radius = _num(l, "radius", 0.0, 8.0, 0.3) * scale,
		drag = _num(l, "drag", 0.0, 10.0, 1.0), gravity = _num(l, "gravity", -20.0, 20.0, 0.0),
		turb = _num(l, "turbulence", 0.0, 5.0, 0.0), spin = _num(l, "spin", -20.0, 20.0, 0.0) * (1.0 + jit * 0.2),
		size = Vector2(s0, s1), col0 = cols[0], col1 = cols[min(1, cols.size() - 1)], col2 = cols[cols.size() - 1],
		ncol = cols.size(), alpha = _num(l, "alpha", 0.05, 1.0, 1.0),
		fade = maxi(0, FADES.find(str(l.get("fade", "linear")))), seed = float(seed % 1000) + jit,
	}
	var kind := str(l.get("kind", "mote"))
	var o := str(l.get("orient", "auto"))
	if not o in ["billboard", "tumble", "streak"]:
		o = KINDS[kind].orient
	params.orient = ["billboard", "tumble", "streak"].find(o)
	params.upright = kind in ["flame", "droplet"]
	var key := str(params).md5_text()
	if not unique and _proc_mats.has(key):
		return _proc_mats[key]
	var m := ShaderMaterial.new()
	m.shader = _process_shader
	for k in params:
		m.set_shader_parameter(k, params[k])
	if unique:
		m.set_meta("unique", true)
	else:
		if _proc_mats.size() > 600:
			_proc_mats.clear()
		_proc_mats[key] = m
	return m


# ---------------------------------------------------------------- sets
func _spawn(phase: String, layers: Array, target, palette: Array, seed: int, opts: Dictionary) -> Node3D:
	_res()
	var root := Node3D.new()
	root.name = "Layers_" + phase
	add_child(root)
	var tnode: Node3D = target if target is Node3D and is_instance_valid(target) and target.is_inside_tree() else null
	var pos: Vector3 = tnode.global_position if tnode else (target if target is Vector3 else Vector3.ZERO)
	var dir: Vector3 = opts.get("dir", Vector3.ZERO) if opts.get("dir", null) is Vector3 else Vector3.ZERO
	if dir.length_squared() < 1e-6 and tnode:
		dir = -tnode.global_basis.z
	if dir.length_squared() < 1e-6:
		dir = Vector3.FORWARD
	if root.is_inside_tree():
		root.global_position = pos
	else:
		root.position = pos
	root.basis = Basis.looking_at(dir.normalized(), Vector3.UP if absf(dir.normalized().y) < 0.98 else Vector3.RIGHT)
	var scale := clampf(float(opts.get("scale", 1.0)), 0.2, 4.0)
	var density := clampf(float(opts.get("density", 1.0)), 0.05, 2.0)
	var line := clampf(float(opts.get("line", 0.0)), 0.0, 120.0)
	var dur := clampf(float(opts.get("duration", 0.0)), 0.0, 30.0)
	# budget: requested particles vs what is left
	var want := 0
	for l in layers:
		want += _amount(l)
	var room := maxi(0, MAX_LIVE - _live)
	var k := clampf(minf(float(MAX_PER_SET) / maxf(want, 1.0), float(room) / maxf(want, 1.0)), 0.12, 1.0) * density
	var total := 0
	var max_life := 0.2
	var stream := false
	var nlights := 0
	var reqs: Array = []
	var ps: Array = []
	for l in layers:
		var kind := str(l.kind)
		var life := _num(l, "life", 0.1, 4.0, 0.8) * (1.0 + (float(seed % 17) / 17.0 - 0.5) * 0.12)
		var burst: bool = not l.has("rate")
		var n := maxi(1, int(round(_amount(l) * k)))
		var p := GPUParticles3D.new()
		p.amount = n
		p.lifetime = life
		p.one_shot = burst
		p.explosiveness = 0.85 if burst else 0.0
		p.randomness = 0.0
		p.local_coords = false
		p.process_material = _proc_mat(phase, l, palette, seed, scale, line > 0.0)
		if line > 0.0:
			(p.process_material as ShaderMaterial).set_shader_parameter("line_len", line)
		var dm := _draw_mat(kind, l)
		p.material_override = dm
		p.draw_pass_1 = _quad
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var reach := 2.0 + _num(l, "radius", 0.0, 8.0, 0.3) * scale * 2.0 + _num(l, "speed", 0.0, 30.0, 3.0) * scale * life \
			+ absf(_num(l, "gravity", -20.0, 20.0, 0.0)) * life * life * 0.5 + line
		reach = minf(reach, 80.0)
		p.visibility_aabb = AABB(Vector3.ONE * -reach, Vector3.ONE * reach * 2.0)
		p.set_meta("burst", burst)
		root.add_child(p)
		p.emitting = true
		p.restart()
		ps.append(p)
		total += n
		max_life = maxf(max_life, life)
		stream = stream or not burst
		var li = l.get("light", null)
		if li is Dictionary and _lights < MAX_LIGHTS and nlights < 2 and is_instance_valid(light_provider):
			# shared light budget: the pool picks the most important lights of all spells
			var lc := _color(l.get("colors", ["c1"])[0] if l.get("colors", null) is Array and not l.colors.is_empty() else "c1", palette, palette[0])
			var req: Dictionary = light_provider.call("request", root, pos, lc, _num(li, "energy", 0.2, 8.0, 2.0),
				_num(li, "range", 1.0, 20.0, 6.0) * scale, "arcane", life if burst else 0.0, 0.8)
			reqs.append(req)
			_lights += 1
			nlights += 1
		elif li is Dictionary and _lights < MAX_LIGHTS:
			var lt := OmniLight3D.new()
			lt.light_color = _color(l.get("colors", ["c1"])[0] if l.get("colors", null) is Array and not l.colors.is_empty() else "c1", palette, palette[0])
			lt.light_energy = _num(li, "energy", 0.2, 8.0, 2.0)
			lt.omni_range = _num(li, "range", 1.0, 20.0, 6.0) * scale
			lt.shadow_enabled = false
			lt.set_meta("burst", burst)
			lt.set_meta("e0", lt.light_energy)
			lt.set_meta("life", life)
			root.add_child(lt)
			_lights += 1
			nlights += 1
	_live += total
	if stream and dur <= 0.0:
		dur = 0.6 if phase == "cast" else (1.0 if phase == "impact" else (6.0 if phase == "linger" else 0.0))
	var s := {
		node = root, target = weakref(tnode) if tnode else null, follow = tnode != null, t = 0.0,
		stop_at = dur if dur > 0.0 else (INF if stream else 0.0), stopped = not stream, max_life = max_life,
		expire = (max_life * 1.3 + 0.2) if not stream else INF, total = total, lights = nlights, reqs = reqs,
	}
	root.set_meta("set", s)
	_sets.append(s)
	return root


static func _amount(l: Dictionary) -> int:
	if l.has("rate"):
		return clampi(int(ceil(_num(l, "rate", 1.0, 300.0, 30.0) * _num(l, "life", 0.1, 4.0, 0.8))), 1, MAX_PER_LAYER)
	return clampi(int(_num(l, "count", 1.0, 200.0, 24.0)), 1, MAX_PER_LAYER)


func _stop_set(root: Node3D) -> void:
	if not root.has_meta("set"):
		return
	var s: Dictionary = root.get_meta("set")
	if s.stopped:
		return
	s.stopped = true
	s.follow = false
	for c in root.get_children():
		if c is GPUParticles3D:
			(c as GPUParticles3D).emitting = false
	_release_lights(s)
	s.expire = s.t + s.max_life * 1.3 + 0.2


func _release_lights(s: Dictionary) -> void:
	if is_instance_valid(light_provider):
		for r in s.get("reqs", []):
			light_provider.call("release", r)
	s.reqs = []


func _free_set(s: Dictionary) -> void:
	_release_lights(s)
	_live = maxi(0, _live - int(s.total))
	_lights = maxi(0, _lights - int(s.lights))
	if is_instance_valid(s.node):
		s.node.queue_free()


func _process(dt: float) -> void:
	_lod_t -= dt
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var do_lod := _lod_t <= 0.0 and cam != null
	if do_lod:
		_lod_t = 0.25
	var i := 0
	while i < _sets.size():
		var s: Dictionary = _sets[i]
		var root: Node3D = s.node
		if not is_instance_valid(root):
			_free_set(s)
			_sets.remove_at(i)
			continue
		s.t += dt
		if s.follow:
			var tn: Node3D = s.target.get_ref() if s.target else null
			if tn == null or not tn.is_inside_tree():
				_stop_set(root)
			else:
				var p := tn.global_position
				var mv := p - root.global_position
				root.global_position = p
				if mv.length_squared() > 1e-5:
					var d := mv.normalized()
					root.basis = Basis.looking_at(d, Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT)
		if not s.stopped and s.t >= s.stop_at:
			_stop_set(root)
		for c in root.get_children():
			if c is OmniLight3D:
				var lt := c as OmniLight3D
				var f := 1.0
				if lt.get_meta("burst") or s.stopped:
					f = clampf(1.0 - (s.t - (0.0 if lt.get_meta("burst") else s.stop_at)) / float(lt.get_meta("life")), 0.0, 1.0)
				lt.light_energy = float(lt.get_meta("e0")) * f * f
		if s.t >= s.expire:
			_free_set(s)
			_sets.remove_at(i)
			continue
		if do_lod:
			var d := cam.global_position.distance_to(root.global_position)
			var ratio := clampf(1.0 - (d - 22.0) / 70.0, 0.25, 1.0)
			root.visible = d < 160.0
			for c in root.get_children():
				if c is GPUParticles3D and not c.get_meta("burst"):
					(c as GPUParticles3D).amount_ratio = ratio
		i += 1
