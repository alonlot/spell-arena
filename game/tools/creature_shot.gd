extends SceneTree
## Creature look test: runs the main scene, then lines up creatures (posed, their brains off) or stages
## a fight (brains on, specials forced at set frames) in front of the castle, and frames them.
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##     -s res://tools/creature_shot.gd -- --start practice --shot out.png --cam 0,0,0 --look 0,0,-1 \
##     --frames 90 (--lineup a|b | --scene 1|2|3) [--hour 13]
## lineup a: the regular kinds; b: the bosses with a golem and a treant.
## scene 1: a colossus slam, a queen's web and spiderlings, wolves; 2: the bone lord, rising skeletons,
## a lich casting, a wraith; 3: a treant root grab, slimes, a golem's boulder, bats, a ghoul leaping.

var main: Node
var f := 0
var args := {}
var posed: Array = []      # [enemy, clip, clip frame, speed]
var staged: Array = []     # [enemy, frame, attack id, wind-up, clip, length]
var base := Vector3.ZERO


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i].begins_with("--"):
			args[a[i].substr(2)] = a[i + 1] if i + 1 < a.size() and not a[i + 1].begins_with("--") else "1"


func _process(_dt: float) -> bool:
	f += 1
	var g: Game = Game.I
	if g == null or g.player == null:
		return false
	g.player.practice_immortal = true
	g.player.hp = g.player.max_hp
	var shot := int(args.get("frames", "90"))
	if f == 3:
		g.ui.visible = false
		if args.has("hour"):
			g.world.set_time_of_day(float(args.hour), true)
		for a in g.actors.duplicate():
			if a is Enemy:
				a.global_position += Vector3(0, -60, 0)
		g.player.global_position += Vector3(0, 0, 40)
		g.player.visible = false
		base = g.structures.spawn_points.castle + Vector3(0, 0, float(args.get("dz", "-6")))
		if args.has("lineup"):
			_lineup(String(args.lineup))
		else:
			_scene(int(args.get("scene", "1")))
	var dt := 1.0 / 30.0
	for p in posed:
		var e: Enemy = p[0]
		if not is_instance_valid(e):
			continue
		if f == shot - int(p[2]) and String(p[1]) != "":
			e.rig.play_clip(p[1], true, 1.2)
		e.rig.rotation.y = e.yaw
		e.rig.look_at_point = e.global_position + Vector3(0, 1.4, 6.0)
		e.rig.animate(dt, float(p[3]), true, true)
	for s in staged:
		var e2: Enemy = s[0]
		if is_instance_valid(e2) and e2.alive and f == shot - int(s[1]):
			if int(s[2]) == -2:
				e2.take_damage(99999.0, g.player, Color(1, 1, 1))
			elif e2.ai:
				e2.ai.atk_len = float(s[5])
				e2.ai._start(int(s[2]), float(s[3]), String(s[4]), float(s[5]))
	if f > shot + 5:
		quit()
	return false


func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, Game.I.spells.ground_at(p.x, p.z, p.y + 20.0), p.z)


## A posed creature (not in the actor list: no brain, no physics).
func _pose(kind: String, at: Vector3, yaw: float, clip := "", clip_f := 0, speed := 0.0, extra := {}) -> Enemy:
	var o := {pos = _ground(at), tier = 1, creature = kind}
	o.merge(extra)
	var e: Enemy = Game.I.spawn_bot(o)
	Game.I.actors.erase(e)
	e.yaw = yaw
	e.plate.visible = false
	e.bar_bg.visible = false
	e.bar_fg.visible = false
	if kind == "bat":
		e.rig.position.y = 1.2
	posed.append([e, clip, clip_f, speed])
	return e


func _cam(from: Vector3, look: Vector3, fov := 50.0) -> void:
	var cam: Camera3D = main.get("cam")
	if cam:
		cam.fov = fov
		cam.look_at_from_position(from, look, Vector3.UP)


func _lineup(which: String) -> void:
	var face := PI       # facing +Z (the camera)
	if which == "b":
		var big := [["golem", 0.0], ["stone_colossus", 0.0], ["bone_lord", 0.0], ["lich", 0.0], ["spider_queen", 0.0], ["treant", 0.0]]
		var xs := [-9.0, -5.6, -1.6, 1.8, 5.6, 10.0]
		for i in big.size():
			_pose(big[i][0], base + Vector3(xs[i], 0, -2.0 - (1.5 if i % 2 == 0 else 0.0)), face + 0.25 * (-1 if xs[i] > 0 else 1))
		var c := _ground(base + Vector3(0.5, 0, 0))
		_cam(c + Vector3(0, 3.4, 14.0), c + Vector3(0, 2.4, -2.0), 60.0)
		return
	var list := [["skeleton", ""], ["skeleton_archer", ""], ["ghoul", ""], ["wraith", ""], ["giant_spider", ""], ["wolf", ""],
		["slime", ""], ["bat", ""], ["spiderling", ""]]
	var xs2 := [-5.6, -4.2, -2.8, -1.4, 0.4, 2.6, 4.4, 5.6, 6.5]
	for i in list.size():
		var z := -1.0 if i % 2 == 0 else 0.0
		var ex := {variant = "green"} if list[i][0] == "slime" else {}
		_pose(list[i][0], base + Vector3(xs2[i], 0, z), face + (0.6 if list[i][0] in ["giant_spider", "wolf"] else 0.15), list[i][1], 0, 0.0, ex)
	var c2 := _ground(base + Vector3(0.4, 0, 0))
	_cam(c2 + Vector3(0, 1.7, 6.6), c2 + Vector3(0, 0.85, -0.5), 62.0)


func _fight(kind: String, at: Vector3, team: int, extra := {}) -> Enemy:
	var o := {pos = _ground(at), tier = 1, creature = kind, team = team}
	o.merge(extra)
	var e: Enemy = Game.I.spawn_bot(o)
	e.plate.visible = false
	e.bar_bg.visible = false
	e.bar_fg.visible = false
	return e


## Staged fights: team 1 against team 2 (the player stands far off); attacks forced at set frames.
func _scene(n: int) -> void:
	var g := Game.I
	g.player.global_position = base + Vector3(0, 0, 60)
	var c := _ground(base)
	match n:
		1:
			var col := _fight("stone_colossus", c + Vector3(-3.0, 0, -6.0), 1, {level = 0.7})
			var q := _fight("spider_queen", c + Vector3(5.5, 0, -7.5), 2, {level = 0.7})
			for i in 3:
				_fight("wolf", c + Vector3(-1.5 + i * 1.4, 0, -1.5 - i * 0.7), 2)
			_fight("giant_spider", c + Vector3(2.5, 0, -3.0), 2)
			_fight("skeleton", c + Vector3(-5.0, 0, -2.0), 1)
			staged.append([col, 14, 1, 0.5, "slam", 1.5])
			staged.append([q, 30, 3, 0.6, "roar", 1.0])
			_cam(c + Vector3(1.5, 4.5, 9.0), c + Vector3(0.5, 1.4, -5.0), 62.0)
		2:
			var bl := _fight("bone_lord", c + Vector3(-3.5, 0, -6.5), 1, {level = 0.7})
			var li := _fight("lich", c + Vector3(4.0, 0, -8.0), 2, {level = 0.7})
			_fight("wraith", c + Vector3(1.5, 0, -3.5), 2)
			_fight("skeleton_archer", c + Vector3(-6.0, 0, -4.0), 1)
			_fight("knight_fallback_test", c + Vector3(2.0, 0, -1.0), 1)
			staged.append([bl, 40, 3, 0.4, "cast_enter", 1.3])
			staged.append([bl, 8, 2, 0.4, "roar", 1.5])
			_cam(c + Vector3(0.5, 3.2, 8.0), c + Vector3(0.0, 1.6, -5.5), 62.0)
			if li:
				pass
		3:
			var tr := _fight("treant", c + Vector3(-4.0, 0, -7.0), 1)
			var go := _fight("golem", c + Vector3(4.5, 0, -8.0), 2)
			_fight("slime", c + Vector3(-1.0, 0, -3.0), 2, {variant = "red"})
			_fight("slime", c + Vector3(1.2, 0, -2.0), 2, {variant = "blue"})
			_fight("ghoul", c + Vector3(-2.0, 0, -1.0), 1)
			for i in 3:
				_fight("bat", c + Vector3(1.0 + i, 0, -5.0 + i), 1)
			staged.append([tr, 16, 1, 0.5, "cast_shoot", 1.2])
			staged.append([go, 20, 2, 0.5, "throw", 1.1])
			_cam(c + Vector3(0.5, 3.6, 8.5), c + Vector3(0.0, 1.4, -5.0), 62.0)
