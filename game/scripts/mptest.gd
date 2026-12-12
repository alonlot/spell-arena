extends Node
## Two-process network test. Run the host first, then the client (see README, Tests):
##   godot --headless --path . -- --host coop --mptest host
##   godot --headless --path . -- --join 127.0.0.1 --mptest client
## (--host pvp / practice work the same; --port N on the client to go through a lag proxy,
## see tools/udp_lag.py.) It checks: lobby ready and start, RTT, a client spell checked by the
## host (a far too strong one must come out clamped, and a second one too soon is refused),
## lag compensated hits, the weapon each side sees on the other, chat both ways.
## Each side prints MPTEST lines, then "MPTEST <role> PASS" or "MPTEST <role> FAIL: ...".

const CHEAT := {
	"name": "Cheat Nova", "element": "fire", "manaCost": 1, "cooldown": 0,
	"vfx": {"intensity": 50, "glow": 99, "trail": "sparks", "label": "a string that is far too long for a look field"},
	"effects": [
		{"type": "explosion", "at": "aim", "radius": 60, "damage": 9999, "knockback": 0},
		{"type": "projectile", "count": 500, "damage": 1000, "speed": 999, "size": 9, "lifetime": 99},
	],
}
const PINPOINT := {"name": "Pinpoint", "element": "arcane", "manaCost": 5, "cooldown": 0.4,
	"effects": [{"type": "explosion", "at": "aim", "radius": 0.5, "damage": 6, "knockback": 0}]}
const DART := {"name": "Quick Dart", "element": "lightning", "manaCost": 5, "cooldown": 0.4,
	"effects": [{"type": "projectile", "speed": 60, "size": 0.3, "damage": 4, "knockback": 0}]}

var role := ""
var t := 0.0
var gt := -1.0          # time since the match started
var step := 0
var forced := false
var had_peer := false
var gone_t := -1.0
var target: Actor = null
var spot := Vector3.ZERO
var rtt_seen := 0


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--mptest") + 1]
	if role in ["dhost", "dclient"]:   # dungeons: see dungeon_mptest.gd
		add_child(load("res://scripts/dungeon_mptest.gd").new())
		set_physics_process(false)
		return
	if role == "badver":
		Game.I.mp.version = "an-old-version"


func _physics_process(dt: float) -> void:
	t += dt
	var g: Game = Game.I
	var mp: MP = g.mp
	if mp.phase == "game":
		if gt < 0.0:
			gt = 0.0
			print("MPTEST %s match started: mode %s, %d players" % [role, mp.mode, mp.info.size()])
		gt += dt
	match role:
		"host": _host(dt, g, mp)
		"client": _client(dt, g, mp)
		"hostkick": _hostkick(g, mp)
		_: _idle(g, mp)


# ---------------------------------------------------------------- robustness roles
## "--mptest hostkick": wait for two guests, kick the newest, then close the game.
var _kick_t := -1.0
func _hostkick(g: Game, mp: MP) -> void:
	if _kick_t < 0.0 and mp.info.size() >= 3:
		_kick_t = t
		var names := []
		for id in mp.info:
			names.append(mp.info[id].name)
		print("MPTEST hostkick players: ", names)
		var ids := mp.info.keys()
		ids.sort()
		mp.kick(ids[-1])
	if _kick_t > 0.0 and t > _kick_t + 4.0 and mp.active:
		print("MPTEST hostkick players after kick: ", mp.info.size(), "; now leaving")
		g.to_menu()
	if (_kick_t > 0.0 and t > _kick_t + 6.0) or t > 90.0:
		get_tree().quit()


## "--mptest idle" or "badver": join, print the name the host gave, wait for the menu.
var _was_in := false
func _idle(g: Game, mp: MP) -> void:
	if mp.phase == "lobby" and not _was_in:
		_was_in = true
		print("MPTEST %s in the lobby as %s" % [role, mp.my_name])
	if mp.phase == "game" and not _was_in:
		_was_in = true
		_kick_t = t
		print("MPTEST %s joined a running match (%s) as %s" % [role, mp.mode, mp.my_name])
	if _kick_t > 0.0 and t > _kick_t + 8.0 and mp.active:
		var en := 0
		for e in mp.enemies.values():
			en += 1 if is_instance_valid(e) else 0
		print("MPTEST %s late join sees %d wizards, %d enemies, wave %d, weapons %s" % [role, mp.peers.size(), en, g.wave,
			mp.peers.values().map(func(rp): return rp.weapon_type)])
		get_tree().quit()
	if (_was_in or t > 3.0) and g.state == "menu" and not mp.active:
		print("MPTEST %s back in the menu: %s" % [role, g.ui.status_label.text])
		get_tree().quit()
	if t > 90.0:
		print("MPTEST %s timeout" % role)
		get_tree().quit()


# ---------------------------------------------------------------- host
func _host(_dt: float, g: Game, mp: MP) -> void:
	if mp.phase == "lobby":
		if mp.info.size() >= 2 and mp.all_ready():
			print("MPTEST host lobby: everyone is ready, starting")
			mp.start_match(false)
		elif t > 70.0 and mp.info.size() >= 2:
			forced = true
			mp.start_match(true)
		return
	if mp.phase != "game":
		return
	# nobody dies during the test (in PvP the host's wizard is the target, so no invuln there)
	if mp.mode != "pvp":
		g.player.invuln = 1.0
	if g.player.alive:
		g.player.hp = maxf(g.player.hp, g.player.max_hp * 0.6)
	for rp in mp.peers.values():
		rp.invuln = 1.0
	if mp.peers.size() > 0:
		had_peer = true
		for id in mp.info:
			if id != 1:
				rtt_seen = maxi(rtt_seen, mp.ping_ms(id))
	if mp.mode == "pvp":
		# walk in a circle (4 m/s), so a hit needs lag compensation
		if spot == Vector3.ZERO:
			spot = g.player.global_position
		var a := gt * 1.0
		g.player.global_position = spot + Vector3(cos(a) * 4.0, 0.0, sin(a) * 4.0)
		g.player.velocity = Vector3(-sin(a) * 4.0, 0.0, cos(a) * 4.0)
	if step == 0 and gt > 3.0:
		step = 1
		mp.say("hello from host")
		g.player.set_weapon({type = "hammer", enchant = {name = "Ember Edge", colors = ["#ff7020", "#ffd080"],
			onHit = [{type = "explosion", radius = 1.5, damage = 5}]}})
	if had_peer and mp.peers.is_empty() and gone_t < 0.0:
		gone_t = t
	if (gone_t > 0.0 and t > gone_t + 2.0) or t > 170.0:
		_host_report(mp)
		get_tree().quit()


func _host_report(mp: MP) -> void:
	var fails := []
	if forced or gt < 0.0:
		fails.append("lobby")
	print("MPTEST host measured the client's rtt: %d ms" % rtt_seen)
	if rtt_seen <= 0:
		fails.append("rtt")
	var casts: Array = mp.diag.get("casts", [])
	var cheat = null
	var pin = null
	var dart = null
	for c in casts:
		match c.name:
			"Cheat Nova": cheat = c
			"Pinpoint": pin = c
			"Quick Dart": dart = c
	if cheat == null:
		fails.append("validate (no Cheat Nova arrived)")
	else:
		var sp: Dictionary = cheat.spell
		var ex: Dictionary = sp.effects[0]
		var pr: Dictionary = sp.effects[1]
		print("MPTEST host validated Cheat Nova via %s: explosion radius %.1f damage %.1f, projectiles %d x %.1f speed %.0f size %.1f, mana %d cooldown %.1f power %d, vfx %s" % [
			cheat.via, ex.radius, ex.damage, pr.count, pr.damage, pr.speed, pr.size, sp.manaCost, sp.cooldown, sp.get("power", 0), sp.vfx])
		var ok: bool = ex.radius <= 14.0 and ex.damage <= 80.0 and pr.count <= 24 and pr.damage <= 60.0 and pr.speed <= 90.0 \
			and pr.size <= 3.0 and sp.cooldown >= 1.0 and sp.manaCost >= 50 and float(sp.vfx.intensity) <= 2.0 \
			and float(sp.vfx.get("glow", 0.0)) <= 2.0 and String(sp.vfx.get("label", "")).length() <= 24
		if not ok:
			fails.append("clamp")
	print("MPTEST host refused casts: ", mp.diag.get("denied", 0))
	if int(mp.diag.get("denied", 0)) < 1:
		fails.append("cooldown check")
	if pin == null:
		fails.append("lag comp (no Pinpoint)")
	else:
		print("MPTEST host lag comp Pinpoint: rewind %d ms, %d targets moved back up to %.2f m, damage at once %.1f; aim point to target center: %.2f m as seen, %.2f m now" % [
			pin.rewind_ms, pin.rewound, pin.moved, pin.dealt, pin.aim_then, pin.aim_now])
		if pin.dealt <= 0.0 or pin.rewind_ms <= 0:
			fails.append("lag comp hit")
	if dart == null:
		fails.append("fast-forward (no Quick Dart)")
	else:
		print("MPTEST host Quick Dart flown forward %d ms" % dart.ff_ms)
		if dart.ff_ms <= 0:
			fails.append("fast-forward")
	var seen := false
	for ws in mp.diag.get("weapons", {}).values():
		print("MPTEST host sees a client's weapon: ", ws)
		seen = seen or (ws.type == "axe" and ws.color == "40c0ff")
	if not seen:
		fails.append("remote weapon")
	var heard := false
	for l in mp.chat_log:
		heard = heard or "hello from client" in l
	print("MPTEST host chat from client: ", heard)
	if not heard:
		fails.append("chat")
	print("MPTEST host rate limit drops: ", mp.diag.get("rate_drops", 0))
	print("MPTEST host %s" % ("PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)))


# ---------------------------------------------------------------- client
func _client(_dt: float, g: Game, mp: MP) -> void:
	if mp.phase == "lobby" and step == 0 and t > 1.0:
		step = 1
		print("MPTEST client in the lobby with ", mp.info.size(), " players; ready")
		mp.set_ready(true)
	if mp.phase != "game":
		if t > 90.0:
			print("MPTEST client FAIL: no match")
			get_tree().quit()
		return
	var wait := 9.0 if mp.mode == "coop" else 3.0
	if step < 2 and gt > 2.0:
		step = 2
		mp.say("hello from client")
		g.player.set_weapon({type = "axe", enchant = {name = "Frost Bite", colors = ["#40c0ff", "#ffffff"],
			onHit = [{type = "explosion", radius = 1.5, damage = 5, status = {type = "slow", duration = 9, strength = 3}}]}})
	if step == 2 and gt > wait:
		target = _pick_target(mp)
		if target == null:
			if gt > 40.0:
				print("MPTEST client FAIL: nothing to aim at")
				get_tree().quit()
			return
		step = 3
		# stand 8 m from the target and give the host a moment to see us there
		var off := Vector3(0, 0, 8)
		g.player.global_position = target.global_position + off
		g.player.velocity = Vector3.ZERO
	if step == 3 and gt > wait + 1.5:
		step = 4
		if not is_instance_valid(target) or not target.alive:
			target = _pick_target(mp)
		if target:
			print("MPTEST client aims at %s (moving %.1f m/s)" % [target.display_name, Vector2(target.velocity.x, target.velocity.z).length()])
			_cast(g, PINPOINT, target.center())
	if step == 4 and gt > wait + 2.2:
		step = 5
		if is_instance_valid(target):
			_cast(g, DART, target.center())
	if step == 5 and gt > wait + 3.0:
		step = 6
		_cast(g, CHEAT, g.player.global_position + Vector3(0, 0, -10))
		_cast(g, CHEAT, g.player.global_position + Vector3(0, 0, -10))
	if step == 6 and gt > wait + 6.0:
		step = 7
		_client_report(mp)
		get_tree().quit()


func _pick_target(mp: MP) -> Actor:
	if mp.mode == "pvp":
		return mp.peers.get(1)
	var best: Actor = null
	for e in mp.enemies.values():
		if is_instance_valid(e) and e.alive and (best == null or e.global_position.distance_to(Game.I.player.global_position) < best.global_position.distance_to(Game.I.player.global_position)):
			best = e
	return best


## Send a spell aimed exactly at a point (as the player would see it), through the network path.
func _cast(g: Game, spell: Dictionary, point: Vector3) -> void:
	var o := g.player.eye()
	g.mp.send_cast(spell, {origin = o, dir = (point - o).normalized(), point = point})


func _client_report(mp: MP) -> void:
	var fails := []
	print("MPTEST client rtt %d ms, clock synced %s, enemy draw delay %d ms" % [int(mp.rtt * 1000.0), mp._clock_ok, int(mp._snap_clock.delay * 1000.0)])
	for rp in mp.peers.values():
		print("MPTEST client sees %s at %s, draw delay %d ms" % [rp.display_name, rp.global_position.snapped(Vector3.ONE * 0.1), int(rp.track.delay * 1000.0)])
	if mp.rtt <= 0.0 or not mp._clock_ok:
		fails.append("rtt")
	print("MPTEST client refused casts: ", mp.diag.get("denied", 0))
	if int(mp.diag.get("denied", 0)) < 1:
		fails.append("cooldown refusal")
	var ws: Dictionary = mp.diag.get("weapons", {}).get(1, {})
	print("MPTEST client sees the host's weapon: ", ws)
	if ws.get("type", "") != "hammer" or ws.get("color", "") != "ff7020":
		fails.append("remote weapon")
	var heard := false
	for l in mp.chat_log:
		heard = heard or "hello from host" in l
	print("MPTEST client chat from host: ", heard)
	if not heard:
		fails.append("chat")
	print("MPTEST client %s" % ("PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)))
