class_name GameSettings
extends Node
## The player's settings: graphics, controls (mouse, keys, gamepad), audio and accessibility.
##
## File: user://settings.cfg, shared with other scripts ([player], [net], [server], [voice], [tutorial] ...).
## This script reads and writes only its own sections ([graphics], [controls], [audio], [access], [keys])
## with a load-modify-save, so the other sections stay as they are. Every value read from the file is
## checked (type, range, list of choices): a broken or hand-edited file gives clamped values or defaults.
##
## Tests and screenshots never touch the player's file (same rule as the spellbook, SpellStore.path():
## off for --autotest, --shot, a tools/*.gd script ...). "--settings <path>" uses another file.
## A command-line --quality wins over the saved graphics: then they are not applied at start, so
## renders and tests look as before. The "high" preset is the game's look without settings.
##
## Graphics reuse the game's own switches: the world quality level (main.gd --quality, used by world.gd
## and foliage.gd at build time), the Environment flags, the sun's shadows, the root viewport's 3D
## scaling and anti-aliasing, the foliage visibility ranges and the spell light pool (spell_lights.gd).
## Made by game.gd (a child of Game); GameSettings.I is the live one.

const DEFAULT_PATH := "user://settings.cfg"
const MAX_FILE := 256 * 1024
const MAX_CODES := 4

static var I: GameSettings
static var path_override := ""
## -1 when the mouse look is inverted (game.gd multiplies the mouse's y by it).
static var mouse_y := 1.0

## "section/key": [kind, default, a, b]. kind: bool | float [min, max] | int [min, max] | enum [choices]
## | steps [allowed numbers] (the nearest one is taken).
const SPEC := {
	"graphics/preset": ["enum", "high", ["low", "medium", "high", "custom"]],
	"graphics/window": ["enum", "windowed", ["windowed", "fullscreen", "borderless"]],
	"graphics/vsync": ["bool", true],
	"graphics/max_fps": ["steps", 0, [0, 30, 60, 90, 120, 144, 165, 240]],
	"graphics/fps_counter": ["bool", false],
	"graphics/scale": ["float", 1.0, 0.5, 1.0],
	"graphics/upscaler": ["enum", "bilinear", ["bilinear", "fsr", "fsr2"]],
	"graphics/aa": ["enum", "taa", ["off", "fxaa", "taa", "msaa2", "msaa4"]],
	"graphics/shadows": ["int", 3, 0, 3],
	"graphics/ssao": ["bool", true],
	"graphics/ssil": ["bool", true],
	"graphics/ssr": ["bool", false],
	"graphics/glow": ["bool", true],
	"graphics/fog": ["bool", true],
	"graphics/foliage": ["int", 2, 0, 2],
	"graphics/view": ["steps", 1.0, [0.6, 0.8, 1.0, 1.3]],
	"graphics/lights": ["steps", 16, [4, 8, 16]],
	"controls/sens": ["float", 1.0, 0.1, 4.0],
	"controls/invert_y": ["bool", false],
	"controls/fov": ["float", 78.0, 60.0, 110.0],
	"controls/pad_look": ["float", 1.0, 0.2, 3.0],
	"controls/pad_dead_look": ["float", 0.2, 0.05, 0.6],
	"controls/pad_dead_move": ["float", 0.2, 0.05, 0.6],
	"controls/pad_invert_y": ["bool", false],
	"audio/master": ["float", 1.0, 0.0, 1.0],
	"audio/music": ["float", 0.8, 0.0, 1.0],
	"audio/tts": ["bool", true],
	"audio/narrator": ["float", 0.9, 0.0, 1.0],
	"access/subtitles": ["bool", true],
	"access/text_size": ["enum", "normal", ["small", "normal", "large"]],
}

## The keys a graphics preset sets. Changing one of them by hand makes the preset "custom".
const PRESET_KEYS := ["scale", "upscaler", "aa", "shadows", "ssao", "ssil", "ssr", "glow", "fog", "foliage", "view", "lights"]
const PRESETS := {
	"low": {"scale": 0.67, "upscaler": "fsr", "aa": "fxaa", "shadows": 1, "ssao": false, "ssil": false, "ssr": false,
		"glow": true, "fog": false, "foliage": 0, "view": 0.6, "lights": 4},
	"medium": {"scale": 0.85, "upscaler": "fsr", "aa": "taa", "shadows": 2, "ssao": true, "ssil": false, "ssr": false,
		"glow": true, "fog": false, "foliage": 1, "view": 0.8, "lights": 8},
	"high": {"scale": 1.0, "upscaler": "bilinear", "aa": "taa", "shadows": 3, "ssao": true, "ssil": true, "ssr": false,
		"glow": true, "fog": true, "foliage": 2, "view": 1.0, "lights": 16},
}
## Shadow levels 1..3 (0 = off). High is the project's own setting (8192 atlas, filter 3).
const SHADOWS := [{},
	{"atlas": 2048, "dir_q": 1, "pos_q": 0, "pos_atlas": 2048, "splits": 2, "dist": 50.0, "blend": false},
	{"atlas": 4096, "dir_q": 2, "pos_q": 1, "pos_atlas": 4096, "splits": 4, "dist": 90.0, "blend": false},
	{"atlas": 8192, "dir_q": 3, "pos_q": 2, "pos_atlas": 4096, "splits": 4, "dist": 160.0, "blend": true},
]
const TEXT_SCALE := {"small": 0.85, "normal": 1.0, "large": 1.25}

## The actions a player can rebind, in the order of the Controls tab.
const ACTIONS := [
	["fwd", "Move forward"], ["back", "Move back"], ["left", "Move left"], ["right", "Move right"],
	["jump", "Jump"], ["sprint", "Sprint"], ["attack", "Weapon attack (also left mouse)"],
	["cast", "Cast the open page (also right mouse)"], ["ptt", "Push to talk: speak a spell"],
	["book", "Spellbook"], ["page_prev", "Previous page"], ["page_next", "Next page"],
	["type", "Type a spell (spell line)"], ["chat", "Chat"], ["map", "Map"], ["take", "Take or use"],
	["offer", "Offer the open page"], ["answer_yes", "Accept an offer"], ["answer_no", "Refuse an offer"],
	["flask_hp", "Health flask"], ["flask_mana", "Mana flask"], ["scores", "Scores (hold)"],
	["pause", "Menu"],
	["voice_talk", "Voice chat: push to talk"], ["voice_mute", "Voice chat: mute my microphone"],
	["look_left", "Look left (stick)"], ["look_right", "Look right (stick)"],
	["look_up", "Look up (stick)"], ["look_down", "Look down (stick)"],
]
## Gamepad defaults (Xbox names): sticks move and look, triggers attack and cast, bumpers turn pages.
const PAD_DEFAULTS := {
	"fwd": ["axis:1:-"], "back": ["axis:1:+"], "left": ["axis:0:-"], "right": ["axis:0:+"],
	"look_left": ["axis:2:-"], "look_right": ["axis:2:+"], "look_up": ["axis:3:-"], "look_down": ["axis:3:+"],
	"jump": ["pad:0"], "ptt": ["pad:1"], "take": ["pad:2"], "book": ["pad:3"], "map": ["pad:4"],
	"pause": ["pad:6"], "sprint": ["pad:7"], "offer": ["pad:8"], "page_prev": ["pad:9"], "page_next": ["pad:10"],
	"flask_hp": ["pad:11"], "flask_mana": ["pad:12"], "answer_no": ["pad:13"], "answer_yes": ["pad:14"],
	"attack": ["axis:4:+"], "cast": ["axis:5:+"],
}
const MOVE_ACTIONS := ["fwd", "back", "left", "right"]
const LOOK_ACTIONS := ["look_left", "look_right", "look_up", "look_down"]
## Keys the game reads directly (not through an action): shown as conflicts too.
const FIXED_KEYS := {KEY_1: "Spell slot 1", KEY_2: "Spell slot 2", KEY_3: "Spell slot 3",
	KEY_4: "Spell slot 4", KEY_5: "Spell slot 5", KEY_6: "Spell slot 6"}
const PAD_BUTTONS := ["A", "B", "X", "Y", "Back", "Guide", "Start", "L3", "R3", "LB", "RB",
	"D-pad up", "D-pad down", "D-pad left", "D-pad right", "Misc", "Paddle 1", "Paddle 2", "Paddle 3", "Paddle 4", "Touchpad"]
const PAD_AXES := [["Left stick left", "Left stick right"], ["Left stick up", "Left stick down"],
	["Right stick left", "Right stick right"], ["Right stick up", "Right stick down"], ["LT", "LT"], ["RT", "RT"]]
const KEY_NAMES := {"QuoteLeft": "`", "BracketLeft": "[", "BracketRight": "]", "Apostrophe": "'", "Semicolon": ";",
	"Comma": ",", "Period": ".", "Slash": "/", "BackSlash": "\\", "Minus": "-", "Equal": "="}
## "[b]V[/b]"-style key names in the game's messages and the action each one stands for.
const HINT_TOKENS := {"V": "ptt", "E": "take", "Tab": "book", "M": "map", "Enter": "type", "Q": "cast",
	"T": "chat", "O": "offer", "Y": "answer_yes", "N": "answer_no", "F": "flask_hp", "G": "flask_mana", "Esc": "pause",
	"C": "voice_talk"}

signal changed(key: String)

var v := {}                     # "section/key" -> value (always valid)
var labels := {}                # action -> label (ACTIONS and register_action)
var default_codes := {}         # action -> Array of codes (keys and gamepad), as the game starts
var load_error := ""            # why the file could not be read ("" = fine)
var applied := {}               # what apply_graphics() last set (for tests and the bug report)
var game: Node
var subtitles: Subtitles
var pad: PadInput
var menu: SettingsMenu
var _fps_layer: CanvasLayer
var _fps_label: Label
var _fps_t := 0.0
var _hint_re := RegEx.new()
var _keys_dirty := false         # the key bindings differ from the defaults
var _view_applied := -1.0
var _vsync_applied := -1


func _init() -> void:
	I = self
	for k in SPEC:
		v[k] = SPEC[k][1]
	for a in ACTIONS:
		labels[a[0]] = a[1]
	_hint_re.compile("\\[b\\]([^\\[\\]]{1,10})\\[/b\\]")


## The file in use, or "" when the settings are not saved (tests and screenshots).
static func path() -> String:
	if path_override != "":
		return path_override
	var a := OS.get_cmdline_user_args()
	var i := a.find("--settings")
	if i >= 0 and i + 1 < a.size():
		return a[i + 1]
	return DEFAULT_PATH if SpellStore.path() == SpellStore.DEFAULT_PATH else ""


## main.gd: the world quality level to build with when there is no --quality (the saved foliage level).
static func startup_quality() -> int:
	var p := path()
	if p == "" or not FileAccess.file_exists(p):
		return 2
	var c := ConfigFile.new()
	if _too_big(p) or c.load(p) != OK:
		return 2
	return int(check("graphics/foliage", c.get_value("graphics", "foliage", 2)))


static func _too_big(p: String) -> bool:
	var f := FileAccess.open(p, FileAccess.READ)
	return f == null or f.get_length() > MAX_FILE


## A value from the file made safe: the right type, in range, one of the choices; else the default.
static func check(key: String, raw) -> Variant:
	var s: Array = SPEC[key]
	var def = s[1]
	var t := typeof(raw)
	var num := t == TYPE_INT or t == TYPE_FLOAT
	match String(s[0]):
		"bool":
			if t == TYPE_BOOL:
				return raw
			if t == TYPE_INT and (raw == 0 or raw == 1):
				return raw == 1
			return def
		"float":
			if not num or not is_finite(float(raw)):
				return def
			return clampf(float(raw), float(s[2]), float(s[3]))
		"int":
			if not num or not is_finite(float(raw)):
				return def
			return int(clampf(roundf(float(raw)), float(s[2]), float(s[3])))
		"enum":
			if t == TYPE_STRING or t == TYPE_STRING_NAME:
				var str_v := String(raw)
				if str_v in s[2]:
					return str_v
			return def
		"steps":
			if not num or not is_finite(float(raw)):
				return def
			var best = s[2][0]
			for x in s[2]:
				if absf(float(x) - float(raw)) < absf(float(best) - float(raw)):
					best = x
			return best
	return def


# ---------------------------------------------------------------- setup
## game.gd: makes the settings node (a child of the game) and applies the saved settings.
static func make(g: Node) -> GameSettings:
	var gs := GameSettings.new()
	gs.name = "Settings"
	g.add_child(gs)
	gs.setup(g)
	return gs


func setup(g: Node) -> void:
	game = g
	_ensure_actions()
	for a in labels.keys():
		if not InputMap.has_action(a):
			labels.erase(a)   # an action this build does not have (e.g. no voice chat)
	for a in labels:
		default_codes[a] = codes_of(a)
	load_file()
	subtitles = Subtitles.new()
	subtitles.name = "Subtitles"
	add_child(subtitles)
	pad = PadInput.new()
	pad.name = "PadInput"
	add_child(pad)
	_build_fps()
	menu = SettingsMenu.new()
	menu.name = "SettingsMenu"
	add_child(menu)   # last: its _input comes before the game's
	apply_controls()
	apply_audio()
	apply_access()
	if graphics_at_start():
		apply_graphics(true)
	refresh_hints()
	var u = g.get("ui")
	var battle: Node = u.screens.menu.find_child("Battle", true, false) if u else null
	if battle:
		PadInput.wrap_focus(battle.get_parent())   # main menu: down on Quit goes back to Battle


## The saved graphics are applied at start only in a normal game (no test, no --quality).
func graphics_at_start() -> bool:
	return path() != "" and not OS.get_cmdline_user_args().has("--quality")


## Actions the game does not make itself (gamepad attack and look), gamepad defaults, stick menu moves.
func _ensure_actions() -> void:
	for a in ["attack"] + LOOK_ACTIONS:
		if not InputMap.has_action(a):
			InputMap.add_action(a)
	for a in PAD_DEFAULTS:
		if not InputMap.has_action(a):
			continue
		var have := codes_of(a)
		for code in PAD_DEFAULTS[a]:
			if not code in have:
				InputMap.action_add_event(a, event_of(code))
	for pair in [["ui_up", "axis:1:-"], ["ui_down", "axis:1:+"], ["ui_left", "axis:0:-"], ["ui_right", "axis:0:+"],
			["ui_accept", "pad:0"], ["ui_cancel", "pad:1"]]:
		if InputMap.has_action(pair[0]) and not pair[1] in codes_of(pair[0]):
			InputMap.action_add_event(pair[0], event_of(pair[1]))


## Another script's action in the Controls tab (e.g. a voice chat key). Call before the menu opens.
func register_action(action: String, label: String) -> void:
	if not InputMap.has_action(action) or labels.has(action):
		return
	labels[action] = label
	default_codes[action] = codes_of(action)
	if menu:
		menu.rebuild_keys()


# ---------------------------------------------------------------- file
func load_file() -> void:
	load_error = ""
	var p := path()
	if p == "" or not FileAccess.file_exists(p):
		return
	if _too_big(p):
		load_error = "The settings file is too big. Defaults are used."
		return
	var c := ConfigFile.new()
	var err := c.load(p)
	if err != OK:
		load_error = "The settings file could not be read (%s). Defaults are used." % error_string(err)
		return
	for k in SPEC:
		var sk: PackedStringArray = k.split("/")
		if c.has_section_key(sk[0], sk[1]):
			v[k] = check(k, c.get_value(sk[0], sk[1]))
	mouse_y = -1.0 if v["controls/invert_y"] else 1.0
	if c.has_section("keys"):
		for a in c.get_section_keys("keys"):
			if not labels.has(a) or not InputMap.has_action(a):
				continue   # unknown actions are ignored
			var raw = c.get_value("keys", a)
			if not (raw is Array or raw is PackedStringArray):
				continue
			var codes: Array = []
			for x in raw:
				if (x is String or x is StringName) and event_of(String(x)) != null and not String(x) in codes:
					codes.append(String(x))
				if codes.size() >= MAX_CODES:
					break
			if codes.is_empty() and raw.size() > 0:
				continue   # nothing usable in the list: keep the action as it is
			if a == "pause" and _key_codes(codes).is_empty():
				codes = _key_codes(default_codes[a]) + _pad_codes(codes)   # the menu always has a key
			set_codes(a, codes)


func save() -> void:
	var p := path()
	if p == "":
		return
	var c := ConfigFile.new()
	if FileAccess.file_exists(p):
		if _too_big(p) or c.load(p) != OK:
			# keep the broken file next to the new one, then start a clean file
			DirAccess.copy_absolute(ProjectSettings.globalize_path(p), ProjectSettings.globalize_path(p + ".bad"))
			c = ConfigFile.new()
	for k in SPEC:
		var sk: PackedStringArray = k.split("/")
		c.set_value(sk[0], sk[1], v[k])
	if c.has_section("keys"):
		c.erase_section("keys")
	for a in labels:
		var now := codes_of(a)
		if now != default_codes.get(a, []):
			c.set_value("keys", a, PackedStringArray(now))
	var err := c.save(p)
	if err != OK:
		push_warning("settings: cannot save %s (%s)" % [p, error_string(err)])


# ---------------------------------------------------------------- values
func get_value(key: String) -> Variant:
	return v.get(key)


## Sets one value (checked), applies it and saves. A graphics value set by hand makes the preset custom.
func set_value(key: String, value) -> void:
	if not SPEC.has(key):
		return
	v[key] = check(key, value)
	var sk: PackedStringArray = key.split("/")
	if sk[0] == "graphics" and sk[1] in PRESET_KEYS:
		v["graphics/preset"] = _matching_preset()
	_apply_section(sk[0])
	save()
	changed.emit(key)


func set_preset(p: String) -> void:
	if not PRESETS.has(p):
		return
	for k in PRESET_KEYS:
		v["graphics/" + k] = PRESETS[p][k]
	v["graphics/preset"] = p
	apply_graphics()
	save()
	changed.emit("graphics/preset")


func _matching_preset() -> String:
	for p in PRESETS:
		var same := true
		for k in PRESET_KEYS:
			if PRESETS[p][k] != v["graphics/" + k]:
				same = false
				break
		if same:
			return p
	return "custom"


func reset_all() -> void:
	for k in SPEC:
		v[k] = SPEC[k][1]
	for a in default_codes:
		set_codes(a, default_codes[a])
	apply_graphics(true)
	apply_controls()
	apply_audio()
	apply_access()
	refresh_hints()
	save()
	changed.emit("")


func reset_keys() -> void:
	for a in default_codes:
		set_codes(a, default_codes[a])
	refresh_hints()
	save()
	changed.emit("keys")


func _apply_section(sec: String) -> void:
	match sec:
		"graphics":
			apply_graphics()
		"controls":
			apply_controls()
		"audio":
			apply_audio()
		"access":
			apply_access()


# ---------------------------------------------------------------- apply
func _world() -> Node:
	var m = game.get("main") if game else null
	return m.get("world") if m else null


## Applies the graphics values to the engine. window: also window mode, VSync and the frame cap.
func apply_graphics(window := true) -> void:
	var vp := get_tree().root
	var w := _world()
	var scale_v := float(v["graphics/scale"])
	var up := String(v["graphics/upscaler"])
	var aa := String(v["graphics/aa"])
	vp.scaling_3d_mode = {"fsr": Viewport.SCALING_3D_MODE_FSR, "fsr2": Viewport.SCALING_3D_MODE_FSR2}.get(up, Viewport.SCALING_3D_MODE_BILINEAR)
	vp.scaling_3d_scale = scale_v
	vp.msaa_3d = {"msaa2": Viewport.MSAA_2X, "msaa4": Viewport.MSAA_4X}.get(aa, Viewport.MSAA_DISABLED)
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if aa in ["fxaa", "taa"] else Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = aa == "taa" and up != "fsr2"   # FSR 2 makes its own temporal anti-aliasing
	# shadows
	var sh := int(v["graphics/shadows"])
	if sh > 0:
		var sc: Dictionary = SHADOWS[sh]
		RenderingServer.directional_shadow_atlas_set_size(int(sc.atlas), true)
		RenderingServer.directional_soft_shadow_filter_set_quality(int(sc.dir_q))
		RenderingServer.positional_soft_shadow_filter_set_quality(int(sc.pos_q))
		vp.positional_shadow_atlas_size = int(sc.pos_atlas)
	if w:
		w.set("shadows_on", sh > 0)
		var sun: DirectionalLight3D = w.get("sun")
		if sun:
			sun.shadow_enabled = sh > 0 and sun.light_energy > 0.02
			if sh > 0:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if int(SHADOWS[sh].splits) == 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
				sun.directional_shadow_max_distance = float(SHADOWS[sh].dist)
				sun.directional_shadow_blend_splits = bool(SHADOWS[sh].blend)
		w.set("quality", 2 if sh >= 3 else 1)   # lamp shadows at night
		var env: Environment = w.get("env")
		if env:
			env.ssao_enabled = bool(v["graphics/ssao"])
			env.ssil_enabled = bool(v["graphics/ssil"])
			env.ssr_enabled = bool(v["graphics/ssr"])
			env.glow_enabled = bool(v["graphics/glow"])
			env.volumetric_fog_enabled = bool(v["graphics/fog"])
			var fm = w.get("_fog_mats")
			if bool(v["graphics/fog"]) and fm is Array and fm.is_empty() and w.has_method("_build_mist"):
				w.call("_build_mist", 2)   # the mist volumes (built only at quality 2)
	_apply_foliage(int(v["graphics/foliage"]))
	_apply_view(float(v["graphics/view"]))
	var spells = game.get("spells") if game else null
	var lights = spells.get("lights") if spells else null
	if lights:
		lights.set("max_omni", int(v["graphics/lights"]))
		lights.set("_shadows_ok", sh >= 3)
	if window:
		Engine.max_fps = int(v["graphics/max_fps"])
		if DisplayServer.get_name() != "headless":
			var wm: int = {"fullscreen": DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN,
				"borderless": DisplayServer.WINDOW_MODE_FULLSCREEN}.get(v["graphics/window"], DisplayServer.WINDOW_MODE_WINDOWED)
			if DisplayServer.window_get_mode() != wm:
				DisplayServer.window_set_mode(wm)
			var vs := 1 if v["graphics/vsync"] else 0
			if vs != _vsync_applied:
				_vsync_applied = vs
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vs == 1 else DisplayServer.VSYNC_DISABLED)
	_fps_show(bool(v["graphics/fps_counter"]))
	applied = {shadow_atlas = int(SHADOWS[sh].get("atlas", 0)), shadow_filter = int(SHADOWS[sh].get("dir_q", -1)),
		foliage = int(v["graphics/foliage"]), view = float(v["graphics/view"]), lights = int(v["graphics/lights"])}


## Grass density follows the foliage level: the grass is made again (trees and rocks stay; their
## placement does not depend on the level, only their fade distance, which _apply_view scales).
func _apply_foliage(level: int) -> void:
	var fo = game.get("foliage") if game else null
	if fo == null or int(fo.get("quality")) == level:
		return
	for c in fo.get_children():
		if String(c.name).begins_with("grass_"):
			fo.remove_child(c)
			c.queue_free()
	fo.set("quality", level)
	if fo.has_method("_grass"):
		fo.call("_grass")
	_view_applied = -1.0   # the new grass needs its fade distance


## View distance: the fade distances of foliage and structures, the grass fade and the camera's far plane.
func _apply_view(k: float) -> void:
	var pl = game.get("player") if game else null
	if pl and pl.get("camera"):
		(pl.camera as Camera3D).far = 900.0 * maxf(k, 0.67)
	if is_equal_approx(k, _view_applied):
		return
	_view_applied = k
	for holder in [game.get("foliage"), game.get("structures")]:
		if holder == null:
			continue
		for n in (holder as Node).find_children("*", "GeometryInstance3D", true, false):
			var gi := n as GeometryInstance3D
			if not gi.has_meta("vis0"):
				if gi.visibility_range_end <= 0.0:
					continue
				gi.set_meta("vis0", Vector2(gi.visibility_range_end, gi.visibility_range_end_margin))
			var b: Vector2 = gi.get_meta("vis0")
			gi.visibility_range_end = b.x * k
			gi.visibility_range_end_margin = b.y * k
			if gi is MultiMeshInstance3D and String(gi.name).begins_with("grass_"):
				var mm := (gi as MultiMeshInstance3D).multimesh
				var mat := mm.mesh.surface_get_material(0) as ShaderMaterial if mm and mm.mesh else null
				if mat:
					if not mat.has_meta("fade0"):
						mat.set_meta("fade0", Vector2(float(mat.get_shader_parameter("fade_start")), float(mat.get_shader_parameter("fade_end"))))
					var f0: Vector2 = mat.get_meta("fade0")
					mat.set_shader_parameter("fade_start", f0.x * k)
					mat.set_shader_parameter("fade_end", f0.y * k)


func apply_controls() -> void:
	mouse_y = -1.0 if v["controls/invert_y"] else 1.0
	if game:
		game.set("sens", float(v["controls/sens"]))
		var pl = game.get("player")
		if pl:
			pl.set("base_fov", float(v["controls/fov"]))
	for a in MOVE_ACTIONS:
		if InputMap.has_action(a):
			InputMap.action_set_deadzone(a, float(v["controls/pad_dead_move"]))
	for a in LOOK_ACTIONS:
		if InputMap.has_action(a):
			InputMap.action_set_deadzone(a, float(v["controls/pad_dead_look"]))


func apply_audio() -> void:
	var mb := AudioServer.get_bus_index("Master")
	var mv := float(v["audio/master"])
	AudioServer.set_bus_volume_db(mb, linear_to_db(maxf(mv, 0.0001)))
	AudioServer.set_bus_mute(mb, mv <= 0.001)
	if game:
		var mu = game.get("music")
		if mu:
			mu.set_volume(float(v["audio/music"]))
		var au = game.get("audio")
		if au:
			au.set("tts", bool(v["audio/tts"]))
		var na = game.get("narrator")
		if na:
			na.set("volume", float(v["audio/narrator"]))


func apply_access() -> void:
	if subtitles:
		subtitles.enabled = bool(v["access/subtitles"])
	get_tree().root.content_scale_factor = float(TEXT_SCALE.get(v["access/text_size"], 1.0))


# ---------------------------------------------------------------- fps counter
func _build_fps() -> void:
	_fps_layer = CanvasLayer.new()
	_fps_layer.layer = 30
	_fps_layer.visible = false
	add_child(_fps_layer)
	_fps_label = Label.new()
	_fps_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_fps_label.position = Vector2(-90, 4)
	_fps_label.size = Vector2(180, 24)
	_fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.add_theme_font_size_override("font_size", 16)
	_fps_label.add_theme_constant_override("outline_size", 5)
	_fps_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_fps_layer.add_child(_fps_label)


func _fps_show(on: bool) -> void:
	if _fps_layer:
		_fps_layer.visible = on
		_fps_t = 0.0


func fps_text() -> String:
	return _fps_label.text if _fps_label else ""


func _process(dt: float) -> void:
	if _fps_layer == null or not _fps_layer.visible:
		return
	_fps_t -= dt
	if _fps_t <= 0.0:
		_fps_t = 0.25
		var f := Engine.get_frames_per_second()
		_fps_label.text = "%d FPS  ·  %.1f ms" % [f, 1000.0 / maxf(float(f), 1.0)]


# ---------------------------------------------------------------- key bindings
## "key:<physical keycode>", "pad:<button>" or "axis:<axis>:<+|->". null when the code is not valid.
static func event_of(code: String) -> InputEvent:
	var p := code.split(":")
	if p.size() < 2 or code.length() > 32 or not p[1].is_valid_int():
		return null
	var n := int(p[1])
	match p[0]:
		"key":
			if p.size() != 2 or n <= 0 or n > 0x7FFFFFFF or OS.get_keycode_string(n) == "":
				return null
			var k := InputEventKey.new()
			k.physical_keycode = n as Key
			return k
		"pad":
			if p.size() != 2 or n < 0 or n >= JOY_BUTTON_SDL_MAX:
				return null
			var b := InputEventJoypadButton.new()
			b.button_index = n as JoyButton
			b.device = -1
			return b
		"axis":
			if p.size() != 3 or n < 0 or n >= JOY_AXIS_SDL_MAX or not p[2] in ["+", "-"]:
				return null
			var m := InputEventJoypadMotion.new()
			m.axis = n as JoyAxis
			m.axis_value = 1.0 if p[2] == "+" else -1.0
			m.device = -1
			return m
	return null


static func code_of(ev: InputEvent) -> String:
	if ev is InputEventKey:
		var k := ev as InputEventKey
		var n: int = k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
		return "key:%d" % n if n != KEY_NONE else ""
	if ev is InputEventJoypadButton:
		return "pad:%d" % (ev as InputEventJoypadButton).button_index
	if ev is InputEventJoypadMotion:
		var m := ev as InputEventJoypadMotion
		return "axis:%d:%s" % [m.axis, "-" if m.axis_value < 0.0 else "+"]
	return ""


static func is_pad_code(code: String) -> bool:
	return code.begins_with("pad:") or code.begins_with("axis:")


static func _key_codes(codes: Array) -> Array:
	return codes.filter(func(c): return String(c).begins_with("key:"))


static func _pad_codes(codes: Array) -> Array:
	return codes.filter(func(c): return is_pad_code(String(c)))


## The codes of an action's keys and gamepad inputs, in InputMap order.
func codes_of(action: String) -> Array:
	var out: Array = []
	if not InputMap.has_action(action):
		return out
	for ev in InputMap.action_get_events(action):
		var c := code_of(ev)
		if c != "" and not c in out:
			out.append(c)
	return out


## Replaces an action's keys and gamepad inputs (other kinds of events stay).
func set_codes(action: String, codes: Array) -> void:
	if not InputMap.has_action(action):
		return
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey or ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
			InputMap.action_erase_event(action, ev)
	for c in codes:
		var ev := event_of(String(c))
		if ev:
			InputMap.action_add_event(action, ev)


## The Controls tab: slot 0 and 1 are the first and second key, slot 2 the gamepad input.
## code "" clears that slot. Returns false when it is not allowed (the menu key cannot be cleared).
func set_binding(action: String, slot: int, code: String) -> bool:
	if not labels.has(action) or not InputMap.has_action(action):
		return false
	if code != "" and event_of(code) == null:
		return false
	var cur := codes_of(action)
	var keys := _key_codes(cur)
	var pads := _pad_codes(cur)
	if slot <= 1:
		if code != "" and is_pad_code(code):
			return false
		while keys.size() <= slot:
			keys.append("")
		keys[slot] = code
		keys = keys.filter(func(c): return c != "")
		var uniq: Array = []
		for c in keys:
			if not c in uniq:
				uniq.append(c)
		keys = uniq
		if action == "pause" and keys.is_empty():
			return false
	else:
		if code != "" and not is_pad_code(code):
			return false
		if pads.is_empty():
			pads.append(code)
		else:
			pads[0] = code
		pads = pads.filter(func(c): return c != "")
	set_codes(action, keys + pads)
	refresh_hints()
	save()
	changed.emit("keys")
	return true


## action -> [names of the other actions (or fixed keys) that share one of its inputs].
func conflicts() -> Dictionary:
	var users := {}
	for a in labels:
		for c in codes_of(a):
			if not users.has(c):
				users[c] = []
			users[c].append(a)
	var out := {}
	for a in labels:
		var with: Array = []
		for c in codes_of(a):
			for b in users[c]:
				if b != a and not labels[b] in with:
					with.append(labels[b])
			if c.begins_with("key:") and FIXED_KEYS.has(int(c.substr(4))):
				with.append(FIXED_KEYS[int(c.substr(4))])
		if not with.is_empty():
			out[a] = with
	return out


static func code_label(code: String) -> String:
	var p := code.split(":")
	if p.size() < 2:
		return "-"
	var n := int(p[1])
	match p[0]:
		"key":
			var k := n
			if DisplayServer.get_name() != "headless":
				var lk := DisplayServer.keyboard_get_keycode_from_physical(n as Key)
				if lk != KEY_NONE:
					k = lk
			var s := OS.get_keycode_string(k)
			return KEY_NAMES.get(s, s)
		"pad":
			return PAD_BUTTONS[n] if n >= 0 and n < PAD_BUTTONS.size() else "Button %d" % n
		"axis":
			if n >= 0 and n < PAD_AXES.size():
				return PAD_AXES[n][0 if p.size() > 2 and p[2] == "-" else 1]
			return "Axis %d" % n
	return "-"


## The name of the first key (or gamepad input, with pad = true) of an action, for hints.
## A gamepad with no input for that action shows the key.
func key_label(action: String, use_pad := false) -> String:
	var codes := codes_of(action)
	var list := _pad_codes(codes) if use_pad else _key_codes(codes)
	if list.is_empty():
		list = _key_codes(codes)
	return code_label(String(list[0])) if not list.is_empty() else "-"


func bindings_changed() -> bool:
	for a in default_codes:
		if codes_of(a) != default_codes[a]:
			return true
	return false


## The game's messages name keys like "[b]V[/b]": they show the player's own keys, or the gamepad's
## buttons when the gamepad was used last. (ui.gd calls this for the push-to-talk line and prompts.)
static func keys_bb(bb: String) -> String:
	var s := I
	if s == null or not is_instance_valid(s):
		return bb
	var use_pad: bool = s.pad != null and s.pad.using_pad
	if not use_pad and not s._keys_dirty:
		return bb
	var out := ""
	var at := 0
	for m in s._hint_re.search_all(bb):
		var tok := m.get_string(1)
		if not HINT_TOKENS.has(tok):
			continue
		out += bb.substr(at, m.get_start() - at) + "[b]%s[/b]" % s.key_label(HINT_TOKENS[tok], use_pad)
		at = m.get_end()
	return out + bb.substr(at)


## The HUD's key list (bottom right), for keys or the gamepad.
func hint_text(use_pad: bool) -> String:
	var L := func(a: String) -> String: return key_label(a, use_pad)
	if use_pad:
		return "hold [b]%s[/b] speak a new spell · say a spell's name\n[b]%s / %s[/b] turn pages · [b]%s[/b] cast page\n[b]%s[/b] weapon · [b]%s[/b] take weapon · [b]%s[/b] jump\n[b]%s[/b] spellbook · [b]%s[/b] map · [b]%s[/b] menu\n[b]%s[/b] offer page · [b]%s[/b] sprint\n[i]\"enchant my sword with ...\"[/i] enchants a weapon" % [
			L.call("ptt"), L.call("page_prev"), L.call("page_next"), L.call("cast"), L.call("attack"), L.call("take"),
			L.call("jump"), L.call("book"), L.call("map"), L.call("pause"), L.call("offer"), L.call("sprint")]
	return "[b]%s[/b] hold, speak a new spell · [b]%s[/b] type\n[b]Wheel[/b] turn pages · say a spell's name\n[b]LMB[/b] weapon · [b]RMB / %s[/b] cast page · [b]1-6[/b] slots\n[b]%s[/b] take weapon · [b]%s[/b] spellbook · [b]%s[/b] map\n[b]%s[/b] chat · [b]%s[/b] offer page · hold [b]%s[/b] scores\n[b]%s[/b] talk · [b]%s[/b] mute mic (voice chat)\n[i]\"enchant my sword with ...\"[/i] enchants a weapon" % [
		L.call("ptt"), L.call("type"), L.call("cast"), L.call("take"), L.call("book"), L.call("map"),
		L.call("chat"), L.call("offer"), L.call("scores"), L.call("voice_talk"), L.call("voice_mute")]


## Shows the right key names on the HUD (after a rebind, or when the player switches to or from a gamepad).
func refresh_hints() -> void:
	_keys_dirty = bindings_changed()
	var u = game.get("ui") if game else null
	if u == null:
		return
	var hud = u.screens.get("hud") if u.get("screens") is Dictionary else null
	var h: RichTextLabel = hud.get_node_or_null("KeyHints") if hud else null
	if h:
		h.text = hint_text(pad != null and pad.using_pad)
	if game.get("state") == "playing" and int(game.get("weaving")) == 0 and not bool(game.get("ptt_held")):
		u.ptt_idle()
