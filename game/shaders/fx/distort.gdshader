// Shockwave: bends what is behind it (screen refraction) with a thin bright rim.
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform vec4 color : source_color = vec4(1.0);
uniform float strength = 0.04;
uniform float alpha = 1.0;
uniform float rim = 0.6;

void fragment() {
	float f = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float bend = sin(f * 3.14159) * strength * alpha;
	vec2 off = NORMAL.xy * bend;
	vec3 bg = textureLod(screen_tex, SCREEN_UV - off, 0.0).rgb;
	ALBEDO = bg + color.rgb * pow(f, 4.0) * rim * alpha;
	ALPHA = clamp(alpha * 1.5, 0.0, 1.0) * smoothstep(0.0, 0.2, f);
}
