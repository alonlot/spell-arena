extends SceneTree
## Headless dungeon run: enters each dungeon from its entrance, sweeps a capsule along the way
## to the boss, triggers every trap, clears every room (god mode + scripted damage), opens the
## chests and the secret wall, kills the boss through its phases and leaves by the portal.
##   godot --headless --fixed-fps 60 --path . -s tools/dungeon_test.gd [-- --only crypt]
var main: Node
var g: Game
var d: Dungeon
var fails := 0
var only := ""


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i] == "--only" and i + 1 < a.size():
			only = a[i + 1]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	_run()


func _arg(k: String, def: String) -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find(k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else def


func _wait(sec: float) -> void:
	var n := maxi(1, int(sec * 60.0))
	for i in n:
		await physics_frame


func _fail(msg: String) -> void:
	fails += 1
	print("DTEST FAIL: ", msg)


func _tp(p: Vector3, yaw := 0.0) -> void:
	g.player.global_position = p
	g.player.velocity = Vector3.ZERO
	g.player.yaw = yaw


func _heal() -> void:
	g.player.hp = g.player.max_hp
	g.player.mana = g.player.max_mana


func _run() -> void:
	seed(int(_arg("--seed", "4242")))
	await _wait(0.3)
	g = Game.I
	d = g.dungeon
	g.start("dungeon")
	g.player.practice_immortal = true
	await _wait(0.3)
	# Battle keeps the entrances sealed
	print("DTEST entrances: ", d.entrances().keys())
	if d.entrances().size() < 3:
		_fail("fewer than 3 entrances")
	for id in Dungeon.ORDER:
		if only != "" and id != only:
			continue
		await _dungeon(id)
	# Battle mode: entrance stays sealed
	g.start("battle")
	var e0: Dictionary = d.entrances()[Dungeon.ORDER[0]]
	_tp(e0.pos)
	await _wait(0.2)
	d.interact()
	await _wait(1.0)
	if Dungeon.in_zone(g.player.global_position):
		_fail("battle mode entered a dungeon")
	print("DUNGEON TEST DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)


func _dungeon(id: String) -> void:
	var e: Dictionary = d.entrances()[id]
	print("DTEST == %s: entrance at %s" % [id, (e.pos as Vector3).snapped(Vector3.ONE * 0.1)])
	_tp(e.pos)
	await _wait(0.2)
	var pr := d.prompt()
	if pr == "":
		_fail("%s: no prompt at the entrance" % id)
	if not d.interact():
		_fail("%s: interact did nothing" % id)
	await _wait(1.6)
	if not d.inside or d.active != id:
		_fail("%s: not inside after entering (pos %s)" % [id, g.player.global_position])
		return
	var gen := d.gen
	var t0 := Time.get_ticks_msec()
	print("DTEST %s: %d rooms (%s), %d corridors, %d traps, boss room %d" % [id, gen.rooms.size(),
		", ".join(gen.rooms.map(func(r): return "%d:%s" % [r.id, r.kind])), gen.cors.size(), gen.traps.size(), gen.boss_room])
	await _wait(1.0)
	if not g.player.is_on_floor():
		_fail("%s: player not standing in the start hall (y %.2f)" % [id, g.player.global_position.y])
	_sweep(id)
	# traps first (rooms still asleep): stand in each for a cycle
	for t in gen.traps:
		if t.arena:
			continue
		await _trap(t)
	# rooms in order of depth
	var order: Array = gen.rooms.duplicate()
	order.sort_custom(func(a, b): return int(a.depth) < int(b.depth))
	for r in order:
		if r.kind == "boss":
			continue
		if r.kind == "secret":
			await _secret(r)
		if r.kind in ["combat", "elite", "ambush"]:
			await _clear(r)
		if r.chest and not (r.chest as Dictionary).is_empty():
			await _chest(r)
	await _boss()
	# the portal home
	if not d.cleared:
		_fail("%s: not cleared after the boss" % id)
	var pn: Node3D = d.kit.parts.portal
	if pn == null or not pn.visible:
		_fail("%s: no portal" % id)
	else:
		_tp(pn.global_position + pn.global_basis.z * 1.5)
		await _wait(0.2)
		if not d.interact():
			_fail("%s: portal interact failed" % id)
		await _wait(4.0)
		if Dungeon.in_zone(g.player.global_position):
			_fail("%s: still in the dungeon after the portal" % id)
		if d.active != "":
			_fail("%s: dungeon not closed after everyone left" % id)
		if not g.main.get("world").visible:
			_fail("%s: valley still hidden" % id)
	print("DTEST %s done in %d ms (game time), level now %d" % [id, Time.get_ticks_msec() - t0, d.level[id]])


## Capsule sweep along the main path: nothing solid in the way, floor under every step.
## Through a room the sweep may step round a centerpiece (a tomb, a dais): it tries the
## straight line first, then detours to either side of the room center.
var _space: PhysicsDirectSpaceState3D
var _cap: CapsuleShape3D


func _leg(a: Vector3, b: Vector3, report: bool) -> Vector2i:
	var bad := 0
	var holes := 0
	var steps := maxi(1, int(a.distance_to(b) / 0.4))
	for k in steps + 1:
		var p := a.lerp(b, float(k) / steps)
		var ray := PhysicsRayQueryParameters3D.create(p + Vector3(0, 1.5, 0), p + Vector3(0, -2.0, 0), 1)
		var hit: Dictionary = _space.intersect_ray(ray)
		if hit.is_empty():
			holes += 1
			if report:
				print("DTEST HOLE at %s" % p.snapped(Vector3.ONE * 0.1))
			continue
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = _cap
		q.transform = Transform3D(Basis(), (hit.position as Vector3) + Vector3(0, 0.95 + 0.12, 0))
		q.collision_mask = 1
		var info: Dictionary = _space.get_rest_info(q)
		if not info.is_empty():
			bad += 1
			if report:
				var rid := d.gen.room_at(p, 1.0)
				var rs := ""
				if rid >= 0:
					var rr: Dictionary = d.gen.rooms[rid]
					rs = " room %d %s/%s off %s" % [rid, rr.kind, rr.shape, (p - (rr.c as Vector3)).snapped(Vector3.ONE * 0.1)]
					if OS.get_cmdline_user_args().has("--verbose"):
						rs += "\n   doors %s\n   pillars %s\n   chest %s" % [rr.doors.map(func(x): return (x.p - rr.c).snapped(Vector3.ONE * 0.1)), rr.pillars.map(func(x): return (x - rr.c).snapped(Vector3.ONE * 0.1)), rr.chest]
				print("DTEST BLOCK at %s contact %s normal %s%s" % [p.snapped(Vector3.ONE * 0.1), (info.point as Vector3).snapped(Vector3.ONE * 0.01), (info.normal as Vector3).snapped(Vector3.ONE * 0.01), rs])
	return Vector2i(bad, holes)


func _sweep(id: String) -> void:
	_space = (main as Node3D).get_world_3d().direct_space_state
	_cap = CapsuleShape3D.new()
	_cap.radius = 0.4
	_cap.height = 1.7
	var pts: Array = d.gen.main_path_points()
	var centers := {}
	for r in d.gen.rooms:
		centers[(r.c as Vector3).snapped(Vector3.ONE * 0.01)] = r
	var bad := 0
	var holes := 0
	var detours := 0
	var i := 0
	while i < pts.size() - 1:
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		# a room center between two legs: try going straight, then round it
		if centers.has(b.snapped(Vector3.ONE * 0.01)) and i + 2 < pts.size():
			var c2: Vector3 = pts[i + 2]
			var dir := (c2 - a)
			dir.y = 0.0
			var perp := Vector3(-dir.z, 0, dir.x).normalized()
			var best := Vector2i(999, 999)
			var along := perp.cross(Vector3.UP)
			var offs: Array = [Vector2.ZERO]
			for rad: float in [1.6, 2.2, 2.8, 3.6, 4.6]:
				for k in 8:
					offs.append(Vector2(cos(k * PI / 4.0), sin(k * PI / 4.0)) * rad)
			for off: Vector2 in offs:
				var m := b + perp * off.x + along * off.y
				var r1 := _leg(a, m, false) + _leg(m, c2, false)
				if r1.x + r1.y < best.x + best.y:
					best = r1
				if r1 == Vector2i.ZERO:
					if off != Vector2.ZERO:
						detours += 1
					break
			if best != Vector2i.ZERO:
				_leg(a, b, true)
				_leg(b, c2, true)
			bad += best.x
			holes += best.y
			i += 2
			continue
		var r2 := _leg(a, b, true)
		bad += r2.x
		holes += r2.y
		i += 1
	print("PATH %s: %d legs, %d blocked, %d without floor, %d detours round centerpieces" % [id, pts.size() - 1, bad, holes, detours])
	if bad > 0 or holes > 0:
		_fail("%s: walk sweep found %d blocked / %d holes" % [id, bad, holes])


func _trap(t: Dictionary) -> void:
	_heal()
	var hp0 := g.player.hp
	var p: Vector3 = t.p
	_tp(p + Vector3(0, 0.3, 0))
	var dur := float(t.period) + 1.0 if t.kind != "rocks" else 3.5
	var hit := false
	var n := int(dur * 60.0)
	for i in n:
		await physics_frame
		# keep standing on the plate / in the jets
		if g.player.global_position.distance_to(p) > 0.8:
			_tp(p + Vector3(0, 0.3, 0))
		if g.player.hp < hp0 - 1.0:
			hit = true
			break
	print("DTEST trap %d %s: %s" % [t.id, t.kind, "hit" if hit else "NO HIT"])
	if not hit:
		_fail("trap %d (%s) never hurt the player" % [t.id, t.kind])
	_heal()


func _kill_room(r: Dictionary, max_t: float) -> bool:
	var t := 0.0
	while t < max_t:
		await _wait(0.5)
		t += 0.5
		_heal()
		_tp(Vector3(r.c.x, r.c.y + 0.2, r.c.z))
		for e in d.mobs.get(r.id, []):
			if is_instance_valid(e) and e.alive and e != d.boss:
				e.take_damage(9999.0, g.player, Color.WHITE)
		if d.rooms_state[r.id] == "cleared":
			return true
	return false


func _clear(r: Dictionary) -> void:
	_heal()
	_tp(Vector3(r.c.x, r.c.y + 0.2, r.c.z))
	await _wait(0.6)
	if d.rooms_state[r.id] != "active":
		_fail("room %d (%s) did not wake" % [r.id, r.kind])
		return
	var bars: Array = d.kit.parts.barriers.get(r.id, [])
	if bars.is_empty() or not (bars[0].node as Node3D).visible:
		_fail("room %d: no barrier" % r.id)
	var n_mobs: int = d.mobs.get(r.id, []).size()
	var ok: bool = await _kill_room(r, 30.0)
	print("DTEST room %d %s: %d monsters first wave, %s" % [r.id, r.kind, n_mobs, "cleared" if ok else "NOT CLEARED"])
	if not ok:
		_fail("room %d not cleared" % r.id)
	if not bars.is_empty() and (bars[0].node as Node3D).visible:
		_fail("room %d: barrier still up" % r.id)


func _chest(r: Dictionary) -> void:
	var ch: Dictionary = d.kit.parts.chests.get(r.id, {})
	if ch.is_empty():
		return
	var node: Node3D = ch.node
	_tp((ch.pos as Vector3) + node.global_basis.z * 1.4 + Vector3(0, 0.2, 0))
	await _wait(0.3)
	var n0: int = g.pickups.size()
	if not d.interact():
		_fail("chest %d: interact failed (prompt '%s')" % [r.id, d.prompt()])
		return
	await _wait(0.8)
	if not d.opened.has(r.id):
		_fail("chest %d did not open" % r.id)
	print("DTEST chest %d (%s): %d weapons dropped, flasks hp %d mana %d" % [r.id, r.kind, g.pickups.size() - n0, d.flasks.hp, d.flasks.mana])


func _secret(r: Dictionary) -> void:
	for cid in d.kit.parts.loose.keys():
		var n: Node3D = d.kit.parts.loose[cid]
		var c: Dictionary = d.gen.cors[cid]
		if c.b != r.id and c.a != r.id:
			continue
		_tp(n.global_position - (c.dir as Vector3) * 2.0 + Vector3(0, 0.3, 0))
		_tp(d.gen.cor_point(c, maxf(0.5, (c.dir as Vector3).dot(n.global_position - (c.p0 as Vector3)) - 2.0)) + Vector3(0, 0.3, 0))
		await _wait(0.3)
		if not d.interact():
			_fail("secret wall %d: interact failed" % cid)
		await _wait(0.5)
		if d.kit.parts.loose.has(cid):
			_fail("secret wall %d still there" % cid)
		else:
			print("DTEST secret wall %d opened" % cid)


func _boss() -> void:
	var r: Dictionary = d.gen.rooms[d.gen.boss_room]
	_heal()
	_tp(Vector3(r.c.x, r.c.y + 0.2, r.c.z))
	await _wait(1.0)
	if d.boss == null:
		_fail("no boss")
		return
	var b := d.boss
	print("DTEST boss %s hp %d" % [d.boss_name, b.max_hp])
	# creatures resist some damage: hit until the boss is below 60 %
	for i in 20:
		if b.hp <= b.max_hp * 0.6:
			break
		b.take_damage(b.max_hp * 0.1, g.player, Color.WHITE)
	await _wait(0.5)
	if d.boss_phase != 2:
		_fail("boss phase 2 not reached (%d)" % d.boss_phase)
	await _kill_room(r, 4.0)
	for i in 30:
		if b.hp <= b.max_hp * 0.28:
			break
		b.take_damage(b.max_hp * 0.05, g.player, Color.WHITE)
	await _wait(0.5)
	if d.boss_phase != 3:
		_fail("boss phase 3 not reached (%d)" % d.boss_phase)
	# stand on a vent for a while: arena fire must burn
	var hurt := false
	for t in d.gen.traps:
		if t.kind == "vent":
			_heal()
			var hp0 := g.player.hp
			for i in int((float(t.period) + 1.0) * 60.0):
				await physics_frame
				if g.player.global_position.distance_to(t.p) > 0.8:
					_tp((t.p as Vector3) + Vector3(0, 0.3, 0))
				if g.player.hp < hp0 - 1.0:
					hurt = true
					break
			break
	print("DTEST boss vents: %s" % ("burn" if hurt else "NO HIT"))
	if not hurt:
		_fail("vents never hurt")
	var t := 0.0
	while b.alive and t < 10.0:
		_heal()
		b.take_damage(b.max_hp, g.player, Color.WHITE)
		await _wait(0.3)
		t += 0.3
	await _kill_room(r, 3.0)
	await _wait(1.5)
	print("DTEST boss dead=%s cleared=%s boss chest open=%s, %d items found" % [not b.alive, d.cleared, d.opened.has(r.id), d.stats.loot.size()])
	if not d.opened.has(r.id):
		_fail("boss chest not opened")
