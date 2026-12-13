class_name CtfBot
extends Node
## The enemy wizard of "Capture the flag vs a bot" (offline, ctf.gd). Its body is a normal NPC wizard
## (Enemy: the same spells, aim, dodges and casting as the battle's wizards, minus blink spells); this
## brain only picks where it walks (Enemy.ctf_goal, along the navigation mesh), four times a second:
##   - it carries your flag: home to its stand. A capture needs its own flag home, so when that flag is
##     away it first chases your carrier, or runs to its dropped flag to send it home.
##   - its own flag is taken: it chases the carrier; dropped: it runs to it (a touch sends it home)
##   - you are near its stand and it is near too: it defends (goes for you)
##   - else it goes for your flag (on its stand or on the ground)
## It fights on the way (the wizard's own casting). It falls like any wizard and rises again in its
## castle after Ctf.RESPAWN.

var ctf: Ctf
var team := 1
var body: Enemy
var goal := Vector3.INF
var doing := ""                 # attack | home | chase | recover | defend (tests, debugging)
var frozen := false             # tests: no body, no respawn
var respawn_t := 0.0
var bot_name := ""
var deaths := 0
var _think := 0.0


func setup(c: Ctf, t: int) -> void:
	ctf = c
	team = t
	_spawn()


func _spawn() -> void:
	var g := Game.I
	var tier := 1
	var sets: Array = g.kits[tier]
	var kit: Array = sets[randi() % sets.size()]
	var opts := {pos = ctf.next_spawn(team), tier = tier, kit = kit, team = Ctf.TEAM_IDS[team], look = 0 if team == 1 else 2}
	if bot_name != "":
		opts.name = bot_name
	var b := g.spawn_bot(opts)
	b.set_meta("ctf_bot", true)
	b.kit = b.kit.filter(func(s: Dictionary) -> bool: return not Ctf.has_blink(s))
	b.yaw = Ctf.spawn_yaw(team)
	bot_name = b.display_name
	body = b
	respawn_t = 0.0
	_think = 0.0


## Tests: take the bot out of the match (no body, no respawn).
func remove() -> void:
	frozen = true
	if body != null and is_instance_valid(body):
		Game.I.actors.erase(body)
		body.queue_free()
	body = null


func tick(dt: float) -> void:
	if frozen:
		return
	if body == null or not is_instance_valid(body) or not body.alive:
		if respawn_t == 0.0:
			deaths += 1
		respawn_t += dt
		if respawn_t >= Ctf.RESPAWN:
			_spawn()
		return
	_think -= dt
	if _think <= 0.0:
		_think = 0.25
		goal = _choose()
	body.ctf_goal = goal


static func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, TD.height_at(p.x, p.z), p.z)


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _choose() -> Vector3:
	var own: CtfFlag = ctf.flags[team]
	var foe: CtfFlag = ctf.flags[1 - team]
	var home := Ctf.stand_pos(team)
	var home_g := Vector3(home.x, home.y - 1.34, home.z)
	var me := body.global_position
	if foe.carrier == body:
		if own.state == "home":
			doing = "home"
			return home_g
		if own.state == "dropped":
			doing = "recover"
			return _ground(own.flag_pos())
		if own.carrier != null and is_instance_valid(own.carrier):
			doing = "chase"
			return own.carrier.global_position
		doing = "home"
		return home_g
	if own.state == "carried" and own.carrier != null and is_instance_valid(own.carrier):
		doing = "chase"
		return own.carrier.global_position
	if own.state == "dropped":
		doing = "recover"
		return _ground(own.flag_pos())
	# a foe near our stand: defend it
	for a in Game.I.actors:
		if is_instance_valid(a) and a.alive and Ctf.team_of(a) == 1 - team and (a == Game.I.player or a is RemotePlayer):
			if _flat(a.global_position, home) < 22.0 and _flat(me, home) < 45.0:
				doing = "defend"
				return a.global_position
	doing = "attack"
	if foe.state == "home":
		var s := foe.flag_pos()
		return Vector3(s.x, s.y - 1.34, s.z)
	return _ground(foe.flag_pos())
