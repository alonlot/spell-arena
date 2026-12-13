class_name ArchivistRig
extends Rig
## The body of the Archivist boss: a 4 m undead librarian-archmage floating above the floor, with a chained
## grimoire, a halo of orbiting pages, candles on his shoulders and a quill in his right hand.
## Model: tools/blender/make_boss_archivist.py (archivist.glb, archivist_book.glb, archivist_sockets.json).
##
## His own skeleton (71 bones: spine, long arms with fingers, 8 skirt chains, cape, stoles, bell sleeves)
## is posed by code every frame, because no shared humanoid clip fits a hunched floating body with
## 1.9 m arms: the spine and head by rotations about the body axes, the arms by two-bone IK to targets
## (the book's edges, a pointing line, the quill on the page), the cloth by springs driven by his
## motion and a slow ghostly updraft, the sleeves by gravity.
## Actions (play_clip(name, true, length), started by ArchivistAI on the host and on every client):
##   intro, read, write, show, bolt, slam, storm, chain, stagger, cast. Each one is a timeline of target
##   values (body rise, lean, twist, head, hands, the book's pose and how open it is, eye glow, halo size)
##   that the body follows through springs, so moves overshoot and settle (anticipation, impact,
##   follow-through). Hits add a recoil on top without stopping the action.
## Visual hooks the brain sets: thread_to (the read thread to a wizard's book), chain_to (the grab chain),
## show_counter(info) (the big page with the counter spell), floor_y. tip_pos() is the book (spells
## leave from its pages).

const BODY := "res://assets/models/chars/archivist.glb"
const BOOK := "res://assets/models/chars/archivist_book.glb"
const SOCKETS := "res://assets/models/chars/archivist_sockets.json"
const SHADER := "res://shaders/archivist.gdshader"
const PARCH := "res://assets/textures/boss/parchment.png"
const GLYPHS := "res://assets/textures/boss/glyphs.png"
const INK_LINES := "res://assets/textures/boss/ink_lines.png"
const WTEX := "res://assets/src/textures/%s/%s_%s.jpg"
const CTEX := "res://assets/textures/chars/%s_%s.jpg"
const INK := Color(0.37, 0.91, 1.0)          # his ink and his eyes: a cold cyan
const GOLD := Color(1.0, 0.72, 0.32)
const HALO_N := 18
const CHAIN_N := 12
const BOOK_W := 1.0
const BOOK_H := 1.32
const PAGE_Z := 0.152                        # the page surface above the cover (book space)

## Rest pose of the actions: where the book floats and how it tilts (rig space, front is -Z).
const BOOK_READ := Vector3(-1.05, 2.55, -0.85)   # chest height (its top edge stays under his chin), out at his left side: the hood and the eyes always read
const BOOK_READ_E := Vector3(-0.85, 0.9, 0.0)     # turned in and tilted up to him; from the front it is seen edge-on
const DEATH_BOOK_OPEN := 0.6                     # the fallen book lies face down, half open (a tent)
const BOOK_S := 0.68                              # the grimoire's size (book-space points scale with it)
## The wrist sits this far from the quill's tip (rig space, about).
const QUILL_GUESS := Vector3(0.07, 0.53, 0.25)

var floor_y := -INF                          ## world height of the floor under him (the brain sets it)
var thread_to := Vector3.INF                 ## world point the read thread reaches (INF = none)
var chain_to := Vector3.INF                  ## world point the grab chain reaches (INF = none)
var dormant := false                         ## before the intro: hunched over the book, eyes dark
var studying := 0.0                          ## 0..1: extra ink glow while a counter is being forged

var _skel: Skeleton3D
var _src: Node3D
var _bi := {}
var _rest_q := {}
var _rest_p := {}
var _rest_g := {}
var _ax := {}
var _len := {}
var _par := {}
var _curl := {}                              # finger bone -> [local curl axis]
var _bend_n := {}                            # "l"/"r" -> rest bend normal of the arm (skeleton space)
var _mats := {}
var _sockets := {}
var _book: Node3D
var _cov_l: Node3D
var _cov_r: Node3D
var _book_meshes: Array = []
var _flip: Array = []
var _flip_i := 0
var _write_page: MeshInstance3D
var _write_mat: ShaderMaterial
var _halo: MultiMeshInstance3D
var _halo_seed: Array = []
var _halo_gone: Array = []
var _flames: Array = []
var _flame_mat: ShaderMaterial
var _l_book: OmniLight3D
var _l_face: OmniLight3D
var _l_candle: OmniLight3D
var _l_candle2: OmniLight3D
var _eye_quads: Array = []
var _eye_mat: ShaderMaterial
var _chains: Array = []                      # [{pts, old, mm}]
var _grab: MultiMeshInstance3D
var _thread: MeshInstance3D
var _thread_mat: StandardMaterial3D
var _thread_page: MeshInstance3D
var _thread_k := 0.0
var _vp: SubViewport
var _lbl := {}
var _page: MeshInstance3D
var _page_mat: ShaderMaterial
var _page_t := -1.0
var _page_info := {}
var _quill_fix := QUILL_GUESS
var _write_tip := Vector3.ZERO
# channels: current value, velocity
var _c := {}
var _v := {}
var _t := {}
var _recoil := Vector3.ZERO
var _recoil_v := Vector3.ZERO
var _cloth := {}
var _vel_l := Vector3.ZERO
var _acc_l := Vector3.ZERO
var _arch_yaw_prev := 0.0
var _arch_yaw_rate := 0.0
var _look_y := 0.0
var _look_p := 0.0
var _flicker := 0.0
var _clip := ""
var _clip_t := 0.0
var _clip_len := 0.0
var _flip_cd := 0.0
var _death := {}
var _ok := false


func _build() -> void:
	if _built:
		return
	_built = true
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_mat.albedo_color = Color(1, 1, 1, 0)
	model = Node3D.new()
	model.rotation.y = PI          # the model faces +Z; the game faces -Z
	add_child(model)
	if not ResourceLoader.exists(BODY):
		push_warning("archivist: model missing")
		return
	_src = (load(BODY) as PackedScene).instantiate()
	model.add_child(_src)
	var sks := _src.find_children("*", "Skeleton3D", true, false)
	if sks.is_empty():
		return
	_skel = sks[0]
	_skel.reset_bone_poses()
	for i in _skel.get_bone_count():
		var nm := _skel.get_bone_name(i)
		_bi[nm] = i
		_par[i] = _skel.get_bone_parent(i)
		var r := _skel.get_bone_rest(i)
		_rest_q[i] = r.basis.get_rotation_quaternion()
		_rest_p[i] = r.origin
		_rest_g[i] = _skel.get_bone_global_rest(i)
		var gb: Basis = (_rest_g[i] as Transform3D).basis.orthonormalized()
		_ax[i] = [(gb.inverse() * Vector3.RIGHT).normalized(), (gb.inverse() * Vector3.UP).normalized(),
			(gb.inverse() * Vector3.BACK).normalized()]
	for i in _skel.get_bone_count():
		var p: int = _par[i]
		if p >= 0 and _len.get(p, 0.0) == 0.0:
			var d := (_rest_g[i] as Transform3D).origin.distance_to((_rest_g[p] as Transform3D).origin)
			if d > 0.01:
				_len[p] = d
	_sockets = _load_sockets()
	for sd in ["l", "r"]:
		var sh := _gpos("uparm_" + sd)
		var el := _gpos("forearm_" + sd)
		var wr := _gpos("hand_" + sd)
		_bend_n[sd] = (el - sh).cross(wr - el).normalized()
		_len["uparm_" + sd] = sh.distance_to(el)
		_len["forearm_" + sd] = el.distance_to(wr)
		for f in ["index", "middle", "ring", "pinky", "thumb"]:
			var b1: int = _bi.get("%s1_%s" % [f, sd], -1)
			var b2: int = _bi.get("%s2_%s" % [f, sd], -1)
			if b1 < 0 or b2 < 0:
				continue
			var p0 := (_rest_g[b1] as Transform3D).origin
			var p1 := (_rest_g[b2] as Transform3D).origin
			var d1 := ((_rest_g[b1] as Transform3D).basis.y).normalized()
			var d2 := ((_rest_g[b2] as Transform3D).basis.y).normalized()
			var axis := d1.cross(d2)
			if axis.length() < 0.02:
				axis = (p1 - p0).cross(Vector3.RIGHT if sd == "r" else Vector3.LEFT)
			axis = axis.normalized()
			for b in [b1, b2]:
				var gb: Basis = (_rest_g[b] as Transform3D).basis.orthonormalized()
				_curl[b] = (gb.inverse() * axis).normalized()
	_make_materials()
	_apply_materials(_src)
	for mi in _src.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_meshes.append(mi)
	_make_book()
	_make_halo()
	_make_candles()
	_make_eyes()
	_make_chains()
	_make_thread()
	_make_page()
	_init_channels()
	_ok = true


# ---------------------------------------------------------------- building
func _load_sockets() -> Dictionary:
	if not FileAccess.file_exists(SOCKETS):
		return {}
	var j = JSON.parse_string(FileAccess.get_file_as_string(SOCKETS))
	return j if j is Dictionary else {}


## A socket (model space) on its bone: a node that follows the bone.
func _socket(name_s: String) -> Node3D:
	var s: Dictionary = _sockets.get(name_s, {})
	var n := Node3D.new()
	if s.is_empty() or not _bi.has(String(s.bone)):
		model.add_child(n)
		return n
	var ba := BoneAttachment3D.new()
	ba.bone_name = String(s.bone)
	_skel.add_child(ba)
	var p: Array = s.pos
	var mp := Vector3(float(p[0]), float(p[1]), float(p[2]))
	var bi: int = _bi[String(s.bone)]
	n.position = (_rest_g[bi] as Transform3D).affine_inverse() * mp
	ba.add_child(n)
	return n


func _gpos(bone: String) -> Vector3:
	var i: int = _bi.get(bone, -1)
	return (_rest_g[i] as Transform3D).origin if i >= 0 else Vector3.ZERO


static func _tex(path: String) -> Texture2D:
	return CharMats.tex(path)


func _mat(albedo: String, tint: Color, uv_m: float, opts := {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADER)
	if albedo != "":
		var world: bool = opts.get("world", false)
		var f := (WTEX % [albedo, albedo, "%s"]) if world else (CTEX % [albedo, "%s"])
		m.set_shader_parameter("albedo_tex", _tex(f % "diff"))
		var n := _tex(f % "nor_gl")
		m.set_shader_parameter("normal_tex", n)
		m.set_shader_parameter("use_normal", n != null)
		var orm := _tex(f % "arm")
		m.set_shader_parameter("orm_tex", orm)
		m.set_shader_parameter("use_orm", orm != null)
	else:
		m.set_shader_parameter("use_albedo", false)
		m.set_shader_parameter("use_normal", false)
		m.set_shader_parameter("use_orm", false)
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("uv_scale", 1.0 / maxf(uv_m, 0.01))
	m.set_shader_parameter("roughness_mul", float(opts.get("rough", 1.0)))
	m.set_shader_parameter("metallic", float(opts.get("metal", 0.0)))
	m.set_shader_parameter("rim_amount", float(opts.get("rim", 0.18)))
	# a warm rim: the cold teal of the dungeon fog swallowed his cyan one
	m.set_shader_parameter("rim_color", opts.get("rim_c", Color(0.95, 0.72, 0.45)))
	m.set_shader_parameter("tatter", float(opts.get("tatter", 0.0)))
	m.set_shader_parameter("rune_base", float(opts.get("rune_base", 0.0)))
	m.set_shader_parameter("flutter", float(opts.get("flutter", 0.0)))
	if opts.has("emit"):
		m.set_shader_parameter("emit_color", opts.emit)
		m.set_shader_parameter("emit_energy", float(opts.get("energy", 1.0)))
		m.set_shader_parameter("emit_mode", int(opts.get("mode", 0)))
		m.set_shader_parameter("glyph_scale", float(opts.get("glyph", 4.0)))
		m.set_shader_parameter("pulse", float(opts.get("pulse", 0.0)))
	m.set_shader_parameter("glyph_tex", _tex(GLYPHS))
	m.set_shader_parameter("ink_tex", _tex(INK_LINES))
	if opts.has("tex"):
		m.set_shader_parameter("albedo_tex", _tex(String(opts.tex)))
		m.set_shader_parameter("use_albedo", true)
	return m


func _make_materials() -> void:
	_mats = {
		"a_robe": _mat("quatrefoil_jacquard_fabric", Color(0.34, 0.28, 0.48), 0.7, {world = true, flutter = 0.012, rim = 0.55, tatter = 0.42}),
		"a_robe_in": _mat("wool", Color(0.42, 0.1, 0.09), 0.6, {flutter = 0.012, rim = 0.35, tatter = 0.5}),
		"a_trim": _mat("metal_plate", Color(1.0, 0.74, 0.36), 0.4, {world = true, metal = 0.9, rough = 0.6}),
		"a_gold": _mat("metal_plate", Color(1.0, 0.78, 0.4), 0.3, {world = true, metal = 0.95, rough = 0.45}),
		"a_mantle": _mat("velvet", Color(0.2, 0.15, 0.25), 0.5, {rim = 0.7}),
		"a_parch": _mat("", Color(0.56, 0.46, 0.35), 1.6, {tex = PARCH, emit = INK, energy = 0.9, mode = 2, glyph = 1.4, pulse = 1.0}),
		"a_page": _mat("", Color(0.86, 0.78, 0.62), 3.0, {tex = PARCH}),   # (one tile: its burnt border drew a grid)
		"a_bone": _mat("white_plaster_rough_01", Color(0.86, 0.8, 0.68), 0.35, {world = true, rough = 0.95, rim = 0.35}),
		"a_socket": _mat("", Color(0.01, 0.01, 0.012), 1.0, {rim = 0.0}),
		"a_eye": _mat("", Color(0.6, 0.95, 1.0), 1.0, {emit = INK, energy = 16.0}),
		"a_rune": _mat("velvet", Color(0.12, 0.1, 0.16), 0.4, {emit = INK, energy = 6.0, mode = 1, glyph = 2.0, pulse = 1.0, rune_base = 0.22}),
		"a_iron": _mat("dark_steel", Color(0.55, 0.55, 0.6), 0.3, {metal = 0.9, rough = 0.7}),
		"a_wax": _mat("", Color(0.88, 0.82, 0.66), 1.0, {rough = 0.45, emit = Color(1.0, 0.6, 0.25), energy = 0.25}),
		"a_wick": _mat("", Color(0.02, 0.02, 0.02), 1.0),
		"a_leather": _mat("leather", Color(0.42, 0.24, 0.15), 0.4, {}),
		"a_feather": _mat("", Color(0.86, 0.85, 0.8), 1.0, {rough = 0.85, flutter = 0.02}),
		"a_ink": _mat("", Color(0.2, 0.5, 0.6), 1.0, {emit = INK, energy = 6.0, pulse = 1.0}),
		"a_beard": _mat("hair", Color(0.62, 0.62, 0.6), 0.25, {flutter = 0.035, rim = 0.3}),
		"a_hood_in": _mat("", Color(0.012, 0.01, 0.014), 1.0, {rim = 0.0}),
	}


func _apply_materials(root: Node) -> void:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		if m3.mesh == null:
			continue
		for s in m3.mesh.get_surface_count():
			var src := m3.mesh.surface_get_material(s)
			var nm := src.resource_name if src else ""
			nm = nm.get_slice(".", 0)
			if _mats.has(nm):
				m3.set_surface_override_material(s, _mats[nm])


func _make_book() -> void:
	_book = Node3D.new()
	_book.name = "Grimoire"
	add_child(_book)
	if ResourceLoader.exists(BOOK):
		var b: Node3D = (load(BOOK) as PackedScene).instantiate()
		_book.add_child(b)
		_apply_materials(b)
		_cov_l = b.find_child("cover_l", true, false) as Node3D
		_cov_r = b.find_child("cover_r", true, false) as Node3D
		for mi in b.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			_book_meshes.append(mi)
	# pages that turn (a bent sheet, pivot on the spine)
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform sampler2D tex : source_color, filter_linear_mipmap;
uniform sampler2D ink : hint_default_black, filter_linear_mipmap;
uniform float turn = 0.0;
uniform float width = 0.95;
uniform float glowk = 0.0;
uniform vec4 glow_color : source_color = vec4(0.4, 0.9, 1.0, 1.0);
void vertex() {
	float u = clamp(VERTEX.x / width, 0.0, 1.0);
	float lift = sin(turn * PI);
	float th = turn * PI - lift * 0.55 * u * u;
	float r = VERTEX.x;
	VERTEX.x = r * cos(th);
	VERTEX.z = r * sin(th) + 0.004 + lift * 0.02;
	NORMAL = normalize(vec3(-sin(th), 0.0, cos(th)));
}
void fragment() {
	vec3 c = texture(tex, UV * 0.8 + vec2(0.1)).rgb * vec3(1.02, 0.95, 0.82);
	float k = texture(ink, UV * vec2(1.2, 1.4)).r;
	ALBEDO = mix(c, vec3(0.08, 0.05, 0.03), k * 0.7);
	EMISSION = glow_color.rgb * k * glowk;
	ROUGHNESS = 0.85;
}
"""
	for i in 4:
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(BOOK_W * 0.95, BOOK_H * 0.94)
		pm.orientation = PlaneMesh.FACE_Z
		pm.subdivide_width = 14
		pm.center_offset = Vector3(BOOK_W * 0.475, 0, 0)
		mi.mesh = pm
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("tex", _tex(PARCH))
		m.set_shader_parameter("ink", _tex(INK_LINES))
		mi.material_override = m
		mi.position = Vector3(0, 0, PAGE_Z)
		mi.visible = false
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 2.0
		_book.add_child(mi)
		_flip.append({mi = mi, mat = m, t = -1.0, dur = 0.5})
	_l_book = OmniLight3D.new()
	_l_book.light_color = INK
	_l_book.omni_range = 5.0
	_l_book.light_energy = 1.2
	_l_book.position = Vector3(0, 0, 0.5)
	_l_book.shadow_enabled = false
	_book.add_child(_l_book)


## A loose page: a small sheet curled along its width and a little along its length (no flat white squares).
static func bent_page(w: float, h: float, curl: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nx := 6
	var ny := 4
	for j in ny + 1:
		for i in nx + 1:
			var u := float(i) / nx
			var v := float(j) / ny
			var x := (u - 0.5) * w
			var y := (v - 0.5) * h
			var z := curl * w * (pow(u * 2.0 - 1.0, 2.0) - 0.3) * 0.5 + 0.06 * h * sin(v * PI) + 0.05 * w * (u - 0.5) * (v - 0.5) * 4.0
			st.set_uv(Vector2(u, 1.0 - v))
			st.add_vertex(Vector3(x, y, z))
	for j in ny:
		for i in nx:
			var a := j * (nx + 1) + i
			var b := a + 1
			var c := a + nx + 1
			var d := c + 1
			st.add_index(a)
			st.add_index(c)
			st.add_index(b)
			st.add_index(b)
			st.add_index(c)
			st.add_index(d)
	st.generate_normals()
	return st.commit()


## Parchment for the loose pages: dim, written with faint ink glyphs (they must not bloom in a dark room).
static func page_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = CharMats.tex(PARCH)
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.emission_enabled = true
	m.emission_texture = CharMats.tex(GLYPHS)
	m.emission = INK
	m.emission_energy_multiplier = 0.2
	m.detail_enabled = true
	m.detail_albedo = CharMats.tex(INK_LINES)
	m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_SUB
	m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	m.uv1_scale = Vector3(0.6, 0.6, 1)
	m.uv1_offset = Vector3(0.2, 0.2, 0)
	m.roughness = 1.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return m


func _make_halo() -> void:
	_halo = MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = HALO_N
	mm.mesh = bent_page(0.24, 0.32, 0.35)
	_halo.multimesh = mm
	var m := page_material()
	_halo.material_override = m
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo)
	for i in HALO_N:
		_halo_seed.append([TAU * i / HALO_N + randf_range(-0.12, 0.12), randf_range(-0.5, 0.5), randf_range(0.8, 1.25), randf() * TAU])
		_halo_gone.append(0.0)
		var c := Color(0.55, 0.45, 0.31).darkened(randf() * 0.3)   # (a bright page under the book light reads as a white box)
		mm.set_instance_color(i, c)


func _make_candles() -> void:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform float k = 1.0;
instance uniform float seed = 0.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0), vec4(0.0, 1.0, 0.0, 0.0),
		vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), MODEL_MATRIX[3]);
	VERTEX.x += sin(TIME * 9.0 + seed) * 0.012 * (UV.y < 0.5 ? 1.0 : 0.0);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float h = 1.0 - UV.y;
	float w = 0.55 * (1.0 - h * 0.85) * (0.85 + 0.15 * sin(TIME * 13.0 + seed * 3.0));
	float f = smoothstep(w, w * 0.2, abs(p.x)) * smoothstep(0.0, 0.25, h) * smoothstep(1.0, 0.55, h);
	vec3 col = mix(vec3(1.0, 0.35, 0.05), vec3(1.0, 0.9, 0.6), smoothstep(0.2, 0.0, abs(p.x)) * (1.0 - h));
	ALBEDO = col * f * 2.5 * k;
}
"""
	_flame_mat = ShaderMaterial.new()
	_flame_mat.shader = sh
	var q := QuadMesh.new()
	q.size = Vector2(0.11, 0.2)
	var sum := Vector3.ZERO
	for i in 5:
		var s := _socket("candle%d" % i)
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = _flame_mat
		mi.position = Vector3(0, 0.08, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_instance_shader_parameter("seed", randf() * 10.0)
		s.add_child(mi)
		_flames.append(mi)
		var sp: Dictionary = _sockets.get("candle%d" % i, {})
		if not sp.is_empty():
			sum += Vector3(float(sp.pos[0]), float(sp.pos[1]), float(sp.pos[2]))
	# a warm key from each shoulder on the hood, the collar and the face (it reads against the cold room)
	_l_candle = OmniLight3D.new()
	_l_candle.light_color = Color(1.0, 0.62, 0.3)
	_l_candle.omni_range = 6.0
	_l_candle.light_energy = 2.6
	_l_candle.light_specular = 0.3
	_l_candle.shadow_enabled = false
	var cs := _socket("candle0")
	cs.add_child(_l_candle)
	_l_candle.position = Vector3(-0.2, 0.3, 0.35)
	_l_candle2 = OmniLight3D.new()
	_l_candle2.light_color = Color(1.0, 0.58, 0.28)
	_l_candle2.omni_range = 5.0
	_l_candle2.light_energy = 2.2
	_l_candle2.light_specular = 0.3
	_l_candle2.shadow_enabled = false
	var cs2 := _socket("candle3")
	cs2.add_child(_l_candle2)
	_l_candle2.position = Vector3(0.2, 0.3, 0.35)


func _make_eyes() -> void:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform vec4 color : source_color = vec4(0.4, 0.9, 1.0, 1.0);
uniform float k = 1.0;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float d = length(UV * 2.0 - 1.0);
	float f = exp(-d * d * 7.0) + exp(-d * 30.0) * 2.0;
	ALBEDO = color.rgb * f * k;
}
"""
	_eye_mat = ShaderMaterial.new()
	_eye_mat.shader = sh
	_eye_mat.set_shader_parameter("color", INK)
	var q := QuadMesh.new()
	q.size = Vector2(0.46, 0.46)
	for nm in ["eye_l", "eye_r"]:
		var s := _socket(nm)
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = _eye_mat
		mi.position = Vector3(0, 0, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s.add_child(mi)
		_eye_quads.append(mi)
	_l_face = OmniLight3D.new()
	_l_face.light_color = INK
	_l_face.omni_range = 3.2
	_l_face.light_energy = 1.3
	_l_face.shadow_enabled = false
	var e := _socket("eye_l")
	e.add_child(_l_face)
	_l_face.position = Vector3(-0.06, -0.1, 0.25)


func _make_chains() -> void:
	var tor := TorusMesh.new()
	tor.inner_radius = 0.028
	tor.outer_radius = 0.062
	tor.rings = 8
	tor.ring_segments = 6
	var m := _mats.get("a_iron", null) as Material
	for k in 3:
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = tor
		mm.instance_count = (CHAIN_N - 1) * 2 if k < 2 else 64
		mm.visible_instance_count = mm.instance_count if k < 2 else 0
		mmi.multimesh = mm
		mmi.material_override = m
		mmi.top_level = true
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.extra_cull_margin = 16.0
		add_child(mmi)
		if k < 2:
			var pts: Array = []
			for i in CHAIN_N:
				pts.append(Vector3.ZERO)
			_chains.append({pts = pts, old = pts.duplicate(), mm = mmi, anchor = _socket("chain_l" if k == 0 else "chain_r"), init = false})
		else:
			_grab = mmi


func _make_thread() -> void:
	_thread = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.025
	cyl.bottom_radius = 0.025
	cyl.height = 1.0
	cyl.radial_segments = 6
	cyl.rings = 1
	_thread.mesh = cyl
	_thread_mat = StandardMaterial3D.new()
	_thread_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_thread_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_thread_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_thread_mat.albedo_color = Color(INK.r * 2.0, INK.g * 2.0, INK.b * 2.0, 0.9)
	_thread_mat.disable_receive_shadows = true
	_thread.material_override = _thread_mat
	_thread.top_level = true
	_thread.visible = false
	_thread.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_thread)
	_thread_page = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.3, 0.4)
	_thread_page.mesh = q
	var pm := StandardMaterial3D.new()
	pm.albedo_texture = _tex(PARCH)
	pm.emission_enabled = true
	pm.emission = INK
	pm.emission_energy_multiplier = 1.5
	pm.emission_texture = _tex(INK_LINES)
	pm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_thread_page.material_override = pm
	_thread_page.top_level = true
	_thread_page.visible = false
	add_child(_thread_page)


## The counter page: text drawn in a viewport (old book type), shown on a big parchment above the book
## (always turned to the viewer) and written on the book's right page.
func _make_page() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(1024, 640)
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	var root := Control.new()
	root.size = Vector2(1024, 640)
	_vp.add_child(root)
	var f_body: Font = load("res://assets/fonts/IMFellEnglish.ttf")
	var f_name: Font = load("res://assets/fonts/UnifrakturMaguntia.ttf")
	var f_it: Font = load("res://assets/fonts/IMFellEnglish-Italic.ttf")
	var rows := [["ans", f_it, 44, 40.0, 70.0], ["name", f_name, 150, 112.0, 190.0], ["mean", f_it, 62, 318.0, 80.0],
		["flavor", f_body, 40, 420.0, 170.0]]
	for r in rows:
		var l := Label.new()
		l.add_theme_font_override("font", r[1])
		l.add_theme_font_size_override("font_size", r[2])
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.position = Vector2(60, r[3])
		l.size = Vector2(904, r[4])
		l.add_theme_color_override("font_color", Color(0.2, 0.1, 0.04))
		root.add_child(l)
		_lbl[r[0]] = l
	(_lbl.name as Label).clip_text = false
	# a thick dark outline: the name must read from 10 m and more
	(_lbl.name as Label).add_theme_constant_override("outline_size", 12)
	(_lbl.mean as Label).add_theme_constant_override("outline_size", 3)
	(_lbl.mean as Label).add_theme_color_override("font_outline_color", Color(0.2, 0.1, 0.04))
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_always, fog_disabled;
uniform sampler2D page_tex : source_color, filter_linear_mipmap;
uniform sampler2D text_tex : source_color, filter_linear;
uniform float reveal = 1.0;
uniform float burn = 0.0;
uniform float light = 1.0;
uniform float fade = 1.0;
uniform bool billboard = true;
uniform vec4 glow_color : source_color = vec4(0.4, 0.9, 1.0, 1.0);
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() {
	if (billboard) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0), vec4(0.0, 1.0, 0.0, 0.0),
			vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), MODEL_MATRIX[3]);
		MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
		MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	}
}
void fragment() {
	vec2 uv = UV;
	float n = noise(uv * vec2(9.0, 6.0)) * 0.6 + noise(uv * 31.0) * 0.4;
	// a torn, burnt edge
	vec2 d = abs(uv - 0.5) * 2.0;
	float edge = max(d.x, d.y * 1.02) + (n - 0.5) * 0.08;
	if (edge > 0.97) { discard; }
	float scorch = smoothstep(0.8, 0.97, edge);
	vec3 pg = texture(page_tex, uv * 0.9 + vec2(0.05)).rgb * vec3(1.08, 1.0, 0.86);
	pg = mix(pg, vec3(0.16, 0.08, 0.03), scorch);
	vec4 tx = texture(text_tex, uv);
	float x = uv.x + (n - 0.5) * 0.06 + uv.y * 0.04;
	float front = reveal * 1.2 - 0.1;
	float shown = 1.0 - smoothstep(front - 0.02, front + 0.02, x);
	float fresh = exp(-abs(x - front) * 22.0) * (1.0 - step(0.999, reveal));
	vec3 col = pg * light;
	col = mix(col, tx.rgb, tx.a * shown);
	col += glow_color.rgb * tx.a * (fresh * 3.0 + 0.12) * shown;
	col += glow_color.rgb * smoothstep(0.7, 0.95, edge) * 0.35 * light;
	// burning away from the bottom
	float b = burn * 1.35 - (1.0 - uv.y) - n * 0.25;
	if (b > 0.0) { discard; }
	col = mix(col, vec3(1.0, 0.45, 0.1) * 3.0, smoothstep(-0.06, 0.0, b));
	ALBEDO = col;
	ALPHA = fade;
}
"""
	_page_mat = ShaderMaterial.new()
	_page_mat.shader = sh
	_page_mat.set_shader_parameter("page_tex", _tex(PARCH))
	_page_mat.set_shader_parameter("text_tex", _vp.get_texture())
	_page_mat.set_shader_parameter("glow_color", INK)
	_page = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(3.8, 2.375)
	_page.mesh = q
	_page.material_override = _page_mat
	_page.visible = false
	_page.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_page.extra_cull_margin = 4.0
	add_child(_page)
	# the same words, written by the quill on the book's right page
	_write_mat = _page_mat.duplicate() as ShaderMaterial
	_write_mat.set_shader_parameter("billboard", false)
	_write_mat.set_shader_parameter("light", 0.9)
	_write_page = MeshInstance3D.new()
	var wq := QuadMesh.new()
	wq.size = Vector2(0.9, 0.56)
	_write_page.mesh = wq
	_write_page.material_override = _write_mat
	_write_page.visible = false
	_write_page.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _cov_r:
		_cov_r.add_child(_write_page)
		# the right page block lies at x 0..1 and z 0..PAGE_Z (book space, before the cover turns)
		_write_page.position = Vector3(0.49, 0.2, PAGE_Z + 0.006)


# ---------------------------------------------------------------- counter page (brain calls)
## info {name, meaning, answers, flavor, color}: write the page (the text shows as the quill writes it).
func set_counter(info: Dictionary) -> void:
	_page_info = info
	if not _ok:
		return
	(_lbl.ans as Label).text = "in answer to  %s" % String(info.get("answers", "your spell"))
	(_lbl.name as Label).text = String(info.get("name", "?"))
	var nm := String(info.get("name", ""))
	(_lbl.name as Label).add_theme_font_size_override("font_size", 150 if nm.length() <= 14 else (118 if nm.length() <= 20 else 92))
	(_lbl.mean as Label).text = String(info.get("meaning", ""))
	(_lbl.flavor as Label).text = String(info.get("flavor", "")).left(140)
	var c := Color(String(info.get("color", "#5fe8ff")))
	(_lbl.name as Label).add_theme_color_override("font_color", c.darkened(0.45))
	(_lbl.name as Label).add_theme_color_override("font_outline_color", c.darkened(0.85))
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_page_mat.set_shader_parameter("glow_color", c.lerp(INK, 0.3))
	_write_mat.set_shader_parameter("glow_color", c.lerp(INK, 0.3))


## Show the big page above the book for a while (it rises, unrolls, then burns away).
func show_counter(seconds := 7.0) -> void:
	if not _ok:
		return
	_page_t = 0.0
	_page_info["hold"] = seconds
	_page.visible = true


func counter_visible() -> bool:
	return _page != null and _page.visible


# ---------------------------------------------------------------- Rig interface
func set_weapon(_w: String, _enchant := Color(0, 0, 0, 0)) -> void:
	pass


## Spells leave from the book's open pages.
func tip_pos() -> Vector3:
	if _book and _book.is_inside_tree():
		return _book.global_transform * Vector3(0, 0, 0.6)
	return global_position + Vector3(0, 2.5, 0)


func play_clip(clip: String, _full := false, length := -1.0) -> void:
	_clip = clip
	_clip_t = 0.0
	_clip_len = length if length > 0.0 else 1.0


func stop_clip() -> void:
	_clip = ""


func clip_name() -> String:
	return _clip


func clip_time() -> float:
	return _clip_t


func play_cast() -> void:
	if _clip == "":
		play_clip("bolt", true, 1.6)


func play_swing() -> void:
	pass


func aim_hold(_s: float) -> void:
	pass


func hit(dir: Vector3, color := Color.WHITE) -> void:
	_flash_t = 0.1
	_flash_mat.albedo_color = Color(color.r, color.g, color.b, 0.0).lerp(Color(1, 1, 1, 0), 0.5)
	var d := dir
	d.y = 0.0
	if d.length_squared() < 1e-4:
		d = global_transform.basis.z
	var l := (global_transform.basis.inverse() * d.normalized()).normalized()
	# a flinch away from the blow: the head and chest snap, the hands keep doing what they did
	_recoil_v += Vector3(l.z * 2.2, randf_range(-1.0, 1.0), -l.x * 1.6)
	if randf() < 0.3:
		flip_page()


func push(dir: Vector3, force: float) -> void:
	var l := global_transform.basis.inverse() * Vector3(dir.x, 0, dir.z)
	if l.length() > 0.01:
		l = l.normalized()
		_recoil_v += Vector3(l.z, 0, -l.x) * minf(force, 20.0) * 0.08


func is_down() -> bool:
	return false


## Turn one page of the book (a bent sheet sweeps from right to left).
func flip_page(dur := 0.5) -> void:
	if _flip.is_empty():
		return
	var f: Dictionary = _flip[_flip_i % _flip.size()]
	_flip_i += 1
	f.t = 0.0
	f.dur = dur
	(f.mi as MeshInstance3D).visible = true
	if Game.I and Game.I.audio and _flip_cd <= 0.0:
		Game.I.audio.sfx("page", tip_pos(), 0.35, randf_range(0.85, 1.1))
		_flip_cd = 0.12


# ---------------------------------------------------------------- channels
const CH := {
	# name: [rest value, stiffness]
	"rise": [0.0, 30.0], "lean": [0.12, 40.0], "twist": [0.0, 40.0], "roll": [0.0, 40.0], "hunch": [0.1, 30.0],
	"head_p": [0.35, 50.0], "head_y": [0.0, 50.0], "head_r": [0.08, 30.0], "jaw": [0.0, 120.0], "look": [0.4, 20.0],
	"bk_open": [1.0, 90.0], "eyes": [1.0, 40.0], "glow": [1.0, 20.0], "halo_r": [1.75, 12.0], "halo_h": [3.3, 12.0],
	"halo_spin": [0.35, 8.0], "halo_tilt": [0.0, 10.0], "fist_l": [0.25, 60.0], "fist_r": [0.6, 60.0], "point_l": [0.0, 50.0],
	"point_r": [0.0, 50.0], "flex_l": [0.25, 60.0], "flex_r": [0.1, 60.0], "candle": [1.0, 10.0], "flare": [0.0, 20.0],
}
const VCH := {
	"bk": [BOOK_READ, 70.0], "bk_e": [BOOK_READ_E, 60.0], "wl": [Vector3(-0.62, 2.55, -1.25), 90.0], "wr": [Vector3(0.6, 2.6, -1.1), 90.0],
}


func _init_channels() -> void:
	for k in CH:
		_c[k] = float(CH[k][0])
		_v[k] = 0.0
	for k in VCH:
		_c[k] = VCH[k][0]
		_v[k] = Vector3.ZERO
	for k in ["skirt", "cape", "stole"]:
		_cloth[k] = {x = 0.0, z = 0.0, vx = 0.0, vz = 0.0}


func _step(dt: float, kmul: Dictionary) -> void:
	for k in CH:
		var kk: float = float(CH[k][1]) * float(kmul.get(k, 1.0))
		var damp := 2.0 * sqrt(kk) * 0.82
		var x: float = _c[k]
		var v: float = _v[k]
		v += ((_t[k] as float) - x) * kk * dt - v * damp * dt
		_v[k] = v
		_c[k] = x + v * dt
	for k in VCH:
		var kk: float = float(VCH[k][1]) * float(kmul.get(k, 1.0))
		var damp := 2.0 * sqrt(kk) * 0.85
		var x3: Vector3 = _c[k]
		var v3: Vector3 = _v[k]
		v3 += ((_t[k] as Vector3) - x3) * kk * dt - v3 * damp * dt
		_v[k] = v3
		_c[k] = x3 + v3 * dt


static func _ss(a: float, b: float, x: float) -> float:
	return smoothstep(a, b, x) if b > a else (1.0 if x >= a else 0.0)


## Ramps in over a..b, holds, ramps out over c..d.
static func _env(t: float, a: float, b: float, c: float, d: float) -> float:
	return _ss(a, b, t) * (1.0 - _ss(c, d, t))


## A point in book space -> rig space (the current, smoothed book pose).
func _bk(p: Vector3) -> Vector3:
	return (_c.bk as Vector3) + Basis.from_euler(_c.bk_e as Vector3) * (p * BOOK_S)


func _bk_t(p: Vector3) -> Vector3:
	return (_t.bk as Vector3) + Basis.from_euler(_t.bk_e as Vector3) * (p * BOOK_S)


func _floor_local() -> float:
	if floor_y == -INF:
		return -0.6
	return (floor_y - global_position.y) / maxf(scale.y, 0.01)


## A world point -> rig space.
func _rl(p: Vector3) -> Vector3:
	return to_local(p)


# ---------------------------------------------------------------- per frame
func animate(dt: float, speed: float, _active: bool, _on_floor: bool) -> void:
	if not _built:
		_build()
	anim += dt
	_tick_flash(dt)
	_flip_cd -= dt
	if not _ok:
		return
	# motion of the body (rig local), for the cloth
	var gp := global_position
	var v := Vector3.ZERO
	if _has_last and dt > 0.0:
		v = (gp - _last_pos) / dt
		if v.length() > 40.0:
			v = Vector3.ZERO
	_last_pos = gp
	_has_last = true
	var vl := global_transform.basis.inverse() * v
	_acc_l = _acc_l.lerp((vl - _vel_l) / maxf(dt, 0.001), minf(1.0, dt * 8.0))
	_vel_l = _vel_l.lerp(vl, minf(1.0, dt * 8.0))
	var yr := wrapf(rotation.y - _arch_yaw_prev, -PI, PI) / maxf(dt, 0.001)
	_arch_yaw_prev = rotation.y
	_arch_yaw_rate = lerpf(_arch_yaw_rate, clampf(yr, -4.0, 4.0), minf(1.0, dt * 6.0))
	var st := _gather_statuses()
	var frozen := st.has("freeze")
	if _clip != "" and not frozen:
		_clip_t += dt * (0.5 if st.has("slow") else 1.0)
		if _clip_t > _clip_len:
			_clip = ""
	# targets: rest, then the action on top
	var kmul := {}
	_targets_idle(st)
	if dead_t >= 0.0:
		dead_t += dt
		_targets_dead(kmul)
	elif _clip != "":
		_targets_action(_clip, _clip_t, _clip_len, kmul)
	if not frozen:
		_step(dt, kmul)
		_recoil_v += (-_recoil * 70.0 - _recoil_v * 9.0) * dt
		_recoil += _recoil_v * dt
		_recoil = _recoil.limit_length(0.6)
	_pose_body(dt, speed, st)
	_pose_book(dt)
	_tick_halo(dt)
	_tick_lights(dt)
	_tick_chains(dt)
	_tick_thread(dt)
	_tick_page(dt)
	_tick_flips(dt)
	if dead_t >= 0.0:
		_tick_death(dt)
	_update_overlay()
	swing = maxf(0.0, swing - dt / 0.35)


func _targets_idle(st: Dictionary) -> void:
	for k in CH:
		_t[k] = float(CH[k][0])
	for k in VCH:
		_t[k] = VCH[k][0]
	var t := anim
	var breath := sin(t * 1.25)
	_t.rise = 0.06 * sin(t * 0.9) + 0.03 * breath
	_t.lean = 0.12 + 0.03 * breath
	_t.head_p = 0.14 + 0.05 * sin(t * 0.37)          # reading, but the face stays visible
	_t.head_r = 0.1 * sin(t * 0.23) + 0.06            # the reader's tilt
	_t.roll = 0.03 * sin(t * 0.31)
	var bob := Vector3(0.04 * sin(t * 0.7), 0.06 * sin(t * 1.1 + 0.6), 0.0)
	_t.bk = BOOK_READ + bob
	_t.bk_e = BOOK_READ_E + Vector3(0.04 * sin(t * 0.8), 0.06 * sin(t * 0.43), 0.05 * sin(t * 0.61))
	# left fingertips trace the lines
	var trace := Vector3(-0.52 + 0.18 * sin(t * 0.55), 0.18 - 0.12 * fposmod(t * 0.11, 1.0), 0.36)
	_t.wl = _bk_t(trace)
	_t.wr = Vector3(0.5, 2.5, -0.85) + Vector3(0, 0.03 * sin(t * 1.7), 0)   # the quill hand waits at his right side
	_t.glow = 1.0 + studying * 1.2
	if dormant:
		_t.rise = -0.45 + 0.03 * breath
		_t.hunch = 0.42
		_t.lean = 0.3
		_t.head_p = 0.55
		_t.look = 0.0
		_t.eyes = 0.12
		_t.halo_r = 1.3
		_t.halo_h = 2.6
		_t.halo_spin = 0.12
		_t.bk = Vector3(-0.45, 1.75, -1.15) + bob * 0.5
	if st.has("stun") or st.has("freeze"):
		_t.look = 0.0
		_t.head_p = 0.5
		_t.eyes = 0.5 + 0.4 * sin(t * 23.0)
	# leaning into motion; the upper body leads a turn
	_t.lean = float(_t.lean) + clampf(-_vel_l.z * 0.04, -0.15, 0.25)
	_t.twist = clampf(-_arch_yaw_rate * 0.18, -0.35, 0.35)


## Action timelines (t: seconds since the start, n: its length).
func _targets_action(clip: String, t: float, n: float, kmul: Dictionary) -> void:
	var r := t / maxf(n, 0.01)
	match clip:
		"intro":
			# dormant reading -> the book slams shut -> he rises, arms open -> the eyes light -> the book opens
			var shut := _ss(0.45, 0.85, t) * (1.0 - _ss(3.3, 3.55, t))
			var up := _ss(0.9, 2.7, t)
			var settle := _ss(4.0, 5.0, t)
			_t.bk_open = 1.0 - shut
			kmul.bk_open = 2.5
			_t.rise = lerpf(-0.45, 0.35, up) * (1.0 - settle) + float(_t.rise) * settle
			_t.hunch = lerpf(0.42, -0.08, up) * (1.0 - settle) + 0.1 * settle
			_t.lean = lerpf(0.3, -0.12, up) * (1.0 - settle) + float(_t.lean) * settle
			_t.head_p = lerpf(0.55, -0.12, _ss(1.4, 2.6, t)) * (1.0 - settle) + float(_t.head_p) * settle
			_t.look = _ss(2.4, 3.2, t)
			var hold := Vector3(lerpf(-0.45, -1.2, up), lerpf(1.75, 2.8, up), lerpf(-1.15, -1.3, up))
			var e := Vector3(lerpf(-1.3, -0.15, up), PI * _ss(1.0, 2.6, t) * (1.0 - _ss(3.6, 4.6, t)), 0.0)
			_t.bk = hold.lerp(_t.bk as Vector3, settle)
			_t.bk_e = e.lerp(_t.bk_e as Vector3, settle)
			var spread := _env(t, 1.0, 2.2, 3.9, 4.8)
			_t.wl = (_t.wl as Vector3).lerp(Vector3(-1.55, 3.0, -0.75), spread)
			_t.wr = (_t.wr as Vector3).lerp(Vector3(1.55, 3.05, -0.75), spread)
			_t.flex_l = lerpf(0.25, -0.5, spread)
			_t.flex_r = lerpf(0.1, -0.5, spread)
			_t.fist_l = lerpf(0.25, 0.0, spread)
			_t.eyes = 0.12 + _ss(2.35, 2.55, t) * 2.2 - _ss(3.0, 4.0, t) * 1.2
			kmul.eyes = 3.0
			_t.halo_r = lerpf(1.3, 2.4, _env(t, 1.5, 3.4, 4.0, 5.0))
			_t.halo_h = lerpf(2.6, 3.4, up)
			_t.halo_spin = 0.12 + 1.4 * _env(t, 3.2, 3.5, 3.9, 4.9)
			_t.jaw = 0.35 * _env(t, 2.4, 2.55, 2.9, 3.3)
			_t.candle = 0.3 + 0.7 * _ss(2.3, 2.6, t)
			_t.glow = 0.4 + 1.6 * _env(t, 3.3, 3.5, 4.0, 5.0)
		"read":
			# he points at a wizard; a thread of light pulls a page out of their book into his
			var aim := _aim_dir()
			var pt := _env(t, 0.35, 0.85, 2.6, 3.2)
			_t.look = 1.0
			_t.head_p = lerpf(float(_t.head_p), 0.05, _env(t, 0.1, 0.5, 2.8, 3.3))
			_t.wl = (_t.wl as Vector3).lerp(_shoulder("l") + aim * 1.72 + Vector3(0, 0.1, 0), pt)
			_t.point_l = pt
			_t.flex_l = lerpf(0.25, -0.15, pt)
			_t.twist = float(_t.twist) - 0.22 * pt
			_t.lean = float(_t.lean) - 0.08 * pt
			_t.eyes = 1.0 + 0.6 * pt
			_t.bk = (_t.bk as Vector3) + Vector3(0.25, 0.25, 0.0) * pt
			_t.glow = 1.0 + 1.2 * _env(t, 1.2, 1.6, 2.6, 3.2)
			_t.jaw = 0.12 * absf(sin(t * 7.0)) * _env(t, 0.6, 0.8, 2.4, 2.6)
		"write":
			# head down to the book, the quill scratches the answer on the right page
			var w := _env(t, 0.0, 0.35, 2.45, 2.8)
			_t.head_p = lerpf(float(_t.head_p), 0.4, w)
			_t.look = 1.0 - w
			_t.hunch = 0.1 + 0.18 * w
			_t.bk = (_t.bk as Vector3).lerp(Vector3(-0.98, 2.5, -1.0), w)
			_t.bk_e = (_t.bk_e as Vector3).lerp(Vector3(-1.05, 0.0, 0.0), w)
			_t.wl = (_t.wl as Vector3).lerp(_bk_t(Vector3(-0.98, 0.05, 0.12)), w)
			_t.fist_l = lerpf(0.25, 0.55, w)
			var line := floorf(clampf((t - 0.35) / 0.55, 0.0, 3.99))
			var u := fposmod((t - 0.35) / 0.55, 1.0)
			var tip := Vector3(0.18 + 0.66 * u, 0.32 - 0.17 * line + 0.025 * sin(t * 38.0), PAGE_Z + 0.02 + 0.03 * absf(sin(t * 19.0)))
			_write_tip = _bk(tip)
			_t.wr = (_t.wr as Vector3).lerp(_bk_t(tip) + _quill_fix, w)
			kmul.wr = 2.2
			_t.glow = 1.0 + 1.8 * w
			_t.jaw = 0.1 * absf(sin(t * 9.0)) * w
			_t.eyes = 1.25
		"show":
			# he turns the book to the wizards and lifts it high: the counter page rises out of it
			var s := _env(t, 0.0, 0.55, 2.0, 2.4)
			_t.bk = (_t.bk as Vector3).lerp(Vector3(-1.05, 2.95, -1.6), s)
			_t.bk_e = (_t.bk_e as Vector3).lerp(Vector3(-0.3, PI, 0.0), s)
			kmul.bk_e = 1.4
			_t.wl = (_t.wl as Vector3).lerp(_bk_t(Vector3(1.08, 0.0, 0.08)), s)
			_t.wr = (_t.wr as Vector3).lerp(_bk_t(Vector3(-1.08, 0.0, 0.08)), s)
			_t.fist_l = lerpf(0.25, 0.6, s)
			_t.flex_l = lerpf(0.25, 0.0, s)
			_t.head_p = lerpf(float(_t.head_p), -0.12, s)
			_t.look = 1.0
			_t.lean = float(_t.lean) - 0.12 * s
			_t.rise = float(_t.rise) + 0.2 * s
			_t.eyes = 1.0 + 0.5 * s
			_t.glow = 1.0 + 1.5 * s
			_t.jaw = 0.16 * absf(sin(t * 6.0)) * _env(t, 0.7, 0.8, 1.8, 2.0)
		"bolt", "cast":
			# the book turns to the target, the quill hand draws back, a flick, the spell leaves the pages
			var big := clip == "cast"
			var rel := 0.85 if not big else 1.1
			var a := _env(t, 0.0, rel * 0.8, rel + 0.15, n)
			_t.bk = (_t.bk as Vector3).lerp(Vector3(-1.15, 2.75 if big else 2.6, -1.45), a) + Vector3(0, 0, 0.35) * _env(t, rel, rel + 0.04, rel + 0.08, rel + 0.4)
			kmul.bk = 1.6
			_t.bk_e = (_t.bk_e as Vector3).lerp(Vector3(-0.45, PI, 0.0), a)
			_t.look = 1.0
			_t.head_p = lerpf(float(_t.head_p), 0.0, a)
			var draw := _env(t, 0.1, rel * 0.85, rel, rel + 0.1)
			var flick := _env(t, rel, rel + 0.06, rel + 0.2, n)
			_t.wr = (_t.wr as Vector3).lerp(Vector3(1.25, 3.6, -0.6), draw).lerp(_bk_t(Vector3(-0.2, 0.2, 0.8)) + Vector3(0, 0, -0.5), flick)
			kmul.wr = 1.8
			_t.wl = (_t.wl as Vector3).lerp(_bk_t(Vector3(1.0, 0.0, 0.1)), a)
			_t.twist = float(_t.twist) + 0.25 * draw - 0.2 * flick
			_t.glow = 1.0 + (2.2 if big else 1.4) * _env(t, 0.1, rel, rel + 0.1, n)
			_t.eyes = 1.0 + 0.6 * a
			if big:
				_t.wr = (_t.wr as Vector3).lerp(_bk_t(Vector3(-1.05, 0.0, 0.1)), _env(t, 0.0, 0.5, rel - 0.05, rel + 0.1) * 0.6)
				_t.halo_spin = 0.35 + 1.2 * a
				_t.rise = float(_t.rise) + 0.15 * a
		"slam":
			# the book shuts, he heaves it overhead, then hurls it down onto the floor in front of him
			var shut := _env(t, 0.0, 0.22, 1.75, 2.1)
			_t.bk_open = 1.0 - shut
			kmul.bk_open = 3.0
			var up := _ss(0.15, 1.05, t)
			var down := _ss(1.12, 1.42, t)
			var back := _ss(1.85, 2.55, t)
			var over := Vector3(0, 5.25, -0.35)
			var hit_p := Vector3(0, _floor_local() + 0.22, -2.9)
			var p := (_t.bk as Vector3).lerp(over, up).lerp(hit_p, down).lerp(_t.bk as Vector3, back)
			_t.bk = p
			var e := (_t.bk_e as Vector3).lerp(Vector3(0.2, 0.0, PI * 0.5), up).lerp(Vector3(-PI * 0.5, 0.0, PI * 0.5), down).lerp(_t.bk_e as Vector3, back)
			_t.bk_e = e
			kmul.bk = 1.0 + 5.0 * _env(t, 1.08, 1.12, 1.4, 1.5)
			kmul.bk_e = 1.0 + 3.0 * _env(t, 1.08, 1.12, 1.4, 1.5)
			var grip := 1.0 - _ss(1.15, 1.3, t)
			var gl := _bk_t(Vector3(0, 0.75, 0.5))
			var gr := _bk_t(Vector3(0, -0.75, 0.5))
			var follow := _env(t, 1.15, 1.35, 1.8, 2.4)
			_t.wl = (_t.wl as Vector3).lerp(gl, _ss(0.0, 0.25, t) * grip).lerp(Vector3(-0.7, 1.4, -1.7), follow)
			_t.wr = (_t.wr as Vector3).lerp(gr, _ss(0.0, 0.25, t) * grip).lerp(Vector3(0.7, 1.4, -1.7), follow)
			kmul.wl = 1.0 + 2.0 * _env(t, 1.08, 1.12, 1.4, 1.5)
			kmul.wr = kmul.wl
			_t.fist_l = 0.8 * grip
			_t.fist_r = 0.8 * grip
			_t.lean = float(_t.lean) - 0.35 * up * (1.0 - down) + 0.55 * down * (1.0 - back)
			kmul.lean = 1.0 + 2.5 * _env(t, 1.08, 1.12, 1.4, 1.6)
			_t.rise = float(_t.rise) + 0.35 * up * (1.0 - down) - 0.4 * down * (1.0 - back)
			_t.head_p = float(_t.head_p) - 0.55 * up * (1.0 - down) + 0.1 * down
			_t.look = 1.0 - up * (1.0 - down)
			_t.eyes = 1.0 + 1.0 * _env(t, 0.8, 1.1, 1.5, 2.2)
			_t.jaw = 0.45 * _env(t, 1.0, 1.15, 1.5, 1.9)
			_t.halo_r = 1.75 + 0.8 * _env(t, 1.4, 1.5, 1.8, 2.6)
		"storm":
			# the book opens wide, arms spread, the halo of pages grows and spins, then volleys fly
			var a := _env(t, 0.0, 1.0, 3.0, 3.6)
			_t.bk = (_t.bk as Vector3).lerp(Vector3(-1.35, 3.0, -1.05), a)
			_t.bk_e = (_t.bk_e as Vector3).lerp(Vector3(-0.9, PI, 0.0), a)
			var thrust := 0.0
			for vt in [1.3, 1.9, 2.5]:
				thrust = maxf(thrust, _env(t, vt - 0.08, vt, vt + 0.05, vt + 0.35))
			_t.wl = (_t.wl as Vector3).lerp(Vector3(-1.7, 3.1, -0.8), a).lerp(Vector3(-0.9, 3.1, -2.0), thrust)
			_t.wr = (_t.wr as Vector3).lerp(Vector3(1.7, 3.1, -0.8), a).lerp(Vector3(0.9, 3.1, -2.0), thrust)
			_t.flex_l = lerpf(0.25, -0.7, a)
			_t.flex_r = lerpf(0.1, -0.7, a)
			_t.fist_l = 0.0
			_t.fist_r = lerpf(0.6, 0.3, a)
			_t.halo_r = lerpf(1.75, 3.4, a)
			_t.halo_h = lerpf(3.3, 2.9, a)
			_t.halo_spin = lerpf(0.35, 2.6, a)
			_t.halo_tilt = 0.25 * a
			_t.head_p = lerpf(float(_t.head_p), -0.28, a)
			_t.look = 0.6
			_t.lean = float(_t.lean) - 0.15 * a + 0.12 * thrust
			_t.rise = float(_t.rise) + 0.3 * a
			_t.eyes = 1.0 + 0.9 * a
			_t.glow = 1.0 + 1.5 * a
			_t.jaw = 0.3 * thrust
			_t.flare = 0.4 * a
		"chain":
			# the book swings back, he points, the chain lashes out, holds, then he throws to the side
			var aim := _aim_dir()
			var wind := _env(t, 0.0, 0.85, 1.0, 1.15)
			var held := _env(t, 1.0, 1.15, 2.0, 2.4)
			var throw := _env(t, 2.0, 2.2, 2.6, 3.2)
			_t.bk = (_t.bk as Vector3) + Vector3(0.5, 0.4, 0.55) * wind + aim * 0.6 * held + Vector3(-1.2, 0.2, -0.4) * throw
			_t.bk_e = (_t.bk_e as Vector3) + Vector3(0.6, -0.8, 0.0) * wind + Vector3(0.0, 1.2, 0.3) * throw
			kmul.bk = 1.0 + 2.0 * _env(t, 0.95, 1.0, 1.1, 1.3)
			_t.wr = (_t.wr as Vector3).lerp(_shoulder("r") + aim * 1.7, _env(t, 0.2, 0.75, 2.0, 2.2)).lerp(Vector3(-1.1, 2.7, -1.6), throw)
			kmul.wr = 1.5
			_t.point_r = _env(t, 0.3, 0.8, 1.9, 2.1)
			_t.fist_r = lerpf(0.6, 0.9, held)
			_t.twist = float(_t.twist) + 0.3 * wind - 0.15 * held - 0.6 * throw
			kmul.twist = 1.0 + 1.5 * throw
			_t.lean = float(_t.lean) + 0.18 * held
			_t.look = 1.0
			_t.head_p = lerpf(float(_t.head_p), 0.05, wind + held)
			_t.eyes = 1.0 + 0.8 * _env(t, 0.6, 0.85, 2.2, 2.8)
			_t.jaw = 0.35 * _env(t, 2.05, 2.15, 2.4, 2.7)
		"stagger":
			# the phase change: a violent recoil, the book knocked aside, he sags, then gathers himself
			var hit_k := _env(t, 0.0, 0.08, 0.3, 0.7)
			var sag := _env(t, 0.25, 0.7, 1.5, 2.4)
			_t.lean = float(_t.lean) - 0.55 * hit_k + 0.35 * sag
			kmul.lean = 2.5
			_t.twist = float(_t.twist) + 0.4 * hit_k
			_t.roll = 0.25 * hit_k - 0.12 * sag
			_t.rise = float(_t.rise) - 0.15 * hit_k - 0.6 * sag
			_t.hunch = 0.1 + 0.4 * sag
			_t.head_p = float(_t.head_p) - 0.6 * hit_k + 0.35 * sag
			_t.head_r = 0.3 * sag
			_t.jaw = 0.55 * hit_k + 0.15 * sag
			_t.eyes = 1.0 + 1.4 * hit_k - 0.6 * sag + (0.5 * sin(t * 31.0) * sag)
			_t.look = 0.0
			_t.bk = (_t.bk as Vector3) + Vector3(0.9, -0.5, -0.4) * hit_k + Vector3(0.3, -0.7, 0.2) * sag
			_t.bk_e = (_t.bk_e as Vector3) + Vector3(0.6, 0.9, 1.1) * hit_k + Vector3(0.5, 0.2, 0.3) * sag
			kmul.bk = 2.0
			_t.wl = (_t.wl as Vector3).lerp(Vector3(-1.6, 2.2, 0.1), hit_k).lerp(Vector3(-0.8, 1.2, -1.2), sag)
			_t.wr = (_t.wr as Vector3).lerp(Vector3(1.6, 2.4, 0.2), hit_k).lerp(Vector3(0.8, 1.2, -1.1), sag)
			_t.flex_l = 0.6 * sag
			_t.flex_r = 0.6 * sag
			_t.fist_l = 0.0
			_t.halo_r = 1.75 + 1.3 * hit_k - 0.4 * sag
			_t.halo_spin = 0.35 - 0.3 * sag
			_t.candle = 1.0 - 0.6 * sag
			_t.glow = 1.0 - 0.6 * sag
	if r >= 1.0:
		_clip = ""


func _targets_dead(kmul: Dictionary) -> void:
	var t := dead_t
	var conv := _env(t, 0.0, 0.15, 0.6, 1.2)
	var sink := _ss(0.6, 3.2, t)
	_t.lean = -0.6 * conv + 0.7 * sink
	kmul.lean = 2.0
	_t.rise = -0.2 * conv - 1.6 * sink
	_t.hunch = 0.55 * sink
	_t.head_p = -0.7 * conv + 0.8 * sink
	_t.head_r = 0.35 * sink
	_t.jaw = 0.6 * conv + 0.3 * sink
	_t.look = 0.0
	_t.eyes = 1.0 + 2.5 * conv - 3.5 * _ss(0.8, 1.8, t)
	_t.wl = Vector3(-1.7, 3.8, -0.4).lerp(Vector3(-0.9, 1.0, -0.9), sink)
	_t.wr = Vector3(1.7, 3.8, -0.4).lerp(Vector3(0.9, 1.0, -0.9), sink)
	_t.flex_l = -0.6 * conv + 0.7 * sink
	_t.flex_r = -0.6 * conv + 0.7 * sink
	_t.fist_l = 0.7 * sink
	_t.fist_r = 0.7 * sink
	_t.halo_r = 1.75
	_t.candle = 1.0 - _ss(1.0, 2.5, t)
	_t.glow = 1.0 + 2.0 * conv - _ss(1.0, 2.0, t)


## Unit direction to the look target (rig space), flattened a little.
func _aim_dir() -> Vector3:
	if look_at_point == Vector3.INF:
		return Vector3(0, -0.1, -1).normalized()
	var p := _rl(look_at_point) - Vector3(0, 3.0, -0.4)
	if p.length() < 0.1:
		return Vector3.FORWARD
	return p.normalized()


## Shoulder position in rig space (rest).
func _shoulder(sd: String) -> Vector3:
	var p := _gpos("uparm_" + sd)
	return Vector3(-p.x, p.y + float(_c.rise), -p.z)


# ---------------------------------------------------------------- posing
func _pose(bone: String, x: float, y := 0.0, z := 0.0) -> void:
	var i: int = _bi.get(bone, -1)
	if i < 0:
		return
	var ax: Array = _ax[i]
	var q: Quaternion = _rest_q[i]
	if x != 0.0:
		q = q * Quaternion(ax[0], x)
	if y != 0.0:
		q = q * Quaternion(ax[1], y)
	if z != 0.0:
		q = q * Quaternion(ax[2], z)
	_skel.set_bone_pose_rotation(i, q)


## The current global (skeleton space) pose of bone i, from the local poses set so far.
func _gpose(i: int) -> Transform3D:
	var t := Transform3D(Basis(_skel.get_bone_pose_rotation(i)), _skel.get_bone_pose_position(i))
	var p: int = _par[i]
	while p >= 0:
		t = Transform3D(Basis(_skel.get_bone_pose_rotation(p)), _skel.get_bone_pose_position(p)) * t
		p = _par[p]
	return t


## Global basis for bone i whose rest frame is turned so its axis points along dir and its rest bend
## normal n0 becomes n1.
func _aim_basis(i: int, dir: Vector3, n0: Vector3, n1: Vector3) -> Basis:
	var rb: Basis = (_rest_g[i] as Transform3D).basis.orthonormalized()
	var d0 := rb.y.normalized()
	var a0 := (n0 - d0 * n0.dot(d0)).normalized()
	var d1 := dir.normalized()
	var a1 := (n1 - d1 * n1.dot(d1))
	if a1.length() < 0.001:
		a1 = a0
	a1 = a1.normalized()
	var f0 := Basis(d0, a0, d0.cross(a0))
	var f1 := Basis(d1, a1, d1.cross(a1))
	return (f1 * f0.transposed()) * rb


func _set_global_basis(i: int, parent_g: Transform3D, g: Basis) -> void:
	var l := parent_g.basis.orthonormalized().inverse() * g
	_skel.set_bone_pose_rotation(i, l.get_rotation_quaternion())


## Two-bone IK of an arm: wrist to target (skeleton space), elbow toward pole.
func _ik_arm(sd: String, target: Vector3, pole: Vector3) -> Transform3D:
	var iu: int = _bi["uparm_" + sd]
	var i_f: int = _bi["forearm_" + sd]
	var gc := _gpose(_bi["clav_" + sd])
	var S := gc * (_rest_p[iu] as Vector3)
	var l1: float = _len["uparm_" + sd]
	var l2: float = _len["forearm_" + sd]
	var to := target - S
	var d := clampf(to.length(), absf(l1 - l2) + 0.05, (l1 + l2) * 0.995)
	var dirv := to.normalized() if to.length() > 0.001 else Vector3.DOWN
	var ca := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var pp := pole - dirv * pole.dot(dirv)
	if pp.length() < 0.001:
		pp = Vector3.BACK - dirv * dirv.z
	pp = pp.normalized()
	var E := S + dirv * (l1 * ca) + pp * (l1 * sqrt(maxf(0.0, 1.0 - ca * ca)))
	var W := S + dirv * d
	var n1 := (E - S).cross(W - E)
	var n0: Vector3 = _bend_n[sd]
	if n1.length() < 0.0001:
		n1 = n0
	n1 = n1.normalized()
	var gu := _aim_basis(iu, E - S, n0, n1)
	_set_global_basis(iu, gc, gu)
	var gU := Transform3D(gu, S)
	var gf := _aim_basis(i_f, W - E, n0, n1)
	_set_global_basis(i_f, gU, gf)
	return Transform3D(gf, E)


## A cloth bone hangs toward dir (skeleton space) by k (0..1), from what its parent gives it.
func _hang(i: int, parent_g: Transform3D, dir: Vector3, k: float) -> Transform3D:
	var inh := parent_g.basis.orthonormalized() * Basis(_rest_q[i] as Quaternion)
	var cur := inh.y.normalized()
	var want := cur.slerp(dir.normalized(), clampf(k, 0.0, 1.0))
	var g := inh
	var ax := cur.cross(want)
	if ax.length() > 0.0001:
		g = Basis(ax.normalized(), cur.angle_to(want)) * inh
	_set_global_basis(i, parent_g, g)
	return Transform3D(g, parent_g * (_rest_p[i] as Vector3))


func _pose_body(dt: float, speed: float, st: Dictionary) -> void:
	var rc := _recoil
	model.position = Vector3(0, float(_c.rise), 0)
	var lean: float = _c.lean
	var hunch: float = _c.hunch
	var tw: float = _c.twist
	var roll: float = _c.roll
	# the root sways a little as he floats
	_pose("root", 0.0, 0.0, 0.0)
	_pose("pelvis", lean * 0.15 + rc.x * 0.2, tw * 0.15, roll * 0.3 + 0.02 * sin(anim * 0.8))
	_pose("spine1", lean * 0.25 + hunch * 0.2 + rc.x * 0.3, tw * 0.25, roll * 0.3 + rc.z * 0.3)
	_pose("spine2", lean * 0.3 + hunch * 0.35 + rc.x * 0.3, tw * 0.3, roll * 0.25 + rc.z * 0.3)
	_pose("chest", lean * 0.3 + hunch * 0.45 + rc.x * 0.4 + 0.025 * sin(anim * 1.25), tw * 0.3 + rc.y * 0.2, roll * 0.15 + rc.z * 0.4)
	# the head follows the look target (yaw and pitch, limited), mixed with the action's own tilt
	var lw: float = clampf(_c.look, 0.0, 1.0)
	var ly := 0.0
	var lp := 0.0
	if look_at_point != Vector3.INF and lw > 0.0:
		var hp := _rl(look_at_point) - Vector3(0, 3.65 + float(_c.rise), -0.9)
		ly = clampf(atan2(-hp.x, -hp.z) - tw * 0.8, -1.0, 1.0)
		lp = clampf(atan2(-hp.y, Vector2(hp.x, hp.z).length()) - lean * 0.6 - hunch * 0.5, -0.6, 0.7)
	_look_y = lerpf(_look_y, ly * lw, minf(1.0, dt * 3.0))
	_look_p = lerpf(_look_p, lp, minf(1.0, dt * 3.0))
	var hpitch := lerpf(float(_c.head_p), _look_p, lw * 0.85)
	_pose("neck", hpitch * 0.4 + rc.x * 0.5, _look_y * 0.4 + float(_c.head_y) * 0.4, float(_c.head_r) * 0.4)
	_pose("head", hpitch * 0.6 + rc.x * 0.6, _look_y * 0.6 + float(_c.head_y) * 0.6, float(_c.head_r) * 0.6 + rc.z * 0.5)
	_pose("jaw", -float(_c.jaw) * 0.8)
	# arms: wrists to their targets (rig -> skeleton space), elbows out and back
	var r2s := _skel.global_transform.affine_inverse() * global_transform
	for sd in ["l", "r"]:
		var side := -1.0 if sd == "l" else 1.0
		var tgt: Vector3 = _c["w" + sd]
		var pole := Vector3(side * 1.0, -0.35, 0.55)
		var tw_s := r2s * tgt
		var pole_s := (r2s.basis * pole).normalized()
		var gf := _ik_arm(sd, tw_s, pole_s)
		var flex: float = _c["flex_" + sd]
		var point: float = _c["point_" + sd]
		_pose("hand_" + sd, flex * 0.8, 0.0, 0.0)
		var fist: float = clampf(_c["fist_" + sd], -0.2, 1.2)
		for f in ["index", "middle", "ring", "pinky", "thumb"]:
			var k := fist
			if f == "index":
				k = lerpf(fist, -0.15, point)
			elif f == "thumb":
				k = fist * 0.6 + point * 0.4
			else:
				k = lerpf(fist, maxf(fist, 1.0), point)
			for j in [1, 2]:
				var b: int = _bi.get("%s%d_%s" % [f, j, sd], -1)
				if b >= 0 and _curl.has(b):
					_skel.set_bone_pose_rotation(b, (_rest_q[b] as Quaternion) * Quaternion(_curl[b], k * (0.7 if j == 1 else 0.9)))
		# the bell sleeve hangs from the elbow toward the ground
		var gU := _gpose(_bi["uparm_" + sd])
		var s1: int = _bi.get("sleeve1_" + sd, -1)
		if s1 >= 0:
			var down := (r2s.basis * Vector3(0, -1, 0.05) + r2s.basis * -_vel_l * 0.03).normalized()
			var g1 := _hang(s1, gU, down, 0.55)
			var s2: int = _bi.get("sleeve2_" + sd, -1)
			if s2 >= 0:
				_hang(s2, g1, down, 0.5)
	_cloth_tick(dt, speed)


func _cloth_tick(dt: float, _speed: float) -> void:
	# model space motion: the model faces +Z (rig -Z)
	var vm := Vector3(-_vel_l.x, _vel_l.y, -_vel_l.z)
	var am := Vector3(-_acc_l.x, _acc_l.y, -_acc_l.z)
	var t := anim
	for k in _cloth:
		var c: Dictionary = _cloth[k]
		var tx := clampf(vm.z * 0.07 - am.z * 0.008, -0.55, 0.55) + float(_recoil.x) * -0.3
		var tz := clampf(-vm.x * 0.07 + am.x * 0.008 + _arch_yaw_rate * 0.05, -0.5, 0.5)
		var kk := 26.0 if k == "skirt" else 18.0
		c.vx += ((tx - c.x) * kk - c.vx * 4.0) * dt
		c.vz += ((tz - c.z) * kk - c.vz * 4.0) * dt
		c.x += c.vx * dt
		c.z += c.vz * dt
	var sk: Dictionary = _cloth.skirt
	var lift := clampf(-vm.y * 0.03, -0.2, 0.25) + float(_c.flare)
	for k in 8:
		var a := TAU * k / 8.0
		var ox := sin(a)
		var oz := cos(a)
		var flare := 0.05 + lift + 0.05 * sin(t * 1.6 + k * 1.3) + 0.03 * sin(t * 2.9 + k * 2.1)
		for j in 3:
			var w := [0.4, 0.35, 0.35][j] as float
			var wave := 0.04 * sin(t * 2.2 - j * 0.9 + k * 0.7)
			_pose("skirt%d_%d" % [k, j + 1], (sk.x + (-oz) * (flare + wave)) * w, 0.0, (sk.z + ox * (flare + wave)) * w)
	var cp: Dictionary = _cloth.cape
	for j in 3:
		var w2 := [0.3, 0.4, 0.45][j] as float
		var flut := 0.05 * sin(t * 1.9 - j * 1.1) + 0.03 * sin(t * 3.3 + j)
		_pose("cape%d" % (j + 1), (cp.x * 1.2 - 0.06 - flut - float(_c.flare) * 0.3) * w2 + float(_c.lean) * -0.25, 0.0, cp.z * w2)
	var so: Dictionary = _cloth.stole
	for sd in ["l", "r"]:
		for j in 2:
			var w3 := [0.5, 0.5][j] as float
			_pose("stole%d_%s" % [j + 1, sd], (so.x + 0.04 * sin(t * 2.1 + j) - float(_c.lean) * 0.5 - float(_c.hunch) * 0.5) * w3, 0.0, so.z * w3)


func _pose_book(dt: float) -> void:
	if _book == null:
		return
	var p: Vector3 = _c.bk
	if _death.has("book_p"):
		p = _death.book_p
	_book.position = p + Vector3(0, float(_c.rise), 0) * (0.0 if _death.has("book_p") else 1.0)
	var e: Vector3 = _c.bk_e if not _death.has("book_e") else _death.book_e
	_book.basis = Basis.from_euler(e).scaled(Vector3.ONE * BOOK_S)
	var o := clampf(_c.bk_open, 0.0, 1.05)
	var cl := 1.0 - o
	if _cov_r:
		_cov_r.rotation.y = -cl * PI * 0.5
		_cov_r.position.x = 0.16 * cl
	if _cov_l:
		_cov_l.rotation.y = cl * PI * 0.5
		_cov_l.position.x = -0.16 * cl
	if _write_page:
		_write_page.visible = _write_page.visible and o > 0.6
	# the quill tip correction (the hand is solved for the wrist; the quill is longer)
	if _clip == "write":
		var tip := _quill_tip_rig()
		_quill_fix = (_quill_fix + (_write_tip - tip) * minf(1.0, dt * 3.0)).limit_length(1.0)
	else:
		_quill_fix = _quill_fix.lerp(QUILL_GUESS, minf(1.0, dt * 2.0))


var _qtip: Node3D


func _quill_tip_rig() -> Vector3:
	if _qtip == null:
		_qtip = _socket("quill_tip")
	return to_local(_qtip.global_position)


## The quill's tip (world): ink sparks while he writes.
func quill_tip() -> Vector3:
	if _qtip == null:
		_qtip = _socket("quill_tip")
	return _qtip.global_position


# ---------------------------------------------------------------- halo, lights, chains, thread, page
func _tick_halo(dt: float) -> void:
	if _halo == null:
		return
	var mm := _halo.multimesh
	var t := anim
	var R: float = _c.halo_r
	var H: float = float(_c.halo_h) + float(_c.rise)
	var spin: float = _c.halo_spin
	var tilt: float = _c.halo_tilt
	if not _death.has("halo_t"):
		_halo_seed[0][3] = float(_halo_seed[0][3]) + dt * spin
	var base := float(_halo_seed[0][3])
	for i in HALO_N:
		var s: Array = _halo_seed[i]
		var g: float = _halo_gone[i]
		if g > 0.0:
			_halo_gone[i] = maxf(0.0, g - dt)
		var a := float(s[0]) + base * float(s[2])
		var r := R * (0.85 + 0.15 * float(s[2])) * (1.0 - clampf(g, 0.0, 1.0))
		var p := Vector3(cos(a) * r, H + float(s[1]) * 0.9 + 0.12 * sin(t * 1.3 + i), sin(a) * r + 0.25)
		p = Basis(Vector3.RIGHT, tilt) * p
		var face := Basis(Vector3.UP, -a + PI * 0.5) * Basis(Vector3.RIGHT, 0.3 * sin(t * 2.0 + i)) * Basis(Vector3.FORWARD, 0.25 * sin(t * 1.4 + i * 2.0))
		var sc := 1.0 - clampf(g * 3.0, 0.0, 1.0)
		if _death.has("halo_t"):
			sc = 0.0
		mm.set_instance_transform(i, Transform3D(face.scaled(Vector3.ONE * maxf(sc, 0.001)), p))


## Launch n halo pages (a page storm volley): they vanish and grow back.
func launch_pages(n: int) -> Array:
	var out: Array = []
	var idx := range(HALO_N)
	idx.shuffle()
	for i in idx:
		if out.size() >= n:
			break
		if float(_halo_gone[i]) <= 0.0:
			_halo_gone[i] = 1.4
			var s: Array = _halo_seed[i]
			var a := float(s[0]) + float(_halo_seed[0][3]) * float(s[2])
			var p := Vector3(cos(a) * float(_c.halo_r), float(_c.halo_h) + float(_c.rise) + float(s[1]) * 0.9, sin(a) * float(_c.halo_r) + 0.25)
			out.append(to_global(p))
	return out


func _tick_lights(dt: float) -> void:
	_flicker = lerpf(_flicker, randf_range(0.75, 1.15), minf(1.0, dt * 14.0))
	var eyes := clampf(_c.eyes, 0.0, 4.0)
	var glowv := clampf(_c.glow, 0.0, 4.0)
	var cand := clampf(_c.candle, 0.0, 1.5)
	if _eye_mat:
		_eye_mat.set_shader_parameter("k", eyes * 1.3)
	if _mats.has("a_eye"):
		(_mats.a_eye as ShaderMaterial).set_shader_parameter("emit_energy", 16.0 * eyes)
	for k in ["a_rune", "a_ink", "a_parch"]:
		if _mats.has(k):
			var base := {"a_rune": 6.0, "a_ink": 6.0, "a_parch": 0.9}[k] as float
			(_mats[k] as ShaderMaterial).set_shader_parameter("emit_energy", base * glowv)
	if _l_face:
		_l_face.light_energy = 1.3 * eyes
	if _l_book:
		_l_book.light_energy = 0.6 + 0.9 * glowv
	if _l_candle:
		_l_candle.light_energy = 2.6 * cand * _flicker
	if _l_candle2:
		_l_candle2.light_energy = 2.2 * cand * (2.0 - _flicker)
	if _flame_mat:
		_flame_mat.set_shader_parameter("k", cand)
	for f in _flip:
		(f.mat as ShaderMaterial).set_shader_parameter("glowk", 0.6 * glowv)


func _tick_chains(dt: float) -> void:
	if _chains.is_empty() or _book == null:
		return
	var g := Vector3(0, -9.0, 0) * dt * dt
	for ci in _chains.size():
		var c: Dictionary = _chains[ci]
		var mmi: MultiMeshInstance3D = c.mm
		var a: Vector3 = (c.anchor as Node3D).global_position
		var b: Vector3 = _book.global_transform * Vector3(-0.85 if ci == 0 else 0.85, -0.6, 0.0)
		var gone := _death.has("chain_free")
		var pts: Array = c.pts
		var old: Array = c.old
		if not c.init:
			for i in CHAIN_N:
				pts[i] = a.lerp(b, float(i) / (CHAIN_N - 1))
				old[i] = pts[i]
			c.init = true
		var dist := a.distance_to(b)
		var seg := maxf(dist * 1.06, 2.2) / (CHAIN_N - 1)
		for i in CHAIN_N:
			var p: Vector3 = pts[i]
			var vel: Vector3 = (p - (old[i] as Vector3)) * 0.97
			old[i] = p
			pts[i] = p + vel + g
		for it in 3:
			if not gone:
				pts[0] = a
				pts[CHAIN_N - 1] = b
			elif _death.has("book_p"):
				pts[CHAIN_N - 1] = b
			for i in CHAIN_N - 1:
				var p0: Vector3 = pts[i]
				var p1: Vector3 = pts[i + 1]
				var d := p1 - p0
				var l := d.length()
				if l < 0.0001:
					continue
				var corr := d * (0.5 * (l - seg) / l)
				var pin0 := i == 0 and not gone
				var pin1 := i + 1 == CHAIN_N - 1
				if pin0:
					pts[i + 1] = p1 - corr * 2.0
				elif pin1:
					pts[i] = p0 + corr * 2.0
				else:
					pts[i] = p0 + corr
					pts[i + 1] = p1 - corr
			if _death.has("book_p"):
				var fl := floor_y if floor_y != -INF else global_position.y - 0.6
				for i in CHAIN_N:
					if (pts[i] as Vector3).y < fl + 0.04:
						pts[i] = Vector3((pts[i] as Vector3).x, fl + 0.04, (pts[i] as Vector3).z)
		_draw_links(mmi.multimesh, pts, 0, (CHAIN_N - 1) * 2)
		mmi.visible = not _death.has("chains_off")
	# the grab chain: from the book's edge to the chain target, a little wave along it
	if _grab:
		var mm := _grab.multimesh
		if chain_to == Vector3.INF or dead_t >= 0.0:
			mm.visible_instance_count = 0
		else:
			var a2 := _book.global_transform * Vector3(0, 0, 0.3)
			var d2 := chain_to - a2
			var n := clampi(int(d2.length() / 0.11), 2, mm.instance_count)
			var side := d2.cross(Vector3.UP).normalized()
			var pts2: Array = []
			for i in n + 1:
				var u := float(i) / n
				var wv := sin(u * PI) * (0.25 * sin(anim * 18.0 + u * 9.0))
				pts2.append(a2 + d2 * u + side * wv + Vector3(0, -sin(u * PI) * 0.4, 0))
			_draw_links(mm, pts2, 0, n)
			mm.visible_instance_count = n


func _draw_links(mm: MultiMesh, pts: Array, from: int, count: int) -> void:
	var segs := pts.size() - 1
	if segs <= 0:
		return
	for k in count:
		var u := (float(k) + 0.5) / count * segs
		var i := clampi(int(u), 0, segs - 1)
		var f := u - i
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var p := p0.lerp(p1, f)
		var d := (p1 - p0)
		if d.length() < 0.0001:
			d = Vector3.DOWN
		d = d.normalized()
		var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		var x := d.cross(up).normalized()
		var y := d
		var z := x.cross(y)
		var b := Basis(x, y, z)
		# alternate the links' planes; a torus lies in its XZ plane: stand it along the chain
		b = b * Basis(Vector3.FORWARD, PI * 0.5) * Basis(Vector3.RIGHT, 0.0 if (from + k) % 2 == 0 else PI * 0.5) * Basis.from_scale(Vector3(1.5, 1.0, 1.0))
		mm.set_instance_transform(from + k, Transform3D(b, p))


func _tick_thread(dt: float) -> void:
	if _thread == null:
		return
	var on := thread_to != Vector3.INF and dead_t < 0.0
	_thread_k = move_toward(_thread_k, 1.0 if on else 0.0, dt * (3.0 if on else 4.0))
	_thread.visible = _thread_k > 0.01
	_thread_page.visible = _thread.visible and _clip == "read" and _clip_t > 1.1 and _clip_t < 2.6
	if not _thread.visible:
		return
	var a := _finger_tip()
	var b := thread_to if thread_to != Vector3.INF else a
	var mid := a.lerp(b, 0.5)
	var d := b - a
	var l := d.length()
	if l < 0.05:
		_thread.visible = false
		return
	var y := d / l
	var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
	var z := x.cross(y)
	var w := (0.6 + 0.4 * sin(anim * 30.0)) * _thread_k
	_thread.global_transform = Transform3D(Basis(x * w, y * l, z * w), mid)
	_thread_mat.albedo_color.a = 0.85 * _thread_k
	if randf() < 0.6:
		var u := randf()
		if Game.I:
			Game.I.vfx.glow(a.lerp(b, u), Vfx.rand_dir() * 0.3, INK, 0.12, 0.35, 1.0)
	if _thread_page.visible:
		# the page flies from the wizard's book to his
		var k := clampf((_clip_t - 1.1) / 1.4, 0.0, 1.0)
		var pk := smoothstep(0.0, 1.0, k)
		var bp := tip_pos()
		var p := b.lerp(bp, pk) + Vector3(0, sin(pk * PI) * 0.8, 0)
		_thread_page.global_transform = Transform3D(Basis(Vector3.UP, anim * 5.0) * Basis(Vector3.RIGHT, sin(anim * 7.0) * 0.6), p)
		if k >= 0.98:
			flip_page(0.35)


func _finger_tip() -> Vector3:
	var i: int = _bi.get("index2_l", -1)
	if i < 0:
		return tip_pos()
	var g := _skel.global_transform * _gpose(i)
	return g * Vector3(0, 0.22, 0)


func _tick_page(dt: float) -> void:
	if _page == null:
		return
	# the words on the book's right page appear as he writes them
	if _clip == "write" and _clip_t < _clip_len:
		_write_page.visible = true
		_write_mat.set_shader_parameter("reveal", clampf((_clip_t - 0.35) / 2.1, 0.0, 1.0))
		_write_mat.set_shader_parameter("burn", 0.0)
	elif _page_t < 0.0 and _write_page.visible and _clip != "show":
		_write_mat.set_shader_parameter("reveal", 1.0)
	if _page_t < 0.0:
		return
	_page_t += dt
	var hold := float(_page_info.get("hold", 7.0))
	var t := _page_t
	# rises out of the book, unrolls, hangs high above it with a slow sway, then burns away
	var rise := smoothstep(0.0, 0.9, t)
	var from := _book.position + Vector3(0, 0.3, 0)
	var to := Vector3(-2.75, 4.6 + float(_c.rise), -1.3)   # beside his head, over the book: his face and the page both read
	_page.position = from.lerp(to, rise) + Vector3(0.12 * sin(t * 0.9), 0.08 * sin(t * 1.3), 0)
	_page.scale = Vector3(lerpf(0.25, 1.0, rise), lerpf(0.05, 1.0, smoothstep(0.3, 1.1, t)), 1.0)
	_page_mat.set_shader_parameter("reveal", clampf((t - 0.5) / 1.1, 0.0, 1.0))
	_page_mat.set_shader_parameter("light", 1.0 + 0.4 * exp(-maxf(0.0, t - 1.6) * 2.0))
	var burn := clampf((t - hold) / 1.2, 0.0, 1.0)
	_page_mat.set_shader_parameter("burn", burn)
	if burn > 0.0 and burn < 1.0 and randf() < 0.5 and Game.I:
		var gp := _page.global_position + Vector3(randf_range(-1.4, 1.4), -0.9 + burn * 1.8, 0)
		Game.I.vfx.glow(gp, Vector3(0, 1.2, 0) + Vfx.rand_dir() * 0.4, Color(1.0, 0.5, 0.15), 0.14, 0.8, 1.0)
	if dead_t >= 0.0 and burn <= 0.0:
		_page_t = maxf(_page_t, hold)
	if burn >= 1.0:
		_page_t = -1.0
		_page.visible = false
		_write_page.visible = false


func _tick_flips(dt: float) -> void:
	for f in _flip:
		if float(f.t) < 0.0:
			continue
		f.t = float(f.t) + dt / maxf(float(f.dur), 0.05)
		var m: ShaderMaterial = f.mat
		m.set_shader_parameter("turn", clampf(f.t, 0.0, 1.0))
		if float(f.t) >= 1.0:
			f.t = -1.0
			(f.mi as MeshInstance3D).visible = false
	# pages flutter while the book is busy
	if dead_t < 0.0 and _clip in ["intro", "read", "storm"] and float(_c.bk_open) > 0.8:
		var rate := 0.0
		match _clip:
			"intro": rate = 9.0 if _clip_t > 3.45 and _clip_t < 4.4 else 0.0
			"read": rate = 4.0 if _clip_t > 1.3 and _clip_t < 2.5 else 0.0
			"storm": rate = 7.0 if _clip_t > 0.3 else 0.0
		if rate > 0.0 and randf() < dt * rate:
			flip_page(0.3)


# ---------------------------------------------------------------- death
func _tick_death(dt: float) -> void:
	var t := dead_t
	var v := Game.I.vfx if Game.I else null
	if not _death.has("start"):
		_death.start = true
		_death.book_p = _book.position
		_death.book_e = _book.basis.orthonormalized().get_euler()
		_death.book_v = Vector3(randf_range(-0.6, 0.6), 1.5, -1.2)
		_death.halo_t = 0.0
		_death.chain_free = true
		_thread_k = 0.0
		chain_to = Vector3.INF
		thread_to = Vector3.INF
		if v:
			# the halo breaks: pages scatter like leaves
			for i in HALO_N:
				var a := TAU * i / HALO_N
				var p := to_global(Vector3(cos(a) * float(_c.halo_r), float(_c.halo_h), sin(a) * float(_c.halo_r)))
				v.debris("leaf", p, 2, 5.0, 0.3, 3.5, Vector3(cos(a), 0.6, sin(a)), 0.6, Color(0.92, 0.85, 0.66))
	# the book falls, lands face down, its covers tented (a dropped book, not a flat board), and burns
	var fl := _floor_local()
	var bp: Vector3 = _death.book_p
	var bv: Vector3 = _death.book_v
	_c.bk_open = lerpf(float(_c.bk_open), DEATH_BOOK_OPEN, minf(1.0, dt * 4.0))
	var fold := (1.0 - clampf(_c.bk_open, 0.0, 1.0)) * PI * 0.5
	var tent := 0.02 + BOOK_S * (BOOK_W * sin(fold) + PAGE_Z * cos(fold))   # the spine's height over the floor
	if not _death.has("book_down"):
		bv.y -= 9.8 * dt
		bp += bv * dt
		var e: Vector3 = _death.book_e
		_death.book_e = e.lerp(Vector3(PI * 0.5, e.y + 0.6, 0.0), minf(1.0, dt * 2.5))
		if bp.y <= fl + tent:
			bp.y = fl + tent
			_death.book_down = t
			if Game.I:
				Game.I.audio.sfx("wood", to_global(bp), 1.0, 0.7)
				Game.I.audio.body_fall(to_global(bp), true)
				v.burst(to_global(bp), 30, Color(0.95, 0.9, 0.75), INK, 4.0, 0.4, 0.6, Vector3.UP, 0.8)
				v.debris("leaf", to_global(bp) + Vector3(0, 0.3, 0), 18, 4.0, 0.3, 4.0, Vector3.UP, 0.9, Color(0.93, 0.86, 0.68))
		_death.book_p = bp
		_death.book_v = bv
	else:
		var bt: float = t - float(_death.book_down)
		var burn := clampf((bt - 0.6) / 4.5, 0.0, 1.0)
		for mi in _book_meshes:
			if is_instance_valid(mi):
				(mi as GeometryInstance3D).set_instance_shader_parameter("dissolve", burn)
		bp.y = fl + tent
		_death.book_p = bp
		if v and bt > 0.3 and burn < 1.0 and randf() < dt * 30.0:
			var fp := to_global(bp) + Vector3(randf_range(-0.8, 0.8), 0.1, randf_range(-0.6, 0.6))
			v.flame(fp, Vector3(0, randf_range(1.5, 3.0), 0), Color(1.0, 0.5, 0.15), randf_range(0.25, 0.5), 0.7)
			if randf() < 0.3:
				v.smoke(fp + Vector3(0, 0.6, 0), Vector3(0, 1.2, 0), Color(0.12, 0.1, 0.09), 0.6, 2.0, 0.5)
		if _l_book:
			_l_book.light_color = Color(1.0, 0.55, 0.2)
			_l_book.light_energy = 2.2 * (1.0 - burn) * _flicker
		if burn >= 1.0:
			_book.visible = false
	# he crumbles from the top down, embers and ash
	var crumble := clampf((t - 1.4) / 3.2, 0.0, 1.0)
	for mi in _meshes:
		if is_instance_valid(mi):
			(mi as GeometryInstance3D).set_instance_shader_parameter("dissolve", crumble)
	if v and crumble > 0.0 and crumble < 1.0:
		var hy := lerpf(4.0, 0.4, crumble) + float(_c.rise)
		for i in 2:
			var a := randf() * TAU
			var p := to_global(Vector3(cos(a) * 0.7, hy, sin(a) * 0.6 + 0.2))
			v.glow(p, Vector3(randf_range(-0.6, 0.6), randf_range(0.5, 1.8), randf_range(-0.6, 0.6)), Color(1.0, 0.45, 0.12), 0.1, 1.2, 0.8)
		if randf() < dt * 12.0:
			v.smoke(to_global(Vector3(randf_range(-0.6, 0.6), hy, randf_range(-0.4, 0.6))), Vector3(0, 0.8, 0), Color(0.16, 0.15, 0.15), 0.9, 2.2, 0.5)
	if crumble >= 1.0 and not _death.has("gone"):
		_death.gone = true
		model.visible = false
		_halo.visible = false
		_death.chains_off = true
	for f in _flames:
		(f as Node3D).visible = crumble < 0.35
