class_name CtfHud
extends Control
## The capture-the-flag HUD (ctf.gd): the score and the clock at the top, where both flags are (home,
## carried by NAME, dropped with its return timer), big messages in the middle ("Ann took your
## flag!"), a marker over each flag (at the screen edge when it is out of view, with its distance), the
## flags on the minimap and the big map (draw_map, called by ui.gd), and the result panel offline.

var ctf: Ctf
var top: RichTextLabel
var title: RichTextLabel
var sub: RichTextLabel
var end_panel: PanelContainer
var end_title: Label
var end_text: RichTextLabel
var _msg_t := 0.0
var _msg_dur := 1.0


func setup(c: Ctf) -> void:
	ctf = c
	var ui: UI = Game.I.ui
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)   # (already in the tree: offsets too, or it stays 0 x 0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := PanelContainer.new()
	_place(bg, Control.PRESET_CENTER_TOP, Rect2(-300, 8, 600, 0))
	bg.custom_minimum_size = Vector2(600, 0)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_theme_stylebox_override("panel", ui._box(Color(0.05, 0.04, 0.03, 0.62), UI.GOLD.darkened(0.45), 1, 6))
	add_child(bg)
	top = ui._rich(20, true)
	top.custom_minimum_size = Vector2(580, 0)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(top)
	title = ui._rich(46, true)
	_place(title, Control.PRESET_CENTER, Rect2(-600, -230, 1200, 70))
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_override("normal_font", ui.title_font)
	title.add_theme_font_override("bold_font", ui.title_font)
	title.add_theme_constant_override("outline_size", 10)
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	add_child(title)
	sub = ui._rich(23, true)
	_place(sub, Control.PRESET_CENTER, Rect2(-500, -162, 1000, 40))
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub.add_theme_constant_override("outline_size", 7)
	sub.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	add_child(sub)
	_build_end(ui)


## Anchors the control at `preset` and lays it out at r, measured from that anchor (setting
## `position` after the anchors would measure from the top-left corner of the screen instead).
static func _place(c: Control, preset: Control.LayoutPreset, r: Rect2) -> void:
	c.set_anchors_preset(preset)
	c.offset_left = r.position.x
	c.offset_top = r.position.y
	c.offset_right = r.position.x + r.size.x
	c.offset_bottom = r.position.y + r.size.y
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH


func _build_end(ui: UI) -> void:
	end_panel = PanelContainer.new()
	_place(end_panel, Control.PRESET_CENTER, Rect2(-240, -120, 480, 0))
	end_panel.custom_minimum_size = Vector2(480, 0)
	end_panel.visible = false
	add_child(end_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	end_panel.add_child(v)
	end_title = ui._label("", 40, ui.title_font)
	end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(end_title)
	end_text = ui._rich(22, true)
	v.add_child(end_text)
	ui._button(v, "Play again", func():
		hide_end()
		Game.I.start("ctf"))
	ui._button(v, "Main menu", func():
		hide_end()
		Game.I.to_menu())


## A big message for dur seconds (title may be empty: only the line under it).
func big(t: String, s: String, dur := 2.5) -> void:
	title.text = t
	sub.text = s
	_msg_dur = maxf(dur, 0.5)
	_msg_t = _msg_dur


func show_end(won: bool, score_line: String) -> void:
	end_title.text = "Victory!" if won else "Defeat"
	end_title.modulate = Color(1.0, 0.85, 0.45) if won else Color(1.0, 0.6, 0.5)
	end_text.text = score_line + "\n[color=#c8b898]Capture the flag[/color]"
	end_panel.visible = true


func hide_end() -> void:
	if end_panel:
		end_panel.visible = false


func _mmss(t: float) -> String:
	var s := ceili(t)
	return "%d:%02d" % [s / 60, s % 60]


func flag_line(t: int) -> String:
	var f: CtfFlag = ctf.flags[t] if t < ctf.flags.size() else null
	if f == null:
		return ""
	var n := "[color=%s]%s flag[/color]" % [Ctf.BB[t], Ctf.NAMES[t]]
	match f.state:
		"home":
			return n + " home"
		"carried":
			return n + " carried by [b]%s[/b]" % ctf.name_of(f.carrier)
		_:
			return n + " dropped · home in %d s" % ceili(f.return_t)


func top_bb() -> String:
	var clock := "[color=#ffb060]SUDDEN DEATH[/color]" if ctf.sudden else _mmss(ctf.time_left)
	if ctf.winner >= 0:
		clock = "[color=%s]%s wins[/color]" % [Ctf.BB[ctf.winner], Ctf.NAMES[ctf.winner]]
	var mine := ctf.my_team()
	var you := ["", ""]
	if mine >= 0:
		you[mine] = " [font_size=15](you)[/font_size]"
	return "[font_size=30][color=%s]%s%s  %d[/color]   [color=#d8c8a0]%s[/color]   [color=%s]%d  %s%s[/color][/font_size]\n[font_size=18]%s     %s[/font_size]" % [
		Ctf.BB[0], Ctf.NAMES[0].to_upper(), you[0], ctf.score[0], clock, Ctf.BB[1], ctf.score[1], Ctf.NAMES[1].to_upper(), you[1],
		flag_line(0), flag_line(1)]


func _process(dt: float) -> void:
	if not visible or ctf == null or not ctf.on:
		return
	top.text = top_bb()
	_msg_t -= dt
	var a := clampf(_msg_t / minf(0.6, _msg_dur * 0.3), 0.0, 1.0)
	title.modulate.a = a
	sub.modulate.a = a
	queue_redraw()


## Markers over the flags (screen edge when out of view).
func _draw() -> void:
	if ctf == null or not ctf.on:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var vs := get_viewport_rect().size
	var me := Game.I.player
	for f: CtfFlag in ctf.flags:
		if not is_instance_valid(f) or (f.state == "carried" and f.carrier == me):
			continue
		var wp := f.global_position + Vector3(0, CtfFlag.POLE_H + 0.9, 0)
		var behind := cam.is_position_behind(wp)
		var sp := cam.unproject_position(wp)
		var edge := 46.0
		var inside := not behind and sp.x > edge and sp.y > edge and sp.x < vs.x - edge and sp.y < vs.y - edge
		if not inside:
			var c := vs * 0.5
			var d := sp - c
			if behind:
				d = -d
			if d.length() < 1.0:
				d = Vector2(0, 1)
			var k := minf((vs.x * 0.5 - edge) / maxf(absf(d.x), 0.001), (vs.y * 0.5 - edge) / maxf(absf(d.y), 0.001))
			sp = c + d * k
		var col: Color = Ctf.COLORS[f.team]
		var dist := cam.global_position.distance_to(f.global_position)
		_flag_icon(sp, col, 1.0 if inside else 0.85, f.state)
		var txt := "%d m" % int(dist)
		if f.state == "dropped":
			txt += " · %d" % ceili(f.return_t)
		var font := get_theme_default_font()
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		draw_string_outline(font, sp + Vector2(-w / 2.0, 30), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 5, Color(0, 0, 0, 0.8))
		draw_string(font, sp + Vector2(-w / 2.0, 30), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col.lerp(Color.WHITE, 0.5))


## A small flag on a pole (s = scale).
func _flag_icon(p: Vector2, col: Color, s: float, st: String) -> void:
	var c := self
	var base := p + Vector2(-6, 12) * s
	c.draw_line(base, base + Vector2(0, -26) * s, Color(0, 0, 0, 0.8), 4.0 * s)
	c.draw_line(base, base + Vector2(0, -26) * s, Color(0.95, 0.85, 0.6), 2.0 * s)
	var pts := PackedVector2Array([base + Vector2(1, -26) * s, base + Vector2(20, -20) * s, base + Vector2(1, -13) * s])
	c.draw_colored_polygon(pts, col)
	c.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[0]]), Color(0, 0, 0, 0.8), 1.5)
	if st == "carried":
		c.draw_arc(p, 17.0 * s, 0.0, TAU, 24, col.lerp(Color.WHITE, 0.4), 2.0)


## The flags and stands on the minimap or the big map (ui.gd's _draw_markers calls this).
static func draw_map(c: Control, rect: Rect2, view_min: Vector2, view_size: float, big_map: bool) -> void:
	var g := Game.I
	if g == null or g.ctf == null or not g.ctf.on:
		return
	var k := 1.3 if big_map else 1.0
	for t in 2:
		var s := Ctf.stand_pos(t)
		var q := rect.position + (Vector2(s.x, s.z) - view_min) / view_size * rect.size
		c.draw_arc(q, 6.0 * k, 0.0, TAU, 20, Ctf.COLORS[t], 2.0)
	for f: CtfFlag in g.ctf.flags:
		if not is_instance_valid(f):
			continue
		var p := f.global_position
		var q := rect.position + (Vector2(p.x, p.z) - view_min) / view_size * rect.size
		var col: Color = Ctf.COLORS[f.team]
		var base := q + Vector2(-3, 7) * k
		c.draw_line(base, base + Vector2(0, -16) * k, Color(0, 0, 0, 0.9), 3.0)
		var pts := PackedVector2Array([base + Vector2(1, -16) * k, base + Vector2(13, -12) * k, base + Vector2(1, -8) * k])
		c.draw_colored_polygon(pts, col)
		c.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[0]]), Color(0, 0, 0, 0.9), 1.2)
