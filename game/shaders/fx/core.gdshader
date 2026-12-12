// Projectile and summon cores. mode 0: hot (bright centre), 1: dark heart with a burning rim (void, shadow),
// 2: crystal (ice, holy), 3: turbulent (fire, chaos), 4: soft (a gentle glow with a pale centre).
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 color : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform vec4 color2 : source_color = vec4(1.0, 0.9, 0.5, 1.0);
uniform float energy = 3.0;
uniform int mode = 0;

void fragment() {
	float f = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float n = texture(noise_tex, UV * vec2(2.0, 1.0) + vec2(TIME * 0.7, -TIME * 1.3)).r;
	vec3 c;
	if (mode == 1) {
		float rim = pow(1.0 - f, 2.0);
		c = color2.rgb * rim * (1.5 + n) * 1.5 + color.rgb * 0.05;
	} else if (mode == 2) {
		float rim = pow(1.0 - f, 1.5);
		c = mix(color.rgb, vec3(1.0), pow(f, 6.0)) * (0.4 + rim * 1.2 + n * 0.3);
	} else if (mode == 3) {
		float t = clamp(f * 1.2 + (n - 0.5) * 0.8, 0.0, 1.0);
		c = mix(color.rgb, color2.rgb, t) * (0.6 + t * 1.6) + vec3(1.0) * pow(t, 6.0);
	} else if (mode == 4) {
		c = mix(color2.rgb, mix(color.rgb, vec3(1.0), 0.5), pow(f, 1.5)) * (0.25 + f * 0.9) * (0.85 + n * 0.3);
	} else {
		c = mix(color.rgb, vec3(1.0), pow(f, 3.0)) * (0.8 + f) + color2.rgb * n * 0.3;
	}
	ALBEDO = c * energy;
}
