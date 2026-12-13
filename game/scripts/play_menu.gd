extends Node
## Main menu "Play with friends" (local network): Host game, Join game, Setup. ui.gd calls build() in place
## of its old host/join row. The host is the spell server of its match (local_server.gd); guests find
## hosted games on the network by themselves (lan.gd) or join by IP.
## While this computer hosts, a small panel in the lobby shows its address and the spell server's state.

const LocalServerS := preload("res://scripts/local_server.gd")
const LanS := preload("res://scripts/lan.gd")
const SETTINGS := "user://settings.cfg"
const MODE_ITEMS := [["coop", "Co-op battle"], ["dungeon", "Dungeons"], ["pvp", "PvP arena"], ["practice", "Practice yard"], ["ctf", "Capture the flag"]]

var ui: UI
var panel: Control           # the open host or join panel
var host_box: PanelContainer # lobby: this computer hosts
var host_text: RichTextLabel
var _join_list: VBoxContainer
var _join_note: RichTextLabel


## Called by ui.gd while it builds the main menu.
static func build(u: UI, v: VBoxContainer) -> void:
	var pm = load("res://scripts/play_menu.gd").new()
	pm.name = "PlayMenu"
	pm.ui = u
	u.add_child(pm)
	pm._menu_row(v)


func _menu_row(v: VBoxContainer) -> void:
	var title := ui._label("Play with friends", 26, ui.title_font)
	title.modulate = UI.GOLD
	v.add_child(title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	for b in [["Host game", _open_host], ["Join game", _open_join], ["Setup", _open_setup]]:
		var btn: Button = ui._button(row, b[0], b[1])
		btn.custom_minimum_size = Vector2(150, 46)
	_build_host_box()
	# the first start of the game (no test or screenshot arguments): the setup screen
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().is_empty():
		var s := ConfigFile.new()
		s.load(SETTINGS)
		if not bool(s.get_value("player", "setup_done", false)):
			_open_setup.call_deferred()


static func saved_name() -> String:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	return String(s.get_value("player", "name", "Wizard"))


static func save_name(nm: String) -> void:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	s.set_value("player", "name", nm.strip_edges().left(20))
	s.save(SETTINGS)


# ---------------------------------------------------------------- panels
func _panel(title: String, w := 720.0) -> VBoxContainer:
	close_panel()
	panel = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	ui.root.add_child(panel)
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0, 0, 0, 0.55)
	panel.add_child(shade)
	var v: VBoxContainer = ui._center_panel(panel, w)
	var t := ui._label(title, 30, ui.title_font)
	t.modulate = UI.GOLD
	v.add_child(t)
	return v


func close_panel() -> void:
	if is_instance_valid(panel):
		panel.queue_free()
	panel = null
	LanS.ensure(Game.I).scan(false)


func _row(v: Control, label: String, ctl: Control) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var l := ui._label(label, 20)
	l.custom_minimum_size = Vector2(170, 0)
	h.add_child(l)
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(ctl)
	v.add_child(h)
	return ctl


func _edit(text: String, hint := "", secret := false) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.placeholder_text = hint
	e.secret = secret
	e.custom_minimum_size = Vector2(0, 42)
	return e


func _open_host() -> void:
	var v := _panel("Host a game")
	var note: RichTextLabel = ui._rich(17)
	note.text = "You play too, and your computer is the spell server of the match: your friends' spells are forged by your Claude Code. Friends on the same network find the game in [b]Join game[/b]."
	v.add_child(note)
	var nm := _row(v, "Your name", _edit(saved_name(), "Wizard")) as LineEdit
	var mode := OptionButton.new()
	for m in MODE_ITEMS:
		mode.add_item(m[1])
	_row(v, "Mode", mode)
	var maxp := SpinBox.new()
	maxp.min_value = 2
	maxp.max_value = 12
	maxp.value = MP.MAX_PLAYERS
	_row(v, "Players at most", maxp)
	var pw := _row(v, "Password", _edit("", "none (anyone on the network may join)", true)) as LineEdit
	var port := SpinBox.new()
	port.min_value = 1024
	port.max_value = 65535
	port.value = MP.PORT
	_row(v, "Game port (UDP)", port)
	var status: RichTextLabel = ui._rich(17)
	v.add_child(status)
	var ls = LocalServerS.ensure(Game.I)
	status.text = _server_line(ls)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	v.add_child(btns)
	ui._button(btns, "Host", func():
		save_name(nm.text)
		var mp: MP = Game.I.mp
		mp.max_players = int(maxp.value)
		mp.password = pw.text.strip_edges().left(64)
		var err: String = mp.host(String(MODE_ITEMS[mode.selected][0]), nm.text, int(port.value))
		if err != "":
			status.text = "[color=#ff9080]%s[/color] Another program may use this port: pick another one." % err
			return
		close_panel())
	ui._button(btns, "Back", close_panel)


func _open_join() -> void:
	var v := _panel("Join a game", 760.0)
	var nm := _row(v, "Your name", _edit(saved_name(), "Wizard")) as LineEdit
	var pw := _row(v, "Password", _edit("", "only if the host set one", true)) as LineEdit
	var t := ui._label("Games on your network", 22, ui.title_font)
	t.modulate = UI.GOLD
	v.add_child(t)
	_join_list = VBoxContainer.new()
	_join_list.add_theme_constant_override("separation", 6)
	v.add_child(_join_list)
	_join_note = ui._rich(17)
	_join_note.text = "[i]Looking for games on your network ...[/i]"
	v.add_child(_join_note)
	var ip_row := HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 10)
	v.add_child(ip_row)
	var ip := _edit("", "or the host's IP, like 192.168.1.20")
	ip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip_row.add_child(ip)
	var port := SpinBox.new()
	port.min_value = 1
	port.max_value = 65535
	port.value = MP.PORT
	ip_row.add_child(port)
	var go := func(address: String, p: int):
		if address.strip_edges() == "":
			_join_note.text = "[color=#ff9080]Enter the host's IP address.[/color]"
			return
		save_name(nm.text)
		Game.I.mp.join_password = pw.text.strip_edges().left(64)
		var err: String = Game.I.mp.join(address.strip_edges(), nm.text, p)
		if err != "":
			_join_note.text = "[color=#ff9080]%s[/color]" % err
			return
		close_panel()
	ui._button(ip_row, "Join", func(): go.call(ip.text, int(port.value)))
	ui._button(v, "Back", close_panel)
	var lan = LanS.ensure(Game.I)
	var refresh := func():
		if not is_instance_valid(_join_list):
			return
		for c in _join_list.get_children():
			c.queue_free()
		var list: Array = lan.list()
		_join_note.text = "[i]Looking for games on your network ...[/i]" if list.is_empty() else ""
		for gm in list:
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 12)
			var l: RichTextLabel = ui._rich(19)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.text = "[b]%s[/b] · %s · %d/%d players%s%s · %s" % [gm.name, MP.mode_title(gm.mode), gm.players, gm.max,
				" · match running" if gm.phase == "game" else "", " · [color=#ffc080]password[/color]" if gm.password else "",
				gm.address]
			if not gm.same_version:
				l.text += " · [color=#ff9080]other game version[/color]"
			row.add_child(l)
			var a: String = gm.address
			var p: int = gm.port
			ui._button(row, "Join", func(): go.call(a, p))
			_join_list.add_child(row)
	if not lan.games_changed.is_connected(refresh):
		lan.games_changed.connect(refresh)
	lan.scan(true)
	refresh.call()


func _open_setup() -> void:
	close_panel()
	var s = load("res://scripts/setup_screen.gd").new()
	s.name = "SetupScreen"
	s.menu = self
	ui.add_child(s)


# ---------------------------------------------------------------- lobby: this computer hosts
func _build_host_box() -> void:
	host_box = PanelContainer.new()
	host_box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	host_box.position = Vector2(-560, 20)
	host_box.custom_minimum_size = Vector2(540, 0)
	host_box.visible = false
	ui.root.add_child(host_box)
	var v := VBoxContainer.new()
	v.name = "Box"
	host_box.add_child(v)
	host_text = ui._rich(16)
	host_text.custom_minimum_size = Vector2(520, 0)
	v.add_child(host_text)
	var retry: Button = ui._button(v, "Retry the spell server", func():
		var ls = LocalServerS.ensure(Game.I)
		ls.stop()
		ls.start())
	retry.name = "Retry"
	retry.add_theme_font_size_override("font_size", 16)


static func lan_addresses() -> PackedStringArray:
	var out := PackedStringArray()
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and a != "127.0.0.1" and not a.begins_with("169.254."):
			out.append(a)
	return out


func _server_line(ls) -> String:
	match ls.state:
		"running", "external":
			var sp := "speech ready" if ls.speech == "ready" else ("speech model downloading: %s" % ls.speech_progress if ls.speech_progress != "" \
				else ("speech loading" if ls.speech in ["loading", "idle"] else "[color=#ffc080]no speech-to-text[/color]"))
			var cl := "Claude Code found" if ls.claude else "[color=#ffc080]Claude Code not found: offline spells (see Setup)[/color]"
			return "Spell server: [color=#a0ffa0]running[/color] · %s · %s" % [cl, sp]
		"starting":
			return "Spell server: [i]starting ...[/i]"
		"failed":
			return "Spell server: [color=#ff9080]%s[/color]" % ls.message
	return "Spell server: starts when you host."


var _box_t := 0.0
func _process(dt: float) -> void:
	var mp: MP = Game.I.mp if Game.I else null
	var show := mp != null and mp.active and mp.is_host and not mp.dedicated and Game.I.state == "lobby"
	host_box.visible = show
	if not show:
		return
	_box_t -= dt
	if _box_t > 0.0:
		return
	_box_t = 1.0
	var ls = LocalServerS.ensure(Game.I)
	if ls.running():
		ls.refresh()
	var lan = LanS.ensure(Game.I)
	var addrs := lan_addresses()
	host_text.text = "[b]You host[/b] on %s, UDP port %d. Friends on your network see the game in [b]Join game[/b]%s.\n%s%s" % [
		", ".join(addrs) if not addrs.is_empty() else "this computer", lan._host_port,
		" (password set)" if mp.password != "" else "", _server_line(ls),
		("\n[color=#ffc080]%s[/color]" % lan.bind_error) if lan.bind_error != "" else ""]
	host_box.get_node("Box/Retry").visible = ls.state == "failed"
