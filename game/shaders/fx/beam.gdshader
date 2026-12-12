// Channeled beam on a cylinder (UV.y along the length, UV.x around).
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 color : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform vec4 color2 : source_color = vec4(1.0, 0.9, 0.6, 1.0);
uniform float energy = 4.0;
uniform float length_m = 10.0;
uniform float alpha = 1.0;
uniform float hot = 0.0;

void fragment() {
	float f = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float n1 = texture(noise_tex, vec2(UV.x * 2.0 + TIME * 0.6, UV.y * length_m * 0.15 - TIME * 3.5)).r;
	float n2 = texture(noise_tex, vec2(UV.x * 3.0 - TIME * 0.4, UV.y * length_m * 0.3 - TIME * 6.0)).r;
	float n = n1 * 0.6 + n2 * 0.4;
	float centre = pow(f, 2.0 + hot * 2.0);
	vec3 c = mix(color.rgb, color2.rgb, smoothstep(0.4, 0.9, n));
	c = mix(c, vec3(1.0), centre * (0.5 + hot * 0.5));
	float a = smoothstep(0.05, 0.5, f) * (0.5 + n) * alpha;
	ALBEDO = c * energy * a;
}
