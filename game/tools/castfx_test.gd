extends SceneTree
## CASTFX test, in the real game, headless: the element guess of the forge-wait motes, cast_anim cleaning
## and clamping, the cast animation playing on the first-person arms and the body and ending, the
## direction of each channel on the skinned body, the release time of a charged spell (unchanged by
## the animation), the motes of the local forge wait (gather, burst, ash) and of another player's wizard
## (driven through mp.gd's forging state).
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/castfx_test.gd -- --start practice --quality 1

const Rules := preload("res://scripts/spell_rules.gd")

var main: Node
var f := 0
var fails := 0
var started := false
var g: Game


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(_dt: float) -> bool:
	f += 1
	g = Game.I
	if started or g == null or g.state != "playing" or f < 40:
		return false
	started = true
	_run()
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(s: float) -> void:
	var t0 := g.time
	while g.time - t0 < s:
		await physics_frame


func _run() -> void:
	_guess()
	_normalize()
	await _plays()
	await _directions()
	await _release_time()
	await _local_forge()
	await _remote_forge()
	print("CASTFX TEST DONE fails=%d" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- pure parts
func _guess() -> void:
	var cases := {
		"fireball": "fire", "a wall of flames": "fire", "frost nova": "ice", "freeze them": "ice",
		"lightning storm": "lightning", "call the thunder": "lightning", "poison cloud": "poison", "venom spit": "poison",
		"holy light": "holy", "shadow bolt": "shadow", "darkness falls": "shadow", "stone wall": "earth",
		"earthquake": "earth", "tidal wave of water": "water", "gust of wind": "wind", "hello there": "none", "": "none",
		"ice and fire": "ice", "fire and ice": "fire", "sacrifice": "none",
	}
	var bad := []
	for w in cases:
		if ElementGuess.guess(w) != cases[w]:
			bad.append("%s -> %s (want %s)" % [w, ElementGuess.guess(w), cases[w]])
	_check(bad.is_empty(), "element guess from words %s" % [bad])
	_check(ElementGuess.color_of("fire").r > 0.9 and ElementGuess.color_of("fire").b < 0.3, "fire motes are orange")
	_check(ElementGuess.color_of("ice").b > 0.9, "ice motes are pale blue")
	_check(ElementGuess.color_of("poison").g > ElementGuess.color_of("poison").r, "poison motes are green")
	_check(ElementGuess.clean("<script>") == "none" and ElementGuess.clean(5) == "none" and ElementGuess.clean("fire") == "fire", "network kinds are checked")


func _normalize() -> void:
	var ca := CastAnim.of({"cast_anim": {"style": " SLAM ", "duration": 99, "keys": [
		{"t": 0.7, "arm": {"pitch": 99, "yaw": -99}, "staff": {"pitch": "x"}, "body": {"lean": 5}, "ease": "bounce"},
		{"t": 0.2, "arm": {"pitch": -0.5}}, "junk", {"t": null}]}})
	_check(ca.style == "slam" and is_equal_approx(float(ca.duration), 1.5), "style trimmed, duration clamped: %s %s" % [ca.style, ca.duration])
	var keys: Array = ca.get("keys", [])
	_check(keys.size() == 2 and float(keys[0].t) == 0.2 and float(keys[1].t) == 0.7, "keys cleaned and sorted")
	if keys.size() == 2:
		_check(float(keys[1].arm.pitch) == 1.6 and float(keys[1].arm.yaw) == -1.0 and float(keys[1].staff.pitch) == 0.0
			and float(keys[1].body.lean) == 0.4 and keys[1].ease == "inout", "key values clamped: %s" % [keys[1]])
	_check(CastAnim.of({"element": "fire", "effects": [{"type": "projectile"}]}).style == "overhead", "no cast_anim: a style from the spell")
	_check(CastAnim.of({"cast_anim": {"style": "moonwalk"}, "effects": [{"type": "beam"}]}).style == "channel", "a bad style falls back to the spell's own")
	_check(CastAnim.of({"cast_anim": "slam", "effects": [{"type": "blink"}]}).style == "twirl", "a bad cast_anim falls back")
	for st in CastAnim.BASE:
		var cv := CastAnim.curve({"style": st})
		var s0 := CastAnim.sample(cv, 0.0)
		var s1 := CastAnim.sample(cv, 1.0)
		var sm := CastAnim.sample(cv, float(CastAnim.RELEASE[st]))
		if not (s0.arm.is_zero_approx() and s1.arm.is_zero_approx() and s0.staff.is_zero_approx() and s1.body.is_zero_approx()):
			_check(false, "%s rests at both ends" % st)
		if (sm.arm as Vector3).length() + (sm.staff as Vector3).length() < 0.2:
			_check(false, "%s has a pose at its release" % st)
	_check(true, "every style rests at both ends and has a release pose")
	# a custom key replaces the base key near it
	var cv2 := CastAnim.curve({"style": "thrust", "keys": [{"t": 0.46, "arm": {"pitch": 1.2, "yaw": 0, "roll": 0}, "staff": {}, "body": {}, "ease": "out"}]})
	var near := cv2.filter(func(k): return absf(float(k.t) - 0.45) < 0.07)
	_check(near.size() == 1 and is_equal_approx(near[0].arm.x, 1.2), "a spell's key replaces the style's key near it")
	# a forged spell from the offline forge carries a style
	var off: Dictionary = (load("res://scripts/offline_forge.gd")).spell("a storm of lightning")
	var oca = Rules.norm_cast_anim(off.get("cast_anim"))
	_check(oca != null and oca.style == "thrust", "the offline forge writes a style: %s" % [off.get("cast_anim")])


# ---------------------------------------------------------------- playing
func _ready_mana() -> void:
	g.player.mana = g.player.max_mana
	g.player.cooldowns.clear()


func _plays() -> void:
	var pl := g.player
	var sp: Dictionary = g.presets.emberBolt.duplicate(true)
	sp.name = "Castfx Bolt"
	sp.cast_anim = {"style": "overhead", "duration": 0.8}
	_ready_mana()
	var base_r := pl._r_pivot.position
	g.cast_spell(sp)
	var p := CastAnim.play_of(pl)
	_check(p != null and p.style == "overhead", "a cast starts the spell's animation (%s)" % (p.style if p else "none"))
	if p == null:
		return
	var total := p.total()
	await _secs(total * 0.35)
	var moved := pl._r_pivot.position.distance_to(base_r)
	var cp := pl.body.skeleton.get_node_or_null("CastPose") as CastPose if pl.body and pl.body.skeleton else null
	_check(cp != null, "the body has the cast pose modifier")
	await _frames(2)
	_check(cp != null and not cp.last.is_empty() and float(cp.last.u) > 0.0, "the body plays it (u %s)" % (cp.last.get("u") if cp else "-"))
	_check(moved > 0.05, "the first-person staff hand moves (%.3f m)" % moved)
	await _secs(total * 0.7 + 0.1)
	_check(CastAnim.play_of(pl) == null, "the animation ends after %.2f s" % total)
	await _frames(2)
	_check(cp == null or cp.last.is_empty(), "the body is back to its own pose")


## Each channel moves the skinned body the right way (the local player's body; a held pose).
func _directions() -> void:
	var pl := g.player
	var rig := pl.body
	if rig == null or rig.skeleton == null:
		_check(false, "the player has a body")
		return
	CastAnim._ensure_pose(rig, pl.get_instance_id())
	var sk := rig.skeleton
	# hold the body in its casting pose (the arm aims forward), as during a real cast
	pl._body_charging = true
	var head_att := BoneAttachment3D.new()
	sk.add_child(head_att)
	head_att.bone_name = "Head"
	await _secs(0.6)
	var probe := func() -> Dictionary:
		var inv := sk.global_transform.affine_inverse()
		var cpn := sk.get_node_or_null("CastPose")
		return {hand = inv * rig._grip_r.global_position, tip = inv * rig.tip_pos(), head = inv * head_att.global_position,
			fwd = cpn.get("last_fwd") if cpn else null}
	var tests := [
		["arm.pitch + raises the hand", Vector3(0.9, 0, 0), Vector3.ZERO, Vector2.ZERO, func(a, b): return b.hand.y - a.hand.y > 0.08],
		["arm.yaw + brings the hand across (to +X)", Vector3(0, 0.8, 0), Vector3.ZERO, Vector2.ZERO, func(a, b): return b.hand.x - a.hand.x > 0.05],
		["staff.pitch + tips the tip forward", Vector3.ZERO, Vector3(0.9, 0, 0), Vector2.ZERO, func(a, b): return b.tip.z - a.tip.z > 0.1],
		["staff.yaw + tips the tip to the left (+X)", Vector3.ZERO, Vector3(0, 0.7, 0), Vector2.ZERO, func(a, b): return b.tip.x - a.tip.x > 0.1],
		["body.lean + leans forward", Vector3.ZERO, Vector3.ZERO, Vector2(0.35, 0), func(a, b): return b.head.z - a.head.z > 0.05],
	]
	for t in tests:
		CastAnim._plays.erase(pl.get_instance_id())
		await _frames(3)
		var a: Dictionary = probe.call()
		var p := CastAnim.Play.new()
		p.keys = [{t = 0.0, arm = t[1], staff = t[2], body = t[3], ease = "linear"}, {t = 1.0, arm = t[1], staff = t[2], body = t[3], ease = "linear"}]
		p.start = CastAnim.now()
		p.wind = 0.0
		p.rel = 0.0
		p.duration = 1.5
		CastAnim._plays[pl.get_instance_id()] = p
		await _secs(0.25)
		var b: Dictionary = probe.call()
		_check(t[4].call(a, b), "%s (hand %s -> %s, tip %s -> %s, head %s -> %s, fwd %s)" % [t[0], a.hand, b.hand, a.tip, b.tip, a.head, b.head, b.fwd])
	CastAnim._plays.erase(pl.get_instance_id())
	pl._body_charging = false
	head_att.queue_free()


## A charged spell leaves when spells.gd releases it, with or without a cast animation.
func _release_time() -> void:
	var sp: Dictionary = g.presets.meteor.duplicate(true)
	var dur := Spells.charge_time(sp)
	_check(dur > 0.05, "the test spell charges (%.2f s)" % dur)
	var frames := []
	for with_anim in [false, true]:
		var s2 := sp.duplicate(true)
		s2.name = "Castfx Meteor %s" % with_anim
		if with_anim:
			s2.cast_anim = {"style": "raise", "duration": 1.2, "keys": [{"t": 0.3, "arm": {"pitch": 1.5}}]}
		else:
			s2.erase("cast_anim")
		await _secs(0.3)
		_ready_mana()
		var t0 := g.time
		g.cast_spell(s2)
		var p := CastAnim.play_of(g.player)
		var n := 0
		while not g.spells.charging.is_empty() and n < 200:
			await physics_frame
			n += 1
		frames.append(n)
		if with_anim and p:
			_check(absf(p.release_at() - (t0 + dur)) < 0.001, "the animation's release point is the spell's release (%.3f vs %.3f)" % [p.release_at() - t0, dur])
			var at := p.u_at(p.wind)
			_check(is_equal_approx(at, p.rel), "the curve is at its release point then (u %.2f)" % at)
		elif with_anim:
			_check(false, "a charged cast plays its animation")
	_check(frames[0] == frames[1] and frames[0] > 0, "the release comes after the same frames with and without the animation (%s)" % [frames])


# ---------------------------------------------------------------- forge-wait motes
func _local_forge() -> void:
	var pl := g.player
	g.forge_hook = func(words: String) -> Dictionary:
		await create_timer(1.5).timeout
		if words.contains("fail"):
			return {error = "cannot reach the spell server"}
		var s: Dictionary = g.presets.frostShards.duplicate(true)
		s.incantation = words
		s.name = "Castfx Frost %d" % randi()
		return {spell = s, source = "claude", ms = 1500}
	g.on_spoken("a frost spear of winter", "typed")
	await _frames(3)
	var m := ForgeMotes.of(pl)
	_check(m.state == "gather" and m.kind == "ice", "the local forge wait gathers ice motes (%s, %s)" % [m.state, m.kind])
	_check(m.particles.emitting and m.particles.amount <= 300, "one emitter, %d motes" % m.particles.amount)
	var s0 := m.strength
	await _secs(1.0)
	_check(m.strength > s0, "the swirl grows while it waits (%.2f -> %.2f)" % [s0, m.strength])
	var d := m.global_position.distance_to(pl._book.global_position)
	_check(d < 0.3, "the motes are at the book in first person (%.2f m)" % d)
	_check(m.particles.layers == Player.FP_LAYER, "first person: the motes are on the own view's layer")
	var saw_collapse := false
	var t2 := g.time
	while g.time - t2 < 3.0:
		await physics_frame
		if m.state == "collapse":
			saw_collapse = true
			break
	_check(saw_collapse, "the spell comes: the swirl collapses")
	await _secs(0.8)
	_check(m.state == "idle", "then it ends (%s)" % m.state)
	await _secs(1.0)
	g.on_spoken("a fireball that will fail", "typed")
	await _frames(3)
	_check(m.state == "gather" and m.kind == "fire", "a new wait: fire motes (%s)" % m.kind)
	var saw_ash := false
	var t1 := g.time
	while g.time - t1 < 3.0:
		await physics_frame
		if m.state == "ash":
			saw_ash = true
			break
	_check(saw_ash, "the forge fails: the motes fall as ash")
	await _secs(2.2)
	_check(m.state == "idle", "the ash is gone")
	g.forge_hook = Callable()


func _remote_forge() -> void:
	var rp := RemotePlayer.new()
	rp.setup(4242, "Tester", 0)
	main.add_child(rp)
	rp.global_position = g.player.global_position + Vector3(4, 0, -4)
	g.mp.peers[4242] = rp
	await _frames(5)
	rp.tick(1.0 / 30.0)
	g.mp.rforging_show(4242, "start", "lightning", Color(1, 1, 1))
	var m := ForgeMotes.of(rp)
	_check(m.state == "gather" and m.kind == "lightning", "another wizard's forging state shows motes (%s %s)" % [m.state, m.kind])
	for i in 20:
		rp.tick(1.0 / 30.0)
		await physics_frame
	_check(m.global_position.distance_to(rp.rig.tip_pos()) < 0.05, "at that wizard's staff tip")
	_check(m.particles.layers == 1 and m.visible, "seen by every camera")
	g.mp.rforging_show(4242, "bind", "lightning", Color(0.2, 1.0, 0.3))
	_check(m.state == "collapse", "its spell came: collapse")
	await _secs(0.8)
	_check(m.state == "idle", "and gone")
	g.mp.rforging_show(4242, "start", "<bad>", Color(9, 9, 9))
	_check(m.kind == "none", "a bad kind from the network becomes none")
	g.mp.rforging_show(4242, "fail", "none", Color.WHITE)
	_check(m.state == "ash", "its forge failed: ash")
	g.mp.rforging_show(4242, "explode", "fire", Color.WHITE)
	_check(m.state == "ash", "unknown states are ignored")
	# the remote wizard casting a forged spell plays its animation (spells.gd hook)
	var sp: Dictionary = g.presets.emberBolt.duplicate(true)
	sp.cast_anim = {"style": "sweep"}
	CastAnim.on_cast(rp, sp, 0.0)
	var p := CastAnim.play_of(rp)
	_check(p != null and p.style == "sweep" and rp.rig.skeleton.get_node_or_null("CastPose") != null, "a joined wizard plays the spell's cast animation")
	g.mp.peers.erase(4242)
	rp.queue_free()
	await _frames(2)
