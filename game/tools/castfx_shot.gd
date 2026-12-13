extends SceneTree
## Screenshots of the CASTFX parts (practice yard, the forge faked):
##   --mode fp: first person: the forge wait (early and later), the collapse and burst, a failure (ash)
##   --mode tp: another player's wizard seen from outside: two cast styles (wind-up, release, follow-through)
##              and that wizard waiting for the forge (motes at the staff)
##   --mode short: a quick set (the software renderer is slow): first-person wait, burst and ash, then
##              another player's wizard waiting for the forge
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       -s tools/castfx_shot.gd -- --out /tmp/shots/cfx --mode fp --start practice --quality 1
## Writes <out>_<name>.png.

var main: Node
var prefix := "/tmp/cfx"
var mode := "fp"
var f := 0
var started := false
var g: Game
var _release := false
var _fail := false
var rp: RemotePlayer


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		prefix = a[i + 1]
	i = a.find("--mode")
	if i >= 0 and i + 1 < a.size():
		mode = a[i + 1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _process(dt: float) -> bool:
	f += 1
	g = Game.I
	if rp and is_instance_valid(rp):
		rp.tick(dt)
	if g == null or g.state != "playing" or f < 40 or started:
		return false
	started = true
	_run()
	return false


func _secs(s: float) -> void:
	var t0 := g.time
	while g.time - t0 < s:
		await physics_frame


func _shot(nm: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		print("no image (headless?) for ", nm)
		return
	var path := "%s_%s.png" % [prefix, nm]
	img.save_png(path)
	print("saved ", path)


func _hold_forge(words: String) -> Dictionary:
	while not _release and not _fail:
		await create_timer(0.05).timeout
	if _fail:
		return {error = "cannot reach the spell server"}
	var sp: Dictionary = g.presets.frostShards.duplicate(true)
	sp.name = "Hasta Glaciei"
	sp.meaning = "Spear of Ice"
	sp.incantation = words
	return {spell = sp, source = "claude", ms = 5200}


func _run() -> void:
	g.voice._ok = false
	g.player.yaw = deg_to_rad(200.0)
	g.player.pitch = -0.08
	if mode == "fp":
		await _fp()
	elif mode == "short":
		await _short()
	else:
		await _tp()
	quit(0)


func _fp() -> void:
	g.forge_hook = _hold_forge
	await _secs(0.3)
	g.on_spoken("a spear of frost and winter", "typed")
	await _secs(1.0)
	await _shot("wait_early")
	await _secs(3.0)
	await _shot("wait_late")
	_release = true
	var m := ForgeMotes.of(g.player)
	var t0 := g.time
	while m.state != "collapse" and g.time - t0 < 2.0:
		await physics_frame
	await _secs(0.12)
	await _shot("collapse")
	await _secs(0.16)
	await _shot("burst")
	await _secs(1.0)
	_release = false
	g.on_spoken("a cloud of poison venom", "typed")
	await _secs(2.5)
	await _shot("wait_poison")
	_fail = true
	t0 = g.time
	while m.state != "ash" and g.time - t0 < 2.0:
		await physics_frame
	await _secs(0.45)
	await _shot("ash")


func _ground(p: Vector3) -> Vector3:
	var h := g.spells.ray(p + Vector3(0, 20, 0), p - Vector3(0, 40, 0))
	return h.position if not h.is_empty() else p


func _tp() -> void:
	var pl := g.player
	var fwd := pl.forward()
	fwd.y = 0.0
	fwd = fwd.normalized()
	var side := fwd.cross(Vector3.UP).normalized()
	rp = RemotePlayer.new()
	rp.setup(4242, "Morwen", 0)
	main.add_child(rp)
	rp.global_position = _ground(pl.global_position + fwd * 6.0)
	g.mp.peers[4242] = rp
	# the wizard faces across the view, a little toward the camera
	var face := (side * -1.0 + fwd * -0.45).normalized()
	rp.yaw = atan2(-face.x, -face.z)
	rp.pitch = 0.05
	var cam := Camera3D.new()
	cam.fov = 50.0
	main.add_child(cam)
	cam.global_position = rp.global_position - fwd * 4.6 + Vector3(0, 1.6, 0) + side * 0.4
	cam.look_at(rp.global_position + Vector3(0, 1.35, 0))
	cam.current = true
	await _secs(1.0)
	var styles := [["slam", g.presets.meteor, "Casus Stellae"], ["sweep", g.presets.frostShards, "Fragmenta"]]
	for st in styles:
		var sp: Dictionary = (st[1] as Dictionary).duplicate(true)
		sp.cast_anim = {"style": st[0]}
		sp.name = "%s %s" % [st[2], st[0]]
		var wind := 0.6
		rp.rig.windup = 1.0
		CastAnim.on_cast(rp, sp, wind)
		await _secs(wind * 0.75)
		await _shot("%s_1windup" % st[0])
		await _secs(wind * 0.25)
		rp.rig.windup = 0.0
		rp.mana = 999.0
		g.spells.cast(rp, sp)
		await _secs(0.07)
		await _shot("%s_2release" % st[0])
		await _secs(0.2)
		await _shot("%s_3follow" % st[0])
		await _secs(1.5)
	# waiting for the forge: motes gather at the wizard's staff
	g.mp.rforging_show(4242, "start", "fire", Color.WHITE)
	await _secs(4.5)
	await _shot("forging_fire")
	g.mp.rforging_show(4242, "bind", "fire", Color("ff6a1a"))
	await _secs(0.3)
	await _shot("forging_burst")
	g.mp.peers.erase(4242)


func _short() -> void:
	g.forge_hook = _hold_forge
	await _secs(0.2)
	g.on_spoken("a spear of frost and winter", "typed")
	await _secs(2.5)
	await _shot("s_wait")
	_release = true
	var m := ForgeMotes.of(g.player)
	var t0 := g.time
	while m.state != "collapse" and g.time - t0 < 2.0:
		await physics_frame
	await _secs(0.28)
	await _shot("s_burst")
	await _secs(0.6)
	_release = false
	g.on_spoken("a cloud of poison venom", "typed")
	await _secs(1.2)
	_fail = true
	t0 = g.time
	while m.state != "ash" and g.time - t0 < 2.0:
		await physics_frame
	await _secs(0.4)
	await _shot("s_ash")
	# another player's wizard waiting for the forge, seen from my view
	var pl := g.player
	pl.yaw = deg_to_rad(20.0)
	pl.pitch = -0.05
	await _secs(0.1)
	var fwd := pl.forward()
	fwd.y = 0.0
	fwd = fwd.normalized()
	rp = RemotePlayer.new()
	rp.setup(4243, "Morwen", 0)
	main.add_child(rp)
	rp.global_position = _ground(pl.global_position + fwd * 4.0)
	rp.yaw = pl.yaw + PI + 0.5
	g.mp.peers[4243] = rp
	g.mp.rforging_show(4243, "start", "fire", Color.WHITE)
	await _secs(2.5)
	await _shot("s_remote_forging")
	g.mp.peers.erase(4243)
