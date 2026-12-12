extends SceneTree
## Character look test: runs the main scene, then lines up characters in set poses in front of the
## castle spawn and frames them. Use with a fixed frame rate so poses are repeatable:
##   xvfb-run -a godot --path . --fixed-fps 30 -s res://tools/char_shot.gd -- --start practice \
##     --shot out.png --cam 0,0,0 --look 0,0,-1 --frames 60 --lineup a [--view near|mid|far]

var main: Node
var f := 0
var rigs: Array = []      # [rig, holder, state, start frame]
var args := {}


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i].begins_with("--"):
			args[a[i].substr(2)] = a[i + 1] if i + 1 < a.size() and not a[i + 1].begins_with("--") else "1"


func _process(_dt: float) -> bool:
	f += 1
	var shot := int(args.get("frames", "60"))
	if f == 3:
		_lineup()
	var g: Game = Game.I
	if g and g.player:
		g.player.practice_immortal = true
	for e in rigs:
		_drive(e, shot)
	if f > shot + 5:
		quit()
	return false


func _lineup() -> void:
	var g: Game = Game.I
	var sp: Vector3 = g.structures.spawn_points.castle
	var shot := int(args.get("frames", "60"))
	# clear the yard: no dummies or bots near the line
	for a in g.actors.duplicate():
		if a is Enemy:
			a.global_position += Vector3(0, -50, 0)
	var sets := {
		a = [["knight", "idle"], ["knight", "swing"], ["wizard", "cast"], ["wizard_walk", "walk"], ["knight", "dead"], ["wizard", "frozen"], ["archmage", "idle"], ["dummy", "idle"]],
		b = [["knight", "knock"], ["wizard", "burn"], ["knight", "stun"], ["wizard", "levitate"], ["wizard", "fly"], ["knight", "swing2"], ["hood", "cast"], ["knight", "walk_side"]],
	}
	var list: Array = sets.get(args.get("lineup", "a"), sets.a)
	var n := list.size()
	for i in n:
		var kind: String = list[i][0]
		var state: String = list[i][1]
		var holder := Node3D.new()
		g.add_child(holder)
		var x := (i - (n - 1) / 2.0) * 1.6
		var p := sp + Vector3(x, 0, -4.0 - (1.5 if i % 2 == 1 else 0.0))
		p.y = TD.height_at(p.x, p.z)
		holder.global_position = p
		var k := kind.replace("_walk", "")
		var tint := Color("8c2f3a") if i % 3 == 0 else (Color("2f3f8c") if i % 3 == 1 else Color("2f6b3a"))
		var r: Rig
		if k == "knight":
			r = Rig.make("knight", tint, Color("e8d070"), "sword")
		elif k == "hood":
			r = Rig.make("wizard", Color("1d4a24"), Color("60ff70"), "staff")
		elif k == "archmage":
			r = Rig.make("archmage", Color("2a1a4a"), Color("b0b0ff"), "staff")
			r.scale = Vector3.ONE * 1.45
		elif k == "dummy":
			r = Rig.make("dummy", Color.WHITE, Color.WHITE, "")
		else:
			r = Rig.make("wizard", Color("5a1d24"), Color("ff5040"), "staff")
		holder.add_child(r)
		r.rotation.y = PI
		r.look_at_point = sp + Vector3(0, 1.6, 4.0)
		rigs.append([r, holder, state, 0, p])
	# camera
	var view: String = args.get("view", "mid")
	var cam: Camera3D = main.get("cam")
	var look := sp + Vector3(0, 1.0, -4.5)
	var from := sp + Vector3(0, 1.7, 5.5)
	if view == "near":
		# frame rigs focus and focus + 1 from about three metres
		var fi := int(args.get("focus", "0"))
		var pa: Vector3 = rigs[fi][4]
		var pb: Vector3 = rigs[mini(fi + 1, n - 1)][4]
		var mid := (pa + pb) * 0.5
		from = mid + Vector3(0.0, 1.55, 3.4)
		look = mid + Vector3(0.0, 1.1, 0.0)
	elif view == "far":
		from = sp + Vector3(3, 4, 14)
	look.y = TD.height_at(look.x, look.z) + 1.0
	from.y = TD.height_at(from.x, from.z) + (from.y - sp.y)
	if cam:
		cam.fov = 50.0 if view != "far" else 45.0
		cam.look_at_from_position(from, look, Vector3.UP)


func _drive(e: Array, shot: int) -> void:
	var r: Rig = e[0]
	var state: String = e[2]
	var dt := 1.0 / 30.0
	var left := shot - f          # frames until the shot
	var speed := 0.0
	match state:
		"swing":
			if left == 16:
				r.combo = 0
				r.windup = 0.5
			if left < 16 and r.windup > 0.0:
				r.windup = maxf(0.0, r.windup - dt)
				if r.windup <= 0.0:
					r.swing = 1.0
		"swing2":
			if left == 30:
				r.combo = 1
				r.windup = 0.5
			if left < 30 and r.windup > 0.0:
				r.windup = maxf(0.0, r.windup - dt)
				if r.windup <= 0.0:
					r.swing = 1.0
		"cast":
			if left == 25:
				r.windup = 2.0
		"dead":
			if left == 45:
				r.dead_t = 0.0
		"fly":
			if left == 20:
				r.push(Vector3(0, 0, -1), 16.0)
				r.dead_t = 0.0
		"knock":
			if left == 24:
				r.push(Vector3(0, 0, -1), 16.0)
		"frozen":
			if left == 18:
				r.windup = 2.0
			if left == 8:
				r.set_status("freeze", true)
		"burn":
			r.set_status("burn", true)
			speed = 4.5
		"stun":
			if left == 40:
				r.set_status("stun", true)
		"levitate":
			r.set_status("levitate", true)
		"walk":
			speed = 1.8
		"walk_side":
			speed = 3.5
	if speed > 0.0:
		var h: Node3D = e[1]
		var dir := Vector3(0, 0, 1) if state != "walk_side" else Vector3(1, 0, 0)
		if state == "burn":
			dir = Vector3(1, 0, 0)
		e[4] = e[4] + dir * speed * dt
		h.global_position = e[4]
		h.global_position.y = TD.height_at(h.global_position.x, h.global_position.z)
		if state == "burn":
			r.rotation.y = -PI / 2.0
	r.animate(dt, speed, state != "frozen", state != "levitate")
