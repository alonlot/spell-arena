// Procedural magic circle: rings, a star, and a band of glyphs. Drawn on a flat or draped mesh
// with UV 0..1. Animated: rings turn, glyphs pulse, "grow" draws it in from the center.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec4 color : source_color = vec4(0.7, 0.4, 1.0, 1.0);
uniform vec4 color2 : source_color = vec4(1.0, 0.8, 1.0, 1.0);
uniform float energy = 3.0;
uniform float alpha = 1.0;
uniform float grow = 1.0;
uniform float spin = 0.4;
uniform float points = 5.0;
uniform float seed = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7)) + seed * 17.0) * 43758.5453); }

float ring(float r, float at, float w) { return smoothstep(w, 0.0, abs(r - at)); }

float seg(vec2 p, vec2 a, vec2 b, float w) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return smoothstep(w, 0.0, length(pa - ba * h));
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	if (r > 1.0 || r > grow * 1.05) discard;
	float a = atan(p.y, p.x);
	float t = TIME * spin;
	float v = 0.0;
	v += ring(r, 0.97, 0.018) + ring(r, 0.90, 0.010) + ring(r, 0.66, 0.012) + ring(r, 0.60, 0.007) * 0.8;
	// glyph band between 0.68 and 0.88, turning
	float ga = a + t;
	float cells = 28.0;
	float ci = floor((ga / 6.2831853 + 0.5) * cells);
	float cf = fract((ga / 6.2831853 + 0.5) * cells);
	float rr = (r - 0.70) / 0.16;
	if (rr > 0.0 && rr < 1.0 && cf > 0.15 && cf < 0.85) {
		vec2 g = vec2((cf - 0.15) / 0.7, rr);
		float h = hash(vec2(ci, 1.0));
		float m = 0.0;
		m += step(0.5, hash(vec2(ci, 2.0))) * smoothstep(0.12, 0.0, abs(g.x - 0.5));
		m += step(0.4, hash(vec2(ci, 3.0))) * smoothstep(0.1, 0.0, abs(g.y - (0.25 + 0.5 * h)));
		m += step(0.6, hash(vec2(ci, 4.0))) * smoothstep(0.1, 0.0, abs(g.x - g.y));
		m += step(0.7, hash(vec2(ci, 5.0))) * smoothstep(0.12, 0.0, abs(length(g - 0.5) - 0.3));
		v += clamp(m, 0.0, 1.0) * (0.75 + 0.25 * sin(TIME * 3.0 + ci));
	}
	// star polygon inside, turning the other way
	float sa = -t * 0.7;
	float n = max(3.0, points);
	for (int i = 0; i < 12; i++) {
		if (float(i) >= n) break;
		float a0 = sa + float(i) / n * 6.2831853;
		float a1 = sa + mod(float(i) + 2.0, n) / n * 6.2831853;
		v += seg(p, vec2(cos(a0), sin(a0)) * 0.6, vec2(cos(a1), sin(a1)) * 0.6, 0.012) * 0.9;
	}
	v += ring(r, 0.18, 0.02) + smoothstep(0.1, 0.0, r) * 0.6;
	// glow around lines
	float glow = smoothstep(1.0, 0.0, r) * 0.08;
	vec3 c = mix(color.rgb, color2.rgb, clamp(v - 0.5, 0.0, 1.0));
	float edge = smoothstep(grow * 1.05, grow * 0.9, r);
	ALBEDO = c * (v + glow) * energy * alpha * edge;
}
