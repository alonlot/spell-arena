// Camera-facing heat shimmer (mode 0, fire) or lens pull (mode 1, void) around a projectile.
// Bends the picture behind it; no color of its own.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
instance uniform float strength = 0.012;
instance uniform float mode = 0.0;

void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	VERTEX = c + vec3(VERTEX.xy * 2.0 * s, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float r = length(uv);
	float m = smoothstep(1.0, 0.35, r);
	vec2 off;
	if (mode < 0.5) {
		float n1 = texture(noise_tex, UV * 0.9 + vec2(0.0, TIME * 1.7)).r;
		float n2 = texture(noise_tex, UV * 1.3 + vec2(0.37 + TIME * 0.4, TIME * 1.1)).r;
		off = (vec2(n1, n2) - 0.5) * strength * m;
	} else {
		off = uv * strength * m * smoothstep(0.0, 0.5, r);
	}
	// shrink with distance: strength is in screen units
	off /= max(1.0, -VERTEX.z * 0.25);
	ALBEDO = textureLod(screen_tex, SCREEN_UV - off, 0.0).rgb;
	ALPHA = m;
}
