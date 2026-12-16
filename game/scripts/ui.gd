class_name UI
extends CanvasLayer
## HUD, menus, spellbook screen, maps, damage numbers.

const GOLD := Color(0.86, 0.7, 0.38)
const INK := Color(0.95, 0.9, 0.8)
const SLOT_W := 118.0

var title_font: Font
var body_font: Font
var root: Control
var screens := {}
var hp_bar: ProgressBar
var mana_bar: ProgressBar
var shield_bar: ProgressBar
var hp_label: Label
var mana_label: Label
var slot_panels: Array = []
var ptt_label: RichTextLabel
var page_label: RichTextLabel
var prompt_label: RichTextLabel
var feed_box: VBoxContainer
var toast_label: RichTextLabel
var card_panel: PanelContainer
var card_text: RichTextLabel
var wave_label: Label
var weapon_label: RichTextLabel
var status_label: RichTextLabel
var vignette: ColorRect
var hurt: ColorRect
var minimap: Control
var bigmap: Control
var map_tex: ImageTexture
var book_list: ItemList
var book_text: RichTextLabel
var book_tab := "spells"
var book_keys: Array = []
var book_slot_btn: Button
var go_text: RichTextLabel
var type_edit: LineEdit
var type_panel: PanelContainer
var _numbers: Array = []
var _toast_t := 0.0
var _card_t := 0.0
var _hurt_t := 0.0
var _weave := Color(0, 0, 0, 0)
var _idle_t := -1.0
# network games
var lobby_title: Label
var lobby_sub: RichTextLabel
var lobby_rows: VBoxContainer
var lobby_mode: OptionButton
var lobby_time: OptionButton
var menu_time: OptionButton
var lobby_ready: CheckButton
var lobby_start: Button
var lobby_force: Button
var lobby_chat: RichTextLabel
var lobby_edit: LineEdit
var chat_panel: PanelContainer
var chat_edit: LineEdit
var score_panel: PanelContainer
var score_text: RichTextLabel
var pause_lobby_btn: Button
var pause_skip_btn: Button
var type_title: Label
# voice chat (network games)
var voice_label: RichTextLabel
var voice_panel: PanelContainer
var voice_mode: OptionButton
var voice_peers: VBoxContainer
var lobby_voice: OptionButton
var lobby_voice_line: RichTextLabel
const VOICE_MODES := ["Open mic (speak to talk)", "Push to talk (hold C)", "Off"]


func _ready() -> void:
	layer = 5
	title_font = load("res://assets/fonts/Cinzel.ttf")
	var g := FontVariation.new()
	g.base_font = load("res://assets/fonts/EBGaramond.ttf")
	body_font = g
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme()
	add_child(root)
	_build_hud()
	_build_menu()
	_build_pause()
	_build_book()
	_build_map()
	_build_gameover()
	_build_typebox()
	_build_lobby()
	_build_chatbox()
	_build_scoreboard()
	_build_dungeon_ui()
	_make_map_texture()
	# nothing on the HUD takes mouse clicks (they go to the game)
	for c in screens.hud.find_children("*", "Control", true, false):
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in screens.map.find_children("*", "Control", true, false):
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE


# ---------------------------------------------------------------- theme helpers
func _theme() -> Theme:
	var t := Theme.new()
	t.default_font = body_font
	t.default_font_size = 20
	var panel := _box(Color(0.07, 0.055, 0.04, 0.82), GOLD.darkened(0.35), 2, 6)
	t.set_stylebox("panel", "PanelContainer", panel)
	t.set_stylebox("panel", "Panel", panel)
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		var c := Color(0.16, 0.11, 0.07, 0.95)
		if st == "hover":
			c = Color(0.3, 0.2, 0.1, 0.95)
		elif st == "pressed":
			c = Color(0.42, 0.28, 0.12, 0.95)
		var b := _box(c, GOLD if st != "normal" else GOLD.darkened(0.4), 2, 4)
		b.content_margin_left = 22
		b.content_margin_right = 22
		b.content_margin_top = 8
		b.content_margin_bottom = 8
		if st == "focus":
			b.bg_color = Color(0, 0, 0, 0)
		t.set_stylebox(st, "Button", b)
	t.set_font("font", "Button", title_font)
	t.set_font_size("font_size", "Button", 20)
	t.set_color("font_color", "Button", INK)
	t.set_color("font_hover_color", "Button", Color(1, 0.92, 0.7))
	t.set_color("font_color", "Label", INK)
	t.set_color("default_color", "RichTextLabel", INK)
	t.set_font("bold_font", "RichTextLabel", body_font)
	t.set_stylebox("panel", "ItemList", _box(Color(0.05, 0.04, 0.03, 0.7), GOLD.darkened(0.5), 1, 4))
	t.set_stylebox("normal", "LineEdit", _box(Color(0.05, 0.04, 0.03, 0.9), GOLD, 2, 4))
	t.set_font_size("font_size", "LineEdit", 24)
	return t


func _box(bg: Color, border: Color, bw: int, r: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = border
	b.set_border_width_all(bw)
	b.set_corner_radius_all(r)
	b.content_margin_left = 12
	b.content_margin_right = 12
	b.content_margin_top = 8
	b.content_margin_bottom = 8
	b.shadow_color = Color(0, 0, 0, 0.35)
	b.shadow_size = 6
	return b


func _rich(size := 20, center := false) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_font_size_override("italics_font_size", size)
	r.add_theme_constant_override("outline_size", 6)
	r.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	if center:
		r.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return r


func _label(text: String, size := 20, font: Font = null) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	if font:
		l.add_theme_font_override("font", font)
	l.add_theme_constant_override("outline_size", 6)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	return l


func _bar(color: Color) -> ProgressBar:
	var p := ProgressBar.new()
	p.show_percentage = false
	p.custom_minimum_size = Vector2(300, 18)
	var bg := _box(Color(0.05, 0.04, 0.03, 0.8), GOLD.darkened(0.45), 2, 3)
	bg.content_margin_top = 0
	bg.content_margin_bottom = 0
	bg.shadow_size = 0
	var fg := _box(color, Color(0, 0, 0, 0), 0, 2)
	fg.shadow_size = 0
	p.add_theme_stylebox_override("background", bg)
	p.add_theme_stylebox_override("fill", fg)
	return p


func _screen(sname: String, full := true) -> Control:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE if not full else Control.MOUSE_FILTER_STOP
	c.visible = false
	root.add_child(c)
	screens[sname] = c
	return c


func _vignette_mat(color: Color) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform vec4 tint : source_color = vec4(1.0, 0.0, 0.0, 0.0);
void fragment() {
	vec2 d = (UV - 0.5) * vec2(1.6, 1.0);
	float v = smoothstep(0.35, 0.95, length(d));
	COLOR = vec4(tint.rgb, tint.a * v);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("tint", color)
	return m


# ---------------------------------------------------------------- HUD
func _build_hud() -> void:
	var h := _screen("hud", false)
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette.material = _vignette_mat(Color(0, 0, 0, 0))
	h.add_child(vignette)
	hurt = ColorRect.new()
	hurt.set_anchors_preset(Control.PRESET_FULL_RECT)
	hurt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hurt.material = _vignette_mat(Color(0.7, 0.0, 0.0, 0.0))
	h.add_child(hurt)
	# crosshair
	var ch := Control.new()
	ch.set_anchors_preset(Control.PRESET_CENTER)
	ch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ch.draw.connect(func():
		ch.draw_arc(Vector2.ZERO, 9.0, 0.0, TAU, 32, Color(1, 1, 1, 0.55), 1.5, true)
		ch.draw_circle(Vector2.ZERO, 1.8, Color(1, 1, 1, 0.9)))
	h.add_child(ch)
	# bars, bottom left
	var bars := VBoxContainer.new()
	bars.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	bars.position = Vector2(28, -150)
	bars.add_theme_constant_override("separation", 4)
	h.add_child(bars)
	weapon_label = _rich(19)
	weapon_label.custom_minimum_size = Vector2(320, 0)
	bars.add_child(weapon_label)
	hp_label = _label("", 17)
	bars.add_child(hp_label)
	var hp_stack := Control.new()
	hp_stack.custom_minimum_size = Vector2(300, 18)
	bars.add_child(hp_stack)
	hp_bar = _bar(Color(0.72, 0.12, 0.1))
	hp_stack.add_child(hp_bar)
	shield_bar = _bar(Color(0.55, 0.85, 1.0, 0.6))
	(shield_bar.get_theme_stylebox("background") as StyleBoxFlat).bg_color = Color(0, 0, 0, 0)
	shield_bar.add_theme_stylebox_override("background", StyleBoxEmpty.new())
	hp_stack.add_child(shield_bar)
	mana_label = _label("", 17)
	bars.add_child(mana_label)
	mana_bar = _bar(Color(0.2, 0.38, 0.95))
	bars.add_child(mana_bar)
	# slots, bottom center
	var sb := HBoxContainer.new()
	sb.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	sb.add_theme_constant_override("separation", 8)
	sb.position = Vector2(-(SLOT_W * 6 + 40) / 2.0, -96)
	h.add_child(sb)
	for i in Game.SLOT_COUNT:
		var p := Panel.new()
		p.custom_minimum_size = Vector2(SLOT_W, 76)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var strip := ColorRect.new()
		strip.position = Vector2(4, 4)
		strip.size = Vector2(SLOT_W - 8, 4)
		p.add_child(strip)
		var cd := ColorRect.new()
		cd.color = Color(0, 0, 0, 0.6)
		cd.position = Vector2(2, 2)
		cd.size = Vector2(SLOT_W - 4, 0)
		p.add_child(cd)
		var num := _label(str(i + 1), 15, title_font)
		num.position = Vector2(8, 8)
		num.modulate = GOLD
		p.add_child(num)
		var nm := Label.new()
		nm.add_theme_font_size_override("font_size", 16)
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		nm.position = Vector2(8, 28)
		nm.size = Vector2(SLOT_W - 14, 44)
		nm.clip_text = true
		nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		p.add_child(nm)
		var mana := _label("", 13)
		mana.position = Vector2(SLOT_W - 40, 6)
		mana.modulate = Color(0.6, 0.75, 1.0)
		p.add_child(mana)
		sb.add_child(p)
		slot_panels.append({panel = p, strip = strip, cd = cd, name = nm, mana = mana})
	# push-to-talk line above slots
	ptt_label = _rich(22, true)
	ptt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	ptt_label.position = Vector2(-450, -150)
	ptt_label.size = Vector2(900, 40)
	h.add_child(ptt_label)
	# the open page of the spellbook, and whether it listens
	page_label = _rich(18, true)
	page_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	page_label.position = Vector2(-450, -184)
	page_label.size = Vector2(900, 30)
	h.add_child(page_label)
	# voice chat: the microphone's state and who speaks (network games)
	# (bottom right, above the key hints: the centre is the book's)
	voice_label = _rich(19)
	voice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	voice_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	voice_label.position = Vector2(-500, -194)
	voice_label.size = Vector2(480, 30)
	h.add_child(voice_label)
	prompt_label = _rich(21, true)
	prompt_label.set_anchors_preset(Control.PRESET_CENTER)
	prompt_label.position = Vector2(-300, 40)
	prompt_label.size = Vector2(600, 30)
	h.add_child(prompt_label)
	var hint := _rich(15)
	hint.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint.position = Vector2(-330, -160)
	hint.size = Vector2(310, 152)
	hint.modulate = Color(1, 1, 1, 0.75)
	hint.name = "KeyHints"   # SETTINGS hook: settings.gd writes the player's keys or gamepad buttons here
	hint.text = "[b]V[/b] hold, speak a new spell · [b]Enter[/b] type\n[b]Wheel[/b] turn pages · say a spell's name\n[b]LMB[/b] weapon · [b]RMB / Q[/b] cast page · [b]1-6[/b] slots\n[b]E[/b] take weapon · [b]Tab[/b] spellbook · [b]M[/b] map\n[b]T[/b] chat · [b]O[/b] offer page · hold [b]`[/b] scores\n[b]C[/b] talk · [b]K[/b] mute mic (voice chat)\n[i]\"enchant my sword with ...\"[/i] enchants a weapon"
	h.add_child(hint)
	feed_box = VBoxContainer.new()
	feed_box.position = Vector2(24, 20)
	feed_box.custom_minimum_size = Vector2(520, 0)
	feed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(feed_box)
	toast_label = _rich(24, true)
	toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_label.position = Vector2(-450, 60)
	toast_label.size = Vector2(900, 40)
	h.add_child(toast_label)
	wave_label = _label("", 22, title_font)
	wave_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	wave_label.position = Vector2(-250, 262)
	wave_label.size = Vector2(230, 30)
	wave_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(wave_label)
	minimap = Control.new()
	minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	minimap.position = Vector2(-250, 20)
	minimap.size = Vector2(230, 230)
	minimap.clip_contents = true
	minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap.draw.connect(_draw_minimap)
	h.add_child(minimap)
	card_panel = PanelContainer.new()
	card_panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	card_panel.position = Vector2(-380, -120)
	card_panel.custom_minimum_size = Vector2(360, 0)
	card_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_panel.visible = false
	card_text = _rich(18)
	card_text.custom_minimum_size = Vector2(336, 0)
	card_panel.add_child(card_text)
	h.add_child(card_panel)


func _process(dt: float) -> void:
	var g := Game.I
	if g == null or g.player == null:
		return
	var p := g.player
	if screens.hud.visible:
		hp_bar.max_value = p.max_hp
		hp_bar.value = p.hp
		shield_bar.max_value = p.max_hp
		shield_bar.value = minf(p.shield, p.max_hp)
		mana_bar.max_value = p.max_mana
		mana_bar.value = p.mana
		hp_label.text = "Health  %d / %d%s" % [ceili(p.hp), p.max_hp, ("   Shield %d" % p.shield) if p.shield > 0.5 else ""]
		mana_label.text = "Mana  %d / %d" % [floori(p.mana), p.max_mana]
		var en = p.weapon.get("enchant")
		weapon_label.text = "[font_size=22]%s[/font_size]%s" % [Weapons.DATA[p.weapon.type].name,
			("  [color=%s]✦ %s[/color]" % [en.colors[0], en.name]) if en is Dictionary else ""]
		_page_line(g)
		for i in Game.SLOT_COUNT:
			var s: Dictionary = slot_panels[i]
			var sp = g.slots[i]
			var sel: bool = i == g.selected
			var style: StyleBoxFlat = _box(Color(0.07, 0.055, 0.04, 0.82), GOLD if sel else GOLD.darkened(0.55), 3 if sel else 1, 5)
			s.panel.add_theme_stylebox_override("panel", style)
			if sp == null:
				s.name.text = "empty"
				s.name.modulate = Color(1, 1, 1, 0.35)
				s.strip.color = Color(0, 0, 0, 0)
				s.cd.size.y = 0
				s.mana.text = ""
			else:
				s.name.text = sp.name
				s.name.modulate = Color(1, 1, 1, 1) if p.mana >= float(sp.manaCost) else Color(1, 0.6, 0.6, 0.8)
				s.strip.color = Color(sp.colors[0])
				s.mana.text = str(int(sp.manaCost))
				var cd: float = p.cooldowns.get(sp.name, 0.0)
				s.cd.size.y = 72.0 * clampf(cd / maxf(float(sp.cooldown), 0.01), 0.0, 1.0)
		if g.mode == "battle":
			wave_label.text = ("Wave %d · %d slain" % [g.wave, g.kills]) if g.wave > 0 else "The enemy gathers ..."
		elif g.mode == "pvp":
			wave_label.text = g.mp.score_line()
		elif g.mode == "dungeon":
			wave_label.text = _dungeon_line()
		elif g.mode == "ctf":
			wave_label.text = ""   # CTF hook: the CTF HUD shows the score
		else:
			wave_label.text = "Practice"
		voice_label.text = g.mp.voice_chat.hud_bb()
		if g.mp.active:
			wave_label.text += "\n%d wizards" % (g.mp.peers.size() + 1)
			if not g.mp.is_host:
				wave_label.text += " · %d ms" % g.mp.ping_ms(g.mp.my_id())
		minimap.queue_redraw()
	var sc: bool = g.mp.active and g.mp.phase == "game" and screens.hud.visible and not g.typing and Input.is_action_pressed("scores")
	score_panel.visible = sc
	if sc:
		score_text.text = _score_bb()
	# fades
	_toast_t -= dt
	toast_label.modulate.a = clampf(_toast_t, 0.0, 1.0)
	if _toast_t > 0.0:
		_place_toast()
	_card_t -= dt
	card_panel.modulate.a = clampf(_card_t, 0.0, 1.0)
	card_panel.visible = _card_t > 0.0
	_hurt_t = maxf(0.0, _hurt_t - dt * 1.6)
	(hurt.material as ShaderMaterial).set_shader_parameter("tint", Color(0.7, 0.0, 0.0, _hurt_t * 0.8 + (0.35 if p.hp < p.max_hp * 0.25 and p.alive else 0.0)))
	var wa := 0.0
	if _weave.a > 0.0:
		wa = 0.12 + 0.05 * sin(Time.get_ticks_msec() * 0.006)   # a hint at the edges; the motes carry the colour
	(vignette.material as ShaderMaterial).set_shader_parameter("tint", Color(_weave.r, _weave.g, _weave.b, wa))
	for c in feed_box.get_children():
		c.set_meta("t", float(c.get_meta("t")) - dt)
		c.modulate.a = clampf(float(c.get_meta("t")), 0.0, 1.0)
		if float(c.get_meta("t")) <= 0.0:
			c.queue_free()
	if _idle_t > 0.0:
		_idle_t -= dt
		if _idle_t <= 0.0 and not g.ptt_held and g.weaving == 0:
			ptt_idle()
	for n in _numbers.duplicate():
		var l: Label3D = n.label
		n.t += dt
		l.position += n.vel * dt
		n.vel.y -= dt * 2.0
		l.modulate.a = clampf(1.6 - n.t * 1.6, 0.0, 1.0)
		l.outline_modulate.a = l.modulate.a
		if n.t > 1.0:
			l.queue_free()
			_numbers.erase(n)
	if screens.map.visible:
		bigmap.queue_redraw()
	_process_ux(dt)
	if screens.lobby.visible and lobby_voice_line:
		lobby_voice_line.text = g.mp.voice_chat.hud_bb()


# ---------------------------------------------------------------- HUD API
func show_screen(sname: String) -> void:
	for k in screens:
		screens[k].visible = false
	if sname in ["hud", "book", "map", "pause", "gameover"]:
		screens.hud.visible = true
	screens[sname].visible = true
	if sname == "book":
		_render_book()
	if sname == "pause":
		pause_lobby_btn.visible = Game.I.mp.active and Game.I.mp.is_host
		pause_skip_btn.visible = Game.I.tutorial != null
		_fill_give_row()
		voice_refresh()
	if sname == "lobby":
		lobby_refresh()
		chat_refresh()
	if sname == "menu":
		if menu_time:
			menu_time.select(maxi(0, Game.TIME_CHOICES.find(Game.I.time_choice)))
		var b: Button = screens.menu.find_child("Battle", true, false)
		if b:
			b.grab_focus.call_deferred()


func _page_line(g: Game) -> void:
	var sp := g.page_spell()
	var t := "[color=#c8b898]Page %d / %d[/color]   " % [g.page + 1, g.pages.size() + 1]
	if sp.is_empty():
		t += "[color=#e8d8b0][b]Spell Creator[/b][/color]"
	else:
		var m := String(sp.get("meaning", ""))
		t += "[color=%s][b]%s[/b][/color]%s" % [sp.colors[0], sp.name, ("  [color=#b8a890][i]%s[/i][/color]" % m) if m != "" else ""]
		if g.listen_mode == "hands_free" and g.voice.available():
			if g.voice.hearing():
				t += "   [color=#8ff0ff]● hearing[/color]"
			elif g.voice.listening:
				t += "   [color=#7fa8a0]○ listening[/color]"
	page_label.text = t
	page_label.modulate.a = clampf(1.0 - g.player.read_k * 1.5, 0.0, 1.0)   # the raised book shows the page itself


func set_status(bb: String) -> void:
	status_label.text = bb


func ptt(kind: String, bb: String) -> void:
	var col: String = {live = "#8ff0ff", weaving = "#e0b0ff", ok = "#a8ffb0", bad = "#ff9a8a"}.get(kind, "#ffffff")
	var icon: String = {live = "● ", weaving = "✧ ", ok = "", bad = "✕ "}.get(kind, "")
	ptt_label.text = GameSettings.keys_bb("[color=%s]%s[/color]%s" % [col, icon, bb])   # SETTINGS hook: the player's keys
	_idle_t = -1.0
	if kind == "bad":
		_idle_t = 3.0


func ptt_idle() -> void:
	var g := Game.I
	if g and g.page > 0:
		ptt_label.text = "[color=#c8b898]%s · [b]V[/b] forges a new spell[/color]" % (
			"Say a spell's name to cast it" if g.listen_mode == "hands_free" else "Hold [b]V[/b] and say a spell's name")
	else:
		ptt_label.text = "[color=#c8b898]Hold [b]V[/b] and speak a spell[/color]"
	ptt_label.text = GameSettings.keys_bb(ptt_label.text)   # SETTINGS hook


func ptt_idle_later(t: float) -> void:
	_idle_t = t


func prompt(bb: String) -> void:
	prompt_label.text = GameSettings.keys_bb(bb)   # SETTINGS hook


func feed(bb: String) -> void:
	BugReport.remember(bb)   # SETTINGS hook: the bug report keeps the last feed lines
	var r := _rich(19)
	r.text = bb
	r.set_meta("t", 8.0)
	feed_box.add_child(r)
	while feed_box.get_child_count() > 6:
		var c := feed_box.get_child(0)
		feed_box.remove_child(c)
		c.queue_free()


func toast(bb: String) -> void:
	toast_label.text = bb
	_toast_t = 4.0
	_place_toast()


## The toast sits at the top centre; on a narrow screen it would cover the message lines at the top
## left, so then it goes down below them.
func _place_toast() -> void:
	var y := 60.0
	var tr := toast_label.get_global_rect()
	var fr := feed_box.get_global_rect()
	var used := 0.0
	for c in feed_box.get_children():
		if c is Control and (c as Control).modulate.a > 0.02:
			used = maxf(used, (c as Control).get_global_rect().end.y)
	if used > 0.0 and tr.position.x < fr.end.x + 12.0:
		y = maxf(y, used + 10.0)
	toast_label.position.y = y


func weaving(c: Color) -> void:
	_weave = c


func hurt_flash() -> void:
	_hurt_t = minf(1.0, _hurt_t + 0.5)


func card(sp: Dictionary, source: String, ms: float, is_enchant: bool) -> void:
	card_text.text = _spell_bb(sp, is_enchant) + "\n[color=#a09070][font_size=15]%s%s[/font_size][/color]" % [
		"forged by Claude" if source == "claude" else ("from your spellbook" if source == "cache" else "fallback spell (Claude unavailable)"),
		(" in %.1f s" % (ms / 1000.0)) if ms > 0.0 else ""]
	_card_t = 9.0


func _spell_bb(sp: Dictionary, is_enchant: bool) -> String:
	var c0: String = sp.colors[0] if sp.has("colors") else "#ffffff"
	var s := "[font_size=26][color=%s]%s[/color][/font_size]\n" % [c0, sp.get("name", "?")]
	if sp.get("flavor", "") != "":
		s += "[i]%s[/i]\n" % sp.flavor
	if sp.has("incantation"):
		s += "[color=#a09070]\"%s\"[/color]\n" % sp.incantation
	s += "\n"
	if is_enchant:
		s += "Enchantment · bonus damage %d · swing mana %d\n" % [sp.get("bonusDamage", 0), sp.get("swingMana", 0)]
		if sp.get("passive") is Dictionary:
			s += "Passive: %s +%s\n" % [sp.passive.stat, str(sp.passive.amount)]
		s += _effects_bb("On swing", sp.get("onSwing", []))
		s += _effects_bb("On hit", sp.get("onHit", []))
	else:
		s += "%s · Mana %d · Cooldown %.1fs\n" % [String(sp.get("element", "arcane")).capitalize(), sp.get("manaCost", 0), float(sp.get("cooldown", 0))]
		s += _effects_bb("Effects", sp.get("effects", []))
	return s


func _effects_bb(title: String, list: Array) -> String:
	if list.is_empty():
		return ""
	var s := "[color=#d8b870]%s[/color]\n" % title
	for e in list:
		s += "  • %s\n" % _effect_line(e)
	return s


func _effect_line(e: Dictionary) -> String:
	var t: String = e.get("type", "?")
	var parts: Array = [t]
	for k in ["damage", "count", "radius", "duration", "amount", "length"]:
		if e.has(k) and float(e[k]) != 0.0:
			parts.append("%s %s" % [k, str(snappedf(float(e[k]), 0.1))])
	if e.get("status") is Dictionary and e.status.has("type"):
		parts.append(String(e.status.type))
	var subs := 0
	for k in ["onHit", "onExpire", "onImpact", "onTick", "then"]:
		if e.get(k) is Array:
			subs += e[k].size()
	if subs > 0:
		parts.append("+%d chained" % subs)
	return " · ".join(parts)


func damage_number(pos: Vector3, amount: float, color: Color, _actor, heal := false) -> void:
	if amount < 0.5:
		return
	var l := Label3D.new()
	l.text = ("+%d" if heal else "%d") % roundi(amount)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.fixed_size = true
	l.pixel_size = 0.0009
	l.font = title_font
	l.font_size = 48 if amount < 30.0 else 64
	l.outline_size = 12
	l.modulate = Color("6dff8a") if heal else color.lerp(Color.WHITE, 0.4)
	l.outline_modulate = Color(0, 0, 0, 1)
	Game.I.main.add_child(l)
	l.global_position = pos + Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3))
	_numbers.append({label = l, t = 0.0, vel = Vector3(randf_range(-0.5, 0.5), 2.2, randf_range(-0.5, 0.5))})


func clear_numbers() -> void:
	for n in _numbers:
		n.label.queue_free()
	_numbers.clear()


# ---------------------------------------------------------------- maps
func _make_map_texture() -> void:
	var size := 260
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	for iz in size:
		for ix in size:
			var x := -TD.MAP_HALF + (ix + 0.5) * (TD.MAP_HALF * 2.0 / size)
			var z := -TD.MAP_HALF + (iz + 0.5) * (TD.MAP_HALF * 2.0 / size)
			var h := TD.height_at(x, z)
			var c: Color
			if h < TD.WATER_Y:
				c = Color(0.22, 0.36, 0.45).lerp(Color(0.12, 0.22, 0.32), clampf((TD.WATER_Y - h) / 4.0, 0.0, 1.0))
			else:
				c = Color(0.42, 0.48, 0.27).lerp(Color(0.6, 0.58, 0.45), clampf(h / 30.0, 0.0, 1.0))
				if h > 40.0:
					c = c.lerp(Color(0.85, 0.85, 0.88), clampf((h - 40.0) / 10.0, 0.0, 1.0))
				var fm := TD.forest_mask(x, z)
				c = c.lerp(Color(0.2, 0.3, 0.15), clampf(fm, 0.0, 1.0) * 0.8)
				if TD.road_dist(x, z) < 2.0:
					c = Color(0.62, 0.53, 0.38)
				# hill shading
				var n := TD.normal_at(x, z)
				c = c.darkened(clampf(0.5 - n.dot(Vector3(-0.5, 0.7, -0.5).normalized()), 0.0, 0.4))
			img.set_pixel(ix, iz, c)
	for s in Game.I.structures.map_shapes:
		var col := Color(s.color) if s.color is String else (s.color as Color if s.color is Color else Color(0.55, 0.5, 0.45))
		if s.kind == "box":
			var b := Basis(Vector3.UP, float(s.yaw))
			for u in range(-int(s.hx * 2.0), int(s.hx * 2.0) + 1):
				for v in range(-int(s.hz * 2.0), int(s.hz * 2.0) + 1):
					var w: Vector3 = b * Vector3(u * 0.5, 0, v * 0.5)
					_map_px(img, s.x + w.x, s.z + w.z, col)
		else:
			var r: float = s.r
			for u in range(-int(r * 2.0), int(r * 2.0) + 1):
				for v in range(-int(r * 2.0), int(r * 2.0) + 1):
					if u * u + v * v <= r * r * 4.0:
						_map_px(img, s.x + u * 0.5, s.z + v * 0.5, col)
	map_tex = ImageTexture.create_from_image(img)


func _map_px(img: Image, x: float, z: float, c: Color) -> void:
	var ix := int((x + TD.MAP_HALF) / (TD.MAP_HALF * 2.0) * img.get_width())
	var iz := int((z + TD.MAP_HALF) / (TD.MAP_HALF * 2.0) * img.get_height())
	if ix >= 0 and iz >= 0 and ix < img.get_width() and iz < img.get_height():
		img.set_pixel(ix, iz, c)


func _world_to_map(p: Vector3, rect: Rect2, view_min: Vector2, view_size: float) -> Vector2:
	return rect.position + (Vector2(p.x, p.z) - view_min) / view_size * rect.size


func _draw_markers(c: Control, rect: Rect2, view_min: Vector2, view_size: float, big: bool) -> void:
	var g := Game.I
	_dungeon_markers(c, rect, view_min, view_size, big)
	CtfHud.draw_map(c, rect, view_min, view_size, big)   # CTF hook: flags and stands
	for pk in g.pickups:
		var q := _world_to_map(pk.global_position, rect, view_min, view_size)
		c.draw_circle(q, 4.0 if big else 3.0, Color(1.0, 0.85, 0.4))
	for a in g.actors:
		if a == g.player or not a.alive:
			continue
		var q := _world_to_map(a.global_position, rect, view_min, view_size)
		var col := Color(1.0, 0.85, 0.3) if a.dummy else (Color(1, 0.4, 0.9) if a.boss else Color(1.0, 0.25, 0.2))
		if a is RemotePlayer:
			col = Color(0.4, 0.8, 1.0) if a.team == g.player.team else Color(1.0, 0.5, 0.2)
		c.draw_circle(q, (6.0 if a.boss else 4.5) * (1.3 if big else 1.0), Color(0, 0, 0, 0.7))
		c.draw_circle(q, (4.5 if a.boss else 3.2) * (1.3 if big else 1.0), col)
	var pp := _world_to_map(g.player.global_position, rect, view_min, view_size)
	var f := Vector2(-sin(g.player.yaw), -cos(g.player.yaw))
	var s := 9.0 if big else 7.0
	var pts := PackedVector2Array([pp + f * s * 1.4, pp + f.rotated(2.5) * s, pp + f.rotated(-2.5) * s])
	c.draw_colored_polygon(pts, Color(1, 1, 1))
	c.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[0]]), Color(0, 0, 0), 1.5, true)


func _draw_minimap() -> void:
	var g := Game.I
	if g == null or map_tex == null:
		return
	if _dungeon_minimap():
		return
	var view := 120.0
	var pp := g.player.global_position
	var vmin := Vector2(pp.x, pp.z) - Vector2(view, view) / 2.0
	var full := TD.MAP_HALF * 2.0
	var src := Rect2((vmin + Vector2(TD.MAP_HALF, TD.MAP_HALF)) / full * map_tex.get_width(), Vector2(view, view) / full * map_tex.get_width())
	var rect := Rect2(Vector2.ZERO, minimap.size)
	minimap.draw_rect(rect, Color(0.1, 0.1, 0.1))
	minimap.draw_texture_rect_region(map_tex, rect, src)
	_draw_markers(minimap, rect, vmin, view, false)
	minimap.draw_rect(rect, GOLD.darkened(0.3), false, 3.0)
	minimap.draw_string(title_font, Vector2(rect.size.x / 2.0 - 5, 18), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, INK)


func _build_map() -> void:
	var m := _screen("map", false)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.55)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(bg)
	bigmap = Control.new()
	bigmap.set_anchors_preset(Control.PRESET_FULL_RECT)
	bigmap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bigmap.draw.connect(func():
		var vs := bigmap.size
		var side := minf(vs.x, vs.y) - 100.0
		var rect := Rect2((vs - Vector2(side, side)) / 2.0, Vector2(side, side))
		if _dungeon_bigmap(rect):
			return
		bigmap.draw_texture_rect(map_tex, rect, false)
		bigmap.draw_rect(rect, GOLD, false, 4.0)
		var full := TD.MAP_HALF * 2.0
		var vmin := Vector2(-TD.MAP_HALF, -TD.MAP_HALF)
		for lb in TD.LABELS:
			var q := _world_to_map(Vector3(lb.x, 0, lb.z), rect, vmin, full)
			var w := title_font.get_string_size(lb.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
			bigmap.draw_string_outline(title_font, q - Vector2(w / 2.0, 0), lb.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, 6, Color(0, 0, 0, 0.8))
			bigmap.draw_string(title_font, q - Vector2(w / 2.0, 0), lb.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, INK)
		_draw_markers(bigmap, rect, vmin, full, true)
		bigmap.draw_string(title_font, rect.position + Vector2(0, -14), "Greywatch Vale   (M to close)", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, GOLD))
	m.add_child(bigmap)


# ---------------------------------------------------------------- menus
func _center_panel(parent: Control, w: float) -> VBoxContainer:
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	parent.add_child(cc)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(w, 0)
	cc.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	p.add_child(v)
	return v


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.name = text.split(" ")[0]
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _build_menu() -> void:
	var m := _screen("menu")
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.material = _vignette_mat(Color(0, 0, 0, 0.75))
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(shade)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	v.position = Vector2(90, -260)
	v.custom_minimum_size = Vector2(560, 0)
	v.add_theme_constant_override("separation", 16)
	m.add_child(v)
	var t := _label("SPELL ARENA", 72, title_font)
	t.modulate = Color(1.0, 0.88, 0.6)
	v.add_child(t)
	var sub := _label("Greywatch Vale", 30, title_font)
	sub.modulate = GOLD
	v.add_child(sub)
	var d := _rich(20)
	d.custom_minimum_size = Vector2(560, 0)
	d.text = "Hold [b]V[/b] and speak any spell you can imagine. Claude forges it, and it is written into your spellbook.\nFind weapons in the vale and enchant them with your voice."
	v.add_child(d)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 10)
	v.add_child(gap)
	var b1 := _button(v, "Battle", func(): Game.I.start("battle"))
	b1.custom_minimum_size = Vector2(320, 54)
	b1.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_dungeon_menu_button(v)
	var prow := HBoxContainer.new()   # CTF hook: the practice row holds "Capture the flag vs a bot" too
	prow.add_theme_constant_override("separation", 10)
	v.add_child(prow)
	var b2 := _button(prow, "Practice Yard", func(): Game.I.start("practice"))
	b2.custom_minimum_size = Vector2(320, 54)
	b2.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var bc := _button(prow, "Capture the flag vs a bot", func(): Game.I.start("ctf"))
	bc.name = "CaptureTheFlag"
	bc.custom_minimum_size = Vector2(300, 54)
	var bt := _button(v, "Tutorial", func(): Game.I.start_tutorial())
	bt.custom_minimum_size = Vector2(320, 54)
	bt.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 12)
	v.add_child(trow)
	var tl := _label("Time", 22)
	tl.custom_minimum_size = Vector2(70, 0)
	trow.add_child(tl)
	menu_time = _time_picker()
	trow.add_child(menu_time)
	load("res://scripts/play_menu.gd").build(self, v)   # SHIP hook: host / join on the LAN, setup (was _build_mp_menu)
	var bs := _button(v, "Settings", func(): SettingsMenu.I.open())   # SETTINGS hook
	bs.custom_minimum_size = Vector2(320, 54)
	bs.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var b3 := _button(v, "Quit", func(): get_tree().quit())
	b3.custom_minimum_size = Vector2(320, 54)
	b3.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	status_label = _rich(17)
	status_label.custom_minimum_size = Vector2(620, 0)
	status_label.modulate = Color(1, 1, 1, 0.85)
	status_label.text = "Connecting to the spell server ..."
	v.add_child(status_label)


## Day, dusk, night or the day/night cycle (24 minutes per day). Shows Game.time_choice.
func _time_picker() -> OptionButton:
	var o := OptionButton.new()
	for k in Game.TIME_CHOICES:
		o.add_item({"day": "Day", "dusk": "Dusk", "night": "Night", "cycle": "Day and night cycle"}.get(k, k))
	o.custom_minimum_size = Vector2(240, 40)
	o.select(maxi(0, Game.TIME_CHOICES.find(Game.I.time_choice if Game.I else "day")))
	o.item_selected.connect(func(i): Game.I.set_time_choice(Game.TIME_CHOICES[i]))
	return o


## Host or join a network game. Others join with the host's address (LAN, or the internet
## when the host forwards UDP port 7777).
func _build_mp_menu(v: VBoxContainer) -> void:
	var title := _label("Play with friends", 26, title_font)
	title.modulate = GOLD
	v.add_child(title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	var name_edit := LineEdit.new()
	name_edit.placeholder_text = "Your wizard name"
	name_edit.text = "Wizard"
	name_edit.custom_minimum_size = Vector2(220, 44)
	row.add_child(name_edit)
	var addr := LineEdit.new()
	addr.placeholder_text = "Host address (for Join)"
	addr.text = "127.0.0.1"
	addr.custom_minimum_size = Vector2(220, 44)
	row.add_child(addr)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	v.add_child(row2)
	for m in [["Host co-op", "coop"], ["Host dungeons", "dungeon"], ["Host PvP", "pvp"], ["Host practice", "practice"]]:
		var mode: String = m[1]
		var b := _button(row2, m[0], func():
			var err: String = Game.I.mp.host(mode, name_edit.text)
			if err != "":
				set_status("[color=#ff9080]%s[/color]" % err))
		b.custom_minimum_size = Vector2(128, 46)
		b.visible = mode in MP.MODES
	var bj := _button(row2, "Join", func():
		var err: String = Game.I.mp.join(addr.text.strip_edges(), name_edit.text)
		if err != "":
			set_status("[color=#ff9080]%s[/color]" % err))
	bj.custom_minimum_size = Vector2(110, 46)


func _build_pause() -> void:
	var m := _screen("pause")
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.5)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_child(bg)
	var v := _center_panel(m, 420)
	# voice chat settings sit in a panel beside the menu (network games only)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	var menu_panel := v.get_parent() as PanelContainer
	var cc := menu_panel.get_parent()
	cc.remove_child(menu_panel)
	cc.add_child(row)
	row.add_child(menu_panel)
	voice_panel = PanelContainer.new()
	voice_panel.custom_minimum_size = Vector2(360, 0)
	voice_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(voice_panel)
	_build_voice_panel(voice_panel)
	var t := _label("Paused", 40, title_font)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	_button(v, "Resume", func(): Game.I.resume())
	pause_skip_btn = _button(v, "Skip tutorial", func():
		Game.I.stop_tutorial(false)
		Game.I.resume())
	_build_give_row(v)
	pause_lobby_btn = _button(v, "Back to lobby", func(): Game.I.mp.back_to_lobby())
	_button(v, "Quit to menu", func(): Game.I.to_menu())
	# SETTINGS hook: sensitivity, volume, text to speech and the spell page mode are in Settings now
	_button(v, "Settings", func(): SettingsMenu.I.open())
	_button(v, "Report a bug", func(): SettingsMenu.I.open_bug())


func _build_voice_panel(p: PanelContainer) -> void:
	var vc: VoiceChat = Game.I.mp.voice_chat
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)
	var t := _label("Voice chat", 30, title_font)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var note := _rich(15)
	note.custom_minimum_size = Vector2(330, 0)
	note.text = "[color=#c8b898]Voices come from the wizards: loud near, gone beyond about 40 m, muffled behind walls. Use headphones if you can.[/color]"
	v.add_child(note)
	voice_mode = OptionButton.new()
	for k in VOICE_MODES:
		voice_mode.add_item(k)
	voice_mode.item_selected.connect(func(i): _set_voice_mode(VoiceChat.MODES[i]))
	v.add_child(voice_mode)
	v.add_child(_label("Voice volume", 18))
	var vs := HSlider.new()
	vs.min_value = 0.0
	vs.max_value = 1.5
	vs.step = 0.05
	vs.value = vc.volume
	vs.value_changed.connect(func(x): Game.I.mp.voice_chat.set_volume(x))
	v.add_child(vs)
	var mute := CheckBox.new()
	mute.name = "MuteMic"
	mute.text = "Mute my microphone (K)"
	mute.toggled.connect(func(on): Game.I.mp.voice_chat.set_muted(on))
	v.add_child(mute)
	var hp := CheckBox.new()
	hp.text = "I use headphones (no echo guard)"
	hp.button_pressed = vc.headphones
	hp.toggled.connect(func(on): Game.I.mp.voice_chat.set_headphones(on))
	v.add_child(hp)
	var pl := _label("Players (tick to mute)", 18)
	pl.modulate = GOLD
	v.add_child(pl)
	voice_peers = VBoxContainer.new()
	voice_peers.add_theme_constant_override("separation", 4)
	v.add_child(voice_peers)


func _set_voice_mode(m: String) -> void:
	Game.I.mp.voice_chat.set_mode(m)
	if voice_mode:
		voice_mode.select(VoiceChat.MODES.find(m))
	if lobby_voice:
		lobby_voice.select(VoiceChat.MODES.find(m))


## The voice chat panel: current settings and one mute box per player.
func voice_refresh() -> void:
	var mp: MP = Game.I.mp
	var vc: VoiceChat = mp.voice_chat
	if voice_panel == null:
		return
	voice_panel.visible = mp.active
	voice_mode.select(VoiceChat.MODES.find(vc.mode))
	(voice_panel.find_child("MuteMic", true, false) as CheckBox).set_pressed_no_signal(vc.muted)
	for c in voice_peers.get_children():
		c.queue_free()
	var ids := mp.info.keys()
	ids.sort()
	for id in ids:
		if id == mp.my_id():
			continue
		var pid: int = id
		var cb := CheckBox.new()
		cb.text = String(mp.info[id].name)
		cb.button_pressed = vc.muted_peers.has(pid)
		cb.toggled.connect(func(on): Game.I.mp.voice_chat.mute_peer(pid, on))
		voice_peers.add_child(cb)
	if ids.size() <= 1:
		voice_peers.add_child(_label("Nobody else yet.", 16))


func _build_gameover() -> void:
	var m := _screen("gameover")
	var bg := ColorRect.new()
	bg.color = Color(0.15, 0, 0, 0.55)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_child(bg)
	var v := _center_panel(m, 480)
	var t := _label("You have fallen", 40, title_font)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.modulate = Color(1, 0.6, 0.5)
	v.add_child(t)
	go_text = _rich(20, true)
	v.add_child(go_text)
	_button(v, "Try again", func(): Game.I.retry())
	_button(v, "Main menu", func(): Game.I.to_menu())


func game_over(bb: String) -> void:
	go_text.text = bb
	show_screen("gameover")


func _build_typebox() -> void:
	type_panel = PanelContainer.new()
	type_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	type_panel.position = Vector2(-360, -260)
	type_panel.custom_minimum_size = Vector2(720, 0)
	type_panel.visible = false
	var v := VBoxContainer.new()
	type_panel.add_child(v)
	type_title = _label("", 17)
	type_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	type_title.custom_minimum_size = Vector2(700, 0)
	v.add_child(type_title)
	type_edit = LineEdit.new()
	type_edit.placeholder_text = "a storm of burning ravens that circle me"
	type_edit.max_length = 240
	type_edit.text_submitted.connect(func(t): Game.I.close_typebox(t))
	type_edit.gui_input.connect(func(ev):
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			type_edit.accept_event()
			Game.I.close_typebox(""))
	v.add_child(type_edit)
	root.add_child(type_panel)


## The spell line. spell_page: the book is open at a spell (typing a name casts it).
## fix: words speech-to-text heard a moment ago, put in the line to correct.
func typebox(on: bool, spell_page := false, fix := "") -> void:
	type_panel.visible = on
	if on:
		type_title.text = ("Type a spell's name (or its meaning) to cast it, or new words to forge a new spell. Enter: go. Esc: cancel." if spell_page
			else "Write a new spell: say what it does, then press Enter. (A spell's name casts it.) Esc: cancel.")
		if fix != "":
			type_title.text = "The words I heard are below. Correct them, then press Enter to forge the spell. Esc: cancel."
		type_edit.text = fix
		type_edit.caret_column = fix.length()
		if fix != "":
			type_edit.select_all()   # typing replaces them; an arrow key keeps them to correct
		type_edit.grab_focus.call_deferred()
	else:
		type_edit.release_focus()


# ---------------------------------------------------------------- spellbook screen
func _build_book() -> void:
	var m := _screen("book")
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.55)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_child(bg)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_child(cc)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(1100, 680)
	var parch := _box(Color(0.86, 0.79, 0.62), Color(0.4, 0.25, 0.1), 6, 6)
	parch.content_margin_left = 28
	parch.content_margin_right = 28
	parch.content_margin_top = 20
	parch.content_margin_bottom = 20
	p.add_theme_stylebox_override("panel", parch)
	cc.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	var t := Label.new()
	t.text = "Spellbook"
	t.add_theme_font_override("font", title_font)
	t.add_theme_font_size_override("font_size", 38)
	t.add_theme_color_override("font_color", Color(0.3, 0.15, 0.05))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(t)
	_button(top, "Spells", func():
		book_tab = "spells"
		_render_book())
	_button(top, "Enchantments", func():
		book_tab = "enchants"
		_render_book())
	_button(top, "Close", func(): Game.I.toggle_book())
	var h := HBoxContainer.new()
	h.size_flags_vertical = Control.SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", 20)
	v.add_child(h)
	book_list = ItemList.new()
	book_list.custom_minimum_size = Vector2(380, 0)
	book_list.add_theme_font_size_override("font_size", 20)
	book_list.add_theme_color_override("font_color", Color(0.95, 0.9, 0.8))
	book_list.item_selected.connect(_book_select)
	h.add_child(book_list)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(right)
	book_text = RichTextLabel.new()
	book_text.bbcode_enabled = true
	book_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	book_text.add_theme_color_override("default_color", Color(0.22, 0.13, 0.05))
	book_text.add_theme_font_size_override("normal_font_size", 20)
	book_text.add_theme_font_size_override("italics_font_size", 20)
	right.add_child(book_text)
	book_slot_btn = _button(right, "Put in the selected slot", func():
		var i := book_list.get_selected_items()
		if i.is_empty():
			return
		var g := Game.I
		if book_tab != "spells":
			g.apply_enchant(g.enchants[book_keys[i[0]]], "")
			return
		var sp: Dictionary = g.book[book_keys[i[0]]]
		g.slots[g.selected] = sp
		g.slot_used[g.selected] = Time.get_ticks_msec()
		toast("[b]%s[/b] is now in slot %d" % [sp.name, g.selected + 1]))
	_build_book_tools(right)


func _render_book() -> void:
	var g := Game.I
	book_list.clear()
	book_keys.clear()
	var src: Dictionary = g.book if book_tab == "spells" else g.enchants
	var keys := src.keys()
	keys.sort_custom(func(a, b): return float(src[a].get("createdAt", 0)) > float(src[b].get("createdAt", 0)))
	for k in keys:
		var sp: Dictionary = src[k]
		book_list.add_item(_list_name(sp, k))
		book_list.set_item_custom_fg_color(book_list.item_count - 1, Color(sp.colors[0]).lerp(Color.WHITE, 0.3) if sp.has("colors") else Color.WHITE)
		book_keys.append(k)
	book_slot_btn.text = "Put in the selected slot" if book_tab == "spells" else "Apply to my weapon (%d mana)" % Game.I.enchant_cost
	book_slot_btn.visible = not keys.is_empty()
	book_tools.visible = book_tab == "spells" and not keys.is_empty()
	book_import.visible = book_tab == "spells"
	book_code.visible = false
	book_msg.text = ""
	if keys.is_empty():
		book_text.text = "[i]No %s yet.[/i]\n\nHold [b]V[/b] in the game and speak. %s" % [
			"spells" if book_tab == "spells" else "enchantments",
			"Every new spell is written here." if book_tab == "spells" else "Say \"enchant my sword with ...\" while you hold a weapon."]
	else:
		book_list.select(0)
		_book_select(0)


func _book_select(i: int) -> void:
	var g := Game.I
	var src: Dictionary = g.book if book_tab == "spells" else g.enchants
	var sp: Dictionary = src[book_keys[i]]
	g.new_keys.erase(("spell:" if book_tab == "spells" else "enchant:") + book_keys[i])
	if book_tab == "spells":
		book_pin_btn.text = "Unpin" if sp.get("pinned", false) else "Pin"
		book_code.visible = false
	book_text.text = _spell_bb(sp, book_tab != "spells").replace("[color=#d8b870]", "[color=#7a4a10]").replace("[color=#a09070]", "[color=#6a5a40]")


# ---------------------------------------------------------------- network lobby, chat, scores
## After Host or Join: players, ping, ready, mode, chat. The host starts the match.
func _build_lobby() -> void:
	var m := _screen("lobby")
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.material = _vignette_mat(Color(0, 0, 0, 0.75))
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(shade)
	var v := _center_panel(m, 820)
	v.add_theme_constant_override("separation", 10)
	lobby_title = _label("Lobby", 34, title_font)
	lobby_title.modulate = Color(1.0, 0.88, 0.6)
	v.add_child(lobby_title)
	lobby_sub = _rich(18)
	lobby_sub.custom_minimum_size = Vector2(780, 0)
	v.add_child(lobby_sub)
	var head := _lobby_row(["Wizard", "Ping", "Team", "Ready"])
	head.modulate = GOLD
	v.add_child(head)
	lobby_rows = VBoxContainer.new()
	lobby_rows.add_theme_constant_override("separation", 4)
	v.add_child(lobby_rows)
	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 12)
	v.add_child(mrow)
	mrow.add_child(_label("Mode", 20))
	lobby_mode = OptionButton.new()
	for k in MP.MODES:
		lobby_mode.add_item(MP.mode_title(k))
	lobby_mode.custom_minimum_size = Vector2(240, 40)
	lobby_mode.item_selected.connect(func(i): Game.I.mp.set_mode(MP.MODES[i]))
	mrow.add_child(lobby_mode)
	mrow.add_child(_label("Time", 20))
	lobby_time = _time_picker()
	mrow.add_child(lobby_time)
	lobby_ready = CheckButton.new()
	lobby_ready.text = "I am ready"
	lobby_ready.toggled.connect(func(on): Game.I.mp.set_ready(on))
	mrow.add_child(lobby_ready)
	var vrow := HBoxContainer.new()
	vrow.add_theme_constant_override("separation", 12)
	v.add_child(vrow)
	vrow.add_child(_label("Voice", 20))
	lobby_voice = OptionButton.new()
	for k in VOICE_MODES:
		lobby_voice.add_item(k)
	lobby_voice.custom_minimum_size = Vector2(290, 40)
	lobby_voice.item_selected.connect(func(i): _set_voice_mode(VoiceChat.MODES[i]))
	vrow.add_child(lobby_voice)
	lobby_voice_line = _rich(17)
	lobby_voice_line.custom_minimum_size = Vector2(420, 0)
	lobby_voice_line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vrow.add_child(lobby_voice_line)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 10)
	v.add_child(btns)
	lobby_start = _button(btns, "Start", func(): Game.I.mp.start_match(false))
	lobby_force = _button(btns, "Force start", func(): Game.I.mp.start_match(true))
	_button(btns, "Leave", func(): Game.I.mp.quit_to_menu("You left the game."))
	var ct := _label("Chat (Enter to type)", 18)
	ct.modulate = GOLD
	v.add_child(ct)
	lobby_chat = RichTextLabel.new()
	lobby_chat.bbcode_enabled = true
	lobby_chat.scroll_following = true
	lobby_chat.custom_minimum_size = Vector2(780, 170)
	lobby_chat.add_theme_font_size_override("normal_font_size", 18)
	lobby_chat.add_theme_font_size_override("bold_font_size", 18)
	v.add_child(lobby_chat)
	lobby_edit = LineEdit.new()
	lobby_edit.placeholder_text = "Say something to the other wizards"
	lobby_edit.max_length = MP.CHAT_MAX
	lobby_edit.add_theme_font_size_override("font_size", 19)
	lobby_edit.text_submitted.connect(func(t):
		Game.I.mp.say(t)
		lobby_edit.text = "")
	v.add_child(lobby_edit)


func _lobby_row(cells: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var widths := [330, 90, 120, 110]
	for i in cells.size():
		var l := _label(str(cells[i]), 20)
		l.custom_minimum_size = Vector2(widths[mini(i, widths.size() - 1)], 0)
		l.clip_text = true
		row.add_child(l)
	return row


## Rebuild the player list and buttons (called when the roster changes).
func lobby_refresh() -> void:
	var mp: MP = Game.I.mp
	if lobby_rows == null or not mp.active:
		return
	lobby_title.text = "Lobby · %s" % MP.mode_title(mp.mode)
	if mp.is_host:
		lobby_sub.text = "You are the host. Choose the mode, then start when everyone is ready. Friends join with your address (UDP port %d)." % MP.PORT
	elif mp.phase == "game":
		lobby_sub.text = "A match is running."
	else:
		lobby_sub.text = "Waiting for the host to start. Tick [b]I am ready[/b] when you are."
	for c in lobby_rows.get_children():
		c.queue_free()
	var ids := mp.info.keys()
	ids.sort()
	for id in ids:
		var r: Dictionary = mp.info[id]
		var team := "-"
		if mp.mode == "pvp":
			team = "Solo %d" % (ids.find(id) + 1)
		elif mp.mode == "ctf":
			team = Ctf.NAMES[maxi(0, Ctf.TEAM_IDS.find(mp.team_for(id)))]   # CTF hook
		var ready := "host" if id == 1 else ("yes" if r.ready else "no")
		var row := _lobby_row([String(r.name) + ("  (you)" if id == mp.my_id() else ""), "%d ms" % mp.ping_ms(id) if id != 1 else "-", team, ready])
		if id != 1:
			(row.get_child(3) as Label).modulate = Color(0.6, 1.0, 0.6) if r.ready else Color(1.0, 0.7, 0.6)
		if mp.is_host and id != 1:
			var kid: int = id
			var kb := Button.new()
			kb.text = "Kick"
			kb.add_theme_font_size_override("font_size", 16)
			kb.pressed.connect(func(): Game.I.mp.kick(kid))
			row.add_child(kb)
		lobby_rows.add_child(row)
	lobby_mode.select(maxi(0, MP.MODES.find(mp.mode)))
	lobby_mode.disabled = not mp.is_host
	lobby_voice.select(VoiceChat.MODES.find(mp.voice_chat.mode))
	if screens.pause.visible:
		voice_refresh()
	lobby_time.select(maxi(0, Game.TIME_CHOICES.find(Game.I.time_choice)))
	lobby_time.disabled = not mp.is_host
	if menu_time:
		menu_time.select(maxi(0, Game.TIME_CHOICES.find(Game.I.time_choice)))
	lobby_ready.visible = not mp.is_host
	lobby_ready.set_pressed_no_signal(bool(mp.info.get(mp.my_id(), {}).get("ready", false)))
	lobby_start.visible = mp.is_host
	lobby_force.visible = mp.is_host
	lobby_start.disabled = not mp.all_ready() or mp.info.size() < 2
	lobby_start.text = "Start" if mp.all_ready() else "Start (waiting)"


func chat_refresh() -> void:
	if lobby_chat:
		var lines: Array = Game.I.mp.chat_log
		lobby_chat.text = "\n".join(lines.slice(maxi(0, lines.size() - 40)))


func lobby_focus_chat() -> void:
	if lobby_edit and not lobby_edit.has_focus():
		lobby_edit.grab_focus.call_deferred()


## In a match: T opens this line, Enter sends, Esc closes.
func _build_chatbox() -> void:
	chat_panel = PanelContainer.new()
	chat_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	chat_panel.position = Vector2(24, -214)
	chat_panel.custom_minimum_size = Vector2(520, 0)
	chat_panel.visible = false
	var v := VBoxContainer.new()
	chat_panel.add_child(v)
	var ct := _label("Chat (Enter sends, Esc closes). Start with / to cast or forge a spell: /a ball of fire", 16)
	ct.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ct.custom_minimum_size = Vector2(500, 0)
	v.add_child(ct)
	chat_edit = LineEdit.new()
	chat_edit.max_length = MP.CHAT_MAX
	chat_edit.add_theme_font_size_override("font_size", 19)
	chat_edit.text_submitted.connect(func(t): Game.I.close_chat(t))
	chat_edit.gui_input.connect(func(ev):
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			chat_edit.accept_event()
			Game.I.close_chat(""))
	v.add_child(chat_edit)
	root.add_child(chat_panel)


func chatbox(on: bool) -> void:
	if chat_panel == null:
		return
	chat_panel.visible = on
	if on:
		chat_edit.text = ""
		chat_edit.grab_focus.call_deferred()
	else:
		chat_edit.release_focus()


## Hold ` (the key under Esc) in a network game.
func _build_scoreboard() -> void:
	score_panel = PanelContainer.new()
	score_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	score_panel.position = Vector2(-300, 110)
	score_panel.custom_minimum_size = Vector2(600, 0)
	score_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_panel.visible = false
	score_text = _rich(20)
	score_text.custom_minimum_size = Vector2(576, 0)
	score_panel.add_child(score_text)
	screens.hud.add_child(score_panel)


func _score_bb() -> String:
	var mp: MP = Game.I.mp
	var s := "[font_size=26][color=#dcb361]%s[/color][/font_size]\n[table=4]" % MP.mode_title(mp.mode)
	for h in ["Wizard", "Kills", "Deaths", "Ping"]:
		s += "[cell][color=#a09070]%s[/color]   [/cell]" % h
	for r in mp.score_rows():
		var c := "#fff0c0" if r[4] else "#e8e0d0"
		s += "[cell][color=%s]%s[/color]   [/cell][cell]%d[/cell][cell]%d[/cell][cell]%d ms[/cell]" % [c, r[0], r[1], r[2], r[3]]
	return s + "[/table]"


# ---------------------------------------------------------------- dungeons
var dg_panel: VBoxContainer
var dg_obj: RichTextLabel
var dg_flasks: RichTextLabel
var dg_boss: VBoxContainer
var dg_boss_name: Label
var dg_boss_bar: ProgressBar
var dg_reward: PanelContainer
var dg_reward_text: RichTextLabel
var _dg_reward_t := 0.0
var _dg_info := {}


func _dungeon_menu_button(v: VBoxContainer) -> void:
	var b := _button(v, "Dungeons", func(): Game.I.start("dungeon"))
	b.custom_minimum_size = Vector2(320, 54)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.tooltip_text = "The vale without the war: explore the Crypt, the Spider Caves and the Sunken Ruins"


func _build_dungeon_ui() -> void:
	var h: Control = screens.hud
	dg_panel = VBoxContainer.new()
	dg_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	dg_panel.position = Vector2(-420, 330)
	dg_panel.custom_minimum_size = Vector2(400, 0)
	dg_panel.add_theme_constant_override("separation", 2)
	h.add_child(dg_panel)
	dg_obj = _rich(18)
	dg_obj.custom_minimum_size = Vector2(400, 0)
	dg_panel.add_child(dg_obj)
	dg_flasks = _rich(18)
	dg_flasks.custom_minimum_size = Vector2(400, 0)
	dg_panel.add_child(dg_flasks)
	dg_panel.visible = false
	# boss bar, top center under the toasts
	dg_boss = VBoxContainer.new()
	dg_boss.set_anchors_preset(Control.PRESET_CENTER_TOP)
	dg_boss.position = Vector2(-330, 104)
	dg_boss.custom_minimum_size = Vector2(660, 0)
	dg_boss.add_theme_constant_override("separation", 3)
	h.add_child(dg_boss)
	dg_boss_name = _label("", 24, title_font)
	dg_boss_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dg_boss_name.modulate = Color(1.0, 0.82, 0.6)
	dg_boss.add_child(dg_boss_name)
	dg_boss_bar = _bar(Color(0.7, 0.12, 0.08))
	dg_boss_bar.custom_minimum_size = Vector2(660, 16)
	dg_boss.add_child(dg_boss_bar)
	dg_boss.visible = false
	# reward panel (stays a while; the game goes on behind it)
	dg_reward = PanelContainer.new()
	dg_reward.set_anchors_preset(Control.PRESET_CENTER)
	dg_reward.position = Vector2(-340, -250)
	dg_reward.custom_minimum_size = Vector2(680, 0)
	dg_reward_text = _rich(20, true)
	dg_reward_text.custom_minimum_size = Vector2(640, 0)
	dg_reward.add_child(dg_reward_text)
	dg_reward.visible = false
	h.add_child(dg_reward)
	for c in [dg_panel, dg_boss, dg_reward]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for k in c.find_children("*", "Control", true, false):
			k.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := Timer.new()
	t.wait_time = 0.1
	t.autostart = true
	t.timeout.connect(func():
		_dg_reward_t -= 0.1
		dg_reward.modulate.a = clampf(_dg_reward_t, 0.0, 1.0)
		dg_reward.visible = _dg_reward_t > 0.0)
	add_child(t)


## Called by dungeon.gd every frame: {} when the player is not in a dungeon.
func dungeon_hud(info: Dictionary) -> void:
	_dg_info = info
	var on := not info.is_empty()
	dg_panel.visible = on
	if not on:
		dg_boss.visible = false
		return
	dg_obj.text = "[right][color=#d8c8a8]%s[/color][/right]" % info.obj
	dg_flasks.text = "[right][color=#ff8070]♥[/color] %d  [color=#a09080][b]F[/b][/color]     [color=#80a0ff]◆[/color] %d  [color=#a09080][b]G[/b][/color][/right]" % [info.hp, info.mana]
	var b: float = info.boss
	dg_boss.visible = b >= 0.0
	if b >= 0.0:
		dg_boss_name.text = "%s%s" % [String(info.boss_name).capitalize(), ["", "", "  ·  enraged", "  ·  desperate"][clampi(int(info.phase), 0, 3)]]
		dg_boss_bar.max_value = 1.0
		dg_boss_bar.value = b


func _dungeon_line() -> String:
	if _dg_info.is_empty():
		return "Dungeons"
	return "%s\nLv %d · %s" % [_dg_info.name, _dg_info.level, _dg_info.rooms]


func dungeon_reward(bb: String) -> void:
	dg_reward_text.text = bb
	_dg_reward_t = 14.0
	dg_reward.visible = true


## Entrance markers on the vale maps (a ring and the dungeon's mark).
func _dungeon_markers(c: Control, rect: Rect2, view_min: Vector2, view_size: float, big: bool) -> void:
	var g := Game.I
	var es = g.structures.get("dungeon_entrances")
	if not (es is Dictionary) or g.dungeon == null or g.dungeon.inside:
		return
	for id in es:
		var e: Dictionary = es[id]
		var q := _world_to_map(e.pos, rect, view_min, view_size)
		if not rect.grow(8.0).has_point(q):
			continue
		var col: Color = Dungeon.DEFS[id].color if Dungeon.DEFS.has(id) else Color.WHITE
		var r := 7.0 if big else 5.0
		c.draw_circle(q, r + 2.5, Color(0, 0, 0, 0.75))
		c.draw_arc(q, r, 0.0, TAU, 20, col, 2.0, true)
		# a little doorway glyph
		c.draw_rect(Rect2(q + Vector2(-r * 0.35, -r * 0.2), Vector2(r * 0.7, r * 0.75)), col)
		c.draw_circle(q + Vector2(0, -r * 0.2), r * 0.35, col)
		if big:
			var nm: String = e.get("name", id)
			var w := title_font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x
			c.draw_string_outline(title_font, q + Vector2(-w / 2.0, -14), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, 5, Color(0, 0, 0, 0.85))
			c.draw_string(title_font, q + Vector2(-w / 2.0, -14), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, col)


## Inside a dungeon the maps show the rooms you have seen.
func _dungeon_draw(c: Control, rect: Rect2, center: Vector2, view: float, big: bool) -> void:
	var g := Game.I
	var md: Dictionary = g.dungeon.map_data()
	var vmin := center - Vector2(view, view) / 2.0
	c.draw_rect(rect, Color(0.05, 0.045, 0.05))
	var col_dim := Color(0.32, 0.29, 0.27)
	var col_seen := Color(0.55, 0.5, 0.44)
	var seen := {}
	for i in md.rooms.size():
		if md.rooms[i].seen:
			seen[i] = true
	for cs in md.cors:
		if not seen.has(cs[2]) and not seen.has(cs[3]):
			continue
		var a := _world_to_map(Vector3(cs[0].x, 0, cs[0].y), rect, vmin, view)
		var b := _world_to_map(Vector3(cs[1].x, 0, cs[1].y), rect, vmin, view)
		c.draw_line(a, b, col_dim, maxf(2.0, DungeonGen.DOOR_W / view * rect.size.x), true)
	for r in md.rooms:
		if not r.seen:
			continue
		var pts := PackedVector2Array()
		for p in r.poly:
			pts.append(_world_to_map(Vector3(p.x, 0, p.y), rect, vmin, view))
		var fill := col_seen
		if r.state == "active":
			fill = Color(0.6, 0.25, 0.2)
		elif r.kind == "boss":
			fill = fill.lerp(Color(0.6, 0.2, 0.15), 0.35)
		c.draw_colored_polygon(pts, fill)
		pts.append(pts[0])
		c.draw_polyline(pts, Color(0, 0, 0, 0.8), 1.5, true)
	_draw_markers(c, rect, vmin, view, big)
	c.draw_rect(rect, GOLD.darkened(0.3), false, 3.0)


func _dungeon_minimap() -> bool:
	var g := Game.I
	if g.dungeon == null or not g.dungeon.inside:
		return false
	var pp := g.player.global_position
	_dungeon_draw(minimap, Rect2(Vector2.ZERO, minimap.size), Vector2(pp.x, pp.z), 70.0, false)
	return true


func _dungeon_bigmap(rect: Rect2) -> bool:
	var g := Game.I
	if g.dungeon == null or not g.dungeon.inside:
		return false
	var md: Dictionary = g.dungeon.map_data()
	_dungeon_draw(bigmap, rect, Vector2(md.origin.x, md.origin.z), float(md.size) + 20.0, true)
	bigmap.draw_string(title_font, rect.position + Vector2(0, -14), "%s   (M to close)" % g.dungeon.def().name, HORIZONTAL_ALIGNMENT_LEFT, -1, 24, GOLD)
	return true


# ================================================================ UX: book tools, tutorial, spell trading
var book_tools: HBoxContainer
var book_pin_btn: Button
var book_code: LineEdit
var book_msg: RichTextLabel
var book_import: HBoxContainer
var book_import_edit: LineEdit
var book_confirm: ConfirmationDialog
var tut_panel: PanelContainer
var tut_title: Label
var tut_text: RichTextLabel
var trade_panel: PanelContainer
var trade_text: RichTextLabel
var give_row: HBoxContainer
var give_who: OptionButton
var give_page: OptionButton
var _tut_flash := 0.0


## Spells tab of the book: pin, share code, tear out (asks first), and add a spell from a code.
func _build_book_tools(right: VBoxContainer) -> void:
	book_tools = HBoxContainer.new()
	book_tools.add_theme_constant_override("separation", 10)
	right.add_child(book_tools)
	book_pin_btn = _button(book_tools, "Pin", func():
		var i := _selected_page()
		if i >= 0:
			var on := Game.I.toggle_pin(i)
			book_pin_btn.text = "Unpin" if on else "Pin"
			_book_note("[b]%s[/b] is %s." % [Game.I.pages[i].name, "pinned: it stays when the book is full" if on else "no longer pinned"])
			_render_list_names())
	book_pin_btn.tooltip_text = "A pinned page never leaves the book by itself (the book holds %d pages)." % SpellStore.MAX_SPELLS
	_button(book_tools, "Share code", func():
		var i := _selected_page()
		if i < 0:
			return
		var code := Game.I.export_code(i)
		book_code.text = code
		book_code.visible = true
		DisplayServer.clipboard_set(code)
		_book_note("The code of [b]%s[/b] is copied. Send it to a friend: they paste it below in their book." % Game.I.pages[i].name))
	var del := _button(book_tools, "Tear out page", func():
		var i := _selected_page()
		if i < 0:
			return
		book_confirm.dialog_text = "Tear \"%s\" out of your spellbook?\nThis cannot be undone." % Game.I.pages[i].name
		book_confirm.set_meta("page", i)
		book_confirm.popup_centered())
	del.add_theme_color_override("font_color", Color(1.0, 0.7, 0.6))
	book_code = LineEdit.new()
	book_code.editable = false
	book_code.selecting_enabled = true
	book_code.visible = false
	book_code.add_theme_font_size_override("font_size", 14)
	book_code.add_theme_color_override("font_uneditable_color", Color(0.25, 0.14, 0.05))
	right.add_child(book_code)
	book_msg = _rich(17)
	book_msg.add_theme_color_override("default_color", Color(0.3, 0.17, 0.06))
	book_msg.add_theme_constant_override("outline_size", 0)
	book_msg.custom_minimum_size = Vector2(0, 26)
	right.add_child(book_msg)
	book_import = HBoxContainer.new()
	book_import.add_theme_constant_override("separation", 10)
	right.add_child(book_import)
	book_import_edit = LineEdit.new()
	book_import_edit.placeholder_text = "Paste a spell code from a friend (%s...)" % SpellStore.CODE_PREFIX
	book_import_edit.max_length = SpellStore.MAX_CODE
	book_import_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	book_import.add_child(book_import_edit)
	_button(book_import, "Add to my book", func():
		var err := Game.I.import_code(book_import_edit.text)
		if err != "":
			_book_note("[color=#902010]%s[/color]" % err)
			return
		book_import_edit.text = ""
		_render_book()
		_book_note("The spell is now the last page of your book."))
	book_confirm = ConfirmationDialog.new()
	book_confirm.title = "Tear out a page"
	book_confirm.ok_button_text = "Tear it out"
	book_confirm.cancel_button_text = "Keep it"
	book_confirm.confirmed.connect(func():
		if Game.I.delete_page(int(book_confirm.get_meta("page", -1))):
			_render_book())
	screens.book.add_child(book_confirm)


func _book_note(bb: String) -> void:
	book_msg.text = bb


## The selected entry of the spells list as a page index (0 = first spell), or -1.
func _selected_page() -> int:
	var sel := book_list.get_selected_items()
	if sel.is_empty() or book_tab != "spells" or sel[0] >= book_keys.size():
		return -1
	var g := Game.I
	var k: String = book_keys[sel[0]]
	return g.pages_index(g.book[k]) if g.book.has(k) else -1


func _render_list_names() -> void:
	var g := Game.I
	for i in book_list.item_count:
		if i < book_keys.size() and g.book.has(book_keys[i]):
			var sp: Dictionary = g.book[book_keys[i]]
			book_list.set_item_text(i, _list_name(sp, book_keys[i]))


func _list_name(sp: Dictionary, k: String) -> String:
	var is_new: bool = Game.I.new_keys.has(("spell:" if book_tab == "spells" else "enchant:") + k)
	return ("✦ " if is_new else "") + String(sp.get("name", k)) + ("   (pinned)" if sp.get("pinned", false) else "")


## Tutorial: one short instruction at a time, top center. Empty title hides it.
func tutorial_panel(title: String, body: String) -> void:
	body = GameSettings.keys_bb(body)   # SETTINGS hook: the player's keys or gamepad buttons
	if tut_panel == null:
		tut_panel = PanelContainer.new()
		tut_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
		tut_panel.position = Vector2(-380, 112)
		tut_panel.custom_minimum_size = Vector2(760, 0)
		tut_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var box := _box(Color(0.07, 0.055, 0.04, 0.86), GOLD, 2, 6)
		box.content_margin_left = 18
		box.content_margin_right = 18
		box.content_margin_top = 10
		box.content_margin_bottom = 12
		tut_panel.add_theme_stylebox_override("panel", box)
		var v := VBoxContainer.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_theme_constant_override("separation", 4)
		tut_panel.add_child(v)
		var head := HBoxContainer.new()
		head.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(head)
		tut_title = _label("", 18, title_font)
		tut_title.modulate = GOLD
		tut_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tut_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(tut_title)
		var skip := _label("Esc: menu, skip tutorial", 15)
		skip.modulate = Color(1, 1, 1, 0.55)
		skip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(skip)
		tut_text = _rich(22)
		tut_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(tut_text)
		screens.hud.add_child(tut_panel)
	tut_panel.visible = title != ""
	if title != "" and tut_text.text != body:
		_tut_flash = 1.0
	tut_title.text = title
	tut_text.text = body


## First start: the menu offers the tutorial once.
func offer_tutorial() -> void:
	var d := ConfirmationDialog.new()
	d.title = "Welcome, wizard"
	d.dialog_text = "New to Spell Arena?\nA short tutorial (3 to 5 minutes) shows you how to make spells with your voice\n(or by typing), and how to cast them."
	d.ok_button_text = "Start the tutorial"
	d.cancel_button_text = "Not now"
	d.confirmed.connect(func():
		d.queue_free()
		Game.I.start_tutorial())
	d.canceled.connect(func(): d.queue_free())
	screens.menu.add_child(d)
	d.popup_centered()


## Network games: a spell page offered to me (or a torn page). Empty hides it.
func trade_offer(bb: String) -> void:
	if trade_panel == null:
		trade_panel = PanelContainer.new()
		trade_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
		trade_panel.position = Vector2(-300, 112)
		trade_panel.custom_minimum_size = Vector2(600, 0)
		trade_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var box := _box(Color(0.1, 0.07, 0.04, 0.9), Color(0.95, 0.8, 0.45), 2, 6)
		box.content_margin_left = 16
		box.content_margin_right = 16
		box.content_margin_top = 10
		box.content_margin_bottom = 10
		trade_panel.add_theme_stylebox_override("panel", box)
		trade_text = _rich(21, true)
		trade_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		trade_panel.add_child(trade_text)
		screens.hud.add_child(trade_panel)
	trade_panel.visible = bb != ""
	trade_text.text = GameSettings.keys_bb(bb)   # SETTINGS hook


## Pause menu (network games): offer a page from a list, for players who cannot aim at the other one.
func _build_give_row(v: VBoxContainer) -> void:
	give_row = HBoxContainer.new()
	give_row.add_theme_constant_override("separation", 8)
	v.add_child(give_row)
	give_page = OptionButton.new()
	give_page.custom_minimum_size = Vector2(150, 40)
	give_page.clip_text = true
	give_row.add_child(give_page)
	give_who = OptionButton.new()
	give_who.custom_minimum_size = Vector2(130, 40)
	give_who.clip_text = true
	give_row.add_child(give_who)
	var b := _button(give_row, "Give page", func():
		var g := Game.I
		if give_who.item_count == 0 or give_page.item_count == 0:
			return
		var pi := give_page.get_selected_id()
		if pi >= 0 and pi < g.pages.size():
			g.trade.offer(give_who.get_selected_id(), g.pages[pi])
			g.resume())
	b.custom_minimum_size = Vector2(110, 40)


func _fill_give_row() -> void:
	var g := Game.I
	var who: Dictionary = g.trade.players() if g.mp.active and g.mp.phase == "game" else {}
	give_row.visible = not who.is_empty() and not g.pages.is_empty()
	if not give_row.visible:
		return
	give_who.clear()
	for id in who:
		give_who.add_item(who[id], id)
	give_page.clear()
	for i in g.pages.size():
		give_page.add_item(String(g.pages[i].name), i)
	give_page.select(clampi(g.page - 1, 0, g.pages.size() - 1))


func _process_ux(dt: float) -> void:
	if tut_panel and tut_panel.visible and _tut_flash > 0.0:
		_tut_flash = maxf(0.0, _tut_flash - dt * 1.5)
		tut_panel.modulate = Color(1, 1, 1, 1).lerp(Color(1.4, 1.25, 0.9, 1), _tut_flash)
