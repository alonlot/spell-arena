extends SceneTree
## Headless creature test: every creature kind in practice mode on open ground. Two hostile teams (the
## enemy team 1 and a rival team 2) and allied skeletons (team 0) fight the player and each other; the
## log prints a SPECIAL line the first time each kind does each special attack. Then everything is
## killed: by blows (skeletons fall apart and rise again), then by fire. Kinds that missed a special get
## a duel with the player at changing distances. Ends with a summary line "CREATURE TEST DONE ...".
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/creature_test.gd -- --start practice --quality 1

const EXPECT := {
	"skeleton": ["shield_bash", "rise"], "skeleton_archer": ["volley", "rise"], "ghoul": ["leap"],
	"wraith": ["shadow_bolt", "wail"], "giant_spider": ["web", "leap"], "spiderling": ["leap"],
	"wolf": ["howl", "dash"], "golem": ["slam", "boulder"], "slime": ["split"], "bat": ["swoop"],
	"treant": ["root_grab"], "bone_lord": ["cleave", "dark_nova", "summon"],
	"spider_queen": ["web_zone", "summon", "poison_spit"], "stone_colossus": ["slam_waves", "boulder", "boulder_rain"],
	"lich": ["summon", "blink", "spell"], "spirit": ["bolt"],
}

var main: Node
var f := 0
var center := Vector3.ZERO
var phase := ""
var phase_f := 0
var duel_kinds: Array = []
var duel: Enemy
var rival_hp0 := 0.0
var infight := false
var errors := 0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, Game.I.spells.ground_at(x, z, TD.height_at(x, z) + 30.0), z)


func _spawn(kind: String, ang: float, r: float, team := 1, extra := {}) -> Enemy:
	var p := _ground(center.x + cos(ang) * r, center.z + sin(ang) * r)
	var o := {pos = p, tier = 1, creature = kind, team = team}
	o.merge(extra)
	return Game.I.spawn_bot(o)


func _enemies() -> Array:
	return Game.I.actors.filter(func(a) -> bool: return a is Enemy and not (a as Enemy).dummy)


func _go(p: String) -> void:
	phase = p
	phase_f = 0
	print("--- phase ", p, " at frame ", f)


func _process(_dt: float) -> bool:
	f += 1
	phase_f += 1
	var g: Game = Game.I
	if g == null or g.player == null:
		return false
	g.player.practice_immortal = true
	g.player.hp = g.player.max_hp
	if f == 5:
		CreatureAI.log_specials = true
		# open ground away from the castle: no walls in the way
		center = g.spawn_point(40.0, 90.0)
		for a in g.actors.duplicate():
			if a is Enemy:
				(a as Enemy).remove_me = true
		g.player.global_position = center + Vector3(0, 0.5, 0)
		print("test ground at ", center.snapped(Vector3.ONE * 0.1))
		_go("melee")
		var kinds: Array = Creatures.KINDS
		for i in kinds.size():
			var k: String = kinds[i]
			var r := 16.0 if k in Creatures.BOSSES else 11.0
			_spawn(k, TAU * i / kinds.size(), r, 1, {level = 0.6} if k in Creatures.BOSSES else {})
		# a rival pack (team 2) and allied skeletons (team 0, follow the player)
		for i in 3:
			_spawn("wolf", PI + i * 0.25, 22.0, 2)
		_spawn("golem", PI + 0.9, 22.0, 2)
		_spawn("slime", PI - 0.5, 20.0, 2, {variant = "blue"})
		for i in 2:
			_spawn("skeleton", 0.3 + i * 0.4, 5.0, 0, {owner_peer = 0})
		rival_hp0 = 0.0
		for e in _enemies():
			if e.team == 2:
				rival_hp0 += e.hp
	if phase == "melee":
		if phase_f % 150 == 0:
			_status()
		if phase_f == 750:
			var hp := 0.0
			for e in _enemies():
				if e.team == 2 and e.alive:
					hp += e.hp
			infight = hp < rival_hp0 - 1.0
			print("INFIGHT rival team hp %d -> %d (%s)" % [int(rival_hp0), int(hp), "ok" if infight else "none"])
			_go("kill_blows")
	elif phase == "kill_blows":
		if phase_f == 1:
			for e in _enemies():
				if e.alive:
					e.take_damage(99999.0, g.player, Color(1, 1, 1))
		if phase_f == 240:
			var risen := 0
			for e in _enemies():
				if e.alive and e.creature.begins_with("skeleton"):
					risen += 1
			print("risen skeletons: ", risen)
			_go("kill_fire")
	elif phase == "kill_fire":
		if phase_f % 20 == 1 and phase_f < 200:
			for e in _enemies():
				if e.alive:
					Actor.hint_element = "fire"
					e.take_damage(99999.0, g.player, Color("ff6a1a"))
		if phase_f == 300:
			var left := _enemies().size()
			print("after fire: %d enemies left (removing)" % left)
			for e in _enemies():
				e.remove_me = true
			_plan_duels()
	elif phase == "duel":
		_duel_tick()
	elif phase == "done":
		if phase_f == 2:
			_summary()
			return true
	return false


func _status() -> void:
	var by := {}
	for e in _enemies():
		var key := "%s/t%d" % [e.creature, e.team]
		by[key] = by.get(key, 0) + (1 if e.alive else 0)
	print("frame %d t=%dms enemies %d projectiles %d specials %d" % [f, Time.get_ticks_msec(), _enemies().size(), Game.I.spells.projectiles.size(),
		CreatureAI.specials_seen.size()])


func _missing(k: String) -> Array:
	var out: Array = []
	for s in EXPECT[k]:
		if not CreatureAI.specials_seen.has(k + ":" + s):
			out.append(s)
	return out


func _plan_duels() -> void:
	duel_kinds = []
	for k in EXPECT:
		if not _missing(k).is_empty():
			duel_kinds.append(k)
	print("duels for: ", duel_kinds)
	_go("duel")


## One kind against the player; the player moves between far, middle and close every 2.5 s.
func _duel_tick() -> void:
	var g := Game.I
	if phase_f == 1 or duel == null or not is_instance_valid(duel):
		if duel_kinds.is_empty():
			_go("done")
			return
		var k: String = duel_kinds.pop_front()
		duel = _spawn(k, 0.0, 9.0, 1, {level = 0.6} if k in Creatures.BOSSES else {})
		duel.set_meta("k", k)
		duel.set_meta("f0", phase_f)
		g.player.global_position = center + Vector3(0, 0.5, 0)
	var k2: String = duel.get_meta("k")
	var t := phase_f - int(duel.get_meta("f0"))
	var dists := [14.0, 7.0, 3.0, 1.5, 10.0, 5.0]
	if t % 75 == 0 and duel.alive:
		var d: float = dists[(t / 75) % dists.size()]
		var away := (g.player.global_position - duel.global_position)
		away.y = 0.0
		away = away.normalized() if away.length() > 0.1 else Vector3.FORWARD
		var p := _ground(duel.global_position.x + away.x * d, duel.global_position.z + away.z * d)
		g.player.global_position = p + Vector3(0, 0.3, 0)
	var done := _missing(k2).is_empty() or t > 900
	# slimes split on death and skeletons rise after one: kill them half way
	if (k2 == "slime" or k2.begins_with("skeleton")) and t == 120:
		duel.take_damage(99999.0, g.player, Color(1, 1, 1))
	if done:
		if not _missing(k2).is_empty():
			print("duel %s: still missing %s" % [k2, _missing(k2)])
		for e in _enemies():
			e.remove_me = true
		duel = null
		if duel_kinds.is_empty():
			_go("done")


func _summary() -> void:
	var ok := 0
	var total := 0
	for k in EXPECT:
		var miss := _missing(k)
		total += EXPECT[k].size()
		ok += EXPECT[k].size() - miss.size()
		print("KIND %-15s %s" % [k, "ok" if miss.is_empty() else "MISSING " + str(miss)])
	var all_seen: Array = CreatureAI.specials_seen.keys()
	all_seen.sort()
	print("seen: ", all_seen)
	print("CREATURE TEST DONE specials=%d/%d infight=%s frames=%d" % [ok, total, "yes" if infight else "no", f])
