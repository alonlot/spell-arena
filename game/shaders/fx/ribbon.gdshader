// Trails and lightning bolts. UV.x = 0 at the head and 1 at the tail; UV.y across (0..1).
// Vertex color: rgb tint, a = fade. UV2.x: 0 = projectile trail, 1 = lightning bolt. UV2.y: wisps (0..1).
// Trails have a white-hot head that cools into the spell color and frays into wisps toward the tail.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float energy = 3.0;
uniform float core = 0.35;
uniform float scroll = 2.0;
uniform float wisps = 0.6;

void fragment() {
	float across = abs(UV.y - 0.5) * 2.0;
	float n = texture(noise_tex, vec2(UV.x * 2.0 - TIME * scroll, UV.y * 0.7 + TIME * 0.2)).r;
	if (UV2.x < 0.5) {
		float wisp = UV2.y;
		float n2 = texture(noise_tex, vec2(UV.x * 3.5 - TIME * scroll * 1.6, UV.y * 1.3 - TIME * 0.5)).r;
		float tail = UV.x;
		float fray = (n * 0.6 + n2 * 0.4 - 0.5) * (0.4 + wisp * 1.4) * (0.3 + tail);
		float body = smoothstep(1.0, 0.1, across + fray);
		float line = smoothstep(mix(0.45, 0.08, tail), 0.0, across);
		float head = smoothstep(0.4, 0.0, tail);
		// the tail cools into a deeper, more saturated color and dims, so it never washes out to white
		vec3 deep = COLOR.rgb * COLOR.rgb * 1.4;
		vec3 col = mix(mix(COLOR.rgb, deep, smoothstep(0.2, 0.8, tail)), vec3(1.0, 0.97, 0.9), head * 0.55);
		float fade = COLOR.a * pow(clamp(1.0 - tail, 0.0, 1.0), 1.2);
		float e = energy * mix(1.0, 0.5, tail);
		ALBEDO = (col * body * (0.55 + 0.45 * n2) + vec3(1.0, 0.97, 0.92) * line * (0.12 + head * 1.0)) * e * fade;
	} else {
		float body = smoothstep(1.0, 0.2, across + (n - 0.5) * wisps);
		float hot = smoothstep(core, 0.0, across);
		float fade = COLOR.a * smoothstep(1.0, 0.6, UV.x);
		ALBEDO = (COLOR.rgb * body + vec3(1.0) * hot * 0.8) * energy * fade;
	}
}
