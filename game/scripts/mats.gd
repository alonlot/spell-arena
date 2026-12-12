class_name Mats
## Material library. Models exported from Blender carry only material names;
## apply() swaps them for PBR materials made from the CC0 textures.

const TEX := "res://assets/src/textures/%s/%s_%s.jpg"
const FOLIAGE := preload("res://shaders/foliage.gdshader")

static var _cache := {}
static var _tex_cache := {}


static func tex(name: String, kind: String) -> Texture2D:
	var p := TEX % [name, name, kind]
	if _tex_cache.has(p):
		return _tex_cache[p]
	var t: Texture2D = load(p) if ResourceLoader.exists(p) else null
	_tex_cache[p] = t
	return t


## PBR material from a Poly Haven texture set. world = triplanar in world space (for buildings).
static func pbr(tex_name: String, scale := 1.0, tint := Color.WHITE, world := false, rough := -1.0, metal := 0.0) -> ORMMaterial3D:
	var m := ORMMaterial3D.new()
	m.albedo_texture = tex(tex_name, "diff")
	m.albedo_color = tint
	var n := tex(tex_name, "nor_gl")
	if n:
		m.normal_enabled = true
		m.normal_texture = n
		m.normal_scale = 1.0
	var arm := tex(tex_name, "arm")
	if arm:
		m.orm_texture = arm
	if rough >= 0.0:
		m.roughness = rough
	m.metallic = metal
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if world:
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_triplanar_sharpness = 4.0
		m.uv1_scale = Vector3.ONE / scale
	else:
		m.uv1_scale = Vector3(scale, scale, scale)
	return m


static func plain(color: Color, rough := 0.8, metal := 0.0, emission := Color.BLACK, emission_energy := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if emission_energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = emission_energy
	return m


static func foliage(albedo: String, leaf: bool, tint := Color.WHITE, normal := "", uv := Vector2.ONE, wind := 1.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FOLIAGE
	m.set_shader_parameter("albedo_tex", load(albedo))
	m.set_shader_parameter("leaf", leaf)
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("uv_scale", uv)
	m.set_shader_parameter("wind", wind)
	if normal != "":
		m.set_shader_parameter("normal_tex", load(normal))
		m.set_shader_parameter("use_normal", true)
	return m


static func get_mat(name: String) -> Material:
	if _cache.has(name):
		return _cache[name]
	var m: Material = _make(name)
	_cache[name] = m
	return m


static func _make(name: String) -> Material:
	match name:
		# world (triplanar)
		"stone": return pbr("castle_wall_slates", 3.0, Color(0.95, 0.93, 0.9), true)
		"stone_block": return pbr("medieval_blocks_02", 2.5, Color.WHITE, true)
		"stone_dark": return pbr("castle_wall_slates", 2.2, Color(0.62, 0.6, 0.58), true)
		"rock": return pbr("rock_face", 4.0, Color.WHITE, true)
		"plaster": return pbr("white_plaster_rough_01", 2.5, Color(0.95, 0.9, 0.82), true)
		"timber": return pbr("medieval_wood", 1.5, Color(0.55, 0.42, 0.32), true)
		"planks": return pbr("wood_planks", 2.0, Color(0.8, 0.72, 0.65), true)
		"thatch": return pbr("thatch_roof_angled", 2.5, Color.WHITE, true)
		"slate_roof": return pbr("roof_slates_02", 2.0, Color(0.8, 0.82, 0.88), true)
		"red_roof": return pbr("roof_slates_02", 2.0, Color(1.0, 0.5, 0.38), true)
		"cobble": return pbr("cobblestone_floor_01", 2.5, Color.WHITE, true)
		"iron": return plain(Color(0.18, 0.18, 0.19), 0.5, 1.0)
		"window": return plain(Color(0.1, 0.07, 0.04), 0.4, 0.0, Color(1.0, 0.62, 0.28), 2.2)
		"banner": return pbr("quatrefoil_jacquard_fabric", 1.0, Color(0.75, 0.12, 0.1))
		"banner_blue": return pbr("quatrefoil_jacquard_fabric", 1.0, Color(0.15, 0.25, 0.7))
		"hay": return pbr("thatch_roof_angled", 1.0, Color(1.1, 1.0, 0.75), true)
		"water_well": return plain(Color(0.05, 0.12, 0.15), 0.05)
		"visor_dark": return plain(Color(0.06, 0.05, 0.045), 0.9)
		"rune": return plain(Color(0.2, 0.9, 0.75), 0.4, 0.0, Color(0.3, 1.0, 0.8), 3.0)
		"sail": return pbr("fabric_leather_02", 1.5, Color(1.6, 1.5, 1.35))
		"crop": return pbr("leafy_grass", 1.5, Color(0.9, 1.0, 0.55), true)
		"fire": return plain(Color(1, 0.5, 0.15), 1.0, 0.0, Color(1.0, 0.45, 0.1), 6.0)
		# trees
		"bark", "pine_bark": return foliage("res://assets/src/textures/bark_brown_02/bark_brown_02_diff.jpg", false,
				Color(0.85, 0.8, 0.75) if name == "bark" else Color(0.7, 0.58, 0.5),
				"res://assets/src/textures/bark_brown_02/bark_brown_02_nor_gl.jpg", Vector2(1.0, 1.0), 1.0)
		"leaves": return foliage("res://assets/textures/leaf_cluster.png", true, Color(0.9, 0.95, 0.8))
		"needles": return foliage("res://assets/textures/pine_branch.png", true, Color(0.75, 0.85, 0.75))
		# characters and weapons
		"armor_steel", "steel": return pbr("metal_plate", 1.5, Color(0.85, 0.86, 0.9), false, 0.32, 1.0)
		"mail": return pbr("metal_plate", 6.0, Color(0.45, 0.46, 0.5), false, 0.5, 1.0)
		"dark_steel": return pbr("metal_plate", 1.5, Color(0.42, 0.42, 0.45), false, 0.45, 1.0)
		"tabard": return pbr("quatrefoil_jacquard_fabric", 2.0, Color(0.6, 0.1, 0.08))
		"leather": return pbr("fabric_leather_02", 2.0, Color(0.55, 0.38, 0.28))
		"gold": return plain(Color(0.95, 0.72, 0.36), 0.28, 1.0)
		"visor": return plain(Color(0.01, 0.01, 0.01), 0.7)
		"skin": return plain(Color(0.78, 0.58, 0.48), 0.6)
		"beard": return plain(Color(0.75, 0.74, 0.72), 0.9)
		"robe": return pbr("fabric_leather_02", 3.0, Color(0.22, 0.14, 0.42))
		"robe_trim": return pbr("quatrefoil_jacquard_fabric", 3.0, Color(0.85, 0.65, 0.3))
		"eye_glow": return plain(Color(0.4, 0.85, 1.0), 0.3, 0.0, Color(0.4, 0.85, 1.0), 8.0)
		"cloth_dark": return pbr("fabric_leather_02", 3.0, Color(0.2, 0.17, 0.15))
		"wood": return pbr("medieval_wood", 1.0, Color(0.75, 0.6, 0.45))
		"string": return plain(Color(0.85, 0.8, 0.7), 0.9)
		"crystal": return plain(Color(0.4, 0.75, 1.0), 0.1, 0.0, Color(0.35, 0.7, 1.0), 4.0)
	return null


## Replace materials named in the library on every mesh below node.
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
			if m:
				mi.set_surface_override_material(i, m)


## Load a glb, return a new instance with library materials.
static func model(path: String, overrides := {}) -> Node3D:
	var scene: PackedScene = load(path)
	var n: Node3D = scene.instantiate()
	apply(n, overrides)
	return n


## First mesh found in a model (for MultiMesh use), with library materials baked onto the surfaces.
static func mesh_of(path: String) -> ArrayMesh:
	var n := (load(path) as PackedScene).instantiate()
	var mi: MeshInstance3D = n.find_children("*", "MeshInstance3D", true, false)[0]
	var src: ArrayMesh = mi.mesh
	var mesh: ArrayMesh = src.duplicate()
	for i in mesh.get_surface_count():
		var sm := mesh.surface_get_material(i)
		if sm:
			var m := get_mat(sm.resource_name)
			if m:
				mesh.surface_set_material(i, m)
	n.free()
	return mesh
