// Trails and lightning bolts. UV.x = 0 at the head and 1 at the tail; UV.y across (0..1).
// Vertex color: rgb tint, a = fade.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float energy = 3.0;
uniform float core = 0.35;
uniform float scroll = 2.0;
uniform float wisps = 0.6;

void fragment() {
	float across = abs(UV.y - 0.5) * 2.0;
	float n = texture(noise_tex, vec2(UV.x * 2.0 - TIME * scroll, UV.y * 0.7 + TIME * 0.2)).r;
	float body = smoothstep(1.0, 0.2, across + (n - 0.5) * wisps);
	float hot = smoothstep(core, 0.0, across);
	float fade = COLOR.a * smoothstep(1.0, 0.6, UV.x);
	ALBEDO = (COLOR.rgb * body + vec3(1.0) * hot * 0.8) * energy * fade;
}
