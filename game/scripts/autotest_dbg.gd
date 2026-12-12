extends Node
var f := 0
func _physics_process(_dt: float) -> void:
	f += 1
	if f == 120:
		var g := Game.I
		print("player y ", g.player.global_position, " floor ", g.player.is_on_floor())
		for a in g.actors:
			if a is Enemy:
				var p: Vector3 = a.global_position
				print("dummy ", p, " terrain ", TD.height_at(p.x, p.z), " ray ", g.spells.ground_at(p.x, p.z, p.y + 3.0), " rig y ", a.rig.position.y, " rig rot ", a.rig.rotation, " floor ", a.is_on_floor(), " alive ", a.alive)
		get_tree().quit()
