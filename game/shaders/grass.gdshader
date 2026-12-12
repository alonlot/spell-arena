// Grass clumps: wind, normals that follow the ground, color that matches the terrain,
// and a shrink near the far edge so there is no hard line.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley;

uniform sampler2D blade_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 base_color : source_color = vec3(0.16, 0.25, 0.07);
uniform vec3 tip_color : source_color = vec3(0.36, 0.44, 0.17);
uniform float fade_start = 34.0;
uniform float fade_end = 48.0;

varying float vtip;
varying vec3 wpos;

void vertex() {
	vec3 org = MODEL_MATRIX[3].xyz;
	float dist = length(org - CAMERA_POSITION_WORLD);
	float s = 1.0 - smoothstep(fade_start, fade_end, dist);
	float h = COLOR.r;
	VERTEX.y *= s;
	float t = TIME;
	float ph = org.x * 0.21 + org.z * 0.17;
	float gust = sin(t * 0.8 + org.x * 0.05 - org.z * 0.03) * 0.5 + 0.5;
	VERTEX.x += (sin(t * 2.1 + ph) * 0.06 + gust * 0.12) * h * h;
	VERTEX.z += cos(t * 1.7 + ph) * 0.05 * h * h;
	NORMAL = mix(vec3(0.0, 1.0, 0.0), NORMAL, 0.25);
	vtip = h;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec4 a = texture(blade_tex, UV);
	float macro = texture(macro_noise, wpos.xz * 0.004).r;
	vec3 base = base_color * mix(vec3(0.85, 0.92, 0.78), vec3(1.1, 1.05, 0.85), macro);
	ALBEDO = mix(base * 0.75, tip_color * mix(0.9, 1.15, macro), vtip) * a.rgb * 1.1;
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	BACKLIGHT = ALBEDO * 0.35;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	AO = mix(0.6, 1.0, vtip);
	AO_LIGHT_AFFECT = 0.5;
}
