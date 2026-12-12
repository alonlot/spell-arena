extends Node
## LAN discovery: guests find the games hosted on the local network by themselves.
## A guest that looks (scan) sends a small UDP question to the broadcast address of every network it is on
## (and to this computer) on DISCOVERY_PORT, once a second. A host answers each question directly with
## its game: name, mode, players, port, password or not. No internet, no server.
## One host per computer answers (the port is taken by the first); joining by IP always works too.

signal games_changed

const DISCOVERY_PORT := 7778
const ASK := "SPELLARENA?1"
const FORGET_AFTER := 4.0

var games := {}               # "ip:port" -> {address, port, name, mode, players, max, phase, password, seen}
var scanning := false
var _host_port := 0           # the game port I host on (0 = not hosting)
var _srv: PacketPeerUDP       # host: answers questions
var _cli: PacketPeerUDP       # guest: asks and hears answers
var _ask_t := 0.0
var bind_error := ""


static func ensure(game: Node) -> Node:
	var n := game.get_node_or_null("Lan")
	if n == null:
		n = load("res://scripts/lan.gd").new()
		n.name = "Lan"
		game.add_child(n)
	return n


# ---------------------------------------------------------------- host
## Answer discovery questions while this computer hosts on `port`.
func advertise(port: int) -> void:
	_host_port = port
	if _srv:
		return
	_srv = PacketPeerUDP.new()
	var err := _srv.bind(DISCOVERY_PORT, "*")
	if err != OK:
		bind_error = "LAN discovery is off: UDP port %d is in use (another game hosts on this computer?). Friends can join by IP." % DISCOVERY_PORT
		print("lan: ", bind_error)
		_srv = null
		return
	bind_error = ""
	print("lan: answering discovery on UDP port %d" % DISCOVERY_PORT)


func _stop_advertising() -> void:
	if _srv:
		_srv.close()
		_srv = null
	_host_port = 0


## What a host tells: its game, as JSON.
func describe() -> Dictionary:
	var mp: MP = Game.I.mp
	return {"g": "spell-arena", "v": mp.version, "name": "%s's game" % mp.my_name, "mode": mp.mode, "players": mp.info.size(),
		"max": mp.max_players, "phase": mp.phase, "port": _host_port, "password": mp.password != ""}


# ---------------------------------------------------------------- guest
## Start or stop looking for games (the Join list does this while it is open).
func scan(on: bool) -> void:
	scanning = on
	if on and _cli == null:
		_cli = PacketPeerUDP.new()
		_cli.set_broadcast_enabled(true)
		if _cli.bind(0) != OK:
			_cli = null
			return
		_ask_t = 0.0
	elif not on and _cli:
		_cli.close()
		_cli = null


## Broadcast addresses of this computer's IPv4 networks (assumes /24 when unknown), and this computer.
static func targets() -> PackedStringArray:
	var out := PackedStringArray(["255.255.255.255", "127.0.0.1"])
	for a in IP.get_local_addresses():
		var p := a.split(".")
		if p.size() == 4 and a != "127.0.0.1" and not a.begins_with("169.254."):
			var b := "%s.%s.%s.255" % [p[0], p[1], p[2]]
			if not out.has(b):
				out.append(b)
	return out


## A reply from a host -> a game entry, or {} when it is not ours. (static for the tests)
static func parse_reply(text: String, ip: String, version: String) -> Dictionary:
	var d = JSON.parse_string(text)
	if not d is Dictionary or d.get("g") != "spell-arena":
		return {}
	var port := int(d.get("port", 0))
	if port < 1 or port > 65535:
		return {}
	return {"address": ip, "port": port, "name": String(d.get("name", "Spell Arena")).left(40), "mode": String(d.get("mode", "coop")),
		"players": int(d.get("players", 0)), "max": int(d.get("max", 8)), "phase": String(d.get("phase", "lobby")),
		"password": bool(d.get("password", false)), "same_version": String(d.get("v", "")) == version}


func _process(dt: float) -> void:
	var mp = Game.I.mp if Game.I else null
	# host: answer
	if _srv:
		if mp == null or not mp.active or not mp.is_host:
			_stop_advertising()
		else:
			while _srv.get_available_packet_count() > 0:
				var pkt := _srv.get_packet()
				var ip := _srv.get_packet_ip()
				var port := _srv.get_packet_port()
				if pkt.get_string_from_utf8() == ASK and ip != "":
					_srv.set_dest_address(ip, port)
					_srv.put_packet(JSON.stringify(describe()).to_utf8_buffer())
	# guest: ask once a second, keep what answers
	if _cli:
		_ask_t -= dt
		if _ask_t <= 0.0:
			_ask_t = 1.0
			for t in targets():
				_cli.set_dest_address(t, DISCOVERY_PORT)
				_cli.put_packet(ASK.to_utf8_buffer())
		var changed := false
		while _cli.get_available_packet_count() > 0:
			var pkt := _cli.get_packet()
			var ip := _cli.get_packet_ip()
			var gm := parse_reply(pkt.get_string_from_utf8(), ip, mp.version if mp else "")
			if gm.is_empty():
				continue
			gm.seen = Time.get_ticks_msec() / 1000.0
			var key := "%s:%d" % [ip, gm.port]
			changed = changed or not games.has(key) or games[key].players != gm.players or games[key].phase != gm.phase
			games[key] = gm
		var now := Time.get_ticks_msec() / 1000.0
		for k in games.keys():
			if now - float(games[k].seen) > FORGET_AFTER:
				games.erase(k)
				changed = true
		if changed:
			games_changed.emit()


## The games found, sorted by name. The same game heard on two addresses (127.0.0.1 and the LAN address)
## shows once, with the LAN address.
func list() -> Array:
	var seen := {}
	var out := []
	var keys := games.keys()
	keys.sort_custom(func(a, b): return games[a].address != "127.0.0.1" and games[b].address == "127.0.0.1")
	for k in keys:
		var gm: Dictionary = games[k]
		var sig := "%s|%d|%s" % [gm.name, gm.port, gm.mode]
		if seen.has(sig):
			continue
		seen[sig] = true
		out.append(gm)
	out.sort_custom(func(a, b): return String(a.name) < String(b.name))
	return out
