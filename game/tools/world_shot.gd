extends SceneTree
## Screenshots of the world reactions (to judge the look): a burning tree line at dusk ("fire"), a frozen
## river with a wizard standing on the ice ("ice") and lightning chaining through swimmers ("shock").
##   flock /tmp/claude-0/render.lock xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 \
##       --fixed-fps 30 -s tools/world_shot.gd -- --out /tmp/shots/world --start practice [--only fire,ice,shock]
## Headless (no image, only the log): add --headless.

const Look := preload("res://scripts/illusion_look.gd")

var main: Node
var cam: Camera3D
var frame := 0
var prefix := "/tmp/world"
var only: Array = []
var scenes: Array = ["fire", "ice", "shock"]
var si := -1
var t := 0
var cur := {}
var stand_in: Rig
var W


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


func _process(_dt: float) -> bool:
	frame += 1
	var g: Game = Game.I
	if frame == 5:
		W = g.spells.world
		for c in root.find_children("*", "CanvasLayer", true, false):
			(c as CanvasLayer).visible = false
		cam = Camera3D.new()
		cam.fov = 55.0
		cam.far = 600.0
		root.add_child(cam)
		cam.current = true
		var pl: Player = g.player
		pl.practice_immortal = true
		pl.fp_root().visible = false
		for f in g.actors.duplicate():
			if f is Enemy:
				g.actors.erase(f)
				f.queue_free()
	if frame < 30:
		return false
	if si == -1 or t >= int(cur.frames):
		if si >= 0:
			var path := "%s_%s.png" % [prefix, cur.name]
			if DisplayServer.get_name() != "headless":
				root.get_viewport().get_texture().get_image().save_png(path)
			print("saved ", path, "  burning %d charred %d scorch %d ice %d rocks %d" % [W.fire.count(), W.fire.charred.size(),
				W.fire.scorch.size(), W.land.ice.size(), W.land.rocks.size()])
		si += 1
		if si >= scenes.size():
			print("WORLD SHOTS DONE")
			quit()
			return true
		t = 0
		g.spells.clear()
		cur = call("_scene_" + scenes[si], g)
		cur.name = scenes[si]
		cam.look_at_from_position(cur.cam, cur.look, Vector3.UP)
	t += 1
	if cur.has("tick"):
		(cur.tick as Callable).call(t)
	return false


func _wizard(g: Game, pos: Vector3, yaw: float) -> void:
	if stand_in == null:
		stand_in = Look.make_rig(Look.appearance(g.player))
		main.add_child(stand_in)
		Look.finish_rig(stand_in, Look.appearance(g.player))
	stand_in.global_position = pos
	stand_in.rotation.y = yaw
	stand_in.animate(1.0 / 30.0, 0.0, true, true)


## A line of trees at the north edge of the southern forest, burning at different stages, at dusk.
func _scene_fire(g: Game) -> Dictionary:
	main.world.set_time_preset("dusk", true)
	var fo: Foliage = g.foliage
	var row: Array = []
	for i in fo.plants_near(Vector3(4.0, TD.height_at(4.0, 58.0), 58.0), 16.0):
		if fo.plants[i].kind == "tree":
			row.append(i)
	row.sort_custom(func(a: int, b: int) -> bool: return fo.plants[a].pos.z < fo.plants[b].pos.z)
	row = row.slice(0, 9)
	row.sort_custom(func(a: int, b: int) -> bool: return fo.plants[a].pos.x < fo.plants[b].pos.x)
	var c := Vector3.ZERO
	for k in row.size():
		var id: int = row[k]
		c += fo.plants[id].pos
		if k == 0:
			W.fire._finish({id = id, kind = "tree", pos = fo.plants[id].pos, r = fo.plants[id].r, h = fo.plants[id].h,
				model = fo.plants[id].model}, true)
		else:
			W.fire.ignite(id, 9, {left = 99}, [3.0, 5.0, 7.0, 9.0, 4.0, 2.0, 8.0, 6.0][k % 8], false)
	c /= maxf(1.0, row.size())
	# grass burning in front of the trees
	for k in 5:
		W.fire.ignite_area(c + Vector3(-6.0 + k * 3.0, 0, -7.0), 1.5, 9, {left = 99})
	g.player.global_position = _ground(c.x, c.z - 30.0)
	var cp := _ground(c.x + 3.0, c.z - 24.0) + Vector3(0, 3.5, 0)
	return {cam = cp, look = c + Vector3(0, 4.5, 0), frames = 24}


## Two ice discs on the river; a wizard stands on them; the frost mist around.
func _scene_ice(g: Game) -> Dictionary:
	main.world.set_time_preset("day", true)
	var x := 24.0
	var p := Vector3(x, TD.WATER_Y, TD.river_z(x))
	W.land.freeze(p, 6.0)
	W.land.freeze(p + Vector3(6.0, 0, TD.river_z(x + 6.0) - p.z), 5.0)
	var stand := Vector3(p.x + 1.0, TD.WATER_Y + 0.1, p.z)
	g.player.global_position = stand + Vector3(0, 0.3, 0)
	_wizard(g, stand, PI * 0.15)
	var cp := Vector3(p.x - 9.0, TD.WATER_Y + 3.2, p.z - 8.0)
	return {cam = cp, look = stand + Vector3(1.5, 0.8, 0), frames = 16}


## Swimmers in the river; lightning strikes the water and arcs to each of them.
func _scene_shock(g: Game) -> Dictionary:
	main.world.set_time_preset("dusk", true)
	var x := 36.0
	var p := Vector3(x, TD.WATER_Y, TD.river_z(x))
	var foes: Array = []
	for k in 3:
		var at := p + Vector3(-3.5 + k * 3.5, -1.25, [0.8, -1.5, 1.2][k])
		var e := g.spawn_bot({pos = at, knight = k == 1})
		e.set_physics_process(false)
		e.global_position = at
		W.set_wet(e, 30.0, false)
		foes.append(e)
	g.player.global_position = _ground(p.x, p.z - 14.0)
	var cp := Vector3(p.x - 2.0, TD.WATER_Y + 4.5, p.z - 11.0)
	var strike := p + Vector3(0.5, 0, -0.3)
	var tick := func(k: int) -> void:
		if k == 10:
			g.spells.fx.bolt(strike + Vector3(0, 14, 0), strike, Color(0.6, 0.75, 1.0), 0.18, 0.4)
			W.conduct(strike, {team = 0, caster = g.player}, 20.0, null)
	return {cam = cp, look = p + Vector3(0, 0.3, 0), frames = 13, tick = tick}
