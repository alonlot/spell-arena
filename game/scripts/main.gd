extends Node3D
## Entry point. Builds the world, then the game. With "-- --shot file.png --cam x,y,z --look x,y,z"
## it renders one screenshot and quits (used for headless tests).

var world: World
var shot_path := ""
var shot_frames := 40
var frame := 0
var cam: Camera3D
var args := {}


func _ready() -> void:
	args = _parse_args()
	var t0 := Time.get_ticks_msec()
	world = World.new()
	world.name = "World"
	add_child(world)
	var q := int(args.get("quality", str(GameSettings.startup_quality())))   # SETTINGS hook: saved foliage level
	world.build(q)
	print("terrain built in %d ms" % (Time.get_ticks_msec() - t0))
	var st := Structures.new()
	st.name = "Structures"
	add_child(st)
	st.build()
	print("structures built in %d ms" % (Time.get_ticks_msec() - t0))
	var fo := Foliage.new()
	fo.name = "Foliage"
	add_child(fo)
	fo.build(world.macro_noise, q)
	print("foliage built in %d ms" % (Time.get_ticks_msec() - t0))
	var game := Game.new()
	game.name = "Game"
	add_child(game)
	game.setup(self, st, fo)
	print("game ready in %d ms" % (Time.get_ticks_msec() - t0))
	if args.has("autotest") or args.has("dbg"):
		var at: Node = load("res://scripts/%s.gd" % ("autotest_dbg" if args.has("dbg") else "autotest")).new()
		add_child(at)
	if args.has("mptest"):
		add_child(load("res://scripts/mptest.gd").new())
	if args.has("dedicated") or args.has("dtest"): add_child(load("res://scripts/dedicated.gd").new())   # SHIP: dedicated server
	if args.has("demo"):
		add_child(load("res://scripts/demo.gd").new())
	if args.has("trailer"):
		add_child(load("res://scripts/trailer.gd").new())
	if args.has("host"):
		var err: String = game.mp.host(args["host"], args.get("name", "Host"), int(args.get("port", "7777")))
		if err != "":
			push_error(err)
	if args.has("join"):
		game.mp.join(args["join"], args.get("name", "Guest"), int(args.get("port", "7777")))
	if args.has("start"):
		game.start(args["start"])
		if args.has("pos"):
			game.player.global_position = _vec(args["pos"])
		game.player.yaw = float(args.get("yaw", "0"))
		game.player.pitch = float(args.get("pitch", "0"))
		if args.has("weapon"):
			game.player.set_weapon({type = args["weapon"], enchant = null})
		if args.has("page"):
			# screenshots: a book of presets, open at a page (0 = the Spell Creator)
			if game.book.is_empty():
				var t := 1.0
				for k in ["emberBolt", "sunLance", "stormCrown", "phoenixWings", "falseSelf"]:
					var sp: Dictionary = game.presets[k].duplicate(true)
					sp.createdAt = t
					t += 1.0
					game.book[k] = sp
			game.rebuild_pages()
			game.show_page(int(args["page"]), false)
		if args.has("say"):
			game.on_spoken(args["say"])
		if args.has("pcm"):
			_test_voice(game, args["pcm"])
		if args.has("boss"): ArchivistAI.practice_spawn(game, String(args["boss"]))   # BOSS: -- --start practice --boss archivist
	if args.has("shot") and args.has("cam"):
		shot_path = args["shot"]
		shot_frames = int(args.get("frames", "40"))
		cam = Camera3D.new()
		cam.fov = 70.0
		cam.far = 600.0
		add_child(cam)
		var p := _vec(args.get("cam", "0,20,40"))
		var l := _vec(args.get("look", "0,5,-40"))
		if args.has("ground"):
			p.y += TD.height_at(p.x, p.z)
		cam.look_at_from_position(p, l, Vector3.UP)
		cam.current = true


func _process(_dt: float) -> void:
	if args.has("shot"):
		shot_path = args["shot"]
		shot_frames = int(args.get("frames", "40"))
	if shot_path == "":
		return
	frame += 1
	if args.has("read"):
		Game.I.player.book_read = 1.0   # screenshots: the book held up to read
		if args.has("readrot"):
			Game.I.player.READ_ROT = _vec(args["readrot"])
		if args.has("readpos"):
			Game.I.player.READ_POS = _vec(args["readpos"])
	if args.has("cast") and frame == shot_frames - int(args.get("cast_lead", "6")):
		var g: Game = Game.I
		g.player.cooldowns.clear()
		g.cast_spell(g.presets[args["cast"]])
	if args.has("swing") and frame == shot_frames - 3:
		Game.I.player.attack()
	if frame == shot_frames:
		var img := get_viewport().get_texture().get_image()
		img.save_png(shot_path)
		print("saved ", shot_path, " fps=", Engine.get_frames_per_second())
		get_tree().quit()


func _vec(s: String) -> Vector3:
	var p := s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2]))


func _parse_args() -> Dictionary:
	var d := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--"):
			var k := a[i].substr(2)
			if i + 1 < a.size() and not a[i + 1].begins_with("--"):
				d[k] = a[i + 1]
				i += 1
			else:
				d[k] = "1"
		i += 1
	return d


## Sends a recorded phrase (raw 16 kHz PCM) through the same path as push-to-talk.
func _test_voice(game: Game, path: String) -> void:
	var pcm := FileAccess.get_file_as_bytes(path)
	var res := await game.net.post_bytes(game.transcribe_path(), pcm)
	print("VOICE TEST heard: ", res)
	await game.on_spoken(String(res.get("text", "")))
	print("VOICE TEST slots: ", game.slots.map(func(s): return s.name if s else "-"))
	print("VOICE TEST weapon: ", game.player.weapon.type, " enchant: ", game.player.weapon.enchant.name if game.player.weapon.get("enchant") else "none")
