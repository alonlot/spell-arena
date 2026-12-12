class_name Decoy
extends Actor
## A copy of a wizard made by an illusion spell (SpellKinds._decoy). It walks a few steps the way the
## caster looked, then stands and weaves fake spells. It is an Actor on the caster's team with little
## health: enemies prefer it as a target (SpellKinds.ai_pick_target). It bursts into motes when it
## dies or when its time ends. Every computer makes its own copy when the spell plays; the host decides
## when it dies (MP.kinds_event).

var dummy := false
var boss := false
var display_name := "Wizard"
var rig: Rig
var plate: Label3D
var source: Actor
var t := 0.0
var dur := 8.0
var walk_dir := Vector3.FORWARD
var walk_t := 1.8
var color := Color.WHITE
var serial := 0
var gone := false
var _gest := 1.2


func setup(src: Actor, look: Array, d: float, dir: Vector3, c: Color, ser: int) -> void:
	source = src
	team = src.team
	collision_layer = 0          # nothing collides with it; spells and blades find it by distance
	collision_mask = 1
	height = src.height
	radius = 0.4
	max_hp = 30.0
	hp = max_hp
	dur = d
	color = c
	serial = ser
	walk_dir = dir
	yaw = atan2(-dir.x, -dir.z)
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	var cs := CollisionShape3D.new()
	cs.shape = cap
	cs.position.y = height / 2.0
	add_child(cs)
	floor_snap_length = 0.4
	display_name = str(src.get("display_name")) if src.get("display_name") != null else Game.I.mp.my_name
	rig = Rig.make(look[0], look[1], look[2], look[3])
	add_child(rig)
	if src is RemotePlayer or src is Enemy:
		plate = Label3D.new()
		plate.text = display_name
		plate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		plate.pixel_size = 0.004
		plate.font_size = 40
		plate.outline_size = 10
		plate.modulate = Color(0.75, 0.9, 1.0)
		plate.position.y = height + 0.6
		add_child(plate)


func _physics_process(dt: float) -> void:
	if gone or Game.I == null or Game.I.paused:
		return
	if not alive:
		return
	update_common(dt)
	t += dt
	if t >= dur:
		vanish(true)
		return
	var wish := Vector3.INF
	if t < walk_t:
		wish = walk_dir * 4.5
	integrate(dt, wish, 40.0)
	rig.rotation.y = yaw
	rig.animate(dt, Vector2(velocity.x, velocity.z).length(), true, is_on_floor())
	_gest -= dt
	if _gest <= 0.0 and t > walk_t:
		# it pretends to cast
		_gest = randf_range(1.6, 2.8)
		rig.play_cast()
		var tip := rig.tip_pos()
		Game.I.vfx.burst(tip, 10, color, Color.WHITE, 2.0, 0.2, 0.4)
	if randf() < 0.08:
		Game.I.vfx.glow(center() + Vfx.rand_dir() * 0.4, Vector3(0, 0.5, 0), color, 0.04, 0.6, 0.5)


func _on_hurt(_dealt: float, src: Actor) -> void:
	var dir := Vector3.ZERO
	if src and is_instance_valid(src):
		dir = global_position - src.global_position
	rig.hit(dir)
	Game.I.vfx.burst(center(), 8, color, Color.WHITE, 2.5, 0.2, 0.3)


func _on_death(_src: Actor) -> void:
	# the host decides; everybody else bursts it when the host says so
	Game.I.spells.kinds.decoy_died(self)
	burst()


## It bursts into motes (killed).
func burst() -> void:
	if gone:
		return
	var p := center()
	Game.I.vfx.burst(p, 50, color, Color.WHITE, 5.0, 0.3, 0.9, Vector3.UP, 1.0, {spread = 0.8})
	for i in 30:
		Game.I.vfx.glow(p + Vfx.rand_dir() * 0.5, Vfx.rand_dir() * 1.5 + Vector3(0, 1.5, 0), color.lerp(Color.WHITE, randf() * 0.5), 0.08, randf_range(0.8, 1.6), 0.6)
	Game.I.vfx.shockwave(p, color, 2.0, 0.3, 0.04)
	Game.I.audio.sfx("shatter", p, 0.6, 1.3)
	Game.I.audio.sfx("whisper", p, 0.4, 1.2)
	vanish(false)


## It leaves (time is up: a soft poof; dead: nothing more).
func vanish(soft: bool) -> void:
	if gone:
		return
	gone = true
	alive = false
	if soft:
		Game.I.spells.kinds.poof(center(), color)
	Game.I.actors.erase(self)
	queue_free()


func get_aim(_max_d := 200.0) -> Dictionary:
	var fwd := forward()
	return {origin = rig.tip_pos() if rig else eye(), dir = fwd, point = eye() + fwd * 20.0, target = null, fwd = fwd}


func hand_pos() -> Vector3:
	return rig.tip_pos() if rig else eye()
