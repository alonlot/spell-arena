// Shield bubble: hex cells, fresnel rim, ripples from hits.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec4 color : source_color = vec4(0.5, 0.85, 1.0, 1.0);
uniform float energy = 2.0;
uniform float alpha = 1.0;
uniform vec3 hit_dir = vec3(0.0, 0.0, 1.0);
uniform float hit_t = 10.0;

float hexd(vec2 p) {
	p = abs(p);
	return max(dot(p, normalize(vec2(1.0, 1.732))), p.x);
}

void fragment() {
	float f = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	vec2 uv = UV * vec2(24.0, 12.0);
	vec2 r = vec2(1.0, 1.732);
	vec2 h = r * 0.5;
	vec2 a = mod(uv, r) - h;
	vec2 b = mod(uv - h, r) - h;
	vec2 g = dot(a, a) < dot(b, b) ? a : b;
	float cell = smoothstep(0.42, 0.5, hexd(g));
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float d = acos(clamp(dot(n, normalize(hit_dir)), -1.0, 1.0));
	float wave = smoothstep(0.25, 0.0, abs(d - hit_t * 4.0)) * exp(-hit_t * 3.0) * 3.0;
	float pulse = 0.85 + 0.15 * sin(TIME * 2.5 + UV.y * 20.0);
	ALBEDO = color.rgb * energy * alpha * (f * pulse + cell * 0.18 * (0.5 + f) + wave + 0.03);
}
