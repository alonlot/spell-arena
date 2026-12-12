// The visible cone of a "spot" light spell: light in dusty air. Brightest near the hand, fading
// along the cone and at its silhouette, with slow drifting dust. Additive and soft where it meets the ground.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec4 color : source_color = vec4(1.0, 0.95, 0.8, 1.0);
uniform float energy = 0.5;
uniform float alpha = 1.0;

void fragment() {
	// UV.y: 0 at the narrow top (the hand), 1 at the wide end
	float along = UV.y;
	float facing = abs(dot(NORMAL, VIEW));
	float n = texture(noise_tex, vec2(UV.x * 3.0 + TIME * 0.03, along * 1.5 - TIME * 0.05)).r;
	float body = pow(facing, 2.5) * pow(1.0 - along, 1.8) * (0.6 + 0.8 * n);
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float soft = clamp((-v.z / v.w + VERTEX.z) / 1.0, 0.0, 1.0);
	ALBEDO = color.rgb * body * energy * alpha * soft;
}
