class_name CharMats
## Materials for the skinned characters, weapons and dummies. The glb files carry only material
## names (c_steel, c_robe, ...); apply() swaps them for PBR materials made from the tiling textures in
## assets/textures/chars (metric UVs: one UV unit is one metre). Tinted cloth gets its own copy.

const TEX := "res://assets/textures/chars/%s_%s.jpg"
const WTEX := "res://assets/src/textures/%s/%s_%s.jpg"
## Cloth is drawn from both sides (open robes, capes and sleeves).
const CLOTH := ["c_robe", "c_robe_trim", "c_tabard", "c_trim", "c_cape", "c_hat", "c_dark_cloth", "c_plume", "c_beard", "c_fur", "c_straw"]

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
		"c_skin": return plain(Color(0.72, 0.53, 0.43), 0.55)
		"c_beard": return plain(Color(0.6, 0.58, 0.55), 0.95)
		"c_eye": return plain(Color(0.5, 0.9, 1.0), 0.3, 0.0, Color(0.5, 0.9, 1.0), 6.0)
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
	return null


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
