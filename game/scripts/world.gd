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
var quality := 2
var shadows_on := true   # SETTINGS hook: Settings > Graphics > Shadows off

## Time of day (0-24). set_time_of_day() moves toward the new hour smoothly;
## set_cycle() runs a slow day/night cycle.
var time_of_day := 13.0
var _target_hour := 13.0
var _cycle := false
var _minutes_per_day := 24.0
var _sky_mat: ShaderMaterial
var _water_mat: ShaderMaterial
var _fog_mats: Array = []        # [FogMaterial, base density]
var _fireflies: Array = []
var _applied := -100.0
var _sky_restore := 0
var _tod := {}                   # the blended values last applied (for tests and other scripts)

const DAY_HOUR := 13.0
const PRESETS := {"day": 13.0, "dusk": 18.5, "night": 23.5, "dawn": 6.3}


func build(q: int = 2) -> void:
	quality = q
	TD.build()
	macro_noise = _noise_tex(0.008, 256, false)
	_build_environment(quality)
	_build_terrain()
	_build_water()
	_build_mist(quality)
	_build_fireflies()
	# command line: "-- --time dusk" (day, dusk, night, dawn or an hour), "--cycle 20" (minutes per day)
	var a := OS.get_cmdline_user_args()
	for i in a.size() - 1:
		if a[i] == "--time":
			set_time_preset(a[i + 1], true)
		elif a[i] == "--cycle":
			set_cycle(true, float(a[i + 1]))
	_apply_time(time_of_day)
	# again once structures and their lamps exist
	_apply_time.call_deferred(time_of_day)


## Set the hour (0-24). With instant = false the sun, sky, fog and lights glide to it.
func set_time_of_day(hour: float, instant := false) -> void:
	_target_hour = fposmod(hour, 24.0)
	if instant:
		time_of_day = _target_hour
		_apply_time(time_of_day)
		# full sky radiance update for a jump, then back to the cheap incremental mode
		if env and env.sky:
			env.sky.process_mode = Sky.PROCESS_MODE_QUALITY
			_sky_restore = 3


## A preset name ("day", "dusk", "night", "dawn") or an hour as text.
func set_time_preset(name: String, instant := false) -> void:
	if PRESETS.has(name):
		set_time_of_day(PRESETS[name], instant)
	elif name.is_valid_float():
		set_time_of_day(float(name), instant)


## Optional slow day/night cycle: one full day takes minutes_per_day real minutes.
func set_cycle(enabled: bool, minutes_per_day: float = 24.0) -> void:
	_cycle = enabled
	_minutes_per_day = maxf(minutes_per_day, 0.1)


func get_time_of_day() -> float:
	return time_of_day


## 0 by day, 1 at full night (for gameplay: spell lights, AI sight...).
func darkness() -> float:
	return float(_tod.get("dark", 0.0))


func _process(dt: float) -> void:
	if _sky_restore > 0:
		_sky_restore -= 1
		if _sky_restore == 0:
			env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	if _cycle:
		_target_hour = fposmod(_target_hour + dt * 24.0 / (_minutes_per_day * 60.0), 24.0)
		time_of_day = _target_hour
	else:
		var diff := fposmod(_target_hour - time_of_day + 12.0, 24.0) - 12.0
		if absf(diff) > 0.001:
			# about 4 seconds for a big change, eased
			var step := signf(diff) * minf(absf(diff), maxf(absf(diff) * dt * 1.2, dt * 0.6))
			time_of_day = fposmod(time_of_day + step, 24.0)
	if absf(time_of_day - _applied) > 0.01:
		_apply_time(time_of_day)


# ---------------------------------------------------------------- environment
func _build_environment(q: int) -> void:
	var we := WorldEnvironment.new()
	env = Environment.new()
	var sky := Sky.new()
	_sky_mat = ShaderMaterial.new()
	_sky_mat.shader = preload("res://shaders/sky.gdshader")
	_sky_mat.set_shader_parameter("panorama", load(HDRI))
	_sky_mat.set_shader_parameter("cloud_noise", _noise_tex(0.006, 512, false, 21))
	sky.sky_material = _sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.9
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 0.55
	env.glow_strength = 1.0
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.1
	env.glow_hdr_scale = 2.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	for i in 7:
		env.set_glow_level(i, 1.0 if i in [2, 3, 4, 5] else 0.0)
	env.ssao_enabled = q >= 1
	env.ssao_radius = 1.4
	env.ssao_intensity = 2.0
	env.ssao_power = 1.6
	env.ssao_detail = 0.7
	env.ssao_light_affect = 0.15
	env.ssao_ao_channel_affect = 0.5
	env.ssil_enabled = q >= 2
	env.ssil_radius = 5.0
	env.ssil_intensity = 0.8
	env.ssr_enabled = false
	env.sdfgi_enabled = q >= 3
	env.sdfgi_use_occlusion = true
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.4
	# aerial perspective: distant hills fade into the sky color
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.62, 0.7, 0.8)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.15
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.0
	env.fog_height = 1.5
	env.fog_height_density = 0.012
	env.volumetric_fog_enabled = q >= 2
	env.volumetric_fog_density = 0.0025
	env.volumetric_fog_albedo = Color(0.85, 0.88, 0.92)
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 90.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.06
	env.adjustment_contrast = 1.04
	if q >= 1:
		env.adjustment_color_correction = _grade_lut()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.light_energy = 2.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0 if q >= 2 else 80.0
	sun.directional_shadow_split_1 = 0.05
	sun.directional_shadow_split_2 = 0.14
	sun.directional_shadow_split_3 = 0.38
	sun.directional_shadow_blend_splits = q >= 2
	sun.directional_shadow_fade_start = 0.85
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.0
	sun.light_angular_distance = 0.5
	sun.light_volumetric_fog_energy = 1.4
	add_child(sun)
	sun.look_at_from_position(Vector3.ZERO, -SUN_DIR, Vector3.UP)


## Color grade as a 3D LUT: gentle filmic S-curve, cool shadows, warm highlights.
func _grade_lut() -> ImageTexture3D:
	var n := 17
	var imgs: Array[Image] = []
	for b in n:
		var img := Image.create(n, n, false, Image.FORMAT_RGB8)
		for g in n:
			for r in n:
				var c := Vector3(r, g, b) / float(n - 1)
				var l := c.dot(Vector3(0.2126, 0.7152, 0.0722))
				# S-curve on luminance, keeps hue
				var sl := l * l * (3.0 - 2.0 * l)
				var nl := lerpf(l, sl, 0.22)
				if l > 0.0001:
					c *= nl / l
				var sh := 1.0 - smoothstep(0.0, 0.45, l)
				var hi := smoothstep(0.5, 1.0, l)
				c *= Vector3(1.0, 1.0, 1.0) + Vector3(-0.025, 0.0, 0.035) * sh + Vector3(0.03, 0.01, -0.035) * hi
				img.set_pixel(r, g, Color(clampf(c.x, 0, 1), clampf(c.y, 0, 1), clampf(c.z, 0, 1)))
		imgs.append(img)
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGB8, n, n, n, false, imgs)
	return t


# ---------------------------------------------------------------- time of day
## Sun elevation in degrees for an hour; 48 deg at 13:00 (the HDRI sun), below 0 at night.
static func sun_elevation(h: float) -> float:
	return 48.0 * sin(PI * (h - 6.0) / 13.0) / sin(PI * 7.0 / 13.0)


func _sun_dir(h: float) -> Vector3:
	var az0 := atan2(SUN_DIR.x, SUN_DIR.z)
	var el := deg_to_rad(sun_elevation(h))
	var az := az0 + deg_to_rad((h - DAY_HOUR) * 15.0)
	return Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el)).normalized()


func _w3(day: float, dusk: float, night: float, a: Variant, b: Variant, c: Variant) -> Variant:
	return a * day + b * dusk + c * night


func _apply_time(h: float) -> void:
	_applied = h
	var el := sun_elevation(h)
	# weights of the three looks
	var day := smoothstep(3.0, 22.0, el)
	var night := 1.0 - smoothstep(-9.0, -2.0, el)
	var dusk := maxf(0.0, 1.0 - day - night)
	var sd := _sun_dir(h)
	var moon := Vector3(-sd.x, 0.0, -sd.z).normalized() * 0.72 + Vector3(0.0, 0.69, 0.0)
	moon = moon.normalized()
	# the directional light: the sun above -3 deg, the moon below
	var sun_e := smoothstep(-3.0, 2.0, el)
	var moon_e := 1.0 - smoothstep(-8.0, -3.0, el)
	var ldir: Vector3 = sd if el > -3.0 else moon
	if ldir.y < 0.06:
		ldir.y = 0.06
		ldir = ldir.normalized()
	sun.look_at_from_position(Vector3.ZERO, -ldir, Vector3.UP if absf(ldir.y) < 0.99 else Vector3.FORWARD)
	var sun_col: Color = Color(1.0, 0.95, 0.86).lerp(Color(1.0, 0.56, 0.3), 1.0 - smoothstep(4.0, 24.0, el))
	if el > -3.0:
		sun.light_color = sun_col
		sun.light_energy = lerpf(1.5, 2.6, day) * sun_e
		sun.light_volumetric_fog_energy = lerpf(2.6, 1.4, day)
	else:
		sun.light_color = Color(0.62, 0.72, 1.0)
		sun.light_energy = 0.75 * moon_e
		sun.light_volumetric_fog_energy = 0.8
	sun.shadow_enabled = sun.light_energy > 0.02 and shadows_on   # SETTINGS hook
	# sky
	_sky_mat.set_shader_parameter("day_mix", day)
	_sky_mat.set_shader_parameter("pano_energy", 1.0)
	_sky_mat.set_shader_parameter("sun_dir", sd)
	_sky_mat.set_shader_parameter("moon_dir", moon)
	_sky_mat.set_shader_parameter("moon_amt", night)
	_sky_mat.set_shader_parameter("stars", night)
	_sky_mat.set_shader_parameter("sun_glow", smoothstep(-6.0, 1.0, el))
	_sky_mat.set_shader_parameter("zenith", _w3(day, dusk, night, Color(0.2, 0.36, 0.7), Color(0.16, 0.22, 0.42), Color(0.008, 0.014, 0.035)))
	_sky_mat.set_shader_parameter("horizon", _w3(day, dusk, night, Color(0.7, 0.78, 0.88), Color(1.0, 0.5, 0.24), Color(0.03, 0.045, 0.08)))
	_sky_mat.set_shader_parameter("sun_col", sun_col)
	_sky_mat.set_shader_parameter("cloud_col", _w3(day, dusk, night, Color(1, 1, 1), Color(1.0, 0.62, 0.4), Color(0.05, 0.06, 0.09)))
	_sky_mat.set_shader_parameter("cloud_shadow", _w3(day, dusk, night, Color(0.6, 0.65, 0.72), Color(0.32, 0.24, 0.3), Color(0.012, 0.016, 0.03)))
	_sky_mat.set_shader_parameter("ground_col", _w3(day, dusk, night, Color(0.3, 0.3, 0.28), Color(0.12, 0.09, 0.08), Color(0.005, 0.006, 0.01)))
	# ambient, exposure, glow
	env.ambient_light_sky_contribution = _w3(day, dusk, night, 1.0, 0.85, 0.35)
	env.ambient_light_color = _w3(day, dusk, night, Color(0.5, 0.55, 0.6), Color(0.5, 0.4, 0.4), Color(0.2, 0.27, 0.45))
	env.ambient_light_energy = _w3(day, dusk, night, 0.9, 0.8, 0.8)
	env.tonemap_exposure = _w3(day, dusk, night, 0.9, 1.05, 1.75)
	env.glow_intensity = _w3(day, dusk, night, 0.55, 0.7, 0.95)
	env.adjustment_saturation = _w3(day, dusk, night, 1.06, 1.1, 0.85)
	# fog and mist
	env.fog_light_color = _w3(day, dusk, night, Color(0.62, 0.7, 0.8), Color(0.82, 0.56, 0.42), Color(0.05, 0.07, 0.12))
	env.fog_density = _w3(day, dusk, night, 0.0011, 0.0016, 0.0019)
	env.fog_height_density = _w3(day, dusk, night, 0.012, 0.02, 0.035)
	env.fog_sun_scatter = _w3(day, dusk, night, 0.15, 0.45, 0.0)
	env.volumetric_fog_density = _w3(day, dusk, night, 0.0025, 0.004, 0.0055)
	env.volumetric_fog_albedo = _w3(day, dusk, night, Color(0.85, 0.88, 0.92), Color(0.95, 0.8, 0.7), Color(0.55, 0.62, 0.8))
	for f in _fog_mats:
		(f[0] as FogMaterial).density = float(f[1]) * _w3(day, dusk, night, 1.0, 1.3, 1.8)
	# water lights itself through emission, so it is scaled with the light level
	if _water_mat:
		_water_mat.set_shader_parameter("light_mul", _w3(day, dusk, night, 1.0, 0.6, 0.12))
	# lamps, torches, windows
	var dark := clampf(night + dusk * 0.55, 0.0, 1.0)
	_tod = {hour = h, day = day, dusk = dusk, night = night, dark = dark}
	Mats.set_night(dark)
	if is_inside_tree():
		for l in get_tree().get_nodes_in_group("tod_lamp"):
			var lo := l as Light3D
			var e := lerpf(float(lo.get_meta("day_e", 1.0)), float(lo.get_meta("night_e", 1.0)), dark)
			if lo.get_script() != null:
				lo.set("base", e)
			else:
				lo.light_energy = e
			lo.shadow_enabled = bool(lo.get_meta("hero", false)) and quality >= 2 and dark > 0.3
		for l in get_tree().get_nodes_in_group("tod_night"):
			var ln := l as Light3D
			ln.visible = dark > 0.05
			ln.light_energy = float(ln.get_meta("night_e", 1.0)) * dark
	for p in _fireflies:
		(p as GPUParticles3D).emitting = night > 0.5
		(p as GPUParticles3D).visible = night > 0.3


## Cheap glowing particles over the woods' edges, along the river and by the lake (night only).
func _build_fireflies() -> void:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(14.0, 1.2, 14.0)
	pm.gravity = Vector3.ZERO
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.3
	pm.spread = 180.0
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 4.0
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.add_point(0.25, Color(1, 1, 1, 1))
	fade.add_point(0.5, Color(1, 1, 1, 0.2))
	fade.add_point(0.75, Color(1, 1, 1, 1))
	fade.set_color(fade.get_point_count() - 1, Color(1, 1, 1, 0))
	var ft := GradientTexture1D.new()
	ft.gradient = fade
	pm.color_ramp = ft
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = Fx.soft_dot()
	mat.albedo_color = Color(0.75, 1.0, 0.35) * 4.0
	var q := QuadMesh.new()
	q.size = Vector2(0.12, 0.12)
	q.material = mat
	var spots: Array = []
	for f in TD.FORESTS:
		var dir := Vector2(-f.x, -f.z).normalized()
		spots.append(Vector2(f.x, f.z) + dir * f.r * 0.7)
	for x in [-60.0, -25.0, 20.0, 50.0]:
		spots.append(Vector2(x, TD.river_z(x)))
	spots.append(Vector2(TD.LAKE.x + 14.0, TD.LAKE.z - 10.0))
	for s in spots:
		var p := GPUParticles3D.new()
		p.amount = 36 if quality >= 2 else 16
		p.lifetime = 7.0
		p.preprocess = 7.0
		p.process_material = pm
		p.draw_pass_1 = q
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-18, -4, -18), Vector3(36, 8, 36))
		p.position = Vector3(s.x, maxf(TD.height_at(s.x, s.y), TD.WATER_Y) + 1.4, s.y)
		p.emitting = false
		p.visible = false
		add_child(p)
		_fireflies.append(p)


# ---------------------------------------------------------------- mist
## Low mist over the river and the lake and between the trees of the woods. These are fog
## volumes, so they need volumetric fog (quality 2 and up). Lower qualities get height fog only.
func _build_mist(q: int) -> void:
	if q < 2:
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
	_fog_mats = [[water, water.density], [wood, wood.density]]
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
		"sand": "coast_sand_01", "snow": "snow_02", "cobble": "cobblestone_floor_01", "mud": "brown_mud_leaves_01",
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
			cob = maxf(cob, 1.0 - TD.smooth(0.0, 1.5, TD.castle_dist(TD.CASTLE2, x, z, -2.0)))   # CTF: the second castle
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
	_water_mat = mat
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
