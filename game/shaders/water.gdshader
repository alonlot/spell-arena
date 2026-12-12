// River and lake water: refraction with depth color, fresnel, two scrolling normal maps,
// small vertex waves and shore foam.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D DEPTH_TEXTURE : hint_depth_texture, filter_linear_mipmap;
uniform sampler2D SCREEN_TEXTURE : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D wave_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wave_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.02, 0.09, 0.1);
uniform vec3 shallow_color : source_color = vec3(0.16, 0.32, 0.28);
uniform float clarity = 2.6;
uniform vec2 flow = vec2(0.6, 0.0);
uniform float light_mul = 1.0;        // scaled down at night by world.gd

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = sin(wpos.x * 0.35 + TIME * 1.3) * 0.025 + sin(wpos.z * 0.5 - TIME * 1.1) * 0.02;
	VERTEX.y += w;
}

void fragment() {
	vec2 uv = wpos.xz;
	vec3 n1 = texture(wave_a, uv * 0.045 + flow * TIME * 0.02).rgb;
	vec3 n2 = texture(wave_b, uv * 0.11 - flow.yx * TIME * 0.035 + vec2(TIME * 0.01, 0.0)).rgb;
	vec3 nm = normalize(mix(n1, n2, 0.5) * 2.0 - 1.0);
	NORMAL_MAP = nm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.55;

	float depth = textureLod(DEPTH_TEXTURE, SCREEN_UV, 0.0).r;
	vec4 up = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	up.xyz /= up.w;
	float thick = max(0.0, VERTEX.z - up.z);          // view-space water thickness
	float t = clamp(thick / clarity, 0.0, 1.0);

	vec2 off = nm.xy * 0.03 * smoothstep(0.0, 0.6, thick);
	float d2 = textureLod(DEPTH_TEXTURE, SCREEN_UV + off, 0.0).r;
	vec4 up2 = INV_PROJECTION_MATRIX * vec4((SCREEN_UV + off) * 2.0 - 1.0, d2, 1.0);
	up2.xyz /= up2.w;
	if (up2.z > VERTEX.z) off = vec2(0.0);           // do not refract things above the water
	vec3 refr = textureLod(SCREEN_TEXTURE, SCREEN_UV + off, 0.0).rgb;

	vec3 water = mix(refr * shallow_color * 2.2, deep_color * light_mul, t);
	float foam = (1.0 - smoothstep(0.0, 0.35, thick)) * smoothstep(0.35, 0.7, texture(foam_noise, uv * 0.3 + TIME * 0.03).r + 0.25);

	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = mix(vec3(0.0), vec3(0.85), foam);
	EMISSION = water * (1.0 - fres * 0.6) * (1.0 - foam);
	ROUGHNESS = mix(0.03, 0.6, foam);
	METALLIC = 0.0;
	SPECULAR = 0.6;
}
