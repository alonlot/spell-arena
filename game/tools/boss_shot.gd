extends SceneTree
## Screenshots of the Archivist boss in a real dungeon boss room (one run, several pictures): intro, read,
## the counter page, the slam (telegraph and impact), the chain grab, the page storm, death.
## Run (under the render lock):
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##     -s res://tools/boss_shot.gd -- --start dungeon --dungeon ruins --dseed 7 --dview boss \
##     --boss archivist --out /tmp/shots/arch [--only intro,read,...]

const Rules := preload("res://scripts/spell_rules.gd")

var main: Node
var f := 0
var out := "/tmp/arch"
var only: Array = []
var boss: Enemy
var ai: ArchivistAI
var ar: ArchivistRig
var cam: Camera3D
var t0 := -1
var done := {}
var forced := false
var killed_f := -1
var player_set := false
var found := false
var entered := false


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		out = a[i + 1]
	i = a.find("--only")
	if i >= 0 and i + 1 < a.size():
		only = Array(a[i + 1].split(","))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	ArchivistAI.counter_hook = func(ask: Array) -> Dictionary:
		await create_timer(0.3).timeout
		var sp := Rules.normalize_spell({name = "Murus Aquae", meaning = "Wall of Water", element = "water",
			flavor = "Fire? I have read about fire. Chapter one.", colors = ["#3fa8ff", "#dff4ff"],
			effects = [{type = "shield", amount = 40, duration = 8, reflect = true}]})
		return {spell = sp, source = "claude", ms = 300}


func _shot(name_s: String) -> void:
	if done.has(name_s):
		return
	done[name_s] = true
	if not only.is_empty() and not only.has(name_s):
		return
	var img := root.get_texture().get_image()
	var p := "%s_%s.png" % [out, name_s]
	img.save_png(p)
	print("SHOT ", p, "  (clip %s %.2f, phase %d)" % [ar.clip_name(), ar.clip_time(), ai.phase])


func _aim_cam(side_deg: float, dist: float, h: float, look_h: float) -> void:
	var fwd := boss.forward()
	fwd.y = 0.0
	fwd = fwd.normalized()
	var dir := fwd.rotated(Vector3.UP, deg_to_rad(side_deg))
	var base := boss.global_position
	var fl := ar.floor_y if ar.floor_y != -INF else base.y
	var p := Vector3(base.x, fl, base.z) + dir * dist + Vector3(0, h, 0)
	cam.look_at_from_position(p, Vector3(base.x, fl + look_h, base.z), Vector3.UP)


func _process(_dt: float) -> bool:
	f += 1
	var g: Game = Game.I
	if g == null or g.player == null:
		return false
	g.player.practice_immortal = true
	g.player.hp = g.player.max_hp
	if not found:
		var dg := g.dungeon
		if dg and dg.gen and not entered:
			# walk into the middle of the boss room: it wakes and the boss appears
			entered = true
			var r: Dictionary = dg.gen.rooms[dg.gen.boss_room]
			g.player.global_position = (r.c as Vector3) + Vector3(0, 0.3, 0)
		var b = g.dungeon.boss if g.dungeon else null
		if b != null and is_instance_valid(b) and (b as Enemy).ai is ArchivistAI:
			boss = b
			found = true
			ai = boss.ai as ArchivistAI
			ar = boss.rig as ArchivistRig
			cam = Camera3D.new()
			cam.fov = 62.0
			cam.far = 300.0
			main.add_child(cam)
			cam.current = true
			for k in 3:
				BossLedger.note(1, g.presets["emberBolt"])
			BossLedger.note(1, g.presets["stormCrown"])
			print("boss found at frame ", f)
		if f > 30 * 90:
			print("BOSS SHOT FAIL no boss")
			_quit()
			return true
		return false
	if not player_set:
		# the player stands 11 m in front of him, so he wakes
		player_set = true
		var p := boss.global_position + boss.forward() * 11.0
		p.y = g.spells.ground_at(p.x, p.z, p.y + 3.0) + 0.1
		g.player.global_position = p
		t0 = f
	var t := (f - t0) / 30.0
	if not is_instance_valid(boss):
		print("BOSS SHOT DONE (boss gone) ", done.keys())
		_quit()
		return true
	var clip := ar.clip_name()
	var ct := ar.clip_time()
	# keep the player in his sight (the chain may throw them)
	if g.player.global_position.distance_to(boss.global_position) > 18.0:
		var p2 := boss.global_position + boss.forward() * 11.0
		p2.y = g.spells.ground_at(p2.x, p2.z, p2.y + 3.0) + 0.1
		g.player.global_position = p2
	if killed_f < 0:
		_aim_cam(28.0, 12.5, 2.1, 3.0)
	if clip == "intro" and ct >= 2.75:
		_aim_cam(18.0, 10.5, 1.9, 2.9)
		_shot("intro")
	elif clip == "read" and ct >= 1.85:
		_aim_cam(40.0, 12.0, 2.4, 2.8)
		_shot("read")
	elif clip == "cast" and ct >= 0.25 and not done.has("counter"):
		_aim_cam(10.0, 12.0, 2.0, 4.6)
		_shot("counter")
	elif clip == "slam" and ct >= 1.05 and not done.has("slam_tele"):
		_aim_cam(35.0, 15.0, 3.2, 2.2)
		_shot("slam_tele")
	elif clip == "slam" and ct >= 1.52:
		_aim_cam(35.0, 15.0, 3.2, 2.2)
		_shot("slam_hit")
	elif clip == "chain" and ct >= 1.55:
		_aim_cam(70.0, 12.0, 2.5, 2.6)
		_shot("chain")
	elif clip == "storm" and ct >= 1.95:
		_aim_cam(20.0, 14.0, 2.4, 3.2)
		_shot("storm")
	# after the counter is cast: his attacks, then death
	if done.has("counter") and not forced and clip == "":
		forced = true
		ai.queue = [5, 7, 6]
		ai.rest_t = 0.0
	if done.has("storm") and killed_f < 0 and clip == "":
		killed_f = f
		Actor.hint_element = "holy"
		boss.take_damage(boss.hp + 100.0, g.player)
	if killed_f > 0:
		var dt := (f - killed_f) / 30.0
		_aim_cam(25.0, 10.0, 2.0, 2.0)
		if dt >= 1.1:
			_shot("death1")
		if dt >= 3.0:
			_shot("death2")
		if dt >= 3.2:
			print("BOSS SHOT DONE ", done.keys())
			_quit()
			return true
	if t > 120.0:
		print("BOSS SHOT TIMEOUT ", done.keys())
		_quit()
		return true
	return false


func _quit() -> void:
	ArchivistAI.counter_hook = Callable()   # a static lambda bound to this script would hang the exit
	quit()
