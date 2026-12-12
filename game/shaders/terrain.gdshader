// Terrain: height and slope blended PBR layers with a baked control map,
// two-scale sampling against tiling, triplanar rock on cliffs.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D control : filter_linear, repeat_disable;        // r dirt road, g forest floor, b cobble, a meadow
uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D grass_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float map_half = 130.0;
uniform float water_y = -0.8;
uniform vec3 grass_tint = vec3(0.37, 0.58, 0.25);

varying vec3 wpos;
varying vec3 wnrm;
varying float vdist;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vdist = length(wpos - CAMERA_POSITION_WORLD);
}

// Two scales (the second rotated), mixed by a macro noise and by distance, hides repetition.
vec4 tex2(sampler2D t, vec2 uv, float m) {
	vec4 a = texture(t, uv);
	vec2 r = vec2(uv.x * 0.8 - uv.y * 0.6, uv.x * 0.6 + uv.y * 0.8);
	vec4 b = texture(t, r * 0.31 + vec2(0.37, 0.11));
	return mix(a, b, m);
}

float hb(float w, float h, float k) { // height-based blend weight
	return clamp(w * 2.0 - 1.0 + h * k, 0.0, 1.0);
}

void fragment() {
	vec2 cuv = (wpos.xz + map_half) / (2.0 * map_half);
	vec4 c = texture(control, cuv);
	float macro = texture(macro_noise, wpos.xz * 0.004).r;
	float macro2 = texture(macro_noise, wpos.xz * 0.021 + 0.5).r;
	// far ground leans on the larger scale so tiling does not show
	float m = clamp(smoothstep(0.35, 0.65, macro2) * 0.7 + smoothstep(18.0, 70.0, vdist) * 0.75, 0.0, 1.0);
	vec2 uv = wpos.xz / 3.0;
	float macro3 = texture(macro_noise, wpos.xz * 0.05 + 0.21).r;

	// the grass texture is busy: pull it toward its mean color, more with distance
	vec3 gavg = textureLod(grass_a, vec2(0.5), 12.0).rgb;
	float far = smoothstep(10.0, 60.0, vdist);
	vec3 col = mix(gavg, tex2(grass_a, uv, m).rgb, mix(0.7, 0.3, far)) * grass_tint;
	vec3 nrm = tex2(grass_n, uv, m).rgb;
	float rough = 0.95;
	// dry meadow patches and large scale color variation
	col *= mix(vec3(0.8, 0.95, 0.75), vec3(1.12, 1.05, 0.8), macro);
	col = mix(col, col * vec3(1.35, 1.15, 0.9), c.a * 0.6);

	// muddy, leaf-littered patches in the meadows, more near woods and on paths' edges
	vec4 ma = tex2(mud_a, uv * 0.9, m);
	float mw = smoothstep(0.62, 0.78, macro3 + c.g * 0.25 + c.r * 0.2 - c.a * 0.3 + (ma.r - 0.5) * 0.3);
	col = mix(col, ma.rgb * 0.9, mw * 0.85);
	nrm = mix(nrm, tex2(mud_n, uv * 0.9, m).rgb, mw * 0.85);

	vec4 fa = tex2(forest_a, uv * 0.8, m);
	float fw = hb(c.g, fa.r, 0.8);
	col = mix(col, fa.rgb * vec3(0.62, 0.6, 0.5), fw);
	nrm = mix(nrm, tex2(forest_n, uv * 0.8, m).rgb, fw);

	vec4 da = tex2(dirt_a, uv * 0.9, m);
	float dw = hb(c.r, 1.0 - da.r, 0.9);
	col = mix(col, da.rgb, dw);
	nrm = mix(nrm, tex2(dirt_n, uv * 0.9, m).rgb, dw);

	vec4 ca = texture(cobble_a, uv * 0.75);
	float cw = hb(c.b, ca.r, 0.7);
	col = mix(col, ca.rgb, cw);
	nrm = mix(nrm, texture(cobble_n, uv * 0.75).rgb, cw);
	rough = mix(rough, 0.85, cw);

	// sand and lake bed near the water line
	float h = wpos.y;
	vec4 sa = tex2(sand_a, uv, m);
	float sw = 1.0 - smoothstep(water_y + 0.3, water_y + 1.1, h + (sa.r - 0.5) * 0.6);
	col = mix(col, sa.rgb * mix(1.0, 0.55, smoothstep(water_y, water_y - 2.0, h)), sw);
	nrm = mix(nrm, tex2(sand_n, uv, m).rgb, sw);
	// wet band at the water line
	float wet = 1.0 - smoothstep(water_y + 0.05, water_y + 0.6, h);
	col *= mix(1.0, 0.62, wet);
	rough = mix(rough, 0.35, wet * step(water_y - 0.05, h));

	// triplanar rock on steep slopes and high ground
	vec3 an = abs(wnrm);
	an = pow(an, vec3(4.0));
	an /= (an.x + an.y + an.z);
	vec3 rx = mix(texture(rock_a, wpos.zy / 6.0).rgb, texture(rock_a, wpos.zy / 17.0).rgb, 0.5);
	vec3 ry = mix(texture(rock_a, wpos.xz / 6.0).rgb, texture(rock_a, wpos.xz / 17.0).rgb, 0.5);
	vec3 rz = mix(texture(rock_a, wpos.xy / 6.0).rgb, texture(rock_a, wpos.xy / 17.0).rgb, 0.5);
	vec3 rock = rx * an.x + ry * an.y + rz * an.z;
	float rl = dot(rock, vec3(0.3, 0.55, 0.15));
	rock = mix(vec3(rl), rock, 0.45) * vec3(1.02, 1.0, 1.0) * mix(0.7, 1.25, macro);
	// strata and big tonal patches so mountain faces are not one flat grey
	float strata = sin(h * 0.55 + macro2 * 6.0 + wpos.x * 0.03) * 0.5 + 0.5;
	rock *= mix(0.78, 1.12, strata) * mix(0.75, 1.15, macro3);
	rock = mix(rock, rock * vec3(0.85, 0.78, 0.7), smoothstep(0.55, 0.8, macro2) * 0.6);
	// vertical gullies and tonal streaks down the mountain faces
	float gully = texture(macro_noise, vec2((wpos.x + wpos.z) * 0.021, h * 0.0035 + macro * 0.1)).r;
	rock *= mix(0.55, 1.2, smoothstep(0.3, 0.72, gully));
	// dark crevices from the texture itself
	rock *= mix(0.65, 1.1, smoothstep(0.08, 0.35, rl));
	float slope = 1.0 - wnrm.y;
	float rw = smoothstep(0.2, 0.34, slope + (macro2 - 0.5) * 0.12);
	rw = max(rw, smoothstep(22.0, 30.0, h + macro * 6.0));
	// moss on the gentler rock and in the woods
	float rmoss = smoothstep(0.5, 0.75, macro2 + wnrm.y * 0.4 + c.g * 0.2 - 0.3) * (1.0 - smoothstep(20.0, 34.0, h));
	rock = mix(rock, vec3(0.16, 0.2, 0.08) * mix(0.8, 1.2, macro3), rmoss * 0.55);
	col = mix(col, rock * vec3(0.95, 0.93, 0.9), rw);
	nrm = mix(nrm, texture(rock_n, (an.y > 0.5 ? wpos.xz : (an.x > an.z ? wpos.zy : wpos.xy)) / 6.0).rgb, rw);
	rough = mix(rough, 0.8, rw);

	// snow on the peaks, on flatter parts first
	float snoww = smoothstep(46.0, 52.0, h + macro * 8.0 + wnrm.y * 6.0 - 4.0);
	col = mix(col, texture(snow_a, uv * 0.6).rgb, snoww);
	rough = mix(rough, 0.55, snoww);

	ALBEDO = col;
	NORMAL_MAP = nrm;
	NORMAL_MAP_DEPTH = 1.0;
	ROUGHNESS = rough;
	SPECULAR = 0.35;
}
