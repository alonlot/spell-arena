class_name Net
extends Node
## Calls to the spell server (server.js): the spell forge, speech-to-text, the room list.
## Every call returns a Dictionary; on failure it holds "error" (a sentence for the player) and,
## when the server could not be reached at all, "unreached" = true.
##
## Which server: user://settings.cfg [net] "server" = "online" | "local" | "custom" ("custom_url"),
## first-run screen (setup_screen.gd). Without a choice: an exported game uses the online server of
## res://data/server.cfg, a run from the project folder uses the local one (npm start).
## The env SPELL_SERVER overrides everything (tests).
## When the server cannot be reached, a new spell comes from the offline forge (offline_forge.gd).

signal changed   ## the server address or code changed (the setup screen listens)

const OfflineForge := preload("res://scripts/offline_forge.gd")
const CFG := "res://data/server.cfg"
const SETTINGS := "user://settings.cfg"
const DEFAULT_LOCAL := "http://127.0.0.1:5173"

var base := DEFAULT_LOCAL
var choice := "local"          # online | local | custom | env
var online_url := ""
var local_url := DEFAULT_LOCAL
var custom_url := ""
var code := ""                 # the server's access code (if it has one)
var player_id := ""            # random, made once: the server keeps this player's spellbook by it
var last_error := ""           # the newest failure ("" after a good answer)
var reached := true            # the newest call reached the server


func _ready() -> void:
	configure()


## Reads data/server.cfg and the player's settings. Call again after the settings change.
func configure() -> void:
	var c := ConfigFile.new()
	if c.load(CFG) == OK:
		online_url = String(c.get_value("server", "online_url", "")).strip_edges().trim_suffix("/")
		local_url = String(c.get_value("server", "local_url", DEFAULT_LOCAL)).strip_edges().trim_suffix("/")
	var s := ConfigFile.new()
	s.load(SETTINGS)
	choice = String(s.get_value("net", "server", default_choice()))
	custom_url = String(s.get_value("net", "custom_url", ""))
	code = String(s.get_value("net", "code", ""))
	player_id = String(s.get_value("net", "player_id", ""))
	if player_id.length() < 16:
		player_id = _new_id()
		s.set_value("net", "player_id", player_id)
		s.save(SETTINGS)
	base = url_for(choice)
	var env := OS.get_environment("SPELL_SERVER")
	if env != "":
		base = env.trim_suffix("/")
		choice = "env"
	var ec := OS.get_environment("SPELL_SERVER_CODE")
	if ec != "":
		code = ec
	if SpellSounds.I:
		SpellSounds.I.base = base
	changed.emit()


## Exported games play online by default; a run from the project folder uses the local server.
func default_choice() -> String:
	return "online" if OS.has_feature("template") and online_url != "" else "local"


func url_for(c: String) -> String:
	match c:
		"online":
			return online_url if online_url != "" else local_url
		"custom":
			return clean_url(custom_url) if custom_url.strip_edges() != "" else local_url
	return local_url


## "example.com" -> "http://example.com:5173"; keeps a given scheme and port.
static func clean_url(u: String) -> String:
	var s := u.strip_edges().trim_suffix("/")
	if s == "":
		return ""
	if not s.begins_with("http://") and not s.begins_with("https://"):
		s = "http://" + s
		var host := s.substr(7)
		if not ":" in host.get_slice("/", 0):
			s += ":5173"
	return s


## The host name of the server address (players join rooms on the same host when a room has none).
func host_name() -> String:
	var s := base
	for p in ["https://", "http://"]:
		s = s.trim_prefix(p)
	s = s.get_slice("/", 0)
	if s.begins_with("["):
		return s.get_slice("]", 0).trim_prefix("[")
	return s.get_slice(":", 0)


## Saves the player's choice and uses it at once.
func save_choice(c: String, custom: String, access_code: String) -> void:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	s.set_value("net", "server", c)
	s.set_value("net", "custom_url", custom.strip_edges())
	s.set_value("net", "code", access_code.strip_edges())
	s.save(SETTINGS)
	configure()


static func _new_id() -> String:
	return Crypto.new().generate_random_bytes(12).hex_encode()


func _headers(extra: PackedStringArray) -> PackedStringArray:
	var h := PackedStringArray(extra)
	h.append("X-Player-Id: " + player_id)
	if code != "":
		h.append("X-Server-Code: " + code)
	return h


func _request(path: String, method: int, headers: PackedStringArray, body: PackedByteArray, timeout: float) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	var url := base + path
	var err := http.request_raw(url, _headers(headers), method, body)
	if err != OK:
		http.queue_free()
		return _fail("Cannot reach the spell server at %s (%s)." % [base, error_string(err)], true)
	var r: Array = await http.request_completed
	http.queue_free()
	var result: int = r[0]
	if result != HTTPRequest.RESULT_SUCCESS:
		match result:
			HTTPRequest.RESULT_TIMEOUT:
				return _fail("The spell server at %s did not answer in time." % base, true)
			HTTPRequest.RESULT_CANT_RESOLVE:
				return _fail("Cannot find the spell server %s (check the address and your internet)." % host_name(), true)
			HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
				return _fail("The secure connection to %s failed." % base, true)
			HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED, HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED:
				return _fail("Bad answer from the spell server.", false)
		return _fail("Cannot reach the spell server at %s." % base, true)
	var code_http: int = r[1]
	var text: String = (r[3] as PackedByteArray).get_string_from_utf8()
	var data = JSON.parse_string(text)
	if not data is Dictionary:
		return _fail("Bad answer from the spell server (HTTP %d)." % code_http, false)
	if code_http == 401:
		return _fail("This server needs an access code. Enter it in Setup.", false, {"needs_code": true, "status": 401})
	if code_http >= 400:
		var msg := String(data.get("error", "HTTP %d" % code_http))
		return _fail(msg, false, {"status": code_http})
	reached = true
	last_error = ""
	return data


func _fail(msg: String, unreached: bool, extra := {}) -> Dictionary:
	reached = not unreached
	last_error = msg
	var d := {"error": msg}
	if unreached:
		d.unreached = true
	d.merge(extra)
	return d


## The menu line when the server cannot be reached at the start.
func offline_status() -> String:
	var how := "Start it in the repository folder with: [code]npm start[/code]" if choice in ["local", "env"] \
		else "Check your internet, or pick another server in [b]Setup[/b]."
	return "[color=#ff9080]%s[/color]\n%s\nYou can play: new spells come from the offline forge until the server answers." % [
		last_error if last_error != "" else "Cannot reach the spell server at %s." % base, how]


func get_json(path: String, timeout := 10.0) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_GET, PackedStringArray(), PackedByteArray(), timeout)


## A new spell or enchantment (POST /api/spell, /api/enchant) falls back to the offline forge when the
## server cannot be reached or refuses the code, so the game always gets a spell.
func post_json(path: String, body: Dictionary, timeout := 180.0) -> Dictionary:
	var res: Dictionary = await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/json"]),
		JSON.stringify(body).to_utf8_buffer(), timeout)
	if res.has("error") and (res.get("unreached", false) or res.get("needs_code", false)) and path in ["/api/spell", "/api/enchant"]:
		return OfflineForge.result(String(body.get("incantation", "")), "enchant" if path == "/api/enchant" else "spell", String(res.error))
	return res


## Raw 16 kHz mono 16-bit PCM.
func post_bytes(path: String, body: PackedByteArray, timeout := 90.0) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/octet-stream"]), body, timeout)
