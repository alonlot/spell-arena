extends Node
## Network test: "-- --host coop --mptest host" in one process and
## "-- --join 127.0.0.1 --mptest client" in another. Prints what each side sees, then quits.

var role := ""
var t := 0.0
var _cast := false
var _hit := false


func _ready() -> void:
	role = OS.get_cmdline_user_args()[OS.get_cmdline_user_args().find("--mptest") + 1]


func _process(dt: float) -> void:
	t += dt
	var g: Game = Game.I
	if role == "client" and t > 12.0 and not _cast and (g.mp.enemies.size() > 0 or (g.mode == "pvp" and g.mp.peers.size() > 0)):
		_cast = true
		var e: Actor = g.mp.enemies.values()[0] if g.mp.enemies.size() > 0 else g.mp.peers.values()[0]
		g.player.global_position = e.global_position + Vector3(0, 0, 6)
		g.player.cooldowns.clear()
		await get_tree().physics_frame
		await get_tree().physics_frame
		var to: Vector3 = e.center() - g.player.camera.global_position
		g.player.yaw = atan2(-to.x, -to.z)
		g.player.pitch = atan2(to.y, Vector2(to.x, to.z).length())
		g.player.camera.rotation.x = g.player.pitch
		g.player.rotation.y = g.player.yaw
		g.cast_spell(g.presets.emberBolt)
		print("MPTEST client cast at ", e.display_name, " hp ", int(e.hp), " my team ", g.player.team, " its team ", e.team)
	if t > (34.0 if role == "host" else 24.0):
		var en := 0
		var alive := 0
		for e in g.mp.enemies.values():
			if is_instance_valid(e):
				en += 1
				alive += 1 if e.alive else 0
		var hp_sum := 0.0
		for e in g.mp.enemies.values():
			if is_instance_valid(e):
				hp_sum += e.hp
		print("MPTEST %s peers=%d enemies=%d alive=%d hp_sum=%d wave=%d my_hp=%d state=%s" % [role, g.mp.peers.size(), en, alive,
			int(hp_sum), g.wave, int(g.player.hp), g.state])
		print("MPTEST %s my team %d" % [role, g.player.team])
		if g.mp.enemies.has(1) and is_instance_valid(g.mp.enemies[1]):
			print("MPTEST %s enemy1 hp=%d" % [role, int(g.mp.enemies[1].hp)])
		for rp in g.mp.peers.values():
			print("MPTEST %s sees %s at %s alive=%s" % [role, rp.display_name, rp.global_position.snapped(Vector3.ONE * 0.1), rp.alive])
		get_tree().quit()
