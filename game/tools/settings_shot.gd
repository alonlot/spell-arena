extends SceneTree
## Screenshots for the settings, in one run: the same view at the High and at the Low preset, then
## the Settings screen on each tab and the bug report panel.
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 \
##       -s tools/settings_shot.gd -- --out /tmp/shots/set --start practice --quality 2 --settings user://settings_shot.cfg
## Writes <out>_high.png, _low.png, _graphics.png, _controls.png, _audio.png, _access.png, _bug.png.
## Uses its own settings file (removed at the end).

const CFG := "user://settings_shot.cfg"
const VIEW_CAM := Vector3(22.0, 15.0, -4.0)
const VIEW_LOOK := Vector3(0.0, 11.0, -48.0)
const SETTLE := 45

var main: Node
var prefix := "/tmp/set"
var f := 0
var step := 0
var wait := 0
var cam: Camera3D
var g: Game
var plan: Array = []


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		prefix = a[i + 1]
	if FileAccess.file_exists(CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	plan = [
		[func(): _view("high"), "high"],
		[func(): _view("low"), "low"],
		[func(): _menu("Graphics"), "graphics"],
		[func(): _menu("Controls"), "controls"],
		[func(): _menu("Audio"), "audio"],
		[func(): _menu("Accessibility"), "access"],
		[func(): _bug(), "bug"],
	]


func _view(preset: String) -> void:
	if cam == null:
		cam = Camera3D.new()
		cam.fov = 70.0
		cam.far = 900.0
		main.add_child(cam)
		cam.look_at_from_position(VIEW_CAM, VIEW_LOOK, Vector3.UP)
	cam.current = true
	g.ui.show_screen("hud")
	GameSettings.I.set_preset(preset)


func _menu(tab: String) -> void:
	if g.state == "playing":
		GameSettings.I.set_preset("high")
		g.pause()
	SettingsMenu.I.open(tab)
	if tab == "Controls":
		GameSettings.I.set_binding("flask_hp", 1, "key:%d" % KEY_E)   # a conflict to show
		var sc := SettingsMenu.I.tabs.get_current_tab_control() as ScrollContainer
		sc.set_deferred("scroll_vertical", 430)


func _bug() -> void:
	SettingsMenu.I.open_bug()
	SettingsMenu.I.bug_edit.text = "The fireball went through the castle wall when I cast it from the gate."


func _process(_dt: float) -> bool:
	f += 1
	g = Game.I
	if g == null or g.state != "playing" and step == 0 or f < 30:
		return false
	if wait == 0:
		if step >= plan.size():
			if FileAccess.file_exists(CFG):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
			quit()
			return false
		(plan[step][0] as Callable).call()
		wait = SETTLE if step < 2 else 8
		return false
	wait -= 1
	if wait == 0:
		var out := "%s_%s.png" % [prefix, plan[step][1]]
		root.get_texture().get_image().save_png(out)
		print("saved ", out)
		step += 1
	return false
