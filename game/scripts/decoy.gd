class_name Decoy
extends Actor
## A copy of a wizard made by an illusion spell (SpellKinds._decoy). It looks like its caster (body,
## robe, hat or hood, weapon and its enchant glow; IllusionLook.appearance) with only a faint tell: a thin
## rim of light, a slow band that climbs it and now and then a flicker with a ripple. It runs off the way
## the caster looked, then acts the part: faces the nearest foe, weaves fake spells at it (harmless bolts
## that fizzle), swings at foes that come close, side-steps. It is an Actor on the caster's team with
## little health: enemies prefer it as a target (SpellKinds.ai_pick_target). When it is killed it shatters
## into glass-like shards; when its time ends it breaks more softly.
##
## Network: the host (or a single player game) runs it and gives it a number; the others build the same
## copy from the host's message and follow the host's positions and gestures (MP.decoy_*), and break it
## when the host says.

const Look := preload("res://scripts/illusion_look.gd")
const BOLT_SPEED := 22.0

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
var net_id := 0               ## host-given number in a network game (0 = this computer only)
var puppet := false           ## a joined game: the host runs it, this copy follows
var look := {}
var gone := false
var casts := 0                ## gestures so far (sent to the others, who play them too)
var swings := 0
var foe: Actor
var net_updates := 0          ## states received from the host (tests)
var _gest := 1.2
var _swing_cd := 0.0
var _mat: ShaderMaterial
var _flick_in := 2.5
var _flick := 0.0
var _side_t := 2.0
var _side := Vector3.ZERO
var _side_left := 0.0
var _bolts: Array = []        # fake bolts {pos, vel, life}
var _net_pos := Vector3.INF
var _net_yaw := 0.0
var _net_vel := Vector3.ZERO
var _seen_casts := 0
var _seen_swings := 0
var _foe_t := 0.0


## look: IllusionLook.appearance() (or the old [kind, robe, trim, weapon]).
func setup(src: Actor, look_in, d: float, dir: Vector3, c: Color, ser: int) -> void:
	source = src
	team = src.team if src != null and is_instance_valid(src) else 0
	collision_layer = 0          # nothing collides with it; spells and blades find it by distance
	collision_mask = 1
	if look_in is Array:
		var a: Array = look_in
		look = {kind = a[0], variant = a[0], tint = a[1], trim = a[2], weapon = a[3], enchant = Color(0, 0, 0, 0), height = 1.8}
	else:
		look = look_in
	height = float(look.get("height", 1.8))
	radius = 0.4
	max_hp = 30.0
	hp = max_hp
	dur = d
	color = c
	serial = ser
	walk_dir = dir
	walk_t = randf_range(1.4, 2.0)
	yaw = atan2(-dir.x, -dir.z)
	_side_t = randf_range(1.5, 3.0)
	_flick_in = randf_range(1.2, 3.0)
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	var cs := CollisionShape3D.new()
	cs.shape = cap
	cs.position.y = height / 2.0
	add_child(cs)
	floor_snap_length = 0.4
	if src != null and is_instance_valid(src) and src.get("display_name") != null:
		display_name = str(src.get("display_name"))
	else:
		display_name = Game.I.mp.my_name
	rig = Look.make_rig(look)
	add_child(rig)
	rig.rotation.y = yaw
	Look.finish_rig(rig, look)
	_mat = Look.shimmer_mat(c.lerp(Color(0.8, 0.9, 1.0), 0.45), 1.0)
	Look.dress(rig, _mat)
	if src is RemotePlayer or src is Enemy:
		# others' wizards wear a name above the head here: so does their copy
		plate = Label3D.new()
		plate.text = display_name
		plate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		plate.pixel_size = 0.004
		plate.font_size = 40
		plate.outline_size = 10
		plate.modulate = Color(0.75, 0.9, 1.0) if src is RemotePlayer else (src as Enemy).plate.modulate
		plate.position.y = height + (0.6 if src is RemotePlayer else 0.75)
		add_child(plate)


func _physics_process(dt: float) -> void:
	if gone or Game.I == null or Game.I.paused or not alive:
		return
	t += dt
	_tick_look(dt)
	_tick_bolts(dt)
	if puppet:
		_puppet_tick(dt)
		return
	update_common(dt)
	if not alive:
		return
	if t >= dur:
		Game.I.spells.kinds.decoy_ended(self)
		vanish(true)
		return
	if foe != null and (not is_instance_valid(foe) or not foe.alive):
		foe = null
	_foe_t -= dt
	if _foe_t <= 0.0:
		_foe_t = 0.4
		foe = _nearest_foe(24.0)
	var wish := Vector3.INF
	var face := walk_dir
	if t < walk_t:
		wish = walk_dir * 4.6
	else:
		var to := Vector3.ZERO
		if foe:
			to = foe.global_position - global_position
			to.y = 0.0
			if to.length() > 0.1:
				face = to.normalized()
		# a few steps aside now and then, so it does not stand like a post
		_side_t -= dt
		if _side_t <= 0.0:
			_side_t = randf_range(1.8, 3.6)
			_side_left = randf_range(0.35, 0.7)
			var r := face.cross(Vector3.UP).normalized()
			_side = r * (1.0 if randf() < 0.5 else -1.0) * randf_range(2.0, 3.0)
			if foe and to.length() > 14.0 and randf() < 0.6:
				_side += face * 2.0   # and closer, to keep up the act
		if _side_left > 0.0:
			_side_left -= dt
			wish = _side
		else:
			wish = Vector3.ZERO
		# acting: a blow at foes in reach, fake spells at the others
		_swing_cd -= dt
		_gest -= dt
		if foe and to.length() < 2.8:
			if _swing_cd <= 0.0:
				_swing_cd = randf_range(0.9, 1.3)
				gesture_swing()
		elif _gest <= 0.0:
			_gest = randf_range(1.5, 2.6)
			var aim := foe.center() if foe else global_position + face * 18.0 + Vector3(0, 1.2, 0)
			gesture_cast(aim)
	var ty := atan2(-face.x, -face.z)
	yaw += wrapf(ty - yaw, -PI, PI) * minf(1.0, dt * 8.0)
	integrate(dt, wish, 40.0)
	rig.rotation.y = yaw
	rig.look_at_point = foe.eye() if foe and is_instance_valid(foe) else Vector3.INF
	rig.animate(dt, Vector2(velocity.x, velocity.z).length(), true, is_on_floor())


## The nearest living foe it can see (for facing and the act).
func _nearest_foe(rng: float) -> Actor:
	var best: Actor = null
	var bd := rng * rng
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == team or a is Decoy or a.get("dummy") == true:
			continue
		var d: float = a.global_position.distance_squared_to(global_position)
		if d < bd:
			bd = d
			best = a
	return best


## A pretended spell: the cast motion, a flash at the weapon's tip and a bolt that fizzles before it lands.
func gesture_cast(aim: Vector3) -> void:
	casts += 1
	rig.play_cast()
	var tip := rig.tip_pos()
	Game.I.vfx.burst(tip, 10, color, Color.WHITE, 2.0, 0.2, 0.4)
	var dir := (aim - tip).normalized() if aim.distance_to(tip) > 0.5 else -rig.global_transform.basis.z
	var dist := clampf(aim.distance_to(tip), 3.0, 24.0)
	_bolts.append({pos = tip, vel = dir * BOLT_SPEED, life = dist / BOLT_SPEED * randf_range(0.75, 0.95)})
	Game.I.audio.sfx("whoosh", tip, 0.35, 1.3)


func gesture_swing() -> void:
	swings += 1
	rig.play_swing()
	Game.I.audio.sfx("swing", center(), 0.6, randf_range(0.95, 1.1))


func _tick_bolts(dt: float) -> void:
	var vfx: Vfx = Game.I.vfx
	for b in _bolts.duplicate():
		b.life -= dt
		var p0: Vector3 = b.pos
		b.pos = p0 + b.vel * dt
		for k in 3:
			var q: Vector3 = p0.lerp(b.pos, k / 3.0)
			vfx.glow(q, Vfx.rand_dir() * 0.3, color.lerp(Color.WHITE, 0.3), 0.18, 0.16, 3.0)
		vfx.glow(b.pos, Vector3.ZERO, Color.WHITE.lerp(color, 0.3), 0.32, 0.05, 1.0)
		if b.life <= 0.0:
			# it was never real: it frays into motes before it lands
			vfx.burst(b.pos, 12, color, Color.WHITE, 1.6, 0.18, 0.45, Vector3.ZERO, 1.0, {spread = 0.4})
			Game.I.audio.sfx("fizzle", b.pos, 0.35, 1.2)
			_bolts.erase(b)


## The tell: a slow shimmer, and every few seconds a short flicker (it thins and ripples).
func _tick_look(dt: float) -> void:
	_flick_in -= dt
	if _flick_in <= 0.0:
		_flick_in = randf_range(2.2, 4.5)
		_flick = 0.22
	var f := 0.0
	if _flick > 0.0:
		_flick -= dt
		f = clampf(_flick / 0.22, 0.0, 1.0)
		f = f * (0.5 + 0.5 * sin(_flick * 90.0))
	_mat.set_shader_parameter("flicker", f)
	var fade_in := minf(1.0, t / 0.35)
	var fade_out := minf(1.0, maxf(0.0, dur - t) / 0.5) if not puppet else 1.0
	var tr := maxf(1.0 - fade_in * fade_out, f * 0.45)
	for mi in rig._meshes:
		if is_instance_valid(mi):
			(mi as GeometryInstance3D).transparency = tr
	Look.keep(rig, _mat)


## A joined game: follow the host's copy.
func _puppet_tick(dt: float) -> void:
	if t > dur + 4.0:
		vanish(true)     # the host's word never came: leave anyway
		return
	if _net_pos != Vector3.INF:
		var want := _net_pos + _net_vel * 0.05
		global_position = global_position.lerp(want, minf(1.0, dt * 10.0))
		if global_position.distance_to(want) > 5.0:
			global_position = want
		yaw += wrapf(_net_yaw - yaw, -PI, PI) * minf(1.0, dt * 12.0)
	rig.rotation.y = yaw
	while _seen_casts < casts:
		_seen_casts += 1
		rig.play_cast()
		var tip := rig.tip_pos()
		Game.I.vfx.burst(tip, 10, color, Color.WHITE, 2.0, 0.2, 0.4)
		var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
		_bolts.append({pos = tip, vel = fwd * BOLT_SPEED, life = randf_range(0.4, 0.7)})
	while _seen_swings < swings:
		_seen_swings += 1
		rig.play_swing()
	rig.animate(dt, Vector2(_net_vel.x, _net_vel.z).length(), true, true)


## The host's state: position, facing, how many gestures so far.
func net_state(pos: Vector3, y: float, vel: Vector3, n_cast: int, n_swing: int) -> void:
	if _net_pos == Vector3.INF:
		global_position = pos
		yaw = y
		_seen_casts = n_cast
		_seen_swings = n_swing
	_net_pos = pos
	_net_yaw = y
	_net_vel = vel
	casts = n_cast
	swings = n_swing


func _on_hurt(_dealt: float, src: Actor) -> void:
	var dir := Vector3.ZERO
	if src and is_instance_valid(src):
		dir = global_position - src.global_position
	rig.hit(dir)
	_flick = 0.3
	Game.I.vfx.burst(center(), 8, color, Color.WHITE, 2.5, 0.2, 0.3)


func _on_death(src: Actor) -> void:
	# the host decides; everybody else breaks it when the host says so
	var dir := Vector3.ZERO
	if src and is_instance_valid(src):
		dir = global_position - src.global_position
	Game.I.spells.kinds.decoy_died(self, dir)
	burst(dir)


## It shatters (killed).
func burst(hit_dir := Vector3.ZERO) -> void:
	if gone:
		return
	Look.shatter(global_position, height, look, color, hit_dir, 1.0)
	vanish(false)


## It leaves (time is up: it breaks softly into a few shards and wisps; killed: nothing more).
func vanish(soft: bool) -> void:
	if gone:
		return
	gone = true
	alive = false
	if soft and is_inside_tree():
		Look.shatter(global_position, height, look, color, Vector3.ZERO, 0.45)
	Game.I.actors.erase(self)
	queue_free()


func get_aim(_max_d := 200.0) -> Dictionary:
	var fwd := forward()
	return {origin = rig.tip_pos() if rig else eye(), dir = fwd, point = eye() + fwd * 20.0, target = null, fwd = fwd}


func hand_pos() -> Vector3:
	return rig.tip_pos() if rig else eye()
