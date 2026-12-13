class_name Ctf
extends Node
## Capture the flag (mode "ctf"). Blue holds Castle Greywatch (TD.CASTLE), Red holds Castle Emberhold
## (TD.CASTLE2) across the vale. 1v1 by default; teams of up to 4 (the lobby splits players evenly).
## Offline: "Capture the flag vs a bot" (one enemy wizard, ctf_bot.gd).
##
## Rules (the host decides everything; offline this computer is the host):
##   - Each team spawns in its own castle yard (SPAWN_LOCAL) and rises there again after a death.
##   - Touch the enemy flag (on its stand or on the ground): you carry it (CtfFlag on your back, a light
##     trail). A carrier is CARRY_SPEED times as fast and cannot blink (the spell fizzles: no_blink).
##   - Bring it to your own stand while your own flag is home: a capture. WIN_CAPS captures win; after
##     MATCH_TIME the team with more captures wins, else sudden death (the next capture wins).
##   - A carrier who falls drops the flag where they fell (safe_drop: on the ground, never under it,
##     out of deep water to the nearest bank). Its team touching a dropped flag sends it home at once;
##     a dropped flag goes home by itself after RETURN_TIME.
##
## Network: this node is a child of MP named "Ctf" (the same path on every computer). The host sends
## the whole state (cstate: score, clock, both flags) when it changes, every STATE_EVERY s, and to a
## player who joins a running match; events (taken, dropped, returned, captured, won) go out as cevent
## for the messages and sounds. Touches are found on the host from its own copy of the players'
## positions. A client may also claim a touch (ctouch) for a quicker answer: the host checks it against
## its copy (with a small allowance for the lag) and refuses one from too far.
##
## For other code (a later "grab" spell): flags[team] is a CtfFlag with pick_up(actor), drop(at),
## send_home() and state; call them on the host (offline: anywhere), then mark_changed().

const TEAM_IDS := [21, 22]       # Actor.team of each side: 0 blue, 1 red
const NAMES := ["Blue", "Red"]
const COLORS := [Color(0.22, 0.48, 1.0), Color(1.0, 0.25, 0.16)]
const BB := ["#7fb2ff", "#ff7a62"]
const WIN_CAPS := 3
const MATCH_TIME := 900.0
const RESPAWN := 4.0             # offline (MP.RESPAWN in network games, also 4 s)
const RETURN_TIME := 30.0
const TOUCH_R := 1.8             # m, flat distance from the flag's foot
const TOUCH_DY := 2.8
const CAPTURE_R := 2.6           # m from your own stand
const CLAIM_SLACK := 1.2         # a client's claim: this much more, plus its lag at its speed (at most +2 m)
const CARRY_SPEED := 0.9
const STATE_EVERY := 2.0
const END_WAIT := 8.0
const STATES := ["home", "carried", "dropped"]
## Spots in the castle yard, in CASTLE's own layout space (TD.castle_xf turns them into each castle).
## The flag stand is built by structures.gd (Structures.flag_stands); these are the spawns.
const SPAWN_LOCAL := [Vector3(-3, 7, -41), Vector3(3, 7, -41), Vector3(-2, 7, -37.5), Vector3(2, 7, -37.5),
	Vector3(-4.5, 7, -44.5), Vector3(4.5, 7, -44.5), Vector3(0, 7, -38.5), Vector3(-6, 7, -38.5)]

var on := false
var flags: Array = []            # [CtfFlag blue, CtfFlag red]
var score := [0, 0]
var time_left := MATCH_TIME
var sudden := false
var winner := -1
var bot: CtfBot = null           # offline
var hud: CtfHud
var assign := {}                 # host: peer id -> team (0, 1)
var diag := {}                   # numbers for the tests
var _root: Node3D
var _state_t := 0.0
var _dirty := false
var _end_t := 0.0
var _respawn_t := -1.0           # offline: the player's way back
var _spawn_i := [0, 0]
var _claim_t := [0.0, 0.0]
var _last := {}                  # flag team -> the carrier's last position (a carrier who vanished)


func g() -> Game:
	return Game.I


func mp() -> MP:
	return Game.I.mp


## Offline, or the host of a network game: this computer applies the rules.
func authority() -> bool:
	return not mp().active or mp().is_host


static func team_of(a: Actor) -> int:
	if a == null or not is_instance_valid(a):
		return -1
	return TEAM_IDS.find(a.team)


## The local player's team (0, 1), -1 when not playing (a dedicated host).
func my_team() -> int:
	return team_of(g().player)


static func stand_pos(t: int) -> Vector3:
	var st: Array = Game.I.structures.flag_stands if Game.I and Game.I.structures else []
	if t < st.size():
		return st[t]
	return TD.castle_xf(TD.castles()[t]) * Vector3(TD.CASTLE.x, TD.CASTLE.ground + 1.34, TD.CASTLE.z + 7.0)


static func spawn_pos(t: int, i: int) -> Vector3:
	var p: Vector3 = TD.castle_xf(TD.castles()[t]) * (SPAWN_LOCAL[i % SPAWN_LOCAL.size()] as Vector3)
	p.y = TD.castles()[t].ground + 0.1
	return p


## The yaw a wizard spawned at a castle looks along (toward its gate).
static func spawn_yaw(t: int) -> float:
	return float(TD.castles()[t].get("yaw", 0.0)) + PI


func next_spawn(t: int) -> Vector3:
	_spawn_i[t] = (_spawn_i[t] + 1) % SPAWN_LOCAL.size()
	return spawn_pos(t, _spawn_i[t])


## A safe spot for a dropped flag near p: on the ground (not under the terrain, not in a wall), out of
## deep water (the nearest bank), inside the play area.
static func safe_drop(p: Vector3) -> Vector3:
	var lim := TD.PLAY_HALF - 2.0
	var x := clampf(p.x, -lim, lim)
	var z := clampf(p.z, -lim, lim)
	if TD.height_at(x, z) < TD.WATER_Y - 0.6:
		var best := Vector2.INF
		for ring in range(1, 41):
			var r := ring * 1.0
			var n := 12 + ring * 2
			for k in n:
				var a := float(k) / n * TAU
				var q := Vector2(x + cos(a) * r, z + sin(a) * r)
				if absf(q.x) > lim or absf(q.y) > lim:
					continue
				var h := TD.height_at(q.x, q.y)
				if h > TD.WATER_Y + 0.25 and TD.slope_at(q.x, q.y) < 0.35:
					if best == Vector2.INF or q.distance_to(Vector2(x, z)) < best.distance_to(Vector2(x, z)):
						best = q
			if best != Vector2.INF:
				break
		if best != Vector2.INF:
			x = best.x
			z = best.y
	var th := TD.height_at(x, z)
	var y := th
	if Game.I and Game.I.spells:
		# on a floor under the spot (a wall walk, the bridge); never under the terrain
		y = maxf(th, Game.I.spells.ground_at(x, z, maxf(p.y, th) + 1.2))
		if y > p.y + 1.5:
			y = th   # that was a roof over a lower spot
	return Vector3(x, maxf(y, th), z)


# ---------------------------------------------------------------- teams (network)
## MP.team_for in a CTF game: the host keeps an even split; a client reads the roster.
func team_for_peer(peer: int) -> int:
	if mp().active and not mp().is_host:
		var r: Dictionary = mp().info.get(peer, {})
		var tv := int(r.get("team", 0))
		return tv if TEAM_IDS.has(tv) else TEAM_IDS[0]
	if not assign.has(peer):
		var n := [0, 0]
		for k in assign:
			if mp().info.has(k):
				n[assign[k]] += 1
		assign[peer] = 0 if n[0] <= n[1] else 1
	return TEAM_IDS[assign[peer]]


## Host, at the start of a match: split the players evenly (1v1: the host blue, the guest red).
func rebalance() -> void:
	assign.clear()
	var ids: Array = mp().info.keys()
	ids.sort()
	for i in ids.size():
		assign[ids[i]] = i % 2


func spawn_for_peer(peer: int) -> Vector3:
	return next_spawn(maxi(0, TEAM_IDS.find(mp().team_for(peer))))


# ---------------------------------------------------------------- match
## Game.start("ctf"): the flags on their stands, the score at 0, everybody in their castle.
func begin() -> void:
	end()
	on = true
	score = [0, 0]
	time_left = MATCH_TIME
	sudden = false
	winner = -1
	diag = {captures = 0, taken = 0, drops = 0, returns = 0, auto_returns = 0, refused = 0, claims = 0, fizzles = 0}
	_end_t = 0.0
	_respawn_t = -1.0
	_last.clear()
	_root = Node3D.new()
	_root.name = "CTF"
	g().main.add_child(_root)
	flags.clear()
	for t in 2:
		var f := CtfFlag.new()
		var yaw := float(TD.castles()[t].get("yaw", 0.0))
		_root.add_child(f)
		f.setup(t, COLORS[t], stand_pos(t), yaw)
		_root.add_child(f.make_stand())
		flags.append(f)
	var mt := 0
	if mp().active:
		mt = maxi(0, TEAM_IDS.find(mp().team_for(mp().my_id())))
	var p := g().player
	p.team = TEAM_IDS[mt]
	p.ctf_carry = false
	p.global_position = spawn_pos(mt, 0)
	p.yaw = spawn_yaw(mt)
	for f in flags:
		f.hide_beam_for = p
	if not mp().active:
		bot = CtfBot.new()
		bot.name = "CtfBot"
		add_child(bot)
		bot.setup(self, 1)
	if hud == null:
		hud = CtfHud.new()
		hud.name = "CtfHud"
		g().ui.screens.hud.add_child(hud)
		hud.setup(self)
	hud.visible = true
	hud.big("[color=%s]Capture the flag[/color]" % BB[mt], "Bring the %s flag home to your stand. %d captures win." % [NAMES[1 - mt].to_lower(), WIN_CAPS], 4.0)
	_dirty = true


## Leaves the mode (another mode, the menu, the lobby).
func end() -> void:
	on = false
	if is_instance_valid(bot):
		bot.queue_free()
	bot = null
	for f in flags:
		if is_instance_valid(f) and f.carrier != null and is_instance_valid(f.carrier):
			f.carrier.ctf_carry = false
	flags.clear()
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	if g() and g().player:
		g().player.ctf_carry = false
	if hud:
		hud.visible = false
		hud.hide_end()


## Called by Game._physics_process in mode "ctf".
func tick(dt: float) -> void:
	if not on or flags.size() < 2:
		return
	_claim_t[0] -= dt
	_claim_t[1] -= dt
	if authority():
		_rules(dt)
		if is_instance_valid(bot):
			bot.tick(dt)
		if not mp().active:
			_offline_respawn(dt)
		if mp().active:
			_state_t -= dt
			if _dirty or _state_t <= 0.0:
				_state_t = STATE_EVERY
				_dirty = false
				_send_state(0)
	else:
		if winner < 0:
			time_left = maxf(0.0, time_left - dt)
		_client_claims()
	_tint_players()
	if winner >= 0:
		_end_t += dt
		if _end_t >= END_WAIT and _end_t - dt < END_WAIT:
			_finish()


func mark_changed() -> void:
	_dirty = true


# ---------------------------------------------------------------- rules (host)
func _players() -> Array:
	var out := []
	for a in g().actors:
		if not is_instance_valid(a) or team_of(a) < 0:
			continue
		if a == g().player or a is RemotePlayer or (a is Enemy and a.has_meta("ctf_bot")):
			out.append(a)
	return out


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func touching(a: Actor, p: Vector3, slack := 0.0) -> bool:
	var ap := a.global_position
	return _flat(ap, p) <= TOUCH_R + slack and absf(ap.y + a.height * 0.5 - p.y - 0.8) <= TOUCH_DY + slack


func at_stand(a: Actor, t: int, slack := 0.0) -> bool:
	var s := stand_pos(t)
	return _flat(a.global_position, s) <= CAPTURE_R + slack and absf(a.global_position.y - (s.y - 1.34)) <= 3.0 + slack


func _rules(dt: float) -> void:
	# carriers who fell or left drop the flag
	for f: CtfFlag in flags:
		if f.state != "carried":
			continue
		var c := f.carrier
		if c != null and is_instance_valid(c) and c.alive and team_of(c) == 1 - f.team:
			_last[f.team] = c.global_position
			continue
		var at: Vector3 = _last.get(f.team, f.global_position)
		if c != null and is_instance_valid(c):
			at = c.global_position
		var who := name_of(c)
		var key := _key(c)
		f.drop(at)
		diag.drops += 1
		_event("dropped", f.team, who, key)
	if winner >= 0:
		return
	for f: CtfFlag in flags:
		if f.state == "dropped" and f.return_t <= 0.0:
			f.send_home()
			diag.auto_returns += 1
			_event("auto", f.team, "", 0)
	for a in _players():
		if a.alive:
			try_touch(a, 0.0)
	time_left = maxf(0.0, time_left - dt)
	if time_left <= 0.0 and not sudden and winner < 0:
		if score[0] != score[1]:
			_win(0 if score[0] > score[1] else 1)
		else:
			sudden = true
			_event("sudden", -1, "", 0)


## Host: what actor `a` touches now (slack: extra reach for a client's claim). Returns the action done
## ("take", "return", "capture") or "".
func try_touch(a: Actor, slack: float, only_flag := -1) -> String:
	var t := team_of(a)
	if t < 0 or not a.alive or winner >= 0:
		return ""
	var own: CtfFlag = flags[t]
	var foe: CtfFlag = flags[1 - t]
	if (only_flag < 0 or only_flag == foe.team) and foe.state != "carried" and touching(a, foe.flag_pos(), slack):
		take(a, foe)
		return "take"
	if (only_flag < 0 or only_flag == own.team) and own.state == "dropped" and touching(a, own.flag_pos(), slack):
		own.send_home()
		diag.returns += 1
		_event("returned", own.team, name_of(a), _key(a))
		return "return"
	if (only_flag < 0 or only_flag == own.team) and foe.carrier == a and own.state == "home" and at_stand(a, t, slack):
		capture(a)
		return "capture"
	return ""


func take(a: Actor, f: CtfFlag) -> void:
	f.pick_up(a)
	_last[f.team] = a.global_position
	diag.taken += 1
	_event("taken", f.team, name_of(a), _key(a))


func capture(a: Actor) -> void:
	var t := team_of(a)
	var foe: CtfFlag = flags[1 - t]
	foe.send_home()
	score[t] += 1
	diag.captures += 1
	_event("captured", foe.team, name_of(a), _key(a))
	if score[t] >= WIN_CAPS or sudden:
		_win(t)


func _win(t: int) -> void:
	winner = t
	_end_t = 0.0
	_event("won", t, "", 0)


func _finish() -> void:
	if mp().active:
		if mp().is_host:
			mp().back_to_lobby()
		return
	# offline: the result panel (play again / main menu)
	g().state = "dead"
	g().ptt_up()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	hud.show_end(winner == my_team(), "%s %d : %d %s" % [NAMES[0], score[0], score[1], NAMES[1]])


func _offline_respawn(dt: float) -> void:
	var p := g().player
	if p.alive or g().state != "dead" or winner >= 0:
		_respawn_t = -1.0
		return
	if _respawn_t < 0.0:
		_respawn_t = RESPAWN
		hud.big("", "You rise again in your castle in %d seconds." % int(RESPAWN), RESPAWN)
	_respawn_t -= dt
	if _respawn_t <= 0.0:
		_respawn_t = -1.0
		var t := maxi(0, my_team())
		g().respawn_local(next_spawn(t))
		p.team = TEAM_IDS[t]
		p.yaw = spawn_yaw(t)


func name_of(a: Actor) -> String:
	if a == null or not is_instance_valid(a):
		return "A wizard"
	if a == g().player:
		return mp().my_name if mp().active else "You"
	var dn = a.get("display_name")
	return String(dn) if dn != null else "A wizard"


func _key(a: Actor) -> int:
	if a == g().player:
		return mp().my_id()
	return mp()._actor_key(a)


# ---------------------------------------------------------------- events, messages, sounds
func _event(kind: String, t: int, who: String, key: int) -> void:
	_dirty = true
	if mp().active and mp().is_host:
		_send_state(0)   # the state first, so the message and the flags agree
		for id in mp().info:
			if id != 1:
				cevent.rpc_id(id, kind, t, who, key)
	_show(kind, t, who, key)


func _show(kind: String, t: int, who: String, key: int) -> void:
	if hud == null:
		return
	var mine := my_team()
	var me := key != 0 and key == mp().my_id()
	var tn := "[color=%s]%s[/color]" % [BB[t], NAMES[t]] if t >= 0 else ""
	var wn := "[b]%s[/b]" % who
	var au: GameAudio = g().audio
	match kind:
		"taken":
			if me:
				hud.big("You have the %s flag!" % tn, "Bring it to your stand. No blinking while you carry it.", 3.0)
				au.sfx("pickup", Vector3.ZERO, 0.9)
				g().narrate("ctf_flag_taken")
			elif t == mine:
				hud.big("[color=%s]%s took your flag![/color]" % [BB[t], who], "Stop the carrier before they reach their stand.", 3.0)
				au.sfx("horn", Vector3.ZERO, 0.8)
				g().narrate("ctf_our_flag_taken")
			else:
				hud.big("%s took the %s flag!" % [wn, tn], "", 2.5)
				au.sfx("pickup", Vector3.ZERO, 0.7)
			g().ui.feed("⚑ %s took the %s flag" % [wn, tn])
		"dropped":
			if t == mine:
				hud.big("Your flag is down!", "Touch it to send it home (or it goes home in %d s)." % int(RETURN_TIME), 3.0)
			else:
				hud.big("The %s flag is down" % tn, "Pick it up again before it goes home!", 2.5)
			au.sfx("metal", Vector3.ZERO, 0.6)
			g().ui.feed("⚑ %s dropped the %s flag" % [wn, tn])
		"returned":
			hud.big("%s returned the %s flag" % ["You" if me else wn, tn], "", 2.2)
			au.sfx("gong", Vector3.ZERO, 0.6)
			g().ui.feed("⚑ %s returned the %s flag" % [wn, tn])
		"auto":
			hud.big("The %s flag went home" % tn, "", 2.2)
			au.sfx("gong", Vector3.ZERO, 0.5)
			g().ui.feed("⚑ The %s flag went home" % tn)
		"captured":
			var ct := 1 - t
			hud.big("[color=%s]%s team scores![/color]" % [BB[ct], NAMES[ct]], "%s captured the %s flag  ·  %d : %d" % [who, NAMES[t].to_lower(), score[0], score[1]], 3.5)
			au.sfx("fanfare", Vector3.ZERO, 0.8 if ct == mine else 0.5)
			if ct == mine and score[ct] < WIN_CAPS and not sudden:   # the winning capture gets the victory line
				g().narrate("ctf_capture")
			g().ui.feed("⚑ [b]%s[/b] captured the %s flag" % [who, tn])
		"sudden":
			hud.big("Sudden death!", "The scores are even. The next capture wins.", 4.0)
			au.sfx("gong", Vector3.ZERO, 0.8)
		"won":
			hud.big("[color=%s]%s team wins![/color]" % [BB[t], NAMES[t]], "%d : %d" % [score[0], score[1]], END_WAIT)
			au.sfx("fanfare", Vector3.ZERO, 1.0)
			if mine >= 0:
				g().narrate("ctf_win" if t == mine else "ctf_lose", true)
			g().ui.feed("⚑ [b]%s team wins[/b] %d : %d" % [NAMES[t], score[0], score[1]])


## A carrier's blink spell fizzles (Spells.blink and Game.cast_spell call this). True = no blink.
func no_blink(a: Actor) -> bool:
	if not on or a == null or not is_instance_valid(a) or not a.ctf_carry:
		return false
	diag.fizzles += 1
	g().vfx.burst(a.center(), 18, COLORS[maxi(0, team_of(a))], Color.WHITE, 2.0, 0.3, 0.5)
	g().audio.play("fizzle", a.center())
	if a == g().player and hud:
		hud.big("", "[color=#ffb080]The flag holds you down: blink fizzles.[/color]", 2.0)
	return true


static func has_blink(spell: Dictionary) -> bool:
	for e in spell.get("effects", []):
		if e is Dictionary and String(e.get("type", "")) == "blink":
			return true
	return false


## Team colors on the name plates of joined players.
func _tint_players() -> void:
	for rp in mp().peers.values():
		if is_instance_valid(rp) and rp.plate:
			var t := team_of(rp)
			if t >= 0:
				rp.plate.modulate = COLORS[t].lerp(Color.WHITE, 0.45)


# ---------------------------------------------------------------- network
func _pack() -> Array:
	var fl := []
	for f: CtfFlag in flags:
		fl.append([STATES.find(f.state), _key(f.carrier) if f.state == "carried" else 0, f.global_position, f.return_t])
	return [score[0], score[1], time_left, sudden, winner, fl[0], fl[1]]


## Host: the whole state to one player (0 = everybody).
func send_state(to: int) -> void:
	_send_state(to)


func _send_state(to: int) -> void:
	if not (mp().active and mp().is_host) or flags.size() < 2:
		return
	var st := _pack()
	for id in mp().info:
		if id != 1 and (to == 0 or id == to):
			cstate.rpc_id(id, st)


@rpc("authority", "call_remote", "reliable")
func cstate(st: Array) -> void:
	if not on or flags.size() < 2 or mp().is_host:
		return
	if st.size() != 7 or not (st[5] is Array) or not (st[6] is Array):
		return
	score = [int(st[0]), int(st[1])]
	time_left = float(st[2])
	sudden = bool(st[3])
	var w := int(st[4])
	if w >= 0 and winner < 0:
		_end_t = 0.0
	winner = w
	for i in 2:
		var row: Array = st[5 + i]
		if row.size() != 4 or not (row[2] is Vector3):
			continue
		var f: CtfFlag = flags[i]
		var s: String = STATES[clampi(int(row[0]), 0, 2)]
		match s:
			"home":
				if f.state != "home":
					f.send_home()
			"carried":
				var c := mp()._actor_of_key(int(row[1]))
				if c != null and f.carrier != c:
					f.pick_up(c)
			"dropped":
				f.set_dropped(row[2], float(row[3]))
	diag.states = int(diag.get("states", 0)) + 1


@rpc("authority", "call_remote", "reliable")
func cevent(kind: String, t: int, who: String, key: int) -> void:
	if not on or mp().is_host:
		return
	if not kind in ["taken", "dropped", "returned", "auto", "captured", "sudden", "won"] or t < -1 or t > 1:
		return
	_show(kind, t, who.left(24), key)
	diag["ev_" + kind] = int(diag.get("ev_" + kind, 0)) + 1


## Client: I see myself touching a flag (or my stand with the enemy flag): ask the host.
func _client_claims() -> void:
	var p := g().player
	var t := team_of(p)
	if t < 0 or not p.alive or winner >= 0:
		return
	var own: CtfFlag = flags[t]
	var foe: CtfFlag = flags[1 - t]
	if foe.state != "carried" and touching(p, foe.flag_pos()) and _claim_t[1 - t] <= 0.0:
		claim(1 - t)
	elif ((own.state == "dropped" and touching(p, own.flag_pos())) or (foe.carrier == p and own.state == "home" and at_stand(p, t))) and _claim_t[t] <= 0.0:
		claim(t)


## Client: claim a touch of flag `flag_team` (its stand for a capture). Public for the network test.
func claim(flag_team: int) -> void:
	_claim_t[clampi(flag_team, 0, 1)] = 0.5
	diag.claims += 1
	ctouch.rpc_id(1, flag_team)


@rpc("any_peer", "call_remote", "reliable")
func ctouch(flag_team: int) -> void:
	var m := mp()
	var id := multiplayer.get_remote_sender_id()
	if not on or not m.is_host or m.phase != "game" or not m.peers.has(id) or not m._allow(id, "ctf"):
		return
	if flag_team < 0 or flag_team > 1:
		return
	var rp: RemotePlayer = m.peers[id]
	if not is_instance_valid(rp) or not rp.alive:
		return
	# the host's copy is drawn a little in the past: allow the way the player went since then
	var lag := m._peer_rtt(id) * 0.5 + rp.track.delay
	var slack := CLAIM_SLACK + clampf(Vector2(rp.velocity.x, rp.velocity.z).length() * lag, 0.0, 2.0)
	var done := try_touch(rp, slack, flag_team)
	if done == "":
		diag.refused += 1
		var f: CtfFlag = flags[flag_team]
		print("ctf: %s's touch of the %s flag refused (%.1f m away on the host)" % [rp.display_name, NAMES[flag_team].to_lower(), _flat(rp.global_position, f.flag_pos())])
	else:
		diag["claimed_" + done] = int(diag.get("claimed_" + done, 0)) + 1
