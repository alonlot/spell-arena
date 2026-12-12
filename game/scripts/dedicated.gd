extends Node
## Dedicated game server: runs matches headless with no local player (a spare computer on the LAN).
##   godot --headless --path game -- --dedicated --host coop --port 7777 --quality 1 [--password secret]
## The host is not a player (mp.gd: MP.dedicated). It starts its spell server like any host (unless
## --no_server or SPELL_SERVER is set) and answers LAN discovery. Players ready up in the lobby; the match
## starts when every player is ready; when the last player leaves, the server goes back to the lobby and
## waits for the next match.
## With --dtest it also loads the test roles (tools/dedicated_test.gd); a test client or a test host that
## plays uses --dtest without --dedicated.

const START_DELAY := 3.0
const EMPTY_AFTER := 5.0     # s with no players in a match: back to the lobby

var args := {}
var port := 7777
var matches := 0
var _start_t := -1.0
var _empty_t := 0.0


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
	g.mp.password = String(args.get("password", ""))
	if not args.has("host"):
		push_error("--dedicated needs --host <coop|dungeon|pvp|practice>")
	print("DEDICATED server on UDP port %d, mode %s" % [port, args.get("host", "?")])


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

