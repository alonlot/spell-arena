extends SceneTree
## Compiles the forge-mote shaders on a real GPU driver (no game world): gather, collapse and ash.
##   xvfb-run -a godot --path . -s tools/castfx_shader_check.gd
var f := 0
var m: ForgeMotes


func _initialize() -> void:
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 0, 3)
	var holder := Node3D.new()
	root.add_child(holder)
	m = ForgeMotes.of(holder)


func _process(_dt: float) -> bool:
	f += 1
	if f == 3:
		m.begin("fire")
	if f == 30:
		m.bind(Color(0.2, 0.6, 1.0))
	if f == 50:
		m.begin("earth")
	if f == 70:
		m.fail()
	if f == 100:
		print("CASTFX SHADER CHECK DONE")
		quit(0)
	return false
