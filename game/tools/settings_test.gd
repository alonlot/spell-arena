extends SceneTree
## Settings test, in the real game, headless: graphics presets (the real viewport, environment, sun,
## grass and spell light values), mouse sensitivity, invert Y and field of view on the camera, key
## rebinding (save, reload, conflicts, reset), fake gamepad events (move, look, book, cast, pause),
## subtitles for a remote wizard's words, text size, the bug report folder, and broken or hostile
## settings files (wrong types, huge numbers, unknown actions) that must load with safe values.
## It uses its own settings file, never the player's.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/settings_test.gd -- --start practice --quality 1 --settings user://settings_test.cfg

const CFG := "user://settings_test.cfg"
const BUGS := "user://settings_test_bugs"

var main: Node
var f := 0
var fails := 0
var started := false
var g: Game
var s: GameSettings
var casts := 0


func _initialize() -> void:
	for p in [CFG, CFG + ".bad"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(_dt: float) -> bool:
	f += 1
	g = Game.I
	if g == null or g.state != "playing" or f < 60 or started:
		return false
	started = true
	_run()
	return false


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _cfg() -> ConfigFile:
	var c := ConfigFile.new()
	c.load(CFG)
	return c


func _run() -> void:
	s = GameSettings.I
	_check(s != null and GameSettings.path() == CFG, "settings node made by the game, test file in use (%s)" % GameSettings.path())
	_check(not s.graphics_at_start(), "--quality on the command line: saved graphics are not applied at start")
	await _presets()
	await _display()
	await _mouse()
	await _keys()
	await _menu()
	await _gamepad()
	await _subtitles()
	await _text_size()
	await _bug_report()
	await _hostile()
	s.reset_all()
	for p in [CFG, CFG + ".bad"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	print("SETTINGS TEST DONE fails=%d" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- graphics
func _grass_count() -> int:
	var n := 0
	for c in g.foliage.get_children():
		if String(c.name).begins_with("grass_"):
			n += (c as MultiMeshInstance3D).multimesh.instance_count
	return n


func _presets() -> void:
	var vp := root
	var w: World = g.main.world
	var counts := {}
	for p in ["low", "medium", "high"]:
		s.set_preset(p)
		await _wait(0.3)
		var P: Dictionary = GameSettings.PRESETS[p]
		var sh: Dictionary = GameSettings.SHADOWS[int(P.shadows)]
		_check(is_equal_approx(vp.scaling_3d_scale, float(P.scale)), "%s: render scale %.2f" % [p, vp.scaling_3d_scale])
		var want_mode := Viewport.SCALING_3D_MODE_FSR if P.upscaler == "fsr" else Viewport.SCALING_3D_MODE_BILINEAR
		_check(vp.scaling_3d_mode == want_mode, "%s: upscaler mode %d" % [p, vp.scaling_3d_mode])
		_check(vp.use_taa == (P.aa == "taa") and vp.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA and vp.msaa_3d == Viewport.MSAA_DISABLED,
			"%s: anti-aliasing taa=%s fxaa=%d msaa=%d" % [p, vp.use_taa, vp.screen_space_aa, vp.msaa_3d])
		_check(w.env.ssao_enabled == P.ssao and w.env.ssil_enabled == P.ssil and w.env.volumetric_fog_enabled == P.fog
			and w.env.glow_enabled == P.glow and w.env.ssr_enabled == P.ssr, "%s: environment ssao=%s ssil=%s fog=%s glow=%s" % [
			p, w.env.ssao_enabled, w.env.ssil_enabled, w.env.volumetric_fog_enabled, w.env.glow_enabled])
		_check(is_equal_approx(w.sun.directional_shadow_max_distance, float(sh.dist)) and w.sun.shadow_enabled
			and (w.sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS) == (int(sh.splits) == 2),
			"%s: sun shadows %.0f m, %d splits" % [p, w.sun.directional_shadow_max_distance, sh.splits])
		_check(s.applied.shadow_atlas == int(sh.atlas), "%s: shadow atlas %d" % [p, s.applied.shadow_atlas])
		_check(int(g.foliage.quality) == int(P.foliage), "%s: foliage level %d" % [p, g.foliage.quality])
		counts[p] = _grass_count()
		_check(int(g.spells.lights.max_omni) == int(P.lights) and g.spells.lights._shadows_ok == (int(P.shadows) >= 3),
			"%s: spell lights %d" % [p, g.spells.lights.max_omni])
		var tree: GeometryInstance3D = null
		for c in g.foliage.get_children():
			if c is GeometryInstance3D and c.has_meta("vis0") and not String(c.name).begins_with("grass_"):
				tree = c
				break
		_check(tree != null and is_equal_approx(tree.visibility_range_end, (tree.get_meta("vis0") as Vector2).x * float(P.view)),
			"%s: view distance x%.1f on foliage" % [p, float(P.view)])
		_check(is_equal_approx(g.player.camera.far, 900.0 * maxf(float(P.view), 0.67)), "%s: camera far %.0f" % [p, g.player.camera.far])
		_check(String(_cfg().get_value("graphics", "preset", "")) == p, "%s: saved in the settings file" % p)
	print("grass blades per preset: ", counts)
	_check(counts.low == 0 and counts.medium > 0 and counts.high > counts.medium * 2, "grass: none on low, more on high than medium")
	# one option by hand: custom; back to the preset's value: the preset again
	s.set_value("graphics/ssr", true)
	_check(s.v["graphics/preset"] == "custom" and w.env.ssr_enabled, "one changed option makes the preset Custom")
	s.set_value("graphics/ssr", false)
	_check(s.v["graphics/preset"] == "high", "the same values again are the High preset")
	s.set_value("graphics/shadows", 0)
	await _wait(0.1)
	w.set_time_of_day(w.time_of_day + 0.5, true)
	_check(not w.sun.shadow_enabled, "shadows off stay off when the sky changes")
	s.set_value("graphics/shadows", 3)
	w.set_time_of_day(w.time_of_day - 0.5, true)
	_check(w.sun.shadow_enabled, "shadows on again")
	s.set_value("graphics/aa", "msaa4")
	_check(root.msaa_3d == Viewport.MSAA_4X and not root.use_taa, "MSAA 4x")
	s.set_value("graphics/upscaler", "fsr2")
	_check(root.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2, "FSR 2")
	s.set_preset("high")


func _display() -> void:
	s.set_value("graphics/max_fps", 60)
	_check(Engine.max_fps == 60, "max FPS 60")
	s.set_value("graphics/max_fps", 75)
	_check(int(s.v["graphics/max_fps"]) == 60 or int(s.v["graphics/max_fps"]) == 90, "max FPS takes the nearest choice (%d)" % s.v["graphics/max_fps"])
	s.set_value("graphics/max_fps", 0)
	_check(Engine.max_fps == 0, "max FPS: no limit")
	s.set_value("graphics/fps_counter", true)
	await _wait(0.6)
	_check(s._fps_layer.visible and s.fps_text().contains("FPS"), "FPS counter shows: %s" % s.fps_text())
	s.set_value("graphics/fps_counter", false)
	_check(not s._fps_layer.visible, "FPS counter off")
	s.set_value("graphics/window", "borderless")
	_check(String(_cfg().get_value("graphics", "window", "")) == "borderless", "window mode saved")
	s.set_value("graphics/window", "windowed")


# ---------------------------------------------------------------- mouse and camera
func _mouse() -> void:
	s.set_value("controls/sens", 2.0)
	_check(is_equal_approx(g.sens, 2.0), "mouse sensitivity reaches the game (%.2f)" % g.sens)
	g.player.yaw = 0.0
	g.player.pitch = 0.0
	g.player.look(10.0, 10.0 * GameSettings.mouse_y, g.sens)
	_check(is_equal_approx(g.player.yaw, -0.044) and is_equal_approx(g.player.pitch, -0.044), "10 px of mouse turn 0.044 rad at sensitivity 2")
	s.set_value("controls/invert_y", true)
	g.player.pitch = 0.0
	g.player.look(0.0, 10.0 * GameSettings.mouse_y, g.sens)
	_check(GameSettings.mouse_y == -1.0 and g.player.pitch > 0.0, "invert Y: mouse down looks up")
	s.set_value("controls/invert_y", false)
	s.set_value("controls/sens", 1.0)
	s.set_value("controls/fov", 100.0)
	await _wait(1.2)
	_check(absf(g.player.camera.fov - 100.0) < 2.0, "field of view 100 on the camera (%.1f)" % g.player.camera.fov)
	s.set_value("controls/fov", 300.0)
	_check(is_equal_approx(float(s.v["controls/fov"]), 110.0), "field of view is clamped to 110")
	s.set_value("controls/fov", 78.0)
	await _wait(1.0)
	_check(absf(g.player.camera.fov - 78.0) < 2.0, "field of view back to 78 (%.1f)" % g.player.camera.fov)


# ---------------------------------------------------------------- keys
func _has_key(action: String, key: int) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == key:
			return true
	return false


func _keys() -> void:
	var jump0 := s.codes_of("jump")
	_check(s.set_binding("jump", 0, "key:%d" % KEY_J), "rebind jump to J")
	_check(_has_key("jump", KEY_J) and not _has_key("jump", KEY_SPACE), "InputMap: jump is J, not Space")
	_check(s.codes_of("jump").has("pad:0"), "jump keeps its gamepad button")
	var saved = _cfg().get_value("keys", "jump", [])
	_check("key:%d" % KEY_J in Array(saved), "the new key is in the settings file: %s" % str(saved))
	# reload: the InputMap goes back to the defaults, then the file is read again
	s.set_codes("jump", jump0)
	_check(_has_key("jump", KEY_SPACE), "(InputMap reset for the reload)")
	s.load_file()
	_check(_has_key("jump", KEY_J) and not _has_key("jump", KEY_SPACE), "after a reload jump is J again")
	# a conflict
	s.set_binding("map", 1, "key:%d" % KEY_J)
	var con := s.conflicts()
	_check(con.has("jump") and con.has("map") and "Map" in con.jump, "J for jump and map: a conflict on both (%s)" % str(con))
	s.set_binding("map", 1, "")
	_check(not s.conflicts().has("jump"), "conflict gone when the second key is cleared")
	s.set_binding("flask_hp", 0, "key:%d" % KEY_3)
	_check(s.conflicts().get("flask_hp", []).has("Spell slot 3"), "a key of a spell slot shows as a conflict")
	# the menu key cannot be lost
	_check(not s.set_binding("pause", 0, "") and _has_key("pause", KEY_ESCAPE), "the menu key cannot be cleared")
	# the hints follow the keys
	s.set_binding("ptt", 0, "key:%d" % KEY_R)
	g.ui.ptt_idle()
	_check(g.ui.ptt_label.text.contains("[b]R[/b]") and not g.ui.ptt_label.text.contains("[b]V[/b]"), "the talk hint names the new key: %s" % g.ui.ptt_label.text)
	var hints: RichTextLabel = g.ui.screens.hud.get_node("KeyHints")
	_check(hints.text.begins_with("[b]R[/b] hold"), "HUD key list names the new key")
	# reset
	s.reset_keys()
	_check(_has_key("jump", KEY_SPACE) and _has_key("ptt", KEY_V) and not _has_key("flask_hp", KEY_3), "reset keys to defaults")
	_check(not _cfg().has_section("keys"), "no [keys] section after the reset")
	g.ui.ptt_idle()
	_check(g.ui.ptt_label.text.contains("[b]V[/b]"), "talk hint back to V")


## The settings screen: opens on a tab, Esc closes it without resuming the game, rebinding by key press.
func _menu() -> void:
	g.pause()
	var m := SettingsMenu.I
	m.open("Controls")
	await _wait(0.1)
	_check(SettingsMenu.is_open and m.tabs.current_tab == 1, "settings open on the Controls tab")
	_check(s.labels.has("voice_talk") and m.key_rows.has("voice_mute"), "the voice chat keys are in the key table")
	_check(m.voice_opt != null and m.voice_opt.selected == VoiceChat.MODES.find(g.mp.voice_chat.mode)
		and is_equal_approx(m.voice_vol.value, g.mp.voice_chat.volume), "Audio tab shows the voice chat mode and volume")
	m._wait_for("jump", 1)
	var k := InputEventKey.new()
	k.physical_keycode = KEY_K
	k.keycode = KEY_K
	k.pressed = true
	Input.parse_input_event(k)
	await _wait(0.1)
	k = k.duplicate()
	k.pressed = false
	Input.parse_input_event(k)
	await _wait(0.1)
	_check(_has_key("jump", KEY_K) and _has_key("jump", KEY_SPACE) and m.waiting.is_empty(), "the menu takes K as jump's second key")
	_check((m.key_rows.jump.k1 as Button).text == "K", "the key box shows K (%s)" % (m.key_rows.jump.k1 as Button).text)
	m.tabs.current_tab = 0
	(m.w["graphics/preset"] as OptionButton).select(0)
	(m.w["graphics/preset"] as OptionButton).item_selected.emit(0)
	await _wait(0.2)
	_check(s.v["graphics/preset"] == "low" and is_equal_approx(root.scaling_3d_scale, 0.67), "the preset menu sets Low")
	(m.w["graphics/ssao"] as CheckButton).button_pressed = true
	_check(s.v["graphics/preset"] == "custom" and (m.w["graphics/preset"] as OptionButton).selected == 3, "a toggle in the menu: the preset shows Custom")
	(m.w["controls/fov"] as HSlider).value = 90.0
	_check(is_equal_approx(g.player.base_fov, 90.0), "the FOV slider sets the camera's field of view")
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	Input.parse_input_event(esc)
	await _wait(0.1)
	esc = esc.duplicate()
	esc.pressed = false
	Input.parse_input_event(esc)
	await _wait(0.1)
	_check(not SettingsMenu.is_open and g.state == "paused", "Esc closes the settings, the game stays paused")
	g.resume()
	s.reset_all()
	await _wait(0.3)


# ---------------------------------------------------------------- gamepad
func _axis(axis: int, value: float) -> void:
	var e := InputEventJoypadMotion.new()
	e.device = 0
	e.axis = axis as JoyAxis
	e.axis_value = value
	Input.parse_input_event(e)


func _button(b: int, on: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.device = 0
	e.button_index = b as JoyButton
	e.pressed = on
	e.pressure = 1.0 if on else 0.0
	Input.parse_input_event(e)


func _gamepad() -> void:
	var p := g.player
	p.yaw = 0.0
	await _wait(0.5)
	var p0 := p.global_position
	_axis(JOY_AXIS_LEFT_Y, -1.0)
	await _wait(0.8)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	await _wait(0.2)
	var moved := (p.global_position - p0) * Vector3(1, 0, 1)
	_check(moved.length() > 1.5 and moved.z < -1.0, "left stick up walks forward (%.2f m, z %.2f)" % [moved.length(), moved.z])
	_check(PadInput.I.using_pad, "the gamepad is the last device")
	var hints: RichTextLabel = g.ui.screens.hud.get_node("KeyHints")
	_check(hints.text.contains("[b]Y[/b] spellbook") and hints.text.contains("[b]RT[/b] cast"), "HUD shows gamepad hints")
	g.ui.ptt_idle()
	_check(g.ui.ptt_label.text.contains("[b]B[/b]"), "talk hint names the B button: %s" % g.ui.ptt_label.text)
	# small stick moves stay inside the dead zone
	await _wait(0.6)
	p0 = p.global_position
	_axis(JOY_AXIS_LEFT_Y, -0.1)
	await _wait(0.5)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_check((p.global_position - p0).length() < 0.2, "a stick inside the dead zone does not move (%.2f m)" % (p.global_position - p0).length())
	# right stick looks
	var y0 := p.yaw
	_axis(JOY_AXIS_RIGHT_X, 1.0)
	await _wait(0.5)
	_axis(JOY_AXIS_RIGHT_X, 0.0)
	await _wait(0.1)
	var turned := y0 - p.yaw
	_check(turned > 0.8 and turned < 2.0, "right stick turns right (%.2f rad in 0.5 s)" % turned)
	s.set_value("controls/pad_look", 2.0)
	y0 = p.yaw
	_axis(JOY_AXIS_RIGHT_X, 1.0)
	await _wait(0.5)
	_axis(JOY_AXIS_RIGHT_X, 0.0)
	await _wait(0.1)
	_check(y0 - p.yaw > turned * 1.6, "look speed 2 turns about twice as fast (%.2f rad)" % (y0 - p.yaw))
	s.set_value("controls/pad_look", 1.0)
	# Y opens and closes the book
	_button(JOY_BUTTON_Y, true)
	await _wait(0.1)
	_button(JOY_BUTTON_Y, false)
	await _wait(0.2)
	_check(g.book_open, "Y opens the book")
	_button(JOY_BUTTON_B, true)
	await _wait(0.1)
	_button(JOY_BUTTON_B, false)
	await _wait(0.2)
	_check(not g.book_open and g.state == "playing", "B closes the book")
	# RT casts the open page: one pull = one cast
	var sp: Dictionary = g.add_spell(g.presets.emberBolt.duplicate(true), "ember bolt test")
	g.show_page(g.pages_index(sp) + 1, false)
	g.ux_event.connect(_on_ux)
	casts = 0
	p.mana = p.max_mana
	p.cooldowns.clear()
	_axis(JOY_AXIS_TRIGGER_RIGHT, 0.6)
	await _wait(0.05)
	_axis(JOY_AXIS_TRIGGER_RIGHT, 0.8)
	await _wait(0.05)
	_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await _wait(0.2)
	_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await _wait(0.2)
	_check(casts == 1, "RT casts the open page once per pull (%d casts)" % casts)
	p.cooldowns.clear()
	_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await _wait(0.2)
	_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await _wait(0.2)
	_check(casts == 2, "a second pull casts again (%d casts)" % casts)
	g.ux_event.disconnect(_on_ux)
	# LT swings the weapon
	p.attack_cd = 0.0
	_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
	await _wait(0.15)
	var swung := p.swing_t >= 0.0 or p.attack_cd > 0.0
	_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	_check(swung, "LT swings the weapon")
	# Start pauses, B resumes
	_button(JOY_BUTTON_START, true)
	await _wait(0.1)
	_button(JOY_BUTTON_START, false)
	await _wait(0.1)
	_check(g.state == "paused", "Start opens the menu")
	_button(JOY_BUTTON_DPAD_DOWN, true)
	await _wait(0.1)
	_button(JOY_BUTTON_DPAD_DOWN, false)
	await _wait(0.1)
	var fo := root.gui_get_focus_owner()
	_check(fo is Button and fo.is_visible_in_tree(), "a gamepad press in the menu focuses a button (%s)" % (fo.name if fo else "none"))
	_button(JOY_BUTTON_B, true)
	await _wait(0.1)
	_button(JOY_BUTTON_B, false)
	await _wait(0.1)
	_check(g.state == "playing", "B goes back to the game")
	# a key press: keyboard hints again
	var k := InputEventKey.new()
	k.physical_keycode = KEY_W
	k.keycode = KEY_W
	k.pressed = true
	Input.parse_input_event(k)
	await _wait(0.05)
	k = k.duplicate()
	k.pressed = false
	Input.parse_input_event(k)
	await _wait(0.1)
	_check(not PadInput.I.using_pad and hints.text.begins_with("[b]V[/b] hold"), "a key press: keyboard hints again")


func _on_ux(kind: String, _d: Dictionary) -> void:
	if kind == "cast":
		casts += 1


# ---------------------------------------------------------------- subtitles and text size
func _subtitles() -> void:
	var sub := Subtitles.I
	sub.clear()
	await _wait(0.05)
	g.mp.info[2] = {name = "Mira"}
	g.mp.words_line(2, "ignis ardens [b]tricks[/b]")
	await _wait(0.05)
	var lines := sub.lines()
	_check(lines.size() == 1 and lines[0] == "Mira: ignis ardens [b]tricks[/b]", "a remote wizard's words as a subtitle: %s" % str(lines))
	g.mp.words_line(g.mp.my_id(), "my own words")
	_check(sub.lines().size() == 1, "my own words are not shown to me")
	s.set_value("access/subtitles", false)
	g.mp.words_line(2, "hidden words")
	_check(sub.lines().size() == 1, "subtitles off: nothing new is shown")
	s.set_value("access/subtitles", true)
	for i in 5:
		g.mp.words_line(2, "line %d" % i)
	await _wait(0.05)
	_check(sub.lines().size() == Subtitles.MAX_LINES and sub.lines()[-1] == "Mira: line 4", "at most %d lines, newest last" % Subtitles.MAX_LINES)
	await _wait(10.5)
	_check(sub.lines().is_empty(), "subtitles fade away")
	g.mp.info.erase(2)
	g.mp.send_words("not in a network game")   # must do nothing
	_check(sub.lines().is_empty(), "no network game: no words sent")


func _text_size() -> void:
	var h0 := root.get_visible_rect().size.y
	var t0 := root.get_final_transform().get_scale().y
	s.set_value("access/text_size", "large")
	await _wait(0.1)
	var h1 := root.get_visible_rect().size.y
	var t1 := root.get_final_transform().get_scale().y
	_check(is_equal_approx(root.content_scale_factor, 1.25) and h1 < h0 * 0.85 and t1 > t0 * 1.2,
		"large text: the HUD is drawn 1.25 times bigger (UI height %.0f -> %.0f, scale %.2f -> %.2f)" % [h0, h1, t0, t1])
	s.set_value("access/text_size", "small")
	await _wait(0.1)
	_check(is_equal_approx(root.content_scale_factor, 0.85), "small text")
	s.set_value("access/text_size", "normal")


# ---------------------------------------------------------------- bug report
func _rm_tree(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for sub in d.get_directories():
		_rm_tree(dir.path_join(sub))
	for file in d.get_files():
		d.remove(file)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(dir))


func _bug_report() -> void:
	_rm_tree(BUGS)
	BugReport.base_dir = BUGS
	var c := _cfg()
	c.set_value("player", "name", "Secret Name")
	c.set_value("net", "player_id", "abcdef0123456789")
	c.save(CFG)
	g.ui.feed("hello [b]feed[/b] line")
	var r := BugReport.write("The fireball went through the wall.", false)
	var dir := String(r.dir)
	_check(r.error == "" and dir.begins_with(BUGS), "bug report folder made: %s" % r.path)
	for file in ["godot.log", "settings.cfg", "info.txt", "feed.txt", "note.txt"]:
		_check(FileAccess.file_exists(dir.path_join(file)), "bug report has %s" % file)
	var info := FileAccess.get_file_as_string(dir.path_join("info.txt"))
	_check(info.contains("GPU:") and info.contains("OS: ") and info.contains("Game version: 0.1.0") and info.contains("Godot:"), "info.txt has version, OS and GPU")
	print(info)
	_check(FileAccess.get_file_as_string(dir.path_join("feed.txt")).contains("hello feed line"), "feed.txt has the last feed lines (plain text)")
	_check(FileAccess.get_file_as_string(dir.path_join("note.txt")).contains("fireball"), "note.txt has the player's text")
	var sc := FileAccess.get_file_as_string(dir.path_join("settings.cfg"))
	_check(sc.contains("[graphics]") and not sc.contains("Secret Name") and not sc.contains("abcdef0123456789"), "settings.cfg copy leaves out name and ids")
	_check(FileAccess.get_file_as_bytes(dir.path_join("godot.log")).size() > 0, "godot.log is not empty")
	# from the menu (no text: no note.txt)
	SettingsMenu.I.open_bug()
	await _wait(0.1)
	SettingsMenu.I._bug_save()
	var r2: Dictionary = SettingsMenu.I.last_report
	_check(r2.get("error", "x") == "" and not FileAccess.file_exists(String(r2.dir).path_join("note.txt")) and SettingsMenu.I.bug_msg.text.contains("Saved in"),
		"the menu's report: saved, its path shown")
	SettingsMenu.I.close()
	_rm_tree(BUGS)


# ---------------------------------------------------------------- broken files
func _hostile() -> void:
	var txt := """[player]
name="Keep me"

[graphics]
preset="ultra"
scale="huge"
shadows=1e+300
view=-5
foliage=-3
max_fps=99999999
upscaler=42
aa=["taa"]
fps_counter="yes"

[controls]
fov=9999.0
sens=nan
invert_y="yes"
pad_dead_look=-1.0

[audio]
master=-3
music=inf

[access]
text_size=42
subtitles=0

[keys]
jump=["key:999999999999", "pad:99", "axis:9:+", 5, "key:74", "key:74"]
hack_action=["key:65"]
pause=[]
fwd="notalist"
cast=["%s"]
""" % "x".repeat(5000)
	var f2 := FileAccess.open(CFG, FileAccess.WRITE)
	f2.store_string(txt)
	f2.close()
	var fwd0 := s.codes_of("fwd")
	s.load_file()
	var v := s.v
	_check(s.load_error == "", "the hostile file is read (%s)" % s.load_error)
	_check(v["graphics/preset"] == "high" and is_equal_approx(v["graphics/scale"], 1.0) and v["graphics/shadows"] == 3
		and is_equal_approx(v["graphics/view"], 0.6) and v["graphics/foliage"] == 0 and v["graphics/max_fps"] == 240
		and v["graphics/upscaler"] == "bilinear" and v["graphics/aa"] == "taa" and v["graphics/fps_counter"] == false,
		"graphics: defaults for wrong types, clamped numbers: %s" % str([v["graphics/preset"], v["graphics/scale"], v["graphics/shadows"], v["graphics/view"], v["graphics/foliage"], v["graphics/max_fps"]]))
	_check(is_equal_approx(v["controls/fov"], 110.0) and is_equal_approx(v["controls/sens"], 1.0) and v["controls/invert_y"] == false
		and is_equal_approx(v["controls/pad_dead_look"], 0.05), "controls: fov clamped, NaN and strings give defaults")
	_check(is_equal_approx(v["audio/master"], 0.0) and is_equal_approx(v["audio/music"], 0.8) and v["access/text_size"] == "normal" and v["access/subtitles"] == false,
		"audio and accessibility values safe")
	_check(s.codes_of("jump") == ["key:74"], "keys: bad codes dropped, a good one kept (%s)" % str(s.codes_of("jump")))
	_check(not InputMap.has_action("hack_action"), "an unknown action is not made")
	_check(_has_key("pause", KEY_ESCAPE), "an empty menu key list keeps Esc")
	_check(s.codes_of("fwd") == fwd0, "a key list that is not a list is ignored")
	s.apply_graphics()
	s.apply_controls()
	s.apply_audio()
	s.apply_access()
	await _wait(0.2)
	_check(g.player.base_fov <= 110.0 and root.content_scale_factor == 1.0, "the clamped values apply without trouble")
	s.save()
	var c := _cfg()
	_check(String(c.get_value("player", "name", "")) == "Keep me", "saving keeps the other sections of the file")
	_check(not c.has_section_key("keys", "hack_action"), "the unknown action is not written back")
	# a file that is not a settings file at all
	f2 = FileAccess.open(CFG, FileAccess.WRITE)
	f2.store_string("[graphics\nscale=((((" + char(1) + char(2) + " }}}")
	f2.close()
	s.load_file()
	_check(s.load_error != "", "a broken file: defaults (%s)" % s.load_error)
	s.save()
	_check(FileAccess.file_exists(CFG + ".bad") and _cfg().has_section("graphics"), "the broken file is kept as .bad, a clean file is written")
	# a file far too big
	f2 = FileAccess.open(CFG, FileAccess.WRITE)
	f2.store_string("[graphics]\nscale=0.5\n; " + "y".repeat(GameSettings.MAX_FILE + 10))
	f2.close()
	s.load_file()
	_check(s.load_error.contains("too big"), "a huge file is not read: %s" % s.load_error)
	_check(GameSettings.startup_quality() == 2, "start quality from a broken file: 2")
