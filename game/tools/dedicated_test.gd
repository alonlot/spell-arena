extends Node
## Network tests with a DEDICATED host (loaded by scripts/dedicated.gd when --dtest is given).
## Start the server first, then the clients (use your own port):
##   godot --headless --path . -- --dedicated --host coop --port 7855 --no_lobby --dtest server --expect 2
##   godot --headless --path . -- --join 127.0.0.1 --port 7855 --dtest client --name Ann
##   godot --headless --path . -- --join 127.0.0.1 --port 7855 --dtest client --name Bob
## Dungeons: --host dungeon on the server, --dtest dclient on one client.
## LAN with a player host that is the spell server (claude -p on the host):
##   game --headless -- --host coop --port 7856 --dtest lanhost         (starts its spell server)
##   game --headless -- --dtest lanclient [--pcm words.pcm] [--forge "words"]
##   (the guest finds the game by LAN discovery, joins, is heard and forges through the host, plays)
## Server side checks: the host is not a player, client spells are checked by the host (a far too strong
## one comes out clamped, a second one too soon is refused), a client's aimed spell hits, the match goes
## back to the lobby when everybody left and a second match could start. Each side prints DTEST lines,
## then "DTEST <role> PASS" or "DTEST <role> FAIL: ...".

const Rules := preload("res://scripts/spell_rules.gd")
const CHEAT := {
	"name": "Cheat Nova", "element": "fire", "manaCost": 1, "cooldown": 0,
	"effects": [
		{"type": "explosion", "at": "aim", "radius": 60, "damage": 9999, "knockback": 0},
		{"type": "projectile", "count": 500, "damage": 1000, "speed": 999, "size": 9, "lifetime": 99},
	],
}
const PINPOINT := {"name": "Pinpoint", "element": "arcane", "manaCost": 5, "cooldown": 0.4,
	"effects": [{"type": "explosion", "at": "aim", "radius": 0.8, "damage": 6, "knockback": 0}]}
const K_GUARD := {"name": "Tholus Probatio", "element": "holy", "colors": ["#ffe9a0", "#ffffff"], "effects": [
	{"type": "barrier", "shape": "dome", "at": "self", "radius": 3, "duration": 6, "hp": 100},
	{"type": "morph", "parts": ["wings", "horns"], "duration": 12}]}

var role := ""
var args := {}
var t := 0.0
var seen := {}


func _ready() -> void:
	args = get_parent().get("args")
	role = String(args.get("dtest", ""))
	print("DTEST %s starting" % role)
	_run.call_deferred()


func _physics_process(dt: float) -> void:
	t += dt
	var g := Game.I
	if g == null or g.mp.phase != "game":
		return
	if role == "server" or role == "lanhost":
		# nobody dies during the test (the fights are not what is tested)
		for rp in g.mp.peers.values():
			rp.invuln = 1.0
		seen.max_players = maxi(int(seen.get("max_players", 0)), g.mp.info.size())
		seen.host_actor = bool(seen.get("host_actor", false)) or g.actors.has(g.player)
		seen.host_in_info = bool(seen.get("host_in_info", false)) or g.mp.info.has(1)
		seen.enemies = maxi(int(seen.get("enemies", 0)), g.mp.enemies.size())
		seen.wave = maxi(int(seen.get("wave", 0)), g.wave)
	else:
		seen.max_peers = maxi(int(seen.get("max_peers", 0)), g.mp.peers.size())
		g.player.invuln = 1.0
		g.player.hp = maxf(g.player.hp, g.player.max_hp * 0.8)
	if t > 220.0:
		_report(["timeout"])


func _wait(sec: float) -> void:
	for i in maxi(1, int(sec * 60.0)):
		await get_tree().physics_frame


func _until(cond: Callable, max_t: float) -> bool:
	var w := 0.0
	while not cond.call():
		await get_tree().physics_frame
		w += 1.0 / 60.0
		if w > max_t:
			return false
	return true


func _report(fails: Array) -> void:
	if seen.has("reported"):
		return
	seen.reported = true
	print("DTEST %s seen: %s" % [role, JSON.stringify(seen)])
	print("DTEST %s %s" % [role, "PASS" if fails.is_empty() else "FAIL: " + ", ".join(PackedStringArray(fails))])
	await _wait(1.0)
	get_tree().quit(0 if fails.is_empty() else 1)


func _run() -> void:
	match role:
		"server": await _server()
		"client": await _client()
		"dclient": await _dclient()
		"lanclient": await _lan_client()
		"lanhost": await _lan_host()
		_: _report(["unknown role " + role])


# ---------------------------------------------------------------- dedicated server
func _server() -> void:
	var g := Game.I
	var mp := g.mp
	var expect := int(args.get("expect", "1"))
	if not await _until(func(): return mp.phase == "game", 120.0):
		_report(["no match started"])
		return
	print("DTEST server match started: %s with %d players (host is a player: %s)" % [mp.mode, mp.info.size(), mp.info.has(1)])
	await _until(func(): return mp.info.size() >= expect, 30.0)
	if mp.mode == "dungeon":
		await _server_dungeon(g, mp)
	# everybody leaves: the server goes back to the lobby and waits
	if not await _until(func(): return mp.info.is_empty(), 150.0):
		_report(["the clients did not leave"])
		return
	var gone_t := t
	var back := await _until(func(): return mp.phase == "lobby", 15.0)
	seen.back_to_lobby_s = snappedf(t - gone_t, 0.1)
	seen.dungeon_closed = g.dungeon.active == ""
	await _wait(1.0)
	var fails := []
	if not back: fails.append("back to the lobby")
	if seen.get("host_actor", true): fails.append("the host's wizard was an actor")
	if seen.get("host_in_info", true): fails.append("the host was in the player list")
	if int(seen.get("max_players", 0)) < expect: fails.append("players %d of %d" % [seen.get("max_players", 0), expect])
	var casts: Array = mp.diag.get("casts", [])
	var names := {}
	for c in casts:
		names[c.name] = c
	seen.casts = names.keys()
	seen.denied = int(mp.diag.get("denied", 0))
	if mp.mode != "dungeon":
		if not names.has("Cheat Nova"):
			fails.append("no client spell checked")
		else:
			var sp: Dictionary = names["Cheat Nova"].spell
			seen.cheat = "radius %.1f damage %.1f, %d projectiles, cooldown %.1f, via %s" % [sp.effects[0].radius, sp.effects[0].damage,
				sp.effects[1].count, sp.cooldown, names["Cheat Nova"].via]
			if sp.effects[0].radius > 14.0 or sp.effects[0].damage > 80.0 or sp.effects[1].count > 24:
				fails.append("clamp")
		if seen.denied < 1:
			fails.append("cooldown refusal")
		if names.has("Pinpoint"):
			seen.pinpoint_damage = names["Pinpoint"].dealt
		if mp.mode == "coop" and int(seen.get("enemies", 0)) < 1:
			fails.append("no enemies in co-op")
	else:
		if int(seen.get("cleared", 0)) < 1: fails.append("no dungeon room cleared")
		if not seen.dungeon_closed: fails.append("dungeon not closed")
	_report(fails)


## Dungeons: the party (clients only) goes in; the server clears the rooms they wake.
func _server_dungeon(g: Game, mp: MP) -> void:
	var d := g.dungeon
	if not await _until(func(): return d.active != "" and d.gen != null, 90.0):
		print("DTEST server: nobody opened a dungeon")
		return
	print("DTEST server: the party opened %s (seed %d)%s" % [d.active, d.seed_v, " without a host wizard" if mp.dedicated else ""])
	seen.dungeon = d.active
	var w := 0.0
	var guests_from := 0 if mp.dedicated else 1   # a listen host is in info itself
	while d.active != "" and w < 120.0 and mp.info.size() > guests_from:
		for r in d.gen.rooms:
			if d.rooms_state[r.id] == "active":
				for m in d.mobs.get(r.id, []):
					if is_instance_valid(m) and m.alive:
						seen.mobs = int(seen.get("mobs", 0)) + 1
						m.take_damage(9999.0, null, Color.WHITE)
			elif d.rooms_state[r.id] == "cleared" and not seen.has("room_%d" % r.id):
				seen["room_%d" % r.id] = true
				seen.cleared = int(seen.get("cleared", 0)) + 1
				print("DTEST server: room %d (%s) cleared" % [r.id, r.kind])
		await _wait(0.4)
		w += 0.4


# ---------------------------------------------------------------- clients
func _join_and_ready(mp: MP) -> bool:
	if not await _until(func(): return mp.phase == "lobby" or mp.phase == "game", 40.0):
		_report(["no lobby (phase %s)" % mp.phase])
		return false
	print("DTEST %s in the lobby as %s with %d players (host listed: %s)" % [role, mp.my_name, mp.info.size(), mp.info.has(1)])
	seen.host_listed = mp.info.has(1)
	await _wait(1.0)
	mp.set_ready(true)
	if not await _until(func(): return mp.phase == "game" and Game.I.state == "playing", 60.0):
		_report(["the match did not start"])
		return false
	print("DTEST %s in the match: %s" % [role, mp.mode])
	return true


func _cast(g: Game, spell: Dictionary, point: Vector3) -> void:
	var o := g.player.eye()
	g.mp.send_cast(spell, {origin = o, dir = (point - o).normalized(), point = point})


func _client() -> void:
	var g := Game.I
	var mp := g.mp
	if not await _join_and_ready(mp):
		return
	await _wait(2.0)
	mp.say("hello from %s" % mp.my_name)
	# co-op: a foe; PvP: the other player
	await _until(func(): return _target(g, mp) != null, 30.0)
	var target: Actor = _target(g, mp)
	if target:
		g.player.global_position = target.global_position + Vector3(0, 0.5, 8)
		g.player.velocity = Vector3.ZERO
		await _wait(1.5)
		if is_instance_valid(target):
			print("DTEST %s aims at %s" % [role, target.display_name])
			_cast(g, PINPOINT, target.center())
	await _wait(1.0)
	_cast(g, CHEAT, g.player.global_position + Vector3(0, 0, -10))
	_cast(g, CHEAT, g.player.global_position + Vector3(0, 0, -10))
	await _wait(1.5)
	g.player.mana = g.player.max_mana
	print("DTEST %s casts barrier + morph: %s" % [role, g.cast_spell(Rules.normalize_spell(K_GUARD))])
	await _wait(6.0)
	var fails := []
	seen.peers = mp.peers.values().map(func(rp): return rp.display_name)
	seen.rtt_ms = int(mp.rtt * 1000.0)
	seen.denied = int(mp.diag.get("denied", 0))
	seen.enemies = mp.enemies.size()
	var heard := []
	for l in mp.chat_log:
		if "hello from" in l and not ("hello from %s" % mp.my_name) in l:
			heard.append(l)
	seen.chat_from_others = heard.size()
	if seen.host_listed: fails.append("the dedicated host is listed as a player")
	if mp.peers.has(1): fails.append("a wizard for the host")
	if mp.rtt <= 0.0: fails.append("rtt")
	if seen.denied < 1: fails.append("cooldown refusal")
	if mp.mode == "coop" and seen.enemies < 1: fails.append("no enemies seen")
	if int(args.get("others", "0")) > 0 and int(seen.get("max_peers", 0)) < int(args.get("others", "0")):
		fails.append("other players seen %d" % int(seen.get("max_peers", 0)))
	if int(args.get("others", "0")) > 0 and heard.is_empty():
		fails.append("chat from the other player")
	mp.leave()
	_report(fails)


func _target(g: Game, mp: MP) -> Actor:
	if mp.mode == "pvp":
		for rp in mp.peers.values():
			if is_instance_valid(rp) and rp.alive:
				return rp
		return null
	var best: Actor = null
	for e in mp.enemies.values():
		if is_instance_valid(e) and e.alive and (best == null or e.global_position.distance_to(g.player.global_position) < best.global_position.distance_to(g.player.global_position)):
			best = e
	return best


func _tp(p: Vector3) -> void:
	Game.I.player.global_position = p + Vector3(0, 0.2, 0)
	Game.I.player.velocity = Vector3.ZERO


## Dungeons with a dedicated host: this client is the whole party.
func _dclient() -> void:
	var g := Game.I
	var mp := g.mp
	var d := g.dungeon
	if not await _join_and_ready(mp):
		return
	await _wait(1.5)
	var e: Dictionary = d.entrances()["crypt"]
	_tp(e.pos)
	await _wait(1.0)
	d.request_enter("crypt")
	if not await _until(func(): return d.inside, 30.0):
		_report(["not taken into the crypt (dungeon '%s')" % d.active])
		return
	print("DTEST dclient inside %s, seed %d, %d rooms" % [d.active, d.seed_v, d.gen.rooms.size()])
	seen.inside = true
	var order: Array = d.gen.rooms.duplicate()
	order.sort_custom(func(a, b): return int(a.depth) < int(b.depth))
	var fights := 0
	for r in order:
		if not (r.kind in ["combat", "elite", "ambush"]) or fights >= 2:
			continue
		fights += 1
		_tp(r.c)
		var woke := await _until(func(): return d.rooms_state[r.id] != "idle", 6.0)
		var n := 0
		for a in g.actors:
			if a is Enemy and Dungeon.in_zone(a.global_position):
				n += 1
		seen.monsters = maxi(int(seen.get("monsters", 0)), n)
		var cleared := await _until(func():
			_tp(r.c)
			return d.rooms_state[r.id] == "cleared", 40.0)
		print("DTEST dclient room %d %s: woke %s, cleared %s, monsters seen %d" % [r.id, r.kind, woke, cleared, n])
		if cleared:
			seen.cleared = int(seen.get("cleared", 0)) + 1
	var fails := []
	if int(seen.get("cleared", 0)) < 1: fails.append("no room cleared")
	if int(seen.get("monsters", 0)) < 1: fails.append("no monsters replicated")
	mp.leave()
	_report(fails)


## LAN, the host is the spell server: find the game by LAN discovery, join, hear a recording and forge a
## spell through the host (relayed over the game connection), cast it, play a few seconds.
func _lan_client() -> void:
	var g := Game.I
	var mp := g.mp
	var words := String(args.get("forge", "a ball of fire that bursts into sparks"))
	var lan = load("res://scripts/lan.gd").ensure(g)
	lan.scan(true)
	if not await _until(func(): return not lan.list().is_empty(), 30.0):
		_report(["no game found by LAN discovery"])
		return
	var gm: Dictionary = lan.list()[0]
	print("DTEST lanclient found by LAN discovery: %s (%s, %d/%d players) at %s:%d" % [gm.name, gm.mode, gm.players, gm.max, gm.address, gm.port])
	seen.found = "%s at %s:%d" % [gm.name, gm.address, gm.port]
	lan.scan(false)
	mp.join(gm.address, String(args.get("name", "Guest")), int(gm.port))
	if not await _join_and_ready(mp):
		return
	await _until(func(): return mp.host_forge, 5.0)
	seen.host_serves = mp.host_forge
	if args.has("pcm"):
		var pcm := FileAccess.get_file_as_bytes(String(args.pcm))
		var t1 := Time.get_ticks_msec()
		var heard: Dictionary = await g.net.post_bytes("/api/transcribe", pcm)
		seen.heard = heard.get("text", "error: %s" % heard.get("error", "?"))
		seen.heard_ms = Time.get_ticks_msec() - t1
		print("DTEST lanclient the host heard: \"%s\" (%d ms)" % [seen.heard, seen.heard_ms])
	var t0 := Time.get_ticks_msec()
	var res: Dictionary = await g.net.post_json("/api/spell", {incantation = words})
	seen.forge_source = res.get("source", "error: %s" % res.get("error", "?"))
	seen.forge_ms = Time.get_ticks_msec() - t0
	if res.get("spell") is Dictionary:
		seen.spell = "%s (%s)" % [res.spell.name, res.spell.get("meaning", "")]
	print("DTEST lanclient forged \"%s\" through the host -> %s via %s in %d ms" % [words, seen.get("spell", "-"), seen.forge_source, seen.forge_ms])
	# the same words through the game's own path (the host's cache now): into the book, cast
	await g.on_spoken(words)
	seen.in_book = g.book.has(Game.normalize_incantation(words))
	await _wait(5.0)
	seen.alive_after = g.player.alive
	var fails := []
	if not seen.host_serves: fails.append("the host does not serve")
	if not seen.in_book: fails.append("the spell is not in the book")
	if not String(seen.forge_source) in ["claude", "cache"]: fails.append("forge source %s" % seen.forge_source)
	if args.has("pcm") and String(seen.heard).begins_with("error"): fails.append("speech through the host")
	if mp.phase != "game": fails.append("not in the match")
	mp.leave()
	_report(fails)


## A player who hosts (not dedicated): starts the match when the guests are ready, waits until they leave.
func _lan_host() -> void:
	var g := Game.I
	var mp := g.mp
	var expect := int(args.get("expect", "1"))
	if not await _until(func(): return mp.info.size() >= expect + 1 and mp.all_ready(), 120.0):
		_report(["no guest got ready"])
		return
	mp.start_match(false)
	print("DTEST lanhost match started: %s, %d players" % [mp.mode, mp.info.size()])
	var ls = load("res://scripts/local_server.gd").ensure(g)
	seen.server = ls.state
	if mp.mode == "dungeon":
		# the host plays too, so it is part of the party: wait at the crypt door with the guest
		var door: Vector3 = g.dungeon.entrances()["crypt"].pos
		await _wait(1.0)
		_tp(door)
		await _server_dungeon(g, mp)
	await _until(func(): return mp.info.size() <= 1, 200.0)
	seen.server = "%s (%s)" % [ls.state, ls.message]
	seen.relayed = int(mp.diag.get("relayed", 0))
	var fails := []
	if not ls.running(): fails.append("the spell server did not run: " + ls.message)
	if mp.mode != "dungeon" and seen.relayed < 1: fails.append("no spell forged for a guest")
	if mp.mode == "dungeon" and int(seen.get("cleared", 0)) < 1: fails.append("no dungeon room cleared")
	_report(fails)
