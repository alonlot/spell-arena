extends Node
## Scripted spell showcase for recording a video (main.gd adds it with "-- --demo").
## Record with Movie Maker mode, for example:
##   godot --path . --write-movie demo.avi --fixed-fps 30 -- --demo --quality 2 --scale3d 0.6
## Movie Maker records at the project viewport size (1600x900); "--scale3d" renders the 3D view at a
## lower resolution and upscales it, which saves a lot of time on a software renderer.
## It starts practice in the castle yard, casts a list of presets at the training dummies with
## first-person and side camera shots, then quits.

# Shots: [start time, camera ("fp" or "x,y,z|x,y,z" = position|look-at), player position xz]
const SHOTS := [
	[0.0, "fp", Vector2(-3.0, -43.0)],
	[8.5, "-4,11,-35|-12.5,7.5,-45.5", Vector2(1.0, -42.0)],
	[17.0, "fp", Vector2(-3.0, -43.0)],
	[22.5, "1,12,-36|-9,7.5,-44", Vector2(-4.5, -43.0)],
	[29.5, "-4,11,-35|-12.5,7.5,-45.5", Vector2(-4.5, -43.0)],
]
# Casts: [time, preset, target dummy index (-1 = cluster centre, on the ground)]
const CASTS := [
	[1.0, "emberBolt", 0],
	[3.5, "frostShards", 1],
	[6.0, "zap", 1],
	[9.5, "meteor", -1],
	[12.5, "voidOrb", 0],
	[15.0, "toxicCloud", 3],
	[18.0, "sunLance", 0],
	[20.5, "arcMissiles", 2],
	[23.5, "stormCrown", 1],
	[30.5, "stoneWall", 1],
	[32.5, "meteor", -1],
]
const END_TIME := 36.0

var t := 0.0
var shot := -1
var next_cast := 0
var cam: Camera3D
var target := Vector3.ZERO
var spots: Array = []


func _ready() -> void:
	var g := Game.I
	var args: Dictionary = g.main.get("args")
	if args.has("scale3d"):
		get_viewport().scaling_3d_scale = float(args["scale3d"])
	g.start("practice")
	g.player.practice_immortal = true
	spots = g.structures.dummy_spots.duplicate()
	cam = Camera3D.new()
	cam.fov = 62.0
	cam.near = 0.05
	cam.far = 600.0
	add_child(cam)
	_set_shot(0)


func _process(dt: float) -> void:
	var g := Game.I
	var p := g.player
	t += dt
	if shot + 1 < SHOTS.size() and t >= float(SHOTS[shot + 1][0]):
		_set_shot(shot + 1)
	p.mana = p.max_mana
	p.hp = p.max_hp
	if next_cast < CASTS.size():
		var c: Array = CASTS[next_cast]
		target = _target(int(c[2]))
		_aim(target, minf(1.0, dt * 5.0))
		if t >= float(c[0]):
			p.cooldowns.clear()
			var ok := g.cast_spell(g.presets[c[1]])
			print("demo t=%.2f cast %s ok=%s" % [t, c[1], ok])
			next_cast += 1
	if t >= END_TIME:
		print("DEMO DONE")
		get_tree().quit()


func _target(i: int) -> Vector3:
	var c := Vector3.ZERO
	if i >= 0:
		c = spots[i]
		c.y = Game.I.spells.ground_at(c.x, c.z, c.y + 1.0) + 1.1
		return c
	for s: Vector3 in spots:
		c += s
	c /= float(spots.size())
	c.y = Game.I.spells.ground_at(c.x, c.z, c.y + 1.0)
	return c


## Turns the player toward a point; k = 1 snaps, smaller values turn smoothly.
func _aim(at: Vector3, k := 1.0) -> void:
	var p := Game.I.player
	var d := at - p.eye()
	p.yaw = lerp_angle(p.yaw, atan2(-d.x, -d.z), k)
	p.pitch = lerpf(p.pitch, atan2(d.y, Vector2(d.x, d.z).length()), k)


func _set_shot(i: int) -> void:
	shot = i
	var g := Game.I
	var s: Array = SHOTS[i]
	var xz: Vector2 = s[2]
	var pos := Vector3(xz.x, 0.0, xz.y)
	pos.y = g.spells.ground_at(pos.x, pos.z, 30.0) + 0.05
	if g.player.global_position.distance_to(pos) > 0.5:
		g.player.global_position = pos
		g.player.velocity = Vector3.ZERO
	if next_cast < CASTS.size():
		_aim(_target(int(CASTS[next_cast][2])))
	var mode: String = s[1]
	if mode == "fp":
		g.player.camera.current = true
		g.ui.visible = true
	else:
		var parts := mode.split("|")
		cam.look_at_from_position(_vec(parts[0]), _vec(parts[1]), Vector3.UP)
		cam.current = true
		g.ui.visible = false
	print("demo t=%.2f shot %d %s" % [t, i, mode])


func _vec(s: String) -> Vector3:
	var p := s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2]))
