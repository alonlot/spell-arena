class_name Rig
extends Node3D
## A rigid-part character (knight.glb or wizard.glb) with procedural animation.
## Joints rotate about X: a positive angle swings a limb forward.

var parts := {}
var kind := "knight"
var weapon: Node3D
var anim := randf() * 10.0
var swing := 0.0          # 1 -> 0 during a swing
var windup := 0.0         # > 0 while raising a weapon or charging a spell
var cast_glow: OmniLight3D
var dead_t := -1.0
var pelvis_y := 0.0
var hit_t := 0.0          # 1 -> 0 after a hit: the body flinches away
var hit_local := Vector3.BACK
var fall_sign := -1.0     # -1 falls backward, 1 forward
var combo := 0            # knights alternate a diagonal cut and a side sweep
var _flash_t := 0.0
var _flash_mat: StandardMaterial3D
var _meshes: Array = []


static func make(kind_name: String, tint: Color, trim: Color, weapon_name: String) -> Rig:
	var r := Rig.new()
	r.kind = kind_name
	var over := {}
	if kind_name == "knight":
		var t: ORMMaterial3D = (Mats.get_mat("tabard") as ORMMaterial3D).duplicate()
		t.albedo_color = tint
		over["tabard"] = t
	else:
		var rb: ORMMaterial3D = (Mats.get_mat("robe") as ORMMaterial3D).duplicate()
		rb.albedo_color = tint
		over["robe"] = rb
		var tr: ORMMaterial3D = (Mats.get_mat("robe_trim") as ORMMaterial3D).duplicate()
		tr.albedo_color = trim
		over["robe_trim"] = tr
		over["eye_glow"] = Mats.plain(trim, 0.3, 0.0, trim, 8.0)
	var body := Mats.model("res://assets/models/%s.glb" % kind_name, over)
	r.add_child(body)
	for n in ["pelvis", "torso", "head", "upper_arm_l", "upper_arm_r", "lower_arm_l", "lower_arm_r", "hand_l", "hand_r",
			"thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "grip_r", "grip_l"]:
		var p := body.find_child(n, true, false)
		if p:
			r.parts[n] = p
	if r.parts.has("pelvis"):
		r.pelvis_y = r.parts.pelvis.position.y
	if weapon_name != "" and r.parts.has("grip_r"):
		r.weapon = Mats.model("res://assets/models/%s.glb" % weapon_name)
		r.parts.grip_r.add_child(r.weapon)
	if kind_name == "wizard" and r.weapon:
		r.cast_glow = OmniLight3D.new()
		r.cast_glow.light_color = trim
		r.cast_glow.light_energy = 0.4
		r.cast_glow.omni_range = 3.0
		r.cast_glow.position = Vector3(0, 0.95, 0)
		r.weapon.add_child(r.cast_glow)
	for mi in r.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		r._meshes.append(mi)
	r._flash_mat = StandardMaterial3D.new()
	r._flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	r._flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	r._flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	r._flash_mat.albedo_color = Color(1, 1, 1, 0)
	return r


## A hit from world direction dir (the way the blow travels). color tints the flash.
func hit(dir: Vector3, color := Color.WHITE) -> void:
	var d := dir
	d.y = 0.0
	if d.length_squared() < 1e-4:
		d = -global_transform.basis.z
	hit_local = (global_transform.basis.inverse() * d.normalized()).normalized()
	hit_t = 1.0
	fall_sign = 1.0 if hit_local.z < 0.0 else -1.0
	_flash_t = 0.12
	_flash_mat.albedo_color = Color(color.r, color.g, color.b, 0.0).lerp(Color(1, 1, 1, 0), 0.4)
	for mi in _meshes:
		mi.material_overlay = _flash_mat


func _tick_flash(dt: float) -> void:
	if _flash_t <= 0.0:
		return
	_flash_t -= dt
	_flash_mat.albedo_color.a = clampf(_flash_t / 0.12, 0.0, 1.0) * 0.7
	if _flash_t <= 0.0:
		for mi in _meshes:
			mi.material_overlay = null


func tip_pos() -> Vector3:
	if weapon:
		return weapon.global_transform * Vector3(0, 0.95 if kind == "wizard" else 0.8, 0)
	return global_position + Vector3(0, 1.4, 0)


func _rot(n: String, x: float, z := 0.0, y := 0.0) -> void:
	if parts.has(n):
		parts[n].rotation = Vector3(x, y, z)


## speed = horizontal speed (m/s); active = can act.
func animate(dt: float, speed: float, active: bool, on_floor: bool) -> void:
	_tick_flash(dt)
	if dead_t >= 0.0:
		dead_t += dt
		# knees give way, then the body topples (faster and faster) and settles; later it sinks
		var buckle := minf(1.0, dead_t / 0.25)
		_rot("thigh_l", 0.9 * buckle)
		_rot("thigh_r", 0.7 * buckle)
		_rot("shin_l", -1.3 * buckle)
		_rot("shin_r", -1.1 * buckle)
		_rot("torso", 0.35 * buckle * fall_sign)
		_rot("head", 0.3 * buckle)
		_rot("upper_arm_r", 0.8 * buckle, 0.4 * buckle)
		_rot("upper_arm_l", 0.6 * buckle, -0.5 * buckle)
		if parts.has("pelvis"):
			parts.pelvis.position.y = pelvis_y - 0.25 * buckle
		var k := clampf((dead_t - 0.2) / 0.55, 0.0, 1.0)
		var fall := k * k
		if k >= 1.0:
			fall = 1.0 - sin(minf(1.0, (dead_t - 0.75) / 0.25) * PI) * 0.06
		rotation.x = fall_sign * PI / 2.0 * fall
		position.y = -maxf(0.0, dead_t - 1.6) * 0.6
		return
	if active:
		anim += dt
	var move := minf(1.0, speed / 4.0)
	var stride := 9.0 if kind == "knight" else 7.0
	var walk := sin(anim * stride) * move
	var leg_amp := 0.6 if kind == "knight" else 0.35
	_rot("thigh_l", walk * leg_amp)
	_rot("thigh_r", -walk * leg_amp)
	_rot("shin_l", -maxf(0.0, -walk) * leg_amp * 1.3)
	_rot("shin_r", -maxf(0.0, walk) * leg_amp * 1.3)
	_rot("foot_l", maxf(0.0, -walk) * 0.3)
	_rot("foot_r", maxf(0.0, walk) * 0.3)
	if not on_floor:
		_rot("thigh_l", 0.5)
		_rot("thigh_r", 0.2)
		_rot("shin_l", -0.8)
		_rot("shin_r", -0.4)
	if parts.has("pelvis"):
		parts.pelvis.position.y = pelvis_y + absf(walk) * 0.04
	var breathe := sin(anim * 1.7) * 0.025 * (1.0 - move)
	_rot("torso", 0.05 * move + breathe, sin(anim * stride * 0.5) * 0.04 * move)
	_rot("head", -breathe, 0.0, sin(anim * 0.7) * 0.15 * (1.0 - move))
	swing = maxf(0.0, swing - dt / 0.35)
	if kind == "knight":
		if windup > 0.0:
			if combo == 0:
				_rot("upper_arm_r", 2.6, -0.2)
				_rot("lower_arm_r", 0.6)
				_rot("torso", -0.1, 0.0, 0.3)
			else:
				_rot("upper_arm_r", 1.4, -1.3)
				_rot("lower_arm_r", 0.4)
				_rot("torso", 0.0, 0.0, 0.6)
		elif swing > 0.0:
			var k := ease(swing, 0.6)
			if combo == 0:
				_rot("upper_arm_r", 2.6 * k + 0.3 * (1.0 - k), 0.3 * (1.0 - k))
				_rot("lower_arm_r", 0.6 * k + 0.2)
				_rot("torso", 0.15 * (1.0 - k), 0.0, -0.35 * (1.0 - k))
			else:
				_rot("upper_arm_r", 1.4, lerpf(0.7, -1.3, k))
				_rot("lower_arm_r", 0.3)
				_rot("torso", 0.05, 0.0, lerpf(-0.6, 0.6, k))
		else:
			_rot("upper_arm_r", 0.35 - walk * 0.25, 0.08)
			_rot("lower_arm_r", 0.9)
		_rot("upper_arm_l", 0.3 + walk * 0.3, -0.1)
		_rot("lower_arm_l", 0.6)
	else:
		if windup > 0.0:
			_rot("upper_arm_r", 1.9 + sin(anim * 30.0) * 0.05, 0.1)
			_rot("lower_arm_r", 0.5)
			_rot("upper_arm_l", 1.3, -0.3)
			_rot("lower_arm_l", 0.8)
		else:
			_rot("upper_arm_r", 0.5 - walk * 0.2 + sin(anim * 2.0) * 0.04, 0.12)
			_rot("lower_arm_r", 0.9)
			_rot("upper_arm_l", 0.1 + walk * 0.3, -0.08)
			_rot("lower_arm_l", 0.4)
	# flinch: torso and head bend away from the blow
	if hit_t > 0.0:
		hit_t = maxf(0.0, hit_t - dt * 4.0)
		var f := sin(hit_t * PI * 0.5) * 0.45
		if parts.has("torso"):
			parts.torso.rotation.x += hit_local.z * f
			parts.torso.rotation.z += -hit_local.x * f
		if parts.has("head"):
			parts.head.rotation.x += hit_local.z * f * 0.8
	if cast_glow:
		cast_glow.light_energy = 2.5 + sin(anim * 25.0) if windup > 0.0 else 0.4
