class_name Fx
## Small world effects: torch fire, lamps, banners.

const CLOTH := preload("res://shaders/cloth.gdshader")
static var _fire_mat: StandardMaterial3D
static var _smoke_mat: StandardMaterial3D
static var _fire_pm: ParticleProcessMaterial
static var _smoke_pm: ParticleProcessMaterial


static func soft_dot() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	return t


static func _init_mats() -> void:
	if _fire_mat:
		return
	_fire_mat = StandardMaterial3D.new()
	_fire_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_fire_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_fire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_fire_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_fire_mat.vertex_color_use_as_albedo = true
	_fire_mat.albedo_texture = soft_dot()
	_fire_mat.albedo_color = Color(1.0, 0.55, 0.2) * 3.0
	_smoke_mat = _fire_mat.duplicate()
	_smoke_mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	_smoke_mat.albedo_color = Color(0.25, 0.23, 0.22, 0.35)
	_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL

	_fire_pm = ParticleProcessMaterial.new()
	_fire_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	_fire_pm.emission_sphere_radius = 0.12
	_fire_pm.direction = Vector3.UP
	_fire_pm.spread = 12.0
	_fire_pm.initial_velocity_min = 0.6
	_fire_pm.initial_velocity_max = 1.3
	_fire_pm.gravity = Vector3(0, 0.8, 0)
	_fire_pm.scale_min = 0.6
	_fire_pm.scale_max = 1.1
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.6))
	sc.add_point(Vector2(0.3, 1.0))
	sc.add_point(Vector2(1, 0.0))
	var sct := CurveTexture.new()
	sct.curve = sc
	_fire_pm.scale_curve = sct
	var cr := Gradient.new()
	cr.set_color(0, Color(1.0, 0.85, 0.4, 1))
	cr.add_point(0.4, Color(1.0, 0.4, 0.08, 0.8))
	cr.set_color(cr.get_point_count() - 1, Color(0.6, 0.1, 0.02, 0))
	var crt := GradientTexture1D.new()
	crt.gradient = cr
	_fire_pm.color_ramp = crt

	_smoke_pm = _fire_pm.duplicate()
	_smoke_pm.initial_velocity_min = 0.5
	_smoke_pm.initial_velocity_max = 0.9
	_smoke_pm.scale_min = 1.5
	_smoke_pm.scale_max = 2.5
	var sr := Gradient.new()
	sr.set_color(0, Color(1, 1, 1, 0))
	sr.add_point(0.2, Color(1, 1, 1, 0.5))
	sr.set_color(sr.get_point_count() - 1, Color(1, 1, 1, 0))
	var srt := GradientTexture1D.new()
	srt.gradient = sr
	_smoke_pm.color_ramp = srt
	_smoke_pm.turbulence_enabled = true


## A fire with light. hero: may cast shadows at night (quality 2); keep these few.
static func torch(pos: Vector3, energy := 2.2, hero := false) -> Node3D:
	_init_mats()
	var root := Node3D.new()
	root.position = pos
	var p := GPUParticles3D.new()
	p.amount = 24
	p.lifetime = 0.7
	p.process_material = _fire_pm
	var q := QuadMesh.new()
	q.size = Vector2(0.35, 0.35)
	q.material = _fire_mat
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(p)
	var s := GPUParticles3D.new()
	s.amount = 10
	s.lifetime = 2.5
	s.position.y = 0.5
	s.process_material = _smoke_pm
	var q2 := QuadMesh.new()
	q2.size = Vector2(0.5, 0.5)
	q2.material = _smoke_mat
	s.draw_pass_1 = q2
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(s)
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.6, 0.28)
	l.light_energy = energy
	l.omni_range = 9.0
	l.omni_attenuation = 1.4
	l.position.y = 0.5
	l.shadow_enabled = false
	l.shadow_bias = 0.08
	l.set_meta("day_e", energy * 0.75)
	l.set_meta("night_e", energy * 1.5)
	l.set_meta("hero", hero)
	l.add_to_group("tod_lamp")
	l.set_script(preload("res://scripts/flicker.gd"))
	root.add_child(l)
	return root


static func lamp(pos: Vector3) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = Color(1.0, 0.68, 0.35)
	l.light_energy = 0.8
	l.omni_range = 7.0
	l.set_meta("day_e", 0.35)
	l.set_meta("night_e", 2.0)
	l.add_to_group("tod_lamp")
	l.set_script(preload("res://scripts/flicker.gd"))
	return l


## Warm light behind a window, only on at dusk and night (world.gd switches it).
static func window_light(pos: Vector3, energy := 1.2, rng_ := 5.0) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = Color(1.0, 0.62, 0.3)
	l.light_energy = 0.0
	l.omni_range = rng_
	l.omni_attenuation = 1.2
	l.shadow_enabled = false
	l.visible = false
	l.set_meta("night_e", energy)
	l.add_to_group("tod_night")
	return l


## A cloth quad. hanging: fixed along the top edge (wall banner); else a flag fixed at the pole.
static func banner(top_pos: Vector3, w: float, h: float, mat_name := "banner", hanging := true) -> MeshInstance3D:
	var q := PlaneMesh.new()
	q.size = Vector2(w, h)
	q.orientation = PlaneMesh.FACE_Z
	q.subdivide_width = 8
	q.subdivide_depth = 12
	var m := ShaderMaterial.new()
	m.shader = CLOTH
	m.set_shader_parameter("albedo_tex", Mats.tex("quatrefoil_jacquard_fabric", "diff"))
	m.set_shader_parameter("tint", Color(0.15, 0.25, 0.7) if mat_name == "banner_blue" else Color(0.72, 0.1, 0.08))
	m.set_shader_parameter("hanging", hanging)
	q.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = q
	if hanging:
		mi.position = top_pos - Vector3(0, h / 2.0, 0)
	else:
		mi.position = top_pos + Vector3(w / 2.0, -h / 2.0, 0)
		m.set_shader_parameter("strength", 0.3)
	return mi
