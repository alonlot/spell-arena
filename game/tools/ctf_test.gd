extends SceneTree
## Headless test of capture the flag (ctf.gd, ctf_flag.gd, ctf_bot.gd), single player with the bot:
##   spawns in the right castle, take the enemy flag, the carrier is 10 % slower (walked distance),
##   a carrier's blink fizzles (the book's cast and the spell engine), capture only while your own
##   flag is home, the carrier falls -> the flag drops where they fell, return by touch, the dropped flag
##   goes home by itself after 30 s, win at 3, the clock (a lead wins, a tie -> sudden death), a dropped
##   flag never ends under the terrain or in deep water (river, lake, under the ground, in the air,
##   walls, the map edge), the bot chases a carrier, the bot scores when the player stands still, and a
##   player who plays (a simple scripted one: walks the paths, shoots the bot) beats the bot.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/ctf_test.gd -- --start ctf --quality 1
## Prints CTFTEST lines, then "CTF TEST DONE pass=N fail=M".

var main: Node
var g: Game
var c: Ctf
var passes := 0
var fails := 0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	_run.call_deferred()


func check(name: String, ok: bool, info := "") -> void:
	if ok:
		passes += 1
	else:
		fails += 1
	print("CTFTEST %s %s %s" % [name, "PASS" if ok else "FAIL", info])


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _secs(s: float) -> void:
	await _frames(int(s * Engine.physics_ticks_per_second))


func _put(a: Actor, p: Vector3) -> void:
	a.global_position = p
	a.velocity = Vector3.ZERO


func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, g.spells.ground_at(p.x, p.z, p.y + 2.0) + 0.05, p.z)


## Where the flag's foot is, standing next to it (1 m off, on the ground).
func _beside(f: CtfFlag) -> Vector3:
	var p := f.flag_pos() + Vector3(1.0, 0, 0.0)
	return _ground(Vector3(p.x, p.y + 1.0, p.z))


func _stand_ground(t: int) -> Vector3:
	var s := Ctf.stand_pos(t)
	return Vector3(s.x + 1.6, s.y - 1.34 + 0.05, s.z)


func _new_match(with_bot: bool) -> void:
	g.start("ctf")
	c = g.ctf
	await _frames(3)
	if not with_bot and c.bot:
		c.bot.remove()
	await _frames(2)


func _run() -> void:
	g = Game.I
	while not g.nav.valley_ready():
		await process_frame
	await _frames(10)
	var t0 := Time.get_ticks_msec()
	# --only a,b runs some parts (fair, spawns, carry, blink, capture, drop, auto, win, safe, grab, narr, chase, score, play)
	var only := ""
	var args := OS.get_cmdline_user_args()
	if args.has("--only") and args.find("--only") + 1 < args.size():
		only = args[args.find("--only") + 1]
	var parts := [["fair", _fair], ["spawns", _spawns], ["carry", _take_carry_speed], ["blink", _blink], ["capture", _capture_rules],
		["drop", _drop_and_return], ["auto", _auto_return], ["win", _win_and_clock], ["safe", _safe_drops],
		["grab", _grab_flag], ["narr", _narration],
		["chase", _bot_chase], ["score", _bot_scores], ["play", _player_plays]]
	for part in parts:
		if only == "" or (part[0] as String) in only.split(","):
			await (part[1] as Callable).call()
	print("CTF TEST DONE pass=%d fail=%d (%.0f s)" % [passes, fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit()


func _path_len(a: Vector3, b: Vector3) -> float:
	var p: PackedVector3Array = g.nav.path(g.nav.valley_map, a, b, true)
	if p.is_empty() or p[-1].distance_to(b) > 2.0:
		return -1.0
	var l := 0.0
	for i in range(1, p.size()):
		l += p[i].distance_to(p[i - 1])
	return l


## Both castles are as far from each other along the navigation mesh (flag to flag, spawn to the
## enemy flag), so neither team walks farther.
func _fair() -> void:
	var foot := [Ctf.stand_pos(0) - Vector3(0, 1.34, 0), Ctf.stand_pos(1) - Vector3(0, 1.34, 0)]
	var ab := _path_len(foot[0], foot[1])
	var ba := _path_len(foot[1], foot[0])
	check("fair: flag to flag", ab > 0.0 and ba > 0.0 and absf(ab - ba) / maxf(ab, ba) < 0.1, "blue->red %.1f m, red->blue %.1f m" % [ab, ba])
	var sa := _path_len(Ctf.spawn_pos(0, 0), foot[1])
	var sb := _path_len(Ctf.spawn_pos(1, 0), foot[0])
	check("fair: spawn to the enemy flag", sa > 0.0 and sb > 0.0 and absf(sa - sb) / maxf(sa, sb) < 0.1, "blue %.1f m, red %.1f m" % [sa, sb])
	var ha := _path_len(Ctf.spawn_pos(0, 0), foot[0])
	var hb := _path_len(Ctf.spawn_pos(1, 0), foot[1])
	print("  spawn to own flag: blue %.1f m, red %.1f m" % [ha, hb])


func _spawns() -> void:
	await _new_match(true)
	var p := g.player
	check("mode", g.mode == "ctf" and c.on and c.flags.size() == 2, "mode=%s" % g.mode)
	check("player blue in Greywatch", Ctf.team_of(p) == 0 and TD.castle_dist(TD.CASTLE, p.global_position.x, p.global_position.z) <= 0.0,
		"at %s" % p.global_position.snapped(Vector3.ONE * 0.1))
	var b: Enemy = c.bot.body
	check("bot red in Emberhold", b != null and Ctf.team_of(b) == 1 and TD.castle_dist(TD.CASTLE2, b.global_position.x, b.global_position.z) <= 0.0,
		"at %s" % (b.global_position.snapped(Vector3.ONE * 0.1) if b else Vector3.ZERO))
	for t in 2:
		var s := Ctf.stand_pos(t)
		var f: CtfFlag = c.flags[t]
		check("flag %d on its stand" % t, f.state == "home" and f.global_position.distance_to(s) < 0.01 and TD.castle_dist(TD.castles()[t], s.x, s.z) <= 0.0,
			"stand %s" % s.snapped(Vector3.ONE * 0.1))
	# every spawn spot stands free in its own castle yard, far from the other castle
	var ok := true
	var info := ""
	for t in 2:
		for i in Ctf.SPAWN_LOCAL.size():
			var q := Ctf.spawn_pos(t, i)
			var free := g.spells.ground_at(q.x, q.z, q.y + 6.0) < q.y + 0.4
			if TD.castle_dist(TD.castles()[t], q.x, q.z) > 0.0 or not free:
				ok = false
				info += " bad %d/%d %s" % [t, i, q.snapped(Vector3.ONE * 0.1)]
	check("spawn spots free in the yards", ok, info)
	# respawn: the player falls and rises again in Greywatch
	p.take_damage(9999.0, null)
	await _secs(1.0)
	check("player down", not p.alive and g.state == "dead")
	await _secs(Ctf.RESPAWN + 2.5)
	check("player rises in Greywatch", p.alive and g.state == "playing" and TD.castle_dist(TD.CASTLE, p.global_position.x, p.global_position.z) <= 0.0,
		"at %s state=%s" % [p.global_position.snapped(Vector3.ONE * 0.1), g.state])


func _walk(secs: float) -> float:
	var p := g.player
	var a := p.global_position
	p.yaw = 0.0
	Input.action_press("fwd")
	await _secs(secs)
	Input.action_release("fwd")
	var b := p.global_position
	await _frames(15)
	return Vector2(b.x - a.x, b.z - a.z).length()


func _take_carry_speed() -> void:
	await _new_match(false)
	var p := g.player
	var red: CtfFlag = c.flags[1]
	# walk speed before (castle yard, straight toward the keep: open paving)
	_put(p, _ground(Vector3(4, 8, -38)))
	var d0 := await _walk(2.5)
	_put(p, _beside(red))
	await _frames(4)
	check("take the enemy flag", red.state == "carried" and red.carrier == p and p.ctf_carry and c.diag.taken == 1, "state=%s" % red.state)
	check("flag on the carrier's back", red.global_position.distance_to(p.global_position) < 2.0, "%.2f m" % red.global_position.distance_to(p.global_position))
	check("speed_mul 0.9", absf(p.speed_mul() - 0.9) < 0.001, "%.3f" % p.speed_mul())
	_put(p, _ground(Vector3(4, 8, -38)))
	var d1 := await _walk(2.5)
	check("carrier walks 10% slower", d0 > 5.0 and absf(d1 / d0 - 0.9) < 0.04, "%.2f m vs %.2f m (%.3f)" % [d1, d0, d1 / maxf(d0, 0.01)])
	check("HUD line", c.hud.top_bb().contains("carried by"), "")
	# the HUD lies on the screen: the top panel inside it, the big message around the middle
	var vr := root.get_visible_rect()
	var tp: Rect2 = (c.hud.top.get_parent() as Control).get_global_rect()
	var tt: Rect2 = c.hud.sub.get_global_rect()
	check("HUD on screen", vr.encloses(tp) and absf(tp.get_center().x - vr.get_center().x) < 2.0 and absf(tt.get_center().x - vr.get_center().x) < 2.0 and tt.position.y > 0.0,
		"screen %s top %s message %s" % [vr, tp, tt])


func _blink() -> void:
	var p := g.player
	var red: CtfFlag = c.flags[1]
	if red.carrier != p:
		_put(p, _beside(red))
		await _frames(4)
	_put(p, _ground(Vector3(4, 8, -38)))
	await _frames(3)
	var sp: Dictionary = g.presets["blinkAway"].duplicate(true)
	sp.effects[0].direction = "forward"   # (the preset blinks in a random direction)
	p.yaw = 0.0
	p.mana = p.max_mana
	p.cooldowns.clear()
	var at := p.global_position
	var mana := p.mana
	var ok := g.cast_spell(sp)
	await _frames(10)
	check("blink fizzles from the book", not ok and p.global_position.distance_to(at) < 0.5 and absf(p.mana - mana) < 0.01 and c.diag.fizzles >= 1,
		"cast=%s moved %.2f m mana %.0f->%.0f" % [ok, p.global_position.distance_to(at), mana, p.mana])
	# the engine itself (a joined player's or a bot's cast goes this way)
	g.spells.cast(p, sp)
	await _frames(10)
	check("blink fizzles in the engine", p.global_position.distance_to(at) < 0.5 and red.carrier == p, "moved %.2f m" % p.global_position.distance_to(at))
	# without the flag the same spell blinks
	red.send_home()
	await _frames(2)
	at = p.global_position
	p.yaw = 0.0
	g.spells.cast(p, sp)
	await _frames(10)
	check("blink works without the flag", p.global_position.distance_to(at) > 2.0, "moved %.2f m" % p.global_position.distance_to(at))


func _capture_rules() -> void:
	await _new_match(false)
	var p := g.player
	var blue: CtfFlag = c.flags[0]
	var red: CtfFlag = c.flags[1]
	_put(p, _beside(red))
	await _frames(4)
	# our own flag is away: no capture at our stand
	blue.drop(_ground(Vector3(30, 5, 0)))
	c.mark_changed()
	_put(p, _stand_ground(0))
	await _frames(10)
	check("no capture while our flag is away", c.score[0] == 0 and red.carrier == p, "score=%s red=%s" % [c.score, red.state])
	blue.send_home()
	await _frames(6)
	check("capture with our flag home", c.score[0] == 1 and red.state == "home" and not p.ctf_carry and c.diag.captures == 1, "score=%s red=%s" % [c.score, red.state])


func _drop_and_return() -> void:
	var p := g.player
	var red: CtfFlag = c.flags[1]
	var blue: CtfFlag = c.flags[0]
	_put(p, _beside(red))
	await _frames(4)
	# walk out of the yard a little, then fall
	var spot := _ground(Vector3(10.0, 6.0, -14.0))
	_put(p, spot)
	await _frames(4)
	p.take_damage(9999.0, null)
	await _frames(4)
	check("carrier falls: flag dropped there", red.state == "dropped" and red.global_position.distance_to(Ctf.safe_drop(spot)) < 0.6 and not p.ctf_carry,
		"state=%s at %s (fell at %s)" % [red.state, red.global_position.snapped(Vector3.ONE * 0.1), spot.snapped(Vector3.ONE * 0.1)])
	check("dropped flag on the ground", absf(red.global_position.y - TD.height_at(red.global_position.x, red.global_position.z)) < 0.6, "y=%.2f ground=%.2f" % [red.global_position.y, TD.height_at(red.global_position.x, red.global_position.z)])
	await _secs(Ctf.RESPAWN + 2.5)
	check("player back after the fall", p.alive)
	# the enemy picks theirs up? (offline the red team is the bot: here the player takes it again)
	_put(p, _beside(red))
	await _frames(4)
	check("pick a dropped flag up again", red.state == "carried" and red.carrier == p)
	red.send_home()
	# return by touch: our own flag dropped somewhere, we touch it
	blue.drop(_ground(Vector3(-20, 5, -10)))
	await _frames(2)
	_put(p, _beside(blue))
	await _frames(4)
	check("return our flag by touch", blue.state == "home" and c.diag.returns >= 1, "state=%s" % blue.state)


func _auto_return() -> void:
	var red: CtfFlag = c.flags[1]
	var p := g.player
	_put(p, _ground(Vector3(4, 8, -38)))
	red.drop(_ground(Vector3(40, 5, 30)))
	await _secs(Ctf.RETURN_TIME - 1.5)
	check("dropped flag waits", red.state == "dropped", "%.1f s left" % red.return_t)
	await _secs(2.5)
	check("goes home by itself after 30 s", red.state == "home" and red.global_position.distance_to(Ctf.stand_pos(1)) < 0.01 and c.diag.auto_returns >= 1)


## The grab spell drags a dropped flag a few meters (never into the hand); a flag at home does not move.
func _grab_flag() -> void:
	await _new_match(false)
	var p := g.player
	var red: CtfFlag = c.flags[1]
	check("flag is grabbable", red.is_in_group("grabbable") and not bool(red.grab_rule(p).allowed) and bool(red.grab_rule(null).max_distance <= 6.0))
	var base := _ground(Vector3(6.0, 6.0, -10.0))
	red.drop(_ground(Vector3(6.0, 6.0, -22.0)))
	await _frames(2)
	var p0 := red.global_position
	_aim_at(base, p0 + Vector3(0, 0.6, 0))
	await _frames(3)
	var R = load("res://scripts/spell_rules.gd")
	var sp: Dictionary = R.normalize_spell({"name": "Test grab", "element": "arcane", "effects": [{"type": "grab", "target": "item"}]})
	_cast(sp)
	await _secs(1.5)
	var moved := Vector2(red.global_position.x - p0.x, red.global_position.z - p0.z).length()
	var to_me := Vector2(red.global_position.x - base.x, red.global_position.z - base.z).length()
	check("grab drags a dropped flag", moved > 3.0 and moved <= 6.1 and to_me < 12.0 - 3.0, "moved %.2f m, now %.2f m away" % [moved, to_me])
	check("dragged flag still lies on the ground", red.state == "dropped" and absf(red.global_position.y - TD.height_at(red.global_position.x, red.global_position.z)) < 0.6)
	check("dragged flag not taken by the grab", red.carrier == null and not p.ctf_carry)
	red.send_home()
	await _frames(2)
	var h0 := red.global_position
	_aim_at(_ground(Ctf.stand_pos(1) + Vector3(0, 0, 8)), h0 + Vector3(0, 0.6, 0))
	await _frames(3)
	_cast(sp)
	await _secs(1.5)
	check("a flag at home does not move", red.global_position.distance_to(h0) < 0.05 and red.state == "home")


func _aim_at(from: Vector3, q: Vector3) -> void:
	var p := g.player
	p.global_position = from
	p.velocity = Vector3.ZERO
	var eye := from + Vector3(0, p.height * 0.92, 0)
	var d := q - eye
	p.yaw = atan2(-d.x, -d.z)
	p.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func _cast(sp: Dictionary) -> void:
	var aim: Dictionary = g.player.get_aim()
	var ctx := {caster = g.player, spell = sp, team = g.player.team, depth = 1, root = true,
		pos = aim.origin, dir = aim.dir, point = aim.point, target = aim.target, hit_actor = null}
	g.spells.exec(sp.effects[0], ctx)


## The old wizard speaks on the flag events: you take theirs, they take yours, a capture, the win.
func _narration() -> void:
	await _new_match(false)
	var n: Narrator = g.narrator
	n.enabled = true
	n.volume = 0.9
	var said := func(id: String) -> bool:
		return n.played.has(id) or n._queue.has(id)
	var fresh := func() -> void:
		n.hush()
		n.played.clear()
		n._last_event = -1000.0
		n._last.clear()
	fresh.call()
	var p := g.player
	_put(p, _beside(c.flags[1]))
	await _frames(4)
	check("narrator: you have their flag", said.call("ctf_flag_taken"), str(n.played))
	fresh.call()
	c._event("taken", 0, "Red wizard", -5)   # the message as when a red wizard takes it
	await _frames(2)
	check("narrator: they have your flag", said.call("ctf_our_flag_taken"), str(n.played))
	fresh.call()
	c.flags[0].send_home()
	_put(p, _stand_ground(0))
	await _frames(4)
	check("narrator: a capture", said.call("ctf_capture") and c.score[0] == 1, "%s score=%s" % [n.played, c.score])
	# the winning capture: the victory line, even right after the capture line
	await _cap_once()
	await _cap_once()
	check("narrator: victory (forced past the gap)", said.call("ctf_win") and c.winner == 0, "%s winner=%d" % [n.played, c.winner])
	n.hush()
	n.enabled = false
	await _secs(Ctf.END_WAIT + 1.0)
	c.hud.hide_end()


func _cap_once() -> void:
	var p := g.player
	_put(p, _beside(c.flags[1]))
	await _frames(4)
	_put(p, _stand_ground(0))
	await _frames(4)


func _win_and_clock() -> void:
	await _new_match(false)
	for i in 3:
		await _cap_once()
	check("win at 3", c.score[0] == 3 and c.winner == 0, "score=%s winner=%d" % [c.score, c.winner])
	await _cap_once()
	check("no more captures after the win", c.score[0] == 3)
	await _secs(Ctf.END_WAIT + 1.0)
	check("result panel offline", c.hud.end_panel.visible and g.state == "dead")
	c.hud.hide_end()
	# the clock: a lead wins
	await _new_match(false)
	await _cap_once()
	c.time_left = 0.5
	await _secs(1.5)
	check("time up: the leader wins", c.winner == 0, "winner=%d" % c.winner)
	# a tie: sudden death, then the next capture wins
	await _new_match(false)
	c.time_left = 0.5
	await _secs(1.5)
	check("time up even: sudden death", c.sudden and c.winner < 0)
	await _cap_once()
	check("sudden death: next capture wins", c.winner == 0 and c.score[0] == 1, "winner=%d score=%s" % [c.winner, c.score])


func _safe_drops() -> void:
	await _new_match(false)
	var cases := [
		["river", Vector3(10.0, -1.5, TD.river_z(10.0))],
		["river west", Vector3(-60.0, -1.5, TD.river_z(-60.0))],
		["lake middle", Vector3(TD.LAKE.x, -2.0, TD.LAKE.z)],
		["under the ground", Vector3(30.0, -12.0, 0.0)],
		["high in the air", Vector3(20.0, 45.0, -10.0)],
		["castle wall", Vector3(TD.CASTLE.x - TD.CASTLE.hw, TD.CASTLE.ground + 9.0, TD.CASTLE.z)],
		["Emberhold yard", Vector3(18.0, 4.0, 70.0)],
		["map edge", Vector3(140.0, 3.0, -150.0)],
		["bridge", Vector3(TD.BRIDGE_X, 3.0, TD.bridge_z())],
	]
	var red: CtfFlag = c.flags[1]
	for k in cases:
		var at: Vector3 = k[1]
		var p := red.drop(at)
		var gh := TD.height_at(p.x, p.z)
		var ok := p.y >= gh - 0.01 and gh >= TD.WATER_Y - 0.6 and absf(p.x) < TD.PLAY_HALF and absf(p.z) < TD.PLAY_HALF and p.y < gh + 12.0
		check("safe drop: " + k[0], ok, "-> %s ground %.2f" % [p.snapped(Vector3.ONE * 0.1), gh])
	# in the river it ends on the nearest bank (not far away)
	var rp := Ctf.safe_drop(Vector3(10.0, -1.5, TD.river_z(10.0)))
	check("river drop lands on the bank", Vector2(rp.x - 10.0, rp.z - TD.river_z(10.0)).length() < 12.0, "%.1f m away" % Vector2(rp.x - 10.0, rp.z - TD.river_z(10.0)).length())
	red.send_home()


func _bot_chase() -> void:
	await _new_match(true)
	var p := g.player
	var red: CtfFlag = c.flags[1]
	_put(p, _beside(red))
	await _frames(15)
	var bot := c.bot
	check("bot chases the carrier", red.carrier == p and bot.doing == "chase" and bot.goal.distance_to(p.global_position) < 3.0, "doing=%s" % bot.doing)
	red.send_home()
	_put(p, _ground(Vector3(4, 8, -38)))
	await _frames(15)
	check("bot attacks when nothing happens", bot.doing == "attack", "doing=%s" % bot.doing)


func _bot_scores() -> void:
	await _new_match(true)
	var p := g.player
	# the player stands still in the yard (immortal, so the test does not wait for respawns)
	p.practice_immortal = true
	var t := 0.0
	var max_t := 300.0
	var took := -1.0
	while t < max_t and c.score[1] == 0:
		await _secs(1.0)
		t += 1.0
		if took < 0.0 and c.flags[0].state == "carried":
			took = t
		if OS.get_environment("CTF_TRACE") != "":
			var bb: Enemy = c.bot.body
			if bb and is_instance_valid(bb):
				var r = bb.route
				print("  tr t=%3.0f %s pos=%s v=%.1f goal=%s st=%s pts=%d i=%d partial=%s stuck=%.1f steer=%.1f det=%d dodge=%.2f panic=%s tgt=%s" % [t, c.bot.doing, bb.global_position.snapped(Vector3.ONE * 0.1), Vector2(bb.velocity.x, bb.velocity.z).length(), bb.ctf_goal.snapped(Vector3.ONE * 0.1), bb.statuses.keys(), r.pts.size() if r else -1, r.i if r else -1, r.partial if r else false, r.stuck if r else 0.0, (r.steer_until - g.time) if r else 0.0, r.detour.size() if r else 0, bb.dodge_t, bb._panic, bb.target.name if bb.target else "-"])
		if int(t) % 10 == 0:
			var b: Enemy = c.bot.body
			print("  bot t=%3.0f doing=%s at %s" % [t, c.bot.doing, b.global_position.snapped(Vector3.ONE * 0.1) if b and is_instance_valid(b) else Vector3.ZERO])
	p.practice_immortal = false
	check("bot takes the flag", took > 0.0, "after %.0f s" % took)
	check("bot scores when the player stands still", c.score[1] >= 1, "score=%s after %.0f s" % [c.score, t])


var _pp_path := PackedVector3Array()
var _pp_i := 0
var _pp_t := 0.0
var _pp_dest := Vector3.INF
var _pp_last := Vector3.ZERO
var _pp_stuck := 0.0


## A scripted player: walks the navigation paths with the real controls (yaw + the forward key),
## takes the red flag, brings it home, sends its own flag home, and shoots the bot (Telum Ignis) when
## the bot carries its flag or stands in the way.
func _pp_walk(dest: Vector3, dt: float) -> void:
	var p := g.player
	_pp_t -= dt
	if _pp_t <= 0.0 or _pp_dest.distance_to(dest) > 2.0 or _pp_i >= _pp_path.size():
		_pp_t = 0.5
		_pp_dest = dest
		_pp_path = g.nav.path(g.nav.valley_map, p.global_position, dest, true)
		_pp_i = 1
	while _pp_i < _pp_path.size() and Vector2(_pp_path[_pp_i].x - p.global_position.x, _pp_path[_pp_i].z - p.global_position.z).length() < 0.8:
		_pp_i += 1
	var to := dest - p.global_position
	if _pp_i < _pp_path.size():
		to = _pp_path[_pp_i] - p.global_position
	to.y = 0.0
	if to.length() < 0.3:
		Input.action_release("fwd")
		return
	p.yaw = atan2(-to.x, -to.z)
	Input.action_press("fwd")
	var moved := Vector2(p.global_position.x - _pp_last.x, p.global_position.z - _pp_last.z).length()
	_pp_last = p.global_position
	_pp_stuck = _pp_stuck + dt if moved < 1.0 * dt else 0.0
	if _pp_stuck > 0.5:
		Input.action_press("jump")
		_pp_stuck = 0.0
	else:
		Input.action_release("jump")


func _pp_shoot(b: Actor) -> void:
	var p := g.player
	var to := b.center() - p.camera.global_position
	if to.length() > 28.0 or not g.spells.ray(p.camera.global_position, b.center()).is_empty() and (g.spells.ray(p.camera.global_position, b.center()).get("collider") != b):
		return
	p.yaw = atan2(-to.x, -to.z)
	p.pitch = atan2(to.y, Vector2(to.x, to.z).length())
	if p.cooldowns.get(g.presets["emberBolt"].name, 0.0) <= 0.0 and p.mana >= 15.0:
		g.cast_spell(g.presets["emberBolt"])


func _player_plays() -> void:
	await _new_match(true)
	var p := g.player
	var dt := 1.0 / Engine.physics_ticks_per_second
	var t := 0.0
	var max_t := 600.0
	var deaths := 0
	var was_alive := true
	while t < max_t and c.winner < 0:
		await physics_frame
		t += dt
		if not p.alive:
			if was_alive:
				deaths += 1
			was_alive = false
			Input.action_release("fwd")
			continue
		was_alive = true
		var blue: CtfFlag = c.flags[0]
		var red: CtfFlag = c.flags[1]
		var b: Enemy = c.bot.body if c.bot and is_instance_valid(c.bot.body) and c.bot.body.alive else null
		var dest: Vector3
		if red.carrier == p:
			if blue.state == "dropped":
				dest = blue.flag_pos()
			elif blue.state == "carried" and b:
				dest = b.global_position
			else:
				dest = _stand_ground(0) - Vector3(1.6, 0, 0)
		elif blue.state == "carried" and b:
			dest = b.global_position
		elif blue.state == "dropped":
			dest = blue.flag_pos()
		elif red.state == "dropped":
			dest = red.flag_pos()
		else:
			dest = Ctf.stand_pos(1) - Vector3(0, 1.34, 0)
		dest.y = g.spells.ground_at(dest.x, dest.z, dest.y + 2.0)
		_pp_walk(dest, dt)
		if b and (blue.carrier == b or p.global_position.distance_to(b.global_position) < 14.0):
			_pp_shoot(b)
		if int(t / dt) % int(30.0 / dt) == 0:
			print("  play t=%3.0f score=%s blue=%s red=%s at %s deaths=%d" % [t, c.score, blue.state, red.state, p.global_position.snapped(Vector3.ONE * 0.1), deaths])
	Input.action_release("fwd")
	Input.action_release("jump")
	check("a player who plays beats the bot", c.winner == 0, "winner=%d score=%s after %.0f s, %d deaths, bot fell %d times" % [c.winner, c.score, t, deaths, c.bot.deaths])
