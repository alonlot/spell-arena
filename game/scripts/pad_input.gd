class_name PadInput
extends Node
## Gamepad play. The gamepad's buttons and sticks are in the InputMap (GameSettings.PAD_DEFAULTS:
## left stick moves, right stick looks, LT weapon, RT cast, LB/RB pages, Y book, B push to talk,
## A jump, X take, Back map, Start menu), so game.gd's own action checks see them. This node adds:
## - the right stick look (its own speed and dead zone, see Settings > Controls),
## - the weapon attack while "attack" is held (the mouse has its own code in game.gd),
## - stick or trigger actions turned into one press and one release (an axis sends many events),
## - menus: B goes back, and a gamepad press with nothing focused focuses the first button,
## - which device was used last (the HUD shows key or gamepad hints).

const LOOK_SPEED := 2.8      # radians per second at full stick (about 160 degrees), look speed 1
const AXIS_ON := 0.5

static var I: PadInput

var using_pad := false
var _axis_on := {}            # action -> on (stick and trigger actions)


func _init() -> void:
	I = self


func _input(ev: InputEvent) -> void:
	var was := using_pad
	if ev is InputEventJoypadButton or (ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > AXIS_ON):
		using_pad = true
	elif ev is InputEventKey or ev is InputEventMouseButton or (ev is InputEventMouseMotion and (ev as InputEventMouseMotion).relative.length() > 6.0):
		using_pad = false
	if was != using_pad and GameSettings.I:
		GameSettings.I.refresh_hints()
	if SettingsMenu.is_open:
		return
	if ev is InputEventJoypadMotion:
		_axis_edges(ev as InputEventJoypadMotion)
	elif ev is InputEventJoypadButton and (ev as InputEventJoypadButton).pressed:
		_menu_button(ev)


## Stick and trigger actions (not movement and look, which are read as strengths): one press when the
## axis passes AXIS_ON, one release when it falls back. The raw axis event stops here.
func _axis_edges(ev: InputEventJoypadMotion) -> void:
	var s := GameSettings.I
	if s == null:
		return
	var used := false
	for a in s.labels:
		if a in GameSettings.MOVE_ACTIONS or a in GameSettings.LOOK_ACTIONS or not InputMap.has_action(a):
			continue
		for e in InputMap.action_get_events(a):
			if not (e is InputEventJoypadMotion) or (e as InputEventJoypadMotion).axis != ev.axis:
				continue
			if e.device != -1 and e.device != ev.device:
				continue
			used = true
			var sign_ok := signf((e as InputEventJoypadMotion).axis_value) == signf(ev.axis_value)
			var on := sign_ok and absf(ev.axis_value) >= AXIS_ON
			if on != bool(_axis_on.get(a, false)):
				_axis_on[a] = on
				var ae := InputEventAction.new()
				ae.action = a
				ae.pressed = on
				ae.strength = 1.0 if on else 0.0
				Input.parse_input_event(ae)
	if used:
		get_viewport().set_input_as_handled()


## Menus with a gamepad: B goes back (pause -> game, book or map -> game); the first press with
## nothing focused focuses the first button (and does nothing else).
func _menu_button(ev: InputEvent) -> void:
	var g := Game.I
	if g == null:
		return
	var in_menu := g.state != "playing" or g.book_open or g.map_open
	if not in_menu:
		return
	if ev.is_action_pressed("ui_cancel"):
		if g.state == "paused":
			g.resume()
		elif g.book_open:
			g.toggle_book()
		elif g.map_open:
			g.toggle_map()
		else:
			return
		get_viewport().set_input_as_handled()
		return
	if get_viewport().gui_get_focus_owner() == null and (ev.is_action_pressed("ui_accept") or ev.is_action_pressed("ui_up")
			or ev.is_action_pressed("ui_down") or ev.is_action_pressed("ui_left") or ev.is_action_pressed("ui_right")):
		if focus_first(g.ui.root):
			get_viewport().set_input_as_handled()


## Focuses the first visible, enabled button under a control. False when there is none.
static func focus_first(under: Node) -> bool:
	if under == null:
		return false
	for c in under.find_children("*", "BaseButton", true, false):
		var b := c as BaseButton
		if b.is_visible_in_tree() and not b.disabled and b.focus_mode != Control.FOCUS_NONE:
			wrap_focus(b.get_parent())
			b.grab_focus()
			return true
	return false


## A column of menu buttons: down on the last one goes to the first, up on the first to the last
## (the steps in between are Godot's own: the nearest control in that direction).
static func wrap_focus(box: Node) -> void:
	if not (box is VBoxContainer):
		return
	var list: Array = []
	for c in box.get_children():
		if c is BaseButton and (c as Control).visible and (c as Control).focus_mode != Control.FOCUS_NONE:
			list.append(c)
	if list.size() < 2:
		return
	var first: Control = list[0]
	var last: Control = list[-1]
	first.focus_neighbor_top = first.get_path_to(last)
	last.focus_neighbor_bottom = last.get_path_to(first)


func _physics_process(dt: float) -> void:
	var g := Game.I
	if g == null or g.player == null or g.state != "playing" or g.typing or g.book_open or SettingsMenu.is_open:
		return
	var s := GameSettings.I
	var v := Input.get_vector("look_left", "look_right", "look_up", "look_down")   # radial dead zone of the look actions
	if v != Vector2.ZERO and s:
		v *= v.length()   # finer aim near the middle of the stick
		var rate := LOOK_SPEED * float(s.v["controls/pad_look"]) * dt / 0.0022
		var inv := -1.0 if s.v["controls/pad_invert_y"] else 1.0
		g.player.look(v.x * rate, v.y * rate * inv, 1.0)
	if InputMap.has_action("attack") and Input.is_action_pressed("attack"):
		g.player.attack()
