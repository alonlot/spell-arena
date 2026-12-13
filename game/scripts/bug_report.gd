class_name BugReport
extends RefCounted
## "Report a bug" (pause menu and Settings): writes a folder user://bug_reports/<date-time>/ with
##   godot.log     the engine log of this run (user://logs/godot.log)
##   settings.cfg  the settings file; only the game's own option sections are copied, the values of
##                 the others (name, ids, server address ...) are left out
##   info.txt      game version, Godot version, OS, GPU, screen, settings in use, game state
##   feed.txt      the last 200 lines of the HUD feed and the chat
##   note.txt      the player's own short text (when there is one)
## then opens the folder. Nothing is uploaded anywhere.

const MAX_LINES := 200
const MAX_NOTE := 2000
const MAX_LOG := 4 * 1024 * 1024
const LOG := "user://logs/godot.log"
## Sections of settings.cfg copied as they are (options only, nothing personal).
const SAFE_SECTIONS := ["graphics", "controls", "audio", "access", "keys", "voice", "tutorial"]

static var lines: Array = []
static var base_dir := "user://bug_reports"
static var _re: RegEx


## ui.gd feed(): every feed line is kept (plain text, the last MAX_LINES).
static func remember(bb: String) -> void:
	lines.append("%s  %s" % [Time.get_time_string_from_system(), plain(bb)])
	while lines.size() > MAX_LINES:
		lines.pop_front()


static func plain(bb: String) -> String:
	if _re == null:
		_re = RegEx.new()
		_re.compile("\\[/?[a-z_]+(=[^\\]]*)?\\]")
	return _re.sub(bb, "", true).replace("[lb]", "[").replace("[rb]", "]").replace("\n", " ")


## Writes a report. Returns {dir (user:// path), path (on disk), files, error}.
static func write(note: String, open := true) -> Dictionary:
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var dir := base_dir.path_join(stamp)
	var n := 2
	while DirAccess.dir_exists_absolute(dir):
		dir = base_dir.path_join("%s_%d" % [stamp, n])
		n += 1
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK:
		return {dir = dir, path = ProjectSettings.globalize_path(dir), files = [], error = "Cannot make the folder (%s)." % error_string(err)}
	var files: Array = []
	# the engine log
	var log_text := ""
	if FileAccess.file_exists(LOG):
		var f := FileAccess.open(LOG, FileAccess.READ)
		if f:
			var size := f.get_length()
			if size > MAX_LOG:
				f.seek(size - MAX_LOG)
			log_text = f.get_buffer(mini(size, MAX_LOG)).get_string_from_utf8()
	else:
		log_text = "(no log file: file logging is off, see the project setting debug/file_logging/enable_file_logging)\n"
	_put(dir, "godot.log", log_text, files)
	_put(dir, "settings.cfg", _settings_copy(), files)
	_put(dir, "info.txt", info(), files)
	var feed := "\n".join(PackedStringArray(lines.slice(maxi(0, lines.size() - MAX_LINES))))
	var g := Game.I
	if g and g.mp and not g.mp.chat_log.is_empty():
		feed += "\n\n--- chat ---\n" + "\n".join(PackedStringArray(g.mp.chat_log.map(func(l): return plain(String(l)))))
	_put(dir, "feed.txt", feed + "\n", files)
	var t := note.strip_edges().left(MAX_NOTE)
	if t != "":
		_put(dir, "note.txt", t + "\n", files)
	var abs_path := ProjectSettings.globalize_path(dir)
	print("bug report written: ", abs_path)
	if open and DisplayServer.get_name() != "headless":
		OS.shell_open(abs_path)
	return {dir = dir, path = abs_path, files = files, error = ""}


static func _put(dir: String, file: String, text: String, files: Array) -> void:
	var f := FileAccess.open(dir.path_join(file), FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
		files.append(file)


static func _settings_copy() -> String:
	var p := GameSettings.path()
	if p == "":
		p = GameSettings.DEFAULT_PATH if FileAccess.file_exists(GameSettings.DEFAULT_PATH) else ""
	var src := ConfigFile.new()
	if p == "" or src.load(p) != OK:
		return "; no settings file\n"
	var out := ConfigFile.new()
	for sec in src.get_sections():
		for k in src.get_section_keys(sec):
			out.set_value(sec, k, src.get_value(sec, k) if sec in SAFE_SECTIONS else "(not copied)")
	return "; copy of %s (other sections: values left out)\n%s" % [p.get_file(), out.encode_to_text()]


static func info() -> String:
	var L: PackedStringArray = []
	L.append("Spell Arena bug report, %s" % Time.get_datetime_string_from_system(false, true))
	var ver := str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	L.append("Game version: %s (network %s)" % [ver if ver != "" else "development build", MP.VERSION])
	L.append("Godot: %s" % Engine.get_version_info().get("string", "?"))
	L.append("OS: %s %s %s" % [OS.get_name(), OS.get_distribution_name(), OS.get_version()])
	L.append("CPU: %s (%d threads)" % [OS.get_processor_name(), OS.get_processor_count()])
	L.append("GPU: %s (%s), %s %s" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_vendor(),
		RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_api_version()])
	L.append("Display: %s, screen %s, window %s" % [DisplayServer.get_name(), str(DisplayServer.screen_get_size()), str(DisplayServer.window_get_size())])
	L.append("FPS: %d" % Engine.get_frames_per_second())
	var s := GameSettings.I
	if s:
		var parts: PackedStringArray = []
		for k in s.v:
			parts.append("%s=%s" % [k, str(s.v[k])])
		L.append("Settings: " + ", ".join(parts))
		L.append("Keys changed: %s" % ("yes" if s.bindings_changed() else "no"))
	var g := Game.I
	if g:
		L.append("Game: state %s, mode %s, network %s%s, %d spells in the book" % [g.state, g.mode,
			"on" if g.mp.active else "off", (" (host)" if g.mp.is_host else " (guest)") if g.mp.active else "", g.book.size()])
	return "\n".join(L) + "\n"
