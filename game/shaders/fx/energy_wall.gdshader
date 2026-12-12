// Energy barrier walls (arcane, holy, lightning, void): moving bands and a bright edge.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 color : source_color = vec4(0.7, 0.5, 1.0, 1.0);
uniform vec4 color2 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float energy = 2.0;
uniform float alpha = 1.0;
uniform vec2 scale = vec2(4.0, 2.0);

void fragment() {
	float f = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 1.5);
	float n = texture(noise_tex, UV * scale * 0.4 + vec2(0.0, -TIME * 0.35)).r;
	float bands = smoothstep(0.55, 0.6, fract(UV.y * scale.y * 3.0 - TIME * 0.8 + n * 0.6)) * 0.35;
	float edge = smoothstep(0.08, 0.0, min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y)));
	vec3 c = mix(color.rgb, color2.rgb, n * n);
	ALBEDO = c * energy * alpha * (0.15 + n * 0.35 + bands + f * 0.6 + edge * 1.5);
}
