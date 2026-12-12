extends SceneTree
## Walks a capsule along key paths (gate, yard, village) and prints any blocking spots.
var f := 0
var main: Node

func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)

func _check(name: String, a: Vector3, b: Vector3) -> void:
	var space := root.get_world_3d().direct_space_state
	var sh := CapsuleShape3D.new()
	sh.radius = 0.4
	sh.height = 1.7
	var bad := 0
	var n := int(a.distance_to(b) / 0.5)
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		p.y = TD.height_at(p.x, p.z) + 1.1
		if absf(p.x) < 27.0 and p.z < -32.0 and p.z > -78.0:
			p.y = maxf(p.y, TD.CASTLE.ground + 1.1)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = sh
		q.transform = Transform3D(Basis(), p)
		q.collision_mask = 1
		var hits := space.intersect_shape(q, 4)
		for h in hits:
			if not (h.collider is CharacterBody3D):
				bad += 1
				print("BLOCK ", name, " at ", p.snapped(Vector3.ONE * 0.1), " by ", h.collider.name, " ", h.collider.get_parent().name)
				break
	print("PATH ", name, " blocked points: ", bad)

func _physics_process(_d: float) -> bool:
	f += 1
	if f == 10:
		_check("road->gate->keep", Vector3(0, 0, -18), Vector3(0, 0, -47))
		_check("yard east-west", Vector3(-18, 0, -40), Vector3(18, 0, -40))
		_check("village square", Vector3(36, 0, -12), Vector3(56, 0, -12))
		_check("village n-s", Vector3(46, 0, -22), Vector3(46, 0, -2))
		_check("bridge", Vector3(-4, 0, 3), Vector3(-4, 0, 33))
		quit()
	return false
