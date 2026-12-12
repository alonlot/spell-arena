// Trees, bushes and bark. Vertex color from the Blender scripts:
// r = sway weight, g = random phase, b = 1 on leaf cards.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_normal = false;
uniform bool leaf = true;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec2 uv_scale = vec2(1.0);
uniform float wind = 1.0;
uniform float alpha_cut = 0.45;

varying float vshade;

void vertex() {
	vec3 org = MODEL_MATRIX[3].xyz;
	float w = COLOR.r;
	float ph = COLOR.g * 6.2831;
	float t = TIME;
	float gust = 0.6 + 0.4 * sin(t * 0.31 + org.x * 0.02);
	vec3 sway = vec3(sin(t * 0.9 + org.x * 0.07 + org.z * 0.03), 0.0, cos(t * 0.73 + org.z * 0.06)) * 0.22 * w * w * gust;
	sway += COLOR.b * vec3(sin(t * 3.9 + ph + VERTEX.y), sin(t * 3.1 + ph * 1.3) * 0.6, cos(t * 3.4 + ph)) * 0.045 * w;
	VERTEX += sway * wind;
	vshade = leaf ? mix(0.66, 1.0, clamp(w * 1.4, 0.0, 1.0)) : 1.0;
}

void fragment() {
	if (leaf && !FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec4 a = texture(albedo_tex, UV * uv_scale);
	vec3 c = a.rgb * tint;
	// each leaf card gets its own small hue shift
	c *= mix(vec3(0.92, 0.97, 0.88), vec3(1.06, 1.03, 0.92), COLOR.g);
	ALBEDO = c * vshade;
	if (leaf) {
		ALPHA = a.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cut;
		BACKLIGHT = c * 0.55;
		ROUGHNESS = 0.75;
		SPECULAR = 0.3;
	} else {
		ROUGHNESS = 0.92;
		SPECULAR = 0.25;
		if (use_normal) {
			NORMAL_MAP = texture(normal_tex, UV * uv_scale).rgb;
		}
	}
}
