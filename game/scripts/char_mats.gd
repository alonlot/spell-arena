class_name CharMats
## Materials for the skinned characters, weapons and dummies. The glb files carry only material
## names (c_steel, c_robe, ...); apply() swaps them for PBR materials made from the tiling textures in
## assets/textures/chars (metric UVs: one UV unit is one metre). Tinted cloth gets its own copy.

const TEX := "res://assets/textures/chars/%s_%s.jpg"
const WTEX := "res://assets/src/textures/%s/%s_%s.jpg"
## Cloth is drawn from both sides (open robes, capes and sleeves).
const CLOTH := ["c_robe", "c_robe_trim", "c_tabard", "c_trim", "c_cape", "c_hat", "c_dark_cloth", "c_plume", "c_beard", "c_beard_white",
	"c_beard_dark", "c_fur", "c_straw",
	"c_rag", "c_rag_red", "c_lich_robe", "c_lich_trim", "c_hood", "c_leaf", "c_socket", "c_ear_in", "c_bat_skin"]

static var _cache := {}
static var _tex := {}


static func tex(path: String) -> Texture2D:
	if _tex.has(path):
		return _tex[path]
	var t: Texture2D = load(path) if ResourceLoader.exists(path) else null
	_tex[path] = t
	return t


static func pbr(set_name: String, tile_m: float, tint := Color.WHITE, rough := -1.0, metal := -1.0, world_set := false) -> ORMMaterial3D:
	var m := ORMMaterial3D.new()
	var f := (WTEX % [set_name, set_name, "%s"]) if world_set else (TEX % [set_name, "%s"])
	m.albedo_texture = tex(f % "diff")
	m.albedo_color = tint
	var n := tex(f % "nor_gl")
	if n:
		m.normal_enabled = true
		m.normal_texture = n
	var arm := tex(f % "arm")
	if arm:
		m.orm_texture = arm
	if rough >= 0.0:
		m.roughness = rough
	if metal >= 0.0:
		m.metallic = metal
	m.uv1_scale = Vector3.ONE / tile_m
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func plain(c: Color, rough := 0.8, metal := 0.0, emit := Color.BLACK, energy := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = emit
		m.emission_energy_multiplier = energy
	return m


static func get_mat(mat_name: String) -> Material:
	if _cache.has(mat_name):
		return _cache[mat_name]
	var m: Material = _make(mat_name)
	if m is BaseMaterial3D and CLOTH.has(mat_name):
		(m as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	_cache[mat_name] = m
	return m


static func _make(mat_name: String) -> Material:
	match mat_name:
		"c_steel": return pbr("steel", 0.45, Color(1, 1, 1), -1.0, 1.0)
		"c_dark_steel": return pbr("dark_steel", 0.4, Color(1, 1, 1), -1.0, 1.0)
		"c_mail": return pbr("mail", 0.05, Color(0.9, 0.9, 0.92), -1.0, -1.0)
		"c_tabard": return pbr("wool", 0.35, Color(0.6, 0.1, 0.08))
		"c_trim": return pbr("linen", 0.3, Color(0.9, 0.75, 0.35))
		"c_cape": return pbr("wool", 0.4, Color(0.45, 0.07, 0.06))
		"c_plume": return pbr("velvet", 0.2, Color(0.7, 0.08, 0.06))
		"c_robe": return pbr("wool", 0.4, Color(0.3, 0.2, 0.55))
		"c_robe_trim": return pbr("linen", 0.25, Color(0.85, 0.65, 0.3))
		"c_hat": return pbr("wool", 0.4, Color(0.3, 0.2, 0.55))
		"c_dark_cloth": return pbr("wool", 0.35, Color(0.16, 0.13, 0.12))
		"c_leather": return pbr("leather", 0.3, Color(0.85, 0.75, 0.7))
		"c_fur": return pbr("wool", 0.12, Color(0.75, 0.68, 0.6), 1.0)
		"c_skin": return skin(false)
		"c_face": return skin(true)
		"c_beard": return hair(Color(0.78, 0.76, 0.72))
		"c_beard_white": return hair(Color(1.0, 0.99, 0.95))
		"c_beard_dark": return hair(Color(0.4, 0.3, 0.22))
		"c_eye": return plain(Color(0.25, 0.45, 0.6), 0.15, 0.0, Color(0.5, 0.9, 1.0), 0.8)
		"c_gem": return plain(Color(0.4, 0.8, 1.0), 0.1, 0.0, Color(0.4, 0.8, 1.0), 2.5)
		"c_brass": return plain(Color(0.86, 0.64, 0.33), 0.3, 1.0)
		"c_visor": return plain(Color(0.015, 0.015, 0.015), 0.8)
		"c_wood": return pbr("medieval_wood", 0.6, Color(0.8, 0.65, 0.5), -1.0, -1.0, true)
		"c_burlap": return pbr("burlap", 0.35, Color(1, 0.95, 0.85))
		"c_straw": return pbr("thatch_roof_angled", 0.4, Color(1.1, 0.95, 0.6), -1.0, -1.0, true)
		"c_rope": return plain(Color(0.55, 0.45, 0.3), 0.9)
		"c_thread": return plain(Color(0.08, 0.06, 0.05), 0.9)
		"c_blade": return pbr("steel", 0.25, Color(1.1, 1.1, 1.15), 0.22, 0.85)
		"c_iron": return pbr("dark_steel", 0.3, Color(1, 1, 1), -1.0, 1.0)
		"c_grip": return pbr("leather", 0.12, Color(0.55, 0.4, 0.32))
		"c_staff_wood": return pbr("medieval_wood", 0.5, Color(0.75, 0.55, 0.4), -1.0, -1.0, true)
		"c_bowstring": return plain(Color(0.85, 0.8, 0.7), 0.9)
		# creatures (tools/blender/make_creatures.py)
		"c_bone": return pbr("white_plaster_rough_01", 0.22, Color(0.93, 0.87, 0.74), 0.62, 0.0, true)
		"c_bone_dark": return pbr("white_plaster_rough_01", 0.22, Color(0.62, 0.56, 0.47), 0.6, 0.0, true)
		"c_socket": return plain(Color(0.015, 0.012, 0.01), 0.95)
		"c_soul": return plain(Color(0.4, 0.9, 1.0), 0.3, 0.0, Color(0.4, 0.9, 1.0), 7.0)
		"c_soul_red": return plain(Color(1.0, 0.35, 0.1), 0.3, 0.0, Color(1.0, 0.35, 0.1), 7.0)
		"c_tooth": return plain(Color(0.86, 0.8, 0.64), 0.4)
		"c_rust": return pbr("metal_plate", 0.5, Color(0.62, 0.4, 0.27), 0.78, 0.35, true)
		"c_rag": return pbr("burlap", 0.35, Color(0.62, 0.55, 0.44))
		"c_rag_red": return pbr("wool", 0.35, Color(0.38, 0.07, 0.06))
		"c_lich_robe": return pbr("wool", 0.4, Color(0.17, 0.1, 0.24))
		"c_lich_trim": return pbr("linen", 0.3, Color(0.6, 0.45, 0.2))
		"c_gold": return plain(Color(0.88, 0.66, 0.3), 0.3, 1.0)
		"c_flesh": return pbr("white_plaster_rough_01", 0.3, Color(0.6, 0.63, 0.52), 0.6, 0.0, true)
		"c_flesh_dark": return pbr("white_plaster_rough_01", 0.3, Color(0.36, 0.38, 0.3), 0.65, 0.0, true)
		"c_claw": return plain(Color(0.1, 0.08, 0.07), 0.3)
		"c_hood": return pbr("wool", 0.35, Color(0.32, 0.28, 0.22))
		"c_wraith": return wraith_cloth(Color(0.05, 0.06, 0.09), Color(0.35, 0.75, 1.0))
		"c_stone": return stone(Color(1, 1, 1), Color(1.0, 0.45, 0.12), 1.8)
		"c_stone_eye": return plain(Color(1.0, 0.55, 0.2), 0.3, 0.0, Color(1.0, 0.5, 0.15), 6.0)
		"c_bark": return pbr("bark_brown_02", 0.7, Color(0.92, 0.85, 0.78), -1.0, -1.0, true)
		"c_moss": return pbr("mossy_rock", 0.6, Color(0.55, 0.85, 0.4), 0.95, 0.0, true)
		"c_wood_eye": return plain(Color(0.9, 1.0, 0.45), 0.3, 0.0, Color(0.85, 1.0, 0.35), 5.0)
		# beasts (tools/blender/make_beasts.py)
		"c_wolf_fur": return fur(Color(0.2, 0.18, 0.16), Color(0.5, 0.45, 0.38), false)
		"c_wolf_tuft": return fur(Color(0.2, 0.18, 0.16), Color(0.5, 0.45, 0.38), true)
		"c_wolf_eye": return plain(Color(0.95, 0.62, 0.15), 0.15, 0.0, Color(1.0, 0.55, 0.1), 1.6)
		"c_nose": return plain(Color(0.03, 0.028, 0.026), 0.3)
		"c_gum": return plain(Color(0.4, 0.09, 0.09), 0.45)
		"c_ear_in": return plain(Color(0.33, 0.24, 0.21), 0.85)
		"c_chitin": return pbr("leather", 0.12, Color(0.2, 0.15, 0.12), 0.36)
		"c_chitin_band": return pbr("leather", 0.12, Color(0.55, 0.28, 0.14), 0.45)
		"c_spider_hair": return plain(Color(0.12, 0.09, 0.07), 0.9)
		"c_spider_eye": return plain(Color(0.02, 0.015, 0.015), 0.04, 0.0, Color(0.6, 0.05, 0.02), 0.5)
		"c_abd": return abdomen(Color(0.16, 0.12, 0.1), Color(0.62, 0.22, 0.08), 0.0)
		"c_bat_fur": return fur(Color(0.2, 0.15, 0.12), Color(0.36, 0.28, 0.22), true)
		"c_bat_skin": return pbr("leather", 0.1, Color(0.42, 0.3, 0.27), 0.6)
		"c_bat_eye": return plain(Color(0.3, 0.02, 0.02), 0.05, 0.0, Color(1.0, 0.1, 0.05), 1.2)
		"c_membrane":
			var mm := pbr("leather", 0.25, Color(0.3, 0.2, 0.18), 0.65)
			mm.cull_mode = BaseMaterial3D.CULL_DISABLED
			mm.backlight_enabled = true
			mm.backlight = Color(0.45, 0.12, 0.08)
			return mm
		"c_leaf":
			var lm := StandardMaterial3D.new()
			lm.albedo_texture = load("res://assets/textures/leaf_cluster.png")
			lm.albedo_color = Color(0.75, 0.9, 0.6)
			lm.alpha_scissor_threshold = 0.45
			lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			lm.roughness = 0.8
			return lm
	return null


## Skin of the wizards. face: the painted face (tools/make_face_textures.py, planar UVs on the head);
## otherwise plain skin in the same tone (hands, neck, the back of the head). A soft rim and a warm
## backlight stand in for light scattering under the skin.
static func skin(face: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	if face:
		m.albedo_texture = tex(TEX % ["face", "diff"])
		var n := tex(TEX % ["face", "nor_gl"])
		if n:
			m.normal_enabled = true
			m.normal_texture = n
			m.normal_scale = 0.7
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	else:
		m.albedo_color = Color8(186, 128, 98)
	m.roughness = 0.62
	m.rim_enabled = true
	m.rim = 0.25
	m.rim_tint = 0.7
	m.backlight_enabled = true
	m.backlight = Color(0.32, 0.1, 0.05)
	return m


## Beards and brows: strands clumped into locks (tools/make_face_textures.py), tinted grey, white or
## brown. The beard's UVs are metric (one unit is one metre).
static func hair(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex(TEX % ["hair", "diff"])
	m.albedo_color = c
	var n := tex(TEX % ["hair", "nor_gl"])
	if n:
		m.normal_enabled = true
		m.normal_texture = n
	m.roughness = 0.78
	m.uv1_scale = Vector3(1.0 / 0.06, 1.0 / 0.12, 1.0)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.rim_enabled = true
	m.rim = 0.3
	m.rim_tint = 0.3
	return m


## Material swaps for a creature body: tint and trim colors pick the glow of eyes and cracks.
static func creature_overrides(kind: String, tint: Color, trim: Color) -> Dictionary:
	var over := {}
	if trim != Color.WHITE:
		over["c_soul"] = plain(trim, 0.3, 0.0, trim, 7.0)
		over["c_soul_red"] = plain(trim, 0.3, 0.0, trim, 7.0)
		over["c_stone_eye"] = plain(trim, 0.3, 0.0, trim, 6.0)
		over["c_wood_eye"] = plain(trim, 0.3, 0.0, trim, 5.0)
	if kind == "golem":
		over["c_stone"] = stone(tint, trim if trim != Color.WHITE else Color(1.0, 0.45, 0.12), 1.8)
	if kind == "wraith" and trim != Color.WHITE:
		over["c_wraith"] = wraith_cloth(tint, trim)
	if kind == "lich" and tint != Color.WHITE:
		var r: BaseMaterial3D = (get_mat("c_lich_robe") as BaseMaterial3D).duplicate()
		r.albedo_color = tint
		over["c_lich_robe"] = r
	return over


## Rusts the steel of a model (a skeleton's old shield).
static func rust(node: Node) -> void:
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_overlay = _rust_overlay()


static func _rust_overlay() -> Material:
	if _cache.has("_rust_overlay"):
		return _cache["_rust_overlay"]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.35, 0.18, 0.08, 0.55)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.9
	_cache["_rust_overlay"] = m
	return m


const STONE_SHADER := """shader_type spatial;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec4 crack_color : source_color = vec4(1.0, 0.45, 0.12, 1.0);
uniform float crack_energy = 2.5;
uniform float moss = 0.6;
uniform float tile = 2.2;
vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}
// distance to the nearest Voronoi cell border: thin glowing cracks
float cracks(vec2 x) {
	vec2 n = floor(x);
	vec2 f = fract(x);
	vec2 mg, mr;
	float md = 8.0;
	for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
		vec2 g = vec2(float(i), float(j));
		vec2 r = g + hash2(n + g) - f;
		float d = dot(r, r);
		if (d < md) { md = d; mr = r; mg = g; }
	}
	md = 8.0;
	for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
		vec2 g = mg + vec2(float(i), float(j));
		vec2 r = g + hash2(n + g) - f;
		if (dot(mr - r, mr - r) > 0.00001) md = min(md, dot(0.5 * (mr + r), normalize(r - mr)));
	}
	return md;
}
void fragment() {
	vec2 uv = UV * tile;
	vec3 al = texture(albedo_tex, uv).rgb * tint.rgb;
	vec3 wn = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float up = smoothstep(0.45, 0.9, wn.y) * moss;
	float mn = texture(moss_tex, uv * 1.7).g;
	float mk = clamp(up * (0.6 + mn), 0.0, 1.0);
	al = mix(al, texture(moss_tex, uv * 1.3).rgb * vec3(0.55, 0.8, 0.4), mk);
	float c = cracks(UV * 1.7 + vec2(0.37, 0.11));
	float m = 0.5 + 0.5 * sin(UV.x * 2.3 + 1.0) * sin(UV.y * 1.9 + 0.4);
	float glow = (1.0 - smoothstep(0.006, 0.03, c)) * smoothstep(0.35, 0.75, m);
	float pulse = 0.75 + 0.25 * sin(TIME * 2.2 + UV.x * 5.0 + UV.y * 3.0);
	ALBEDO = mix(al, al * 0.2, glow * (1.0 - mk));
	NORMAL_MAP = texture(normal_tex, uv).rgb;
	ROUGHNESS = 0.92 - 0.1 * mk;
	EMISSION = crack_color.rgb * glow * crack_energy * pulse * (1.0 - mk);
}
"""

const WRAITH_SHADER := """shader_type spatial;
render_mode blend_mix, cull_disabled, depth_prepass_alpha;
uniform vec4 base : source_color = vec4(0.05, 0.06, 0.09, 1.0);
uniform vec4 glow : source_color = vec4(0.35, 0.75, 1.0, 1.0);
uniform sampler2D noise_tex : repeat_enable;
uniform float fade = 1.0;
varying float ly;
void vertex() {
	ly = VERTEX.y;
	float k = clamp(1.2 - VERTEX.y, 0.0, 1.0);
	VERTEX += NORMAL * k * 0.035 * sin(TIME * 3.1 + VERTEX.y * 9.0 + VERTEX.x * 6.0);
	VERTEX.x += k * k * 0.05 * sin(TIME * 2.3 + VERTEX.z * 4.0);
}
void fragment() {
	float n = texture(noise_tex, UV * vec2(1.5, 0.8) + vec2(0.0, TIME * 0.12)).r;
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.0);
	ALBEDO = base.rgb * (0.45 + 0.5 * n);
	ROUGHNESS = 0.9;
	SPECULAR = 0.12;
	EMISSION = glow.rgb * (f * f * 0.3 + 0.015 * n + 0.3 * (1.0 - smoothstep(0.1, 0.6, ly)) * n * n);
	ALPHA = clamp((0.88 + 0.3 * n) * smoothstep(0.05, 0.75, ly + n * 0.35), 0.0, 1.0) * fade;
}
"""


static func stone(tint_c: Color, crack: Color, energy: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = STONE_SHADER
	m.shader = sh
	m.set_shader_parameter("albedo_tex", tex(WTEX % ["rock_face", "rock_face", "diff"]))
	m.set_shader_parameter("normal_tex", tex(WTEX % ["rock_face", "rock_face", "nor_gl"]))
	m.set_shader_parameter("moss_tex", tex(WTEX % ["mossy_rock", "mossy_rock", "diff"]))
	m.set_shader_parameter("tint", tint_c)
	m.set_shader_parameter("crack_color", crack)
	m.set_shader_parameter("crack_energy", energy)
	return m


static func wraith_cloth(base: Color, glow: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = WRAITH_SHADER
	m.shader = sh
	var nt := NoiseTexture2D.new()
	nt.seamless = true
	nt.width = 256
	nt.height = 256
	var fn := FastNoiseLite.new()
	fn.frequency = 0.02
	fn.fractal_octaves = 3
	nt.noise = fn
	m.set_shader_parameter("noise_tex", nt)
	m.set_shader_parameter("base", base)
	m.set_shader_parameter("glow", glow)
	return m


const FUR_SHADER := """shader_type spatial;
render_mode cull_back;
uniform vec3 back_col : source_color = vec3(0.34, 0.31, 0.27);
uniform vec3 belly_col : source_color = vec3(0.72, 0.66, 0.56);
uniform float tuft = 0.0;
varying vec3 mp;
varying vec3 mn;
float h3(vec3 p) { return fract(sin(dot(floor(p), vec3(12.9898, 78.233, 37.719))) * 43758.5453); }
float vn(vec3 p) {
	vec3 i = floor(p); vec3 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() { mp = VERTEX; mn = NORMAL; }
void fragment() {
	float up = smoothstep(-0.35, 0.55, mn.y);
	vec3 c = mix(belly_col, back_col, up);
	float saddle = smoothstep(0.55, 0.8, vn(mp * 4.0)) * smoothstep(0.3, 0.9, mn.y);
	c = mix(c, back_col * 0.55, saddle);
	float streak = vn(vec3(mp.x * 70.0, mp.y * 70.0, mp.z * 9.0));
	c *= 0.72 + 0.5 * streak;
	if (tuft > 0.5) { c *= mix(0.5, 1.2, UV.y); }
	ALBEDO = c;
	ROUGHNESS = 0.93;
	SPECULAR = 0.22;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = belly_col * rim * 0.06;
}
"""

const ABDOMEN_SHADER := """shader_type spatial;
uniform vec3 base_col : source_color = vec3(0.16, 0.12, 0.1);
uniform vec3 mark_col : source_color = vec3(0.62, 0.22, 0.08);
uniform float mark_emit = 0.0;
varying vec3 mp;
varying vec3 mn;
float h3(vec3 p) { return fract(sin(dot(floor(p), vec3(12.9898, 78.233, 37.719))) * 43758.5453); }
float vn(vec3 p) {
	vec3 i = floor(p); vec3 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() { mp = VERTEX; mn = NORMAL; }
void fragment() {
	vec3 p = mp / vec3(0.375, 0.35, 0.525);
	float dorsal = smoothstep(0.05, 0.45, mn.y);
	float ch = fract(-p.z * 2.6 + abs(p.x) * 2.4 + 0.3);
	float stripe = smoothstep(0.0, 0.07, ch) * (1.0 - smoothstep(0.2, 0.3, ch));
	float mid = 1.0 - smoothstep(0.3, 0.62, abs(p.x));
	float spine = 1.0 - smoothstep(0.03, 0.08, abs(p.x));
	float mark = max(stripe * mid, spine * 0.8) * dorsal * smoothstep(-0.95, -0.7, p.z) * (1.0 - smoothstep(0.55, 0.8, p.z));
	float n = vn(mp * 30.0);
	vec3 c = base_col * (0.75 + 0.5 * n);
	ALBEDO = mix(c, mark_col * (0.85 + 0.3 * n), mark);
	ROUGHNESS = mix(0.42, 0.55, mark) + n * 0.1;
	SPECULAR = 0.55;
	EMISSION = mark_col * mark * mark_emit;
}
"""


## Fur of beasts: a darker back, a lighter belly, streaks; tuft cards darken at the roots.
static func fur(back: Color, belly: Color, tuft: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var key := "_fur_shader"
	if not _cache.has(key):
		var sh := Shader.new()
		sh.code = FUR_SHADER
		_cache[key] = sh
	m.shader = _cache[key]
	m.set_shader_parameter("back_col", back)
	m.set_shader_parameter("belly_col", belly)
	m.set_shader_parameter("tuft", 1.0 if tuft else 0.0)
	if tuft:
		m.render_priority = 0
		m.shader = _fur_tuft_shader()
	return m


static func _fur_tuft_shader() -> Shader:
	var key := "_fur_tuft_shader"
	if not _cache.has(key):
		var sh := Shader.new()
		sh.code = FUR_SHADER.replace("render_mode cull_back;", "render_mode cull_disabled;")
		_cache[key] = sh
	return _cache[key]


## A spider's abdomen: chevrons and a line along the back (mark_emit > 0 makes them glow).
static func abdomen(base: Color, mark: Color, emit: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var key := "_abd_shader"
	if not _cache.has(key):
		var sh := Shader.new()
		sh.code = ABDOMEN_SHADER
		_cache[key] = sh
	m.shader = _cache[key]
	m.set_shader_parameter("base_col", base)
	m.set_shader_parameter("mark_col", mark)
	m.set_shader_parameter("mark_emit", emit)
	return m


## Swap library materials on every mesh below node. overrides: material name -> Material.
static func apply(node: Node, overrides := {}) -> void:
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = mi.mesh
		if mesh == null:
			continue
		for i in mesh.get_surface_count():
			var src := mesh.surface_get_material(i)
			if src == null:
				continue
			var nm := src.resource_name
			var m: Material = overrides.get(nm, null)
			if m == null:
				m = get_mat(nm)
			if m == null:
				m = Mats.get_mat(nm)
			if m:
				mi.set_surface_override_material(i, m)


## Materials for the Blender-made weapons (their slots carry the older library names).
static func weapon_overrides() -> Dictionary:
	return {steel = get_mat("c_blade"), dark_steel = get_mat("c_iron"), gold = get_mat("c_brass"),
		leather = get_mat("c_grip"), wood = get_mat("c_staff_wood"), string = get_mat("c_bowstring")}


## A tinted copy of a library material.
static func tinted(mat_name: String, c: Color) -> Material:
	var m: Material = get_mat(mat_name)
	if m == null:
		return null
	var d: BaseMaterial3D = (m as BaseMaterial3D).duplicate()
	d.albedo_color = c
	return d
