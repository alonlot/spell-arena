extends SceneTree
## Headless pathfinding test. Walkers start at hard places and chase a stationary, immortal player:
##   castle  - outside the north and west walls, the player in the yard (they must find the gate)
##   village - behind the houses, the player on the square
##   bridge  - across the river (the bridge is the only way over)
##   woods   - the far side of the Whispering Woods (trees, bushes and rocks)
##   crypt, caves - the deepest rooms of two dungeons, the player in the start hall (corridors, doors)
##   spellwall - a 16 m wall raised by a spell (not in the mesh) between them and the player
##   crowd   - 44 knights, wizards and monsters around the castle (frame time and path queries)
## Per walker: arrived yes/no, time to arrive, time stuck (slower than 0.4 m/s while not there) and
## teleports (the old unstick tricks: relocate, poof). Arrived counts only walkers that got there
## on foot (no teleport). Ends with "PATH TEST DONE arrived=N/M stuck=S".
##   godot --headless --path . --fixed-fps 60 -s res://tools/path_test.gd [-- --only castle,crypt --secs 60 --seed 7 --dseed 11 --nonav]
## --nonav turns the navigation mesh off (the old steering) for a before/after comparison.

var main: Node
var g: Game
var only := ""
var secs := 60.0
var walkers: Array = []          # {e, name, arrived, t_arr, stuck, tp, last, win, ranged}
var total := 0
var arrived_n := 0
var stuck_sum := 0.0
var tp_sum := 0
var hold := Vector3.ZERO
var case_name := ""
var dseed := 11
const ZONE := 150.0


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	only = _arg(a, "--only", "")
	secs = float(_arg(a, "--secs", "60"))
	dseed = int(_arg(a, "--dseed", "11"))
	seed(int(_arg(a, "--seed", "7")))
	if a.has("--nonav"):
		ProjectSettings.set_setting("game/nav_off", true)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	_run()


func _arg(a: PackedStringArray, k: String, def: String) -> String:
	var i := a.find(k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else def


func _wait(sec: float) -> void:
	for i in maxi(1, int(sec * 60.0)):
		await physics_frame


func _nav() -> Object:
	return g.get("nav")


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	await _wait(0.2)
	g = Game.I
	g.start("practice")
	for a in g.actors.duplicate():
		if a is Enemy:
			(a as Enemy).remove_me = true
	await _wait(0.2)
	# wait for the navigation mesh (if there is one)
	var nv := _nav()
	if nv:
		var w0 := Time.get_ticks_msec()
		while not nv.call("valley_ready") and Time.get_ticks_msec() - w0 < 60000 and not ProjectSettings.get_setting("game/nav_off", false):
			await physics_frame
		print("PTEST navmesh ready=%s after %d ms (wall clock since start %d ms)" % [nv.call("valley_ready"), Time.get_ticks_msec() - w0, Time.get_ticks_msec() - t0])
	else:
		print("PTEST no navigation (old steering)")
	if _on("castle"):
		await _castle()
	if _on("village"):
		await _village()
	if _on("bridge"):
		await _bridge()
	if _on("woods"):
		await _woods()
	if _on("spellwall"):
		await _spellwall()
	if _on("crowd"):
		await _crowd()
	for id in ["crypt", "caves"]:
		if _on(id) or _on("dungeon"):
			await _one_dungeon(id)
	var caught = (load("res://scripts/actor.gd") as GDScript).get("falls_caught")
	print("PTEST falls through a dungeon floor caught: %s" % str(caught))
	print("PATH TEST DONE arrived=%d/%d stuck=%.1f teleports=%d (wall %d ms)" % [arrived_n, total, stuck_sum, tp_sum, Time.get_ticks_msec() - t0])
	quit(0)


func _on(c: String) -> bool:
	return only == "" or only.split(",").has(c)


## A free spot on the ground near (x, z): capsule room above it, nothing solid inside.
func _free(x: float, z: float, top := 40.0, max_r := 8.0) -> Vector3:
	var space := g.main.get_world_3d().direct_space_state
	var sh := CapsuleShape3D.new()
	sh.radius = 0.6
	sh.height = 1.9
	var r := 0.0
	while r <= max_r:
		var n := maxi(1, int(r * 4.0))
		for i in n:
			var a := TAU * i / n
			var px := x + cos(a) * r
			var pz := z + sin(a) * r
			var y := g.spells.ground_at(px, pz, top)
			if top < ZONE and y < TD.WATER_Y + 0.2:
				continue
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = sh
			q.transform = Transform3D(Basis(), Vector3(px, y + 1.1, pz))
			q.collision_mask = 1
			if space.intersect_shape(q, 1).is_empty():
				return Vector3(px, y + 0.05, pz)
		r += 0.5
	return Vector3(x, g.spells.ground_at(x, z, top), z)


func _valley_free(x: float, z: float) -> Vector3:
	return _free(x, z, TD.height_at(x, z) + 30.0)


func _spawn(kind: String, p: Vector3, nm: String, indoor := false) -> void:
	var o := {pos = p, tier = 1, team = 1}
	match kind:
		"knight":
			o.knight = true
		"wizard":
			o.kit = ["emberBolt"]
		_:
			o.creature = kind
			o.indoor = indoor
	var e := g.spawn_bot(o)
	e.global_position = p
	walkers.append({e = e, name = "%s/%s" % [case_name, nm], kind = kind, arrived = false, t_arr = 0.0, stuck = 0.0, tp = 0,
		last = p, win = [], ranged = kind in ["wizard", "skeleton_archer"], reach = 6.5 if kind == "wolf" else 3.4, start = p, trail = []})


## Runs the current walkers for at most `limit` seconds (all arrived ends it early), then reports.
func _go(limit: float, perf := false) -> void:
	var t := 0.0
	var dt := 1.0 / 60.0
	var tick := 0
	var nv := _nav()
	var q0 := int(nv.get("queries")) if nv else 0
	var times: Array = []
	var f0 := Time.get_ticks_usec()
	while t < limit:
		await physics_frame
		t += dt
		tick += 1
		times.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		var pl := g.player
		pl.global_position = hold
		pl.velocity = Vector3.ZERO
		pl.hp = pl.max_hp
		var all := true
		for w in walkers:
			var e: Enemy = w.e
			if not is_instance_valid(e) or not e.alive:
				continue
			e.invuln = 5.0
			e.target = pl
			e._target_t = 5.0
			if w.arrived:
				continue
			all = false
			var p := e.global_position
			if p.distance_to(w.last) > 4.0:
				w.tp += 1
			if (w.start as Vector3).y > ZONE and p.y < ZONE and (w.last as Vector3).y >= ZONE:
				print("PTEST %s FELL out of the dungeon at %s (vel %s)" % [w.name, (w.last as Vector3).snapped(Vector3.ONE * 0.1), e.velocity.snapped(Vector3.ONE * 0.1)])
				if OS.get_cmdline_user_args().has("--trace"):
					for qi in range(maxi(0, w.trail.size() - 150), w.trail.size(), 3):
						print("   ", w.trail[qi])
					print("   route ", e.get("route").pts if e.get("route") else "-")
			w.last = p
			var rt = e.get("route")
			w.trail.append([snappedf(t, 0.01), p.snapped(Vector3.ONE * 0.01), e.velocity.snapped(Vector3.ONE * 0.1), e.is_on_floor(), rt.pts.size() if rt else -1, rt.i if rt else -1])
			if w.trail.size() > 1200:
				w.trail.pop_front()
			# moving slower than 0.4 m/s over the last half second = stuck
			w.win.append(Vector2(p.x, p.z))
			if w.win.size() > 30:
				w.win.pop_front()
				if (w.win[-1] as Vector2).distance_to(w.win[0]) < 0.2:
					w.stuck += dt
			var hd := Vector2(p.x - hold.x, p.z - hold.z).length()
			var dy := absf(p.y - hold.y)
			var ok := false
			if w.ranged:
				ok = hd < 26.0 and tick % 10 == 0 and g.spells.line_of_sight(e.eye(), pl.center())
			else:
				ok = hd < float(w.reach) and dy < 2.2
			if ok:
				w.arrived = true
				w.t_arr = t
		if all and not perf:
			break
	if perf:
		var wall := (Time.get_ticks_usec() - f0) / 1e6
		times.sort()
		var avg := 0.0
		for x in times:
			avg += x
		avg /= maxf(1.0, times.size())
		var q1 := int(nv.get("queries")) if nv else 0
		print("PTEST %s perf: %d agents, physics frame avg %.2f ms, p95 %.2f ms, max %.2f ms; %d frames in %.1f s wall; path queries %d (%.1f per game second, %.2f per agent per s)" % [
			case_name, walkers.size(), avg, times[int(times.size() * 0.95)], times[-1], times.size(), wall, q1 - q0, (q1 - q0) / t, (q1 - q0) / t / walkers.size()])
		if nv and nv.has_method("stats_line"):
			print("PTEST %s nav: %s" % [case_name, nv.call("stats_line")])
	for w in walkers:
		total += 1
		var good: bool = w.arrived and w.tp == 0
		if good:
			arrived_n += 1
		stuck_sum += w.stuck
		tp_sum += w.tp
		var e: Enemy = w.e
		var at := e.global_position if is_instance_valid(e) else Vector3.ZERO
		print("PTEST %-22s %-9s arrived=%s time=%5.1f stuck=%5.1f tp=%d start=%s end=%s dist_left=%.1f" % [w.name, w.kind,
			"yes" if good else ("tp" if w.arrived else "no"), w.t_arr if w.arrived else limit, w.stuck, w.tp,
			(w.start as Vector3).snapped(Vector3.ONE * 0.1), at.snapped(Vector3.ONE * 0.1), Vector2(at.x - hold.x, at.z - hold.z).length()])
		if (not good or OS.get_cmdline_user_args().has("--traceall")) and OS.get_cmdline_user_args().has("--trace"):
			for qi in range(0, mini(w.trail.size(), 900), 15):
				print("   ", w.trail[qi])
		if is_instance_valid(e):
			e.remove_me = true
			e.alive = false
	walkers.clear()
	await _wait(0.1)


func _begin(nm: String, target: Vector3) -> void:
	case_name = nm
	hold = target
	g.player.global_position = hold
	print("PTEST == %s: target %s" % [nm, hold.snapped(Vector3.ONE * 0.1)])


func _castle() -> void:
	var c := TD.CASTLE
	_begin("castle", _free(c.x + 6.0, c.z + 10.0, c.ground + 3.0))
	_spawn("knight", _valley_free(c.x + 3.0, c.z - c.hd - 9.0), "north_knight")
	_spawn("skeleton", _valley_free(c.x - 6.0, c.z - c.hd - 9.0), "north_skel")
	_spawn("knight", _valley_free(c.x - c.hw - 9.0, c.z - 6.0), "west_knight")
	_spawn("wizard", _valley_free(c.x + c.hw + 10.0, c.z - c.hd + 4.0), "east_wizard")
	_spawn("ghoul", _valley_free(c.x + c.hw + 9.0, c.z + 2.0), "east_ghoul")
	await _go(secs)


func _village() -> void:
	var v := TD.VILLAGE
	_begin("village", _valley_free(v.x + 2.0, v.z - 1.5))
	var i := 0
	for deg in [15.0, 95.0, 220.0, 300.0]:
		var a := deg_to_rad(deg)
		var kind: String = "knight" if i % 2 == 0 else "skeleton"
		_spawn(kind, _valley_free(v.x + cos(a) * 21.5, v.z + sin(a) * 21.5), "behind_house%d" % i)
		i += 1
	await _go(secs)


func _bridge() -> void:
	var bz := TD.river_z(22.0)
	_begin("bridge", _valley_free(22.0, bz - 14.0))
	_spawn("knight", _valley_free(22.0, bz + 13.0), "south_knight")
	_spawn("skeleton", _valley_free(26.0, bz + 12.0), "south_skel")
	_spawn("wolf", _valley_free(16.0, TD.river_z(16.0) + 12.0), "south_wolf")
	await _go(secs)


func _woods() -> void:
	var f: Dictionary = TD.FORESTS[0]
	_begin("woods", _valley_free(f.x + 30.0, f.z + 4.0))
	_spawn("knight", _valley_free(f.x - 22.0, f.z), "far_knight")
	_spawn("skeleton", _valley_free(f.x - 18.0, f.z + 12.0), "far_skel")
	_spawn("knight", _valley_free(f.x - 10.0, f.z - 20.0), "far_knight2")
	await _go(secs)


## A wall raised by a spell (not in the navigation mesh) between the walkers and the player.
func _spellwall() -> void:
	var c := Vector3(-30.0, 0, -6.0)
	_begin("spellwall", _valley_free(c.x, c.z - 9.0))
	var preset: Dictionary = g.presets["stoneWall"]
	var e: Dictionary = (preset.effects[0] as Dictionary).duplicate()
	e.duration = 120.0
	e.hp = 99999.0
	e.length = 16.0
	var wp := Vector3(c.x, 0, c.z)
	wp.y = g.spells.ground_at(wp.x, wp.z, TD.height_at(wp.x, wp.z) + 5.0)
	g.spells.call("_add_wall_segment", e, {spell = preset, caster = g.player, dir = Vector3.FORWARD}, wp, 0.0, 16.0)
	await _wait(0.5)
	for w in g.spells.walls:
		print("PTEST spell wall at %s yaw %.2f length %.1f top %.1f" % [(w.pos as Vector3).snapped(Vector3.ONE * 0.1), w.yaw, w.length, (w.node as Node3D).global_position.y + (float(w.h) + float(w.sink)) * 0.5])
	_spawn("knight", _valley_free(c.x - 1.0, c.z + 7.0), "behind_wall_knight")
	_spawn("skeleton", _valley_free(c.x + 2.0, c.z + 8.0), "behind_wall_skel")
	await _go(secs)
	for w in g.spells.walls.duplicate():
		g.spells.call("_destroy_wall", w, true)


func _crowd() -> void:
	var c := TD.CASTLE
	_begin("crowd", _free(c.x - 4.0, c.z + 12.0, c.ground + 3.0))
	var kinds := ["knight", "knight", "wizard", "skeleton", "ghoul", "wolf", "skeleton_archer", "golem", "knight", "giant_spider", "treant"]
	for i in 44:
		var a := TAU * i / 44.0
		var r := 34.0 + (i % 3) * 7.0
		_spawn(kinds[i % kinds.size()], _valley_free(c.x + cos(a) * r, c.z + 6.0 + sin(a) * r * 0.8), "c%02d" % i)
	await _go(30.0, true)


func _one_dungeon(id: String) -> void:
	g.start("dungeon")
	for a in g.actors.duplicate():
		if a is Enemy:
			(a as Enemy).remove_me = true
	var d := g.dungeon
	d.d_open(id, dseed, 1)
	await _wait(1.0)
	var nv := _nav()
	if nv:
		var w0 := Time.get_ticks_msec()
		while not nv.call("ready_at", g.player.global_position) and Time.get_ticks_msec() - w0 < 20000 and not ProjectSettings.get_setting("game/nav_off", false):
			await physics_frame
		print("PTEST dungeon navmesh ready after %d ms" % (Time.get_ticks_msec() - w0))
	var gen := d.gen
	var sr: Dictionary = gen.rooms[gen.start_room]
	var top := float(sr.c.y) + 2.5
	_begin(id, _free(sr.c.x, sr.c.z, top))
	g.player.global_position = hold
	var order: Array = gen.rooms.duplicate()
	order.sort_custom(func(a, b): return int(a.depth) > int(b.depth))
	var n := 0
	for r in order:
		if r.kind == "secret" or r.id == gen.start_room:
			continue
		var p: Vector3 = r.c
		var kind: String = ["knight", "skeleton", "ghoul", "giant_spider"][n % 4]
		_spawn(kind, _free(p.x + 1.0, p.z, p.y + 2.5, 6.0), "room%d_d%d" % [r.id, r.depth], true)
		n += 1
		if n >= 4:
			break
	await _go(secs + 30.0)
	d.close()
