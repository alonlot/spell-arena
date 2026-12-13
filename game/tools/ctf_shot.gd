extends SceneTree
## Screenshots of capture the flag (to judge the look): both castles from the vale ("castles"), the red
## flag on its stand in the Emberhold yard ("stand"), the red wizard running with the blue flag on its
## back ("carry") and the first-person HUD just after taking the red flag ("hud").
##   flock /tmp/claude-0/render.lock xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 \
##       --fixed-fps 30 -s tools/ctf_shot.gd -- --out /tmp/shots/ctf --start ctf [--only castles,stand,carry,hud]

var main: Node
var cam: Camera3D
var frame := 0
var prefix := "/tmp/ctf"
var only: Array = []
var scenes: Array = ["castles", "stand", "carry", "hud"]
var si := -1
var t := 0
var cur := {}
var layers: Array = []
var was_on: Array = []


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i] == "--out":
			prefix = a[i + 1]
		if a[i] == "--only":
			only = Array(a[i + 1].split(","))
	if not only.is_empty():
		scenes = scenes.filter(func(s: String) -> bool: return only.has(s))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, Game.I.spells.ground_at(x, z, TD.height_at(x, z) + 30.0), z)


func _ui(on: bool) -> void:
	for i in layers.size():
		(layers[i] as CanvasLayer).visible = on and was_on[i]   # back as it was (no hidden menus)
	Game.I.player.fp_root().visible = on
	cam.current = not on
	if on:
		Game.I.player.camera.current = true


func _process(_dt: float) -> bool:
	frame += 1
	var g: Game = Game.I
	if frame == 5:
		for c in root.find_children("*", "CanvasLayer", true, false):
			layers.append(c)
			was_on.append((c as CanvasLayer).visible)
		cam = Camera3D.new()
		cam.fov = 60.0
		cam.far = 700.0
		root.add_child(cam)
		g.player.practice_immortal = true
	if frame < 30 or not g.nav.valley_ready():
		return false
	if si == -1 or t >= int(cur.frames):
		if si >= 0:
			var path := "%s_%s.png" % [prefix, cur.name]
			if DisplayServer.get_name() != "headless":
				root.get_viewport().get_texture().get_image().save_png(path)
			print("saved %s at %d s" % [path, Time.get_ticks_msec() / 1000])
		si += 1
		if si >= scenes.size():
			print("CTF SHOTS DONE")
			quit()
			return true
		t = 0
		cur = call("_scene_" + scenes[si], g)
		cur.name = scenes[si]
		if cur.has("cam"):
			cam.look_at_from_position(cur.cam, cur.look, Vector3.UP)
	t += 1
	if cur.has("tick"):
		(cur.tick as Callable).call(t)
	return false


func _fresh(g: Game, bot: bool) -> Ctf:
	g.start("ctf")
	var c: Ctf = g.ctf
	if not bot and c.bot:
		c.bot.remove()
	return c


## Both castles from above the lake side of the vale: Greywatch (blue, north) on the left, Emberhold
## (red, south, its gate to the west) on the right, the river and the bridge between.
func _scene_castles(g: Game) -> Dictionary:
	_fresh(g, false)
	_ui(false)
	g.player.global_position = _ground(0.0, -40.0)
	return {cam = Vector3(-60.0, 36.0, 6.0), look = Vector3(14.0, 0.0, 9.0), frames = 40}


## The red flag on its stand in the Emberhold yard, seen from inside the gate, the keep behind.
func _scene_stand(g: Game) -> Dictionary:
	_fresh(g, false)
	_ui(false)
	var s := Ctf.stand_pos(1)
	g.player.global_position = _ground(0.0, -40.0)
	return {cam = Vector3(s.x - 6.5, s.y + 0.6, s.z - 3.2), look = Vector3(s.x, s.y + 0.2, s.z), frames = 50}


## The red wizard runs down the road from Greywatch toward the bridge with the blue flag on its back;
## the camera runs ahead of it, a little to the side.
func _scene_carry(g: Game) -> Dictionary:
	var c := _fresh(g, true)
	_ui(false)
	g.player.global_position = _ground(0.0, -60.0)
	var b: Enemy = c.bot.body
	c.bot.frozen = true
	b.global_position = _ground(0.5, -16.0) + Vector3(0, 0.1, 0)
	c.take(b, c.flags[0])
	b.ctf_goal = _ground(-3.0, 8.0)
	var follow := func(_k: int) -> void:
		var p := b.global_position
		cam.look_at_from_position(p + Vector3(-3.4, 1.5, 3.4), p + Vector3(0.0, 1.5, -0.3), Vector3.UP)
	follow.call(0)
	return {tick = follow, frames = 75}


## First person in the Emberhold yard just after taking the red flag: the score line, the flag lines
## ("carried by you"), the big message and the edge marker of the blue flag.
func _scene_hud(g: Game) -> Dictionary:
	var c := _fresh(g, false)
	var red: CtfFlag = c.flags[1]
	var p := red.flag_pos()
	g.player.global_position = _ground(p.x - 1.0, p.z + 0.4)
	g.player.yaw = PI / 2.0 - 0.35
	g.player.pitch = -0.05
	_ui(true)
	return {frames = 40}
