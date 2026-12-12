class_name World
extends Node3D
## Builds the static world: terrain, water, sky and light. Structures and foliage
## are added by structures.gd and foliage.gd.

const TERRAIN_SHADER := preload("res://shaders/terrain.gdshader")
const WATER_SHADER := preload("res://shaders/water.gdshader")
const HDRI := "res://assets/src/hdri/kloofendal_48d_partly_cloudy_puresky_2k.hdr"
## Direction toward the sun in the HDRI panorama (found from its brightest pixel).
const SUN_DIR := Vector3(0.374, 0.743, -0.555)

var env: Environment
var sun: DirectionalLight3D
var macro_noise: NoiseTexture2D
var terrain_body: StaticBody3D


func build(quality: int = 2) -> void:
	TD.build()
	macro_noise = _noise_tex(0.008, 256, false)
	_build_environment(quality)
	_build_terrain()
	_build_water()
	_build_mist(quality)


# ---------------------------------------------------------------- environment
func _build_environment(quality: int) -> void:
	var we := WorldEnvironment.new()
	env = Environment.new()
	var sky := Sky.new()
	var sm := PanoramaSkyMaterial.new()
	sm.panorama = load(HDRI)
	sm.energy_multiplier = 1.0
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.85
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.ssao_enabled = quality >= 1
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.6
	env.ssao_detail = 0.6
	env.ssil_enabled = quality >= 2
	env.ssil_radius = 4.0
	env.ssr_enabled = false
	env.sdfgi_enabled = quality >= 3
	env.sdfgi_use_occlusion = true
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.4
	# aerial perspective: distant hills fade into the sky color
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.62, 0.7, 0.8)
	env.fog_light_energy = 1.0
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.0
	env.fog_height = 10.0
	env.fog_height_density = 0.0
	env.volumetric_fog_enabled = quality >= 2
	env.volumetric_fog_density = 0.0025
	env.volumetric_fog_albedo = Color(0.85, 0.88, 0.92)
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 80.0
	env.volumetric_fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.05
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.light_energy = 2.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 140.0 if quality >= 2 else 80.0
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.2
	sun.light_angular_distance = 0.6
	sun.light_volumetric_fog_energy = 1.4
	add_child(sun)
	sun.look_at_from_position(Vector3.ZERO, -SUN_DIR, Vector3.UP)


# ---------------------------------------------------------------- mist
## Low mist over the river and the lake and between the trees of the woods. These are fog
## volumes, so they need volumetric fog (quality 2 and up). Lower qualities get height fog only.
func _build_mist(quality: int) -> void:
	env.fog_height = 1.5
	env.fog_height_density = 0.012
	if quality < 2:
		return
	var tex := NoiseTexture3D.new()
	tex.width = 64
	tex.height = 32
	tex.depth = 64
	tex.seamless = true
	var n := FastNoiseLite.new()
	n.frequency = 0.05
	n.fractal_octaves = 3
	tex.noise = n
	var water := FogMaterial.new()
	water.density = 0.45
	water.albedo = Color(0.86, 0.9, 0.95)
	water.height_falloff = 0.9
	water.edge_fade = 0.7
	water.density_texture = tex
	var wood := water.duplicate() as FogMaterial
	wood.density = 0.22
	wood.albedo = Color(0.8, 0.86, 0.82)
	wood.height_falloff = 0.35
	# river: boxes along its bends
	var x := -125.0
	while x < 125.0:
		var z := TD.river_z(x + 7.0)
		var dz := TD.river_z(x + 14.0) - TD.river_z(x)
		_mist(Vector3(x + 7.0, TD.WATER_Y + 1.0, z), Vector3(18.0, 3.0, 12.0), atan2(-dz, 14.0), water, RenderingServer.FOG_VOLUME_SHAPE_BOX)
		x += 14.0
	_mist(Vector3(TD.LAKE.x, TD.WATER_Y + 1.2, TD.LAKE.z), Vector3(TD.LAKE.r * 2.3, 3.5, TD.LAKE.r * 2.3), 0.0, water, RenderingServer.FOG_VOLUME_SHAPE_CYLINDER)
	for f in TD.FORESTS:
		var h := TD.height_at(f.x, f.z)
		_mist(Vector3(f.x, h + 2.0, f.z), Vector3(f.r * 1.7, 7.0, f.r * 1.7), 0.0, wood, RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID)


func _mist(pos: Vector3, size: Vector3, yaw: float, mat: FogMaterial, shape: int) -> void:
	var v := FogVolume.new()
	v.shape = shape
	v.size = size
	v.material = mat
	v.position = pos
	v.rotation.y = yaw
	add_child(v)


# ---------------------------------------------------------------- terrain
func _build_terrain() -> void:
	var n := TD.N
	var n1 := n + 1
	var cell := TD.CELL
	var half := TD.MAP_HALF
	var chunk := 52 # cells per chunk side (260 / 5)
	var mat := ShaderMaterial.new()
	mat.shader = TERRAIN_SHADER
	mat.set_shader_parameter("control", _control_texture())
	mat.set_shader_parameter("macro_noise", macro_noise)
	var L := {
		"grass": "leafy_grass", "forest": "forest_leaves_02", "dirt": "rocky_trail", "rock": "rock_face",
		"sand": "coast_sand_01", "snow": "snow_02", "cobble": "cobblestone_floor_01",
	}
	for k in L:
		mat.set_shader_parameter(k + "_a", Mats.tex(L[k], "diff"))
		if k != "snow":
			mat.set_shader_parameter(k + "_n", Mats.tex(L[k], "nor_gl"))
	mat.set_shader_parameter("map_half", half)
	mat.set_shader_parameter("water_y", TD.WATER_Y)

	# normals from the height grid
	var normals := PackedVector3Array()
	normals.resize(n1 * n1)
	for iz in n1:
		for ix in n1:
			var hl := TD.grid_height(maxi(ix - 1, 0), iz)
			var hr := TD.grid_height(mini(ix + 1, n), iz)
			var hd := TD.grid_height(ix, maxi(iz - 1, 0))
			var hu := TD.grid_height(ix, mini(iz + 1, n))
			normals[iz * n1 + ix] = Vector3(hl - hr, 2.0 * cell, hd - hu).normalized()

	for cz in range(0, n, chunk):
		for cx in range(0, n, chunk):
			var verts := PackedVector3Array()
			var nrms := PackedVector3Array()
			var uvs := PackedVector2Array()
			var tangents := PackedFloat32Array()
			var idx := PackedInt32Array()
			var w := mini(chunk, n - cx) + 1
			var h := mini(chunk, n - cz) + 1
			for j in h:
				for i in w:
					var ix := cx + i
					var iz := cz + j
					var p := Vector3(-half + ix * cell, TD.grid_height(ix, iz), -half + iz * cell)
					verts.append(p)
					var nn := normals[iz * n1 + ix]
					nrms.append(nn)
					uvs.append(Vector2(p.x, p.z) / 3.0)
					var t := Vector3(1, 0, 0) - nn * nn.x
					t = t.normalized()
					tangents.append_array([t.x, t.y, t.z, 1.0])
			for j in h - 1:
				for i in w - 1:
					var a := j * w + i
					idx.append_array([a, a + 1, a + w, a + 1, a + w + 1, a + w])
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = verts
			arr[Mesh.ARRAY_NORMAL] = nrms
			arr[Mesh.ARRAY_TANGENT] = tangents
			arr[Mesh.ARRAY_TEX_UV] = uvs
			arr[Mesh.ARRAY_INDEX] = idx
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(0, mat)
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.name = "Terrain_%d_%d" % [cx, cz]
			add_child(mi)

	# collision: one height map, same grid
	terrain_body = StaticBody3D.new()
	terrain_body.name = "TerrainBody"
	var shape := HeightMapShape3D.new()
	shape.map_width = n1
	shape.map_depth = n1
	shape.map_data = TD.heights
	var cs := CollisionShape3D.new()
	cs.shape = shape
	terrain_body.add_child(cs)
	add_child(terrain_body)


## Control map: r = dirt road, g = forest floor, b = cobble, a = meadow.
func _control_texture() -> ImageTexture:
	var res := 260
	var img := Image.create(res, res, false, Image.FORMAT_RGBA8)
	var half := TD.MAP_HALF
	var px := 2.0 * half / res
	var road := PackedFloat32Array()
	road.resize(res * res)
	# roads: rasterize each segment only in its own bounding box
	for r in TD.ROADS:
		for s in range(r.size() - 1):
			var a: Vector2 = r[s]
			var b: Vector2 = r[s + 1]
			var x0 := clampi(int((minf(a.x, b.x) - 5.0 + half) / px), 0, res - 1)
			var x1 := clampi(int((maxf(a.x, b.x) + 5.0 + half) / px), 0, res - 1)
			var z0 := clampi(int((minf(a.y, b.y) - 5.0 + half) / px), 0, res - 1)
			var z1 := clampi(int((maxf(a.y, b.y) + 5.0 + half) / px), 0, res - 1)
			for iz in range(z0, z1 + 1):
				for ix in range(x0, x1 + 1):
					var p := Vector2(-half + (ix + 0.5) * px, -half + (iz + 0.5) * px)
					var d := TD.seg_dist(p, a, b)
					var wgt := 1.0 - TD.smooth(1.2, 3.4, d + (TD.fbm(p.x * 0.3, p.y * 0.3, 2) - 0.5) * 1.6)
					road[iz * res + ix] = maxf(road[iz * res + ix], wgt)
	for iz in res:
		for ix in res:
			var x := -half + (ix + 0.5) * px
			var z := -half + (iz + 0.5) * px
			var fm := TD.forest_mask(x, z)
			var vd := Vector2(x - TD.VILLAGE.x, z - TD.VILLAGE.z).length()
			var cob := 1.0 - TD.smooth(7.5, 10.0, vd + (TD.fbm(x * 0.4, z * 0.4, 2) - 0.5) * 3.0)
			var cd := TD.rect_dist(x, z, TD.CASTLE.x, TD.CASTLE.z, TD.CASTLE.hw - 2.0, TD.CASTLE.hd - 2.0)
			cob = maxf(cob, 1.0 - TD.smooth(0.0, 1.5, cd))
			var meadow := clampf((TD.fbm(x * 0.05 + 100.0, z * 0.05, 3) - 0.6) * 4.0, 0.0, 1.0)
			img.set_pixel(ix, iz, Color(road[iz * res + ix], clampf((fm - 0.25) * 1.6, 0.0, 1.0), cob, meadow))
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- water
func _build_water() -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(TD.MAP_HALF * 2.0, TD.MAP_HALF * 2.0)
	pm.subdivide_width = 128
	pm.subdivide_depth = 128
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	mat.set_shader_parameter("wave_a", _noise_tex(0.02, 512, true, 3))
	mat.set_shader_parameter("wave_b", _noise_tex(0.045, 512, true, 7))
	mat.set_shader_parameter("foam_noise", _noise_tex(0.05, 256, false, 11))
	pm.material = mat
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = pm
	mi.position = Vector3(0, TD.WATER_Y, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _noise_tex(freq: float, size: int, normal_map: bool, seed_v := 1) -> NoiseTexture2D:
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = freq
	nz.seed = seed_v
	nz.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.noise = nz
	t.generate_mipmaps = true
	if normal_map:
		t.as_normal_map = true
		t.bump_strength = 6.0
	return t
