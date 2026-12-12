// Buildings and props built in code (scripts/geo.gd). PBR texture set laid along each face,
// anti-tiling (a second rotated sample mixed by a world noise), per-piece tint, and weathering:
// grime and damp at the base, moss on tops and low walls, rain streaks on walls, edge wear.
// Vertex color: r = occlusion, g = ground grime, b = per-piece random, a = weathering allowed.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform bool has_orm = true;
uniform float uv_scale = 0.4;          // texture repeats per meter
uniform vec3 tint : source_color = vec3(1.0);
uniform float tint_var = 0.12;         // per-piece brightness/hue variation
uniform float normal_strength = 1.0;
uniform float rough_mul = 1.0;
uniform float anti_tile = 1.0;         // 0 = off
uniform float metal = 0.0;
uniform vec3 grime_color : source_color = vec3(0.16, 0.13, 0.1);
uniform float grime = 0.75;
uniform vec3 moss_color : source_color = vec3(0.2, 0.26, 0.09);
uniform float moss = 0.5;
uniform float streaks = 0.5;
uniform float edge_wear = 0.0;          // lighter worn edges (wood, stone)
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec2 rot(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

void fragment() {
	vec2 uv = UV * uv_scale;
	// world noise at a few scales
	float n1 = texture(noise_tex, wpos.xz * 0.013 + wpos.y * 0.009).r;
	float n2 = texture(noise_tex, (wpos.xz + wpos.yy * vec2(0.7, -0.4)) * 0.11).r;
	float n3 = texture(noise_tex, vec2(wpos.x + wpos.z, wpos.y * 0.25) * 0.35).r;

	// anti-tiling: a second sample, shifted and rotated, mixed in by the noise
	vec2 uv2 = rot(uv, 0.0) * 0.73 + vec2(0.31, 0.57) + COLOR.b * 3.1;
	float m = smoothstep(0.38, 0.62, n1) * anti_tile;
	vec4 a1 = texture(albedo_tex, uv);
	vec4 a2 = texture(albedo_tex, uv2);
	vec3 alb = mix(a1.rgb, a2.rgb, m);
	vec3 nm1 = texture(normal_tex, uv).rgb;
	vec3 nm2 = texture(normal_tex, uv2).rgb;
	vec3 nmap = mix(nm1, nm2, m);
	vec3 orm = has_orm ? mix(texture(orm_tex, uv).rgb, texture(orm_tex, uv2).rgb, m) : vec3(1.0, 0.85, 0.0);

	// per-piece and large scale tint
	float pv = COLOR.b - 0.5;
	alb *= tint * (1.0 + pv * tint_var * 2.0) * mix(0.86, 1.1, n1);
	alb *= mix(vec3(1.0), vec3(1.04, 1.0, 0.94), clamp(pv * 2.0 + 0.5, 0.0, 1.0) * tint_var * 4.0);

	vec3 wn = normalize(wnrm);
	float weather = COLOR.a;
	float rough = orm.g * rough_mul;
	float occl = orm.r * COLOR.r;
	float cavity = clamp(1.0 - (a1.r + a1.g + a1.b) * 0.33, 0.0, 1.0);   // darker texels = cracks

	// rain streaks running down vertical faces
	float vert = 1.0 - abs(wn.y);
	float st = texture(noise_tex, vec2((wpos.x + wpos.z) * 0.9 + n2 * 0.4, wpos.y * 0.04)).r;
	st = smoothstep(0.55, 0.8, st) * vert * streaks * weather;
	alb = mix(alb, alb * vec3(0.62, 0.6, 0.56), st * 0.7);
	rough = mix(rough, rough * 0.8, st);

	// ground grime and damp at the base
	float g = COLOR.g * grime * weather;
	g = smoothstep(0.0, 1.0, g * (0.65 + n2 * 0.7));
	alb = mix(alb, grime_color * (0.7 + 0.6 * n3), g * 0.8);
	rough = mix(rough, 0.95, g * 0.5);

	// moss: on up-facing surfaces and the damp base, in noisy patches, deeper in cracks
	float up = smoothstep(0.35, 0.9, wn.y);
	float mm = max(up * 0.9, COLOR.g * 0.6) * moss * weather;
	mm *= smoothstep(0.42, 0.7, n2 + cavity * 0.35 + (n1 - 0.5) * 0.4);
	vec3 mc = moss_color * mix(0.7, 1.3, n3);
	alb = mix(alb, mc, clamp(mm * 1.4, 0.0, 0.92));
	rough = mix(rough, 0.95, mm);

	// worn edges: lighter on chamfers (vertex occlusion < 1 marks them)
	float edge = smoothstep(0.97, 0.88, COLOR.r) * edge_wear;
	alb = mix(alb, alb * 1.35, edge);

	ALBEDO = alb;
	NORMAL_MAP = nmap;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	METALLIC = metal * orm.b;
	AO = occl;
	AO_LIGHT_AFFECT = 0.35;
	SPECULAR = 0.4;
	if (emission_energy > 0.0) {
		EMISSION = emission_color * emission_energy;
	}
}
