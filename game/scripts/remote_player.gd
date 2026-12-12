class_name RemotePlayer
extends Actor
## Another player in a network game, seen as a wizard with a name above the head.
## Its owner moves it and sends the state; this copy follows that state smoothly.
## On the host it is a full target: spells, blades and statuses act on it, and the host
## tells the owner the results (health, statuses, pushes).

const ROBES := [["1d245a", "60a0ff"], ["5a1d24", "ff5040"], ["1d4a24", "60ff70"], ["3d1d5a", "d060ff"], ["5a3d1d", "ffc040"], ["16161f", "ff2bd6"]]

var peer_id := 0
var display_name := "Wizard"
var rig: Rig
var plate: Label3D
var pitch := 0.0
var weapon_type := "staff"
var push_acc := Vector3.ZERO      # host: pushes to send to the owner
var aim_override := {}
var remove_me := false
var dummy := false
var boss := false
var _target := Vector3.ZERO
var _vel := Vector3.ZERO
var _has_state := false


func setup(peer: int, pname: String, team_id: int) -> void:
	peer_id = peer
	display_name = pname
	team = team_id
	name = "Remote%d" % peer
	collision_layer = 0
	collision_mask = 0
	height = 1.8
	radius = 0.4
	var r: Array = ROBES[absi(peer) % ROBES.size()]
	rig = Rig.make("wizard", Color(r[0]), Color(r[1]), "staff")
	add_child(rig)
	plate = Label3D.new()
	plate.text = display_name
	plate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	plate.pixel_size = 0.004
	plate.font_size = 40
	plate.outline_size = 10
	plate.modulate = Color(0.75, 0.9, 1.0)
	plate.position.y = height + 0.6
	add_child(plate)


## state = [pos, yaw, pitch, vel, weapon_type, alive, swinging]
func apply_state(s: Array) -> void:
	_target = s[0]
	yaw = s[1]
	pitch = s[2]
	_vel = s[3]
	velocity = _vel
	weapon_type = s[4]
	var was_alive := alive
	if not Game.I.mp.is_host:
		alive = s[5]
	if bool(s[6]):
		rig.swing = 1.0
	if not _has_state:
		global_position = _target
		_has_state = true
	if was_alive and not alive:
		rig.dead_t = 0.0
		plate.visible = false
	elif not was_alive and alive:
		revive_look()


func revive_look() -> void:
	rig.dead_t = -1.0
	rig.rotation = Vector3(0, yaw, 0)
	rig.position = Vector3.ZERO
	plate.visible = true


func tick(dt: float) -> void:
	update_common(dt)
	# follow the owner's state with a little prediction
	var want := _target + _vel * 0.05
	global_position = global_position.lerp(want, minf(1.0, dt * 14.0))
	if global_position.distance_to(want) > 6.0:
		global_position = want
	rig.rotation.y = yaw
	rig.scale = Vector3.ONE * size_scale
	var hs := Vector2(_vel.x, _vel.z).length()
	rig.animate(dt, hs, alive, absf(_vel.y) < 1.5)
	plate.position.y = height * size_scale + 0.6
	var sh := "  ◈%d" % int(shield) if shield > 0.0 else ""
	plate.text = display_name + sh


func eye() -> Vector3:
	return global_position + Vector3(0, height * 0.92 * size_scale, 0)


func look_dir() -> Vector3:
	return Vector3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))


func forward() -> Vector3:
	return Vector3(-sin(yaw), 0, -cos(yaw))


func tip_pos() -> Vector3:
	return rig.tip_pos()


func hand_pos() -> Vector3:
	return rig.tip_pos()


func get_aim(max_d := 200.0) -> Dictionary:
	if not aim_override.is_empty():
		return aim_override
	var d := look_dir()
	var o := eye() + d * 0.6
	var h: Dictionary = Game.I.spells.ray(o, o + d * max_d)
	var point: Vector3 = o + d * max_d if h.is_empty() else h.position
	return {origin = o, dir = d, point = point, target = null, fwd = d}


func knockback(dir: Vector3, force: float) -> void:
	# the owner moves this body: the host collects the push and sends it
	if not alive or force == 0.0 or not Game.I.mp.is_host:
		return
	var k := force / (0.6 if statuses.has("shrink") else 1.0)
	push_acc += Vector3(dir.x * k, maxf(dir.y * k, absf(k) * 0.35), dir.z * k)


func add_velocity(v: Vector3) -> void:
	if Game.I.mp.is_host:
		push_acc += v


func _on_hurt(_dealt: float, source: Actor) -> void:
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = global_position - source.global_position
	rig.hit(dir)


func _on_death(source: Actor) -> void:
	rig.dead_t = 0.0
	plate.visible = false
	Game.I.mp.on_remote_death(self, source)
