shader_type spatial;
// The Archivist boss (boss_archivist_rig.gd): one PBR shader for all his materials.
// Tiling PBR textures on metric UVs, a tint, optional emission (eyes, runes, ink) with a glyph mask,
// written ink on parchment, a cold rim light that keeps his silhouette readable in a dark room, a small
// flutter of the cloth (vertex color red = how loose the cloth is) and a top-down crumble on death
// (instance uniform dissolve 0..1) with a burning ember edge. The robe ends in tattered wisps: vertex color
// green = how far down the robe, blue / alpha = the angle around it (cos / sin); the gaps between wisps are cut.
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D glyph_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D ink_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform bool use_albedo = true;
uniform bool use_normal = true;
uniform bool use_orm = true;
uniform vec4 tint : source_color = vec4(1.0);
uniform float uv_scale = 1.0;
uniform float roughness_mul = 1.0;
uniform float metallic = 0.0;
uniform float normal_depth = 1.0;
uniform vec4 emit_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emit_energy = 0.0;
// 0 = plain emission, 1 = emission only in the glyph strokes (runes on the cloth bands), 2 = ink written on parchment
uniform int emit_mode = 0;
uniform float glyph_scale = 4.0;
uniform float pulse = 0.0;
uniform float rune_base = 0.0;       // mode 1: a faint glow along the whole band, not only in the strokes
uniform vec4 rim_color : source_color = vec4(0.3, 0.55, 0.7, 1.0);
uniform float rim_amount = 0.0;
uniform float flutter = 0.0;
uniform vec4 ember_color : source_color = vec4(1.0, 0.45, 0.12, 1.0);
uniform float body_top = 4.2;
uniform float tatter = 0.0;          // how deep the cuts between the wisps go (0 = a plain hem)
uniform float tatter_n = 11.0;       // wisps around the robe

instance uniform float dissolve = 0.0;
instance uniform float glow = 1.0;

varying vec3 local_pos;
varying float loose;
varying vec3 hem;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	loose = COLOR.r;
	hem = COLOR.gba;
	if (flutter > 0.0) {
		float w = TIME * 2.3 + VERTEX.y * 2.1 + VERTEX.x * 1.7;
		VERTEX += vec3(sin(w) * 0.6, sin(w * 1.3 + 1.7) * 0.25, cos(w * 0.9 + 0.4) * 0.6) * flutter * COLOR.r;
	}
	local_pos = VERTEX;
}

void fragment() {
	if (tatter > 0.0 && hem.x > 0.0) {
		float a = atan(hem.z * 2.0 - 1.0, hem.y * 2.0 - 1.0);
		float jit = noise(vec2(a * 6.0, 3.1)) - 0.5;
		float w = pow(0.5 + 0.5 * cos(a * tatter_n + jit * 2.2), 1.6);
		float cut = 1.0 - tatter * (1.0 - w) * (0.75 + 0.5 * noise(vec2(a * 3.0, 7.7))) - 0.04 * noise(vec2(a * 40.0, hem.x * 30.0));
		if (hem.x > cut) {
			discard;
		}
	}
	vec2 uv = UV * uv_scale;
	vec3 alb = tint.rgb;
	if (use_albedo) {
		alb *= texture(albedo_tex, uv).rgb;
	}
	float ao = 1.0;
	float rough = 0.8;
	float met = metallic;
	if (use_orm) {
		vec3 orm = texture(orm_tex, uv).rgb;
		ao = orm.r;
		rough = orm.g;
		met = max(met * orm.b, met * 0.6);
	}
	ROUGHNESS = clamp(rough * roughness_mul, 0.04, 1.0);
	METALLIC = met;
	AO = ao;
	AO_LIGHT_AFFECT = 0.6;
	if (use_normal) {
		NORMAL_MAP = texture(normal_tex, uv).rgb;
		NORMAL_MAP_DEPTH = normal_depth;
	}
	float e = emit_energy;
	vec3 em = vec3(0.0);
	float puls = 1.0 + pulse * (0.35 * sin(TIME * 2.7 + local_pos.y * 3.0) + 0.15 * sin(TIME * 7.1 + local_pos.x * 9.0));
	if (emit_mode == 1) {
		float g = texture(glyph_tex, UV * glyph_scale).r;
		em = emit_color.rgb * (g + rune_base) * e * puls * glow;
		alb = mix(alb, emit_color.rgb * 0.5, g * 0.6);
	} else if (emit_mode == 2) {
		float ink = texture(ink_tex, UV * glyph_scale).r;
		alb = mix(alb, vec3(0.08, 0.05, 0.03), ink * 0.85);
		em = emit_color.rgb * ink * e * puls * glow;
	} else {
		em = emit_color.rgb * e * puls * glow;
	}
	// a thin cold rim: the silhouette stays readable against a dark room
	float fr = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.4);
	em += rim_color.rgb * fr * rim_amount;
	// the crumble: from the top down, a ragged burning edge, then nothing
	if (dissolve > 0.0) {
		float h = clamp(local_pos.y / body_top, 0.0, 1.0);
		float n = noise(local_pos.xz * 7.0 + local_pos.y * 3.0) * 0.6 + noise(local_pos.xy * 19.0) * 0.4;
		float edge = (1.0 - dissolve * 1.25) + n * 0.25;
		if (h > edge) {
			discard;
		}
		float burn = smoothstep(edge - 0.06, edge, h);
		alb = mix(alb, vec3(0.02), burn);
		em += ember_color.rgb * burn * 6.0;
	}
	ALBEDO = alb;
	EMISSION = em;
}
