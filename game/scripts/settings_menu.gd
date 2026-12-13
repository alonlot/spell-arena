class_name SettingsMenu
extends CanvasLayer
## The Settings screen (main menu and pause menu): tabs Graphics, Controls, Audio, Accessibility,
## plus "Report a bug" and "Reset all to defaults". Works with the mouse, the keyboard (Tab and the
## arrow keys move, Enter picks, Esc goes back) and a gamepad (D-pad or left stick move, A picks,
## B goes back, LB and RB change the tab). Every change is applied and saved at once (GameSettings).

const TABS := ["Graphics", "Controls", "Audio", "Accessibility"]

static var is_open := false
static var I: SettingsMenu

var s: GameSettings
var u: UI
var root: Control
var tabs: TabContainer
var w := {}                 # "section/key" -> its control
var key_rows := {}          # action -> {k0, k1, pad: Button, warn: Label}
var key_grid: GridContainer
var waiting := {}           # {action, slot} while the next key or button is read
var listen_opt: OptionButton
var reset_btn: Button
var bug_box: Control
var bug_edit: TextEdit
var bug_msg: RichTextLabel
var bug_open_btn: Button
var bug_save_btn: Button
var last_report := {}
var _reset_armed := 0.0
var _refreshing := false
var _back_focus: Control = null


func _init() -> void:
	I = self


func _ready() -> void:
	layer = 20
	s = GameSettings.I
	u = Game.I.ui
	visible = false
	_build()
	s.changed.connect(func(_k): if visible: refresh())


# ---------------------------------------------------------------- open and close
## tab: one of TABS (or "" for the last one).
func open(tab := "") -> void:
	var f := get_viewport().gui_get_focus_owner()
	_back_focus = f
	visible = true
	is_open = true
	u.root.visible = false   # the menus under this one: no focus can move there
	bug_box.visible = false
	waiting.clear()
	if tab in TABS:
		tabs.current_tab = TABS.find(tab)
	refresh()
	tabs.get_tab_bar().grab_focus.call_deferred()


func open_bug() -> void:
	open()
	_bug_show()


func close() -> void:
	waiting.clear()
	visible = false
	is_open = false
	bug_box.visible = false
	u.root.visible = true
	if _back_focus and is_instance_valid(_back_focus) and _back_focus.is_visible_in_tree():
		_back_focus.grab_focus()
	elif PadInput.I and PadInput.I.using_pad:
		PadInput.focus_first(u.root)


# ---------------------------------------------------------------- build
func _build() -> void:
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.theme = u.root.theme
	add_child(root)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.62)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var mc := MarginContainer.new()
	mc.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		mc.add_theme_constant_override("margin_" + side, 80)
	for side in ["top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, 36)
	root.add_child(mc)
	var panel := PanelContainer.new()
	mc.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := u._label("Settings", 34, u.title_font)
	title.modulate = UI.GOLD
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var tip := u._label("Esc or B: back   ·   LB / RB: change tab", 16)
	tip.modulate = Color(1, 1, 1, 0.55)
	tip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(tip)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_font_override("font", u.title_font)
	tabs.add_theme_font_size_override("font_size", 20)
	tabs.add_theme_stylebox_override("panel", u._box(Color(0.05, 0.04, 0.03, 0.6), UI.GOLD.darkened(0.5), 1, 4))
	tabs.add_theme_stylebox_override("tab_selected", u._box(Color(0.3, 0.2, 0.1, 0.95), UI.GOLD, 2, 4))
	tabs.add_theme_stylebox_override("tab_unselected", u._box(Color(0.12, 0.09, 0.06, 0.9), UI.GOLD.darkened(0.5), 1, 4))
	tabs.add_theme_stylebox_override("tab_hovered", u._box(Color(0.22, 0.15, 0.08, 0.95), UI.GOLD.darkened(0.2), 1, 4))
	tabs.add_theme_stylebox_override("tab_focus", u._box(Color(0, 0, 0, 0), Color(1, 0.92, 0.7), 2, 4))
	tabs.add_theme_color_override("font_selected_color", Color(1, 0.92, 0.7))
	tabs.add_theme_color_override("font_unselected_color", UI.INK.darkened(0.2))
	v.add_child(tabs)
	tabs.get_tab_bar().focus_mode = Control.FOCUS_ALL
	_graphics_tab(_tab("Graphics"))
	_controls_tab(_tab("Controls"))
	_audio_tab(_tab("Audio"))
	_access_tab(_tab("Accessibility"))
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	v.add_child(foot)
	u._button(foot, "Report a bug", func(): _bug_show())
	reset_btn = u._button(foot, "Reset all to defaults", func(): _reset_all())
	reset_btn.name = "ResetAll"
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(gap)
	var close_btn := u._button(foot, "Close", func(): close())
	close_btn.name = "Close"
	_build_bug()


func _tab(tname: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = tname
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	tabs.add_child(sc)
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 14)
	sc.add_child(m)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 8)
	m.add_child(vb)
	return vb


func _heading(parent: Control, text: String) -> void:
	var l := u._label(text, 22, u.title_font)
	l.modulate = UI.GOLD
	parent.add_child(l)


func _note(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(600, 0)
	l.add_theme_font_size_override("font_size", 18)
	l.modulate = Color(1, 1, 1, 0.75)
	parent.add_child(l)
	return l


func _row(parent: Control, text: String, ctl: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(380, 0)
	l.add_theme_font_size_override("font_size", 20)
	h.add_child(l)
	h.add_child(ctl)
	parent.add_child(h)
	return h


## items: [[value, label], ...]
func _option(parent: Control, text: String, key: String, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.custom_minimum_size = Vector2(340, 40)
	for it in items:
		o.add_item(String(it[1]))
	o.set_meta("values", items.map(func(it): return it[0]))
	o.item_selected.connect(func(i: int):
		if _refreshing:
			return
		if key == "graphics/preset":
			if items[i][0] != "custom":
				s.set_preset(String(items[i][0]))
			else:
				refresh()
		else:
			s.set_value(key, items[i][0]))
	w[key] = o
	_row(parent, text, o)
	return o


func _check(parent: Control, text: String, key: String) -> CheckButton:
	var c := CheckButton.new()
	c.toggled.connect(func(on: bool):
		if not _refreshing:
			s.set_value(key, on))
	w[key] = c
	_row(parent, text, c)
	return c


func _slider(parent: Control, text: String, key: String, lo: float, hi: float, step: float, fmt: Callable) -> HSlider:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.custom_minimum_size = Vector2(300, 32)
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(sl)
	var val := Label.new()
	val.custom_minimum_size = Vector2(90, 0)
	val.add_theme_font_size_override("font_size", 19)
	h.add_child(val)
	sl.value_changed.connect(func(x: float):
		val.text = fmt.call(x)
		if not _refreshing:
			s.set_value(key, x))
	sl.set_meta("value_label", val)
	sl.set_meta("fmt", fmt)
	w[key] = sl
	_row(parent, text, h)
	return sl


func _graphics_tab(t: VBoxContainer) -> void:
	_option(t, "Quality preset", "graphics/preset", [["low", "Low"], ["medium", "Medium"], ["high", "High"], ["custom", "Custom"]])
	_note(t, "Low is for older or laptop graphics chips. Changing any option below makes the preset Custom.")
	_heading(t, "Display")
	_option(t, "Window", "graphics/window", [["windowed", "Windowed"], ["fullscreen", "Fullscreen"], ["borderless", "Borderless window"]])
	_check(t, "VSync (no tearing)", "graphics/vsync")
	_option(t, "Max FPS", "graphics/max_fps", [[0, "No limit"], [30, "30"], [60, "60"], [90, "90"], [120, "120"], [144, "144"], [165, "165"], [240, "240"]])
	_check(t, "Show FPS counter", "graphics/fps_counter")
	_heading(t, "Image")
	_slider(t, "Render scale", "graphics/scale", 0.5, 1.0, 0.01, func(x): return "%d%%" % roundi(x * 100.0))
	_option(t, "Upscaling", "graphics/upscaler", [["bilinear", "Bilinear (simple)"], ["fsr", "AMD FSR 1 (sharp)"], ["fsr2", "AMD FSR 2 (best, slower)"]])
	_option(t, "Anti-aliasing", "graphics/aa", [["off", "Off"], ["fxaa", "FXAA (fast)"], ["taa", "TAA + FXAA (smooth)"], ["msaa2", "MSAA 2x"], ["msaa4", "MSAA 4x"]])
	_option(t, "Shadows", "graphics/shadows", [[0, "Off"], [1, "Low"], [2, "Medium"], [3, "High"]])
	_check(t, "Ambient occlusion (SSAO)", "graphics/ssao")
	_check(t, "Bounced light (SSIL)", "graphics/ssil")
	_check(t, "Screen reflections (SSR)", "graphics/ssr")
	_check(t, "Glow", "graphics/glow")
	_check(t, "Volumetric fog and mist", "graphics/fog")
	_heading(t, "World")
	_option(t, "Foliage and grass", "graphics/foliage", [[0, "Low (no grass)"], [1, "Medium"], [2, "High"]])
	_option(t, "View distance", "graphics/view", [[0.6, "Near"], [0.8, "Medium"], [1.0, "Far"], [1.3, "Very far"]])
	_option(t, "Spell lights", "graphics/lights", [[4, "4 lights"], [8, "8 lights"], [16, "16 lights"]])
	_note(t, "Grass is planted again when Foliage changes (a short pause).")


func _controls_tab(t: VBoxContainer) -> void:
	_heading(t, "Mouse")
	_slider(t, "Mouse sensitivity", "controls/sens", 0.1, 4.0, 0.05, func(x): return "%.2f" % x)
	_check(t, "Invert mouse Y", "controls/invert_y")
	_slider(t, "Field of view", "controls/fov", 60.0, 110.0, 1.0, func(x): return "%d" % roundi(x))
	_heading(t, "Gamepad")
	_slider(t, "Look speed (right stick)", "controls/pad_look", 0.2, 3.0, 0.05, func(x): return "%.2f" % x)
	_slider(t, "Look dead zone", "controls/pad_dead_look", 0.05, 0.6, 0.01, func(x): return "%d%%" % roundi(x * 100.0))
	_slider(t, "Move dead zone (left stick)", "controls/pad_dead_move", 0.05, 0.6, 0.01, func(x): return "%d%%" % roundi(x * 100.0))
	_check(t, "Invert gamepad Y", "controls/pad_invert_y")
	_note(t, "Left stick moves, right stick looks. RT casts the open page, LT swings the weapon, LB and RB turn pages, Y opens the book, hold B and speak a spell.")
	_heading(t, "Keys")
	_note(t, "Click a box, then press a key (in the Gamepad column: a gamepad button, stick or trigger). Esc cancels, Delete clears. A red line shows a key that does two things.")
	key_grid = GridContainer.new()
	key_grid.columns = 4
	key_grid.add_theme_constant_override("h_separation", 10)
	key_grid.add_theme_constant_override("v_separation", 4)
	t.add_child(key_grid)
	rebuild_keys()
	var rk := u._button(t, "Reset keys to defaults", func():
		waiting.clear()
		s.reset_keys())
	rk.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


## The key table (again when an action is added by register_action).
func rebuild_keys() -> void:
	if key_grid == null:
		return
	for c in key_grid.get_children():
		c.queue_free()
	key_rows.clear()
	for h in ["Action", "Key", "Second key", "Gamepad"]:
		var l := u._label(h, 18, u.title_font)
		l.modulate = UI.GOLD
		key_grid.add_child(l)
	for a in s.labels:
		var name_box := VBoxContainer.new()
		name_box.add_theme_constant_override("separation", 0)
		var nl := Label.new()
		nl.text = s.labels[a]
		nl.custom_minimum_size = Vector2(360, 0)
		nl.add_theme_font_size_override("font_size", 19)
		name_box.add_child(nl)
		var warn := Label.new()
		warn.add_theme_font_size_override("font_size", 15)
		warn.add_theme_color_override("font_color", Color(1.0, 0.5, 0.42))
		warn.visible = false
		name_box.add_child(warn)
		key_grid.add_child(name_box)
		var row := {warn = warn}
		for slot in 3:
			var b := Button.new()
			b.custom_minimum_size = Vector2(190, 38)
			b.add_theme_font_override("font", u.body_font)
			b.add_theme_font_size_override("font_size", 19)
			b.clip_text = true
			b.pressed.connect(func(): _wait_for(a, slot))
			key_grid.add_child(b)
			row["k%d" % slot] = b
		key_rows[a] = row
	if visible:
		refresh()


func _audio_tab(t: VBoxContainer) -> void:
	_slider(t, "Master volume", "audio/master", 0.0, 1.0, 0.05, func(x): return "%d%%" % roundi(x * 100.0))
	_slider(t, "Music volume", "audio/music", 0.0, 1.0, 0.05, func(x): return "%d%%" % roundi(x * 100.0))
	_slider(t, "Narrator (the old wizard), 0 = off", "audio/narrator", 0.0, 1.0, 0.05, func(x): return "off" if x <= 0.001 else "%d%%" % roundi(x * 100.0))
	_check(t, "Enemies speak their spells (text to speech)", "audio/tts")
	listen_opt = OptionButton.new()
	listen_opt.custom_minimum_size = Vector2(420, 40)
	listen_opt.add_item("Listen: say a spell's name to cast it")
	listen_opt.add_item("Hold the talk key and say a spell's name")
	listen_opt.item_selected.connect(func(i: int):
		if not _refreshing:
			Game.I.set_listen_mode("hands_free" if i == 0 else "hold"))
	_row(t, "Spell pages", listen_opt)
	_voice_rows(t)


## Voice chat (voice_chat.gd keeps and saves these in [voicechat]; the pause menu has them too,
## with a mute box per player).
var voice_opt: OptionButton
var voice_vol: HSlider
var voice_mute_box: CheckButton
var voice_hp_box: CheckButton


func _voice_rows(t: VBoxContainer) -> void:
	if Game.I.mp.get("voice_chat") == null:
		return
	_heading(t, "Voice chat")
	_note(t, "Voices come from the wizards in network games: loud near, gone beyond about 40 m, muffled behind walls.")
	voice_opt = OptionButton.new()
	voice_opt.custom_minimum_size = Vector2(420, 40)
	for k in ["Open mic (speak to talk)", "Push to talk (hold the talk key)", "Off"]:
		voice_opt.add_item(k)
	voice_opt.item_selected.connect(func(i: int):
		if not _refreshing:
			u._set_voice_mode(VoiceChat.MODES[i]))
	_row(t, "Voice chat", voice_opt)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	voice_vol = HSlider.new()
	voice_vol.min_value = 0.0
	voice_vol.max_value = 1.5
	voice_vol.step = 0.05
	voice_vol.custom_minimum_size = Vector2(300, 32)
	voice_vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(voice_vol)
	var val := Label.new()
	val.custom_minimum_size = Vector2(90, 0)
	val.add_theme_font_size_override("font_size", 19)
	h.add_child(val)
	voice_vol.set_meta("value_label", val)
	voice_vol.value_changed.connect(func(x: float):
		val.text = "%d%%" % roundi(x * 100.0)
		if not _refreshing:
			Game.I.mp.voice_chat.set_volume(x))
	_row(t, "Voice volume", h)
	voice_mute_box = CheckButton.new()
	voice_mute_box.toggled.connect(func(on: bool):
		if not _refreshing:
			Game.I.mp.voice_chat.set_muted(on))
	_row(t, "Mute my microphone", voice_mute_box)
	voice_hp_box = CheckButton.new()
	voice_hp_box.toggled.connect(func(on: bool):
		if not _refreshing:
			Game.I.mp.voice_chat.set_headphones(on))
	_row(t, "I use headphones (no echo guard)", voice_hp_box)


func _voice_refresh() -> void:
	var vc = Game.I.mp.get("voice_chat")
	if vc == null or voice_opt == null:
		return
	voice_opt.select(VoiceChat.MODES.find(vc.mode))
	voice_vol.set_value_no_signal(float(vc.volume))
	(voice_vol.get_meta("value_label") as Label).text = "%d%%" % roundi(float(vc.volume) * 100.0)
	voice_mute_box.set_pressed_no_signal(bool(vc.muted))
	voice_hp_box.set_pressed_no_signal(bool(vc.headphones))


func _access_tab(t: VBoxContainer) -> void:
	_check(t, "Subtitles", "access/subtitles")
	_note(t, "Subtitles show the words other wizards speak to make or cast a spell, with their name, near the bottom of the screen. Voice chat is not written out.")
	_option(t, "Text size", "access/text_size", [["small", "Small"], ["normal", "Normal"], ["large", "Large"]])
	_note(t, "Text size changes all the game's text and panels.")


func _build_bug() -> void:
	bug_box = CenterContainer.new()
	bug_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	bug_box.visible = false
	root.add_child(bug_box)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	bug_box.add_child(dim)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(760, 0)
	bug_box.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	var t := u._label("Report a bug", 30, u.title_font)
	t.modulate = UI.GOLD
	v.add_child(t)
	var info := u._rich(18)
	info.text = "Write what happened, if you like. The report is saved on this computer, in a folder that opens when it is done: the game's log, your settings, your computer's graphics chip and system, and the last messages of the game. Nothing is sent anywhere. Attach the folder (as a zip) to your bug report."
	info.custom_minimum_size = Vector2(720, 0)
	v.add_child(info)
	bug_edit = TextEdit.new()
	bug_edit.placeholder_text = "What happened? What did you do just before? (optional)"
	bug_edit.custom_minimum_size = Vector2(720, 130)
	bug_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	bug_edit.add_theme_font_size_override("font_size", 19)
	v.add_child(bug_edit)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	bug_save_btn = u._button(row, "Save report", func(): _bug_save())
	bug_open_btn = u._button(row, "Open the folder", func():
		if last_report.has("path"):
			OS.shell_open(String(last_report.path)))
	bug_open_btn.visible = false
	u._button(row, "Back", func(): _bug_hide())
	bug_msg = u._rich(17)
	bug_msg.custom_minimum_size = Vector2(720, 0)
	bug_msg.selection_enabled = true
	bug_msg.mouse_filter = Control.MOUSE_FILTER_STOP
	v.add_child(bug_msg)


func _bug_show() -> void:
	bug_box.visible = true
	bug_msg.text = ""
	bug_open_btn.visible = false
	bug_edit.grab_focus.call_deferred()


func _bug_hide() -> void:
	bug_box.visible = false
	tabs.get_tab_bar().grab_focus.call_deferred()


func _bug_save() -> void:
	last_report = BugReport.write(bug_edit.text, true)
	if String(last_report.get("error", "")) != "":
		bug_msg.text = "[color=#ff9080]%s[/color]" % last_report.error
		return
	bug_edit.text = ""
	bug_open_btn.visible = true
	bug_msg.text = "Saved in:\n[color=#ffd27a]%s[/color]" % String(last_report.path).replace("[", "[lb]")
	bug_open_btn.grab_focus.call_deferred()


func _reset_all() -> void:
	if _reset_armed <= 0.0:
		_reset_armed = 4.0
		reset_btn.text = "Click again to reset everything"
		return
	_reset_armed = 0.0
	reset_btn.text = "Reset all to defaults"
	waiting.clear()
	s.reset_all()


# ---------------------------------------------------------------- show the values
func refresh() -> void:
	_refreshing = true
	for key in w:
		var c: Control = w[key]
		var val = s.v[key]
		if c is OptionButton:
			var vals: Array = c.get_meta("values")
			var idx := -1
			for i in vals.size():
				if typeof(vals[i]) == typeof(val) and vals[i] == val or (typeof(val) in [TYPE_INT, TYPE_FLOAT] and typeof(vals[i]) in [TYPE_INT, TYPE_FLOAT] and is_equal_approx(float(vals[i]), float(val))):
					idx = i
					break
			(c as OptionButton).select(idx)
		elif c is CheckButton:
			(c as CheckButton).set_pressed_no_signal(bool(val))
		elif c is HSlider:
			var sl := c as HSlider
			sl.set_value_no_signal(float(val))
			(sl.get_meta("value_label") as Label).text = (sl.get_meta("fmt") as Callable).call(float(val))
	if listen_opt:
		listen_opt.select(0 if Game.I.listen_mode == "hands_free" else 1)
	_voice_refresh()
	var con := s.conflicts()
	for a in key_rows:
		var row: Dictionary = key_rows[a]
		var codes := s.codes_of(a)
		var keys: Array = GameSettings._key_codes(codes)
		var pads: Array = GameSettings._pad_codes(codes)
		var shown := [keys[0] if keys.size() > 0 else "", keys[1] if keys.size() > 1 else "", pads[0] if pads.size() > 0 else ""]
		for slot in 3:
			var b: Button = row["k%d" % slot]
			if waiting.get("action") == a and int(waiting.get("slot", -1)) == slot:
				b.text = "Press a button ..." if slot == 2 else "Press a key ..."
				b.modulate = Color(0.7, 1.0, 1.0)
			else:
				b.text = GameSettings.code_label(String(shown[slot])) if shown[slot] != "" else "-"
				b.modulate = Color(1, 0.62, 0.55) if con.has(a) and shown[slot] != "" and _shared(String(shown[slot]), a) else Color(1, 1, 1)
		var warn: Label = row.warn
		warn.visible = con.has(a)
		warn.text = ("Also: " + ", ".join(PackedStringArray(con[a]))) if con.has(a) else ""
	_refreshing = false


## True when another action (or a fixed key) uses this code too.
func _shared(code: String, action: String) -> bool:
	for b in s.labels:
		if b != action and code in s.codes_of(b):
			return true
	return code.begins_with("key:") and GameSettings.FIXED_KEYS.has(int(code.substr(4)))


# ---------------------------------------------------------------- input
func _wait_for(action: String, slot: int) -> void:
	if action == "" or (waiting.get("action") == action and int(waiting.get("slot", -1)) == slot):
		waiting.clear()
	else:
		waiting = {action = action, slot = slot}
	refresh()


func _input(ev: InputEvent) -> void:
	if not visible:
		return
	if not waiting.is_empty():
		_capture(ev)
		return
	if ev.is_action_pressed("ui_cancel") and not (ev is InputEventKey and (ev as InputEventKey).is_echo()):
		if bug_box.visible:
			_bug_hide()
		else:
			close()
		get_viewport().set_input_as_handled()
		return
	if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).pressed and not bug_box.visible:
		var bi := (ev as InputEventJoypadButton).button_index
		if bi == JOY_BUTTON_LEFT_SHOULDER or bi == JOY_BUTTON_RIGHT_SHOULDER:
			tabs.current_tab = posmod(tabs.current_tab + (1 if bi == JOY_BUTTON_RIGHT_SHOULDER else -1), tabs.get_tab_count())
			tabs.get_tab_bar().grab_focus()
			get_viewport().set_input_as_handled()
			return
		if get_viewport().gui_get_focus_owner() == null:
			tabs.get_tab_bar().grab_focus()
			get_viewport().set_input_as_handled()


## The next key (or gamepad input for the Gamepad column) becomes the binding.
func _capture(ev: InputEvent) -> void:
	var a := String(waiting.action)
	var slot := int(waiting.slot)
	var code := ""
	var done := false
	if ev is InputEventKey and (ev as InputEventKey).pressed and not (ev as InputEventKey).echo:
		var k := ev as InputEventKey
		var kc: int = k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
		if kc == KEY_ESCAPE:
			done = true
		elif kc == KEY_BACKSPACE or kc == KEY_DELETE:
			s.set_binding(a, slot, "")
			done = true
		elif slot <= 1:
			code = "key:%d" % kc
	elif slot == 2 and ev is InputEventJoypadButton and (ev as InputEventJoypadButton).pressed:
		code = GameSettings.code_of(ev)
	elif slot == 2 and ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > 0.6:
		code = GameSettings.code_of(ev)
	elif ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
		done = true   # a click somewhere else cancels
	if code != "":
		s.set_binding(a, slot, code)
		done = true
	if done:
		waiting.clear()
		refresh()
	if ev is InputEventKey or ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
		get_viewport().set_input_as_handled()


func _process(dt: float) -> void:
	if _reset_armed > 0.0:
		_reset_armed -= dt
		if _reset_armed <= 0.0:
			reset_btn.text = "Reset all to defaults"
