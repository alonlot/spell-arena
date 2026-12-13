extends SceneTree
## Headless test of the world reactions (world_react.gd, world_fire.gd, world_terrain.gd). Casts real
## spell effects through the spell engine and checks each reaction and its effect:
##   fire at trees (they burn, spread a little, hurt a dummy, char), the cap on burning things,
##   water puts fire out, ice freezes the river (a dummy stands on it; fire melts it and it falls in),
##   lightning in water shocks the swimmers and a wet dummy on the bank, earth raises a climbable rock
##   (a dummy stands on its top; nav blockers), an earth wall gets steps, wind fans a fire, the combos
##   (shatter, wet + ice, doused), a new match puts the world back, and ms per frame with 30 burning
##   things, 3 ice discs and 5 rocks.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/world_test.gd -- --start practice --quality 1
## Network (no --fixed-fps: both sides must run in real time; start the host first; the client joins a
## match that runs already, then sees more changes):
##   godot --headless --path . -s res://tools/world_test.gd -- --host coop --port 7866 --wnet host --quality 1
##   godot --headless --path . -s res://tools/world_test.gd -- --join 127.0.0.1 --port 7866 --wnet client --quality 1
## Prints WORLDTEST lines, then "WORLD TEST DONE pass=N fail=M" (or "WNET <role> PASS/FAIL ...").

var main: Node
var g: Game
var W                      # world_react.gd
var passes := 0
var fails := 0
var role := ""


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	if a.has("--wnet"):
		role = a[a.find("--wnet") + 1]
	_run.call_deferred()


func check(name: String, ok: bool, info := "") -> void:
	if ok:
		passes += 1
	else:
		fails += 1
	print("WORLDTEST %s %s %s" % [name, "PASS" if ok else "FAIL", info])


func wait(n: int) -> void:
	for i in n:
		await physics_frame


## Waits about sec seconds of game time.
func wait_s(sec: float) -> void:
	await wait(ceili(sec * Engine.physics_ticks_per_second))


func ground(x: float, z: float) -> Vector3:
	return Vector3(x, g.spells.ground_at(x, z, TD.height_at(x, z) + 30.0), z)


## Runs one effect of an element through the spell engine, aimed from `from` at `at`.
func cast(element: String, e: Dictionary, at: Vector3, from := Vector3.INF, caster: Actor = null) -> void:
	if caster == null:
		caster = g.player
	if from == Vector3.INF:
		from = at + Vector3(0, 6, 8)
	var spell := {"name": "Test " + element, "element": element, "colors": SpellRulesColors.of(element), "effects": [e]}
	var dir := (at - from).normalized()
	var ctx := {caster = caster, spell = spell, team = caster.team, depth = 1, root = false, pos = from, dir = dir, point = at,
		target = null, hit_actor = null}
	g.spells.exec(e, ctx)


class SpellRulesColors:
	static func of(el: String) -> Array:
		var R = load("res://scripts/spell_rules.gd")
		return R.ELEMENT_COLORS.get(el, ["#ffffff", "#ffffff"])


func dummy(p: Vector3) -> Enemy:
	var d := g.spawn_bot({pos = p, dummy = true})
	d.home = Vector3.ZERO
	return d


## The tree with the most trees close around it near (x, z).
func pick_tree(x: float, z: float, any := false) -> int:
	var fo: Foliage = g.foliage
	var best := -1
	var best_n := -1
	for i in fo.plants_near(Vector3(x, TD.height_at(x, z), z), 18.0):
		if fo.plants[i].kind != "tree" or (not any and (W.fire.done.has(i) or W.fire.burning.has(i))):
			continue
		var n := 0
		for j in fo.plants_near(fo.plants[i].pos, 6.5):
			if fo.plants[j].kind == "tree":
				n += 1
		if n > best_n:
			best_n = n
			best = i
	return best


## River points with deep water (away from the bridge).
func river_points() -> Array:
	var out: Array = []
	for x in [24.0, 36.0, 66.0, -30.0, -44.0, 12.0]:
		var p := Vector3(x, TD.WATER_Y, TD.river_z(x))
		if TD.height_at(p.x, p.z) < TD.WATER_Y - 1.4:
			out.append(p)
	return out


## Flat open ground (no structure, no water) near (x, z).
func open_ground(x: float, z: float) -> Vector3:
	for k in 40:
		var a := k * 2.4
		var r := k * 1.5
		var px := x + cos(a) * r
		var pz := z + sin(a) * r
		var h := TD.height_at(px, pz)
		if h > TD.WATER_Y + 0.6 and TD.slope_at(px, pz) < 0.12 and not Structures.blocked(px, pz, 3.0):
			# terrain only (not a ray): the same answer before and after spells changed the ground
			var gp := Vector3(px, h, pz)
			var clear := true
			for i in g.foliage.plants_near(gp, 4.0):
				if g.foliage.plants[i].kind in ["tree", "bush"]:
					clear = false
			if clear:
				return gp
	return Vector3(x, TD.height_at(x, z), z)


func _run() -> void:
	await wait(5)
	g = Game.I
	W = g.spells.world
	if role == "host":
		await _net_host()
		return
	if role == "client":
		await _net_client()
		return
	g.player.practice_immortal = true
	await _test_fire()
	await _test_ice()
	await _test_lightning()
	await _test_earth()
	await _test_wind()
	await _test_combos()
	await _test_reset()
	await _perf()
	print("WORLD TEST DONE pass=%d fail=%d" % [passes, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- fire
func _test_fire() -> void:
	var tid := pick_tree(5.0, 74.0)
	check("tree_found", tid >= 0, "id=%d" % tid)
	if tid < 0:
		return
	var tp: Vector3 = g.foliage.plants[tid].pos
	g.player.global_position = ground(tp.x + 14.0, tp.z + 10.0)
	var d := dummy(ground(tp.x + 0.9, tp.z + 0.4))
	await wait(3)
	var hp0 := d.hp
	cast("fire", {"type": "explosion", "radius": 2.5, "damage": 0, "knockback": 0}, tp + Vector3(0, 0.5, 0))
	await wait(2)
	check("fire_ignites_tree", W.fire.is_burning(tid), "burning=%d" % W.fire.count())
	await wait_s(4)
	check("fire_hurts_actor", d.hp < hp0 and (d.has_status("burn") or d.hp < hp0 - 5.0), "hp %.0f -> %.0f" % [hp0, d.hp])
	await wait_s(10)
	var ign := int(W.stats.get("ignited", 0))
	check("fire_spreads", ign >= 2, "ignited=%d burning=%d" % [ign, W.fire.count()])
	check("fire_capped", W.fire.count() <= 36, "burning=%d" % W.fire.count())
	await wait_s(6)
	check("tree_charred", W.fire.charred.has(tid) and W.fire.done.has(tid), "charred=%d scorch=%d" % [W.fire.charred.size(), W.fire.scorch.size()])
	# water puts the rest out
	var burning_ids: Array = W.fire.burning.keys()
	if burning_ids.is_empty():
		var t2 := pick_tree(tp.x + 8.0, tp.z)
		W.fire.ignite(t2)
		await wait(10)
		burning_ids = W.fire.burning.keys()
	var bid: int = burning_ids[0]
	var bp: Vector3 = W.fire.burning[bid].pos
	var dz := int(W.stats.get("doused", 0))
	cast("water", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, bp + Vector3(0, 0.5, 0))
	await wait(2)
	check("water_douses_fire", not W.fire.is_burning(bid) and int(W.stats.get("doused", 0)) > dz, "doused=%d" % int(W.stats.get("doused", 0)))
	# the hard cap: fire everywhere in the woods at once
	for k in 40:
		var a := k * 0.7
		W.fire.ignite_area(Vector3(-72.0 + cos(a) * k * 0.7, 0, -30.0 + sin(a) * k * 0.7) + Vector3(0, TD.height_at(-72.0 + cos(a) * k * 0.7, -30.0 + sin(a) * k * 0.7), 0), 4.0)
	await wait(2)
	check("burning_hard_cap", W.fire.count() <= 36 and W.fire.count() >= 20, "burning=%d" % W.fire.count())
	if is_instance_valid(d):   # the fire can burn the dummy down first
		d.queue_free()
	g.actors.erase(d)


# ---------------------------------------------------------------- ice
func _test_ice() -> void:
	var rp: Array = river_points()
	check("river_found", rp.size() >= 3, "%d points" % rp.size())
	var p: Vector3 = rp[0]
	g.player.global_position = ground(p.x + 3.0, p.z - 12.0)
	var bed := Vector3(p.x, TD.height_at(p.x, p.z), p.z)
	cast("ice", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, bed)
	await wait(2)
	var disc: Dictionary = W.land.ice_at(p)
	check("ice_freezes_river", not disc.is_empty(), "discs=%d" % W.land.ice.size())
	# an ice missile flying at the water splashes on the surface and freezes it there
	var p2: Vector3 = rp[1]
	cast("ice", {"type": "projectile", "speed": 40, "size": 0.5, "damage": 5, "lifetime": 3}, Vector3(p2.x, TD.WATER_Y - 2.0, p2.z),
		Vector3(p2.x, TD.WATER_Y + 4.0, p2.z + 6.0))
	await wait(20)
	check("ice_missile_on_water", not W.land.ice_at(p2).is_empty(), "discs=%d" % W.land.ice.size())
	# a dummy dropped on the ice stands on it
	var d := dummy(Vector3(p.x + 0.5, TD.WATER_Y + 1.5, p.z))
	await wait(45)
	var y := d.global_position.y
	check("stand_on_ice", absf(y - (TD.WATER_Y + 0.1)) < 0.25 and not d.swimming and d.is_on_floor(), "y=%.2f water=%.2f swim=%s" % [y, TD.WATER_Y, d.swimming])
	# fire melts it: it breaks and the dummy falls in
	cast("fire", {"type": "explosion", "radius": 2.0, "damage": 0, "knockback": 0}, Vector3(p.x - 1.5, TD.WATER_Y + 0.2, p.z))
	await wait_s(3)
	check("fire_melts_ice", W.land.ice_at(p).is_empty(), "discs=%d" % W.land.ice.size())
	check("falls_in_water", d.global_position.y < TD.WATER_Y - 0.3, "y=%.2f swim=%s" % [d.global_position.y, d.swimming])
	d.queue_free()
	g.actors.erase(d)


# ---------------------------------------------------------------- lightning
func _test_lightning() -> void:
	var rp: Array = river_points()
	var p: Vector3 = rp[2]
	g.player.global_position = ground(p.x + 4.0, p.z - 14.0)
	var s1 := dummy(Vector3(p.x - 2.0, TD.WATER_Y - 1.2, p.z))
	var s2 := dummy(Vector3(p.x + 2.5, TD.WATER_Y - 1.2, p.z + 1.0))
	# a dummy on dry ground near the water, soaked by a water spell
	var bank := p
	for k in 40:
		var q := Vector3(p.x, 0, p.z - 3.0 - k * 0.5)
		if TD.height_at(q.x, q.z) > TD.WATER_Y + 0.25:
			bank = ground(q.x, q.z)
			break
	var s3 := dummy(bank)
	await wait(20)
	check("dummies_in_water", W.in_water(s1) and W.in_water(s2) and not W.in_water(s3), "y1=%.2f y3=%.2f" % [s1.global_position.y, s3.global_position.y])
	cast("water", {"type": "explosion", "radius": 1.5, "damage": 2, "knockback": 0}, s3.center())
	await wait(2)
	check("water_makes_wet", W.is_wet(s3), "")
	var h1 := s1.hp
	var h2 := s2.hp
	var h3 := s3.hp
	var c0 := int(W.stats.get("conducted", 0))
	var water_spot := Vector3(p.x + 6.0, TD.height_at(p.x + 6.0, p.z), p.z)
	if TD.height_at(water_spot.x, water_spot.z) > TD.WATER_Y - 0.2:
		water_spot = Vector3(p.x, TD.height_at(p.x, p.z + 1.5), p.z + 1.5)
	cast("lightning", {"type": "explosion", "radius": 1.0, "damage": 20, "knockback": 0}, water_spot)
	await wait(4)
	var dist := s3.center().distance_to(s1.center())
	check("lightning_shocks_water", s1.hp < h1 and s2.hp < h2, "hp %.0f->%.0f, %.0f->%.0f" % [h1, s1.hp, h2, s2.hp])
	check("lightning_chains_wet", s3.hp < h3 or dist > 7.0, "wet hp %.0f->%.0f (%.1f m from a swimmer)" % [h3, s3.hp, dist])
	check("conducted_count", int(W.stats.get("conducted", 0)) - c0 >= 2, "conducted=%d" % (int(W.stats.get("conducted", 0)) - c0))
	# a lightning bolt on a wet target: +50% and "Conducted!"
	await wait(10)
	var hb := s3.hp
	cast("lightning", {"type": "projectile", "speed": 60, "size": 0.3, "damage": 10, "knockback": 0}, s3.center(), s3.center() + Vector3(0, 1, 6))
	await wait(10)
	check("wet_lightning_bonus", hb - s3.hp >= 14.0, "dealt %.1f (base 10)" % (hb - s3.hp))
	for d in [s1, s2, s3]:
		d.queue_free()
		g.actors.erase(d)


# ---------------------------------------------------------------- earth
func _test_earth() -> void:
	var gp := open_ground(-16.0, 30.0)
	g.player.global_position = gp + Vector3(0, 0.5, 9.0)
	await wait(3)
	var r0: int = W.land.rocks.size()
	cast("earth", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, gp + Vector3(0, 0.2, 0), gp + Vector3(0, 3, 9))
	await wait(20)
	check("earth_raises_rock", W.land.rocks.size() == r0 + 1, "rocks=%d at %s (ground %.2f)" % [W.land.rocks.size(), gp, TD.height_at(gp.x, gp.z)])
	if W.land.rocks.is_empty():
		return
	var rk: Dictionary = W.land.rocks.back()
	var top := float(rk.blocks[0][3])
	check("rock_steps", rk.blocks.size() >= 2 and float(rk.blocks[1][3]) < top - 0.5 and top - float(rk.blocks[1][3]) <= 1.4,
		"blocks=%d top=%.2f step=%.2f" % [rk.blocks.size(), top - gp.y, float(rk.blocks[1][3]) - gp.y])
	check("rock_nav_blockers", W.blockers.size() >= 2, "blockers=%d" % W.blockers.size())
	var d := dummy(Vector3(rk.blocks[0][0], top + 1.5, rk.blocks[0][1]))
	await wait(40)
	check("stand_on_rock", absf(d.global_position.y - top) < 0.35 and d.is_on_floor(), "y=%.2f top=%.2f" % [d.global_position.y, top])
	# an earth wall gets steps on the caster's side
	var wp := open_ground(-28.0, 33.0)
	var r1: int = W.land.rocks.size()
	g.player.global_position = wp + Vector3(0, 0.5, 8.0)
	await wait(2)
	cast("earth", {"type": "wall", "length": 6, "height": 3, "duration": 8, "at": "aim"}, wp, wp + Vector3(0, 1.6, 8.0))
	await wait(15)
	check("earth_wall_steps", W.land.rocks.size() == r1 + 1, "rocks=%d" % W.land.rocks.size())
	# it crumbles after its time
	var first: Dictionary = W.land.rocks[0]
	first.life = float(first.t) + 0.1
	await wait_s(2.0)
	check("rock_crumbles", W.land.rocks.size() <= r1, "rocks=%d dying=%.2f t=%.2f life=%.2f" % [W.land.rocks.size(), float(first.dying), float(first.t), float(first.life)])
	d.queue_free()
	g.actors.erase(d)


# ---------------------------------------------------------------- wind
func _test_wind() -> void:
	var tid := pick_tree(-72.0, -40.0)
	if tid < 0:
		tid = pick_tree(86.0, -78.0)
	var tp: Vector3 = g.foliage.plants[tid].pos
	g.player.global_position = ground(tp.x + 12.0, tp.z + 12.0)
	W.fire.douse(tp, 40.0, false)
	await wait(2)
	W.fire.ignite(tid, 0, {left = 2})
	await wait_s(4)
	var n0 := int(W.stats.get("ignited", 0))
	cast("wind", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, tp + Vector3(0, 1, 0), tp + Vector3(-6, 2, 0))
	await wait(3)
	check("wind_fans_fire", int(W.stats.get("ignited", 0)) > n0 and int(W.stats.get("fanned", 0)) >= 1,
		"ignited %d -> %d" % [n0, int(W.stats.get("ignited", 0))])
	# wind turns a foe's missile aside
	var foe := dummy(ground(tp.x + 20.0, tp.z))
	foe.team = 1
	await wait(2)
	var from := g.player.center() + Vector3(0, 0, 10)
	cast("arcane", {"type": "projectile", "speed": 10, "size": 0.3, "damage": 5, "lifetime": 3}, g.player.center(), from, foe)
	await wait(1)
	var pr: Dictionary = g.spells.projectiles.back() if not g.spells.projectiles.is_empty() else {}
	var v0: Vector3 = pr.get("vel", Vector3.ZERO)
	cast("wind", {"type": "explosion", "radius": 3.0, "damage": 0, "knockback": 0}, pr.get("pos", from), g.player.center() + Vector3(-5, 0, 0))
	check("wind_turns_missile", not pr.is_empty() and (pr.vel as Vector3).angle_to(v0) > 0.3, "")
	foe.queue_free()
	g.actors.erase(foe)


# ---------------------------------------------------------------- combos
func _test_combos() -> void:
	var gp := open_ground(30.0, 40.0)
	g.player.global_position = gp + Vector3(0, 0.5, 8.0)
	var d := dummy(gp)
	await wait(5)
	# frozen + earth = shatter
	d.apply_status({type = "freeze", duration = 3.0, strength = 1.0}, null)
	var h0 := d.hp
	cast("earth", {"type": "projectile", "speed": 50, "size": 0.4, "damage": 12, "knockback": 0}, d.center(), d.center() + Vector3(0, 1, 7))
	await wait(10)
	check("shatter", int(W.stats.get("shattered", 0)) >= 1 and h0 - d.hp >= 20.0 and not d.has_status("freeze"), "dealt %.1f (base 12)" % (h0 - d.hp))
	# wet + ice = frozen
	cast("water", {"type": "explosion", "radius": 1.5, "damage": 1, "knockback": 0}, d.center())
	await wait(2)
	cast("ice", {"type": "projectile", "speed": 50, "size": 0.4, "damage": 6, "knockback": 0}, d.center(), d.center() + Vector3(0, 1, 7))
	await wait(10)
	check("wet_ice_freezes", d.has_status("freeze") and not W.is_wet(d), "frozen=%s" % d.has_status("freeze"))
	# burning + water = doused
	await wait_s(1.7)
	d.apply_status({type = "burn", duration = 3.0, strength = 0.5}, null)
	cast("water", {"type": "projectile", "speed": 50, "size": 0.4, "damage": 3, "knockback": 0}, d.center(), d.center() + Vector3(0, 1, 7))
	await wait(10)
	check("water_douses_burning", not d.has_status("burn"), "")
	# poison + fire = ignite burst
	await wait(10)
	W.unwet(d)
	d.apply_status({type = "poison", duration = 3.0, strength = 0.5}, null)
	cast("fire", {"type": "projectile", "speed": 50, "size": 0.4, "damage": 8, "knockback": 0}, d.center(), d.center() + Vector3(0, 1, 7))
	await wait(10)
	check("poison_fire_ignites", int(W.stats.get("ignite_burst", 0)) >= 1, "")
	check("text_pops", int(W.stats.get("pop_Shatter!", 0)) >= 1 and int(W.stats.get("pop_Frozen!", 0)) >= 1, str(W.stats.keys().filter(func(k): return str(k).begins_with("pop_"))))
	d.queue_free()
	g.actors.erase(d)


# ---------------------------------------------------------------- a new match
func _test_reset() -> void:
	var hidden: int = W.fire.hidden.size()
	g.start("practice")
	await wait(3)
	check("reset_world", W.fire.count() == 0 and W.fire.hidden.is_empty() and W.land.ice.is_empty() and W.land.rocks.is_empty() \
		and W.fire.charred.is_empty() and W.fire.scorch.is_empty(), "had %d hidden plants" % hidden)


# ---------------------------------------------------------------- performance
func _frame_ms(n: int) -> float:
	await wait(5)
	var t0 := Time.get_ticks_usec()
	await wait(n)
	return (Time.get_ticks_usec() - t0) / 1000.0 / n


func _perf() -> void:
	g.player.global_position = ground(10.0, 60.0)
	var base: float = await _frame_ms(120)
	# 30 burning things in the southern forest, 3 ice discs, 5 rocks
	var n := 0
	for i in g.foliage.plants_near(Vector3(5.0, TD.height_at(5.0, 80.0), 80.0), 30.0):
		if n >= 30:
			break
		if g.foliage.plants[i].kind in ["tree", "bush"] and W.fire.ignite(i, Fire.MAX_GEN, {left = 99}):
			n += 1
	var rp: Array = river_points()
	for k in 3:
		W.land.freeze(rp[k], 4.0)
	for k in 5:
		var gp := open_ground(-20.0 - k * 9.0, 0.0)
		W.land.raise([[gp.x, gp.z, 1.3, gp.y + 2.1, gp.y - 1.0], [gp.x + 1.7, gp.z, 0.8, gp.y + 1.0, gp.y - 1.0]])
	await wait(30)
	var loaded: float = await _frame_ms(150)
	# the world tick alone
	W.set_physics_process(false)
	var t0 := Time.get_ticks_usec()
	for k in 60:
		W._physics_process(1.0 / 30.0)
	var tick_ms := (Time.get_ticks_usec() - t0) / 1000.0 / 60.0
	W.set_physics_process(true)
	print("WORLDTEST perf: frame %.2f ms empty, %.2f ms with %d burning, %d ice, %d rocks; world tick %.3f ms" % [base, loaded,
		W.fire.count(), W.land.ice.size(), W.land.rocks.size(), tick_ms])
	check("perf", W.fire.count() >= 25 and tick_ms < 2.0, "tick %.3f ms" % tick_ms)


const Fire := preload("res://scripts/world_fire.gd")


# ---------------------------------------------------------------- network
## The host starts a match alone, burns a tree, freezes the river and raises a rock; a client joins
## (it gets the whole state), then the host makes more (sent live). Each side prints what it has; the
## client checks it sees all of it.
func _plan() -> Dictionary:
	var rp: Array = river_points()
	return {tree_a = pick_tree(5.0, 74.0, true), tree_b = pick_tree(-72.0, -40.0, true), ice_a = rp[0], ice_b = rp[1],
		rock_a = open_ground(-16.0, 30.0), rock_b = open_ground(-28.0, 33.0)}


func _net_host() -> void:
	var mp: MP = g.mp
	while mp.phase != "lobby":
		await wait(5)
	mp.start_match(true)
	await wait(30)
	g.player.practice_immortal = true
	var pl := _plan()
	g.player.global_position = ground(-10.0, 20.0)
	var tp: Vector3 = g.foliage.plants[pl.tree_a].pos
	cast("fire", {"type": "explosion", "radius": 2.0, "damage": 0, "knockback": 0}, tp + Vector3(0, 0.5, 0))
	var ia: Vector3 = pl.ice_a
	cast("ice", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, Vector3(ia.x, TD.height_at(ia.x, ia.z), ia.z))
	var ra: Vector3 = pl.rock_a
	cast("earth", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, ra + Vector3(0, 0.2, 0), ra + Vector3(0, 3, 9))
	await wait(10)
	for d in W.land.ice:
		d.life = 90.0
	for d in W.land.rocks:
		d.life = 90.0
	print("WNET host: before join burning=%d ice=%d rocks=%d" % [W.fire.count(), W.land.ice.size(), W.land.rocks.size()])
	var waited := 0
	while mp.peers.is_empty() and waited < 60 * 90:
		await wait(15)
		waited += 15
	if mp.peers.is_empty():
		print("WNET host FAIL: no client joined")
		quit(1)
		return
	await wait_s(3)
	# live changes
	var tb: Vector3 = g.foliage.plants[pl.tree_b].pos
	W.fire.douse(tb, 30.0, false)
	cast("fire", {"type": "explosion", "radius": 2.0, "damage": 0, "knockback": 0}, tb + Vector3(0, 0.5, 0))
	var ib: Vector3 = pl.ice_b
	cast("ice", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, Vector3(ib.x, TD.height_at(ib.x, ib.z), ib.z))
	var rb: Vector3 = pl.rock_b
	g.player.global_position = rb + Vector3(0, 0.5, 12.0)
	await wait(35)
	cast("earth", {"type": "explosion", "radius": 4.0, "damage": 0, "knockback": 0}, rb + Vector3(0, 0.2, 0), rb + Vector3(0, 3, 9))
	await wait(10)
	for d in W.land.ice:
		d.life = maxf(d.life, 60.0)
	for d in W.land.rocks:
		d.life = maxf(d.life, 60.0)
	var ok: bool = (W.fire.is_burning(pl.tree_a) or W.fire.done.has(pl.tree_a)) and W.fire.is_burning(pl.tree_b) \
		and W.land.ice.size() >= 2 and W.land.rocks.size() >= 2
	print("WNET host: burning=%d done=%d ice=%d rocks=%d scorch=%d" % [W.fire.count(), W.fire.done.size(), W.land.ice.size(),
		W.land.rocks.size(), W.fire.scorch.size()])
	print("WNET host %s" % ("PASS" if ok else "FAIL: host world incomplete"))
	# stay a while so the client can check and leave
	waited = 0
	while not mp.peers.is_empty() and waited < 60 * 40:
		await wait(15)
		waited += 15
	quit(0 if ok else 1)


func _net_client() -> void:
	var mp: MP = g.mp
	var waited := 0
	while mp.phase != "game" and waited < 60 * 120:
		await wait(10)
		waited += 10
	if mp.phase != "game":
		print("WNET client FAIL: never in a match")
		quit(1)
		return
	await wait_s(2)
	var pl := _plan()
	var late: bool = (W.fire.is_burning(pl.tree_a) or W.fire.done.has(pl.tree_a)) and not W.land.ice_at(pl.ice_a).is_empty() \
		and _rock_near(pl.rock_a)
	print("WNET client: on join burning=%d done=%d ice=%d rocks=%d (late join state %s)" % [W.fire.count(), W.fire.done.size(),
		W.land.ice.size(), W.land.rocks.size(), "ok" if late else "MISSING"])
	waited = 0
	while waited < 60 * 25 and not (W.fire.is_burning(pl.tree_b) and not W.land.ice_at(pl.ice_b).is_empty() and _rock_near(pl.rock_b)):
		await wait(10)
		waited += 10
	var live: bool = W.fire.is_burning(pl.tree_b) and not W.land.ice_at(pl.ice_b).is_empty() and _rock_near(pl.rock_b)
	# the ice has real collision here too: my wizard stands on it
	var ia: Vector3 = pl.ice_a
	g.player.global_position = Vector3(ia.x, TD.WATER_Y + 1.2, ia.z)
	g.player.velocity = Vector3.ZERO
	await wait(40)
	var on_ice := absf(g.player.global_position.y - (TD.WATER_Y + 0.1)) < 0.3
	print("WNET client: live burning=%d ice=%d rocks=%d scorch=%d pops=%d, player y=%.2f" % [W.fire.count(), W.land.ice.size(),
		W.land.rocks.size(), W.fire.scorch.size(), W._pops.size(), g.player.global_position.y])
	var ok := late and live and on_ice
	print("WNET client %s" % ("PASS" if ok else "FAIL: late=%s live=%s on_ice=%s" % [late, live, on_ice]))
	mp.leave()
	await wait(10)
	quit(0 if ok else 1)


func _rock_near(p: Vector3) -> bool:
	for d in W.land.rocks:
		if Vector2(d.pos.x - p.x, d.pos.z - p.z).length() < 3.0:
			return true
	return false
