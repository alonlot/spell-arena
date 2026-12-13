extends SceneTree
## Screenshots of the player animations (practice yard):
##   --mode fp:   first person: idle with book and staff, reading, a page turn, a charge, casts at the
##                release (several styles), weapon swings mid arc
##   --mode tp:   another player's wizard on a slope: running, casting while running, turning, a hit
##   --mode clip: a short first-person clip (every second frame of about 3 s): walk, cast, swing
##   --mode all:  fp then tp
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       -s tools/anim_shot.gd -- --out /tmp/shots/an --mode fp --start practice --quality 1
## Writes <out>_<name>.png. Run renders under the render lock (see the team notes).

var main: Node
var prefix := "/tmp/an"
var mode := "fp"
var only := ""
var f := 0
var started := false
var g: Game
var rp: RemotePlayer
var rp_vel := Vector3.ZERO
var rp_drive := false
var cam: Camera3D
var cam_follow := Vector3.ZERO


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		prefix = a[i + 1]
	i = a.find("--mode")
	if i >= 0 and i + 1 < a.size():
		mode = a[i + 1]
	i = a.find("--only")
	if i >= 0 and i + 1 < a.size():
		only = a[i + 1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _process(dt: float) -> bool:
	f += 1
	g = Game.I
	if rp and is_instance_valid(rp):
		if rp_drive:
			# walk the wizard over the ground at rp_vel, feet on the ground
			var p := rp.global_position + rp_vel * dt
			p.y = _ground(p).y
			rp.global_position = p
			rp._vel = rp_vel
			rp.velocity = rp_vel
			if rp_vel.length() > 0.1:
				var want := atan2(-rp_vel.x, -rp_vel.z)
				rp.yaw = lerp_angle(rp.yaw, want, minf(1.0, dt * 8.0))
			if cam:
				cam.global_position = rp.global_position + cam_follow
				cam.look_at(rp.global_position + Vector3(0, 1.0, 0))
		rp.tick(dt)
	if g == null or g.state != "playing" or f < 40 or started:
		return false
	started = true
	_run()
	return false


## Waits game time. Between shots the 3D view is not drawn (the software renderer is slow).
func _secs(s: float) -> void:
	root.get_viewport().disable_3d = mode != "clip"
	var t0 := g.time
	while g.time - t0 < s:
		await physics_frame


func _shot(nm: String) -> void:
	root.get_viewport().disable_3d = false
	for i in (1 if mode == "clip" else 4):
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		print("no image (headless?) for ", nm)
		return
	var path := "%s_%s.png" % [prefix, nm]
	img.save_png(path)
	print("saved ", path)


func _want(part: String) -> bool:
	return only == "" or part in only.split(",")


func _run() -> void:
	g.voice._ok = false
	g.player.yaw = deg_to_rad(200.0)
	g.player.pitch = -0.08
	if mode == "fp" or mode == "all":
		await _fp()
	if mode == "tp" or mode == "all":
		await _tp()
	if mode == "clip":
		await _clip()
	quit(0)


func _spell(style: String) -> Dictionary:
	var sp: Dictionary = (g.presets.frostShards as Dictionary).duplicate(true)
	sp.cast_anim = {"style": style}
	sp.name = "Anim %s" % style
	return sp


func _cast(style: String, nm: String, charge_shot := false) -> void:
	var pl := g.player
	pl.mana = 999.0
	pl.cooldowns.clear()
	var sp := _spell(style)
	g.spells.cast(pl, sp)
	var t0 := g.time
	if charge_shot:
		await _secs(maxf(0.1, Spells.charge_time(sp) * 0.75))
		await _shot(nm + "_charge")
	while pl.cast_anim < 0.9 and g.time - t0 < 3.0:
		await physics_frame
	await _secs(0.04)
	await _shot(nm)
	await _secs(1.4)


func _swing(type: String) -> void:
	var pl := g.player
	pl.set_weapon({type = type, enchant = null})
	await _secs(0.8)
	pl.attack_cd = 0.0
	pl.attack()
	var t0 := g.time
	# mid arc: a little before the contact
	while pl.swing_t < 0.045 and g.time - t0 < 2.0:
		await physics_frame
	await _shot("swing_" + type)
	await _secs(1.0)


func _fp() -> void:
	var pl := g.player
	await _secs(1.5)
	if _want("idle"):
		await _shot("idle_staff")
		# close: the hands on the book and the staff, from just above and behind the eye
		var cc := Camera3D.new()
		pl.camera.add_child(cc)
		cc.cull_mask = pl.camera.cull_mask
		cc.near = 0.01
		cc.fov = 62.0
		cc.position = Vector3(0.02, 0.12, 0.18)
		cc.look_at(pl.camera.to_global(Vector3(0.0, -0.3, -0.42)))
		cc.current = true
		await _shot("hands_close")
		pl.camera.current = true
		cc.queue_free()
	if _want("read"):
		pl.book_read = 3.0
		await _secs(0.9)
		await _shot("read")
		await _secs(0.4)
		pl.show_page(g.presets.frostShards, 1, 2)
		await _secs(0.17)
		await _shot("page_turn")
		await _secs(1.0)
	if _want("cast"):
		await _cast("thrust", "cast_thrust", true)
		for st in ["sweep", "overhead", "push", "slam"]:
			await _cast(st, "cast_" + st)
	if _want("swing"):
		for w in ["sword", "axe", "hammer", "spear", "dagger", "bow"]:
			await _swing(w)
		pl.set_weapon({type = "staff", enchant = null})
		await _secs(0.5)


func _ground(p: Vector3) -> Vector3:
	var h := g.spells.ray(p + Vector3(0, 20, 0), p - Vector3(0, 40, 0))
	return h.position if not h.is_empty() else Vector3(p.x, TD.height_at(p.x, p.z), p.z)


## Open ground that slopes 12 to 22 degrees, near the player (as in anim_test.gd).
func _slope_spot() -> Vector3:
	var c := g.player.global_position
	var best := c
	var best_d := INF
	for ix in range(-30, 31):
		for iz in range(-30, 31):
			var p := c + Vector3(ix * 4.0, 0, iz * 4.0)
			if absf(p.x) > TD.MAP_HALF - 5.0 or absf(p.z) > TD.MAP_HALF - 5.0:
				continue
			var n := TD.normal_at(p.x, p.z)
			if n.y > 0.978 or n.y < 0.927:
				continue
			var n2 := TD.normal_at(p.x + 0.6, p.z + 0.6)
			if n2.dot(n) < 0.995:
				continue
			var gp := _ground(p)
			if absf(gp.y - TD.height_at(p.x, p.z)) > 0.05:
				continue
			var d := p.distance_squared_to(c)
			if d < best_d:
				best_d = d
				best = gp
	print("slope spot ", best)
	return best


func _tp() -> void:
	var pl := g.player
	rp = RemotePlayer.new()
	rp.setup(4242, "Morwen", 0)
	main.add_child(rp)
	g.mp.peers[4242] = rp
	var spot := _slope_spot()
	rp.global_position = spot
	var n := TD.normal_at(spot.x, spot.z)
	# run across the slope (feet at different heights), then up it
	var across := Vector3(n.x, 0, n.z).normalized().cross(Vector3.UP).normalized()
	if across.length() < 0.5:
		across = Vector3.RIGHT
	cam = Camera3D.new()
	cam.fov = 45.0
	main.add_child(cam)
	cam.current = true
	cam_follow = across.cross(Vector3.UP) * -5.5 + Vector3(0, 1.3, 0) + across * 1.2
	rp_drive = true
	rp_vel = Vector3.ZERO
	await _secs(1.2)
	await _shot("tp_idle_slope")
	rp_vel = across * 5.5
	await _secs(1.2)
	await _shot("tp_run")
	# casting while running: the upper body casts, the legs keep running
	var sp := _spell("thrust")
	CastAnim.on_cast(rp, sp, 0.5)
	rp.rig.windup = 1.0
	await _secs(0.4)
	rp.rig.windup = 0.0
	rp.cast_anim(sp)
	await _secs(0.08)
	await _shot("tp_run_cast")
	await _secs(0.8)
	# stop, then turn in place toward the camera
	rp_vel = Vector3.ZERO
	await _secs(0.25)
	await _shot("tp_stop")
	await _secs(1.0)
	var to_cam := cam.global_position - rp.global_position
	rp.yaw = atan2(-to_cam.x, -to_cam.z) + 0.3
	await _secs(0.3)
	await _shot("tp_turn")
	await _secs(1.0)
	# a swing while standing on the slope
	rp.set_weapon_state("sword", null, Color(0, 0, 0, 0))
	await _secs(0.5)
	rp.swing_anim()
	await _secs(0.18)
	await _shot("tp_swing")
	await _secs(1.0)
	# hit from the side
	rp.rig.hit(across)
	await _secs(0.12)
	await _shot("tp_hit")
	rp_drive = false
	g.mp.peers.erase(4242)


func _clip() -> void:
	var pl := g.player
	await _secs(1.0)
	var frames := 0
	Input.action_press("fwd")
	var sp := _spell("sweep")
	for i in 100:
		if i == 12:
			Input.action_release("fwd")
		if i == 30:
			pl.mana = 999.0
			pl.cooldowns.clear()
			g.spells.cast(pl, sp)
		if i == 70:
			pl.attack_cd = 0.0
			pl.attack()
		await physics_frame
		if i % 2 == 0:
			await _shot("clip_%03d" % frames)
			frames += 1
	Input.action_release("fwd")
