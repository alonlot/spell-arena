extends Node
## Two-process dungeon test (started by mptest.gd for the roles "dhost" and "dclient"):
##   godot --headless --path . -- --host dungeon --mptest dhost
##   godot --headless --path . -- --join 127.0.0.1 --mptest dclient
## Both wizards walk to the Crypt; the host opens it for the party (seed sent to the client),
## clears every room while the client watches the rooms change, the client opens the treasure
## chest through the host, the host kills the boss through its phases, both leave by the
## portal and the host closes the dungeon. Prints DMPTEST lines and "DMPTEST <role> PASS/FAIL".

var role := ""
var t := 0.0
var started := false
var log_states := {}
var seen := {"inside": false, "cleared_rooms": 0, "boss_phase": 0, "enemies": 0, "chest": false, "cleared": false, "closed": false, "seed": 0}


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--mptest") + 1]
	_run.call_deferred()


func _physics_process(dt: float) -> void:
	t += dt
	var g := Game.I
	if g == null:
		return
	# keep both wizards alive; the test is about the dungeon, not the fight
	g.player.invuln = 1.0
	g.player.hp = maxf(g.player.hp, g.player.max_hp * 0.8)
	var d := g.dungeon
	if d.gen != null:
		seen.seed = d.seed_v
		if d.inside:
			seen.inside = true
		for i in d.rooms_state.size():
			var st: String = d.rooms_state[i]
			if log_states.get(i, "") != st:
				if st == "cleared" and log_states.get(i, "") == "active":
					seen.cleared_rooms = int(seen.cleared_rooms) + 1
				log_states[i] = st
		seen.boss_phase = maxi(int(seen.boss_phase), d.boss_phase)
		var n := 0
		for a in g.actors:
			if a is Enemy and Dungeon.in_zone(a.global_position):
				n += 1
		seen.enemies = maxi(int(seen.enemies), n)
		if d.cleared:
			seen.cleared = true
	if t > 240.0:
		print("DMPTEST %s timeout: %s" % [role, seen])
		get_tree().quit(1)


func _wait(sec: float) -> void:
	var n := maxi(1, int(sec * 60.0))
	for i in n:
		await get_tree().physics_frame


func _until(cond: Callable, max_t: float) -> bool:
	var w := 0.0
	while not cond.call():
		await get_tree().physics_frame
		w += 1.0 / 60.0
		if w > max_t:
			return false
	return true


func _tp(p: Vector3) -> void:
	var pl := Game.I.player
	pl.global_position = p + Vector3(0, 0.2, 0)
	pl.velocity = Vector3.ZERO


func _run() -> void:
	var g := Game.I
	var mp := g.mp
	var d := g.dungeon
	# lobby
	if role == "dclient":
		await _until(func(): return mp.phase == "lobby", 30.0)
		await _wait(1.0)
		mp.set_ready(true)
	else:
		await _until(func(): return mp.info.size() >= 2 and mp.all_ready(), 60.0)
		mp.start_match(false)
	if not await _until(func(): return mp.phase == "game" and g.state == "playing", 30.0):
		_report(["match did not start"])
		return
	print("DMPTEST %s in the match: mode %s" % [role, g.mode])
	await _wait(1.5)
	var e: Dictionary = d.entrances()["crypt"]
	_tp(e.pos)
	if role == "dhost":
		await _host_run(g, mp, d, e)
	else:
		await _client_run(g, mp, d)


func _host_run(g: Game, mp: MP, d: Dungeon, e: Dictionary) -> void:
	# wait for the client at the door, then open the crypt for the party
	var cid: int = mp.peers.keys()[0] if not mp.peers.is_empty() else 0
	await _until(func(): return cid != 0 and (mp.peers[cid].global_position as Vector3).distance_to(e.pos) < Dungeon.PARTY_R, 20.0)
	await _wait(0.5)
	d.request_enter("crypt")
	if not await _until(func(): return d.inside, 10.0):
		_report(["host did not get in"])
		return
	print("DMPTEST dhost inside the crypt, seed %d, %d rooms" % [d.seed_v, d.gen.rooms.size()])
	await _until(func(): return Dungeon.in_zone(mp.peers[cid].global_position), 15.0)
	print("DMPTEST dhost sees the client inside at %s" % (mp.peers[cid].global_position as Vector3).snapped(Vector3.ONE * 0.1))
	# clear every fight room
	var order: Array = d.gen.rooms.duplicate()
	order.sort_custom(func(a, b): return int(a.depth) < int(b.depth))
	var fights := 0
	for r in order:
		if not (r.kind in ["combat", "elite", "ambush"]):
			continue
		fights += 1
		_tp(r.c)
		await _until(func(): return d.rooms_state[r.id] == "active", 4.0)
		var w := 0.0
		while d.rooms_state[r.id] != "cleared" and w < 30.0:
			await _wait(0.4)
			w += 0.4
			_tp(r.c)
			for m in d.mobs.get(r.id, []):
				if is_instance_valid(m) and m.alive:
					m.take_damage(9999.0, g.player, Color.WHITE)
		print("DMPTEST dhost room %d %s: %s" % [r.id, r.kind, d.rooms_state[r.id]])
	# the client opens the treasure chest; wait for it
	var tr := -1
	for r in d.gen.rooms:
		if r.kind == "treasure":
			tr = r.id
	await _until(func(): return tr < 0 or d.opened.has(tr), 25.0)
	seen.chest = tr >= 0 and d.opened.has(tr)
	# boss
	var br: Dictionary = d.gen.rooms[d.gen.boss_room]
	_tp(br.c)
	await _until(func(): return d.boss != null, 6.0)
	if d.boss:
		var b := d.boss
		# creatures resist some damage: hit until the boss is below 60 %
		for i in 20:
			if b.hp <= b.max_hp * 0.6:
				break
			b.take_damage(b.max_hp * 0.1, g.player, Color.WHITE)
		await _wait(1.0)
		for i in 30:
			if b.hp <= b.max_hp * 0.28:
				break
			b.take_damage(b.max_hp * 0.05, g.player, Color.WHITE)
		await _wait(1.0)
		var w2 := 0.0
		while b.alive and w2 < 10.0:
			b.take_damage(b.max_hp * 10.0, g.player, Color.WHITE)
			await _wait(0.3)
			w2 += 0.3
	await _until(func(): return d.cleared, 6.0)
	print("DMPTEST dhost boss beaten: %s, %d fights" % [d.cleared, fights])
	# leave by the portal; the client leaves too; then the host closes the dungeon
	await _wait(2.0)
	_tp((d.kit.parts.portal as Node3D).global_position + Vector3(0, 0, 1.5))
	await _wait(0.3)
	d.leave_local(true)
	await _until(func(): return d.active == "", 20.0)
	seen.closed = d.active == ""
	await _wait(2.0)
	var fails: Array = []
	if not seen.inside: fails.append("enter")
	if int(seen.cleared_rooms) < fights: fails.append("rooms %d of %d" % [seen.cleared_rooms, fights])
	if not seen.chest: fails.append("client chest")
	if int(seen.boss_phase) < 3: fails.append("boss phases")
	if not seen.cleared: fails.append("boss")
	if not seen.closed: fails.append("close")
	_report(fails)


func _client_run(g: Game, mp: MP, d: Dungeon) -> void:
	if not await _until(func(): return d.inside, 40.0):
		_report(["client was not taken in (dungeon %s)" % d.active])
		return
	print("DMPTEST dclient inside %s, seed %d (built from the host's seed), %d rooms" % [d.active, d.seed_v, d.gen.rooms.size()])
	# open the treasure chest once its room is reachable (treasure rooms are never sealed)
	var tr := -1
	for r in d.gen.rooms:
		if r.kind == "treasure":
			tr = r.id
	if tr >= 0:
		await _wait(6.0)
		var ch: Dictionary = d.kit.parts.chests.get(tr, {})
		if not ch.is_empty():
			_tp((ch.pos as Vector3) + (ch.node as Node3D).global_basis.z * 1.4)
			await _wait(0.5)
			d.interact()
			await _until(func(): return d.opened.has(tr), 8.0)
			seen.chest = d.opened.has(tr)
			print("DMPTEST dclient opened the treasure chest through the host: %s (%d flasks of health now)" % [seen.chest, d.flasks.hp])
	await _until(func(): return d.cleared, 120.0)
	print("DMPTEST dclient saw the boss fall; boss phases seen %d, rooms cleared %d, most monsters at once %d" % [seen.boss_phase, seen.cleared_rooms, seen.enemies])
	await _wait(1.0)
	_tp((d.kit.parts.portal as Node3D).global_position + Vector3(0, 0, 1.5))
	await _wait(0.3)
	d.interact()
	await _until(func(): return d.active == "" and not Dungeon.in_zone(g.player.global_position), 20.0)
	seen.closed = d.active == ""
	var fails: Array = []
	if not seen.inside: fails.append("enter")
	if int(seen.cleared_rooms) < 3: fails.append("rooms")
	if tr >= 0 and not seen.chest: fails.append("chest")
	if int(seen.boss_phase) < 3: fails.append("boss phases")
	if not seen.cleared: fails.append("boss")
	if int(seen.enemies) <= 0: fails.append("no monsters replicated")
	if not seen.closed: fails.append("close")
	_report(fails)


func _report(fails: Array) -> void:
	print("DMPTEST %s %s" % [role, "PASS" if fails.is_empty() else "FAIL: " + ", ".join(PackedStringArray(fails))])
	await _wait(1.0)
	get_tree().quit(0 if fails.is_empty() else 1)
