class_name MP
extends Node
## Network play with ENet. One player hosts; the others join by address.
##   coop      the waves of the battle, all players on one side
##   pvp       an arena: every wizard for themselves, no enemies
##   practice  the castle yard with dummies, nobody dies
##
## Shape of the network
##   Star: every client talks only to the host (ENet server relay is off). The host checks,
##   rate limits and forwards what other clients must see. The host owns the truth: enemies,
##   health, shields, statuses, deaths, respawns, kills.
##   After Host or Join everybody waits in a lobby (players, ping, ready, chat). The host picks
##   the mode and starts. A player who joins during a match comes straight into it.
##
## Clock and ping
##   The host sends "hping" twice a second with its clock and everybody's round trip time (RTT).
##   Clients answer with "hpong"; the host measures the RTT of each peer itself, so a client
##   cannot claim a big ping to get more lag compensation. Clients keep an estimate of the
##   host clock (host_time) from the same message.
##
## Smooth movement (clients and host)
##   Every state message carries the sender's host_time. Remote players and enemies are drawn
##   about 100 ms in the past (Track below): between two received states we interpolate, past
##   the newest one we extrapolate with its velocity for at most EXTRAP_MAX. The delay grows by
##   itself when packets come late or jitter (up to INTERP_MAX). When a new state changes where
##   a body should be, the difference goes into an error offset that fades out, so the body
##   glides instead of jumping. Teleports (respawn, blink) still snap.
##
## Lag compensation (host only, "favor the shooter" with limits)
##   A client sees the world a little in the past: half its RTT plus its interpolation delay.
##   With each cast and blow the client sends the host_time of what it saw (view time).
##   - Instant effects (explosion at the aim point, chain, melee, the first tick of a beam):
##     the host moves every target back to where it was at that view time (enemies and the
##     host's wizard from a 1 s position history, joined players from their state track), runs
##     the effect, then puts everybody back. At most REWIND_MAX, and never more than
##     RTT/2 + INTERP_MAX, so a client cannot ask for a deep rewind.
##   - Projectiles: the host flies them forward by about RTT/2 (at most FF_MAX) right after
##     they are made, so they are where the caster sees them. Other clients do the same for
##     their own half RTT.
##   - Your own spells show at once on your screen; only the damage waits for the host.
##
## Spells from other computers
##   The host cleans each one before it plays it: first its own spell server
##   (POST /api/validate, the same normalize as forged spells), else the GDScript port in
##   spell_rules.gd. Then mana and cooldown are checked against the host's copy of that wizard.
##   The clean spell is what everybody plays. Results are cached by the JSON text.
##   Custom looks travel inside the spell (vfx layers/surface/form, checked and size-capped here);
##   generated sounds travel once per spell as one small blob (rsounds, rate limited).
##
## Time of day
##   The host's sky is everyone's sky: the hour and the cycle go to a player when they join
##   (instant) and to everybody every SKY_EVERY seconds (clients ease to it).

const Rules := preload("res://scripts/spell_rules.gd")

const VERSION := "spell-arena-net-2"
const PORT := 7777
const MAX_PLAYERS := 8
const SEND_RATE := 1.0 / 20.0
const RESPAWN := 4.0
const PING_EVERY := 0.5
const PEER_TIMEOUT := 10.0       # s without a word: the peer is dropped
const CONNECT_TIMEOUT := 10.0
# smooth movement
const INTERP_MIN := 0.1
const INTERP_MAX := 0.3
const EXTRAP_MAX := 0.2
const SNAP_DIST := 6.0
# lag compensation
const FF_MAX := 0.15
const REWIND_MAX := 0.35
const HISTORY := 1.0
# checks on remote casts
const VALIDATE_TIMEOUT := 0.8
const MAX_SPELL_JSON := 24000
const CD_SLACK := 0.25           # network jitter can bunch two casts together
const MANA_SLACK := 15.0
const CHAT_MAX := 160
const SKY_EVERY := 10.0
const MAX_VFX_JSON := 12000      # a spell's whole look
const MAX_EFFECT_VFX_JSON := 6000
const MAX_SOUND_IDS := 30        # generated sound sets one player may send per session
## token buckets per peer: [per second, burst]
const RATES := {
	"pstate": [30.0, 45.0], "cast": [4.0, 8.0], "strike": [5.0, 8.0], "chat": [1.0, 5.0],
	"weapon": [2.0, 6.0], "ping": [6.0, 12.0], "lobby": [4.0, 10.0], "sounds": [0.5, 3.0],
	"ability": [3.0, 5.0], "ctf": [4.0, 8.0],
}
const MODES := ["coop", "dungeon", "pvp", "practice", "ctf"]

var active := false
var is_host := false
var phase := "off"          # off | connecting | lobby | game
var mode := "coop"
var my_name := "Wizard"
var peers := {}             # peer id -> RemotePlayer (in a match)
var info := {}              # peer id -> {name, team, ready, kills, deaths, rtt} (everyone, host included)
var enemies := {}           # net id -> Enemy
var chat_log: Array = []    # bbcode lines, newest last
var rtt := 0.0              # client: my round trip time to the host (s)
var diag := {}              # numbers for tests and the scoreboard
var version := VERSION      # sent in hello (tests can change it)
var _next_id := 1
var _send_t := 0.0
var _snap_t := 0.0
var _ping_t := 0.0
var _roster_t := 0.0
var _respawns: Array = []   # host: {peer, t}
var _windup_seen := {}
var _clock_off := 0.0
var _clock_ok := false
var _last_host_msg := 0.0
var _connect_t := 0.0
var _leave_msg := ""
var _etracks := {}          # client: enemy net id -> Track
var _snap_clock: Track      # client: timing of the host's snapshots (one delay for all enemies)
var _hist := {}             # host: actor instance id -> [[t, pos], ...]
var _hist_clean := 0.0
var _buckets := {}
var _vcache := {}
var _server_down_until := 0.0
var _cds := {}              # host: peer -> {spell name -> ready time}
var _strike_ready := {}     # host: peer -> time
var _weapons := {}          # everyone: peer -> [type, enchant json]
var _weapon_sig := ""
var _was_swinging := false
var _old_peer: MultiplayerPeer = null   # a closed game's connection, kept a moment for the goodbye
var _old_peer_t := 0.0
var _sent_sounds := {}      # sound ids whose files this computer already sent
var _got_sounds := {}       # host: peer -> number of sound sets received
var _warmed := {}           # spells (by JSON hash) whose look was compiled already
var _sky_t := 0.0
## SHIP: a dedicated server (game --dedicated, see dedicated.gd): the host runs the match but is not a
## player (no entry in info, its own wizard is parked out of the game).
var dedicated := false
## Proximity voice chat (voice_chat.gd); its packets go on their own channel.
var voice_chat: VoiceChat


# ================================================================ Track
## Received states of one body, drawn a little in the past. See the notes at the top.
class Track:
	var s: Array = []        # [t, pos, yaw, pitch, vel], oldest first
	var err := Vector3.ZERO  # fading offset that hides corrections
	var delay := MP.INTERP_MIN
	var want := MP.INTERP_MIN
	var lat := -1.0
	var jit := 0.0

	func push(t: float, pos: Vector3, yaw: float, pitch: float, vel: Vector3, now: float) -> void:
		if not s.is_empty() and t <= s[-1][0]:
			return # old or repeated
		var had := not s.is_empty()
		var before := pos_at(now - delay) if had else pos
		s.append([t, pos, yaw, pitch, vel])
		while s.size() > 2 and s[1][0] < now - 1.5:
			s.pop_front()
		if s.size() > 80:
			s.pop_front()
		if had:
			err += before - pos_at(now - delay)
			if err.length() > MP.SNAP_DIST * 0.5:
				err = Vector3.ZERO
		observe(t, now)

	## Lateness and jitter of arrivals set the delay we draw at.
	func observe(t: float, now: float) -> void:
		var l := now - t
		if lat < 0.0:
			lat = l
		jit = lerpf(jit, absf(l - lat), 0.1)
		lat = lerpf(lat, l, 0.1)
		want = clampf(lat + jit * 2.0 + MP.SEND_RATE, MP.INTERP_MIN, MP.INTERP_MAX)

	func update(dt: float) -> void:
		err *= exp(-dt * 8.0)
		delay = move_toward(delay, want, dt * 0.1)

	func empty() -> bool:
		return s.is_empty()

	## State at time rt: [pos, yaw, pitch, vel] (interpolated, or extrapolated a little).
	func at(rt: float) -> Array:
		if s.is_empty():
			return []
		if rt <= s[0][0]:
			return [s[0][1], s[0][2], s[0][3], s[0][4]]
		var i := s.size() - 1
		while i > 0 and s[i][0] > rt:
			i -= 1
		var a: Array = s[i]
		if i == s.size() - 1:
			var dx := minf(rt - float(a[0]), MP.EXTRAP_MAX)
			return [a[1] + a[4] * dx, a[2], a[3], a[4]]
		var b: Array = s[i + 1]
		if (b[1] as Vector3).distance_to(a[1]) > MP.SNAP_DIST:
			return [b[1], b[2], b[3], b[4]] # a teleport: no sliding across the map
		var f := clampf((rt - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.001), 0.0, 1.0)
		return [(a[1] as Vector3).lerp(b[1], f), lerp_angle(a[2], b[2], f), lerpf(a[3], b[3], f), (a[4] as Vector3).lerp(b[4], f)]

	func pos_at(rt: float) -> Vector3:
		var r := at(rt)
		return r[0] if not r.is_empty() else Vector3.ZERO


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_failed)
	multiplayer.server_disconnected.connect(_on_server_gone)
	_snap_clock = Track.new()
	voice_chat = VoiceChat.new()
	voice_chat.name = "VoiceChat"
	add_child(voice_chat)


func g() -> Game:
	return Game.I


## true when this computer only shows the enemies (a client in a network game).
func puppet() -> bool:
	return active and not is_host


func team_for(peer: int) -> int:
	if mode == "ctf":
		return g().ctf.team_for_peer(peer)   # CTF hook: blue or red, an even split
	return 100 + peer if mode == "pvp" else 0


func my_id() -> int:
	return multiplayer.get_unique_id() if active else 1


static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0


## The host's clock (clients: an estimate from the pings).
func host_time() -> float:
	return now() + (0.0 if is_host else _clock_off)


func ping_ms(id: int) -> int:
	if id == 1 and is_host:
		return 0
	if id == my_id() and not is_host:
		return int(rtt * 1000.0)
	return int(float(info.get(id, {}).get("rtt", 0.0)) * 1000.0)


func _peer_rtt(id: int) -> float:
	return float(info.get(id, {}).get("rtt", 0.1))


static func _mode_name(m: String) -> String:
	return {"coop": "co-op battle", "dungeon": "dungeons", "pvp": "PvP arena", "practice": "practice", "ctf": "capture the flag"}.get(m, m)


## Title case for menus and the scoreboard.
static func mode_title(m: String) -> String:
	return {"coop": "Co-op battle", "dungeon": "Dungeons", "pvp": "PvP arena", "practice": "Practice", "ctf": "Capture the flag"}.get(m, m)


static func _game_mode(m: String) -> String:
	return {"coop": "battle", "dungeon": "dungeon", "pvp": "pvp", "practice": "practice", "ctf": "ctf"}.get(m, "battle")


## Host: send to every accepted player (not to connections that are still saying hello).
func _to_all(method: StringName, args: Array = [], except := 0) -> void:
	for id in info:
		if id != 1 and id != except:
			callv(&"rpc_id", [id, method] + args)


func _connected() -> bool:
	return active and multiplayer.multiplayer_peer != null and \
		multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


# ================================================================ start and stop
func host(m: String, pname: String, port := PORT) -> String:
	leave()
	_close_old_peer() # frees the port
	var peer := ENetMultiplayerPeer.new()
	# one place more than the limit, so a late knock gets a polite "the game is full"
	var err := peer.create_server(port, maxi(max_players, 2))   # SHIP: the host's choice
	if err != OK:
		return "Cannot open port %d (error %d)." % [port, err]
	(multiplayer as SceneMultiplayer).server_relay = false
	multiplayer.multiplayer_peer = peer
	active = true
	is_host = true
	mode = m if m in MODES else "coop"
	my_name = _clean_name(pname)
	info = {1: _new_info(my_name)}
	info[1].ready = true
	if dedicated:   # SHIP: the host is not a player
		info.clear()
	phase = "lobby"
	chat_log.clear()
	_weapons.clear()
	g().show_lobby()
	if dedicated:
		chat_sys("A dedicated [b]%s[/b] server. The match starts when every player is ready." % _mode_name(mode))
	else:
		chat_sys("You host a [b]%s[/b] game on port %d. Friends on your network see it in [b]Join[/b]." % [_mode_name(mode), port])
	_host_started(port)   # SHIP: the spell server and LAN discovery
	return ""


func join(address: String, pname: String, port := PORT) -> String:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return "Cannot connect to %s:%d (error %d)." % [address, port, err]
	(multiplayer as SceneMultiplayer).server_relay = false
	multiplayer.multiplayer_peer = peer
	active = true
	is_host = false
	phase = "connecting"
	my_name = _clean_name(pname)
	chat_log.clear()
	_weapons.clear()
	_connect_t = now()
	_leave_msg = ""
	g().ui.set_status("Connecting to %s:%d ..." % [address, port])
	return ""


## Leave the network game (also used by Game.to_menu). Says goodbye first.
func leave() -> void:
	var mp_peer := multiplayer.multiplayer_peer
	var said := false
	if mp_peer is ENetMultiplayerPeer and _connected():
		# say goodbye; the words must leave before the connection closes
		if is_host:
			_to_all(&"closing", ["The host closed the game."])
		else:
			bye.rpc_id(1)
		var host_conn: ENetConnection = (mp_peer as ENetMultiplayerPeer).host
		if host_conn:
			host_conn.flush()
			said = true
		print("net: goodbye sent (%d peers)" % (info.size() - 1))
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_close_old_peer()
	if mp_peer is ENetMultiplayerPeer:
		if said:
			# keep it alive (and polled) a moment, so the goodbye arrives before the close
			_old_peer = mp_peer
			_old_peer_t = 0.3
		else:
			mp_peer.close()
	_clear_world()
	info.clear()
	_respawns.clear()
	_buckets.clear()
	_cds.clear()
	_strike_ready.clear()
	_weapons.clear()
	_weapon_sig = ""
	_pw_ok.clear()
	host_forge = false
	_clock_ok = false
	rtt = 0.0
	active = false
	is_host = false
	phase = "off"


## Removes the joined players and enemies of a match (the lobby keeps the roster).
func _clear_world() -> void:
	for p in peers.values():
		if is_instance_valid(p):
			g().actors.erase(p)
			p.queue_free()
	peers.clear()
	for e in enemies.values():
		if is_instance_valid(e):
			g().actors.erase(e)
			e.queue_free()
	enemies.clear()
	_etracks.clear()
	_hist.clear()
	_windup_seen.clear()
	_respawns.clear()


## SHIP: a dedicated host's own wizard leaves the game: not an actor (foes, spells and dungeons ignore
## it), invisible, nothing collides with it.
func _park_host() -> void:
	var p := g().player
	g().actors.erase(p)
	p.alive = false
	p.hp = 0.0
	p.visible = false
	p.collision_layer = 0
	p.invuln = 1e9


## Leave and show the menu with a message.
func quit_to_menu(msg := "") -> void:
	g().to_menu()
	if msg != "":
		g().ui.set_status(msg)


func _on_peer_connected(id: int) -> void:
	if is_host:
		var ep := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id)
		if ep:
			ep.set_timeout(0, 4000, 8000)
		_buckets.erase(id)


func _on_peer_disconnected(id: int) -> void:
	if is_host:
		_remove_peer(id, "left the game")


## Host: forget a peer and tell everybody (safe to call twice).
func _remove_peer(id: int, why: String) -> void:
	var nm: String = info.get(id, {}).get("name", "")
	if peers.has(id):
		var rp: RemotePlayer = peers[id]
		if is_instance_valid(rp):
			g().actors.erase(rp)
			rp.queue_free()
		peers.erase(id)
	info.erase(id)
	_weapons.erase(id)
	_cds.erase(id)
	_strike_ready.erase(id)
	for r in _respawns.duplicate():
		if r.peer == id:
			_respawns.erase(r)
	if nm != "" and is_host and active:
		_to_all(&"left", [id, nm, why])
		chat_sys("[b]%s[/b] %s." % [nm, why])
		_send_roster()


func _on_connected() -> void:
	_last_host_msg = now()
	var ep := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(1)
	if ep:
		ep.set_timeout(0, 4000, 8000)
	if join_password != "":
		auth.rpc_id(1, join_password)   # SHIP: before hello (same reliable channel, so it arrives first)
	hello.rpc_id(1, my_name, version)


func _on_failed() -> void:
	quit_to_menu("[color=#ff9080]Could not connect.[/color] Check the address, and that the host's UDP port %d is open." % PORT)


func _on_server_gone() -> void:
	var msg := _leave_msg if _leave_msg != "" else "The connection to the host was lost."
	quit_to_menu("[color=#ff9080]%s[/color]" % msg)


@rpc("authority", "call_remote", "reliable")
func closing(msg: String) -> void:
	print("net: the host says: ", msg)
	_leave_msg = msg


@rpc("authority", "call_remote", "reliable")
func kicked(msg: String) -> void:
	_leave_msg = msg


@rpc("any_peer", "call_remote", "reliable")
func bye() -> void:
	if is_host:
		_remove_peer(multiplayer.get_remote_sender_id(), "left the game")


## Host: send a reason, then close the connection a moment later.
func _drop_peer(id: int, msg: String) -> void:
	kicked.rpc_id(id, msg)
	(multiplayer.multiplayer_peer as ENetMultiplayerPeer).host.flush()
	get_tree().create_timer(0.3).timeout.connect(func():
		if is_host and active and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			var ep := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id)
			if ep:
				multiplayer.multiplayer_peer.disconnect_peer(id))


## Host: remove a player from the game.
func kick(id: int) -> void:
	if not is_host or id == 1 or not info.has(id):
		return
	var nm: String = info[id].name
	_drop_peer(id, "The host removed you from the game.")
	_remove_peer(id, "was removed by the host")
	print("net: kicked ", nm)


# ================================================================ names and the roster
static func _clean_name(s: String) -> String:
	var out := ""
	for ch in s.strip_edges():
		var c := ch.unicode_at(0)
		if c >= 32 and ch != "[" and ch != "]":
			out += ch
	out = out.strip_edges().left(20)
	return out if out != "" else "Wizard"


func _unique_name(nm: String) -> String:
	var taken := {}
	for id in info:
		taken[String(info[id].name).to_lower()] = true
	if not taken.has(nm.to_lower()):
		return nm
	for n in range(2, 100):
		var t := "%s %d" % [nm.left(17), n]
		if not taken.has(t.to_lower()):
			return t
	return nm


func _new_info(nm: String) -> Dictionary:
	return {name = nm, team = 0, ready = false, kills = 0, deaths = 0, rtt = 0.0, seen = now(), drops = 0}


func _roster_list() -> Array:
	var out := []
	for id in info:
		var r: Dictionary = info[id]
		out.append([id, r.name, team_for(id), r.ready, r.kills, r.deaths, int(float(r.rtt) * 1000.0)])
	return out


func _send_roster() -> void:
	if is_host and active:
		_to_all(&"roster", [mode, phase, _roster_list()])
		g().ui.lobby_refresh()


@rpc("authority", "call_remote", "reliable")
func roster(m: String, ph: String, list: Array) -> void:
	_last_host_msg = now()
	mode = m
	var keep := {}
	for row in list:
		var id: int = row[0]
		var r: Dictionary = info.get(id, _new_info(row[1]))
		r.name = row[1]
		r.team = row[2]
		r.ready = row[3]
		r.kills = row[4]
		r.deaths = row[5]
		r.rtt = float(row[6]) / 1000.0
		info[id] = r
		keep[id] = true
		if id == my_id():
			my_name = r.name
	for id in info.keys():
		if not keep.has(id):
			info.erase(id)
	if ph == "lobby" and phase == "connecting":
		phase = "lobby"
		g().show_lobby()
	g().ui.lobby_refresh()


func all_ready() -> bool:
	for id in info:
		if id != 1 and not info[id].ready:
			return false
	return true


# ================================================================ lobby
@rpc("any_peer", "call_remote", "reliable")
func hello(pname: String, their_version: String) -> void:
	if not is_host:
		return
	var id := multiplayer.get_remote_sender_id()
	if info.has(id):
		return
	if their_version != version:
		_drop_peer(id, "Version mismatch: the host plays %s, you play %s." % [version, their_version])
		return
	if password != "" and not _pw_ok.has(id):   # SHIP: a game with a password
		_drop_peer(id, "Wrong password: this game needs the host's password.")
		return
	if info.size() >= max_players:
		_drop_peer(id, "The game is full (%d players)." % max_players)
		return
	forge_offer.rpc_id(id, share_forge)   # SHIP: may this player forge through my forge?
	var nm := _unique_name(_clean_name(pname))
	info[id] = _new_info(nm)
	_send_sky(id, true)
	_sent_sounds.clear()   # the newcomer has none of the spell sounds yet
	chat_history.rpc_id(id, chat_log.slice(maxi(0, chat_log.size() - 20)))
	chat_sys("[b]%s[/b] joined." % nm)
	_send_roster()
	if phase == "game":
		# a match is running: bring them straight in
		var spawn := _spawn_pos(id)
		welcome.rpc_id(id, mode, g().wave, g().kills, _enemy_list(), spawn, team_for(id), _weapon_list())
		_send_world(id)   # WORLD: what burns, the ice and the rocks (world_react.gd)
		if mode == "ctf":
			g().ctf.send_state(id)   # CTF hook: score, clock and flags for a late joiner
		_to_all(&"joined", [id], id)
		_add_remote(id, spawn)


@rpc("authority", "call_remote", "reliable")
func chat_history(lines: Array) -> void:
	for l in lines:
		if l is String:
			chat_log.append(l)
	g().ui.chat_refresh()


## Lobby: this player is ready (or not).
func set_ready(on: bool) -> void:
	if is_host:
		return
	if info.has(my_id()):
		info[my_id()].ready = on
	ready_up.rpc_id(1, on)
	g().ui.lobby_refresh()


@rpc("any_peer", "call_remote", "reliable")
func ready_up(on: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id) or not _allow(id, "lobby"):
		return
	info[id].ready = on
	_send_roster()


## Host: choose the mode in the lobby.
func set_mode(m: String) -> void:
	if is_host and m in MODES and phase == "lobby":
		mode = m
		_send_roster()


## Host: start the match (force = do not wait for ready).
func start_match(force := false) -> bool:
	if not is_host or phase != "lobby" or (not force and not all_ready()):
		return false
	phase = "game"
	for id in info:
		info[id].kills = 0
		info[id].deaths = 0
	if mode == "ctf":
		g().ctf.rebalance()   # CTF hook: even teams
	_send_roster()
	# clients first, then the host's own start (it spawns enemies, which go out after this)
	var weapons := _weapon_list()
	for id in info:
		if id != 1:
			welcome.rpc_id(id, mode, 0, 0, [], _spawn_pos(id), team_for(id), weapons)
	_clear_world()
	g().start(_game_mode(mode))
	g().player.team = team_for(1)
	if dedicated:
		_park_host()
	for id in info:
		if id != 1:
			_add_remote(id, g().player.global_position)
	_apply_weapons()
	_weapon_sig = ""
	feed_all("The match begins: [b]%s[/b]" % _mode_name(mode))
	print("net: match started (%s, %d players)" % [mode, info.size()])
	return true


## Host: end the match and bring everybody back to the lobby.
func back_to_lobby() -> void:
	if not is_host or phase != "game":
		return
	phase = "lobby"
	for id in info:
		info[id].ready = id == 1
	_to_all(&"to_lobby", [])
	_clear_world()
	g().show_lobby()
	_send_roster()


@rpc("authority", "call_remote", "reliable")
func to_lobby() -> void:
	phase = "lobby"
	_clear_world()
	g().show_lobby()


@rpc("authority", "call_remote", "reliable")
func welcome(m: String, wave: int, kills: int, elist: Array, spawn: Vector3, my_team: int, weapons: Array) -> void:
	_last_host_msg = now()
	mode = m
	phase = "game"
	_clear_world()
	g().start(_game_mode(m))
	g().wave = wave
	g().kills = kills
	g().player.team = my_team
	g().player.global_position = spawn
	for id in info:
		if id != my_id():
			_add_remote(id, spawn)
	for w in weapons:
		_weapons[int(w[0])] = [w[1], w[2]]
	_apply_weapons()
	_weapon_sig = ""
	for e in elist:
		_spawn_enemy_local(e[0], e[1])
	g().ui.feed("You are in a [b]%s[/b] game." % _mode_name(m))


@rpc("authority", "call_remote", "reliable")
func joined(id: int) -> void:
	if id == my_id() or peers.has(id) or phase != "game":
		return
	_add_remote(id, g().player.global_position)
	g().ui.feed("[b]%s[/b] joined the game." % info.get(id, {}).get("name", "A wizard"))


@rpc("authority", "call_remote", "reliable")
func left(id: int, nm: String, why: String) -> void:
	if peers.has(id):
		var rp: RemotePlayer = peers[id]
		if is_instance_valid(rp):
			g().actors.erase(rp)
			rp.queue_free()
		peers.erase(id)
	info.erase(id)
	_weapons.erase(id)
	g().ui.lobby_refresh()


func _add_remote(id: int, pos: Vector3) -> void:
	if peers.has(id) or id == my_id():
		return
	var r: Dictionary = info.get(id, _new_info("Wizard"))
	var rp := RemotePlayer.new()
	g().main.add_child(rp)
	rp.setup(id, r.name, team_for(id))
	rp.global_position = pos
	peers[id] = rp
	g().actors.append(rp)
	if _weapons.has(id):
		_apply_weapon(id)


func _enemy_list() -> Array:
	var elist := []
	for eid in enemies:
		var ev = enemies[eid]
		if not is_instance_valid(ev):
			continue
		var e: Enemy = ev
		if e.alive:
			var o: Dictionary = e.net_opts.duplicate()
			o.pos = e.global_position
			elist.append([eid, o])
	return elist


func _spawn_pos(peer: int) -> Vector3:
	var sp: Dictionary = g().structures.spawn_points
	if mode == "dungeon" and g().dungeon.spawn_pos(peer) != Vector3.INF:
		return g().dungeon.spawn_pos(peer)   # dungeon hook: rise again in the entrance hall
	match mode:
		"pvp":
			return g().spawn_point(20.0, 60.0)
		"practice":
			return sp.castle + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
		"ctf":
			return g().ctf.spawn_for_peer(peer)   # CTF hook: in the team's castle
	return sp.village + Vector3(randf_range(-4, 4), 0, randf_range(-4, 4)) if peer != 1 else sp.village


# ================================================================ chat
## Send a chat line (lobby or game).
func say(text: String) -> void:
	var t := _clean_chat(text)
	if t == "" or not active:
		return
	if is_host:
		_chat_out(1, t)
	else:
		chat_up.rpc_id(1, t)


static func _clean_chat(text: String) -> String:
	var out := ""
	for ch in text.strip_edges().left(CHAT_MAX):
		if ch.unicode_at(0) >= 32:
			out += ch
	return out.replace("[", "[lb]").strip_edges()


@rpc("any_peer", "call_remote", "reliable")
func chat_up(text: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id) or not _allow(id, "chat"):
		return
	var t := _clean_chat(text.left(CHAT_MAX * 2))
	if t != "":
		_chat_out(id, t)


func _chat_out(id: int, t: String) -> void:
	var line := "[color=#ffd27a][b]%s:[/b][/color] %s" % [info.get(id, {}).get("name", "?"), t]
	_to_all(&"chat_line", [line])
	_add_chat(line)


## A system line for everybody (joins, leaves).
func chat_sys(bb: String) -> void:
	var line := "[color=#a09070]%s[/color]" % bb
	_add_chat(line)
	if is_host and active:
		_to_all(&"chat_line", [line])


@rpc("authority", "call_remote", "reliable")
func chat_line(line: String) -> void:
	_add_chat(line)


func _add_chat(line: String) -> void:
	chat_log.append(line)
	if chat_log.size() > 60:
		chat_log.pop_front()
	print("net chat: ", line)
	if phase == "game":
		g().ui.feed(line)
	g().ui.chat_refresh()


# ================================================================ housekeeping (also in the lobby)
func _close_old_peer() -> void:
	if _old_peer:
		_old_peer.close()
		_old_peer = null


func _process(dt: float) -> void:
	if _old_peer:
		_old_peer.poll()
		_old_peer_t -= dt
		if _old_peer_t <= 0.0:
			_close_old_peer()
	if not active:
		return
	var t := now()
	if dt > 1.0:
		# our own frame was very long (loading, a stall): that is not the others' silence
		_last_host_msg = maxf(_last_host_msg, t)
		_connect_t += dt
		for id in info:
			info[id].seen = maxf(float(info[id].seen), t)
	if phase == "connecting" and t - _connect_t > CONNECT_TIMEOUT:
		quit_to_menu("[color=#ff9080]No answer from the host.[/color] Check the address, and that the host's UDP port %d is open." % PORT)
		return
	if is_host:
		_ping_t -= dt
		if _ping_t <= 0.0:
			_ping_t = PING_EVERY
			var table := {}
			for id in info:
				table[id] = int(float(info[id].rtt) * 1000.0)
			_to_all(&"hping", [host_time(), table])
			for id in info.keys():
				if id == 1:
					continue
				if t - float(info[id].seen) > PEER_TIMEOUT:
					var ep := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id)
					_remove_peer(id, "timed out")
					if ep:
						ep.peer_disconnect_now()
				elif int(info[id].drops) > 400:
					_drop_peer(id, "Too many messages.")
					_remove_peer(id, "was removed (too many messages)")
		_sky_t -= dt
		if _sky_t <= 0.0:
			_send_sky(0, false)
		_roster_t -= dt
		if _roster_t <= 0.0:
			_roster_t = 2.0
			for id in info:
				info[id].drops = maxi(0, int(info[id].drops) - 50)
			_send_roster()
	elif phase != "connecting" and t - _last_host_msg > PEER_TIMEOUT:
		quit_to_menu("[color=#ff9080]The host stopped answering.[/color]")


@rpc("authority", "call_remote", "unreliable")
func hping(ht: float, table: Dictionary) -> void:
	_last_host_msg = now()
	var mine = table.get(my_id(), -1)
	if (mine is int or mine is float) and mine > 0:
		rtt = float(mine) / 1000.0
	# the host's clock now is about ht plus half the trip
	var sample := ht + rtt * 0.5 - now()
	if not _clock_ok or absf(sample - _clock_off) > 0.25:
		_clock_off = sample
		_clock_ok = true
	else:
		_clock_off = lerpf(_clock_off, sample, 0.1)
	for id in table:
		if info.has(id) and id != my_id():
			info[id].rtt = float(table[id]) / 1000.0
	hpong.rpc_id(1, ht)


@rpc("any_peer", "call_remote", "unreliable")
func hpong(ht: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id) or not _allow(id, "ping"):
		return
	var r := host_time() - ht
	if r < 0.0 or r > 5.0:
		return
	var r0 := float(info[id].rtt)
	info[id].rtt = r if r0 <= 0.0 else lerpf(r0, r, 0.3)
	info[id].seen = now()


## Host: token bucket per peer and kind. False = drop this message.
func _allow(id: int, kind: String) -> bool:
	if info.has(id):
		info[id].seen = now()
	var r: Array = RATES[kind]
	var key := "%d:%s" % [id, kind]
	var t := now()
	var b: Array = _buckets.get(key, [float(r[1]), t])
	b[0] = minf(float(r[1]), float(b[0]) + (t - float(b[1])) * float(r[0]))
	b[1] = t
	var ok := float(b[0]) >= 1.0
	if ok:
		b[0] = float(b[0]) - 1.0
	elif info.has(id):
		info[id].drops = int(info[id].drops) + 1
		diag.rate_drops = int(diag.get("rate_drops", 0)) + 1
	_buckets[key] = b
	return ok


# ================================================================ per frame (in a match)
func tick(dt: float) -> void:
	if not active or phase != "game":
		return
	var hn := host_time()
	for rp in peers.values():
		if is_instance_valid(rp):
			rp.tick(dt)
			if is_host and rp.push_acc.length() > 0.05:
				push.rpc_id(rp.peer_id, rp.push_acc)
				rp.push_acc = Vector3.ZERO
	if not is_host:
		_tick_enemies(dt, hn)
	else:
		_record_history(hn)
		_send_decoys(dt)
	_check_weapon()
	_send_t -= dt
	if _send_t <= 0.0 and not dedicated:   # SHIP: a dedicated host has no wizard to send
		_send_t = SEND_RATE
		var p := g().player
		var swinging := p.swing_t >= 0.0 and p.swing_t < 0.1
		var s := [hn, p.global_position, p.yaw, p.pitch, p.velocity, p.alive, swinging and not _was_swinging]
		_was_swinging = swinging
		if is_host:
			_to_all(&"pstate_of", [1, s])
		else:
			pstate.rpc_id(1, s)
	if is_host:
		_snap_t -= dt
		if _snap_t <= 0.0:
			_snap_t = SEND_RATE
			_to_all(&"snap", [_make_snapshot()])
		for r in _respawns.duplicate():
			r.t -= dt
			if r.t <= 0.0:
				_respawns.erase(r)
				_respawn_peer(r.peer)


## Client: draw the host's enemies about 100 ms in the past, smoothly.
func _tick_enemies(dt: float, hn: float) -> void:
	_snap_clock.update(dt)
	var rt := hn - _snap_clock.delay
	for id in enemies.keys():
		var ev = enemies[id]
		if not is_instance_valid(ev):
			# freed locally (for example when a dungeon closes): forget it
			enemies.erase(id)
			_etracks.erase(id)
			continue
		var e: Enemy = ev
		var tr: Track = _etracks.get(id)
		if tr == null or tr.empty():
			continue
		tr.update(dt)
		var st := tr.at(rt)
		e.net_target(st[0], st[1], st[3])
		e.global_position = st[0] + tr.err


## Host: where everybody was during the last second (for lag compensation).
func _record_history(hn: float) -> void:
	for a in g().actors:
		if a is RemotePlayer or not is_instance_valid(a):
			continue # joined players have their own track
		var key: int = a.get_instance_id()
		var h: Array = _hist.get(key, [])
		h.append([hn, a.global_position])
		while h.size() > 2 and float(h[0][0]) < hn - HISTORY:
			h.pop_front()
		_hist[key] = h
	_hist_clean -= 1.0 / 60.0
	if _hist_clean <= 0.0:
		_hist_clean = 2.0
		for key in _hist.keys():
			if instance_from_id(key) == null:
				_hist.erase(key)


func _hist_pos(a: Actor, t: float):
	var h: Array = _hist.get(a.get_instance_id(), [])
	if h.is_empty():
		return null
	var i := h.size() - 1
	while i > 0 and float(h[i][0]) > t:
		i -= 1
	if i == h.size() - 1 or float(h[i][0]) >= t:
		return h[i][1]
	var f := (t - float(h[i][0])) / maxf(float(h[i + 1][0]) - float(h[i][0]), 0.001)
	return (h[i][1] as Vector3).lerp(h[i + 1][1], clampf(f, 0.0, 1.0))


## Client: the host_time of what I see now (enemies, players). Sent with casts and blows.
func _view_times() -> Array:
	var hn := host_time()
	var dp := INTERP_MIN
	var n := 0
	var sum := 0.0
	for rp in peers.values():
		if is_instance_valid(rp):
			sum += rp.track.delay
			n += 1
	if n > 0:
		dp = sum / n
	return [hn - _snap_clock.delay, hn - dp]


@rpc("any_peer", "call_remote", "unreliable_ordered")
func pstate(s: Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not peers.has(id) or not _allow(id, "pstate"):
		return
	if not _state_ok(s):
		return
	# the sender's clock can only be a little ahead or behind
	var hn := host_time()
	s[0] = clampf(float(s[0]), hn - 1.0, hn + 0.1)
	var lim: float = TD.PLAY_HALF + 30.0
	s[1] = Vector3(clampf(s[1].x, -lim, lim), clampf(s[1].y, -60.0, 400.0), clampf(s[1].z, -lim, lim))
	peers[id].push_state(s)
	for pid in info:
		if pid != 1 and pid != id:
			pstate_of.rpc_id(pid, id, s)


@rpc("authority", "call_remote", "unreliable")
func pstate_of(id: int, s: Array) -> void:
	_last_host_msg = now()
	if peers.has(id) and _state_ok(s):
		peers[id].push_state(s)


static func _state_ok(s: Array) -> bool:
	return s.size() == 7 and (s[0] is float) and (s[1] is Vector3) and (s[2] is float) and (s[3] is float) \
		and (s[4] is Vector3) and (s[5] is bool) and (s[6] is bool) and (s[1] as Vector3).is_finite() \
		and (s[4] as Vector3).is_finite() and is_finite(s[2]) and is_finite(s[3])


@rpc("authority", "call_remote", "reliable")
func push(v: Vector3) -> void:
	var p := g().player
	if v.is_finite():
		p.velocity += v


func _status_pack(a: Actor) -> Dictionary:
	var st := {}
	for k in a.statuses:
		st[k] = [a.statuses[k].time, a.statuses[k].strength]
	return st


func _make_snapshot() -> Dictionary:
	var pl := {1: [g().player.hp, g().player.shield, g().player.alive, _status_pack(g().player)]}
	if dedicated:
		pl.clear()
	for id in peers:
		var rp: RemotePlayer = peers[id]
		pl[id] = [rp.hp, rp.shield, rp.alive, _status_pack(rp)]
	var en := []
	for id in enemies:
		var ev = enemies[id]
		if not is_instance_valid(ev):
			continue
		var e: Enemy = ev
		var pc := ""
		if not e.pending.is_empty() and e.pending.has("colors"):
			pc = e.pending.colors[0]
		en.append([id, e.global_position, e.yaw, e.velocity, e.hp, e.alive, e.windup, e.rig.swing, e.rig.combo,
			e.statuses.keys(), pc, e.shield])
	return {t = host_time(), w = g().wave, k = g().kills, p = pl, e = en}


@rpc("authority", "call_remote", "unreliable_ordered")
func snap(s: Dictionary) -> void:
	_last_host_msg = now()
	if phase != "game" or not g().state in ["playing", "dead", "paused"]:
		return
	var t: float = s.get("t", host_time())
	var hn := host_time()
	_snap_clock.observe(t, hn)
	g().wave = s.w
	g().kills = s.k
	var me := my_id()
	for id in s.p:
		var row: Array = s.p[id]
		var a: Actor = g().player if id == me else peers.get(id)
		if a == null or not is_instance_valid(a):
			continue
		if a == g().player and float(row[0]) < a.hp - 0.5:
			a._on_hurt(a.hp - float(row[0]), null)
		a.hp = row[0]
		a.shield = row[1]
		if a.shield > 0.0 and a.shield_time <= 0.0:
			a.shield_time = 0.5
		_apply_statuses(a, row[3])
	for row in s.e:
		var ev = enemies.get(row[0])
		if ev == null or not is_instance_valid(ev):
			continue
		var e: Enemy = ev
		var tr: Track = _etracks.get(row[0])
		if tr == null:
			tr = Track.new()
			_etracks[row[0]] = tr
			e.net_target(row[1], row[2], row[3])
		tr.push(t, row[1], row[2], 0.0, row[3], hn)
		e.hp = row[4]
		e.windup = row[6]
		if row[7] > e.rig.swing + 0.3:
			e.rig.swing = row[7]
		e.rig.combo = row[8]
		e.shield = row[11]
		var stv := {}
		for k in row[9]:
			stv[k] = [1.0, 0.5]
		_apply_statuses(e, stv)
		# a wizard starts a spell: show the circle
		var w0: float = _windup_seen.get(row[0], 0.0)
		if row[6] > 0.0 and w0 <= 0.0 and row[10] != "":
			g().spells.fx.runes(e.global_position, 1.3 * e.scale_base, Color(row[10]), Color.WHITE, row[6] + 0.35, true)
			e.pending_color = Color(row[10])
		_windup_seen[row[0]] = row[6]
		if e.alive and not row[5]:
			e.hp = 0.0
			e.die(null)


func _apply_statuses(a: Actor, st: Dictionary) -> void:
	for k in a.statuses.keys():
		if not st.has(k):
			a.statuses.erase(k)
			a._on_status_end(k)
	for k in st:
		if a.statuses.has(k):
			a.statuses[k].time = st[k][0]
			a.statuses[k].strength = st[k][1]
		else:
			a.statuses[k] = {time = float(st[k][0]), strength = float(st[k][1]), source = null}
			a._on_status(k)


# ================================================================ spells
## The local player cast a spell: the host checks it and everyone else plays it too.
func send_cast(spell: Dictionary, aim: Dictionary) -> void:
	if not active or phase != "game":
		return
	_send_sounds(spell)
	var js := JSON.stringify(spell)
	if is_host:
		_trade_cast(1, spell)   # spell trading (UX)
		_to_all(&"rcast_show", [1, js, aim.origin, aim.dir, aim.point, 0.0])
	else:
		var vt := _view_times()
		rcast.rpc_id(1, js, aim.origin, aim.dir, aim.point, vt[0], vt[1])


## Client -> host: "I cast this, aimed like this, while I saw the world at these times".
@rpc("any_peer", "call_remote", "reliable")
func rcast(js: String, origin: Vector3, dir: Vector3, point: Vector3, view_e: float, view_p: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or phase != "game" or not peers.has(id) or not _allow(id, "cast") or js.length() > MAX_SPELL_JSON:
		return
	_host_cast(id, js, origin, dir, point, view_e, view_p)


func _host_cast(id: int, js: String, origin: Vector3, dir: Vector3, point: Vector3, view_e: float, view_p: float) -> void:
	var t0 := now()
	var res: Dictionary = await validate(js, "spell")
	var spell: Dictionary = res.get("spell", {})
	var rp: RemotePlayer = peers.get(id)
	if spell.is_empty() or rp == null or not is_instance_valid(rp) or not rp.alive or phase != "game":
		return
	_warm(js, spell)
	var why := _charge(id, rp, spell)
	if why == "" and Ctf.has_blink(spell) and g().ctf.no_blink(rp):
		why = "a flag carrier cannot blink"   # CTF hook
	if why != "":
		diag.denied = int(diag.get("denied", 0)) + 1
		print("net: %s's %s refused (%s)" % [rp.display_name, spell.name, why])
		cast_denied.rpc_id(id, spell.name, why)
		return
	_trade_cast(id, spell)   # spell trading (UX)
	var aim := _check_aim(rp, origin, dir, point)
	var r := _peer_rtt(id)
	var ff := clampf(r * 0.5 + (now() - t0), 0.0, FF_MAX)
	var lc := _rewind_times(r, view_e, view_p)
	var out := _play_cast(rp, spell, aim, ff, lc)
	diag.last_cast = {name = spell.name, via = res.get("via", ""), ff_ms = int(ff * 1000.0),
		rewind_ms = int((host_time() - float(lc.te)) * 1000.0), rewound = out.rewound, moved = out.moved, dealt = out.dealt, aim_then = out.aim_then, aim_now = out.aim_now,
		mana = spell.manaCost, cooldown = spell.cooldown, power = spell.get("power", 0), spell = spell}
	if not diag.has("casts"):
		diag.casts = []
	diag.casts.append(diag.last_cast)
	print("net: %s casts %s (checked by %s, fast-forward %d ms, rewind %d ms, %d targets moved back up to %.2f m, %.1f damage at once)" % [
		rp.display_name, spell.name, res.get("via", ""), int(ff * 1000.0), diag.last_cast.rewind_ms, out.rewound, out.moved, out.dealt])
	var vjs := JSON.stringify(spell)
	for pid in info:
		if pid != 1 and pid != id:
			rcast_show.rpc_id(pid, id, vjs, aim.origin, aim.dir, aim.point, ff)


## Host -> clients: a checked spell to play (ff = how late it already is).
@rpc("authority", "call_remote", "reliable")
func rcast_show(id: int, js: String, origin: Vector3, dir: Vector3, point: Vector3, ff: float) -> void:
	var rp: RemotePlayer = peers.get(id)
	var spell = JSON.parse_string(js)
	if rp == null or not is_instance_valid(rp) or not (spell is Dictionary):
		return
	spell = _sanitize(spell)
	if spell.is_empty():
		return
	_warm(js, spell)
	_play_cast(rp, spell, {origin = origin, dir = dir.normalized(), point = point}, clampf(ff + rtt * 0.5, 0.0, FF_MAX), {})


@rpc("authority", "call_remote", "reliable")
func cast_denied(spell_name: String, why: String) -> void:
	diag.denied = int(diag.get("denied", 0)) + 1
	print("net: the host refused %s (%s)" % [spell_name, why])
	g().ui.ptt("bad", "The host refused [b]%s[/b] (%s)" % [spell_name, {"cooldown": "too soon", "mana": "not enough mana"}.get(why, why)])


## Host: mana and cooldown of a joined wizard (its mana regenerates on the host too).
func _charge(id: int, rp: RemotePlayer, spell: Dictionary) -> String:
	var cost := float(spell.get("manaCost", 20.0))
	var cd := float(spell.get("cooldown", 1.0))
	var key := str(spell.get("name", ""))
	var cds: Dictionary = _cds.get(id, {})
	var t := now()
	var ready_at: float = cds.get(key, 0.0)
	if t < ready_at - CD_SLACK:
		return "cooldown"
	if rp.mana + MANA_SLACK < cost:
		return "mana"
	rp.mana = maxf(0.0, rp.mana - cost)
	cds[key] = maxf(t, ready_at) + cd
	_cds[id] = cds
	return ""


## Host: an aim from the network must start near that wizard.
func _check_aim(rp: RemotePlayer, origin: Vector3, dir: Vector3, point: Vector3) -> Dictionary:
	var o := origin
	var d := dir.normalized() if dir.is_finite() and dir.length() > 0.01 else rp.look_dir()
	if not o.is_finite() or o.distance_to(rp.eye()) > 6.0:
		o = rp.eye() + d * 0.6
	var p := point
	if not p.is_finite() or p.distance_to(o) > 250.0:
		p = o + d * 60.0
	return {origin = o, dir = d, point = p}


## Host: how far back to put the targets for a client's action.
func _rewind_times(r: float, view_e: float, view_p: float) -> Dictionary:
	var hn := host_time()
	var lim := maxf(hn - REWIND_MAX, hn - r * 0.5 - INTERP_MAX - 0.05)
	var te := clampf(view_e if is_finite(view_e) else hn, lim, hn)
	var tp := clampf(view_p if is_finite(view_p) else hn, lim, hn)
	return {te = te, tp = tp}


## Plays a spell of a joined wizard. lc = rewind times (host), ff = projectile catch-up.
func _play_cast(rp: RemotePlayer, spell: Dictionary, aim: Dictionary, ff: float, lc: Dictionary) -> Dictionary:
	var sp: Spells = g().spells
	var n0 := sp.projectiles.size()
	var b0 := sp.beams.size()
	rp.aim_override = {origin = aim.origin, dir = aim.dir, point = aim.point, target = null, fwd = aim.dir}
	rp.cast_anim(spell)
	var saved := _rewind(lc, rp) if not lc.is_empty() else []
	var hp0 := _hp_sum()
	sp.cast(rp, spell)
	if not saved.is_empty() and sp.has_method("_update_beam"):
		# the first tick of a new beam hits what the caster saw
		for b in sp.beams.slice(b0):
			if not sp.call("_update_beam", b, 0.0):
				sp.beams.erase(b)
	var dealt := hp0 - _hp_sum()
	# for the log: the target nearest the aim point, where it was seen and where it is now
	var near_then := INF
	var near_now := INF
	for sv in saved:
		if is_instance_valid(sv[0]):
			var dt_: float = aim.point.distance_to(sv[0].center())
			if dt_ < near_then:
				near_then = dt_
				near_now = aim.point.distance_to(sv[1] + (sv[0].center() - sv[0].global_position))
	var moved := _restore(saved)
	rp.aim_override = {}
	_fast_forward(sp.projectiles.slice(n0), ff)
	return {rewound = saved.size(), moved = moved, dealt = dealt, aim_then = near_then, aim_now = near_now}


func _hp_sum() -> float:
	var s := 0.0
	for a in g().actors:
		if is_instance_valid(a):
			s += a.hp + a.shield
	return s


## Host: put targets where the client saw them. Returns [[actor, real position], ...].
func _rewind(lc: Dictionary, caster: Actor) -> Array:
	var saved := []
	for a in g().actors:
		if a == caster or not is_instance_valid(a) or not a.alive:
			continue
		var p = null
		if a is RemotePlayer:
			if not a.track.empty():
				p = a.track.pos_at(lc.tp)
		else:
			p = _hist_pos(a, lc.tp if a == g().player else lc.te)
		if p == null:
			continue
		var d: float = (p as Vector3).distance_to(a.global_position)
		if d < 0.01 or d > 15.0:
			continue
		saved.append([a, a.global_position])
		a.global_position = p
	return saved


func _restore(saved: Array) -> float:
	var moved := 0.0
	for s in saved:
		if is_instance_valid(s[0]):
			moved = maxf(moved, (s[0].global_position as Vector3).distance_to(s[1]))
			s[0].global_position = s[1]
	return moved


## Flies new projectiles forward so they are where the caster sees them.
func _fast_forward(list: Array, ff: float) -> void:
	var sp: Spells = g().spells
	if ff <= 0.004 or list.is_empty() or not sp.has_method("_update_projectile"):
		return
	var steps := ceili(ff / (1.0 / 60.0))
	var dt := ff / steps
	for i in steps:
		for p in list:
			if not p.dead:
				sp.call("_update_projectile", p, dt)


## Clean a spell or enchantment from another computer. Returns {spell, via}.
## via: "cache", "server" (spell server /api/validate) or "fallback" (spell_rules.gd).
func validate(js: String, kind := "spell") -> Dictionary:
	var key := kind + js.md5_text()
	if _vcache.has(key):
		return {spell = _vcache[key], via = "cache"}
	var raw = JSON.parse_string(js)
	if not (raw is Dictionary):
		return {}
	var out := {}
	var via := "fallback"
	if now() > _server_down_until:
		var body := JSON.stringify({kind = kind, spell = raw}).to_utf8_buffer()
		var res: Dictionary = await g().net._request("/api/validate", HTTPClient.METHOD_POST,
			PackedStringArray(["Content-Type: application/json"]), body, VALIDATE_TIMEOUT)
		if res.get("spell") is Dictionary and not res.has("error"):
			out = res.spell
			via = "server"
		else:
			_server_down_until = now() + 20.0
			print("net: spell server did not check the spell (%s); using the built-in rules" % res.get("error", "?"))
	if out.is_empty():
		out = Rules.normalize_enchant(raw) if kind == "enchant" else Rules.normalize_spell(raw)
	if kind == "spell":
		# the id of its generated sounds (the files come by rsounds)
		if SpellSounds.valid_id(raw.get("soundId", "")):
			out.soundId = raw.soundId
		out = _sanitize(out)
	if _vcache.size() > 300:
		_vcache.clear()
	_vcache[key] = out
	return {spell = out, via = via}


# ================================================================ weapons and blows
## Weapon type and enchantment of the local wizard changed: tell the others.
func _check_weapon() -> void:
	var w: Dictionary = g().player.weapon
	var en = w.get("enchant")
	var ejs := JSON.stringify(en) if en is Dictionary else ""
	var sig: String = str(w.get("type", "staff")) + "|" + ejs.md5_text()
	if sig == _weapon_sig:
		return
	_weapon_sig = sig
	if is_host:
		_weapons[1] = [w.type, ejs]
		_to_all(&"rweapon_show", [1, w.type, ejs])
	elif ejs.length() < MAX_SPELL_JSON:
		rweapon.rpc_id(1, w.type, ejs)


@rpc("any_peer", "call_remote", "reliable")
func rweapon(type: String, ejs: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id) or not _allow(id, "weapon") or not Weapons.DATA.has(type) or ejs.length() > MAX_SPELL_JSON:
		return
	var clean := ""
	if ejs != "":
		var res: Dictionary = await validate(ejs, "enchant")
		if res.get("spell") is Dictionary:
			clean = JSON.stringify(res.spell)
	if not info.has(id):
		return
	_weapons[id] = [type, clean]
	_apply_weapon(id)
	diag.weapon_seen = {peer = id, type = type, color = _enchant_color(clean).to_html(false) if clean != "" else ""}
	if not diag.has("weapons"):
		diag.weapons = {}
	diag.weapons[id] = diag.weapon_seen
	print("net: %s now holds %s%s" % [info[id].name, type, (" (" + diag.weapon_seen.color + ")") if clean != "" else ""])
	for pid in info:
		if pid != 1 and pid != id:
			rweapon_show.rpc_id(pid, id, type, clean)


@rpc("authority", "call_remote", "reliable")
func rweapon_show(id: int, type: String, ejs: String) -> void:
	if not Weapons.DATA.has(type):
		return
	_weapons[id] = [type, ejs]
	_apply_weapon(id)
	diag.weapon_seen = {peer = id, type = type, color = _enchant_color(ejs).to_html(false) if ejs != "" else ""}
	if not diag.has("weapons"):
		diag.weapons = {}
	diag.weapons[id] = diag.weapon_seen
	print("net: %s now holds %s" % [info.get(id, {}).get("name", "?"), type])


static func _enchant_color(ejs: String) -> Color:
	var en = JSON.parse_string(ejs) if ejs != "" else null
	if en is Dictionary and en.get("colors") is Array and en.colors.size() > 0 and str(en.colors[0]).begins_with("#"):
		return Color(str(en.colors[0]))
	return Color(0, 0, 0, 0)


func _apply_weapon(id: int) -> void:
	var rp: RemotePlayer = peers.get(id)
	if rp == null or not is_instance_valid(rp) or not _weapons.has(id):
		return
	var w: Array = _weapons[id]
	var en = JSON.parse_string(w[1]) if w[1] != "" else null
	rp.set_weapon_state(w[0], en if en is Dictionary else null, _enchant_color(w[1]))


func _apply_weapons() -> void:
	for id in _weapons:
		_apply_weapon(id)


func _weapon_list() -> Array:
	var out := []
	var w: Dictionary = g().player.weapon
	var en = w.get("enchant")
	_weapons[1] = [w.get("type", "staff"), JSON.stringify(en) if en is Dictionary else ""]
	for id in _weapons:
		out.append([id, _weapons[id][0], _weapons[id][1]])
	return out


## The local player struck with the weapon.
func send_strike(_weapon: Dictionary) -> void:
	if not active or phase != "game":
		return
	var aim: Dictionary = g().player.get_aim(90.0)
	if is_host:
		_to_all(&"rstrike_show", [1, aim.origin, aim.dir, aim.point, 0.0])
	else:
		var vt := _view_times()
		rstrike.rpc_id(1, aim.origin, aim.dir, aim.point, vt[0], vt[1])


@rpc("any_peer", "call_remote", "reliable")
func rstrike(origin: Vector3, dir: Vector3, point: Vector3, view_e: float, view_p: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	var rp: RemotePlayer = peers.get(id)
	if not is_host or rp == null or not rp.alive or not _allow(id, "strike"):
		return
	var t := now()
	var d: Dictionary = Weapons.DATA.get(rp.weapon.type, Weapons.DATA.staff)
	if t < float(_strike_ready.get(id, 0.0)) - CD_SLACK:
		return # faster than the weapon allows
	# same rule as Player.attack(): the speed buff makes blows faster
	var cd := float(d.cooldown) / (1.0 + rp.buff("speed") * 0.5)
	var mo := g().spells.kinds.morph_of(rp)
	if mo and mo.has("claws"):
		cd *= 0.6
	_strike_ready[id] = maxf(t, float(_strike_ready.get(id, 0.0))) + cd * 0.8
	var aim := _check_aim(rp, origin, dir, point)
	var r := _peer_rtt(id)
	_play_strike(rp, aim, clampf(r * 0.5, 0.0, FF_MAX), _rewind_times(r, view_e, view_p))
	for pid in info:
		if pid != 1 and pid != id:
			rstrike_show.rpc_id(pid, id, aim.origin, aim.dir, aim.point, clampf(r * 0.5, 0.0, FF_MAX))


@rpc("authority", "call_remote", "reliable")
func rstrike_show(id: int, origin: Vector3, dir: Vector3, point: Vector3, ff: float) -> void:
	var rp: RemotePlayer = peers.get(id)
	if rp and is_instance_valid(rp):
		_play_strike(rp, {origin = origin, dir = dir.normalized(), point = point}, clampf(ff + rtt * 0.5, 0.0, FF_MAX), {})


func _play_strike(rp: RemotePlayer, aim: Dictionary, ff: float, lc: Dictionary) -> void:
	var sp: Spells = g().spells
	var n0 := sp.projectiles.size()
	rp.aim_override = {origin = aim.origin, dir = aim.dir, point = aim.point, target = null, fwd = aim.dir}
	rp.swing_anim()
	var saved := _rewind(lc, rp) if not lc.is_empty() else []
	Weapons.strike(rp, rp.weapon)
	g().spells.kinds.on_strike(rp)
	_restore(saved)
	rp.aim_override = {}
	_fast_forward(sp.projectiles.slice(n0), ff)


## The host's enemy cast a spell.
func send_enemy_cast(e: Enemy, spell: Dictionary, aim: Dictionary) -> void:
	if active and is_host and e.net_id > 0:
		_to_all(&"ecast", [e.net_id, JSON.stringify(spell), aim.origin, aim.dir, aim.point])


@rpc("authority", "call_remote", "reliable")
func ecast(id: int, spell_json: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	var ev = enemies.get(id)
	var spell = JSON.parse_string(spell_json)
	if ev == null or not is_instance_valid(ev) or not (spell is Dictionary):
		return
	var e: Enemy = ev
	spell = _sanitize(spell)
	if spell.is_empty():
		return
	_warm(spell_json, spell)
	var sp: Spells = g().spells
	var n0 := sp.projectiles.size()
	e.aim_override = {origin = origin, dir = dir, point = point, target = g().player}
	sp.cast(e, spell)
	e.aim_override = {}
	# the host made this spell half a ping ago: catch up
	_fast_forward(sp.projectiles.slice(n0), clampf(rtt * 0.5, 0.0, FF_MAX))


# ================================================================ enemies
## BOSS: an event of a boss's brain for the clients (the Archivist's counter page, whom he reads or grabs).
func send_boss_event(e: Enemy, what: String, data: String) -> void:
	if active and is_host and e.net_id > 0:
		_to_all(&"boss_event", [e.net_id, what, data])


@rpc("authority", "call_remote", "reliable")
func boss_event(id: int, what: String, data: String) -> void:
	var ev = enemies.get(id)
	if ev != null and is_instance_valid(ev) and ev.ai != null and ev.ai.has_method("net_event"):
		ev.ai.net_event(what, data)


## Host: a new enemy appears; give it a number and tell everyone.
func register_enemy(e: Enemy) -> void:
	if not (active and is_host):
		return
	e.net_id = _next_id
	_next_id += 1
	enemies[e.net_id] = e
	_to_all(&"espawn", [e.net_id, e.net_opts])


@rpc("authority", "call_remote", "reliable")
func espawn(id: int, opts: Dictionary) -> void:
	_spawn_enemy_local(id, opts)


func _spawn_enemy_local(id: int, opts: Dictionary) -> void:
	if enemies.has(id) or phase != "game":
		return
	var e := g().spawn_bot(opts)
	e.net_id = id
	enemies[id] = e
	g().spells.kinds.on_net_spawn(e, opts)


func enemy_removed(e: Enemy) -> void:
	if active and is_host and e.net_id > 0:
		enemies.erase(e.net_id)
		_to_all(&"egone", [e.net_id])


@rpc("authority", "call_remote", "reliable")
func egone(id: int) -> void:
	var ev = enemies.get(id)
	enemies.erase(id)
	_etracks.erase(id)
	if ev != null and is_instance_valid(ev):
		var e: Enemy = ev
		if e.alive and e.net_opts.get("summoned", false):
			# a summoned creature's time ran out
			g().spells.kinds.poof(e.center(), Color("9a6bff"))
		e.remove_me = true


# ================================================================ spell kinds (spell_kinds.gd, morph.gd)
## A morph ability of my wizard (horn charge, tentacle grab). The host checks the part and its
## cooldown and plays it (damage there); the others see it.
func send_ability(kind: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	if not active or phase != "game":
		return
	if is_host:
		_to_all(&"rability_show", [1, kind, origin, dir, point])
	else:
		rability.rpc_id(1, kind, origin, dir, point)


@rpc("any_peer", "call_remote", "reliable")
func rability(kind: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	var rp: RemotePlayer = peers.get(id)
	if not is_host or rp == null or not rp.alive or not _allow(id, "ability"):
		return
	var m := g().spells.kinds.morph_of(rp)
	if m == null or not m.can(kind) or not m.ability_ready(kind):
		return
	var aim := _check_aim(rp, origin, dir, point)
	if kind == "grab" and rp.center().distance_to(point) <= Morph.GRAB_RANGE + 3.0:
		aim.point = point
	aim.fwd = aim.dir
	m.run_ability(kind, aim)
	for pid in info:
		if pid != 1 and pid != id:
			rability_show.rpc_id(pid, id, kind, aim.origin, aim.dir, aim.point)


@rpc("authority", "call_remote", "reliable")
func rability_show(id: int, kind: String, origin: Vector3, dir: Vector3, point: Vector3) -> void:
	var rp: RemotePlayer = peers.get(id)
	if rp == null or not is_instance_valid(rp):
		return
	var m := g().spells.kinds.morph_of(rp)
	if m and m.can(kind):
		m.run_ability(kind, {origin = origin, dir = dir.normalized(), point = point, fwd = dir.normalized()})


## Host: a revive spell raises a fallen co-op wizard where it fell. False when it can't.
func revive(a: Actor, amount: float) -> bool:
	if not (active and is_host) or mode == "pvp" or a.alive:
		return false
	var pid: int = 1 if a == g().player else (a.peer_id if a is RemotePlayer else 0)
	if pid == 0:
		return false
	var found := false
	for r in _respawns.duplicate():
		if r.peer == pid:
			_respawns.erase(r)
			found = true
	if not found:
		return false
	var pos := a.global_position
	pos.y = maxf(pos.y, TD.height_at(pos.x, pos.z))
	_respawn_peer_at(pid, pos)
	var hp_k := clampf(0.3 + amount / 100.0, 0.3, 0.9)
	a.hp = a.max_hp * hp_k
	feed_all("✦ [b]%s[/b] was raised from the dead" % (my_name if pid == 1 else str(a.get("display_name"))))
	diag.revives = int(diag.get("revives", 0)) + 1
	return true


func _respawn_peer_at(pid: int, pos: Vector3) -> void:
	if pid == 1:
		g().respawn_local(pos)
		return
	var rp: RemotePlayer = peers.get(pid)
	if rp == null:
		return
	rp.alive = true
	rp.hp = rp.max_hp
	rp.statuses.clear()
	rp.global_position = pos
	rp.revive_look()
	respawn.rpc_id(pid, pos)


## Host: something of the spell kinds happened that only the host knows (a decoy burst).
func kinds_event(kind: String, pos: Vector3) -> void:
	if active and is_host:
		_to_all(&"rkinds_event", [kind, pos])


@rpc("authority", "call_remote", "reliable")
func rkinds_event(kind: String, pos: Vector3) -> void:
	g().spells.kinds.net_event(kind, pos)


# ---------------------------------------------------------------- decoys (spell_kinds.gd, decoy.gd)
## The host runs every decoy; the others get it built from these messages and follow its state.
const DECOY_SEND := 0.1
var _decoy_t := 0.0


## Host: a new decoy of caster (sent to everyone with its look).
func decoy_spawned(d: Decoy, caster: Actor) -> void:
	if not (active and is_host and phase == "game"):
		return
	_to_all(&"rdecoy", [d.net_id, _actor_key(caster), d.global_position, d.yaw, d.walk_dir, d.dur, d.color,
		Decoy.Look.to_net(d.look)])


@rpc("authority", "call_remote", "reliable")
func rdecoy(id: int, who: int, pos: Vector3, y: float, dir: Vector3, dur: float, color: Color, look: Dictionary) -> void:
	if phase != "game" or not pos.is_finite():
		return
	g().spells.kinds.net_decoy(id, _actor_of_key(who), pos, y, dir, clampf(dur, 1.0, 30.0), color, look)


## Host: a decoy broke (killed) or its time ended.
func decoy_end(id: int, killed: bool, dir: Vector3) -> void:
	if active and is_host and id > 0 and phase == "game":
		_to_all(&"rdecoy_end", [id, killed, dir])


@rpc("authority", "call_remote", "reliable")
func rdecoy_end(id: int, killed: bool, dir: Vector3) -> void:
	g().spells.kinds.net_decoy_end(id, killed, dir)


## Host: where the decoys are and what they do, ten times a second.
func _send_decoys(dt: float) -> void:
	_decoy_t -= dt
	if _decoy_t > 0.0:
		return
	_decoy_t = DECOY_SEND
	var list: Array = []
	for d in g().spells.kinds.decoys:
		if is_instance_valid(d) and d.alive and d.net_id > 0:
			list.append([d.net_id, d.global_position, d.yaw, d.velocity, d.casts, d.swings])
	if not list.is_empty():
		_to_all(&"rdecoys", [list])


@rpc("authority", "call_remote", "unreliable_ordered")
func rdecoys(list: Array) -> void:
	if phase == "game":
		g().spells.kinds.net_decoy_states(list)


## A caster as a number for the network: a player's peer id, or minus an enemy's net id (0 = unknown).
func _actor_key(a: Actor) -> int:
	if a == null or not is_instance_valid(a):
		return 0
	if a == g().player:
		return my_id()
	if a is RemotePlayer:
		return (a as RemotePlayer).peer_id
	if a is Enemy and (a as Enemy).net_id > 0:
		return -(a as Enemy).net_id
	return 0


func _actor_of_key(k: int) -> Actor:
	if k == 0:
		return null
	if k == my_id():
		return g().player
	if k > 0:
		var rp = peers.get(k)
		return rp if rp != null and is_instance_valid(rp) else null
	var ev = enemies.get(-k)
	return ev if ev != null and is_instance_valid(ev) else null


## Host: damage numbers and flinches for everyone.
func damage_fx(a: Actor, amount: float, color: Color) -> void:
	if not (active and is_host and phase == "game"):
		return
	var key := _key(a)
	if key != "":
		_to_all(&"dmgfx", [key, amount, color])


func _key(a: Actor) -> String:
	if a == g().player:
		return "p1"
	if a is RemotePlayer:
		return "p%d" % a.peer_id
	if a is Enemy and a.net_id > 0:
		return "e%d" % a.net_id
	return ""


@rpc("authority", "call_remote", "unreliable")
func dmgfx(key: String, amount: float, color: Color) -> void:
	var a: Actor = null
	var n := int(key.substr(1))
	if key.begins_with("e"):
		a = enemies.get(n)
	elif n == my_id():
		a = g().player
	else:
		a = peers.get(n)
	if a == null or not is_instance_valid(a):
		return
	g().ui.damage_number(a.center() + Vector3(0, 0.6, 0), amount, color, a)
	if a is Enemy or a is RemotePlayer:
		a.rig.hit(Vector3.ZERO, color)


# ================================================================ deaths and scores
func _source_name(src: Actor) -> String:
	if src == null or not is_instance_valid(src):
		return "mysterious forces"
	if src == g().player:
		return my_name
	if "display_name" in src:
		return src.display_name
	return "a foe"


## Host: a joined player's wizard fell.
func on_remote_death(rp: RemotePlayer, source: Actor) -> void:
	if not is_host:
		return
	if mode == "practice":
		# nobody dies in the practice yard
		rp.alive = true
		rp.hp = rp.max_hp
		rp.revive_look()
		return
	var who := _source_name(source)
	_credit(source)
	_trade_slain(rp.peer_id, source)   # spell trading (UX)
	if info.has(rp.peer_id):
		info[rp.peer_id].deaths = int(info[rp.peer_id].deaths) + 1
	you_died.rpc_id(rp.peer_id, who)
	feed_all("☠ [b]%s[/b] was slain by [b]%s[/b]" % [rp.display_name, who])
	_respawns.append({peer = rp.peer_id, t = RESPAWN})
	_send_roster()


## Host: the host's own wizard fell.
func on_local_death(source: Actor) -> void:
	if not is_host:
		return
	_credit(source)
	_trade_slain(1, source)   # spell trading (UX)
	if info.has(1):
		info[1].deaths = int(info[1].deaths) + 1
	feed_all("☠ [b]%s[/b] was slain by [b]%s[/b]" % [my_name, _source_name(source)])
	_respawns.append({peer = 1, t = RESPAWN})
	_send_roster()


func _credit(source: Actor) -> void:
	if (mode != "pvp" and mode != "ctf") or source == null or not is_instance_valid(source):   # CTF hook: kills count
		return
	var pid: int = 1 if source == g().player else (source.peer_id if source is RemotePlayer else 0)
	if pid > 0 and info.has(pid):
		info[pid].kills = int(info[pid].kills) + 1


func _respawn_peer(pid: int) -> void:
	var pos := _spawn_pos(pid)
	if pid == 1:
		g().respawn_local(pos)
		return
	var rp: RemotePlayer = peers.get(pid)
	if rp == null:
		return
	rp.alive = true
	rp.hp = rp.max_hp
	rp.mana = rp.max_mana
	rp.statuses.clear()
	rp.global_position = pos
	rp.revive_look()
	respawn.rpc_id(pid, pos)


@rpc("authority", "call_remote", "reliable")
func you_died(by: String) -> void:
	var p := g().player
	if not p.alive:
		return
	p.hp = 0.0
	p.alive = false
	p.statuses.clear()
	g().on_player_death_named(by)


@rpc("authority", "call_remote", "reliable")
func respawn(pos: Vector3) -> void:
	g().respawn_local(pos)


func feed_all(bb: String) -> void:
	g().ui.feed(bb)
	if active and is_host:
		_to_all(&"feed", [bb])


@rpc("authority", "call_remote", "reliable")
func feed(bb: String) -> void:
	g().ui.feed(bb)


## Top line of the HUD in PvP: the leaders.
func score_line() -> String:
	if mode != "pvp":
		return ""
	var rows := []
	for pid in info:
		rows.append([int(info[pid].kills), info[pid].name])
	rows.sort_custom(func(a, b): return a[0] > b[0])
	var s := ""
	for r in rows.slice(0, 4):
		s += "%s %d   " % [r[1], r[0]]
	return s


## Rows for the scoreboard: [name, kills, deaths, ping ms, is me], best first.
func score_rows() -> Array:
	var rows := []
	for pid in info:
		var r: Dictionary = info[pid]
		rows.append([r.name, int(r.kills), int(r.deaths), ping_ms(pid), pid == my_id()])
	rows.sort_custom(func(a, b): return a[1] > b[1] or (a[1] == b[1] and a[2] < b[2]))
	return rows


# ================================================================ size limits
## A spell from another computer: keep it small and well formed. (The host already
## clamped all numbers with validate(); this only cuts deep or huge trees.)
static func _sanitize(sp: Dictionary) -> Dictionary:
	var out := sp.duplicate()
	out.name = str(sp.get("name", "Spell")).left(60)
	out.element = str(sp.get("element", "arcane")).left(16)
	var cols = sp.get("colors", [])
	if not (cols is Array) or cols.size() < 2:
		cols = ["#c080ff", "#ffffff"]
	out.colors = [str(cols[0]) if str(cols[0]).begins_with("#") else "#ffffff", str(cols[1]) if str(cols[1]).begins_with("#") else "#ffffff"]
	# the look: element fields plus the custom layers / surface / form, checked again and size-capped
	var v = sp.get("vfx", {})
	out.vfx = Rules.norm_vfx(v)
	var x := Rules.norm_vfx_ext(v)
	if not x.is_empty() and JSON.stringify(x).length() <= MAX_VFX_JSON:
		out.vfx.merge(x, true)
	out.erase("sound")
	var snd = Rules.norm_sound(sp.get("sound"))
	if snd != null:
		out.sound = snd
	if not SpellSounds.valid_id(sp.get("soundId", "")):
		out.erase("soundId")
	out.erase("soundUrls")
	_castfx_clean(out, sp)   # CASTFX hook
	out.manaCost = float(sp.get("manaCost", 20))
	out.cooldown = float(sp.get("cooldown", 1))
	var budget := [60]
	out.effects = _clean_list(sp.get("effects", []), 0, budget)
	return out if not out.effects.is_empty() else {}


static func _clean_list(list, depth: int, budget: Array) -> Array:
	var res := []
	if not (list is Array) or depth > 4:
		return res
	for e in list.slice(0, 8):
		if not (e is Dictionary) or budget[0] <= 0:
			continue
		budget[0] -= 1
		var c := {}
		for k in e:
			var v = e[k]
			if v is Array and k in ["onHit", "onExpire", "fire"]:
				c[k] = _clean_list(v, depth + 1, budget)
			elif v is Array and k == "parts":
				# morph body parts: a few short words
				c[k] = v.slice(0, 3).filter(func(x) -> bool: return x is String).map(func(x) -> String: return str(x).left(20))
			elif v is String:
				c[k] = v.left(40)
			elif v is float or v is int or v is bool or v == null:
				c[k] = v
			elif v is Dictionary and k == "status":
				c[k] = {type = str(v.get("type", "")), duration = float(v.get("duration", 2)), strength = float(v.get("strength", 0.5))}
			elif v is Dictionary and k == "vfx":
				# a per-effect custom look
				var x := Rules.norm_vfx_ext(v)
				if not x.is_empty() and JSON.stringify(x).length() <= MAX_EFFECT_VFX_JSON:
					c[k] = x
		res.append(c)
	return res


# ================================================================ custom looks and sounds of spells
## Compiles the look of a spell from another computer once (no stutter at its next casts).
func _warm(js: String, spell: Dictionary) -> void:
	var key := js.md5_text()
	if _warmed.has(key):
		return
	if _warmed.size() > 200:
		_warmed.clear()
	_warmed[key] = true
	SpellLook.warm(spell, g().main)


## Sends the generated sound files of a spell once (the others cannot reach this spell server).
func _send_sounds(spell: Dictionary) -> void:
	var sid := SpellSounds.id_of(spell)
	if sid == "" or _sent_sounds.has(sid) or SpellSounds.I == null:
		return
	var blob: PackedByteArray = SpellSounds.I.pack_bytes(sid)
	if blob.is_empty():
		return   # not made or not downloaded yet: try again at the next cast
	_sent_sounds[sid] = true
	if is_host:
		_to_all(&"rsounds", [sid, blob])
	else:
		rsounds.rpc_id(1, sid, blob)


## The sound files of a spell (blob from SpellSounds.pack_bytes). Clients send to the host, which
## checks, keeps and forwards them; unpack_bytes validates every file.
@rpc("any_peer", "call_remote", "reliable")
func rsounds(sid: String, blob: PackedByteArray) -> void:
	var id := multiplayer.get_remote_sender_id()
	if SpellSounds.I == null or not SpellSounds.valid_id(sid) or blob.size() > SpellSounds.MAX_PACK + 64:
		return
	if is_host:
		if not info.has(id) or not _allow(id, "sounds") or int(_got_sounds.get(id, 0)) >= MAX_SOUND_IDS:
			return
		_got_sounds[id] = int(_got_sounds.get(id, 0)) + 1
		if SpellSounds.I.unpack_bytes(sid, blob).is_empty():
			return
		if not _sent_sounds.has(sid):
			_sent_sounds[sid] = true
			_to_all(&"rsounds", [sid, blob], id)
	elif id == 1:
		SpellSounds.I.unpack_bytes(sid, blob)


# ================================================================ time of day
## Host: the sky to one player (to = peer) or everybody (to = 0).
func _send_sky(to: int, instant: bool) -> void:
	_sky_t = SKY_EVERY
	var w = g().main.get("world") if g().main else null
	if not is_host or not active or w == null:
		return
	var args := [float(w.time_of_day), bool(w.get("_cycle")), float(w.get("_minutes_per_day")), g().time_choice, instant]
	if to > 0:
		callv(&"rpc_id", [to, &"sky"] + args)
	else:
		_to_all(&"sky", args)


## Host -> clients: the hour and the day/night cycle. instant on join, else the sky eases to it.
@rpc("authority", "call_remote", "reliable")
func sky(hour: float, cycle: bool, minutes_per_day: float, choice: String, instant: bool) -> void:
	_last_host_msg = now()
	var w = g().main.get("world") if g().main else null
	if w == null or not is_finite(hour) or not is_finite(minutes_per_day):
		return
	hour = fposmod(hour, 24.0)
	w.set_cycle(cycle, clampf(minutes_per_day, 1.0, 1440.0))
	var diff := absf(fposmod(hour - float(w.time_of_day) + 12.0, 24.0) - 12.0)
	if instant or diff > 0.02:
		w.set_time_of_day(hour, instant)
	if choice in Game.TIME_CHOICES:
		g().time_choice = choice
	g().ui.lobby_refresh()



# ================================================================ SHIP: the host serves its guests
## The host's choices (host panel, play_menu.gd): how many players and an optional password (a guest sends
## it with "auth" just before "hello").
## The host is the spell server of its match: guests send their new spells' words (relay_req) and their
## recorded speech (relay_speech_req) over the game connection; the host's game asks its own spell server
## (local_server.gd starts it) with the guest's player id, and sends back the answer. Per guest: rate limits
## and size limits here, and the server's own per-player limits. A spell that comes back is cleaned on the
## guest with the same rules as every spell (spell_rules.gd). Speech uses channel 2, so a long recording
## does not hold up the game messages.
const RELAY_FORGE := [0.0, 0.0]      # per guest: new spells per minute, burst (0 = no limit)
const RELAY_SPEECH := [40.0, 10.0]   # per guest: recordings per minute, burst
const RELAY_TIMEOUT := 150.0
const MAX_RELAY_PCM := 16000 * 2 * 15   # 15 s of speech
const MAX_HINTS := 4000
var max_players := MAX_PLAYERS
var password := ""
var join_password := ""     # guest: the password to send
var share_forge := true     # host: my guests forge and speak through my server
var host_forge := false     # guest: the host serves me
var _pw_ok := {}
var _relay_bucket := {}     # host: "peer:kind" -> [tokens, time]
var _relay_next := 1
var _relay_wait := {}       # guest: request id -> {kind, result}


## Hosting began: start this computer's spell server (the guests forge and speak through it) and answer
## LAN discovery. Tests that do not need a server (--mptest, --autotest, --no_server) skip it.
func _host_started(port: int) -> void:
	var a := OS.get_cmdline_user_args()
	if not ("--mptest" in a or "--autotest" in a or "--no_server" in a):
		load("res://scripts/local_server.gd").ensure(g()).start()
	load("res://scripts/lan.gd").ensure(g()).advertise(port)


@rpc("any_peer", "call_remote", "reliable")
func auth(pw: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if is_host and password != "" and pw.left(64) == password:
		_pw_ok[id] = true


@rpc("authority", "call_remote", "reliable")
func forge_offer(on: bool) -> void:
	host_forge = on


## Guest: does the host serve my spells and speech?
func can_relay() -> bool:
	return active and not is_host and host_forge and _connected()


## A guest's id for the host's server (its own books and limits): its saved player id, else one per peer.
static func _guest_pid(pid: String, peer: int) -> String:
	var ok := pid.length() >= 16 and pid.length() <= 32
	for ch in pid:
		ok = ok and "0123456789abcdef".contains(ch)
	return pid if ok else "%016x" % peer


func _relay_allow(id: int, kind: String, lim: Array) -> bool:
	if float(lim[0]) <= 0.0:
		return true   # no limit
	var t := now()
	var key := "%d:%s" % [id, kind]
	var b: Array = _relay_bucket.get(key, [float(lim[1]), t])
	b[0] = minf(float(lim[1]), float(b[0]) + (t - float(b[1])) * float(lim[0]) / 60.0)
	b[1] = t
	var ok := float(b[0]) >= 1.0
	if ok:
		b[0] = float(b[0]) - 1.0
	_relay_bucket[key] = b
	return ok


func _relay_start(kind: String) -> int:
	var rid := _relay_next
	_relay_next += 1
	_relay_wait[rid] = {kind = kind}
	return rid


func _relay_result(rid: int) -> Dictionary:
	var t0 := now()
	while not _relay_wait[rid].has("result") and now() - t0 < RELAY_TIMEOUT and can_relay():
		await get_tree().process_frame
	var r: Dictionary = _relay_wait[rid].get("result", {error = "The host did not answer."})
	_relay_wait.erase(rid)
	return r


## Guest: forge through the host. Returns {spell, source, ms} like the server, or {error}.
func relay_forge(words: String, kind := "spell") -> Dictionary:
	var rid := _relay_start(kind)
	var t0 := now()
	relay_req.rpc_id(1, rid, words.left(240), kind, g().net.player_id)
	var r: Dictionary = await _relay_result(rid)
	if r.has("spell"):
		r.ms = int((now() - t0) * 1000.0)
	return r


## Guest: speech-to-text through the host. path = "/api/transcribe?hints=...". Returns {text} or {error}.
func relay_speech(path: String, pcm: PackedByteArray) -> Dictionary:
	if pcm.size() > MAX_RELAY_PCM:
		pcm = pcm.slice(0, MAX_RELAY_PCM)
	var q := path.get_slice("?", 1) if "?" in path else ""
	var rid := _relay_start("speech")
	relay_speech_req.rpc_id(1, rid, q.left(MAX_HINTS), pcm, g().net.player_id)
	return await _relay_result(rid)


@rpc("any_peer", "call_remote", "reliable")
func relay_req(rid: int, words: String, kind: String, pid: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id):
		return
	if not share_forge:
		relay_done.rpc_id(id, rid, "", "The host does not share its forge.")
		return
	if words.strip_edges() == "" or words.length() > 240 or not kind in ["spell", "enchant"]:
		relay_done.rpc_id(id, rid, "", "Bad forge request.")
		return
	if not _relay_allow(id, "forge", RELAY_FORGE):
		relay_done.rpc_id(id, rid, "", "Too many new spells: wait a moment.")
		return
	print("net: forging \"%s\" for %s on this host" % [words, info[id].name])
	var res: Dictionary = await g().net.post_json("/api/enchant" if kind == "enchant" else "/api/spell", {incantation = words},
		180.0, _guest_pid(pid, id))
	if not info.has(id):
		return
	if res.get("spell") is Dictionary:
		var js := JSON.stringify({spell = res.spell, source = res.get("source", "claude"), error = res.get("error", "")})
		if js.length() <= MAX_SPELL_JSON * 2:
			diag.relayed = int(diag.get("relayed", 0)) + 1
			relay_done.rpc_id(id, rid, js, "")
			return
	relay_done.rpc_id(id, rid, "", "The host's spell server is not working (%s)." % String(res.get("error", "?")).left(100))


@rpc("authority", "call_remote", "reliable")
func relay_done(rid: int, js: String, err: String) -> void:
	if not _relay_wait.has(rid):
		return
	var kind: String = _relay_wait[rid].kind
	var d = JSON.parse_string(js) if js != "" and js.length() <= MAX_SPELL_JSON * 2 else null
	if d is Dictionary and d.get("spell") is Dictionary:
		var sp: Dictionary = Rules.normalize_enchant(d.spell) if kind == "enchant" else Rules.normalize_spell(d.spell)
		var out := {spell = sp, source = String(d.get("source", "claude"))}
		if String(d.get("error", "")) != "":
			out.error = String(d.error).left(200)
		_relay_wait[rid].result = out
	else:
		_relay_wait[rid].result = {error = err if err != "" else "The host sent no spell."}


@rpc("any_peer", "call_remote", "reliable", 2)
func relay_speech_req(rid: int, query: String, pcm: PackedByteArray, pid: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or not info.has(id):
		return
	if not share_forge or pcm.size() > MAX_RELAY_PCM or query.length() > MAX_HINTS:
		relay_heard.rpc_id(id, rid, "", "The host does not take this recording.")
		return
	if not _relay_allow(id, "speech", RELAY_SPEECH):
		relay_heard.rpc_id(id, rid, "", "Too many recordings: wait a moment.")
		return
	var path := "/api/transcribe" + ("?" + query if query != "" else "")
	var res: Dictionary = await g().net.post_bytes(path, pcm, 90.0, _guest_pid(pid, id))
	if info.has(id):
		relay_heard.rpc_id(id, rid, String(res.get("text", "")).left(500), String(res.get("error", "")).left(200))


@rpc("authority", "call_remote", "reliable", 2)
func relay_heard(rid: int, text: String, err: String) -> void:
	if _relay_wait.has(rid):
		_relay_wait[rid].result = {error = err} if err != "" else {text = text}


# ================================================================ spell trading (UX, see spell_trade.gd)
## Host: the last forged spell of each wizard, for torn pages.
func _trade_cast(pid: int, spell: Dictionary) -> void:
	if pid != 1:
		BossLedger.note(pid, spell)   # BOSS: the Archivist reads what the joined wizards cast
	var t: SpellTrade = get_node_or_null("Trade")
	if t:
		t.note_cast(pid, spell)


## Host, PvP: a wizard fell to another wizard; the winner may tear a page from the loser's book.
func _trade_slain(victim: int, source: Actor) -> void:
	var t: SpellTrade = get_node_or_null("Trade")
	if t and mode == "pvp":
		t.wizard_slain(victim, t.pid_of(source))


# ================================================================ SETTINGS: spoken spell words (subtitles)
## The words a wizard spoke for a spell (what its speech-to-text heard for a forge or a cast by name)
## go to the others, who show them as a subtitle with the speaker's name (subtitles.gd, on by default).
## Proximity voice chat is not transcribed. The host relays (same rate limit as the chat).
func send_words(text: String) -> void:
	var t := Subtitles.clean(text)
	if t == "" or not active or phase != "game":
		return
	if is_host:
		_words_out(1, t)
	else:
		words_up.rpc_id(1, t)


@rpc("any_peer", "call_remote", "reliable")
func words_up(text: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or phase != "game" or not info.has(id) or not _allow(id, "chat"):
		return
	var t := Subtitles.clean(text.left(Subtitles.MAX_CHARS * 2))
	if t != "":
		_words_out(id, t)


func _words_out(id: int, t: String) -> void:
	for pid in info:
		if pid != 1 and pid != id:
			words_line.rpc_id(pid, id, t)
	if id != 1:
		words_line(id, t)


## Host -> everyone else: wizard id said these words. (Tests call it directly.)
@rpc("authority", "call_remote", "reliable")
func words_line(id: int, text: String) -> void:
	if id == my_id() or Subtitles.I == null:
		return
	Subtitles.I.say(String(info.get(id, {}).get("name", "A wizard")), text)


# ---------------------------------------------------------------- world changes (world_react.gd)
## The host decides what burns, freezes and rises; the others get each change and, when they join
## during a match, the whole state once (after "welcome", on the same reliable channel).
const MAX_WORLD_EVENTS := 400


func world_events(list: Array) -> void:
	if active and is_host and phase == "game" and not list.is_empty():
		_to_all(&"rworld", [list])


@rpc("authority", "call_remote", "reliable")
func rworld(list: Array) -> void:
	if phase == "game" and list.size() <= MAX_WORLD_EVENTS:
		g().spells.world.net_apply(list)


func _send_world(id: int) -> void:
	rworld_full.rpc_id(id, g().spells.world.pack())


@rpc("authority", "call_remote", "reliable")
func rworld_full(st: Dictionary) -> void:
	if phase == "game":
		g().spells.world.unpack(st)


# ================================================================ CASTFX: a wizard waiting for the forge (forge_motes.gd)
## The forge-wait state of each wizard ("start" with the element guessed from the words, then "bind" with the
## spell's color or "fail"), so the others see motes gather at that wizard's staff before a new spell comes.
const FORGING_STATES := ["start", "bind", "fail"]
var _forging_t := {}         # host: peer -> [tokens, last time] (at most a few per second)


## My wizard's forge state changed (ForgeMotes of the local player calls this).
func send_forging(st: String, kind: String, c: Color) -> void:
	if not active or phase != "game" or dedicated:
		return
	if is_host:
		_to_all(&"rforging_show", [1, st, kind, c])
	else:
		rforging.rpc_id(1, st, kind, c)


@rpc("any_peer", "call_remote", "reliable")
func rforging(st: String, kind: String, c: Color) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_host or phase != "game" or not peers.has(id) or not _forging_ok(id):
		return
	if not FORGING_STATES.has(st):
		return
	var k := ElementGuess.clean(kind)
	var col := Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0)
	_show_forging(id, st, k, col)
	for pid in info:
		if pid != 1 and pid != id:
			rforging_show.rpc_id(pid, id, st, k, col)


@rpc("authority", "call_remote", "reliable")
func rforging_show(id: int, st: String, kind: String, c: Color) -> void:
	if FORGING_STATES.has(st):
		_show_forging(id, st, ElementGuess.clean(kind), Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0))


func _show_forging(id: int, st: String, kind: String, c: Color) -> void:
	var rp: RemotePlayer = peers.get(id)
	if rp == null or not is_instance_valid(rp):
		return
	var m := ForgeMotes.of(rp)
	match st:
		"start":
			m.begin(kind)
		"bind":
			m.bind(c)
		"fail":
			m.fail()


func _forging_ok(id: int) -> bool:
	var t := now()
	var b: Array = _forging_t.get(id, [6.0, t])
	b[0] = minf(6.0, float(b[0]) + (t - float(b[1])) * 2.0)
	b[1] = t
	_forging_t[id] = b
	if float(b[0]) < 1.0:
		return false
	b[0] = float(b[0]) - 1.0
	return true


## A spell from another computer: its cast animation, cleaned again (see _sanitize).
static func _castfx_clean(out: Dictionary, sp: Dictionary) -> void:
	out.erase("cast_anim")
	var ca = Rules.norm_cast_anim(sp.get("cast_anim"))
	if ca != null:
		out.cast_anim = ca


# ================================================================ SPELLS3: grab (telekinesis, grab.gd)
## Host: the actor a grab took (null = none), so every computer draws the tether to the same body.
func grab_target(caster: Actor, target: Actor, _serial: int) -> void:
	if active and is_host and phase == "game":
		_to_all(&"rgrab_target", [_actor_key(caster), _actor_key(target)])


@rpc("authority", "call_remote", "reliable")
func rgrab_target(ck: int, tk: int) -> void:
	if phase == "game":
		g().spells.grab.net_target(_actor_of_key(ck), _actor_of_key(tk))


## Host: a joined player is held by a grab: its own computer steers it toward goal (sent while it lasts).
func grab_hold_peer(peer: int, goal: Vector3, gain: float, vmax: float, left: float) -> void:
	if active and is_host and peers.has(peer) and phase == "game":
		rgrab_me.rpc_id(peer, goal, gain, vmax, left)


@rpc("authority", "call_remote", "unreliable_ordered")
func rgrab_me(goal: Vector3, gain: float, vmax: float, left: float) -> void:
	if phase == "game" and goal.is_finite() and is_finite(gain) and is_finite(vmax) and is_finite(left):
		g().spells.grab.held_by_host(goal, clampf(gain, 0.0, 20.0), clampf(vmax, 0.0, 30.0), clampf(left, 0.0, 1.0))


## Host: the grab let go of a joined player (v: the throw, zero = dropped).
func grab_free_peer(peer: int, v: Vector3) -> void:
	if active and is_host and peers.has(peer) and phase == "game":
		rgrab_free.rpc_id(peer, v)


@rpc("authority", "call_remote", "reliable")
func rgrab_free(v: Vector3) -> void:
	if phase == "game":
		g().spells.grab.freed_by_host(v.limit_length(45.0) if v.is_finite() else Vector3.ZERO)
