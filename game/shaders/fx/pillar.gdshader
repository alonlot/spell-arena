// Vertical light shaft (holy, heal): bright at the base, fading up, slowly turning streaks.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 color : source_color = vec4(1.0, 0.9, 0.6, 1.0);
uniform float energy = 2.0;
uniform float alpha = 1.0;

void fragment() {
	float f = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float n = texture(noise_tex, vec2(UV.x * 3.0 + TIME * 0.2, UV.y * 1.5 - TIME * 0.8)).r;
	float up = pow(1.0 - UV.y, 1.5);
	ALBEDO = color.rgb * energy * alpha * up * (0.3 + n) * pow(f, 1.5);
}
