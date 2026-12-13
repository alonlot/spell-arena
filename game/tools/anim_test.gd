extends SceneTree
## ANIM test, in the real game, headless: the first-person arms and the third-person body through their
## states, checking that no bone goes wild (not finite, or far from where it belongs) and that the feet
## stand on a slope.
##   first person: idle, walk, sprint, jump and land, every cast style, every weapon's swing (twice, for
##   the combo), a hit, a page turn, the grab pose, death
##   third person (another player's wizard on a slope): idle, walk, jog, sprint, a turn on the spot, a
##   cast while running, a swing, light and hard hits, knockdown and getting up, death on the slope
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/anim_test.gd -- --start practice --quality 1

const STYLES := ["thrust", "sweep", "overhead", "circle", "raise", "slam", "twirl", "push", "pull", "channel"]
const WEAPONS := ["sword", "axe", "hammer", "spear", "dagger", "bow", "staff"]

var main: Node
var f := 0
var fails := 0
var started := false
var g: Game
var rp: RemotePlayer
var rp_vel := Vector3.ZERO
var cam: Camera3D
var bad_fp := []
var bad_tp := []
var watch_fp := false
var watch_tp := false
var _gaps := [0.0, 0.0]
var _bb_max := 0.0
var _slip_prev := [Vector3.INF, Vector3.INF]
var _slip_d := 0.0
var _slip_t := 0.0
var _slip_on := false
var _slip_time := 0.0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(dt: float) -> bool:
	f += 1
	g = Game.I
	if rp and is_instance_valid(rp):
		var p := rp.global_position + rp_vel * dt
		p.y = _ground(p).y
		rp.global_position = p
		rp._vel = rp_vel
		rp.velocity = rp_vel
		rp.tick(dt)
		if cam:
			cam.global_position = rp.global_position + Vector3(0, 1.6, 4.0)
	if watch_fp:
		_watch_fp()
	if started or g == null or g.state != "playing" or f < 40:
		return false
	started = true
	_run()
	return false


func _secs(s: float) -> void:
	var t0 := g.time
	while g.time - t0 < s:
		await physics_frame


func _run() -> void:
	await _fp()
	await _tp()
	print("ANIM TEST DONE fails=%d" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- first person
func _watch_fp() -> void:
	var pl := g.player
	if pl == null or bad_fp.size() > 8:
		return
	for arm in [pl._arm_r, pl._arm_l]:
		if arm and not (arm as FPArm).pose_ok():
			bad_fp.append("arm bones %s at %s" % [arm.name, _state])
	var ok := pl.camera.global_transform.origin.is_finite() and pl.camera.global_basis.x.is_finite()
	var bx := pl._book.global_transform if pl._book else Transform3D()
	ok = ok and bx.origin.is_finite() and bx.basis.y.is_finite()
	if pl._book and pl.alive and bx.origin.distance_to(pl.camera.global_position) > 2.0:
		ok = false
	if not ok:
		bad_fp.append("camera or book at %s" % _state)


var _state := ""


func _phase(nm: String) -> void:
	_state = nm


func _fp() -> void:
	var pl := g.player
	pl.yaw = 0.3
	pl.pitch = -0.05
	watch_fp = true
	_phase("idle")
	await _secs(1.2)
	_phase("walk")
	Input.action_press("fwd")
	await _secs(1.0)
	_phase("sprint")
	Input.action_press("sprint")
	await _secs(1.0)
	Input.action_release("sprint")
	_phase("jump")
	Input.action_press("jump")
	await _secs(0.2)
	Input.action_release("jump")
	await _secs(1.2)
	Input.action_release("fwd")
	_phase("land")
	await _secs(0.6)
	# every cast style, on the arms (the release time is the spell's)
	for st in STYLES:
		_phase("cast " + st)
		pl.mana = 999.0
		pl.cooldowns.clear()
		var sp: Dictionary = (g.presets.frostShards as Dictionary).duplicate(true)
		sp.cast_anim = {"style": st}
		sp.name = "Test " + st
		g.spells.cast(pl, sp)
		var p := CastAnim.play_of(pl)
		_check(p != null and p.style == st, "cast style %s plays" % st)
		await _secs(1.6)
	# every weapon: two blows (the combo alternates sides)
	for w in WEAPONS:
		_phase("swing " + w)
		pl.set_weapon({type = w, enchant = null})
		await _secs(0.4)
		var r0 := pl.hand_pos()
		_check(r0.is_finite() and pl.tip_pos().is_finite(), "%s held (hand and tip)" % w)
		for k in 2:
			pl.attack_cd = 0.0
			pl.attack()
			await _secs(0.25)
		await _secs(1.0)
		_check(pl.swing_t < 0.0 or pl.swing_t > 0.5, "%s swing ends" % w)
	pl.set_weapon({type = "staff", enchant = null})
	_phase("hit")
	pl._on_hurt(25.0, null)
	await _secs(0.6)
	_phase("page turn")
	pl.book_read = 2.0
	pl.show_page(g.presets.frostShards, 1, 2)
	await _secs(0.25)
	_check(pl._leaf != null and pl._leaf.visible, "a page turns (the leaf shows)")
	await _secs(0.6)
	pl.show_page({}, 0, 2)
	await _secs(0.8)
	# a wall right in front: the hands draw in
	_phase("wall")
	# face open ground first (the walk may have ended near a wall)
	for k in 8:
		if pl._wall_near() <= 0.0:
			break
		pl.yaw += PI / 4.0
		await physics_frame
	await _secs(0.8)
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(4, 4, 0.2)
	cs.shape = bx
	wall.add_child(cs)
	wall.collision_layer = 1
	main.add_child(wall)
	var fwd := -pl.camera.global_basis.z
	wall.global_position = pl.camera.global_position + fwd * 0.55
	wall.look_at(pl.camera.global_position)
	var r_before: Vector3 = pl._r_pivot.position
	await _secs(0.8)
	_check(pl._wall_k > 0.5 and pl._r_pivot.position.z - r_before.z > 0.08, "a wall in front: the hands draw in (%.2f, right hand %.2f m back)" % [pl._wall_k, pl._r_pivot.position.z - r_before.z])
	wall.queue_free()
	await _secs(0.8)
	_check(pl._wall_k < 0.2, "and come back when it is gone (%.2f)" % pl._wall_k)
	_phase("grab")
	pl.grab_pose(true)
	await _secs(0.6)
	pl.grab_pose(false)
	await _secs(0.4)
	_phase("death")
	pl.practice_immortal = false
	pl.take_damage(99999.0, null)
	await _secs(1.6)
	_check(not pl.alive, "the player died")
	_check(pl.camera.position.y < 1.0, "the view fell (%.2f)" % pl.camera.position.y)
	watch_fp = false
	_check(bad_fp.is_empty(), "first-person bones and book stay sane %s" % [bad_fp])
	# back on the feet for the rest
	pl.reset(pl.global_position)
	pl.practice_immortal = true
	pl.camera.rotation.z = 0.0
	g.state = "playing"
	await _secs(0.5)


# ---------------------------------------------------------------- third person
func _ground(p: Vector3) -> Vector3:
	var h := g.spells.ray(p + Vector3(0, 20, 0), p - Vector3(0, 40, 0))
	return h.position if not h.is_empty() else Vector3(p.x, TD.height_at(p.x, p.z), p.z)


## Open ground that slopes 12 to 22 degrees, near the player.
func _slope_spot() -> Vector3:
	var c := g.player.global_position
	var best := Vector3.INF
	var best_d := INF
	for ix in range(-30, 31):
		for iz in range(-30, 31):
			var p := c + Vector3(ix * 4.0, 0, iz * 4.0)
			if absf(p.x) > TD.MAP_HALF - 5.0 or absf(p.z) > TD.MAP_HALF - 5.0:
				continue
			var n := TD.normal_at(p.x, p.z)
			if n.y > 0.978 or n.y < 0.927:
				continue
			# the same slope a little way around (not a crease), and no building
			var n2 := TD.normal_at(p.x + 0.6, p.z + 0.6)
			if n2.dot(n) < 0.995:
				continue
			var gp := _ground(p)
			if absf(gp.y - TD.height_at(p.x, p.z)) > 0.05:
				continue
			var d := p.distance_squared_to(c)
			if d < best_d:
				best_d = d
				best = gp
	return best


## Called when the skeleton's final pose is ready (after RigMod): the poses read here are the ones drawn.
## Open flat ground with a straight 26 m run along +X (for the foot slide measure).
func _flat_spot() -> Vector3:
	var c := g.player.global_position
	var best := Vector3.INF
	var best_d := INF
	for ix in range(-25, 26):
		for iz in range(-25, 26):
			var p := c + Vector3(ix * 5.0, 0, iz * 5.0)
			if absf(p.x) > TD.MAP_HALF - 35.0 or absf(p.z) > TD.MAP_HALF - 10.0:
				continue
			var ok := true
			for k in 14:
				var q := p + Vector3(k * 2.0, 0, 0)
				if TD.normal_at(q.x, q.z).y < 0.995 or absf(_ground(q).y - TD.height_at(q.x, q.z)) > 0.05:
					ok = false
					break
			var d := p.distance_squared_to(c)
			if ok and d < best_d:
				best_d = d
				best = _ground(p)
	return best


func _ground_n() -> Vector3:
	var gh := g.spells.ray(rp.global_position + Vector3.UP, rp.global_position + Vector3.DOWN * 2.0)
	return gh.normal if not gh.is_empty() else Vector3.UP


func _watch_tp() -> void:
	if rp == null or not is_instance_valid(rp):
		return
	var sk := rp.rig.skeleton
	_gaps = _foot_gaps()
	# planted feet should not slide: horizontal motion of a ball of the foot that touches the ground
	if g.time == _slip_time:
		return       # the skeleton can update twice in one game step
	var step := g.time - _slip_time
	_slip_time = g.time
	for i in 2:
		var bi := sk.find_bone("ball_" + "lr"[i])
		var w := sk.global_transform * sk.get_bone_global_pose(bi).origin
		var low: bool = _gaps[i] < 0.03
		if _slip_on and low and _slip_prev[i] != Vector3.INF:
			var dd := Vector2(w.x - _slip_prev[i].x, w.z - _slip_prev[i].z).length()
			_slip_d += dd
			_slip_t += step
		_slip_prev[i] = w if low else Vector3.INF
	var bb: Vector2 = rp.rig._bb_ang
	_bb_max = maxf(_bb_max, bb.length() if bb.is_finite() else 99.0)
	if not watch_tp or bad_tp.size() > 8:
		return
	var base := sk.global_position
	for i in sk.get_bone_count():
		if sk.get_bone_name(i).contains("leaf"):
			continue      # end markers from the export, they move no skin
		var t := sk.global_transform * sk.get_bone_global_pose(i)
		if not t.origin.is_finite() or not t.basis.x.is_finite() or t.origin.distance_to(base) > 3.5:
			bad_tp.append("bone %s at %s (%s from %s)" % [sk.get_bone_name(i), _state, t.origin, base])
			return


## How far each foot's ball is above the ground under it, beyond its height in the T-pose.
func _foot_gaps() -> Array:
	var sk := rp.rig.skeleton
	var out := []
	for s in ["l", "r"]:
		var bi := sk.find_bone("ball_" + s)
		var w := sk.global_transform * sk.get_bone_global_pose(bi).origin
		var rest_h := sk.get_bone_global_rest(bi).origin.y * sk.global_basis.get_scale().y
		out.append(w.y - _ground(w).y - rest_h)
	return out


func _tp() -> void:
	var spot := _slope_spot()
	_check(spot != Vector3.INF, "found a slope to stand on")
	if spot == Vector3.INF:
		return
	rp = RemotePlayer.new()
	rp.setup(4242, "Morwen", 0)
	main.add_child(rp)
	g.mp.peers[4242] = rp
	rp.global_position = spot
	rp.rig.skeleton.skeleton_updated.connect(_watch_tp)
	cam = Camera3D.new()
	main.add_child(cam)
	cam.current = true
	var n := TD.normal_at(spot.x, spot.z)
	var down_hill := Vector3(n.x, 0, n.z).normalized()
	var across := down_hill.cross(Vector3.UP).normalized()
	# facing across the slope: one foot uphill, one downhill
	rp.yaw = atan2(-across.x, -across.z)
	watch_tp = true
	_phase("tp idle on the slope")
	await _secs(1.5)
	var gaps := _gaps
	print("     slope %.0f deg, foot gaps %.3f %.3f m, hips dropped %.3f" % [rad_to_deg(acos(n.y)), gaps[0], gaps[1], rp.rig.mod.hip_drop])
	_check(absf(gaps[0]) < 0.05 and absf(gaps[1]) < 0.05, "both feet on the slope (gaps %.3f, %.3f m)" % [gaps[0], gaps[1]])
	_check(rp.rig.mod.hip_drop < -0.02, "the hips dropped for the lower foot (%.3f)" % rp.rig.mod.hip_drop)
	_bb_max = 0.0
	var flat := _flat_spot()
	_check(flat != Vector3.INF, "found flat ground to run on")
	for e in [["tp walk", 1.4], ["tp jog", 5.0], ["tp run", 6.5], ["tp sprint", 10.0]]:
		_phase(e[0])
		if flat != Vector3.INF:
			rp.global_position = flat
			rp.yaw = atan2(-1.0, 0.0)
			rp_vel = Vector3.RIGHT * float(e[1])
		else:
			rp_vel = across * float(e[1])
		await _secs(0.5)
		_slip_d = 0.0
		_slip_t = 0.0
		_slip_on = true
		await _secs(1.2)
		_slip_on = false
		var slip := _slip_d / maxf(_slip_t, 1e-3)
		print("     %s at %.1f m/s: planted feet slide %.2f m/s (%.0f%% of the frames touch)" % [e[0], e[1], slip, 100.0 * _slip_t / 2.4])
		_check(slip < 0.15 * float(e[1]) + 0.15, "%s: the planted feet keep pace with the ground (slide %.2f m/s)" % [e[0], slip])
		var lm: Vector2 = rp.rig._loco_map(float(e[1]))
		_check(lm.y > 0.5 and lm.y < 2.0, "%s: clip time scale %.2f" % [e[0], lm.y])
	rp.global_position = spot + across * 3.0
	rp_vel = across * 6.5
	# cast while running: the legs keep running
	_phase("tp cast running")
	var sp: Dictionary = (g.presets.frostShards as Dictionary).duplicate(true)
	sp.cast_anim = {"style": "thrust"}
	CastAnim.on_cast(rp, sp, 0.0)
	rp.cast_anim(sp)
	await _secs(0.8)
	rp_vel = Vector3.ZERO
	_phase("tp stop")
	await _secs(1.0)
	var bbk: Node3D = rp.rig._belt_book
	var pel := rp.rig.skeleton.global_transform * rp.rig.skeleton.get_bone_global_pose(rp.rig.skeleton.find_bone("pelvis")).origin
	_check(bbk != null and bbk.global_position.distance_to(pel) < 0.5, "the belt book hangs at the hip")
	_check(_bb_max > 0.05 and _bb_max < 1.4, "and swings with the running and the stop (%.2f rad)" % _bb_max)
	# a turn on the spot: the feet lag, then step
	_phase("tp turn")
	var y0 := rp.yaw
	rp.yaw = y0 + 1.0
	await _secs(0.05)
	var lag := absf(rp.rig._turn_lag)
	_check(lag > 0.3, "turning on the spot: the feet stay a moment (lag %.2f)" % lag)
	await _secs(1.2)
	_check(absf(rp.rig._turn_lag) < 0.65, "then step round (lag %.2f)" % absf(rp.rig._turn_lag))
	_phase("tp swing")
	rp.set_weapon_state("sword", null, Color(0, 0, 0, 0))
	await _secs(0.3)
	rp.swing_anim()
	await _secs(1.0)
	_phase("tp hits")
	rp._on_hurt(5.0, g.player)
	await _secs(0.5)
	rp._on_hurt(40.0, g.player)
	_check(rp.rig._act == "stagger", "a hard blow staggers (%s)" % rp.rig._act)
	await _secs(1.2)
	_phase("tp knockdown")
	rp.rig.push(across, 20.0)
	_check(rp.rig.is_down(), "a big push knocks down")
	await _secs(0.9)
	var kn := _ground_n()
	var kup: Vector3 = rp.rig.model.global_basis.y.normalized()
	_check(kup.dot(kn) > 0.97, "knocked down, the body lies along the ground (%.3f)" % kup.dot(kn))
	await _secs(1.9)
	_check(not rp.rig.is_down(), "and the wizard gets up")
	_phase("tp death")
	rp.alive = false
	rp.rig.dead_t = 0.0
	await _secs(2.5)
	var up: Vector3 = rp.rig.model.global_basis.y.normalized()
	n = _ground_n()
	_check(up.dot(n) > 0.97, "the body lies along the slope (%.3f)" % up.dot(n))
	rp.alive = true
	rp.revive_look()
	await _secs(0.5)
	watch_tp = false
	_check(bad_tp.is_empty(), "third-person bones stay sane %s" % [bad_tp])
	g.mp.peers.erase(4242)
	rp.queue_free()
	rp = null
	await physics_frame
