extends Node
## Setup (opens by itself at the first start; the main menu's Setup button opens it again).
##   - your wizard name
##   - the microphone: a level meter, "no microphone found", and "Test my voice" (records 2 s and shows
##     what the spell server heard; a guest in a match is heard by the host)
##   - hosting: is Claude Code installed and logged in (a tiny real `claude -p` call), does the spell server
##     start, is the speech model ready (it downloads once, about 80 MB). Clear words for what is missing.
##   - "Start the spell server with the game" (solo play forges with Claude too)
## Saved in user://settings.cfg ([player] name, setup_done; [server] autostart).

const LocalServerS := preload("res://scripts/local_server.gd")
const SETTINGS := "user://settings.cfg"

var menu: Node               # play_menu.gd
var root: Control
var name_edit: LineEdit
var mic_bar: ProgressBar
var mic_text: RichTextLabel
var voice_text: RichTextLabel
var host_text: RichTextLabel
var auto_box: CheckBox
var _checking := false
var _claude_line := "[i]not checked yet[/i]"
var _testing := false


func _ready() -> void:
	var ui: UI = Game.I.ui
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	ui.root.add_child(root)
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0, 0, 0, 0.6)
	root.add_child(shade)
	var v: VBoxContainer = ui._center_panel(root, 820.0)
	var t := ui._label("Setup", 32, ui.title_font)
	t.modulate = UI.GOLD
	v.add_child(t)
	var s := ConfigFile.new()
	s.load(SETTINGS)
	# name
	var nrow := HBoxContainer.new()
	nrow.add_theme_constant_override("separation", 12)
	v.add_child(nrow)
	nrow.add_child(ui._label("Your wizard name", 20))
	name_edit = LineEdit.new()
	name_edit.text = String(s.get_value("player", "name", "Wizard"))
	name_edit.custom_minimum_size = Vector2(300, 42)
	nrow.add_child(name_edit)
	# microphone
	v.add_child(_heading(ui, "Microphone"))
	mic_bar = ui._bar(Color(0.5, 0.95, 0.55))
	mic_bar.max_value = 1.0
	mic_bar.custom_minimum_size = Vector2(760, 16)
	v.add_child(mic_bar)
	mic_text = ui._rich(17)
	v.add_child(mic_text)
	var vrow := HBoxContainer.new()
	vrow.add_theme_constant_override("separation", 12)
	v.add_child(vrow)
	ui._button(vrow, "Test my voice", _test_voice)
	voice_text = ui._rich(17)
	voice_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	voice_text.text = "Press it and say a few words (2 seconds)."
	vrow.add_child(voice_text)
	# hosting
	v.add_child(_heading(ui, "Hosting (your computer forges the spells of the match)"))
	host_text = ui._rich(17)
	host_text.custom_minimum_size = Vector2(780, 0)
	v.add_child(host_text)
	auto_box = CheckBox.new()
	auto_box.text = "Start the spell server with the game (Claude spells in solo play too)"
	auto_box.button_pressed = bool(s.get_value("server", "autostart", false))
	v.add_child(auto_box)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	v.add_child(btns)
	ui._button(btns, "Check hosting", _check_host)
	ui._button(btns, "Done", _close)
	var ls = LocalServerS.ensure(Game.I)
	ls.state_changed.connect(func(_s, _m): _update_host())
	# checked = the server stays for solo play from now on (not only after Done): without this, the
	# server that Check hosting started was stopped 3 s later, and Test my voice found no server
	auto_box.toggled.connect(func(on: bool):
		ls.for_solo = on
		if on and not ls.running() and ls.state != "starting":
			ls.start())
	_update_host()


func _heading(ui: UI, text: String) -> Label:
	var l := ui._label(text, 22, ui.title_font)
	l.modulate = UI.GOLD
	return l


func _process(_dt: float) -> void:
	var voice: Voice = Game.I.voice
	if not voice.available():
		mic_bar.value = 0.0
		mic_text.text = "[color=#ffc080]No microphone found.[/color] Plug one in and start the game again, or press [b]Enter[/b] in the game to type spells."
		return
	var idx := AudioServer.get_bus_index("Record")
	var db := AudioServer.get_bus_peak_volume_left_db(idx, 0) if idx >= 0 else -80.0
	mic_bar.value = lerpf(mic_bar.value, clampf((db + 60.0) / 60.0, 0.0, 1.0), 0.3)
	mic_text.text = "Microphone found: %s. Speak and the bar moves." % AudioServer.input_device


func _test_voice() -> void:
	var g := Game.I
	if _testing:
		return
	if not g.voice.available():
		voice_text.text = "[color=#ffc080]No microphone found.[/color]"
		return
	_testing = true
	voice_text.text = "[i]Listening for 2 seconds ...[/i]"
	g.voice.start()
	await get_tree().create_timer(2.0).timeout
	var pcm: PackedByteArray = g.voice.stop()
	var peak := 0
	for i in range(0, pcm.size() - 1, 2):
		peak = maxi(peak, absi(pcm.decode_s16(i)))
	if peak < 300:
		voice_text.text = "[color=#ffc080]Nothing heard: the microphone is very quiet or muted.[/color]"
		_testing = false
		return
	voice_text.text = "[i]Recorded (loudest %d %%). Asking the spell server ...[/i]" % int(peak * 100 / 32768)
	# speech-to-text runs on the spell server: start it for the test if it does not run
	var ls = LocalServerS.ensure(g)
	var held: bool = ls.hold
	if not ls.running():
		ls.hold = true
		if ls.state == "failed":
			ls.state = "off"
		voice_text.text = "[i]Recorded. Starting the spell server ...[/i]"
		await ls.start()
		voice_text.text = "[i]Asking the spell server (the first time, it downloads the speech model: about 75 MB) ...[/i]"
	var res: Dictionary = await g.net.post_bytes("/api/transcribe", pcm, 240.0)
	ls.hold = held
	_testing = false
	if not is_instance_valid(voice_text):
		return
	if res.has("error"):
		voice_text.text = "[color=#ff9080]%s[/color] Speech-to-text runs on the spell server: check hosting below, or join a game (the host hears you)." % res.error
	elif String(res.get("text", "")) == "":
		voice_text.text = "The server heard no words. Speak a little louder or closer."
	else:
		voice_text.text = "Heard: [b]\"%s\"[/b]" % res.text


func _check_host() -> void:
	if _checking:
		return
	_checking = true
	var ls = LocalServerS.ensure(Game.I)
	ls.hold = true
	_claude_line = "[i]checking ...[/i]"
	_update_host()
	if ls.state == "failed":
		ls.state = "off"
	await ls.start()
	if ls.running():
		_claude_line = "[i]asking Claude Code a tiny question (up to a minute) ...[/i]"
		_update_host()
		var r: Dictionary = await Game.I.net.post_json("/api/selftest", {}, 75.0)
		if r.get("ok", false):
			_claude_line = "[color=#a0ffa0]Claude Code works[/color] (%.1f s). You can host: your friends' spells are forged here." % (float(r.get("ms", 0)) / 1000.0)
			if not auto_box.button_pressed:
				auto_box.button_pressed = true
		elif r.get("missing", false):
			_claude_line = "[color=#ff9080]Claude Code is not installed.[/color] Install it (claude.com/claude-code), run [code]claude[/code] once in a terminal to log in, then press [b]Check hosting[/b] again. Without it you can still host: spells come from the offline forge."
		else:
			_claude_line = "[color=#ff9080]Claude Code did not answer:[/color] %s\nRun [code]claude[/code] once in a terminal to log in, then press [b]Check hosting[/b] again." % String(r.get("detail", r.get("error", "?"))).left(200)
		await ls.refresh()
	else:
		_claude_line = "[color=#ffc080]not checked: the spell server did not start.[/color]"
	ls.hold = false
	_checking = false
	_update_host()


func _update_host() -> void:
	if not is_instance_valid(host_text):
		return
	var ls = LocalServerS.ensure(Game.I)
	var srv := ""
	match ls.state:
		"running", "external":
			srv = "[color=#a0ffa0]runs[/color]"
		"starting":
			srv = "[i]starting ...[/i]"
		"failed":
			srv = "[color=#ff9080]%s[/color]" % ls.message
		_:
			srv = "not started (it starts when you host or check)"
	var sp := "-"
	if ls.running():
		if ls.speech == "ready":
			sp = "[color=#a0ffa0]ready[/color]"
		elif ls.speech_progress != "":
			sp = "downloading the speech model once: %s" % ls.speech_progress
		elif ls.speech in ["loading", "idle"]:
			sp = "[i]loading ...[/i]"
		else:
			sp = "[color=#ffc080]off[/color] (typed spells still work)"
	host_text.text = "Spell server: %s\nClaude Code: %s\nSpeech-to-text: %s\nOnly the host needs Claude Code. Guests need nothing but the game." % [srv, _claude_line, sp]


var _upd_t := 0.0
func _physics_process(dt: float) -> void:
	_upd_t -= dt
	if _upd_t <= 0.0:
		_upd_t = 1.0
		var ls = LocalServerS.ensure(Game.I)
		if ls.running() and ls.speech != "ready":
			await ls.refresh()
		_update_host()


func _close() -> void:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	s.set_value("player", "name", name_edit.text.strip_edges().left(20))
	s.set_value("player", "setup_done", true)
	s.set_value("server", "autostart", auto_box.button_pressed)
	s.save(SETTINGS)
	var ls = LocalServerS.ensure(Game.I)
	ls.for_solo = auto_box.button_pressed
	if auto_box.button_pressed and not ls.running():
		ls.start()
	root.queue_free()
	queue_free()
