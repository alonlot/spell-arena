extends Node
## LocalServer: starts and stops the spell server (server.js: the forge with `claude -p`, speech-to-text) on
## this computer, as a child process. The game hosts -> the server runs (mp.gd calls ensure().start());
## hosting stops or the game quits -> it stops (unless it also runs for solo play: Setup, "start with the
## game"). The server quits by itself if the game crashes (PARENT_PID).
##
## Where it is:
##   exported game: <game folder>/server/app/server.js with a portable Node in <game folder>/server/node/
##                  (tools/build_release.sh puts them there); data in the user folder
##   from the project (development): the repository's server.js and the system's `node`; data in data/
## A server that already answers (npm start) is used as it is. Env SPELL_SERVER = use that one, start none.

signal state_changed(state: String, msg: String)

const HEALTH_TIMEOUT := 25.0
const SETTINGS := "user://settings.cfg"

var state := "off"        # off | starting | running | external | failed
var message := ""
var pid := 0
var speech := ""          # the server's speech state: ready | loading | idle | off
var speech_progress := "" # "34 of 80 MB" while the speech model downloads
var claude := false       # the server found the claude command
var for_solo := false     # started for solo play (stays while the game runs)
var hold := false         # the setup screen is checking it: do not stop
var _host_t := 0.0


static func ensure(game: Node) -> Node:
	var n := game.get_node_or_null("LocalServer")
	if n == null:
		n = load("res://scripts/local_server.gd").new()
		n.name = "LocalServer"
		game.add_child(n)
	return n


func _ready() -> void:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	if bool(s.get_value("server", "autostart", false)) and DisplayServer.get_name() != "headless":
		for_solo = true
		start()


## Paths: {node, script, data (or ""), bundled}. node = "" when no Node is found.
static func locate() -> Dictionary:
	var exe_dir := OS.get_executable_path().get_base_dir()
	var win := OS.get_name() == "Windows"
	var bundled := exe_dir.path_join("server")
	if OS.get_name() == "macOS":
		bundled = exe_dir.path_join("../Resources/server").simplify_path()   # inside the .app
	var bnode := bundled.path_join("node/node.exe" if win else "node/bin/node")
	if FileAccess.file_exists(bundled.path_join("app/server.js")):
		# the game's own Node; without it (a build that ships none) a Node installed on the computer
		var node := bnode if FileAccess.file_exists(bnode) else _find_on_path("node.exe" if win else "node")
		if OS.get_name() == "macOS" and not _apple_silicon():
			node = _find_on_path("node")   # the Mac build ships an Apple-silicon Node only
		return {node = node, script = bundled.path_join("app/server.js"), bundled = true,
			data = ProjectSettings.globalize_path("user://server_data")}
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	if FileAccess.file_exists(repo.path_join("server.js")):
		return {node = _find_on_path("node.exe" if win else "node"), script = repo.path_join("server.js"), bundled = false, data = ""}
	return {node = "", script = "", bundled = false, data = ""}


## True on an Apple-silicon Mac, also when the game itself runs with Rosetta (x86_64 build).
static func _apple_silicon() -> bool:
	var out := []
	OS.execute("/usr/sbin/sysctl", ["-n", "hw.optional.arm64"], out)
	return not out.is_empty() and String(out[0]).strip_edges() == "1"


static func _find_on_path(exe: String) -> String:
	var sep := ";" if OS.get_name() == "Windows" else ":"
	var dirs := Array(OS.get_environment("PATH").split(sep))
	dirs.append_array(["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"])   # apps started from Finder get a short PATH
	for d in dirs:
		if d != "" and FileAccess.file_exists(d.path_join(exe)):
			return d.path_join(exe)
	return ""


func base() -> String:
	return Game.I.net.base


## Start the server if none answers yet. Safe to call again. Emits state_changed.
func start() -> void:
	if state in ["starting", "running", "external"]:
		return
	if OS.get_environment("SPELL_SERVER") != "":
		_state("external", "Using the spell server at %s (SPELL_SERVER)." % base())
		return
	_state("starting", "Starting the spell server ...")
	if await _health(2.0):
		_state("external", "A spell server is already running at %s." % base())
		_after_start()
		return
	var p := locate()
	if p.script == "":
		_state("failed", "The spell server is missing from this game folder (server/app/server.js). Download the full game again.")
		return
	if p.node == "":
		_state("failed", "Node.js was not found. Install Node.js 18 or newer (nodejs.org), then press Retry.")
		return
	var port := base().get_slice(":", 2).to_int()
	OS.set_environment("PORT", str(port if port > 0 else 5173))
	OS.set_environment("HOST", "127.0.0.1")
	OS.set_environment("PARENT_PID", str(OS.get_process_id()))
	OS.set_environment("LOG_FILE", ProjectSettings.globalize_path("user://spell_server.log"))
	OS.set_environment("MODEL_CACHE_DIR", ProjectSettings.globalize_path("user://speech_model"))
	if p.data != "":
		DirAccess.make_dir_recursive_absolute(p.data)
		OS.set_environment("DATA_DIR", p.data)
	pid = OS.create_process(p.node, [p.script])
	if pid <= 0:
		pid = 0
		_state("failed", "Could not start Node.js (%s)." % p.node)
		return
	print("spell server: started %s %s (pid %d)" % [p.node, p.script, pid])
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) / 1000.0 < HEALTH_TIMEOUT:
		if not OS.is_process_running(pid):
			pid = 0
			_state("failed", "The spell server stopped at once. %s" % _log_tail())
			return
		if await _health(1.5):
			_state("running", "The spell server runs on this computer.")
			_after_start()
			return
		await get_tree().create_timer(0.5).timeout
	_state("failed", "The spell server did not answer in %d s. %s" % [int(HEALTH_TIMEOUT), _log_tail()])


func _after_start() -> void:
	# the menu's spellbook and status line came before the server: read them again
	if Game.I and Game.I.state == "menu":
		Game.I.load_book()


## Stop the server this game started (a server started by someone else stays).
func stop() -> void:
	if pid > 0:
		OS.kill(pid)
		print("spell server: stopped (pid %d)" % pid)
	pid = 0
	if state != "off":
		_state("off", "The spell server is stopped.")


func running() -> bool:
	return state == "running" or state == "external"


func _state(st: String, msg: String) -> void:
	state = st
	message = msg
	if st == "failed":
		push_warning("spell server: " + msg)
	state_changed.emit(st, msg)


## GET /api/health within `timeout` s. Fills speech, speech_progress, claude.
func _health(timeout: float) -> bool:
	var r: Dictionary = await Game.I.net.get_json("/api/health", timeout)
	if not r.get("ok", false):
		return false
	speech = String(r.get("speech", ""))
	claude = bool(r.get("claude", false))
	var pr = r.get("speechProgress")
	speech_progress = ""
	if pr is Dictionary and float(pr.get("total", 0)) > 0:
		speech_progress = "%d of %d MB" % [int(float(pr.loaded) / 1e6), int(float(pr.total) / 1e6)]
	return true


## Refresh the speech and claude fields now. Returns false when the server does not answer.
func refresh() -> bool:
	return await _health(3.0)


func _log_tail() -> String:
	var f := FileAccess.open("user://spell_server.log", FileAccess.READ)
	if f == null:
		return ""
	var lines := f.get_as_text().strip_edges().split("\n")
	return "Log: " + " / ".join(lines.slice(maxi(0, lines.size() - 3)))


func _process(dt: float) -> void:
	if pid > 0 and state == "running" and not OS.is_process_running(pid):
		pid = 0
		_state("failed", "The spell server stopped. %s" % _log_tail())
	# started for hosting: stop when hosting stops (a moment later, so a quick re-host keeps it)
	var mp = Game.I.mp if Game.I else null
	if pid > 0 and not for_solo and not hold and mp != null:
		if mp.active and mp.is_host:
			_host_t = 0.0
		else:
			_host_t += dt
			if _host_t > 3.0:
				stop()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if pid > 0:
			OS.kill(pid)
			pid = 0
