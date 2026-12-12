// Ice (walls, ice blocks, crystals): refraction of what is behind, glossy, cold rim light.
shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(0.6, 0.85, 1.0, 1.0);
uniform float glow = 0.4;

varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	float n = texture(noise_tex, wpos.xz * 0.35 + wpos.y * 0.2).r;
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec2 off = NORMAL.xy * 0.03 + (n - 0.5) * 0.02;
	vec3 bg = textureLod(screen_tex, SCREEN_UV + off, 1.5).rgb;
	ALBEDO = vec3(0.0);
	EMISSION = bg * tint.rgb * 0.9 + tint.rgb * (f * 1.2 + glow * n * 0.5);
	ROUGHNESS = 0.05 + n * 0.15;
	METALLIC = 0.0;
	SPECULAR = 0.9;
	NORMAL_MAP = vec3(0.5 + (n - 0.5) * 0.4, 0.5, 1.0);
}
