class_name MP
extends Node
## Network play with ENet. One player hosts; the others join by address.
##   coop      the waves of the battle, all players on one side
##   pvp       an arena: every wizard for themselves, no enemies
##   practice  the castle yard with dummies, nobody dies
## The host owns the truth: enemies, health, shields, statuses, deaths and respawns.
## Each player moves their own wizard and sends its state 20 times a second.
## Spells: the caster sends the full spell (it was forged by their own Claude) and every
## computer plays it; only the host applies damage. So a joined player sees and fights
## spells that nobody else has ever spoken.

const PORT := 7777
const SEND_RATE := 1.0 / 20.0
const RESPAWN := 4.0

var active := false
var is_host := false
var mode := "coop"
var my_name := "Wizard"
var peers := {}          # peer id -> RemotePlayer
var names := {}          # peer id -> name (host: everyone, including itself)
var enemies := {}        # net id -> Enemy
var scores := {}         # peer id -> kills (pvp)
var _next_id := 1
var _send_t := 0.0
var _snap_t := 0.0
var _respawns: Array = [] # host: {peer, t}
var _windup_seen := {}


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_failed)
	multiplayer.server_disconnected.connect(_on_server_gone)


func g() -> Game:
	return Game.I


## true when this computer only shows the enemies (a client in a network game).
func puppet() -> bool:
	return active and not is_host


func team_for(peer: int) -> int:
	return 100 + peer if mode == "pvp" else 0


func my_id() -> int:
	return multiplayer.get_unique_id() if active else 1


# ---------------------------------------------------------------- start and stop
func host(m: String, pname: String, port := PORT) -> String:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 8)
	if err != OK:
		return "Cannot open port %d (error %d)." % [port, err]
	multiplayer.multiplayer_peer = peer
	active = true
	is_host = true
	mode = m
	my_name = pname
	names = {1: pname}
	scores = {1: 0}
	g().start({"coop": "battle", "pvp": "pvp", "practice": "practice"}[m])
	g().player.team = team_for(1)
	g().ui.feed("Hosting a [b]%s[/b] game on port %d. Friends join with your address." % [_mode_name(m), port])
	return ""


func join(address: String, pname: String, port := PORT) -> String:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return "Cannot connect to %s:%d (error %d)." % [address, port, err]
	multiplayer.multiplayer_peer = peer
	active = true
	is_host = false
	my_name = pname
	g().ui.set_status("Connecting to %s:%d ..." % [address, port])
	return ""


func leave() -> void:
	if multiplayer.multiplayer_peer and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	for p in peers.values():
		if is_instance_valid(p):
			g().actors.erase(p)
			p.queue_free()
	peers.clear()
	enemies.clear()
	names.clear()
	_respawns.clear()
	_windup_seen.clear()
	active = false
	is_host = false


static func _mode_name(m: String) -> String:
	return {"coop": "co-op battle", "pvp": "PvP arena", "practice": "practice"}.get(m, m)


func _on_peer_connected(_id: int) -> void:
	pass # the client introduces itself with hello()


func _on_peer_disconnected(id: int) -> void:
	if peers.has(id):
		var rp: RemotePlayer = peers[id]
		g().ui.feed("[b]%s[/b] left the game." % rp.display_name)
		g().actors.erase(rp)
		rp.queue_free()
		peers.erase(id)
	names.erase(id)


func _on_connected() -> void:
	hello.rpc_id(1, my_name)


func _on_failed() -> void:
	active = false
	g().ui.set_status("[color=#ff9080]Could not connect.[/color] Check the address, and that the host's UDP port %d is open." % PORT)


func _on_server_gone() -> void:
	leave()
	g().to_menu()
	g().ui.set_status("[color=#ff9080]The host closed the game.[/color]")


# ---------------------------------------------------------------- joining
@rpc("any_peer", "call_remote", "reliable")
func hello(pname: String) -> void:
	if not is_host:
		return
	var id := multiplayer.get_remote_sender_id()
	pname = pname.strip_edges().left(24)
	if pname == "":
		pname = "Wizard %d" % (names.size() + 1)
	names[id] = pname
	scores[id] = 0
	var roster := []
	for pid in names:
		if pid != id:
			roster.append([pid, names[pid], team_for(pid)])
	var elist := []
	for eid in enemies:
		var e: Enemy = enemies[eid]
		if is_instance_valid(e) and e.alive:
			elist.append([eid, e.net_opts])
	var spawn := _spawn_pos(id)
	welcome.rpc_id(id, mode, g().wave, g().kills, roster, elist, spawn, team_for(id))
	joined.rpc(id, pname, team_for(id))
	_add_remote(id, pname, team_for(id), spawn)
	g().ui.feed("[b]%s[/b] joined the game." % pname)


@rpc("authority", "call_remote", "reliable")
func welcome(m: String, wave: int, kills: int, roster: Array, elist: Array, spawn: Vector3, my_team: int) -> void:
	mode = m
	g().start({"coop": "battle", "pvp": "pvp", "practice": "practice"}[m])
	g().wave = wave
	g().kills = kills
	g().player.team = my_team
	g().player.global_position = spawn
	for r in roster:
		_add_remote(r[0], r[1], r[2], spawn)
	for e in elist:
		_spawn_enemy_local(e[0], e[1])
	g().ui.feed("You joined a [b]%s[/b] game." % _mode_name(m))


@rpc("authority", "call_remote", "reliable")
func joined(id: int, pname: String, team_id: int) -> void:
	if id == my_id() or peers.has(id):
		return
	_add_remote(id, pname, team_id, g().player.global_position)
	g().ui.feed("[b]%s[/b] joined the game." % pname)


func _add_remote(id: int, pname: String, team_id: int, pos: Vector3) -> void:
	if peers.has(id):
		return
	var rp := RemotePlayer.new()
	g().main.add_child(rp)
	rp.setup(id, pname, team_id)
	rp.global_position = pos
	peers[id] = rp
	g().actors.append(rp)


func _spawn_pos(peer: int) -> Vector3:
	var sp: Dictionary = g().structures.spawn_points
	match mode:
		"pvp":
			return g().spawn_point(20.0, 60.0)
		"practice":
			return sp.castle + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
	return sp.village + Vector3(randf_range(-4, 4), 0, randf_range(-4, 4)) if peer != 1 else sp.village


# ---------------------------------------------------------------- per frame
func tick(dt: float) -> void:
	if not active:
		return
	for rp in peers.values():
		if is_instance_valid(rp):
			rp.tick(dt)
			if is_host and rp.push_acc.length() > 0.05:
				push.rpc_id(rp.peer_id, rp.push_acc)
				rp.push_acc = Vector3.ZERO
	_send_t -= dt
	if _send_t <= 0.0:
		_send_t = SEND_RATE
		var p := g().player
		pstate.rpc([p.global_position, p.yaw, p.pitch, p.velocity, p.weapon.type, p.alive, p.swing_t >= 0.0 and p.swing_t < 0.1])
	if is_host:
		_snap_t -= dt
		if _snap_t <= 0.0:
			_snap_t = SEND_RATE
			snap.rpc(_make_snapshot())
		for r in _respawns.duplicate():
			r.t -= dt
			if r.t <= 0.0:
				_respawns.erase(r)
				_respawn_peer(r.peer)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func pstate(s: Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if peers.has(id):
		peers[id].apply_state(s)


@rpc("authority", "call_remote", "reliable")
func push(v: Vector3) -> void:
	var p := g().player
	p.velocity += v


func _status_pack(a: Actor) -> Dictionary:
	var st := {}
	for k in a.statuses:
		st[k] = [a.statuses[k].time, a.statuses[k].strength]
	return st


func _make_snapshot() -> Dictionary:
	var pl := {1: [g().player.hp, g().player.shield, g().player.alive, _status_pack(g().player)]}
	for id in peers:
		var rp: RemotePlayer = peers[id]
		pl[id] = [rp.hp, rp.shield, rp.alive, _status_pack(rp)]
	var en := []
	for id in enemies:
		var e: Enemy = enemies[id]
		if not is_instance_valid(e):
			continue
		var pc := ""
		if not e.pending.is_empty() and e.pending.has("colors"):
			pc = e.pending.colors[0]
		en.append([id, e.global_position, e.yaw, e.velocity, e.hp, e.alive, e.windup, e.rig.swing, e.rig.combo,
			e.statuses.keys(), pc, e.shield])
	return {w = g().wave, k = g().kills, p = pl, e = en}


@rpc("authority", "call_remote", "unreliable_ordered")
func snap(s: Dictionary) -> void:
	if not g().state in ["playing", "dead", "paused"]:
		return
	g().wave = s.w
	g().kills = s.k
	var me := my_id()
	for id in s.p:
		var row: Array = s.p[id]
		var a: Actor = g().player if id == me else peers.get(id)
		if a == null or not is_instance_valid(a):
			continue
		if a == g().player and float(row[0]) < a.hp - 0.5:
			a._on_hurt(a.hp - float(row[0]), null)
		a.hp = row[0]
		a.shield = row[1]
		if a.shield > 0.0 and a.shield_time <= 0.0:
			a.shield_time = 0.5
		_apply_statuses(a, row[3])
	for row in s.e:
		var e: Enemy = enemies.get(row[0])
		if e == null or not is_instance_valid(e):
			continue
		e.net_target(row[1], row[2], row[3])
		e.hp = row[4]
		e.windup = row[6]
		if row[7] > e.rig.swing + 0.3:
			e.rig.swing = row[7]
		e.rig.combo = row[8]
		e.shield = row[11]
		var stv := {}
		for k in row[9]:
			stv[k] = [1.0, 0.5]
		_apply_statuses(e, stv)
		# a wizard starts a spell: show the circle
		var w0: float = _windup_seen.get(row[0], 0.0)
		if row[6] > 0.0 and w0 <= 0.0 and row[10] != "":
			g().spells.fx.runes(e.global_position, 1.3 * e.scale_base, Color(row[10]), Color.WHITE, row[6] + 0.35, true)
			e.pending_color = Color(row[10])
		_windup_seen[row[0]] = row[6]
		if e.alive and not row[5]:
			e.hp = 0.0
			e.die(null)


func _apply_statuses(a: Actor, st: Dictionary) -> void:
	for k in a.statuses.keys():
		if not st.has(k):
			a.statuses.erase(k)
			a._on_status_end(k)
	for k in st:
		if a.statuses.has(k):
			a.statuses[k].time = st[k][0]
			a.statuses[k].strength = st[k][1]
		else:
			a.statuses[k] = {time = float(st[k][0]), strength = float(st[k][1]), source = null}
			a._on_status(k)


# ---------------------------------------------------------------- spells and blades
## The local player cast a spell: everyone else plays it too.
func send_cast(spell: Dictionary, aim: Dictionary) -> void:
	if active:
		rcast.rpc(JSON.stringify(spell), aim.origin, aim.dir, aim.point)


@rpc("any_peer", "call_remote", "reliable")
func rcast(spell_json: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	var rp: RemotePlayer = peers.get(id)
	var spell = JSON.parse_string(spell_json)
	if rp == null or not (spell is Dictionary):
		return
	spell = _sanitize(spell)
	if spell.is_empty():
		return
	rp.aim_override = {origin = origin, dir = dir, point = point, target = null, fwd = dir}
	print("net: %s casts %s" % [rp.display_name, spell.name])
	g().spells.cast(rp, spell)
	rp.aim_override = {}


func send_strike(weapon: Dictionary) -> void:
	if active:
		rstrike.rpc(JSON.stringify(weapon))


@rpc("any_peer", "call_remote", "reliable")
func rstrike(weapon_json: String) -> void:
	var rp: RemotePlayer = peers.get(multiplayer.get_remote_sender_id())
	var w = JSON.parse_string(weapon_json)
	if rp == null or not (w is Dictionary) or not Weapons.DATA.has(w.get("type", "")):
		return
	rp.rig.swing = 1.0
	Weapons.strike(rp, w)


## The host's enemy cast a spell.
func send_enemy_cast(e: Enemy, spell: Dictionary, aim: Dictionary) -> void:
	if active and is_host and e.net_id > 0:
		ecast.rpc(e.net_id, JSON.stringify(spell), aim.origin, aim.dir, aim.point)


@rpc("authority", "call_remote", "reliable")
func ecast(id: int, spell_json: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	var e: Enemy = enemies.get(id)
	var spell = JSON.parse_string(spell_json)
	if e == null or not is_instance_valid(e) or not (spell is Dictionary):
		return
	e.aim_override = {origin = origin, dir = dir, point = point, target = g().player}
	g().spells.cast(e, spell)
	e.aim_override = {}


# ---------------------------------------------------------------- enemies
## Host: a new enemy appears; give it a number and tell everyone.
func register_enemy(e: Enemy) -> void:
	if not (active and is_host):
		return
	e.net_id = _next_id
	_next_id += 1
	enemies[e.net_id] = e
	espawn.rpc(e.net_id, e.net_opts)


@rpc("authority", "call_remote", "reliable")
func espawn(id: int, opts: Dictionary) -> void:
	_spawn_enemy_local(id, opts)


func _spawn_enemy_local(id: int, opts: Dictionary) -> void:
	if enemies.has(id):
		return
	var e := g().spawn_bot(opts)
	e.net_id = id
	enemies[id] = e


func enemy_removed(e: Enemy) -> void:
	if active and is_host and e.net_id > 0:
		enemies.erase(e.net_id)
		egone.rpc(e.net_id)


@rpc("authority", "call_remote", "reliable")
func egone(id: int) -> void:
	var e: Enemy = enemies.get(id)
	enemies.erase(id)
	if e and is_instance_valid(e):
		e.remove_me = true


## Host: damage numbers and flinches for everyone.
func damage_fx(a: Actor, amount: float, color: Color) -> void:
	if not (active and is_host):
		return
	var key := _key(a)
	if key != "":
		dmgfx.rpc(key, amount, color)


func _key(a: Actor) -> String:
	if a == g().player:
		return "p1"
	if a is RemotePlayer:
		return "p%d" % a.peer_id
	if a is Enemy and a.net_id > 0:
		return "e%d" % a.net_id
	return ""


@rpc("authority", "call_remote", "unreliable")
func dmgfx(key: String, amount: float, color: Color) -> void:
	var a: Actor = null
	var n := int(key.substr(1))
	if key.begins_with("e"):
		a = enemies.get(n)
	elif n == my_id():
		a = g().player
	else:
		a = peers.get(n)
	if a == null or not is_instance_valid(a):
		return
	g().ui.damage_number(a.center() + Vector3(0, 0.6, 0), amount, color, a)
	if a is Enemy or a is RemotePlayer:
		a.rig.hit(Vector3.ZERO, color)


# ---------------------------------------------------------------- deaths
func _source_name(src: Actor) -> String:
	if src == null or not is_instance_valid(src):
		return "mysterious forces"
	if src == g().player:
		return my_name
	if "display_name" in src:
		return src.display_name
	return "a foe"


## Host: a joined player's wizard fell.
func on_remote_death(rp: RemotePlayer, source: Actor) -> void:
	if not is_host:
		return
	if mode == "practice":
		# nobody dies in the practice yard
		rp.alive = true
		rp.hp = rp.max_hp
		rp.revive_look()
		return
	var who := _source_name(source)
	_credit(source)
	you_died.rpc_id(rp.peer_id, who)
	feed_all("☠ [b]%s[/b] was slain by [b]%s[/b]" % [rp.display_name, who])
	_respawns.append({peer = rp.peer_id, t = RESPAWN})


## Host: the host's own wizard fell.
func on_local_death(source: Actor) -> void:
	if not is_host:
		return
	_credit(source)
	feed_all("☠ [b]%s[/b] was slain by [b]%s[/b]" % [my_name, _source_name(source)])
	_respawns.append({peer = 1, t = RESPAWN})


func _credit(source: Actor) -> void:
	if mode != "pvp" or source == null or not is_instance_valid(source):
		return
	var pid: int = 1 if source == g().player else (source.peer_id if source is RemotePlayer else 0)
	if pid > 0:
		scores[pid] = int(scores.get(pid, 0)) + 1


func _respawn_peer(pid: int) -> void:
	var pos := _spawn_pos(pid)
	if pid == 1:
		g().respawn_local(pos)
		return
	var rp: RemotePlayer = peers.get(pid)
	if rp == null:
		return
	rp.alive = true
	rp.hp = rp.max_hp
	rp.statuses.clear()
	rp.global_position = pos
	rp.revive_look()
	respawn.rpc_id(pid, pos)


@rpc("authority", "call_remote", "reliable")
func you_died(by: String) -> void:
	var p := g().player
	if not p.alive:
		return
	p.hp = 0.0
	p.alive = false
	p.statuses.clear()
	g().on_player_death_named(by)


@rpc("authority", "call_remote", "reliable")
func respawn(pos: Vector3) -> void:
	g().respawn_local(pos)


func feed_all(bb: String) -> void:
	g().ui.feed(bb)
	if active and is_host:
		feed.rpc(bb)


@rpc("authority", "call_remote", "reliable")
func feed(bb: String) -> void:
	g().ui.feed(bb)


func score_line() -> String:
	if mode != "pvp":
		return ""
	var rows := []
	for pid in names:
		rows.append([int(scores.get(pid, 0)), names[pid]])
	rows.sort_custom(func(a, b): return a[0] > b[0])
	var s := ""
	for r in rows.slice(0, 4):
		s += "%s %d   " % [r[1], r[0]]
	return s


## A spell from another computer: keep it small and well formed (the spell engine also
## clamps every number). Deep or huge trees are cut.
static func _sanitize(sp: Dictionary) -> Dictionary:
	var out := {}
	out.name = str(sp.get("name", "Spell")).left(60)
	out.element = str(sp.get("element", "arcane"))
	var cols = sp.get("colors", [])
	if not (cols is Array) or cols.size() < 2:
		cols = ["#c080ff", "#ffffff"]
	out.colors = [str(cols[0]) if str(cols[0]).begins_with("#") else "#ffffff", str(cols[1]) if str(cols[1]).begins_with("#") else "#ffffff"]
	out.vfx = sp.get("vfx", {}) if sp.get("vfx", {}) is Dictionary else {}
	out.manaCost = float(sp.get("manaCost", 20))
	out.cooldown = float(sp.get("cooldown", 1))
	var budget := [60]
	out.effects = _clean_list(sp.get("effects", []), 0, budget)
	return out if not out.effects.is_empty() else {}


static func _clean_list(list, depth: int, budget: Array) -> Array:
	var res := []
	if not (list is Array) or depth > 4:
		return res
	for e in list.slice(0, 8):
		if not (e is Dictionary) or budget[0] <= 0:
			continue
		budget[0] -= 1
		var c := {}
		for k in e:
			var v = e[k]
			if v is Array and k in ["onHit", "onExpire", "fire"]:
				c[k] = _clean_list(v, depth + 1, budget)
			elif v is String:
				c[k] = v.left(40)
			elif v is float or v is int or v is bool or v == null:
				c[k] = v
			elif v is Dictionary and k == "status":
				c[k] = {type = str(v.get("type", "")), duration = float(v.get("duration", 2)), strength = float(v.get("strength", 0.5))}
		res.append(c)
	return res
