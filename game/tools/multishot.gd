extends SceneTree
## Renders several fixed views of the world in one run (saves building the world per shot).
## Run: tools/multishot.sh out_prefix [--quality 2] [--views yard,outside,village,forest,lake]
## Each view: camera position and look target; y values are above the terrain when "g" is set.

const VIEWS := {
	"yard": {cam = Vector3(7.0, 8.8, -37.0), look = Vector3(-3.0, 11.0, -62.0)},
	"outside": {cam = Vector3(22.0, 15.0, -4.0), look = Vector3(0.0, 11.0, -48.0)},
	"village": {cam = Vector3(29.0, 3.2, 0.0), look = Vector3(47.0, 3.0, -15.0), g = true},
	"forest": {cam = Vector3(-44.0, 1.8, -16.0), look = Vector3(-70.0, 3.0, -32.0), g = true},
	"lake": {cam = Vector3(-38.0, 3.0, 38.0), look = Vector3(-64.0, 0.0, 60.0), g = true},
	"wall": {cam = Vector3(-20.0, 9.5, -30.0), look = Vector3(-26.0, 11.0, -45.0)},
	"gate": {cam = Vector3(-3.0, 1.8, -22.0), look = Vector3(0.0, 9.0, -36.0), g = true},
}
var prefix := ""
var order: Array = []
var frame := 0
var idx := -1
var cam: Camera3D
var main: Node
var warm := 45
var per := 14


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i] == "--out":
			prefix = a[i + 1]
		elif a[i] == "--views":
			order = Array(a[i + 1].split(","))
		elif a[i] == "--per":
			per = int(a[i + 1])
		i += 1
	if order.is_empty():
		order = ["yard", "outside", "village", "forest", "lake"]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_dt: float) -> bool:
	frame += 1
	if frame == 5:
		for c in root.find_children("*", "CanvasLayer", true, false):
			(c as CanvasLayer).visible = false
		cam = Camera3D.new()
		cam.fov = 70.0
		cam.far = 600.0
		root.add_child(cam)
	if frame < 5:
		return false
	cam.current = true
	var t := frame - warm
	if t < 0 and idx == -1:
		if frame == 6:
			_set_view(0)
		return false
	if idx == -1:
		idx = 0
	if t >= 0 and t % per == per - 1:
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s_%s.png" % [prefix, String(order[idx]).replace(":", "_")]
		img.save_png(path)
		print("saved ", path, " fps=", Engine.get_frames_per_second())
		idx += 1
		if idx >= order.size():
			quit()
			return true
		_set_view(idx)
	return false


func _set_view(k: int) -> void:
	var key: String = order[k]
	var tod := "day"
	if key.contains(":"):
		tod = key.get_slice(":", 1)
		key = key.get_slice(":", 0)
	var w: Node = main.get("world")
	if w and w.has_method("set_time_preset"):
		w.call("set_time_preset", tod, true)
	var v: Dictionary = VIEWS[key]
	var p: Vector3 = v.cam
	var l: Vector3 = v.look
	if v.get("g", false):
		p.y += TD.height_at(p.x, p.z)
		l.y += TD.height_at(l.x, l.z)
	cam.look_at_from_position(p, l, Vector3.UP)
