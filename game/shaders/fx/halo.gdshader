// Camera-facing glow sprite with per-instance colors (one shared material for every projectile).
// mode 0: projectile halo (white-hot centre, colored halo, soft outer glow)
// mode 1: flare (muzzle flash, hit flash: halo plus a horizontal streak and rays)
// mode 2: ring (thin shock ring; "ring" grows 0..1)
// It never gets smaller than min_ang (radians on screen), so small spells still read at a distance.
// billboard 0: the quad keeps its own orientation (a ring lying on a wall or the ground).
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
instance uniform vec4 col_a : source_color = vec4(1.0, 0.5, 0.2, 1.0);
instance uniform vec4 col_b : source_color = vec4(1.0, 0.85, 0.5, 1.0);
instance uniform float energy = 1.0;
instance uniform float hot = 1.0;
instance uniform float min_ang = 0.0;
instance uniform float mode = 0.0;
instance uniform float ring = 0.5;
instance uniform float seed = 0.0;
instance uniform float billboard = 1.0;

varying float boost;
varying float vmode;

void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float dist = max(0.05, -c.z);
	float s2 = max(s, dist * min_ang);
	// a halo grown for distance gets dimmer per pixel, so it does not turn into a white blob
	boost = mix(1.0, sqrt(s / s2), 0.8);
	vmode = mode;
	if (billboard > 0.5) {
		// pulled a little toward the camera so it is not cut by the projectile body or a wall it touches
		vec3 toward = -normalize(c) * min(s2 * 0.6, dist * 0.3);
		VERTEX = c + toward + vec3(VERTEX.xy * 2.0 * s2, 0.0);
	} else {
		VERTEX = (MODELVIEW_MATRIX * vec4(VERTEX * 2.0, 1.0)).xyz;
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float r = length(uv);
	float edge = smoothstep(1.0, 0.7, r);
	vec3 c = vec3(0.0);
	float flick = 0.92 + 0.08 * sin(TIME * 37.0 + seed * 41.0) * sin(TIME * 23.0 + seed * 13.0);
	if (vmode < 0.5) {
		float core = exp(-r * r * 70.0);
		float halo = exp(-r * r * 10.0);
		float outer = exp(-r * 3.2) * (1.0 - r);
		c = vec3(1.0, 0.97, 0.92) * core * 2.4 * hot + col_a.rgb * halo * 1.1 * flick + col_b.rgb * outer * 0.45;
	} else if (vmode < 1.5) {
		float core = exp(-r * r * 30.0);
		float halo = exp(-r * r * 6.0);
		float streak = exp(-abs(uv.y) * 45.0) * exp(-abs(uv.x) * 2.2);
		float a = atan(uv.y, uv.x) + seed * 6.28;
		float rays = pow(abs(sin(a * 3.0)), 24.0) * exp(-r * 4.0);
		c = vec3(1.0, 0.96, 0.9) * core * 2.0 * hot + col_a.rgb * (halo * 1.2 + rays * 0.8) + col_b.rgb * streak * 1.4;
	} else {
		float w = mix(0.08, 0.025, ring);
		float band = exp(-pow((r - ring * 0.95) / w, 2.0));
		float inner = smoothstep(ring * 0.95, 0.0, r) * 0.15 * (1.0 - ring);
		c = mix(vec3(1.0), col_a.rgb, ring) * band * 1.6 + col_b.rgb * inner;
	}
	// soft edge where it cuts into the scene
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float scene = -v.z / v.w;
	float soft = clamp((scene + VERTEX.z) / 0.35, 0.0, 1.0);
	ALBEDO = c * edge * energy * boost * soft;
}
