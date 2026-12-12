class_name Net
extends Node
## Calls to the spell server (server.js: the forge with `claude -p`, speech-to-text). Every call returns a
## Dictionary; on failure it holds "error" (a sentence for the player) and, when the server could not be
## reached at all, "unreached" = true.
##
## Who serves:
##   - In a network game as a guest, the HOST serves: new spells and speech go to the host over the game
##     connection (mp.gd, SHIP section) and the host's game asks its own server. Guests need nothing installed.
##   - Otherwise this computer's server: http://127.0.0.1:5173, which the game starts by itself when this
##     player hosts (local_server.gd), or `npm start` for development. Env SPELL_SERVER overrides the address.
##   - No server at all: new spells come from the offline forge (offline_forge.gd).

const OfflineForge := preload("res://scripts/offline_forge.gd")
const SETTINGS := "user://settings.cfg"
const DEFAULT_PORT := 5173

var base := "http://127.0.0.1:%d" % DEFAULT_PORT
var player_id := ""            # random, made once: the host's server keeps this guest's spells by it
var last_error := ""           # the newest failure ("" after a good answer)
var reached := true            # the newest call reached the server


func _ready() -> void:
	var s := ConfigFile.new()
	s.load(SETTINGS)
	player_id = String(s.get_value("net", "player_id", ""))
	if player_id.length() < 16:
		player_id = Crypto.new().generate_random_bytes(12).hex_encode()
		s.set_value("net", "player_id", player_id)
		s.save(SETTINGS)
	var env := OS.get_environment("SPELL_SERVER")
	if env != "":
		base = env.trim_suffix("/")


func _request(path: String, method: int, headers: PackedStringArray, body: PackedByteArray, timeout: float, as_player := "") -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	var h := PackedStringArray(headers)
	if as_player != "":
		h.append("X-Player-Id: " + as_player)   # a guest's request that the host relays
	var err := http.request_raw(base + path, h, method, body)
	if err != OK:
		http.queue_free()
		return _fail("Cannot reach the spell server at %s (%s)." % [base, error_string(err)], true)
	var r: Array = await http.request_completed
	http.queue_free()
	var result: int = r[0]
	if result != HTTPRequest.RESULT_SUCCESS:
		if result == HTTPRequest.RESULT_TIMEOUT:
			return _fail("The spell server did not answer in time.", true)
		return _fail("Cannot reach the spell server at %s." % base, true)
	var code: int = r[1]
	var data = JSON.parse_string((r[3] as PackedByteArray).get_string_from_utf8())
	if not data is Dictionary:
		return _fail("Bad answer from the spell server (HTTP %d)." % code, false)
	if code >= 400:
		return _fail(String(data.get("error", "HTTP %d" % code)), false, {"status": code})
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


## The menu line when this computer has no spell server running.
func offline_status() -> String:
	return ("[color=#ffc080]No spell server on this computer.[/color] Join a friend's game and the host forges your spells, " +
		"or host a game yourself (needs Claude Code, see [b]Setup[/b]). Until then new spells come from the offline forge.")


## The host of my network game serves me (I am a guest and the host offers it).
func _host_serves() -> bool:
	var mp = Game.I.mp if Game.I else null
	return mp != null and mp.can_relay()


func get_json(path: String, timeout := 10.0) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_GET, PackedStringArray(), PackedByteArray(), timeout)


## A new spell or enchantment (POST /api/spell, /api/enchant): a guest asks the host first; then this
## computer's server; then the offline forge, so the game always gets a spell.
func post_json(path: String, body: Dictionary, timeout := 180.0, as_player := "") -> Dictionary:
	var forging := path in ["/api/spell", "/api/enchant"]
	var kind := "enchant" if path == "/api/enchant" else "spell"
	if forging and as_player == "" and _host_serves():
		var r: Dictionary = await Game.I.mp.relay_forge(String(body.get("incantation", "")), kind)
		if r.has("spell"):
			return r
		print("net: the host could not forge (%s); trying this computer" % r.get("error", "?"))
	var res: Dictionary = await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/json"]),
		JSON.stringify(body).to_utf8_buffer(), timeout, as_player)
	if forging and as_player == "" and res.get("unreached", false):
		return OfflineForge.result(String(body.get("incantation", "")), kind, String(res.error))
	return res


## Speech-to-text of raw 16 kHz mono 16-bit PCM (POST /api/transcribe?hints=...): a guest asks the host.
func post_bytes(path: String, body: PackedByteArray, timeout := 90.0, as_player := "") -> Dictionary:
	if path.begins_with("/api/transcribe") and as_player == "" and _host_serves():
		var r: Dictionary = await Game.I.mp.relay_speech(path, body)
		if not r.has("error"):
			return r
		print("net: the host could not hear it (%s); trying this computer" % r.error)
	return await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/octet-stream"]), body, timeout, as_player)
