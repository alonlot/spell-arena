extends SceneTree
## Headless test of SPELLS3: the grab effect (telekinesis, grab.gd), summons in their spell's element
## (element_ally.gd, creature_ai.gd) and the reflecting shield against beams, chains and blasts (spells.gd).
##   grab: pull, hold, throw (a slam hurts, clamped); a weapon on the ground ends in the hand; no grab through a wall;
##   a boss barely moves; a friend is not taken; a fake "grabbable" item with a drag-only rule moves at most its
##   max distance and never to the hand; an item whose rule refuses (a flag at home) stays.
##   element summons: fire wraiths burn their foe and set off the poison + fire combo; lightning wraiths conduct
##   through a wet foe; fire spirits (the new wisp creature) shoot fire bolts; the ally keeps its team ring.
##   reflect: a beam comes back to its caster and drains the shield; a chain jumps back; a blast is only absorbed.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/spells3_test.gd -- --start practice --quality 1
## Network (start the host first; both in real time):
##   godot --headless --path . -s res://tools/spells3_test.gd -- --host coop --port 7933 --s3net host --quality 1
##   godot --headless --path . -s res://tools/spells3_test.gd -- --join 127.0.0.1 --port 7933 --s3net client --quality 1
## Prints S3TEST lines, then "SPELLS3 TEST DONE pass=N fail=M" (network: "S3NET <role> PASS/FAIL ...").
## Screenshots (fire spirits fighting, a held foe on the tether, a beam sent back by a shield), with xvfb-run:
##   godot --path . --resolution 960x540 --fixed-fps 30 -s res://tools/spells3_test.gd -- --start practice --s3net shot --out /abs/prefix

var main: Node
var g: Game
var passes := 0
var fails := 0
var role := ""
var base := Vector3.ZERO


## A stand-in for the CTF flag: a drag-only item (at most 6 m per grab, never into the hand), or one that refuses.
class FakeFlag extends Node3D:
	var allowed := true
	var moves := 0

	func grab_rule(_caster) -> Dictionary:
		return {allowed = allowed, max_distance = 6.0, to_hand = false, net = "host"}

	func grab_to(pos: Vector3) -> void:
		global_position = pos
		moves += 1


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	if a.has("--s3net"):
		role = a[a.find("--s3net") + 1]
	_run.call_deferred()


func check(name: String, ok: bool, info := "") -> void:
	if ok:
		passes += 1
	else:
		fails += 1
	print("S3TEST %s %s %s" % [name, "PASS" if ok else "FAIL", info])


func wait(n: int) -> void:
	for i in n:
		await physics_frame


func wait_s(sec: float) -> void:
	await wait(ceili(sec * Engine.physics_ticks_per_second))


func ground(x: float, z: float) -> Vector3:
	return Vector3(x, g.spells.ground_at(x, z, TD.height_at(x, z) + 30.0), z)


## Flat open ground near (x, z) with nothing standing on it.
func open_ground(x: float, z: float) -> Vector3:
	for k in 60:
		var a := k * 2.4
		var r := k * 1.5
		var px := x + cos(a) * r
		var pz := z + sin(a) * r
		var ok := true
		for dx in [-14.0, 0.0, 14.0]:
			for dz in [-24.0, -12.0, 0.0, 10.0]:
				var h := TD.height_at(px + dx, pz + dz)
				if h < TD.WATER_Y + 0.6 or TD.slope_at(px + dx, pz + dz) > 0.1 or Structures.blocked(px + dx, pz + dz, 3.0):
					ok = false
		if ok:
			return ground(px, pz)
	return ground(x, z)


func clear_enemies() -> void:
	for a in g.actors.duplicate():
		if a is Enemy:
			(a as Enemy).remove_me = true
			(a as Enemy).alive = false
	g.spells.clear()
	await wait(3)


## The player stands at p and looks at q.
func stand(p: Vector3, q: Vector3) -> void:
	g.player.global_position = p
	g.player.velocity = Vector3.ZERO
	var eye := p + Vector3(0, g.player.height * 0.92, 0)
	var d := q - eye
	g.player.yaw = atan2(-d.x, -d.z)
	g.player.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func spell_of(element: String, effects: Array) -> Dictionary:
	var R = load("res://scripts/spell_rules.gd")
	return R.normalize_spell({"name": "Test " + element, "element": element, "effects": effects})


## The player casts the spell's first effect with its real aim (root, like a spoken spell).
func cast_player(sp: Dictionary) -> void:
	var aim: Dictionary = g.player.get_aim()
	var ctx := {caster = g.player, spell = sp, team = g.player.team, depth = 1, root = true,
		pos = aim.origin, dir = aim.dir, point = aim.point, target = aim.target, hit_actor = null}
	g.spells.exec(sp.effects[0], ctx)


## Another actor casts an effect from `from` toward `at` (not root: the aim stays as given).
func cast_from(caster: Actor, e: Dictionary, element: String, from: Vector3, at: Vector3) -> void:
	var R = load("res://scripts/spell_rules.gd")
	var sp := {"name": "Foe " + element, "element": element, "colors": R.ELEMENT_COLORS[element], "effects": [e]}
	var ctx := {caster = caster, spell = sp, team = caster.team, depth = 1, root = false, pos = from, dir = (at - from).normalized(),
		point = at, target = null, hit_actor = null}
	g.spells.exec(e, ctx)


func creature(kind: String, p: Vector3, team := 1, extra := {}) -> Enemy:
	var o := {pos = p, tier = 0, creature = kind, team = team}
	o.merge(extra)
	var e := g.spawn_bot(o)
	return e


func hold_still(e: Actor, t := 3.0) -> void:
	e.apply_status({type = "stun", duration = t, strength = 1.0}, null)


func _run() -> void:
	await wait(5)
	g = Game.I
	if role == "host":
		await _net_host()
		return
	if role == "client":
		await _net_client()
		return
	if role == "shot":
		await _shots()
		return
	g.player.practice_immortal = true
	base = open_ground(40.0, 60.0)
	print("S3TEST ground at ", base.snapped(Vector3.ONE * 0.1))
	await _test_pull()
	await _test_hold()
	await _test_throw()
	await _test_weapon()
	await _test_wall()
	await _test_boss()
	await _test_ally()
	await _test_items()
	await _test_summons()
	await _test_reflect()
	print("SPELLS3 TEST DONE pass=%d fail=%d" % [passes, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- grab
func _test_pull() -> void:
	await clear_enemies()
	var w := creature("wolf", ground(base.x, base.z - 14.0))
	await wait(3)
	hold_still(w)
	stand(base, w.center())
	await wait(2)
	var d0 := w.global_position.distance_to(g.player.global_position)
	var n0 := int(g.spells.grab.stats.get("actor_grabs", 0))
	cast_player(spell_of("arcane", [{"type": "grab", "mode": "pull", "range": 25, "strength": 0.7}]))
	await wait_s(1.6)
	var d1 := w.global_position.distance_to(g.player.global_position)
	check("grab_pull_takes_actor", int(g.spells.grab.stats.get("actor_grabs", 0)) == n0 + 1)
	check("grab_pull_brings_it_close", d1 < 4.6 and d1 < d0 - 8.0, "dist %.1f -> %.1f" % [d0, d1])
	await wait_s(0.5)
	check("grab_pull_ends", g.spells.grab.grabs.is_empty(), "grabs=%d" % g.spells.grab.grabs.size())


func _test_hold() -> void:
	await clear_enemies()
	var s := creature("skeleton", ground(base.x + 1.0, base.z - 9.0))
	await wait(3)
	hold_still(s, 3.0)
	stand(base, s.center())
	await wait(2)
	cast_player(spell_of("arcane", [{"type": "grab", "mode": "hold", "duration": 2.0, "force": 0, "strength": 0.8}]))
	await wait_s(1.0)
	var gy := g.spells.ground_at(s.global_position.x, s.global_position.z, s.global_position.y + 0.5)
	var lifted := s.global_position.y - gy
	var front := g.player.eye() + g.player.forward() * 3.0
	check("grab_hold_lifts", lifted > 0.6, "%.2f m above the ground" % lifted)
	check("grab_hold_in_front", s.center().distance_to(front) < 2.6, "%.2f m from the hold point" % s.center().distance_to(front))
	var glow := false
	for mi in s.rig._meshes:
		if is_instance_valid(mi) and (mi as GeometryInstance3D).material_overlay != null and g.spells.grab.grabs.size() > 0 \
				and (mi as GeometryInstance3D).material_overlay == g.spells.grab.grabs[0].get("glow"):
			glow = true
	check("grab_hold_glows", glow)
	await wait_s(2.6)
	var gy2 := g.spells.ground_at(s.global_position.x, s.global_position.z, s.global_position.y + 0.5)
	check("grab_hold_drops", s.global_position.y - gy2 < 0.4 and g.spells.grab.grabs.is_empty(), "%.2f m above the ground" % (s.global_position.y - gy2))


func _test_throw() -> void:
	await clear_enemies()
	var w := creature("ghoul", ground(base.x, base.z - 8.0))
	await wait(3)
	hold_still(w, 3.0)
	stand(base, w.center())
	await wait(2)
	var hp0 := w.hp
	var slams0 := int(g.spells.grab.stats.get("slams", 0))
	var sp := spell_of("arcane", [{"type": "grab", "mode": "throw", "force": 32, "strength": 1.0}])
	check("grab_throw_priced", float(sp.cooldown) >= 5.0 and float(sp.manaCost) >= 25.0, "cooldown %.1f s, mana %d" % [sp.cooldown, sp.manaCost])
	# throw it to the side, into the ground beyond
	cast_player(sp)
	await wait_s(0.45)
	g.player.pitch = 0.15
	var p0 := w.global_position
	await wait_s(2.5)
	var flew := Vector2(w.global_position.x - p0.x, w.global_position.z - p0.z).length()
	check("grab_throw_flings", int(g.spells.grab.stats.get("throws", 0)) >= 1 and flew > 3.0, "flew %.1f m" % flew)
	var lost := hp0 - w.hp
	check("grab_throw_slam_hurts_clamped", int(g.spells.grab.stats.get("slams", 0)) > slams0 and lost > 0.0 and lost <= 18.5,
		"slams=%d lost %.1f hp" % [int(g.spells.grab.stats.get("slams", 0)) - slams0, lost])


func _test_weapon() -> void:
	await clear_enemies()
	g.player.set_weapon({type = "staff", enchant = null})
	var p := ground(base.x - 1.5, base.z - 9.0)
	g.call("_add_pickup", {type = "sword", enchant = null}, p)
	var pk: Node3D = g.pickups[g.pickups.size() - 1]
	stand(base, pk.global_position + Vector3(0, 0.5, 0))
	await wait(3)
	check("pickup_is_grabbable", pk.is_in_group("grabbable"))
	var n := g.pickups.size()
	cast_player(spell_of("arcane", [{"type": "grab", "target": "auto", "mode": "pull"}]))
	await wait_s(1.2)
	check("grab_weapon_to_hand", g.player.weapon.type == "sword" and not is_instance_valid(pk) or (is_instance_valid(pk) and pk.is_queued_for_deletion()),
		"weapon=%s" % g.player.weapon.type)
	var dropped := false
	for q in g.pickups:
		if is_instance_valid(q) and q.weapon.type == "staff" and q.global_position.distance_to(g.player.global_position) < 2.0:
			dropped = true
	check("grab_weapon_old_drops", dropped and g.pickups.size() == n, "pickups %d -> %d" % [n, g.pickups.size()])
	g.player.set_weapon({type = "staff", enchant = null})


func _test_wall() -> void:
	await clear_enemies()
	var w := creature("wolf", ground(base.x, base.z - 14.0))
	await wait(3)
	hold_still(w)
	stand(base, w.center())
	await wait(1)
	# a stone wall between them
	cast_from(g.player, {"type": "wall", "at": "aim", "shape": "line", "length": 8, "height": 4, "thickness": 1, "duration": 8, "hp": 300},
		"earth", g.player.eye(), ground(base.x, base.z - 7.0))
	await wait_s(1.0)
	hold_still(w)
	var p0 := w.global_position
	var miss0 := int(g.spells.grab.stats.get("misses", 0))
	cast_player(spell_of("arcane", [{"type": "grab", "mode": "pull", "range": 25, "strength": 1.0}]))
	await wait_s(1.4)
	check("grab_not_through_wall", int(g.spells.grab.stats.get("misses", 0)) == miss0 + 1 and w.global_position.distance_to(p0) < 0.8,
		"moved %.2f m" % w.global_position.distance_to(p0))
	g.spells.clear()


func _test_boss() -> void:
	await clear_enemies()
	var b := creature("bone_lord", ground(base.x, base.z - 13.0))
	await wait(3)
	stand(base, b.center())
	await wait(1)
	hold_still(b, 3.0)
	var p0 := b.global_position
	cast_player(spell_of("arcane", [{"type": "grab", "mode": "pull", "range": 25, "strength": 1.0}]))
	await wait_s(1.5)
	var moved := b.global_position.distance_to(p0)
	check("grab_boss_barely_moves", moved < 1.6 and Grab.effect_on(b, 1.0) < 0.2, "moved %.2f m (effect %.2f)" % [moved, Grab.effect_on(b, 1.0)])


func _test_ally() -> void:
	await clear_enemies()
	var friend := creature("skeleton", ground(base.x, base.z - 10.0), g.player.team, {owner_peer = 0})
	await wait(3)
	hold_still(friend)
	stand(base, friend.center())
	await wait(1)
	var p0 := friend.global_position
	var n0 := int(g.spells.grab.stats.get("actor_grabs", 0))
	cast_player(spell_of("arcane", [{"type": "grab", "mode": "throw", "force": 30}]))
	await wait_s(1.2)
	check("grab_no_allies", int(g.spells.grab.stats.get("actor_grabs", 0)) == n0 and friend.global_position.distance_to(p0) < 0.8,
		"moved %.2f m" % friend.global_position.distance_to(p0))


func _test_items() -> void:
	await clear_enemies()
	var f := FakeFlag.new()
	f.add_to_group("grabbable")
	main.add_child(f)
	f.global_position = ground(base.x + 0.5, base.z - 15.0)
	stand(base, f.global_position + Vector3(0, 0.5, 0))
	await wait(2)
	var p0 := f.global_position
	cast_player(spell_of("arcane", [{"type": "grab", "target": "item", "mode": "throw"}]))
	await wait_s(1.5)
	var moved := Vector2(f.global_position.x - p0.x, f.global_position.z - p0.z).length()
	var to_me := Vector2(f.global_position.x - base.x, f.global_position.z - base.z).length()
	check("drag_item_max_distance", moved > 4.0 and moved <= 6.05, "dragged %.2f m" % moved)
	check("drag_item_toward_caster", to_me < 15.0 - 4.0, "now %.2f m away" % to_me)
	# close by: it stops short of the hand (it must still be touched)
	f.global_position = ground(base.x, base.z - 4.0)
	stand(base, f.global_position + Vector3(0, 0.5, 0))
	await wait(2)
	cast_player(spell_of("arcane", [{"type": "grab", "target": "item"}]))
	await wait_s(1.0)
	to_me = Vector2(f.global_position.x - base.x, f.global_position.z - base.z).length()
	check("drag_item_never_to_hand", to_me >= Grab.DRAG_KEEP - 0.05 and is_instance_valid(f), "%.2f m away" % to_me)
	# a flag at home (its rule refuses) stays
	f.allowed = false
	f.global_position = ground(base.x, base.z - 10.0)
	stand(base, f.global_position + Vector3(0, 0.5, 0))
	await wait(2)
	var m0 := f.moves
	cast_player(spell_of("arcane", [{"type": "grab", "target": "item"}]))
	await wait_s(1.0)
	check("item_rule_refuses", f.moves == m0, "moves %d" % (f.moves - m0))
	f.queue_free()


# ---------------------------------------------------------------- element summons
func _test_summons() -> void:
	await clear_enemies()
	var W = g.spells.world
	var foe := creature("wolf", ground(base.x, base.z - 10.0))
	await wait(3)
	hold_still(foe, 14.0)
	stand(base, foe.center())
	foe.apply_status({type = "poison", duration = 6.0, strength = 0.5}, null)
	var ig0 := int(W.stats.get("ignite_burst", 0))
	var sp := spell_of("fire", [{"type": "summon", "kind": "creature", "creature": "wraith", "count": 2, "duration": 20, "at": "aim"}])
	cast_from(g.player, sp.effects[0], "fire", g.player.eye(), ground(base.x, base.z - 7.0))
	await wait_s(1.0)
	var allies: Array = g.spells.kinds._allies.filter(func(a) -> bool: return is_instance_valid(a.bot) and a.el is Dictionary)
	check("fire_allies_have_element_look", allies.size() == 2 and allies.all(func(a) -> bool: return a.el.st == "fire" and is_instance_valid(a.ring)),
		"%d allies" % allies.size())
	var mode := -1
	if not allies.is_empty():
		mode = int((allies[0].mat as ShaderMaterial).get_shader_parameter("mode"))
	check("fire_allies_body_is_fire", mode == 0, "overlay mode %d" % mode)
	var burned := false
	var last := ""
	for i in 30 * 12:
		await physics_frame
		if not is_instance_valid(foe) or not foe.alive:
			break
		if foe.has_status("burn"):
			burned = true
			last = foe.last_element
		if burned and int(W.stats.get("ignite_burst", 0)) > ig0:
			break
		foe.hp = foe.max_hp
		if i % 60 == 0 and not foe.has_status("poison") and int(W.stats.get("ignite_burst", 0)) == ig0:
			foe.apply_status({type = "poison", duration = 6.0, strength = 0.5}, null)
	check("fire_allies_burn", burned and last == "fire", "burn=%s last=%s" % [burned, last])
	check("fire_allies_combo", int(W.stats.get("ignite_burst", 0)) > ig0, "ignite_burst %d" % (int(W.stats.get("ignite_burst", 0)) - ig0))
	# lightning wraiths conduct through a wet foe
	await clear_enemies()
	var foe2 := creature("wolf", ground(base.x - 2.0, base.z - 10.0))
	await wait(3)
	hold_still(foe2, 14.0)
	var c0 := int(W.stats.get("conducted_hits", 0))
	var sp2 := spell_of("lightning", [{"type": "summon", "kind": "creature", "creature": "wraith", "count": 2, "duration": 20, "at": "aim"}])
	cast_from(g.player, sp2.effects[0], "lightning", g.player.eye(), ground(base.x, base.z - 7.0))
	for i in 30 * 12:
		await physics_frame
		if not is_instance_valid(foe2) or not foe2.alive:
			break
		if not W.is_wet(foe2):
			W.set_wet(foe2, 10.0)
		foe2.hp = foe2.max_hp
		if int(W.stats.get("conducted_hits", 0)) > c0:
			break
	check("lightning_allies_conduct", int(W.stats.get("conducted_hits", 0)) > c0, "conducted %d" % (int(W.stats.get("conducted_hits", 0)) - c0))
	# fire spirits: the new wisp creature shoots fire bolts
	await clear_enemies()
	var foe3 := creature("skeleton", ground(base.x - 2.0, base.z - 14.0))
	await wait(3)
	var sp3 := spell_of("fire", [{"type": "summon", "kind": "creature", "creature": "spirit", "count": 3, "duration": 20, "at": "self"}])
	cast_from(g.player, sp3.effects[0], "fire", g.player.eye(), ground(base.x, base.z - 5.0))
	await wait_s(1.0)
	var spirits: Array = g.actors.filter(func(a) -> bool: return a is Enemy and a.creature == "spirit" and a.alive and a.team == g.player.team)
	check("fire_spirits_spawn", spirits.size() == 3, "%d spirits" % spirits.size())
	var hit_fire := false
	for i in 30 * 12:
		await physics_frame
		if not is_instance_valid(foe3):
			break
		if foe3.has_status("burn") and foe3.last_element == "fire":
			hit_fire = true
			break
		foe3.hp = foe3.max_hp
		foe3.alive = true
	check("fire_spirits_shoot_fire", hit_fire, "last=%s" % (foe3.last_element if is_instance_valid(foe3) else "?"))


# ---------------------------------------------------------------- reflect
func _test_reflect() -> void:
	await clear_enemies()
	var foe := g.spawn_bot({pos = ground(base.x, base.z - 10.0), dummy = true})
	await wait(3)
	stand(base, foe.center())
	var pl: Player = g.player
	pl.set_shield(60.0, 8.0, true, Color("ffe08a"))
	var st := g.spells.reflect_stats
	var hp0 := foe.hp
	var sh0 := pl.shield
	cast_from(foe, {"type": "beam", "duration": 1.0, "range": 30, "width": 0.4, "dps": 20}, "arcane", foe.eye(), pl.center())
	await wait_s(1.3)
	var drained := sh0 - pl.shield
	check("beam_reflected_to_caster", float(st.get("beam_returned", 0.0)) > 5.0 and foe.hp < hp0 - 5.0, "caster lost %.1f hp" % (hp0 - foe.hp))
	check("beam_drains_shield", drained > 10.0 and absf(drained - float(st.get("beam_drained", 0.0))) < 1.0,
		"shield %.1f -> %.1f (drained %.1f)" % [sh0, pl.shield, float(st.get("beam_drained", 0.0))])
	# a chain that reaches the reflecting player jumps back
	pl.set_shield(60.0, 8.0, true, Color("ffe08a"))
	var hp1 := foe.hp
	var ch0 := int(st.get("chains", 0))
	cast_from(foe, {"type": "chain", "jumps": 3, "range": 14, "damage": 15}, "lightning", foe.center() + (pl.center() - foe.center()).normalized() * 1.0, pl.center())
	await wait(3)
	check("chain_jumps_back", int(st.get("chains", 0)) == ch0 + 1 and foe.hp < hp1 - 5.0, "caster lost %.1f hp" % (hp1 - foe.hp))
	# a blast is only absorbed
	pl.set_shield(60.0, 8.0, true, Color("ffe08a"))
	var sh1 := pl.shield
	var hp2 := foe.hp
	cast_from(foe, {"type": "explosion", "at": "aim", "radius": 3, "damage": 20, "knockback": 0}, "fire", foe.eye(), pl.center())
	await wait(3)
	check("blast_only_absorbed", pl.shield < sh1 - 5.0 and absf(foe.hp - hp2) < 0.01, "shield %.1f -> %.1f, caster hp %.1f -> %.1f" % [sh1, pl.shield, hp2, foe.hp])


# ---------------------------------------------------------------- network
## Host: the client's wizard grabs a host creature (pull); then the host pulls the client's wizard (sent to its computer).
func _net_host() -> void:
	var mp: MP = g.mp
	var t0 := Time.get_ticks_msec()
	while mp.phase != "game" and Time.get_ticks_msec() - t0 < 40000:
		await wait(10)
		if mp.phase == "lobby" and mp.info.size() >= 2 and mp.all_ready():
			mp.start_match(false)
	while mp.peers.is_empty() and Time.get_ticks_msec() - t0 < 50000:
		await wait(10)
	if mp.peers.is_empty():
		print("S3NET host FAIL no client")
		quit(1)
		return
	await wait_s(3.0)
	g.player.practice_immortal = true
	base = open_ground(40.0, 60.0)
	await clear_enemies()
	stand(base + Vector3(-6, 0, 0), base + Vector3(-6, 0, -10))
	var rp: RemotePlayer = mp.peers.values()[0]
	# a wolf for the client to grab: 14 m in front of where the client stands (base, looking -Z)
	var w := creature("wolf", ground(base.x, base.z - 14.0))
	await wait(3)
	var d0 := w.global_position.distance_to(base)
	var t1 := Time.get_ticks_msec()
	var pulled := false
	while Time.get_ticks_msec() - t1 < 20000:
		hold_still(w, 1.0)
		await wait(5)
		if int(g.spells.grab.stats.get("actor_grabs", 0)) > 0 and w.global_position.distance_to(rp.global_position) < 5.0:
			pulled = true
			break
	print("S3NET host %s guest_grab_pulls_host_wolf dist %.1f -> %.1f" % ["PASS" if pulled else "FAIL", d0, w.global_position.distance_to(rp.global_position)])
	await wait_s(4.0)   # the client checks the pull on its side too
	w.remove_me = true
	w.alive = false
	await wait_s(2.0)
	# now the host pulls the client's wizard (in co-op a friend: only "actor" + "pull" takes one), steered over the network
	stand(g.player.global_position, rp.center())
	await wait(2)
	var p0 := rp.global_position
	var n0 := int(g.spells.grab.stats.get("actor_grabs", 0))
	cast_player(spell_of("arcane", [{"type": "grab", "target": "actor", "mode": "pull", "strength": 0.8}]))
	var took := int(g.spells.grab.stats.get("actor_grabs", 0)) == n0 + 1
	var e0 := p0.distance_to(g.player.global_position)
	var dmin := e0
	for i in 90:
		await physics_frame
		dmin = minf(dmin, rp.global_position.distance_to(g.player.global_position))
	var held := took and (e0 - dmin > 1.5 or (e0 > 3.5 and dmin < Grab.PULL_KEEP + 1.4))
	print("S3NET host %s host_grab_pulls_guest took=%s distance %.2f -> %.2f m" % ["PASS" if held else "FAIL", took, e0, dmin])
	await wait_s(3.0)
	print("S3NET host %s done" % ("PASS" if pulled and held else "FAIL"))
	quit(0 if pulled and held else 1)


## Client: casts a pull at the host's wolf, then lets the host pull it.
func _net_client() -> void:
	var t0 := Time.get_ticks_msec()
	var said := false
	while (g.mp.phase != "game" or g.state != "playing") and Time.get_ticks_msec() - t0 < 50000:
		await wait(10)
		if g.mp.phase == "lobby" and not said and Time.get_ticks_msec() - t0 > 1000:
			said = true
			g.mp.set_ready(true)
	await wait_s(3.0)
	g.player.practice_immortal = true
	base = open_ground(40.0, 60.0)
	stand(base, base + Vector3(0, 0, -10))
	# wait for the host's wolf, then grab it
	var w: Enemy = null
	var t1 := Time.get_ticks_msec()
	while w == null and Time.get_ticks_msec() - t1 < 15000:
		await wait(5)
		for a in g.actors:
			if a is Enemy and a.alive and a.creature == "wolf":
				w = a
	if w == null:
		print("S3NET client FAIL no wolf")
		quit(1)
		return
	await wait_s(1.0)
	stand(base, w.center())
	await wait(2)
	g.spells.cast(g.player, spell_of("arcane", [{"type": "grab", "mode": "pull", "range": 25, "strength": 0.8}]))
	# a joined player's grab waits for the host's answer (which body it took), then shows the tether on that body
	var tether := false
	for i in 45:
		await physics_frame
		for gr in g.spells.grab.grabs:
			if gr.actor == w:
				tether = true
	await wait_s(1.0)
	var close := is_instance_valid(w) and w.global_position.distance_to(g.player.global_position) < 6.0
	print("S3NET client %s guest_grab_tether_and_pull tether=%s close=%s" % ["PASS" if tether and close else "FAIL", tether, close])
	# now the host pulls this wizard toward it
	var host_pl: Actor = null
	for a in g.actors:
		if a is RemotePlayer:
			host_pl = a
	var p0 := g.player.global_position
	var best := 0.0
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 12000:
		await wait(3)
		if host_pl:
			best = maxf(best, p0.distance_to(host_pl.global_position) - g.player.global_position.distance_to(host_pl.global_position))
	var held := best > 1.5
	print("S3NET client %s pulled_by_host came %.2f m closer" % ["PASS" if held else "FAIL", best])
	print("S3NET client %s done" % ("PASS" if tether and close and held else "FAIL"))
	quit(0 if tether and close and held else 1)


# ---------------------------------------------------------------- screenshots
var cam: Camera3D


func snap(prefix: String, name: String, from: Vector3, at: Vector3) -> void:
	cam.look_at_from_position(from, at, Vector3.UP)
	RenderingServer.render_loop_enabled = true
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var path := "%s_%s.png" % [prefix, name]
	img.save_png(path)
	print("S3SHOT saved ", path)
	RenderingServer.render_loop_enabled = false


## A point on the ground at `ahead` m in front of the start and `right` m to the side.
func at_spot(ahead: float, right: float) -> Vector3:
	var p := base + fwd * ahead + side * right
	return ground(p.x, p.z)


var fwd := Vector3(0, 0, -1)
var side := Vector3(1, 0, 0)


func _shots() -> void:
	var a := OS.get_cmdline_user_args()
	var prefix: String = a[a.find("--out") + 1] if a.has("--out") else "/tmp/s3shot"
	for c in root.find_children("*", "CanvasLayer", true, false):
		(c as CanvasLayer).visible = false
	cam = Camera3D.new()
	cam.fov = 55.0
	cam.far = 600.0
	root.add_child(cam)
	cam.current = true
	g.player.fp_root().visible = false
	g.player.practice_immortal = true
	# the practice yard: from the start toward the training dummy (bare ground, no tall grass); frames are not drawn
	# while the scene plays, only for the pictures
	RenderingServer.render_loop_enabled = false
	var dummy: Actor = null
	for x in g.actors:
		if x.get("dummy") == true:
			dummy = x
	base = ground(g.player.global_position.x, g.player.global_position.z)
	if dummy:
		var d := dummy.global_position - base
		d.y = 0.0
		if d.length() > 1.0:
			fwd = d.normalized()
		base = ground(dummy.global_position.x - fwd.x * 12.0, dummy.global_position.z - fwd.z * 12.0)
	side = fwd.cross(Vector3.UP).normalized()
	var up := Vector3.UP
	# 1. fire spirits fighting a skeleton next to the caster
	await clear_enemies()
	var foe := creature("skeleton", at_spot(7.0, 1.0))
	await wait(3)
	stand(base, foe.center())
	var sp := spell_of("fire", [{"type": "summon", "kind": "creature", "creature": "spirit", "count": 3, "duration": 20, "at": "self"}])
	g.cast_spell(sp)
	for i in 30 * 3:
		await physics_frame
		foe.hp = foe.max_hp
	await snap(prefix, "1_fire_spirits", base + fwd * 1.0 + side * 7.0 + up * 3.6, base + fwd * 4.0 + up * 1.0)
	# 2. a foe held in the air on the tether
	await clear_enemies()
	var w := creature("ghoul", at_spot(8.0, 0.0))
	await wait(3)
	hold_still(w, 4.0)
	stand(base, w.center())
	await wait(2)
	g.player.cooldowns.clear()
	g.player.mana = g.player.max_mana
	g.cast_spell(spell_of("arcane", [{"type": "grab", "mode": "hold", "duration": 3.0, "force": 0, "strength": 0.8}]))
	await wait_s(1.3)
	await snap(prefix, "2_grab_hold", base - fwd * 1.5 + side * 5.5 + up * 3.0, base + fwd * 2.5 + up * 1.6)
	# 3. a fire beam cut at a reflecting shield and sent back at its caster
	await clear_enemies()
	var caster := g.spawn_bot({pos = at_spot(9.0, 0.0), dummy = true})
	await wait(3)
	stand(base, caster.center())
	g.player.set_shield(80.0, 8.0, true, Color("ffe08a"))
	g.player.set_meta("shield_cols", [Color("ffe08a"), Color.WHITE])
	cast_from(caster, {"type": "beam", "duration": 2.0, "range": 30, "width": 0.5, "dps": 20}, "fire", caster.eye(), g.player.center())
	await wait_s(0.7)
	await snap(prefix, "3_reflect_beam", base + fwd * 4.5 + side * 8.0 + up * 3.5, base + fwd * 4.5 + up * 1.2)
	print("S3SHOT DONE")
	quit(0)
