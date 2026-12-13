extends SceneTree
## Close look at the Archivist in daylight: on a plain stone floor built high above the valley (no walls or
## trees in the way; the game's own sun and sky), he floats in place, awake and idle, and a camera
## about 4 m away takes the front, three-quarter, side and back three-quarter views; then a pose sheet from
## the front three-quarter (read, cast, slam overhead, storm, chain). The HUD is hidden.
## Run (a render: under the render lock):
##   godot --path . --resolution 960x540 --fixed-fps 30 -s res://tools/boss_turntable.gd -- --start practice --quality 2 --out <prefix>
## Writes <prefix>_front.png, _q34.png, _side.png, _back.png, _pose_<action>.png. "--only a,b" limits the files.

const STUDIO_Y := 700.0

var main: Node
var f := 0
var out := "/tmp/archivist_tt"
var only: Array = []
var boss: Enemy
var ai: ArchivistAI
var ar: ArchivistRig
var cam: Camera3D
var spot := Vector3.ZERO
var yaw := 0.0
var t0 := -1
var plan: Array = []    # [frame offset, name, kind, arg]
var busy := false


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.has("--out"):
		out = a[a.find("--out") + 1]
	if a.has("--only"):
		only = String(a[a.find("--only") + 1]).split(",")
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


## No forge here: the read "fails" (he would write an offline counter).
func _stub(_ask: Array) -> Dictionary:
	return {error = "turntable"}


func _hud_off() -> void:
	for c in root.find_children("*", "CanvasLayer", true, false):
		(c as CanvasLayer).visible = false


func _cam(deg: float, dist: float, h: float, look_h: float) -> void:
	var fwd := boss.forward()
	fwd.y = 0.0
	fwd = fwd.normalized()
	var d := fwd.rotated(Vector3.UP, deg_to_rad(deg))
	var fl := ar.floor_y if ar.floor_y != -INF else spot.y
	cam.look_at_from_position(Vector3(spot.x, fl, spot.z) + d * dist + Vector3(0, h, 0), Vector3(spot.x, fl + look_h, spot.z), Vector3.UP)


func _shot(name_s: String) -> void:
	if not only.is_empty() and not only.has(name_s):
		return
	busy = true
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var p := "%s_%s.png" % [out, name_s]
	img.save_png(p)
	print("SHOT ", p, "  (clip %s %.2f)" % [ar.clip_name(), ar.clip_time()])
	busy = false


func _process(_dt: float) -> bool:
	f += 1
	var g: Game = Game.I
	if g == null or g.player == null:
		return false
	g.player.practice_immortal = true
	g.player.hp = g.player.max_hp
	if f == 10:
		for a in g.actors.duplicate():
			if a is Enemy:
				(a as Enemy).remove_me = true
		# the studio: a stone floor in the sky, a soft fill light
		var fl := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		bx.size = Vector3(90, 1, 90)
		cs.shape = bx
		fl.add_child(cs)
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(90, 90)
		mi.mesh = pm
		var fm := StandardMaterial3D.new()
		fm.albedo_color = Color(0.34, 0.32, 0.3)
		fm.roughness = 0.95
		mi.material_override = fm
		mi.position = Vector3(0, 0.5, 0)
		fl.add_child(mi)
		main.add_child(fl)
		fl.global_position = Vector3(0, STUDIO_Y - 0.5, 0)
		var fill := OmniLight3D.new()
		fill.light_energy = 0.8
		fill.omni_range = 30.0
		fill.light_color = Color(0.85, 0.88, 1.0)
		main.add_child(fill)
		fill.global_position = Vector3(6.0, STUDIO_Y + 5.0, -10.0)
		spot = Vector3(0, STUDIO_Y + 0.6, 0)
		boss = g.spawn_bot({pos = spot, tier = 1, creature = "archivist", level = 1.0})
		ai = boss.ai as ArchivistAI
		ar = boss.rig as ArchivistRig
		ai.awake = true
		ar.dormant = false   # waking him by hand skips the intro, which is what clears his dormant hunch
		ai.rest_t = 1e9
		yaw = boss.yaw
		ArchivistAI.counter_hook = _stub
		# the player waits 15 m in front of him (behind the cameras), so he looks this way
		var pp := spot + boss.forward() * 15.0
		pp.y = STUDIO_Y + 0.2
		g.player.global_position = pp
		cam = Camera3D.new()
		cam.fov = 66.0
		cam.far = 400.0
		main.add_child(cam)
		cam.current = true
		_hud_off()
		t0 = f
		var k := 75
		for v in [["front", 0.0, 4.4], ["q34", 38.0, 4.4], ["side", 90.0, 4.4], ["back", 150.0, 4.6]]:
			plan.append([k, v[0], "view", [v[1], v[2]]])
			k += 6
		# pose sheet: start an action, shoot at its key moment
		for pz in [["read", 1, 1.6], ["bolt", 4, 0.75], ["slam", 5, 1.0], ["storm", 6, 1.95], ["chain", 7, 1.5]]:
			k += 8
			plan.append([k, pz[0], "act", pz[1]])
			k += int(float(pz[2]) * 30.0)
			plan.append([k, "pose_" + pz[0], "pose", 0])
			k += 20
		plan.append([k + 10, "", "end", 0])
		print("turntable: boss at ", spot.snapped(Vector3.ONE * 0.1))
		return false
	if t0 < 0 or not is_instance_valid(boss):
		if f > 600:
			print("TURNTABLE FAIL no boss")
			quit()
			return true
		return false
	# he floats in place, facing the cameras
	boss.global_position = Vector3(spot.x, boss.global_position.y, spot.z)
	boss.velocity = Vector3.ZERO
	boss.yaw = yaw
	_hud_off()
	if busy:
		return false
	var k := f - t0
	while not plan.is_empty() and int(plan[0][0]) <= k:
		var it: Array = plan.pop_front()
		match String(it[2]):
			"view":
				if String(it[1]) == "front":
					print("turntable: he floats at y %.2f over the floor at %.2f" % [boss.global_position.y, ar.floor_y])
				_cam(float(it[3][0]), float(it[3][1]), 2.3, 2.35)
				_shot(String(it[1]))
				return false
			"act":
				ai._begin(int(it[3]))
				_cam(32.0, 7.0, 2.4, 2.6)
			"pose":
				_cam(32.0, 7.0, 2.4, 2.6)
				_shot(String(it[1]))
				return false
			"end":
				print("TURNTABLE DONE")
				ArchivistAI.counter_hook = Callable()   # a static lambda bound to this script would hang the exit
				quit()
				return true
	return false
