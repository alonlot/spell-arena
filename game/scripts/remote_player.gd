class_name RemotePlayer
extends Actor
## Another player in a network game, seen as a wizard with a name above the head.
## Its owner moves it and sends the state; this copy is drawn a little in the past from the
## received states (MP.Track: interpolation, light extrapolation, smooth corrections).
## On the host it is a full target: spells, blades and statuses act on it, and the host
## tells the owner the results (health, statuses, pushes).

const ROBES := [["1d245a", "60a0ff"], ["5a1d24", "ff5040"], ["1d4a24", "60ff70"], ["3d1d5a", "d060ff"], ["5a3d1d", "ffc040"], ["16161f", "ff2bd6"]]

var peer_id := 0
var display_name := "Wizard"
var rig: Rig
var plate: Label3D
var pitch := 0.0
var weapon_type := "staff"
var weapon := {type = "staff", enchant = null}
var enchant_color := Color(0, 0, 0, 0)
var push_acc := Vector3.ZERO      # host: pushes to send to the owner
var aim_override := {}
var remove_me := false
var dummy := false
var boss := false
var track := MP.Track.new()
var _vel := Vector3.ZERO
var _has_state := false
var _cast_flash := 0.0
var _swing_t := 0.0
var _enchant_light: OmniLight3D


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


## Invisibility (illusion "invisible"): 0 normal .. 1 a faint shimmer, the name plate hidden.
func set_cloak(k: float) -> void:
	for mi in rig.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).transparency = 0.94 * k
	plate.visible = k < 0.5
	if _enchant_light:
		_enchant_light.visible = k < 0.5


## state = [host time, pos, yaw, pitch, vel, alive, swing started]
func push_state(s: Array) -> void:
	var mp: MP = Game.I.mp
	track.push(s[0], s[1], s[2], s[3], s[4], mp.host_time())
	var was_alive := alive
	if not mp.is_host:
		alive = s[5]
	if bool(s[6]):
		swing_anim()
	if not _has_state:
		global_position = s[1]
		_has_state = true
	if was_alive and not alive:
		rig.dead_t = 0.0
		plate.visible = false
	elif not was_alive and alive:
		revive_look()


## Old name, kept for callers: state without a time stamp.
func apply_state(s: Array) -> void:
	push_state([Game.I.mp.host_time()] + s.slice(0, 3) + [s[3], s[5] if s.size() > 5 else alive, s[6] if s.size() > 6 else false])


func revive_look() -> void:
	rig.dead_t = -1.0
	rig.rotation = Vector3(0, yaw, 0)
	rig.position = Vector3.ZERO
	plate.visible = true


func tick(dt: float) -> void:
	update_common(dt)
	if not track.empty():
		track.update(dt)
		var st := track.at(Game.I.mp.host_time() - track.delay)
		global_position = st[0] + track.err
		yaw = st[1]
		pitch = st[2]
		_vel = st[3]
		velocity = _vel
	rig.rotation.y = yaw
	rig.scale = Vector3.ONE * size_scale
	var hs := Vector2(_vel.x, _vel.z).length()
	# the head (and while casting the upper body and the staff) follows where the player looks
	rig.look_at_point = eye() + look_dir() * 12.0 if alive else Vector3.INF
	rig.animate(dt, hs, alive, absf(_vel.y) < 1.5)
	plate.position.y = height * size_scale + 0.6
	var sh := "  ◈%d" % int(shield) if shield > 0.0 else ""
	plate.text = display_name + sh
	_swing_t = maxf(0.0, _swing_t - dt)
	if _cast_flash > 0.0:
		_cast_flash = maxf(0.0, _cast_flash - dt)
		if rig.cast_glow and is_instance_valid(rig.cast_glow):
			rig.cast_glow.light_energy = 0.4 + _cast_flash * 10.0


## Weapon in hand and the glow of its enchantment (seen by the other players).
func set_weapon_state(type: String, enchant, color: Color) -> void:
	weapon_type = type
	weapon = {type = type, enchant = enchant}
	enchant_color = color
	if rig.has_method("set_weapon"):
		rig.call("set_weapon", type, color)
		return
	# until the rig can change weapons itself: swap the model in the right hand
	if not rig.parts.has("grip_r"):
		return
	if rig.weapon and is_instance_valid(rig.weapon):
		# the rig flashes its meshes on hits: forget the old weapon's meshes
		for mi in rig.weapon.find_children("*", "MeshInstance3D", true, false):
			rig._meshes.erase(mi)
		rig.weapon.queue_free()
	rig.weapon = Weapons.model(type)
	rig.parts.grip_r.add_child(rig.weapon)
	for mi in rig.weapon.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		rig._meshes.append(mi)
	rig.cast_glow = OmniLight3D.new()
	rig.cast_glow.light_color = color if color.a > 0.0 else Color(ROBES[absi(peer_id) % ROBES.size()][1])
	rig.cast_glow.light_energy = 0.4
	rig.cast_glow.omni_range = 3.0
	rig.cast_glow.position = Vector3(0, Weapons.tip_len(type), 0)
	rig.weapon.add_child(rig.cast_glow)
	_enchant_light = null
	if color.a > 0.0:
		_enchant_light = OmniLight3D.new()
		_enchant_light.light_color = color
		_enchant_light.light_energy = 1.4
		_enchant_light.omni_range = 1.8
		_enchant_light.position = Vector3(0, Weapons.tip_len(type) * 0.6, 0)
		rig.weapon.add_child(_enchant_light)


## The owner cast a spell: a short cast pose or glow.
func cast_anim(spell: Dictionary) -> void:
	var c := Color.WHITE
	var cols = spell.get("colors")
	if cols is Array and cols.size() > 0 and str(cols[0]).begins_with("#"):
		c = Color(str(cols[0]))
	if rig.has_method("play_cast"):
		call_flex(rig, "play_cast", [c])
	_cast_flash = 0.35
	if rig.cast_glow and is_instance_valid(rig.cast_glow):
		rig.cast_glow.light_color = c


## The owner swings the weapon (once per blow, even when both messages arrive).
func swing_anim() -> void:
	if _swing_t > 0.0:
		return
	_swing_t = 0.3
	if rig.has_method("play_swing"):
		call_flex(rig, "play_swing", [weapon_type])
	else:
		rig.swing = 1.0


## Calls a method that may take fewer arguments than we have (rigs of other versions).
static func call_flex(o: Object, method: String, args: Array) -> void:
	for m in o.get_method_list():
		if m.name != method:
			continue
		var n: int = m.args.size()
		var need: int = n - m.default_args.size()
		if args.size() < need:
			return
		o.callv(method, args.slice(0, n))
		return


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
	if alive and force != 0.0 and rig and rig.has_method("push"):
		rig.call("push", dir, force)
	# the owner moves this body: the host collects the push and sends it
	if not alive or force == 0.0 or not Game.I.mp.is_host:
		return
	var k := force / (0.6 if statuses.has("shrink") else 1.0)
	push_acc += Vector3(dir.x * k, maxf(dir.y * k, absf(k) * 0.35), dir.z * k)


func add_velocity(v: Vector3) -> void:
	if Game.I.mp.is_host:
		push_acc += v


func _on_hurt(dealt: float, source: Actor) -> void:
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = global_position - source.global_position
	rig.hit_power = clampf(dealt / 35.0, 0.1, 1.0)   # a hard blow staggers, a scratch only flinches
	rig.hit(dir)


func _on_death(source: Actor) -> void:
	rig.dead_t = 0.0
	plate.visible = false
	Game.I.mp.on_remote_death(self, source)
