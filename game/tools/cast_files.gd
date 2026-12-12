extends SceneTree
## Loads spells from JSON files (as the server saves them, or {"spell": {...}}), normalizes them like the
## network does and casts each one in practice mode at a training dummy. Prints what every spell spawned
## and the damage it did; with --out it also saves side-view screenshots at set times after each cast.
## Headless check:
##   godot --headless --path . --fixed-fps 30 -s tools/cast_files.gd -- --spells /dir/or/a.json,b.json --start practice
## Screenshots (needs a GPU or Mesa lavapipe, one render at a time):
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       -s tools/cast_files.gd -- --spells DIR --out /tmp/shots/cf --times 0.4,1.2 --start practice [--only 2,5]

const Rules := preload("res://scripts/spell_rules.gd")

var files: Array = []
var spells: Array = []
var names: Array = []
var prefix := ""
var times: Array = [0.5, 1.4]
var only: Array = []
var main: Node
var cam: Camera3D
var frame := 0
var idx := -1
var t := 0.0
var shot_i := 0
var spot := {}            # player position, target, yaw
var hp0 := 0.0
var errors := 0
const WARM := 40
const RUN := 3.2           # seconds per spell


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		match a[i]:
			"--spells":
				for p in a[i + 1].split(","):
					if DirAccess.dir_exists_absolute(p):
						for f in DirAccess.get_files_at(p):
							if f.ends_with(".json"):
								files.append(p.path_join(f))
					else:
						files.append(p)
			"--out":
				prefix = a[i + 1]
			"--times":
				times = Array(a[i + 1].split(",")).map(func(x: String) -> float: return float(x))
			"--only":
				only = Array(a[i + 1].split(",")).map(func(x: String) -> int: return int(x))
		i += 1
	files.sort()
	for k in files.size():
		if not only.is_empty() and not only.has(k + 1):
			continue
		var raw = JSON.parse_string(FileAccess.get_file_as_string(files[k]))
		if not raw is Dictionary:
			printerr("CAST FILES: cannot read ", files[k])
			errors += 1
			continue
		if raw.get("spell") is Dictionary:
			raw = raw.spell
		var sp: Dictionary = Rules.normalize_spell(raw)
		for key in ["soundId", "soundUrls"]:
			if raw.has(key):
				sp[key] = raw[key]
		spells.append(sp)
		names.append(files[k].get_file().get_basename())
	print("CAST FILES: %d spells" % spells.size())
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(dt: float) -> bool:
	frame += 1
	if frame == 5:
		var g: Game = Game.I
		for sp in spells:
			SpellLook.warm(sp, main)
		if prefix != "":
			for c in root.find_children("*", "CanvasLayer", true, false):
				(c as CanvasLayer).visible = false
		cam = Camera3D.new()
		cam.fov = 55.0
		cam.far = 600.0
		root.add_child(cam)
		cam.current = true
		_pick_spot()
	if frame < WARM:
		return false
	if idx == -1 or t >= RUN:
		if idx >= 0:
			_report()
		idx += 1
		if idx >= spells.size():
			print("CAST FILES DONE errors=%d" % errors)
			quit()
			return true
		_begin(idx)
	t += dt
	_hold_player()
	if prefix != "" and shot_i < times.size() and t >= float(times[shot_i]) + float(spot.get("charge", 0.0)):
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s_%d_%s_%.1fs.png" % [prefix, idx + 1, names[idx], times[shot_i]]
		img.save_png(path)
		print("saved ", path)
		shot_i += 1
	return false


## A dummy in the training yard and a firing spot 13 m from it, towards the open courtyard.
func _pick_spot() -> void:
	var g: Game = Game.I
	var dummies: Array = g.actors.filter(func(x: Actor) -> bool: return x.get("dummy") == true)
	var target: Vector3 = dummies[0].global_position if not dummies.is_empty() else g.player.global_position + Vector3(0, 0, -13)
	var away: Vector3 = g.player.global_position - target
	away.y = 0.0
	away = away.normalized() if away.length() > 0.5 else Vector3(0, 0, 1)
	var p := target + away * 13.0
	p.y = TD.height_at(p.x, p.z)
	var tgt_y := target + Vector3(0, 1.3, 0)
	spot = {pos = p, target = tgt_y, yaw = atan2(away.x, away.z), side = away.cross(Vector3.UP).normalized()}


func _hold_player() -> void:
	var pl: Player = Game.I.player
	pl.global_position = spot.pos
	pl.velocity = Vector3.ZERO
	pl.yaw = spot.yaw
	var eye: Vector3 = pl.camera.global_position if pl.camera else spot.pos + Vector3(0, 1.6, 0)
	var d: Vector3 = spot.target - eye
	pl.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func _begin(k: int) -> void:
	var g: Game = Game.I
	g.spells.clear()
	VfxLayers.clear_all()
	var pl: Player = g.player
	pl.cooldowns.clear()
	pl.mana = pl.max_mana
	pl.hp = pl.max_hp
	_hold_player()
	hp0 = _dummy_hp()
	var sp: Dictionary = spells[k]
	var self_cast := true
	for e in sp.effects:
		if e.type in ["projectile", "beam", "chain", "rain", "zone", "explosion", "wall"]:
			self_cast = false
	var mid: Vector3 = (spot.pos + spot.target) * 0.5 if not self_cast else spot.pos + Vector3(0, 1.4, 0)
	var dist := 8.5 if not self_cast else 4.5
	var cp: Vector3 = mid + spot.side * dist + Vector3(0, 2.2 if not self_cast else 1.2, 0)
	cp.y = maxf(cp.y, TD.height_at(cp.x, cp.z) + 1.2)
	cam.look_at_from_position(cp, mid + Vector3(0, 0.6, 0), Vector3.UP)
	spot.charge = g.spells.charge_time(sp)
	t = 0.0
	shot_i = 0
	var ok := g.cast_spell(sp)
	print("CAST %d %s (%s): cast=%s charge=%.2f effects=%s" % [k + 1, sp.name, names[k], ok, spot.charge,
		sp.effects.map(func(e: Dictionary) -> String: return e.type)])
	if not ok:
		errors += 1


func _report() -> void:
	var s: Spells = Game.I.spells
	print("  -> projectiles=%d beams=%d zones=%d walls=%d summons=%d glows=%d layer_particles=%d dummy_damage=%.0f" % [
		s.projectiles.size(), s.beams.size(), s.zones.size(), s.walls.size(), s.summons.size(), s.glows.size(),
		VfxLayers.live_particles(), hp0 - _dummy_hp()])


func _dummy_hp() -> float:
	var sum := 0.0
	for a in Game.I.actors:
		if a.get("dummy") == true:
			sum += a.hp
	return sum
