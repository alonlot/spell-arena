extends SceneTree
## Two-process network test for creatures. Run the host first, then the client:
##   godot --headless --path . -s res://tools/creature_mptest.gd -- --host practice --cmp host
##   godot --headless --path . -s res://tools/creature_mptest.gd -- --join 127.0.0.1 --cmp client
## The host spawns every creature kind near both wizards and lets them fight; the client must build each
## kind from the network opts, see its special attacks (printed as SPECIAL <kind> shown <attack>), see
## the deaths, and see the skeletons rise. Both print "CREATURE MPTEST <role> PASS" or "... FAIL: ...".

var main: Node
var role := ""
var t := 0.0
var gt := -1.0
var step := 0
var seen_kinds := {}
var dead_seen := {}
var rose := 0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--cmp") + 1]
	CreatureAI.log_specials = true


func _physics_process(dt: float) -> bool:
	t += dt
	var g: Game = Game.I
	if g == null:
		return false
	var mp: MP = g.mp
	if mp.phase == "game":
		if gt < 0.0:
			gt = 0.0
			print("CREATURE MPTEST %s match started (%s)" % [role, mp.mode])
		gt += dt
		g.player.invuln = 1.0
		g.player.hp = g.player.max_hp
	if role == "host":
		_host(g, mp)
	else:
		_client(g, mp)
	if t > 150.0:
		print("CREATURE MPTEST %s FAIL: timeout" % role)
		quit()
	return false


func _host(g: Game, mp: MP) -> void:
	if mp.phase == "lobby":
		if mp.info.size() >= 2 and mp.all_ready():
			mp.start_match(false)
		return
	if mp.phase != "game":
		return
	if step == 0 and gt > 2.0:
		step = 1
		var c: Vector3 = g.player.global_position
		var kinds: Array = Creatures.KINDS
		for i in kinds.size():
			var k: String = kinds[i]
			var a := TAU * i / kinds.size()
			var p := c + Vector3(cos(a), 0, sin(a)) * (16.0 if k in Creatures.BOSSES else 10.0)
			p.y = g.spells.ground_at(p.x, p.z, p.y + 20.0)
			g.spawn_bot({pos = p, tier = 1, creature = k, level = 0.5 if k in Creatures.BOSSES else 1.0})
		print("CREATURE MPTEST host spawned %d kinds" % kinds.size())
	if step == 1 and gt > 32.0:
		step = 2
		for e in mp.enemies.values():
			if is_instance_valid(e) and e.alive and not e.dummy:
				e.take_damage(99999.0, g.player, Color(1, 1, 1))
		print("CREATURE MPTEST host killed everything by blows")
	if step == 2 and gt > 42.0:
		step = 3
		for e in mp.enemies.values():
			if is_instance_valid(e) and e.alive and not e.dummy:
				Actor.hint_element = "fire"
				e.take_damage(99999.0, g.player, Color("ff6a1a"))
		print("CREATURE MPTEST host burned the rest")
	if step == 3 and gt > 52.0:
		print("CREATURE MPTEST host PASS (specials %d)" % CreatureAI.specials_seen.size())
		quit()


func _client(g: Game, mp: MP) -> void:
	if mp.phase == "lobby" and step == 0 and t > 1.0:
		step = 1
		mp.set_ready(true)
	if mp.phase != "game":
		return
	for e in mp.enemies.values():
		if not is_instance_valid(e) or e.creature == "":
			continue
		seen_kinds[e.creature] = true
		if not e.alive:
			dead_seen[e.net_id] = true
		elif dead_seen.has(e.net_id) and e.creature.begins_with("skeleton"):
			dead_seen.erase(e.net_id)
			rose += 1
			print("CREATURE MPTEST client saw %s rise" % e.display_name)
	if gt > 50.0 and step == 1:
		step = 2
		var fails: Array = []
		for k in Creatures.KINDS:
			if not seen_kinds.has(k):
				fails.append("never saw " + k)
		var shown := 0
		for key in CreatureAI.specials_seen:
			if String(key).contains(":shown "):
				shown += 1
		print("CREATURE MPTEST client kinds %d/%d, attacks shown %d, deaths seen %d, rises %d" % [seen_kinds.size(),
			Creatures.KINDS.size(), shown, dead_seen.size(), rose])
		if shown < 12:
			fails.append("only %d attacks shown" % shown)
		if rose == 0:
			fails.append("no skeleton rose")
		print("CREATURE MPTEST client " + ("PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)))
		quit()
