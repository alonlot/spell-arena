class_name Subtitles
extends CanvasLayer
## Subtitles: what other wizards said for a spell, as text near the bottom of the screen with the
## speaker's name. The text is what their speech-to-text heard (the words sent with a forge or a cast
## by name, see mp.gd "SETTINGS: spoken spell words"). Proximity voice chat is not transcribed.
## On by default; Settings > Accessibility turns it off.

const MAX_LINES := 3
const MAX_CHARS := 160

static var I: Subtitles

var enabled := true
var box: VBoxContainer
var history: Array = []     # [speaker, text] of the lines shown (newest last, a few kept for tests)


func _init() -> void:
	I = self


func _ready() -> void:
	layer = 6   # above the HUD (ui.gd is 5), below menus
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	box = VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	box.position = Vector2(-480, -336)
	box.size = Vector2(960, 136)
	box.alignment = BoxContainer.ALIGNMENT_END
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	root.add_child(box)


## Plain text for a subtitle: no control characters, not too long.
static func clean(text: String) -> String:
	var out := ""
	for ch in text.strip_edges().left(MAX_CHARS):
		if ch.unicode_at(0) >= 32:
			out += ch
	return out.strip_edges()


## Shows "speaker: text" for a few seconds (longer for long lines).
func say(speaker: String, text: String) -> void:
	var t := clean(text)
	var who := clean(speaker).left(24)
	if t == "" or not enabled or box == null:
		return
	history.append([who, t])
	if history.size() > 20:
		history.pop_front()
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.62)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.autowrap_mode = TextServer.AUTOWRAP_OFF
	r.scroll_active = false
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_size_override("normal_font_size", 22)
	r.add_theme_font_size_override("bold_font_size", 22)
	r.add_theme_color_override("default_color", Color(1, 1, 1))
	r.text = "[color=#ffd27a][b]%s:[/b][/color] %s" % [who.replace("[", "[lb]"), t.replace("[", "[lb]")]
	if t.length() > 70:
		r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		r.custom_minimum_size = Vector2(900, 0)
	p.add_child(r)
	p.set_meta("t", clampf(3.5 + t.length() * 0.06, 3.5, 10.0))
	box.add_child(p)
	while box.get_child_count() > MAX_LINES:
		var c := box.get_child(0)
		box.remove_child(c)
		c.queue_free()


## The lines on screen now, as plain "speaker: text".
func lines() -> PackedStringArray:
	var out: PackedStringArray = []
	if box:
		for c in box.get_children():
			out.append((c.get_child(0) as RichTextLabel).get_parsed_text())
	return out


func clear() -> void:
	if box:
		for c in box.get_children():
			c.queue_free()


func _process(dt: float) -> void:
	if box == null:
		return
	for c in box.get_children():
		var t := float(c.get_meta("t")) - dt
		c.set_meta("t", t)
		c.modulate.a = clampf(t * 2.0, 0.0, 1.0)
		if t <= 0.0:
			c.queue_free()
