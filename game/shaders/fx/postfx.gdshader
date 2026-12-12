// Full-screen effects driven by the game: chromatic split and radial blur on big impacts,
// a colored flash, a vignette, and less color when health is low.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float chroma = 0.0;
uniform float blur = 0.0;
uniform vec2 center = vec2(0.5);
uniform vec4 flash : source_color = vec4(1.0, 1.0, 1.0, 0.0);
uniform float vignette = 0.25;
uniform float desat = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = uv - center;
	vec3 col;
	if (blur > 0.001) {
		col = vec3(0.0);
		for (int i = 0; i < 8; i++) {
			float k = float(i) / 8.0;
			col += textureLod(screen_tex, uv - d * blur * k, 0.0).rgb;
		}
		col /= 8.0;
	} else {
		col = textureLod(screen_tex, uv, 0.0).rgb;
	}
	if (chroma > 0.0001) {
		vec2 o = d * chroma;
		col.r = textureLod(screen_tex, uv + o, 0.0).r;
		col.b = textureLod(screen_tex, uv - o, 0.0).b;
	}
	float g = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(g), desat);
	col = mix(col, flash.rgb, flash.a);
	float v = smoothstep(0.85, 0.25, length(d * vec2(1.25, 1.0)));
	col *= mix(1.0, v, vignette);
	COLOR = vec4(col, 1.0);
}
