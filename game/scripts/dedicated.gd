extends Node
## Dedicated game server: runs matches headless with no local player and lists itself in the
## online room list of the spell server.
##   godot --headless --path game -- --dedicated --host coop --port 7777 --quality 1
##         [--room "Greywatch co-op"] [--lobby http://server:5173] [--public_address play.example.com]
## Env (Docker): LOBBY_URL, LOBBY_SECRET, PUBLIC_ADDRESS, ROOM_NAME, SPELL_SERVER (forge and spell
## checks), SPELL_SERVER_CODE.
## The host is not a player (mp.gd: MP.dedicated). Players ready up in the lobby; the match starts when
## every player is ready; when the last player leaves, the server goes back to the lobby and waits for
## the next match. It sends a heartbeat to the room list every HEARTBEAT seconds (and at once when the
## players or the phase change); a server that stops sending disappears from the list.
## With --dtest it also loads the test roles (tools/dedicated_test.gd); a test client uses --dtest without
## --dedicated.

const HEARTBEAT := 10.0
const START_DELAY := 3.0
const EMPTY_AFTER := 5.0     # s with no players in a match: back to the lobby

var args := {}
var lobby_url := ""
var secret := ""
var public_address := ""
var room_name := ""
var room_id := ""
var port := 7777
var matches := 0
var _hb_t := 0.0
var _sent_sig := ""
var _start_t := -1.0
var _empty_t := 0.0
var _hb_busy := false
var _http: HTTPRequest


func _ready() -> void:
	args = get_parent().get("args")
	if args.has("dtest"):
		add_child(load("res://tools/dedicated_test.gd").new())
	if not args.has("dedicated"):
		set_process(false)
		return
	var g := Game.I
	g.mp.dedicated = true
	Engine.max_fps = 60   # headless would spin as fast as it can
	port = int(args.get("port", str(MP.PORT)))
	room_name = String(args.get("room", OS.get_environment("ROOM_NAME")))
	if room_name == "":
		room_name = "Spell Arena · %s" % MP.mode_title(String(args.get("host", "coop")))
	room_id = String(args.get("room_id", OS.get_environment("ROOM_ID")))
	lobby_url = String(args.get("lobby", OS.get_environment("LOBBY_URL"))).trim_suffix("/")
	if lobby_url == "":
		lobby_url = g.net.base
	secret = OS.get_environment("LOBBY_SECRET")
	public_address = String(args.get("public_address", OS.get_environment("PUBLIC_ADDRESS")))
	if not args.has("host"):
		push_error("--dedicated needs --host <coop|dungeon|pvp|practice>")
	_http = HTTPRequest.new()
	_http.timeout = 8.0
	add_child(_http)
	_http.request_completed.connect(_on_heartbeat_done)
	print("DEDICATED server '%s' on UDP port %d, mode %s; room list at %s%s" % [room_name, port, args.get("host", "?"),
		lobby_url, "" if not args.has("no_lobby") else " (not listed: --no_lobby)"])


func _process(dt: float) -> void:
	var g := Game.I
	var mp: MP = g.mp
	if not mp.active or not mp.is_host:
		return
	if mp.phase == "lobby":
		_empty_t = 0.0
		var want := mp.info.size() >= 1 and mp.all_ready()
		if want and _start_t < 0.0:
			_start_t = START_DELAY
			mp.chat_sys("Everyone is ready: the match starts in %d seconds." % int(START_DELAY))
		elif not want and _start_t >= 0.0:
			_start_t = -1.0
			mp.chat_sys("Start cancelled: waiting for every player to be ready.")
		if _start_t >= 0.0:
			_start_t -= dt
			if _start_t < 0.0 and mp.start_match(false):
				matches += 1
				print("DEDICATED match %d started: %s, %d players" % [matches, mp.mode, mp.info.size()])
	elif mp.phase == "game":
		_start_t = -1.0
		if mp.info.is_empty():
			_empty_t += dt
			if _empty_t > EMPTY_AFTER:
				_empty_t = 0.0
				print("DEDICATED match %d ended: everybody left; back to the lobby" % matches)
				mp.back_to_lobby()
		else:
			_empty_t = 0.0
	_heartbeat(dt, mp)


# ---------------------------------------------------------------- room list
func _heartbeat(dt: float, mp: MP) -> void:
	if args.has("no_lobby") or lobby_url == "":
		return
	_hb_t -= dt
	var sig := "%d|%s|%s" % [mp.info.size(), mp.phase, mp.mode]
	if _hb_busy or (_hb_t > 0.0 and (sig == _sent_sig or _hb_t > HEARTBEAT - 1.0)):
		return
	_hb_t = HEARTBEAT
	_sent_sig = sig
	var body := {"id": room_id, "name": room_name, "mode": mp.mode, "players": mp.info.size(), "max": MP.MAX_PLAYERS,
		"phase": mp.phase, "port": port, "address": public_address, "version": mp.version}
	var h := PackedStringArray(["Content-Type: application/json"])
	if secret != "":
		h.append("X-Lobby-Secret: " + secret)
	_hb_busy = true
	if _http.request(lobby_url + "/api/rooms", h, HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		_hb_busy = false


func _on_heartbeat_done(result: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	_hb_busy = false
	var data = JSON.parse_string(body.get_string_from_utf8())
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and data is Dictionary and data.get("room") is Dictionary:
		if room_id != String(data.room.id):
			room_id = String(data.room.id)
			print("DEDICATED listed in the room list as %s (%s)" % [room_id, lobby_url])
	else:
		print("DEDICATED room list heartbeat failed (result %d, HTTP %d): %s" % [result, code,
			data.get("error", "") if data is Dictionary else ""])
		_hb_t = minf(_hb_t, 3.0)
