// Banners and flags: a waving cloth on a quad. UV.y = 0 at the top edge.
shader_type spatial;
render_mode cull_disabled, diffuse_burley;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.75, 0.12, 0.1);
uniform bool hanging = true;   // true: fixed at the top; false: fixed at the pole (UV.x = 0)
uniform float strength = 0.18;
uniform float glow = 0.0;     // flags in capture the flag: the cloth glows a little in its team color

void vertex() {
	vec3 org = MODEL_MATRIX[3].xyz;
	float free = hanging ? UV.y : UV.x;
	float ph = org.x * 0.3 + org.z * 0.2;
	float w = sin(TIME * 2.3 + free * 5.0 + ph) * 0.6 + sin(TIME * 3.7 + free * 9.0 + ph) * 0.4;
	VERTEX.z += w * strength * free;
	if (!hanging) {
		VERTEX.y -= free * free * 0.15;
	}
}

void fragment() {
	vec3 t = texture(albedo_tex, UV * vec2(1.0, 2.0)).rgb;
	if (glow > 0.0) {
		t = vec3(dot(t, vec3(0.3, 0.59, 0.11)));   // team flags: only the weave of the fabric, the color is the team's
	}
	vec3 c = t * tint * 1.6;
	// a simple gold border
	float edge = step(UV.x, 0.06) + step(0.94, UV.x) + (hanging ? step(0.95, UV.y) : step(UV.y, 0.05) + step(0.95, UV.y));
	ALBEDO = mix(c, vec3(0.8, 0.6, 0.25), clamp(edge, 0.0, 1.0));
	ROUGHNESS = 0.85;
	BACKLIGHT = ALBEDO * 0.4;
	EMISSION = c * glow * (1.0 - clamp(edge, 0.0, 1.0));
}
