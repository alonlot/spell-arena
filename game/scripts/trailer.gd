extends Node
## Trailer shots. main.gd adds this with "-- --trailer <shot>"; each shot is one short clip:
##   godot --path . --resolution 1280x720 --write-movie out/vale.avi --fixed-fps 30 -- --trailer vale --scale3d 0.75
## The clips are cut together (with music and title cards) by tools/make_trailer.sh.
## "--still T --out file.png" saves one frame at T seconds instead (to check the framing).
## Spells come from data/trailer_spells.json (forged by Claude in earlier tests) and data/presets.json.

const SPELLS_FILE := "res://data/trailer_spells.json"
const YARD := Vector3(0, 7, -55)

var shot := ""
var t := 0.0
var dur := 6.0
var cam: Camera3D
var keys: Array = []          # [t, pos, look]
var events: Array = []        # [t, callable]
var _ev := 0
var spells := {}
var still_t := -1.0
var still_out := ""
var foes: Array = []
var _follow: Node3D
var _follow_off := Vector3.ZERO
var ext := true               # the trailer camera is used (false: the player's own eyes)
var cam_tick := Callable()    # a shot that moves the camera itself each frame (instead of keys)


func _ready() -> void:
	var g := Game.I
	var args: Dictionary = g.main.get("args")
	shot = args.get("trailer", "vale")
	if args.has("scale3d"):
		get_viewport().scaling_3d_scale = float(args["scale3d"])
	if args.has("still"):
		still_t = float(args["still"])
		still_out = args.get("out", "/tmp/still.png")
	spells = JSON.parse_string(FileAccess.get_file_as_string(SPELLS_FILE))
	cam = Camera3D.new()
	cam.fov = 58.0
	cam.near = 0.05
	cam.far = 900.0
	add_child(cam)
	if g.music:
		g.music.set_volume(0.0)   # the trailer gets one music track in the edit
	g.audio.tts = false
	call("_shot_" + shot)
	if args.has("tdur"):
		dur = float(args["tdur"])   # short test clips
	if keys.is_empty():
		keys = [[0.0, Vector3(0, 30, 40), YARD]]
	if ext:
		_camera()
	print("TRAILER shot %s, %.1f s" % [shot, dur])


func _process(dt: float) -> void:
	var g := Game.I
	t += dt
	var p := g.player
	p.mana = p.max_mana
	p.hp = p.max_hp
	while _ev < events.size() and t >= float(events[_ev][0]):
		(events[_ev][1] as Callable).call()
		_ev += 1
	if cam_tick.is_valid():
		cam_tick.call(dt)
	elif ext:
		_camera()
	if still_t >= 0.0 and t >= still_t:
		get_viewport().get_texture().get_image().save_png(still_out)
		print("TRAILER still %s t=%.2f" % [still_out, t])
		get_tree().quit()
	elif t >= dur:
		print("TRAILER DONE %s" % shot)
		get_tree().quit()


# ---------------------------------------------------------------- camera
func _camera() -> void:
	if keys.size() == 1 or t <= float(keys[0][0]):
		_look(keys[0][1], keys[0][2])
		return
	var i := 0
	while i + 1 < keys.size() and t > float(keys[i + 1][0]):
		i += 1
	if i + 1 >= keys.size():
		_look(keys[-1][1], keys[-1][2])
		return
	var a: Array = keys[i]
	var b: Array = keys[i + 1]
	var u := clampf((t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.001), 0.0, 1.0)
	var s := u * u * (3.0 - 2.0 * u) if keys.size() == 2 else u
	# Catmull-Rom through the keys (smooth speed through the middle keys)
	var p0: Vector3 = keys[maxi(i - 1, 0)][1]
	var p3: Vector3 = keys[mini(i + 2, keys.size() - 1)][1]
	var l0: Vector3 = keys[maxi(i - 1, 0)][2]
	var l3: Vector3 = keys[mini(i + 2, keys.size() - 1)][2]
	var pos := _cr(p0, a[1], b[1], p3, s)
	var look := _cr(l0, a[2], b[2], l3, s)
	_look(pos, look)


func _cr(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, u: float) -> Vector3:
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * u + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u * u + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u * u * u)


func _look(pos: Vector3, look: Vector3) -> void:
	if _follow and is_instance_valid(_follow):
		pos += _follow.global_position
		look += _follow.global_position
	if pos.distance_to(look) < 0.01:
		return
	# like a third-person camera: never behind a wall, it slides toward what it looks at
	var q := PhysicsRayQueryParameters3D.create(look, pos)
	q.collision_mask = 1
	var hit := cam.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		var hp: Vector3 = hit.position
		pos = hp + (look - hp).normalized() * 0.6
	cam.look_at_from_position(pos, look, Vector3.UP)
	cam.current = true


## The trailer camera (on) or the player's own eyes (off). The trailer camera draws the player's body
## (Player.body) and never the first-person arms (Player render layers).
func _external(on: bool) -> void:
	var g := Game.I
	ext = on
	g.ui.visible = not on
	g.player.fp_root().visible = not on
	if not on:
		g.player.camera.current = true
	else:
		cam.current = true


# ---------------------------------------------------------------- helpers
func _gy(x: float, z: float, from := 60.0) -> float:
	return Game.I.spells.ground_at(x, z, from)


func _g(x: float, z: float, up := 0.0, from := 60.0) -> Vector3:
	return Vector3(x, _gy(x, z, from) + up, z)


func _place(pos: Vector3, look_at_pos: Vector3) -> void:
	var p := Game.I.player
	p.global_position = pos + Vector3(0, 0.05, 0)
	p.velocity = Vector3.ZERO
	_aim(look_at_pos)


func _aim(at: Vector3) -> void:
	var p := Game.I.player
	var d := at - p.eye()
	p.yaw = atan2(-d.x, -d.z)
	p.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func _spell(k: String) -> Dictionary:
	if spells.has(k):
		return (spells[k] as Dictionary).duplicate(true)
	return (Game.I.presets[k] as Dictionary).duplicate(true)


func _cast(k: String, at: Vector3) -> void:
	var g := Game.I
	_aim(at)
	g.player.cooldowns.clear()
	var sp := _spell(k)
	SpellLook.warm(sp, g.main)
	var ok := g.cast_spell(sp)
	print("TRAILER t=%.2f cast %s (%s) ok=%s" % [t, sp.name, sp.get("meaning", ""), ok])


## Speaks words into the game's real spell flow (on_spoken: the book writes, binds, turns the page, shows
## the card and casts). The forge server is stood in for by the trailer spell k, ready after secs.
func _forge_say(words: String, k: String, secs: float) -> void:
	var g := Game.I
	g.forge_hook = func(_w: String) -> Dictionary:
		await get_tree().create_timer(secs).timeout
		print("TRAILER t=%.2f forged %s" % [t, k])
		return {spell = _spell(k), source = "claude", ms = secs * 1000.0}
	if not g.ux_event.is_connected(_on_ux):
		g.ux_event.connect(_on_ux)
	g.player.cooldowns.clear()
	g.on_spoken(words)


func _on_ux(what: String, _data: Dictionary) -> void:
	print("TRAILER t=%.2f ux %s" % [t, what])


func _foe(pos: Vector3, opts := {}) -> Enemy:
	var o := {pos = pos, tier = 1, knight = true}
	o.merge(opts, true)
	var e: Enemy = Game.I.spawn_bot(o)
	foes.append(e)
	return e


func _at(time: float, f: Callable) -> void:
	events.append([time, f])
	events.sort_custom(func(a, b): return a[0] < b[0])


func _start(mode: String, time_preset: String) -> void:
	var g := Game.I
	g.start(mode)
	g.player.practice_immortal = true
	g.intermission = 9999.0
	var w = g.main.get("world")
	if w and w.has_method("set_time_preset"):
		w.set_time_preset(time_preset, true)


# ================================================================ shots
## The vale at dawn: high over the lake, toward the castle.
func _shot_vale() -> void:
	dur = 7.0
	_start("practice", "dawn")
	_external(true)
	_place(YARD + Vector3(0, 0, 12), YARD)
	keys = [
		[0.0, Vector3(-100, 46, 88), Vector3(-36, 8, 6)],
		[3.5, Vector3(-62, 34, 52), Vector3(-5, 12, -30)],
		[7.0, Vector3(-30, 26, 10), Vector3(0, 14, -50)],
	]


## The village by day, low and slow.
func _shot_village() -> void:
	dur = 4.5
	_start("practice", "day")
	_external(true)
	var v := Vector3(TD.VILLAGE.x, 0, TD.VILLAGE.z)
	keys = [
		[0.0, _g(v.x - 22, v.z + 14, 2.2), _g(v.x, v.z, 3.0)],
		[4.5, _g(v.x - 14, v.z + 6, 2.6), _g(v.x + 8, v.z - 6, 3.5)],
	]


## First person: say a spell, the book writes it (the real forge-wait), it binds and is cast.
## Timed to the narration: "...and the book writes the spell for you. In Latin, of course."
func _shot_speak() -> void:
	dur = 11.0
	_start("practice", "day")
	var g := Game.I
	var d: Vector3 = g.structures.dummy_spots[1]
	var target := _g(d.x, d.z, 1.1, d.y + 3.0)
	_place(_g(d.x + 9.0, d.z + 9.0, 0.0, d.y + 3.0), target)
	g.player.pitch += 0.05
	_external(false)
	g.show_page(0, false)
	_at(0.3, func(): g.ui.ptt("live", "[i]listening ...[/i]"); g.player.book_read = 1.2)
	_at(1.6, func(): g.ui.ptt("live", "» \"a beam of light from the heavens\""))
	_at(2.3, func(): _aim(target); _forge_say("a beam of light from the heavens", "beam", 3.6))


## "In my day, a wizard studied for forty years... to cast one small fireball." A sad little orb
## (forged by Claude from "one very small, sad, slow little fireball") wobbles at a training dummy.
func _shot_fizzle() -> void:
	dur = 7.0
	_start("practice", "day")
	_external(true)
	var g := Game.I
	var d: Vector3 = g.structures.dummy_spots[0]
	var target := _g(d.x, d.z, 1.1, d.y + 3.0)
	var to_d := Vector3(d.x, 0, d.z)
	var hp := _g(d.x + 8.0, d.z + 3.0, 0.0, d.y + 3.0)
	_place(hp, target)
	var fwd := (to_d - Vector3(hp.x, 0, hp.z)).normalized()
	var side := fwd.cross(Vector3.UP)
	var mid := (hp + target) * 0.5
	keys = [
		[0.0, hp - fwd * 3.0 + side * 2.6 + Vector3(0, 2.0, 0), hp + fwd * 2.0 + Vector3(0, 1.4, 0)],
		[3.6, hp - fwd * 2.2 + side * 2.0 + Vector3(0, 1.8, 0), hp + fwd * 2.5 + Vector3(0, 1.4, 0)],
		[3.61, mid + side * 5.5 + Vector3(0, 1.4, 0), mid + Vector3(0, 1.1, 0)],
		[7.0, mid + side * 4.2 + fwd * 1.5 + Vector3(0, 1.3, 0), target + Vector3(0, -0.1, 0)],
	]
	_at(0.2, func(): g.player.book_read = 3.5)
	_at(4.2, func(): _cast("tiny", target))


## Four custom spells at the training dummies, on the narration: "Spears of black ice. Burning ravens.
## A whole galaxy that eats things. ... Fine. Why not." (the paper crane)
func _shot_montage() -> void:
	dur = 10.0
	_start("practice", "day")
	_external(true)
	var g := Game.I
	var sp: Array = g.structures.dummy_spots
	var c := Vector3.ZERO
	for s: Vector3 in sp:
		c += s
	c /= float(sp.size())
	var hp := _g(c.x + 12.0, c.z + 6.0, 0.0, c.y + 3.0)
	_place(hp, c)
	var tg := func(i: int) -> Vector3:
		var s: Vector3 = sp[i]
		return _g(s.x, s.z, 1.1, s.y + 3.0)
	var mid := _g(c.x, c.z, 0.0, c.y + 3.0)
	var side := -(hp - mid).normalized().cross(Vector3.UP)   # toward the open, northern part of the yard
	keys = [
		[0.0, hp + side * 5.0 + Vector3(0, 2.2, 3.5), mid + Vector3(0, 1.2, 0)],
		[2.3, hp + side * 4.2 + Vector3(0, 1.9, 2.3), mid + Vector3(0, 1.2, 0)],
		[2.31, mid + side * 9.0 + Vector3(-2.0, 2.5, 0), mid + Vector3(0, 1.0, 0)],
		[3.9, mid + side * 8.2 + Vector3(-3.0, 3.0, 0), mid + Vector3(0, 1.0, 0)],
		[3.91, hp + Vector3(0, 9.0, 0) + side * 6.0, mid],
		[7.5, hp + Vector3(0, 12.0, 0) + side * 3.0, mid],
		[7.51, hp + (hp - mid).normalized() * 6.0 + Vector3(0, 2.0, 0), mid + Vector3(0, 1.5, 0)],
		[10.0, hp + (hp - mid).normalized() * 4.5 + Vector3(0, 2.5, 0), mid + Vector3(0, 1.5, 0)],
	]
	_at(0.3, func(): _cast("spear", tg.call(0)))
	_at(2.45, func(): _cast("ravens", tg.call(1)))
	_at(4.1, func(): _cast("galaxy", mid + Vector3(0, 0.5, 0)))
	_at(7.7, func(): _cast("crane", tg.call(3)))


## "You may ask for a thousand swords. The book will give you twenty-four." The real forge made
## Mille Gladii Sacri (Thousand Holy Swords): 24 homing blades. First person while it is spoken and
## written, then from behind as the blades find a squad of knights.
func _shot_swords() -> void:
	dur = 10.5
	_start("practice", "day")
	var g := Game.I
	var hp := _g(-2.0, -46.0, 0.0, 12.0)
	var fdir := Vector3(0, 0, -1)
	_place(hp, hp + fdir * 10.0 + Vector3(0, 1.0, 0))
	for i in 6:
		var fp := hp + fdir * (15.0 + (i % 2) * 2.5) + Vector3(-5.0 + i * 2.0, 0, 0)
		_foe(_g(fp.x, fp.z, 0.0, 12.0))
	_external(false)
	g.show_page(0, false)
	var words := "a thousand divine swords, homing to my enemies"
	_at(0.3, func(): g.ui.ptt("live", "[i]listening ...[/i]"); g.player.book_read = 1.2)
	_at(1.3, func(): g.ui.ptt("live", "» \"%s\"" % words))
	_at(1.9, func(): _aim(hp + fdir * 14.0 + Vector3(0, 1.0, 0)); _forge_say(words, "swords", 3.2))
	_at(5.5, func(): _external(true))
	keys = [
		[0.0, hp + Vector3(1.6, 2.4, 3.2), hp + fdir * 12.0 + Vector3(0, 1.0, 0)],
		[5.5, hp + Vector3(1.6, 2.4, 3.2), hp + fdir * 12.0 + Vector3(0, 1.0, 0)],
		[8.0, hp + Vector3(2.4, 3.2, 1.0), hp + fdir * 14.0 + Vector3(0, 1.0, 0)],
		[10.5, hp + fdir * 5.0 + Vector3(5.5, 3.0, 0), hp + fdir * 15.5 + Vector3(0, 1.0, 0)],
	]


## The newer kinds, on the narration: "Shields that throw spells back. Copies of yourself, to confuse
## your enemies. Creatures that fight for you. Wings, if you must."
func _shot_kinds() -> void:
	dur = 10.5
	_start("practice", "day")
	_external(true)
	var g := Game.I
	var hp := _g(-2.0, -46.0, 0.0, 12.0)
	var fdir := Vector3(0, 0, -1)
	_place(hp, hp + fdir * 10.0)
	var fpos: Array = [hp + fdir * 16.0 + Vector3(-3, 0, 0), hp + fdir * 17.0 + Vector3(2.5, 0, 0), hp + fdir * 15.0 + Vector3(5, 0, 0)]
	for i in 3:
		var fp: Vector3 = fpos[i]
		_foe(_g(fp.x, fp.z, 0.0, 12.0), {knight = false, tier = 1, kit = g.kits[0][i % g.kits[0].size()]})
	var side := Vector3(1, 0, 0)
	keys = [
		[0.0, hp + side * 4.5 + Vector3(0, 1.8, 3.0), hp + fdir * 6.0 + Vector3(0, 1.2, 0)],
		[2.5, hp + side * 3.8 + Vector3(0, 2.0, 2.0), hp + fdir * 6.0 + Vector3(0, 1.2, 0)],
		[2.51, hp + side * -6.0 + Vector3(0, 3.0, -3.0), hp + fdir * 9.0 + Vector3(0, 0.8, 0)],
		[5.9, hp + side * -5.0 + Vector3(0, 4.0, -1.0), hp + fdir * 9.0 + Vector3(0, 0.8, 0)],
		[5.91, hp + side * 7.0 + Vector3(0, 2.2, -6.0), hp + Vector3(0, 1.0, 0)],
		[8.0, hp + side * 6.2 + Vector3(0, 2.6, -4.5), hp + Vector3(0, 1.0, 0)],
		[8.01, hp + side * 5.0 + Vector3(0, 1.4, 2.5), hp + Vector3(0, 2.4, 0)],
		[10.5, hp + side * 4.0 + Vector3(0, 3.5, 4.5), hp + Vector3(0, 4.0, -2.0)],
	]
	_at(0.2, func(): _cast("mirror", hp + fdir * 10.0 + Vector3(0, 1, 0)))
	_at(2.65, func(): _cast("legion", hp + fdir * 10.0))
	_at(6.05, func(): _cast("wolves", hp + fdir * 10.0))
	_at(8.1, func(): _cast("phoenix", hp + fdir * 12.0 + Vector3(0, 2, 0)))
	_at(8.6, func(): Input.action_press("jump"))
	_at(10.3, func(): Input.action_release("jump"))


## "Bring your friends. They can hear you when you are close. A pity, because you will scream."
## Three friendly wizards beside the player at the castle gate; knights charge; a meteor at "scream".
func _shot_battle() -> void:
	dur = 7.0
	_start("battle", "day")
	_external(true)
	var g := Game.I
	var gate := _g(0.0, -30.0, 0.0, 14.0)
	_place(gate + Vector3(0, 0, -1.0), gate + Vector3(0, 1.0, 20.0))
	for i in 3:
		var fx: float = [-3.0, 2.6, 5.2][i]
		_foe(_g(gate.x + fx, gate.z - 0.5 - (i % 2) * 1.2, 0.0, 30.0), {team = 0, knight = false, tier = 1, kit = g.kits[0][i % g.kits[0].size()]})
	for i in 9:
		var x := -9.0 + i * 2.3 + randf_range(-0.6, 0.6)
		var z := 8.0 + randf_range(-3.0, 3.0) + (i % 3) * 2.0
		if i % 3 == 2:
			_foe(_g(x, z, 0.0, 30.0), {knight = false, tier = 0, kit = g.kits[0][i % g.kits[0].size()]})
		else:
			_foe(_g(x, z, 0.0, 30.0))
	keys = [
		[0.0, gate + Vector3(-1.0, 2.6, -6.5), gate + Vector3(1.0, 1.4, 4.0)],
		[3.6, gate + Vector3(-2.5, 3.2, -5.0), gate + Vector3(0.5, 1.2, 8.0)],
		[3.61, gate + Vector3(-9.0, 5.5, -3.0), gate + Vector3(0, 0.5, 18.0)],
		[7.0, gate + Vector3(-7.0, 4.0, 1.5), gate + Vector3(0, 0.5, 18.0)],
	]
	_at(1.0, func(): _cast("ravens", gate + Vector3(-2, 1.2, 14.0)))
	_at(4.3, func(): _cast("meteor", gate + Vector3(0, 0, 20.0)))


## Night in the village: a lantern wisp and fire light the street.
func _shot_night() -> void:
	dur = 6.0
	_start("practice", "night")
	_external(true)
	var v := Vector3(TD.VILLAGE.x, 0, TD.VILLAGE.z)
	# a street spot with open ground for the wizard, the camera and the targets (no roof above any)
	var hp := _open_spot(v, [Vector3(-5.0, 0, 6.0), Vector3(-2.5, 0, 7.5), Vector3(3.0, 0, -3.0), Vector3(3.0, 0, -4.0)])
	_place(hp, _g(hp.x + 10.0, hp.z - 8.0, 1.0))
	keys = [
		[0.0, hp + Vector3(-5.0, 2.2, 6.0), hp + Vector3(2.0, 1.4, -3.0)],
		[6.0, hp + Vector3(-2.5, 2.8, 7.5), hp + Vector3(3.0, 1.8, -4.0)],
	]
	_at(0.4, func(): _cast("lantern", hp + Vector3(3.0, 1.5, -3.0)))
	_at(2.8, func(): _cast("emberBolt", hp + Vector3(9.0, 1.2, -8.0)))
	_at(4.2, func(): _cast("spear", hp + Vector3(8.0, 1.4, -9.0)))


## A point near center where the ground is open (no building or roof over it) at the point and at
## each offset, and the camera offsets (the first two) see the point. For shots in the village.
func _open_spot(center: Vector3, offs: Array) -> Vector3:
	var space := Game.I.player.get_world_3d().direct_space_state
	for r in [0.0, 6.0, 10.0, 14.0, 18.0, 24.0]:
		for k in 16:
			var a := k * TAU / 16.0
			var x: float = center.x + cos(a) * r
			var z: float = center.z + sin(a) * r
			var ok := absf(_gy(x, z) - TD.height_at(x, z)) < 0.4
			# the market stalls and the well (structures.gd) have roofs with no collision: keep the
			# wizard, the targets and the camera's line of sight away from them
			var pts: Array = [Vector2(x, z)]
			for o in offs:
				pts.append(Vector2(x + (o as Vector3).x, z + (o as Vector3).z))
			for av in [Vector2(-6.0, 3.0), Vector2(5.0, 5.0), Vector2(0.0, -7.0), Vector2.ZERO]:
				var c2 := Vector2(center.x, center.z) + (av as Vector2)
				for pt in pts:
					ok = ok and (pt as Vector2).distance_to(c2) > 3.8
				for i in mini(2, offs.size()):
					var seg := Geometry2D.get_closest_point_to_segment(c2, pts[0], pts[i + 1])
					ok = ok and seg.distance_to(c2) > 3.0
			for o in offs:
				var ox: float = x + (o as Vector3).x
				var oz: float = z + (o as Vector3).z
				ok = ok and absf(_gy(ox, oz) - TD.height_at(ox, oz)) < 0.4
			if not ok:
				continue
			var hp := _g(x, z)
			for i in mini(2, offs.size()):
				var c: Vector3 = hp + offs[i] + Vector3(0, 2.5, 0)
				var q := PhysicsRayQueryParameters3D.create(c, hp + Vector3(0, 1.5, 0))
				q.collision_mask = 1
				ok = ok and space.intersect_ray(q).is_empty()
			if ok:
				print("TRAILER open spot r=%.0f a=%d at %s" % [r, k, hp])
				return hp
	print("TRAILER no open spot near %s" % center)
	return _g(center.x - 6.0, center.z + 4.0)


## Capture the flag: "Two castles. Two flags. Carry theirs home... or just pull it toward you with magic.
## It is not cheating. I checked." Both castles from the air, then a blue wizard drags the red flag
## to himself with a grab spell, takes it and walks home with it on his back.
func _shot_ctf() -> void:
	dur = 11.0
	_start("ctf", "day")
	var g := Game.I
	var c: Ctf = g.ctf
	if c.bot:
		c.bot.remove()
	_external(true)
	# the road south of Greywatch, open ground; the red flag lies 9 m further south
	var hp := _g(0.0, -14.0, 0.0, 30.0)
	var fp := _g(0.6, -5.0, 0.0, 30.0)
	_place(hp, fp + Vector3(0, 0.4, 0))
	keys = [
		[0.0, Vector3(-64.0, 40.0, 0.0), Vector3(12.0, 0.0, 6.0)],
		[3.39, Vector3(-56.0, 34.0, 12.0), Vector3(14.0, 0.0, 12.0)],
		[3.4, hp + Vector3(-6.5, 2.4, 3.0), hp + Vector3(0.3, 1.0, 4.2)],
		[7.6, hp + Vector3(-5.8, 2.2, 4.8), hp + Vector3(0.3, 1.0, 5.2)],
		[9.0, hp + Vector3(-3.5, 2.4, 9.5), hp + Vector3(0.3, 1.2, 4.0)],
		[11.0, hp + Vector3(-1.5, 2.6, 10.5), hp + Vector3(0.0, 1.2, 2.0)],
	]
	var red: CtfFlag = c.flags[1]
	_at(3.0, func(): red.drop(fp))   # it lies there (as if its carrier fell), before the cut
	# "...pull it toward you with magic" (5.6 .. 7.3)
	_at(5.5, func():
		_aim(red.global_position + Vector3(0, 0.6, 0))
		var R = load("res://scripts/spell_rules.gd")
		var sp: Dictionary = R.normalize_spell({"name": "Manus Arcana", "meaning": "Hand of the Arcane", "element": "arcane",
			"effects": [{"type": "grab", "target": "item"}]})
		g.player.cooldowns.clear()
		var ok := g.cast_spell(sp)
		print("TRAILER t=%.2f cast grab ok=%s" % [t, ok]))
	# walk into it and take it, then turn home (north) and walk on with it
	_at(7.7, func(): Input.action_press("fwd"))
	_at(8.6, func():
		Input.action_release("fwd")
		print("TRAILER t=%.2f red flag %s" % [t, red.state]))
	_at(8.9, func(): g.player.yaw = 0.0)
	_at(9.3, func(): Input.action_press("fwd"))
	_at(10.95, func(): Input.action_release("fwd"))


## The crypt: torchlit halls and its monsters.
func _shot_dungeon() -> void:
	dur = 8.0
	_start("dungeon", "night")
	var g := Game.I
	g.dungeon._build("crypt", 7, 2)
	var gen = g.dungeon.gen
	var r: Dictionary = gen.rooms[gen.start_room]
	for rr in gen.rooms:
		if rr.kind == "combat":
			r = rr
			break
	var dr: Dictionary = r.doors[0]
	for d2 in r.doors:
		if d2.to == r.parent:
			dr = d2
	var n: Vector3 = dr.n
	var pos: Vector3 = (dr.p as Vector3) - n * 1.4
	g.player.global_position = pos + Vector3(0, 0.05, 0)
	g.player.velocity = Vector3.ZERO
	var c: Vector3 = r.c
	_aim(c + Vector3(0, 1.0, 0))
	g.dungeon.cur_room = r.id
	g.dungeon.visited[r.id] = true
	g.dungeon._set_inside(true)
	g.dungeon._visibility()
	g.dungeon._activate(r)
	_external(false)
	g.ui.visible = false
	# "...go down into the crypts. Take a light. Take two."
	_at(1.8, func(): _cast("whip", c + Vector3(1.5, 1.0, 0)))
	_at(5.0, func(): _cast("lantern", c + Vector3(0, 2.0, 0)))
	_at(6.6, func(): _cast("lantern", c + Vector3(-2.5, 2.2, 1.5)))


## The Archivist (make_trailer.py renders it with "--boss archivist" and cuts its first seconds): he
## wakes, reads the player's book (a thread to the hand), writes his answer, shows the page "in answer
## to Mille Gladii Sacri" and casts it. The camera circles him, a little closer for the writing.
func _shot_boss() -> void:
	dur = 16.5
	_start("dungeon", "night")
	var g := Game.I
	ArchivistAI.counter_hook = func(_ask: Array) -> Dictionary:
		await get_tree().create_timer(0.3).timeout
		var R = load("res://scripts/spell_rules.gd")
		var sp: Dictionary = R.normalize_spell({"name": "Liber Clausus", "meaning": "The Closed Book", "element": "arcane",
			"flavor": "Twenty-four swords? I have read about swords. They are mostly pointy.",
			"colors": ["#7fe8ff", "#e8f8ff"], "effects": [{"type": "shield", "amount": 40, "duration": 8, "reflect": true}]})
		return {spell = sp, source = "claude", ms = 300}
	_at(0.3, func():
		g.dungeon._build("ruins", 7, 2)
		for k in 3:
			BossLedger.note(1, _spell("swords"))   # what he reads: the thousand holy swords
		var gen = g.dungeon.gen
		var r: Dictionary = gen.rooms[gen.boss_room]
		g.player.global_position = (r.c as Vector3) + Vector3(0, 0.3, 0)
		g.player.velocity = Vector3.ZERO
		g.dungeon.cur_room = r.id
		g.dungeon.visited[r.id] = true
		g.dungeon._set_inside(true)
		g.dungeon._visibility()
		g.dungeon._activate(r)
		print("TRAILER t=%.2f boss room ready" % t))
	_external(true)
	var st := {boss = null, placed = false, pos = Vector3.INF, look = Vector3.INF, clip = ""}
	cam_tick = func(dt: float) -> void:
		var b = g.dungeon.boss
		if b == null or not is_instance_valid(b):
			if st.boss != null and is_instance_valid(st.boss):
				b = st.boss
			else:
				return
		st.boss = b
		var bo: Enemy = b
		var ar := bo.rig as ArchivistRig
		if not st.placed:
			st.placed = true
			var p := bo.global_position + bo.forward() * 11.0
			var fy: float = ar.floor_y if ar.floor_y != -INF else bo.global_position.y - 0.35
			p.y = fy + 0.2
			# he faces the room's door: stand between him and it, inside the room (or the room sleeps again)
			var rid: int = g.dungeon.gen.room_at(bo.global_position, 0.0)
			for dist in [11.0, 9.5, 8.0, 6.5]:
				p = bo.global_position + bo.forward() * dist
				p.y = fy + 0.2
				if g.dungeon.gen.room_at(p, 0.0) == rid:
					break
			g.player.global_position = p
			g.player.velocity = Vector3.ZERO
			_aim(bo.global_position + Vector3(0, 3.0, 0))
			print("TRAILER t=%.2f boss at %s" % [t, bo.global_position])
		var clip := ar.clip_name()
		var ai := bo.ai as ArchivistAI
		if clip == "" and ai.awake:
			ai.rest_t = 0.0   # no pauses between the parts of his opening (a trailer is short)
		if clip != st.clip:
			st.clip = clip
			print("TRAILER t=%.2f boss clip %s" % [t, clip])
		# side angle, distance, camera height, look height for each part of his opening
		var v: Array = [22.0, 9.0, 1.6, 3.2]
		match clip:
			"intro": v = [18.0 + t * 1.5, 8.5 - minf(t, 5.0) * 0.2, 1.6, 3.0]
			"read": v = [42.0, 8.5, 2.2, 2.8]
			"write": v = [26.0, 6.5, 4.2, 2.5]   # high front 3/4: look down onto the page he writes
		var fwd := bo.forward()
		fwd.y = 0.0
		fwd = fwd.normalized()
		var fl: float = ar.floor_y if ar.floor_y != -INF else bo.global_position.y
		var base := Vector3(bo.global_position.x, fl, bo.global_position.z)
		var want_p: Vector3 = base + fwd.rotated(Vector3.UP, deg_to_rad(v[0])) * float(v[1]) + Vector3(0, v[2], 0)
		var want_l: Vector3 = base + Vector3(0, v[3], 0)
		if clip == "show" or clip == "cast":
			# the wizard's view, a little ahead of him (in the room, clear of his body and the pillars by the door):
			# the boss and the page he shows in one frame
			var pp: Vector3 = g.player.global_position
			var to_b := base - pp
			to_b.y = 0.0
			to_b = to_b.normalized()
			want_l = base + Vector3(0, 3.4, 0)
			if not st.has("fires"):
				st["fires"] = []
				for n in get_tree().root.find_children("*", "OmniLight3D", true, false):
					if (n as Node3D).global_position.distance_to(base) < 25.0:
						st.fires.append((n as Node3D).global_position)
			# a torch stand right in front of the lens is a big blurred blob: take the first spot with a clear view
			var right := to_b.cross(Vector3.UP).normalized()
			var best := pp + to_b * 2.5 + Vector3(0, 2.6, 0)
			for o in [[2.5, 0.0], [2.5, -1.6], [2.5, 1.6], [1.2, -1.2], [1.2, 1.2], [3.5, -1.0], [3.5, 1.0]]:
				var c: Vector3 = pp + to_b * float(o[0]) + right * float(o[1]) + Vector3(0, 2.6, 0)
				var clear := true
				for f in st.fires:
					var fp: Vector3 = f
					if fp.distance_to(c) > 4.0 or Vector2(fp.x - base.x, fp.z - base.z).length() < 3.0:
						continue   # far from the lens (sharp, fine) or a light on the boss himself
					var seg: Vector3 = want_l - c
					var u := clampf((fp - c).dot(seg) / seg.length_squared(), 0.0, 1.0)
					if (c + seg * u).distance_to(fp) < 1.6:
						clear = false
						break
				if clear:
					best = c
					break
			want_p = best
		if st.pos == Vector3.INF:
			st.pos = want_p
			st.look = want_l
		var k := minf(1.0, dt * 1.6)
		st.pos = (st.pos as Vector3).lerp(want_p, k)
		st.look = (st.look as Vector3).lerp(want_l, k)
		_look(st.pos, st.look)


## Dusk: the castle, a last great spell.
func _shot_finale() -> void:
	dur = 7.0
	_start("practice", "dusk")
	_external(true)
	var hp := _g(-8.0, -22.0, 0.0, 30.0)
	_place(hp, YARD)
	keys = [
		[0.0, hp + Vector3(-3.0, 1.6, 4.5), hp + Vector3(3.0, 6.0, -20.0)],
		[7.0, hp + Vector3(-8.0, 9.0, 12.0), hp + Vector3(5.0, 10.0, -26.0)],
	]
	_at(0.6, func(): _cast("galaxy", YARD + Vector3(-4, 14, 10)))
	_at(2.4, func(): _cast("meteor", _g(6.0, -10.0)))
