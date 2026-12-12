extends Node
## Two-process network test. Run the host first, then the client (see README, Tests):
##   godot --headless --path . -- --host coop --mptest host
##   godot --headless --path . -- --join 127.0.0.1 --mptest client
## (--host pvp / practice work the same; --port N on the client to go through a lag proxy,
## see tools/udp_lag.py.) It checks: lobby ready and start, RTT, a client spell checked by the
## host (a far too strong one must come out clamped, and a second one too soon is refused),
## lag compensated hits, the weapon each side sees on the other, chat both ways, and the newer spell
## kinds on both sides: a barrier, a morph (wings, tail, horns, and a horn charge sent to the host),
## summoned creatures (made by the host, on the caster's team) and a decoy (run by the host, which sends it to
## the others: the client's copy must follow the host's state).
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

const Rules := preload("res://scripts/spell_rules.gd")
const K_GUARD := {"name": "Tholus Probatio", "element": "holy", "colors": ["#ffe9a0", "#ffffff"], "effects": [
	{"type": "barrier", "shape": "dome", "at": "self", "radius": 3, "duration": 6, "hp": 100},
	{"type": "morph", "parts": ["wings", "scorpion_tail", "horns"], "duration": 12}]}
const K_SUMMON := {"name": "Ossa Probatio", "element": "death", "colors": ["#c0ffb0", "#40ff60"], "effects": [
	{"type": "summon", "kind": "creature", "creature": "skeleton", "count": 2, "duration": 10, "level": 1, "at": "self"}]}
const K_DECOY := {"name": "Imago Probatio", "element": "arcane", "colors": ["#a070ff", "#ffffff"], "effects": [
	{"type": "illusion", "kind": "decoy", "count": 1, "duration": 6}]}
const K_REVIVE := {"name": "Surge Probatio", "element": "holy", "colors": ["#fff0a0", "#ffffff"], "effects": [
	{"type": "support", "kind": "revive", "target": "allies", "amount": 40}]}
const K_HOST := {"name": "Alae Hospitis", "element": "fire", "colors": ["#ff6020", "#ffd060"], "effects": [
	{"type": "morph", "parts": ["wings", "claws"], "duration": 12},
	{"type": "barrier", "shape": "bubble", "at": "self", "duration": 6, "hp": 100}]}

var role := ""
var kseen := {}         # what this side saw of the spell kinds (remote = the other computer's)
var killing := false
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
	if role in ["host", "client"]:
		add_child(load("res://scripts/trade_mptest.gd").new())   # spell trading checks (UX)


func _physics_process(dt: float) -> void:
	t += dt
	var g: Game = Game.I
	var mp: MP = g.mp
	if mp.phase == "game":
		if gt < 0.0:
			gt = 0.0
			print("MPTEST %s match started: mode %s, %d players" % [role, mp.mode, mp.info.size()])
		gt += dt
		_watch_kinds(g)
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
		rp.invuln = 0.0 if killing else 1.0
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
	if step == 1 and gt > 12.0:
		step = 2
		g.player.mana = g.player.max_mana
		var ok := g.cast_spell(Rules.normalize_spell(K_HOST))
		print("MPTEST host casts its morph and bubble: ", ok)
	# co-op: the client falls, the host raises it with a revive spell (well before the normal respawn)
	if mp.mode == "coop" and step == 2 and gt > 20.0:
		step = 3
		killing = true
		for rp in mp.peers.values():
			rp.invuln = 0.0
			rp.take_damage(9999.0, null)
			print("MPTEST host strikes the client down: alive ", rp.alive)
		killing = false
	if step == 3 and gt > 21.0:
		step = 4
		g.player.mana = g.player.max_mana
		g.player.cooldowns.clear()
		print("MPTEST host casts a revive: ", g.cast_spell(Rules.normalize_spell(K_REVIVE)))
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
	fails.append_array(_kinds_report("host", true))
	fails.append_array(_trade_report())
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
		g.player.mana = g.player.max_mana
		print("MPTEST client casts barrier + morph: ", g.cast_spell(Rules.normalize_spell(K_GUARD)))
	if step == 7 and gt > wait + 7.5:
		step = 8
		var m := g.spells.kinds.morph_of(g.player)
		print("MPTEST client horn charge: ", m != null and m.try_attack(true))
		g.player.mana = g.player.max_mana
		print("MPTEST client casts a summon: ", g.cast_spell(Rules.normalize_spell(K_SUMMON)))
	if step == 8 and gt > wait + 9.0:
		step = 9
		g.player.mana = g.player.max_mana
		print("MPTEST client casts a decoy: ", g.cast_spell(Rules.normalize_spell(K_DECOY)))
	if step == 9 and gt > wait + 15.0:
		step = 10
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
	fails.append_array(_kinds_report("client", false))
	fails.append_array(_trade_report())
	print("MPTEST client %s" % ("PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)))


# ---------------------------------------------------------------- spell kinds
func _watch_kinds(g: Game) -> void:
	var k: SpellKinds = g.spells.kinds
	for b in k.barriers:
		if not is_instance_valid(b.ctx.caster):
			continue
		var who := "remote" if b.ctx.caster is RemotePlayer else "local"
		kseen["barrier_" + who] = b.shape
	for key in k.morphs:
		var m: Morph = k.morphs[key]
		if not is_instance_valid(m.actor) or not is_instance_valid(m.root):
			continue
		var who := "remote" if m.actor is RemotePlayer else "local"
		var meshes := m.root.find_children("*", "GeometryInstance3D", true, false).size()
		kseen["morph_" + who] = "%s (%d meshes)" % [",".join(m.parts), meshes]
	var ours := 0
	for a in g.actors:
		if a is Enemy and a.alive and a.net_opts.get("summoned", false):
			ours += 1
	kseen.creatures = maxi(int(kseen.get("creatures", 0)), ours)
	for d in k.decoys:
		if is_instance_valid(d) and is_instance_valid(d.source):
			kseen["decoy_" + ("remote" if d.source is RemotePlayer else "local")] = true
		if is_instance_valid(d):
			# the host runs decoys and numbers them; a joined computer follows the host's copy
			if d.puppet:
				kseen.decoy_net_updates = maxi(int(kseen.get("decoy_net_updates", 0)), d.net_updates)
				kseen.decoy_look = "%s %s %s" % [d.look.get("variant", "?"), (d.look.get("tint", Color.BLACK) as Color).to_html(false), d.look.get("weapon", "?")]
			elif d.net_id > 0 and g.mp.is_host:
				kseen.decoy_sent = true
				kseen.decoy_look = "%s %s %s" % [d.look.get("variant", "?"), (d.look.get("tint", Color.BLACK) as Color).to_html(false), d.look.get("weapon", "?")]
	if g.mp.is_host:
		for a in g.actors:
			if a is Enemy and is_instance_valid(a) and a.alive and is_instance_valid(a.target) and a.target is Decoy:
				kseen.decoy_aggro = true
	kseen.charges = int(k.stats.get("charges", 0))
	if role == "client":
		if not g.player.alive and not kseen.has("died"):
			kseen.died = snappedf(gt, 0.1)
		if g.player.alive and kseen.has("died") and not kseen.has("raised"):
			kseen.raised = snappedf(gt, 0.1)
	elif int(g.mp.diag.get("revives", 0)) > 0:
		kseen.revives = int(g.mp.diag.revives)


## host = the side that runs the creatures; the client casts the barrier, morph, summon and decoy.
func _kinds_report(side: String, host_side: bool) -> Array:
	var fails := []
	print("MPTEST %s spell kinds seen: %s" % [side, JSON.stringify(kseen)])
	var caster := "remote" if host_side else "local"
	for what in ["barrier_", "morph_", "decoy_"]:
		if not kseen.has(what + caster):
			fails.append("kinds " + what + caster)
	if int(kseen.get("creatures", 0)) < 1:
		fails.append("kinds creatures")
	# decoys: the host made and sent it; the client built it from the host's word and followed its moves
	if host_side and not kseen.has("decoy_sent"):
		fails.append("kinds decoy sent")
	if not host_side and int(kseen.get("decoy_net_updates", 0)) < 5:
		fails.append("kinds decoy follows the host")
	if int(kseen.get("charges", 0)) < 1:
		fails.append("kinds horn charge")
	if Game.I.mp.mode == "coop":
		if host_side and int(kseen.get("revives", 0)) < 1:
			fails.append("kinds revive")
		if not host_side and (not kseen.has("raised") or float(kseen.raised) - float(kseen.died) > 3.0):
			fails.append("kinds revived in time")
	# the host's own morph, seen on the other side too
	if not kseen.has("morph_" + ("local" if host_side else "remote")):
		fails.append("kinds host morph")
	return fails


## Spell trading (UX): see trade_mptest.gd.
func _trade_report() -> Array:
	var tt := get_node_or_null("TradeTest")
	return tt.report() if tt else []
