class_name CreatureAI
extends RefCounted
## The brain of a monster (an Enemy with opts.creature): targets, movement (steering, waypoints, leash,
## stuck recovery), melee blows and special attacks, death effects. The host runs it; a joined game shows
## the host's creature from the snapshot: attacks reach clients packed in rig.combo (attack id, phase, a
## counter and the aim pitch) and rig.swing, so every special attack is drawn on clients too (its damage
## only happens on the host: spells and blows do nothing on a puppet).

const AGGRO := 42.0
const AGGRO_INDOOR := 22.0
const Rules := preload("res://scripts/spell_rules.gd")
## Names of the attacks per behaviour and id (for logs and tests).
const ATTACKS := {
	"melee": ["slash", "shield_bash"], "archer": ["punch", "arrow", "volley"], "leaper": ["claw", "leap"],
	"wraith": ["claw", "shadow_bolt", "wail"], "spider": ["bite", "leap", "web"],
	"spider_queen": ["bite", "leap", "web_zone", "summon", "poison_spit"], "pack": ["bite", "", "", "", "howl"],
	"golem": ["punch", "slam", "boulder"], "colossus": ["punch", "slam_waves", "boulder", "boulder_rain"],
	"slime": ["hop", "", "", "", "", "hop"], "bat": ["bite"], "treant": ["slam", "root_grab"],
	"bone_lord": ["cleave", "", "dark_nova", "summon"], "lich": ["", "", "blink", "summon"], "spirit": ["touch", "bolt"],
}

## Tests: print a line the first time each kind does each special attack.
static var log_specials := false
static var specials_seen := {}

var e: Enemy
var kind := ""
var d: Dictionary
var ai := ""
var rig: Rig
var dmg := 10.0
var reach := 2.0
var speed := 4.0
var fly := 0.0
var home := Vector3.ZERO
var leash := 0.0
var path: Array = []
var path_goal := -1
var cds := {}
var state := ""
var state_t := 0.0
var atk_id := -1
var atk_t := 0.0
var atk_len := 0.0
var seq := 0
var seen_combo := 0
var aim_pitch := 0.0
var circle_ang := 0.0
var circle_dir := 1.0
var minions: Array = []
var rise_left := 0
var pile: Node3D
var variant := "green"
var size_level := 0
var owner_peer := 0
var leap_from := Vector3.ZERO
var leap_to := Vector3.ZERO
var stuck_t := 0.0
var last_pos := Vector3.ZERO
var progress_t := 0.0
var idle_t := 0.0
var wander := Vector3.ZERO
var hover_y := 0.0
var cast_t := 2.0
var kit: Array = []
var _snd_t := 0.0
var _fade_mats: Array = []
var _chunks: Array = []
var _roots: Array = []
var _was_alive := true
var _dt := 1.0 / 60.0
var _nav_used := false
## SPELLS3: a summoned creature fights in its spell's element (ElementAlly): its blows and spells deal that element
## and put its light status on ("" = its own nature).
var ally_el := ""


func setup(enemy: Enemy, opts: Dictionary) -> void:
	e = enemy
	kind = opts.creature
	d = Creatures.info(kind)
	ai = d.ai
	rig = e.rig
	var lvl := float(opts.get("level", 1.0))
	var tier := float(e.tier)
	var elite: bool = opts.get("elite", false)
	var boss: bool = d.get("boss", false) or opts.get("boss", false)
	var hp_mul := lvl * (1.0 + 0.15 * tier) * (2.2 if elite else 1.0) * (2.5 if boss and not d.get("boss", false) else 1.0)
	dmg = float(d.dmg) * sqrt(lvl) * (1.0 + 0.1 * tier) * (1.35 if elite else 1.0) * (1.5 if boss and not d.get("boss", false) else 1.0)
	reach = float(d.reach)
	speed = float(d.speed) * (1.0 + 0.04 * tier)
	fly = float(d.get("fly", 0.0))
	home = opts.get("home", Vector3.ZERO)
	leash = float(opts.get("leash", 0.0))
	path = opts.get("path", [])
	owner_peer = int(opts.get("owner_peer", 0))
	if opts.get("summoned", false):
		ally_el = String(opts.get("st", ""))
	variant = String(opts.get("variant", "green"))
	size_level = int(opts.get("size", 0))
	rise_left = 1 if d.get("rise", false) else 0
	e.max_hp = float(d.hp) * hp_mul
	if kind == "slime":
		e.max_hp *= [1.0, 0.5, 0.25][clampi(size_level, 0, 2)]
		dmg *= [1.0, 0.7, 0.5][clampi(size_level, 0, 2)]
	e.hp = e.max_hp
	e.resist = d.get("res", {}).duplicate()
	e.status_immune = d.get("immune", []).duplicate()
	e.mana_regen = 12.0
	circle_ang = randf() * TAU
	circle_dir = 1.0 if randf() < 0.5 else -1.0
	cast_t = randf_range(1.0, 2.5)
	if ai == "lich":
		for k in Creatures.LICH_KIT:
			if Game.I.presets.has(k):
				kit.append(Game.I.presets[k])
	if fly > 0.0:
		hover_y = fly
	if opts.get("rise_in", false):
		state = "rising"
		state_t = 1.7
	for k in [1, 2, 3, 4]:
		cds[k] = randf_range(1.5, 4.0)


# ---------------------------------------------------------------- per frame
func tick(dt: float) -> void:
	if not e.alive:
		_dead_tick(dt)
		return
	if Game.I.mp.puppet():
		_puppet_tick(dt)
		return
	e.update_common(dt)
	if not e.alive:
		return
	_dt = dt
	_nav_used = false
	for k in cds:
		cds[k] -= dt
	_snd_t -= dt
	e._target_t -= dt
	if e._target_t <= 0.0 or e.target == null or not is_instance_valid(e.target) or not e.target.alive or e.target.team == e.team:
		e._target_t = 0.45
		e.target = pick_target()
	var tgt: Actor = e.target
	var wish := Vector3.ZERO
	var can := e.can_act() and not rig.is_down() and state != "rising"
	if state == "rising":
		_rise_tick(dt)
	elif state == "leap":
		wish = _leap_tick(dt)
	elif e._panic and can:
		e._panic_t -= dt
		if e._panic_t <= 0.0:
			e._panic_t = randf_range(0.5, 1.1)
			var a := randf() * TAU
			e._panic_dir = Vector3(sin(a), 0, cos(a))
		wish = e._panic_dir * speed
	elif can:
		# a pending blow or special lands when its wind-up runs out
		if atk_id >= 0:
			atk_t -= dt
			if atk_t <= 0.0:
				var id := atk_id
				atk_id = -1
				e.windup = 0.0
				_release(id, tgt)
		if tgt and atk_id < 0:
			wish = _behave(dt, tgt)
		elif tgt == null:
			wish = _idle_move(dt)
		if atk_id >= 0:
			wish *= 0.25
		if leash > 0.0 and home != Vector3.ZERO and _flat(e.global_position - home).length() > leash:
			# too far from its room: give up the chase and walk back
			e.target = null
			e._target_t = 1.5
			wish = _nav(home, speed)
	if wish.length_squared() > 0.01 and fly <= 0.0 and state != "leap" and not _nav_used:
		wish = e._steer(wish + e.sep * speed * 0.5, dt)
	_stuck(dt, wish)
	if fly > 0.0:
		_fly_integrate(dt, wish, tgt)
	elif state != "leap":
		e.integrate(dt, wish if wish.length_squared() > 0.0 else Vector3.INF, 30.0 if d.get("heavy", false) else 45.0)
	else:
		e.move_and_slide()
	# face the target (or the way it moves)
	var face := Vector3.ZERO
	if tgt and can:
		face = _flat(tgt.global_position - e.global_position)
	elif wish.length_squared() > 0.5:
		face = wish
	if face.length_squared() > 0.01 and state != "leap":
		var ty := atan2(-face.x, -face.z)
		var turn := 4.0 if d.get("heavy", false) else 9.0
		e.yaw += wrapf(ty - e.yaw, -PI, PI) * minf(1.0, dt * turn)
	_ambient_sounds()
	_animate(dt)


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0, v.z)


## The nearest hostile actor (another team) in reach of its senses; null when there is none.
func pick_target() -> Actor:
	var best: Actor = null
	var rng := AGGRO_INDOOR if not e.outdoor or leash > 0.0 else AGGRO
	var bd := rng * rng
	for a in Game.I.actors:
		if a == e or not is_instance_valid(a) or not a.alive or a.team == e.team:
			continue
		if a is Enemy and (a as Enemy).dummy and e.team != 0:
			continue
		var kinds = Game.I.spells.kinds
		if kinds and not kinds.ai_can_see(e, a):
			continue   # invisible, or behind an illusion wall
		var dd: float = a.global_position.distance_squared_to(e.global_position)
		if a is Decoy:
			dd *= 0.12   # decoys draw aggro
		if dd >= bd:
			continue
		if leash > 0.0 and home != Vector3.ZERO and a.global_position.distance_to(home) > leash + 12.0:
			continue
		if dd > 36.0 and a != e.target and not Game.I.spells.line_of_sight(e.eye(), a.center()):
			continue
		bd = dd
		best = a
	return best


## Allies with no foe follow their owner; others stay near home (or wander a little).
func _idle_move(dt: float) -> Vector3:
	var own := _owner_actor()
	if own:
		var to := _flat(own.global_position - e.global_position)
		if to.length() > 4.5:
			return _nav(own.global_position, speed * (1.0 if to.length() > 9.0 else 0.6))
		return Vector3.ZERO
	idle_t -= dt
	if idle_t <= 0.0:
		idle_t = randf_range(2.5, 6.0)
		var c := home if home != Vector3.ZERO else e.global_position
		var r := minf(4.0, leash * 0.5) if leash > 0.0 else 3.0
		var a := randf() * TAU
		wander = c + Vector3(cos(a), 0, sin(a)) * randf_range(0.0, r)
		if randf() < 0.4:
			wander = Vector3.ZERO
	if wander != Vector3.ZERO and _flat(wander - e.global_position).length() > 0.8:
		return _nav(wander, speed * 0.35)
	return Vector3.ZERO


func _owner_actor() -> Actor:
	if e.team == 1:
		return null
	if owner_peer > 0 and owner_peer != Game.I.mp.my_id():
		var rp = Game.I.mp.peers.get(owner_peer)
		return rp if rp and is_instance_valid(rp) and rp.alive else null
	if Game.I.player.team == e.team and Game.I.player.alive:
		return Game.I.player
	return null


## Toward dest along a navigation path (Nav); with no mesh here (yet), or for flyers: straight when it
## can see it, else along the spawner's waypoints.
func _nav(dest: Vector3, spd: float) -> Vector3:
	if fly <= 0.0 and state != "leap":
		var nw := e.nav_wish(dest, spd, _dt, 0.0 if d.get("heavy", false) else 7.0)
		if nw != Vector3.INF:
			_nav_used = true
			return nw
	var to := _flat(dest - e.global_position)
	if path.size() >= 2 and to.length() > 2.0:
		var eye := e.global_position + Vector3(0, 0.8, 0)
		if not Game.I.spells.line_of_sight(eye, dest + Vector3(0, 0.8, 0)):
			var wp := _path_next(dest)
			if wp != Vector3.INF:
				to = _flat(wp - e.global_position)
	if to.length() < 0.05:
		return Vector3.ZERO
	return to.normalized() * spd


func _path_next(dest: Vector3) -> Vector3:
	var me := e.global_position
	var mi := -1
	var md := INF
	var ti := 0
	var td := INF
	for i in path.size():
		var p: Vector3 = path[i]
		var dm := me.distance_squared_to(p)
		if dm < md and (dm < 4.0 or Game.I.spells.line_of_sight(me + Vector3(0, 0.8, 0), p + Vector3(0, 0.8, 0))):
			md = dm
			mi = i
		var dt2 := dest.distance_squared_to(p)
		if dt2 < td:
			td = dt2
			ti = i
	if mi < 0:
		return path[0] if path_goal < 0 else path[path_goal]
	if mi == ti:
		return dest
	var nxt := mi
	if me.distance_to(path[mi]) < 1.6:
		nxt = mi + (1 if ti > mi else -1)
	path_goal = nxt
	return path[nxt]


func _stuck(dt: float, wish: Vector3) -> void:
	var moved := _flat(e.global_position - last_pos).length()
	last_pos = e.global_position
	if wish.length_squared() > 1.0 and moved < dt * 0.6 and state == "":
		stuck_t += dt
	else:
		stuck_t = maxf(0.0, stuck_t - dt * 2.0)
	if stuck_t > 0.7 and e.is_on_floor() and fly <= 0.0 and not d.get("heavy", false):
		e.velocity.y = 7.0
		e.avoid_side *= -1.0
	if stuck_t > 3.5:
		stuck_t = 0.0
		_poof_to(_unstick_point())


func _unstick_point() -> Vector3:
	if path.size() > 0:
		var best: Vector3 = path[0]
		for p in path:
			if p.distance_to(e.global_position) > 2.0 and p.distance_to(e.global_position) < best.distance_to(e.global_position):
				best = p
		return best
	if home != Vector3.ZERO:
		return home
	var t := e.target
	var c := t.global_position if t and is_instance_valid(t) else e.global_position
	for i in 12:
		var a := randf() * TAU
		var p := c + Vector3(cos(a), 0, sin(a)) * randf_range(5.0, 9.0)
		var y := Game.I.spells.ground_at(p.x, p.z, p.y + 6.0)
		if absf(y - c.y) < 3.0:
			return Vector3(p.x, y, p.z)
	return e.global_position


## Vanish in a puff of smoke and appear at p.
func _poof_to(p: Vector3) -> void:
	var v := Game.I.vfx
	v.burst(e.center(), 26, Color("d8d0c0"), Color("807870"), 3.0, 1.2, 0.8, Vector3.ZERO, 1.0, {additive = false})
	e.global_position = p + Vector3(0, 0.1, 0)
	e.velocity = Vector3.ZERO
	v.burst(e.center(), 26, Color("d8d0c0"), Color("807870"), 3.0, 1.2, 0.8, Vector3.ZERO, 1.0, {additive = false})


# ---------------------------------------------------------------- behaviours
func _behave(dt: float, t: Actor) -> Vector3:
	var to := _flat(t.global_position - e.global_position)
	var dist := to.length()
	var dir := to / maxf(dist, 0.001)
	var r := reach + t.radius * t.size_scale + e.radius * (e.scale_base - 1.0) * 0.5
	match ai:
		"melee":
			if dist < r + 0.4 and float(cds.get(1, 0.0)) <= 0.0 and float(cds.get(0, 0.0)) <= 0.0 and randf() < 0.3 and _ready(1, 6.0):
				cds[0] = 1.0
				_start(1, 0.35, "shield_bash", 0.8)
			elif dist < r and _ready(0, 1.1):
				_start(0, 0.45, "sword_a" if randf() < 0.5 else "sword_b", 0.95)
			return _approach(t, dist, r * 0.75, speed)
		"archer":
			var los := Game.I.spells.line_of_sight(e.eye(), t.center())
			if dist < 6.0:
				if dist < r and _ready(0, 1.2):
					_start(0, 0.4, "punch", 0.8)
				return -dir * speed * 0.8 + _side(dir) * 1.5
			if los and dist < 32.0 and _ready(1, 2.2):
				_start(2 if randf() < 0.25 and _ready(2, 7.0) else 1, 0.85, "bow_aim", 1.2)
				return Vector3.ZERO
			if not los or dist > 24.0:
				return _nav(t.global_position, speed)
			return _side(dir) * speed * 0.5
		"leaper":
			if dist > 4.5 and dist < 10.0 and _straight_to(t) and _ready(1, 4.0) and e.is_on_floor():
				_start(1, 0.35, "leap_start", 0.5)
				return Vector3.ZERO
			if dist < r and _ready(0, 0.75):
				_start(0, 0.3, "zombie_scratch" if randf() < 0.6 else "hook", 0.9)
			return _approach(t, dist, r * 0.7, speed)
		"wraith":
			var blind := e.statuses.has("blind")
			if dist < 6.5 and _ready(2, 9.0) and not blind:
				_start(2, 0.6, "roar", 1.2)
			elif dist < 22.0 and float(cds.get(1, 0.0)) <= 0.0 and Game.I.spells.line_of_sight(e.eye(), t.center()) and _ready(1, 2.6):
				_start(1, 0.55, "cast_shoot", 0.8)
			elif dist < r and _ready(0, 1.0):
				_start(0, 0.35, "hook", 0.8)
			if blind:
				return Vector3(sin(Game.I.time * 1.3 + circle_ang), 0, cos(Game.I.time * 1.1)) * speed * 0.6
			if dist > 12.0:
				return _nav(t.global_position, speed)
			if dist < 5.0:
				return (-dir + _side(dir) * 0.6).normalized() * speed * 0.8
			return _side(dir) * speed * 0.6
		"spider", "spider_queen":
			var queen := ai == "spider_queen"
			if queen:
				_prune_minions()
				if _ready(3, 12.0) and minions.size() < 8:
					_start(3, 0.8, "roar", 1.0)
				elif dist > 6.0 and dist < 26.0 and _ready(2, 9.0):
					_start(2, 0.6, "web", 0.8)
				elif dist > 5.0 and dist < 22.0 and _ready(4, 6.0):
					_start(4, 0.6, "spit", 0.8)
			if not d.get("small", false) and not queen and dist > 7.0 and dist < 22.0 and float(cds.get(2, 0.0)) <= 0.0 \
					and Game.I.spells.line_of_sight(e.eye(), t.center()) and _ready(2, 5.5):
				_start(2, 0.5, "web", 0.7)
			elif dist > 3.5 and dist < (6.0 if d.get("small", false) else 11.0) and not queen and _straight_to(t) and _ready(1, 5.0) and e.is_on_floor():
				_start(1, 0.3, "leap_start", 0.5)
				return Vector3.ZERO
			elif dist < r and _ready(0, 0.9 if not queen else 1.6):
				_start(0, 0.3 if not queen else 0.5, "bite", 0.6)
			return _approach(t, dist, r * 0.7, speed)
		"pack":
			return _pack(dt, t, dist, dir, r)
		"golem", "colossus":
			var col := ai == "colossus"
			if dist < r + 1.5 and _ready(1, 7.0 if not col else 8.0):
				_start(1, 0.62, "slam", 1.5)
			elif dist < r and _ready(0, 1.8):
				_start(0, 0.5, "punch" if randf() < 0.5 else "hook", 1.1)
			elif dist > 8.0 and dist < 30.0 and _ready(2, 6.0 if not col else 9.0):
				_start(2, 0.8, "throw", 1.1)
			elif col and dist > 6.0 and _ready(3, 12.0):
				_start(3, 1.0, "roar", 1.6)
			return _approach(t, dist, r * 0.8, speed)
		"slime":
			return _slime(dt, t, dist, dir, r)
		"bat":
			return _bat(dt, t, dist, dir, r)
		"treant":
			if dist > 5.0 and dist < 20.0 and float(cds.get(1, 0.0)) <= 0.0 and Game.I.spells.line_of_sight(e.eye(), t.center()) and _ready(1, 7.0):
				_start(1, 0.7, "cast_shoot", 1.2)
			elif dist < r and _ready(0, 1.8):
				_start(0, 0.6, "slam" if randf() < 0.4 else "hook", 1.4)
			return _approach(t, dist, r * 0.8, speed)
		"bone_lord":
			_prune_minions()
			if _ready(2, 11.0) and dist < 8.0:
				_start(2, 0.9, "roar", 1.5)
			elif _ready(3, 14.0) and minions.size() < 6:
				_start(3, 1.0, "cast_enter", 1.3)
			elif dist < r and _ready(0, 1.6):
				_start(0, 0.6, "sword_c", 1.2)
			return _approach(t, dist, r * 0.8, speed)
		"lich":
			return _lich(dt, t, dist, dir, r)
		"spirit":
			# SPELLS3: a wisp keeps its distance, circles and shoots bolts of its element
			var los := Game.I.spells.line_of_sight(e.eye(), t.center())
			if los and dist < 24.0 and _ready(1, 1.6):
				_start(1, 0.35, "spit", 0.5)
			elif dist < r and _ready(0, 1.0):
				_start(0, 0.25, "bite", 0.5)
			if not los or dist > 15.0:
				return _nav(t.global_position, speed)
			if dist < 5.5:
				return (-dir + _side(dir) * 0.7).normalized() * speed
			return _side(dir) * speed * 0.75
	return _approach(t, dist, r, speed)


## Nothing in the way to t (the path to it has no corner, or there is no path): leaps go straight.
func _straight_to(t: Actor) -> bool:
	var nv: Nav = Game.I.nav
	if nv == null or e.route == null or e.route.pts.is_empty():
		return true
	return nv.straight(e.route) or Game.I.spells.line_of_sight(e.center(), t.center())


## The way to go toward t: along its path when it has one (hops and dashes follow the corners).
func _way_to(t: Actor) -> Vector3:
	var to := _flat(t.global_position - e.global_position)
	if fly <= 0.0:
		var nw := e.nav_wish(t.global_position, speed, _dt, 0.0)
		if nw != Vector3.INF and nw.length_squared() > 0.01:
			_nav_used = true
			return _flat(nw).normalized()
	return to.normalized() if to.length_squared() > 0.0001 else e.forward()


func _side(dir: Vector3) -> Vector3:
	return Vector3(-dir.z, 0, dir.x) * circle_dir


func _approach(t: Actor, dist: float, stop: float, spd: float) -> Vector3:
	if dist > stop:
		return _nav(t.global_position, spd)
	return Vector3.ZERO


func _ready(id: int, cd: float) -> bool:
	if float(cds.get(id, 0.0)) > 0.0:
		return false
	cds[id] = cd * randf_range(0.85, 1.2)
	return true


## A wolf pack circles its prey and darts in from the sides; one howl calls the pack.
func _pack(dt: float, t: Actor, dist: float, dir: Vector3, r: float) -> Vector3:
	if _ready(4, 30.0) and dist < 30.0:
		_start(4, 0.4, "howl", 1.6)
		return Vector3.ZERO
	if state == "dash":
		_note("dash")
		state_t -= dt
		if dist < r and _ready(0, 0.2):
			_start(0, 0.12, "bite", 0.5)
		if state_t <= 0.0 or dist < 1.0:
			state = ""
			cds[1] = randf_range(1.6, 3.0)
			circle_dir *= -1.0 if randf() < 0.3 else 1.0
		return _way_to(t) * speed * 1.1
	# pick an attack slot around the prey: wolves spread out by angle
	var mates := 0
	var idx := 0
	for a in Game.I.actors:
		if a is Enemy and a.alive and a.ai and a.ai.ai == "pack" and a.team == e.team:
			if a == e:
				idx = mates
			mates += 1
	circle_ang += dt * 0.7 * circle_dir
	var ang := circle_ang + TAU * idx / maxf(1.0, mates)
	var slot := t.global_position + Vector3(cos(ang), 0, sin(ang)) * 5.5
	var behind := t.forward().dot(-dir) < -0.2   # the prey looks away
	if (_ready(1, 2.5) or behind and float(cds.get(1, 0.0)) < 1.0) and dist < 9.0:
		state = "dash"
		state_t = 1.2
		cds[1] = 2.0
		return dir * speed * 1.1
	var to := _flat(slot - e.global_position)
	if to.length() < 0.6:
		return _side(dir) * speed * 0.3
	return _nav(slot, speed * (0.9 if dist < 12.0 else 1.0))


## Slimes hop: a squash, a leap toward the prey, a splat (the blow lands on the landing).
func _slime(dt: float, t: Actor, dist: float, dir: Vector3, r: float) -> Vector3:
	if state == "hop" and e.is_on_floor() and e.velocity.y <= 0.1:
		state = ""
		rig.play_clip("land", true, 0.4)
		Game.I.audio.sfx("slime_squelch", e.global_position, 0.5, 1.0 + 0.25 * size_level)
		if dist < r + 0.4:
			var c: Array = Creatures.SLIME.get(variant, Creatures.SLIME.green)
			Actor.hint_element = {"green": "poison", "blue": "ice", "red": "fire", "purple": "arcane"}.get(variant, "physical")
			if ally_el != "":
				Actor.hint_element = ally_el
				ElementAlly.on_hit(e, ally_el, t, t.take_damage(dmg, e, c[1]))
			else:
				t.take_damage(dmg, e, c[1])
				t.apply_status({type = c[2], duration = 2.5, strength = 0.5}, e)
			t.knockback(dir, 5.0)
	state_t -= dt
	if e.is_on_floor() and state_t <= 0.0 and atk_id < 0:
		state_t = randf_range(0.7, 1.3) * (0.8 if size_level > 0 else 1.0)
		_start(0 if dist < r * 2.5 else 5, 0.3, "squash", 0.4)
	if not e.is_on_floor():
		return _flat(e.velocity).normalized() * speed * 1.3 if _flat(e.velocity).length_squared() > 0.25 else dir * speed * 1.3
	return Vector3.ZERO


## Bats flutter high, swoop down to bite, climb away again.
func _bat(dt: float, t: Actor, dist: float, dir: Vector3, r: float) -> Vector3:
	if state == "swoop":
		_note("swoop")
		state_t -= dt
		hover_y = 0.0
		if dist < r + 0.3 and _ready(0, 0.6):
			_start(0, 0.05, "bite", 0.4)
			state = ""
			hover_y = fly + randf_range(0.5, 1.5)
			cds[1] = randf_range(1.2, 2.4)
		if state_t <= 0.0:
			state = ""
			hover_y = fly
		return dir * speed * 1.25
	hover_y = fly + sin(Game.I.time * 2.0 + circle_ang) * 0.6
	if dist < 9.0 and _ready(1, 1.8):
		state = "swoop"
		state_t = 1.4
	circle_ang += dt * 1.6 * circle_dir
	var slot := t.global_position + Vector3(cos(circle_ang), 0, sin(circle_ang)) * 4.0
	var to := _flat(slot - e.global_position)
	var jitter := Vector3(sin(Game.I.time * 7.0 + circle_ang * 3.0), 0, cos(Game.I.time * 6.0)) * 1.5
	return (to.normalized() * speed + jitter) if to.length() > 0.5 else jitter


func _lich(dt: float, t: Actor, dist: float, dir: Vector3, r: float) -> Vector3:
	_prune_minions()
	if _ready(3, 16.0) and minions.size() < 4:
		_start(3, 1.0, "cast_enter", 1.3)
		return Vector3.ZERO
	if dist < 4.0 and _ready(2, 7.0):
		_start(2, 0.25, "cast_shoot", 0.6)
		return Vector3.ZERO
	# casting real spells from the kit, like an archmage
	if e.windup > 0.0 and not e.pending.is_empty():
		e.windup -= dt
		if e.windup <= 0.0:
			var s := e.pending
			e.pending = {}
			if float(s.manaCost) <= e.mana:
				e.mana -= float(s.manaCost)
				e.cooldowns[s.name] = float(s.cooldown) + 1.0
				e.aim_override = e.get_aim()
				Game.I.mp.send_enemy_cast(e, s, e.aim_override)
				Game.I.spells.cast(e, s)
				e.aim_override = {}
				_note("spell")
				_note("spell " + String(s.name))
		return _side(dir) * speed * 0.3
	cast_t -= dt
	if cast_t <= 0.0 and dist < 40.0 and Game.I.spells.line_of_sight(e.eye(), t.center()):
		cast_t = randf_range(1.2, 2.4)
		var opts := kit.filter(func(s: Dictionary) -> bool: return not e.cooldowns.has(s.name) and float(s.manaCost) <= e.mana)
		if not opts.is_empty():
			var s: Dictionary = opts[randi() % opts.size()]
			e.pending = s
			e.windup = 0.6
			var c0 := Color(s.colors[0]) if s.has("colors") else Color("8060ff")
			Game.I.spells.fx.runes(e.global_position, 1.6 * e.scale_base, c0, Color.WHITE, 0.95, true, Vector3.UP, 5.0, 2.0)
			Game.I.audio.voice("chant", e.center(), 0.8)
	var want := 13.0
	if dist > want + 6.0:
		return _nav(t.global_position, speed)
	if dist < want - 5.0:
		return (-dir + _side(dir) * 0.5).normalized() * speed
	return _side(dir) * speed * 0.5


func _prune_minions() -> void:
	minions = minions.filter(func(m) -> bool: return is_instance_valid(m) and m.alive)


# ---------------------------------------------------------------- attacks
## Begin attack id (a wind-up of w seconds) with clip; clients see it through rig.combo.
func _start(id: int, w: float, clip: String, length: float) -> void:
	atk_id = id
	atk_t = w
	atk_len = length
	e.windup = w
	var t := e.target
	if t and is_instance_valid(t):
		var to := t.center() - e.hand_pos()
		aim_pitch = atan2(to.y, _flat(to).length())
	_announce(id, 0)
	_windup_fx(id, clip, w)


func _announce(id: int, phase: int) -> void:
	seq = (seq + 1) % 128
	var pq := clampi(int((aim_pitch + PI * 0.5) / PI * 255.0), 0, 255)
	rig.combo = id + 16 * phase + 32 * seq + 4096 * pq
	seen_combo = rig.combo
	if phase == 1:
		rig.swing = 1.0


## Looks and sounds of a wind-up (host and clients).
func _windup_fx(id: int, clip: String, w: float) -> void:
	rig.play_clip(clip, true, atk_len)
	var a := Game.I.audio
	var p := e.center()
	match ai:
		"melee", "bone_lord":
			a.sfx("blade", p, 0.35, 0.95)
			if id == 3:
				Game.I.spells.fx.runes(e.global_position, 2.0 * e.scale_base, Color("8a40ff"), Color("ff4020"), w + 0.4, true, Vector3.UP, 6.0, 2.0)
				a.voice("chant", p, 0.9)
			if id == 2:
				a.sfx("boss_roar", p, 1.0, 0.9)
		"archer":
			a.sfx("bow_draw", p, 0.6)
		"leaper":
			a.sfx("ghoul_snarl", p, 0.8)
		"wraith":
			if id == 2:
				a.sfx("wraith_wail", p, 0.9)
			else:
				a.voice("whisper", p, 0.6)
		"spider", "spider_queen":
			a.sfx("spider_hiss", p, 0.6 if d.get("small", false) else 0.9, 1.6 if d.get("small", false) else (0.75 if ai == "spider_queen" else 1.0))
			if id == 3:
				a.sfx("queen_screech", p, 1.0)
		"pack":
			if id == 4:
				a.sfx("wolf_howl", p, 1.0)
			else:
				a.sfx("wolf_growl", p, 0.6)
		"golem", "colossus":
			a.sfx("golem_rumble", p, 0.9, 0.8 if ai == "colossus" else 1.0)
			if id == 3:
				a.sfx("boss_roar", p, 1.0, 0.7)
		"treant":
			a.sfx("treant_creak", p, 0.8)
		"slime":
			a.sfx("slime_squelch", p, 0.5, 1.0 + 0.25 * size_level)
		"bat":
			a.sfx("bat_screech", p, 0.5)
		"spirit":
			a.sfx("chant", p, 0.3, 1.6)
		"lich":
			if id == 3:
				Game.I.spells.fx.runes(e.global_position, 2.2 * e.scale_base, Color("40ffb0"), Color("8040ff"), w + 0.4, true, Vector3.UP, 6.0, 2.0)
				a.sfx("lich_laugh", p, 0.9)


func _note(what: String) -> void:
	if not log_specials or what == "":
		return
	var key := kind + ":" + what
	if specials_seen.has(key):
		return
	specials_seen[key] = true
	print("SPECIAL %s %s (%s)" % [kind, what, e.display_name])


## The blow or special lands (host): damage, spells, summons. Then the shared looks.
func _release(id: int, t: Actor) -> void:
	_announce(id, 1)
	if log_specials:
		var names: Array = ATTACKS.get(ai, [])
		_note(names[id] if id < names.size() else "attack%d" % id)
	var tv := t != null and is_instance_valid(t) and t.alive
	match ai:
		"melee":
			if id == 0 and tv:
				_hit_melee(t, dmg, reach, 0.35, 7.0)
			elif id == 1 and tv:
				if _hit_melee(t, dmg * 0.6, reach + 0.4, 0.3, 13.0):
					t.apply_status({type = "stun", duration = 0.9, strength = 0.6}, e)
		"archer":
			if id == 0 and tv:
				_hit_melee(t, dmg * 0.5, reach, 0.3, 6.0)
		"leaper":
			if id == 0 and tv:
				if _hit_melee(t, dmg, reach, 0.3, 4.0):
					t.apply_status({type = "poison", duration = 3.0, strength = 0.5}, e)
			elif id == 1 and tv:
				_leap(t, 1.0)
		"wraith":
			if id == 0 and tv:
				_hit_melee(t, dmg, reach, 0.3, 3.0, "shadow")
			elif id == 2:
				_wail()
		"spider", "spider_queen":
			if id == 0 and tv:
				if _hit_melee(t, dmg, reach, 0.3, 5.0):
					t.apply_status({type = "poison", duration = 3.0, strength = 0.6 if not d.get("small", false) else 0.3}, e)
			elif id == 1 and tv:
				_leap(t, 1.0)
			elif id == 3:
				_summon("spiderling", 3 if minions.size() < 5 else 2, false)
		"pack":
			if id == 0 and tv:
				if _hit_melee(t, dmg, reach + 0.4, 0.2, 4.0) and randf() < 0.3:
					t.apply_status({type = "slow", duration = 1.5, strength = 0.4}, e)
			elif id == 4:
				for a in Game.I.actors:
					if a is Enemy and a.alive and a.team == e.team and a.ai and a.ai.ai == "pack" and a.global_position.distance_to(e.global_position) < 30.0:
						a.add_buff("speed", 0.3, 8.0)
						a.add_buff("damage", 0.2, 8.0)
		"golem", "colossus":
			if id == 0 and tv:
				_hit_melee(t, dmg, reach + 0.3, 0.3, 12.0, "earth")
		"slime":
			if id == 0 or id == 5:
				_slime_hop(t)
		"bat":
			if id == 0 and tv:
				_hit_melee(t, dmg, reach + 0.5, 0.0, 2.0)
		"spirit":
			if id == 0 and tv:
				_hit_melee(t, dmg * 0.7, reach + 0.4, 0.0, 3.0, "arcane")
		"treant":
			if id == 0 and tv:
				_hit_melee(t, dmg, reach + 0.3, 0.2, 11.0, "nature")
		"bone_lord":
			if id == 0:
				_cleave(dmg, reach + 0.6, 0.0)
			elif id == 3:
				_summon("skeleton" if randf() < 0.6 else "skeleton_archer", 3, true)
		"lich":
			if id == 3:
				_summon("skeleton", 2, true)
				_summon("skeleton_archer", 1, true)
			elif id == 2:
				_blink_away(t)
	_release_fx(id, aim_pitch)


## Looks of a released attack (host and clients); spell parts deal damage only on the host.
func _release_fx(id: int, pitch: float) -> void:
	var a := Game.I.audio
	var p := e.center()
	var fwd := e.forward()
	var dir := (fwd * cos(pitch) + Vector3.UP * sin(pitch)).normalized()
	match ai:
		"melee", "bone_lord":
			a.play("swing", p)
			if ai == "bone_lord" and id == 2:
				_spell([{type = "explosion", at = "self", radius = 7.5, damage = dmg * 0.8, knockback = 12.0, color = "#5a2a8a",
					style = "shadow", impact = "ring", status = {type = "weaken", duration = 4.0, strength = 0.6}}], ["#5a2a8a", "#ff4020"], dir)
			if id == 0 and ai == "bone_lord":
				Game.I.vfx.burst(e.global_position + fwd * 2.5 + Vector3(0, 1.5, 0), 20, Color("ff6a30"), Color("ffffff"), 6.0, 0.4, 0.3, fwd, 0.6)
		"archer":
			if id == 1 or id == 2:
				rig.play_clip("bow_shoot", false, 0.6)
				a.play("bow", p)
				_spell([{type = "projectile", plain = true, speed = 40.0, size = 0.55, damage = dmg, gravity = 0.2, knockback = 2.0,
					color = "#c8b090", lifetime = 2.5, count = 3 if id == 2 else 1, spread = 14.0 if id == 2 else 0.0}], ["#c8b090", "#ffffff"], dir)
		"leaper":
			if id == 1:
				a.sfx("ghoul_snarl", p, 0.9, 1.1)
		"spirit":
			if id == 1:
				_spell([{type = "projectile", speed = 26.0, size = 0.3, damage = dmg, homing = 0.3, knockback = 1.5, color = "#b45cff",
					style = "arcane", core = "soft", lifetime = 2.2}], ["#b45cff", "#ff9cf5"], dir)
				a.voice("whisper", p, 0.35)
		"wraith":
			if id == 1:
				_spell([{type = "projectile", shape = "skull", speed = 17.0, size = 0.55, damage = dmg * 1.1, homing = 0.35, knockback = 2.0,
					color = "#5a2a8a", style = "shadow", lifetime = 3.0, status = {type = "weaken", duration = 2.0, strength = 0.4}}],
					["#5a2a8a", "#9fe6ff"], dir)
			elif id == 2:
				Game.I.vfx.shockwave(p, Color("6fd0ff"), 7.0, 0.6, 0.04)
				Game.I.vfx.ring(e.global_position + Vector3(0, 0.3, 0), Color("6fd0ff"), 7.0, 0.7)
				for i in 24:
					var v := Vfx.rand_dir()
					Game.I.vfx.glow(p, v * 7.0, Color("9fe6ff"), 0.4, 0.7, 2.0)
		"spider", "spider_queen":
			if id == 0:
				a.sfx("wolf_bite", p, 0.5, 1.4)
			elif id == 2:
				a.sfx("web_shot", p, 0.9)
				if ai == "spider_queen":
					var tp := e.global_position + dir * 12.0
					var t := e.target
					if t and is_instance_valid(t):
						tp = t.global_position
					_spell([{type = "zone", at = "aim", radius = 4.5, duration = 9.0, dps = 2.0, color = "#e8e4d8", style = "wind",
						status = {type = "slow", duration = 1.0, strength = 0.85}}], ["#e8e4d8", "#ffffff"], dir, tp)
					_spell([{type = "projectile", speed = 24.0, size = 0.6, damage = 4.0, gravity = 0.4, color = "#e8e4d8", style = "wind",
						status = {type = "slow", duration = 2.5, strength = 0.8}}], ["#e8e4d8", "#ffffff"], dir)
				else:
					_spell([{type = "projectile", speed = 22.0, size = 0.45, damage = 3.0, gravity = 0.35, color = "#e8e4d8", style = "wind",
						core = "smoky", status = {type = "slow", duration = 3.0, strength = 0.8},
						onHit = [{type = "zone", at = "aim", radius = 1.8, duration = 4.0, dps = 0.0, color = "#e8e4d8", style = "wind",
							status = {type = "slow", duration = 1.0, strength = 0.7}}]}], ["#e8e4d8", "#ffffff"], dir)
			elif id == 4:
				a.sfx("acid_spit", p, 1.0)
				_spell([{type = "projectile", speed = 19.0, size = 0.6, damage = 8.0, gravity = 0.7, color = "#7aff3a", style = "nature",
					status = {type = "poison", duration = 3.0, strength = 0.6},
					onHit = [{type = "zone", at = "aim", radius = 3.0, duration = 5.0, dps = 5.0, color = "#7aff3a", style = "nature",
						status = {type = "poison", duration = 2.0, strength = 0.5}}]}], ["#7aff3a", "#d8ff7a"], dir)
		"pack":
			if id == 0:
				a.sfx("wolf_bite", p, 0.8)
		"golem", "colossus":
			var col := ai == "colossus"
			if id == 1:
				a.sfx("golem_slam", p, 1.0, 0.8 if col else 1.0)
				var at := e.global_position + fwd * (1.4 * e.scale_base)
				Game.I.vfx.debris("rock", at + Vector3(0, 0.3, 0), 14 if not col else 24, 7.0, 0.35 * e.scale_base, 1.4)
				if col:
					# rings of quakes rolling out
					for k in 3:
						var rr := 3.0 + 3.5 * k
						for j in 7:
							var ang := TAU * j / 7.0 + k * 0.4
							var q := e.global_position + Vector3(cos(ang), 0, sin(ang)) * rr
							_spell([{type = "explosion", at = "aim", radius = 2.6, damage = dmg * 0.45, knockback = 10.0, color = "#a8743a",
								style = "earth", impact = "crater", delay = 0.25 + 0.3 * k}], ["#a8743a", "#e0c080"], dir, q)
				_spell([{type = "explosion", at = "self", radius = 5.0 if not col else 6.5, damage = dmg * 0.9, knockback = 14.0,
					color = "#a8743a", style = "earth", impact = "crater"}], ["#a8743a", "#e0c080"], dir)
			elif id == 2:
				a.sfx("golem_rumble", p, 0.7)
				_spell([{type = "projectile", shape = "meteor", speed = 23.0, size = 0.9 if not col else 1.5, damage = dmg * 0.9,
					gravity = 0.65, knockback = 12.0, color = "#8a7a66", style = "earth", lifetime = 4.0,
					onHit = [{type = "explosion", at = "aim", radius = 2.5, damage = dmg * 0.3, knockback = 8.0, color = "#a8743a", style = "earth"}]}],
					["#8a7a66", "#e0c080"], dir)
			elif id == 3:
				var tp := e.global_position + fwd * 10.0
				var t := e.target
				if t and is_instance_valid(t):
					tp = t.global_position
				_spell([{type = "rain", at = "aim", count = 16, radius = 6.5, duration = 2.6, damage = 11.0, size = 1.0, speed = 28.0,
					shape = "meteor", color = "#8a7a66", style = "earth"}], ["#8a7a66", "#e0c080"], dir, tp)
		"slime":
			a.sfx("slime_squelch", p, 0.6, 1.0 + 0.25 * size_level)
		"bat":
			a.sfx("bat_screech", p, 0.5, 1.2)
		"treant":
			if id == 0:
				a.play("chop", p)
			elif id == 1:
				var tp := e.global_position + fwd * 10.0
				var t := e.target
				if t and is_instance_valid(t):
					tp = t.global_position
				_root_burst(tp)
				_spell([{type = "explosion", at = "aim", radius = 2.4, damage = dmg * 0.6, knockback = 0.0, color = "#6b8a2a", style = "nature",
					status = {type = "levitate", duration = 1.3, strength = 0.7}},
					{type = "zone", at = "aim", radius = 3.0, duration = 4.0, dps = 3.0, color = "#5a4020", style = "earth",
						status = {type = "slow", duration = 1.0, strength = 0.9}}], ["#6b8a2a", "#c0e060"], dir, tp)
		"lich":
			if id == 3:
				Game.I.vfx.ring(e.global_position + Vector3(0, 0.2, 0), Color("40ffb0"), 6.0, 0.8)


## Run spell effects from this creature (the spell engine draws them; damage only on the host).
func _spell(effects: Array, colors: Array, dir: Vector3, point := Vector3.INF) -> void:
	var origin := e.hand_pos() if ai != "spider" and ai != "spider_queen" and ai != "golem" and ai != "colossus" else e.center() + e.forward() * e.radius
	if ai == "golem" or ai == "colossus":
		origin = e.global_position + Vector3(0, e.height * e.scale_base * 0.9, 0) + e.forward() * 0.5
	var pt := point if point != Vector3.INF else origin + dir * 20.0
	if ally_el != "":
		# SPELLS3: a summoned creature's spells take its element (looks, damage element and status)
		var ec: Array = Rules.ELEMENT_COLORS.get(ally_el, colors)
		colors = ec
		effects = _ally_effects(effects, ec)
	var spell := {name = kind, colors = colors, element = ally_el, effects = effects}
	var ctx := {caster = e, spell = spell, team = e.team, depth = 1, root = false, pos = origin, dir = dir, point = pt,
		target = e.target, hit_actor = null}
	Game.I.spells.run_list(effects, ctx)


## A copy of a creature's spell effects in the summon's element (colors, style, light status; no plain physical shots).
func _ally_effects(list: Array, ec: Array) -> Array:
	var out: Array = []
	var st := ElementAlly.status_for(ally_el)
	for x in list:
		if not (x is Dictionary):
			continue
		var y: Dictionary = (x as Dictionary).duplicate(true)
		y.erase("plain")
		y.color = ec[0]
		y.style = ally_el
		if float(y.get("damage", y.get("dps", 0.0))) > 0.0 and not st.is_empty():
			y.status = st
		for k in ["onHit", "onExpire"]:
			if y.get(k) is Array:
				y[k] = _ally_effects(y[k], ec)
		out.append(y)
	return out


## A melee blow in front: returns true when it hit.
func _hit_melee(t: Actor, amount: float, rng: float, arc: float, kb: float, element := "physical") -> bool:
	var to := t.global_position - e.global_position
	var dy := absf(to.y)
	to.y = 0.0
	var dist := to.length() - t.radius * t.size_scale
	if dist > rng * maxf(1.0, e.scale_base * 0.8) or dy > 2.2 * e.scale_base:
		return false
	if dist > 0.6 and e.forward().dot(to.normalized()) < arc:
		return false
	if ally_el != "":
		# SPELLS3: the blow of a summoned creature is its spell's element
		Actor.hint_element = ally_el
		var dealt := t.take_damage(amount, e, Color(Rules.ELEMENT_COLORS.get(ally_el, ["#b080ff"])[0]))
		ElementAlly.on_hit(e, ally_el, t, dealt)
		t.knockback(to.normalized(), kb * (1.6 if ally_el == "wind" else 1.0))
		Game.I.audio.play("hit", t.center())
		return true
	Actor.hint_element = element
	t.take_damage(amount, e, Color("ff6060") if element == "physical" else Color("b080ff"))
	t.knockback(to.normalized(), kb)
	Game.I.audio.play("hit", t.center())
	return true


## A wide sweep that hits every foe in front.
func _cleave(amount: float, rng: float, arc: float) -> void:
	for a in Game.I.actors:
		if a == e or not is_instance_valid(a) or not a.alive or a.team == e.team:
			continue
		_hit_melee(a, amount, rng, arc, 11.0)


func _leap(t: Actor, k: float) -> void:
	state = "leap"
	state_t = 0.0
	leap_from = e.global_position
	var to := _flat(t.global_position - e.global_position)
	leap_to = t.global_position - to.normalized() * 0.9
	var dist := to.length()
	var tt := clampf(dist / 11.0, 0.35, 0.8)
	e.velocity = to / maxf(tt, 0.1) * 0.92
	e.velocity.y = 22.0 * tt * 0.5 + 1.5
	rig.force_base = "leap_air"


func _leap_tick(dt: float) -> Vector3:
	state_t += dt
	e.velocity.y -= Actor.GRAVITY * dt
	if state_t > 0.15 and (e.is_on_floor() or state_t > 1.6):
		state = ""
		rig.force_base = ""
		rig.play_clip("leap_land", true, 0.5)
		Game.I.audio.body_fall(e.global_position, false)
		Game.I.vfx.burst(e.global_position + Vector3(0, 0.2, 0), 10, Color("8a7a66"), Color("6a5d50"), 2.5, 0.8, 0.8, Vector3.UP, 1.0, {additive = false})
		var t := e.target
		if t and is_instance_valid(t) and t.alive:
			if _hit_melee(t, dmg * 1.4, reach + 0.6, -1.0, 8.0) and kind != "ghoul":
				t.apply_status({type = "poison", duration = 2.0, strength = 0.5}, e)
			elif kind == "ghoul" and t.global_position.distance_to(e.global_position) < reach + 1.0:
				t.apply_status({type = "poison", duration = 3.0, strength = 0.5}, e)
	return Vector3.ZERO


func _slime_hop(t: Actor) -> void:
	if not e.is_on_floor():
		return
	var dir := e.forward()
	if t and is_instance_valid(t):
		dir = _way_to(t)
	e.velocity = dir * speed * 1.6 + Vector3(0, 6.5 - size_level * 0.8, 0)
	state = "hop"
	state_t = randf_range(0.8, 1.2)


func _wail() -> void:
	for a in Game.I.actors:
		if a == e or not is_instance_valid(a) or not a.alive or a.team == e.team:
			continue
		if a.global_position.distance_to(e.global_position) > 7.5:
			continue
		var drained := minf(a.mana, 30.0)
		a.mana -= drained
		e.heal(drained * 0.8 + 6.0)
		a.apply_status({type = "slow", duration = 2.5, strength = 0.6}, e)
		Actor.hint_element = "shadow" if ally_el == "" else ally_el
		var dealt: float = a.take_damage(dmg * 0.6, e, Color("6fd0ff"))
		if ally_el != "":
			ElementAlly.on_hit(e, ally_el, a, dealt)


func _blink_away(t: Actor) -> void:
	var from := e.global_position
	var away := _flat(from - t.global_position).normalized() if t and is_instance_valid(t) else -e.forward()
	var p := from + away.rotated(Vector3.UP, randf_range(-0.8, 0.8)) * 11.0
	p.y = Game.I.spells.ground_at(p.x, p.z, p.y + 4.0)
	if not Game.I.spells.line_of_sight(from + Vector3(0, 1.2, 0), p + Vector3(0, 1.2, 0)) or absf(p.y - from.y) > 4.0:
		return
	Game.I.vfx.burst(e.center(), 30, Color("40ffb0"), Color("8040ff"), 5.0, 0.6, 0.5)
	e.global_position = p
	Game.I.vfx.burst(e.center(), 30, Color("40ffb0"), Color("8040ff"), 5.0, 0.6, 0.5)
	Game.I.audio.sfx("blink", p, 0.8)


## Skeletons climb out of the ground, spiderlings scurry from under the queen.
func _summon(what: String, n: int, rise: bool) -> void:
	for i in n:
		var a := TAU * (i + randf() * 0.5) / n
		var r := randf_range(2.5, 4.5) * maxf(1.0, e.scale_base * 0.7)
		var p := e.global_position + Vector3(cos(a), 0, sin(a)) * r
		p.y = Game.I.spells.ground_at(p.x, p.z, p.y + 3.0) if e.outdoor else e.global_position.y
		if e.outdoor and absf(p.y - e.global_position.y) > 3.0:
			continue
		var o := {pos = p, tier = e.tier, creature = what, team = e.team, rise_in = rise, indoor = not e.outdoor, level = 0.8}
		if home != Vector3.ZERO:
			o.home = home
			o.leash = leash
		if not path.is_empty():
			o.path = path
		var m: Enemy = Game.I.spawn_bot(o)
		m.yaw = e.yaw
		minions.append(m)


# ---------------------------------------------------------------- flight
func _fly_integrate(dt: float, wish: Vector3, t: Actor) -> void:
	var gy := e.global_position.y
	if e.outdoor:
		gy = Game.I.spells.ground_at(e.global_position.x, e.global_position.z, e.global_position.y + 1.5)
	else:
		var h := Game.I.spells.ray(e.global_position + Vector3(0, 0.5, 0), e.global_position + Vector3(0, -8.0, 0))
		gy = h.position.y if not h.is_empty() else e.global_position.y - hover_y
	var want := gy + hover_y
	if t and is_instance_valid(t) and state == "swoop":
		want = t.center().y - 0.3
	var k := minf(1.0, dt * 5.0)
	e.velocity.x += (wish.x - e.velocity.x) * k
	e.velocity.z += (wish.z - e.velocity.z) * k
	e.velocity.y += ((want - e.global_position.y) * 3.0 - e.velocity.y) * minf(1.0, dt * 4.0)
	if e.statuses.has("levitate"):
		e.velocity.y = maxf(e.velocity.y, 2.0)
	# a wraith drifts through walls when they block it
	if kind == "wraith":
		var phase := wish.length_squared() > 0.5 and e._blocked_at(wish.normalized())
		e.collision_mask = 0 if phase else 1
	e.move_and_slide()


# ---------------------------------------------------------------- animation
func _animate(dt: float) -> void:
	rig.rotation.y = e.yaw
	var t := e.target
	rig.look_at_point = t.eye() if t and is_instance_valid(t) and t.alive else Vector3.INF
	rig.scale = Vector3.ONE * e.scale_base * e.size_scale
	var on_floor := e.is_on_floor() or fly > 0.0
	rig.animate(dt, Vector2(e.velocity.x, e.velocity.z).length(), e.can_act(), on_floor)
	if state == "rising":
		rig.position.y = -1.7 * clampf(state_t / 1.7, 0.0, 1.0) * e.scale_base
	elif rig.dead_t < 0.0:
		rig.position.y = 0.0
	e._update_bars()


## A summoned skeleton claws its way out of the ground.
func _rise_tick(dt: float) -> void:
	if state_t >= 1.69:
		rig.force_base = "get_up"
		Game.I.audio.sfx("bone_rise", e.global_position, 0.8)
	state_t -= dt
	if randf() < 0.5:
		Game.I.vfx.burst(e.global_position + Vector3(randf() - 0.5, 0.1, randf() - 0.5), 3, Color("6a5a44"), Color("4a3e30"), 2.0, 0.5, 0.6,
			Vector3.UP, 0.6, {additive = false})
	if state_t <= 0.0:
		state = ""
		rig.force_base = ""
	e.integrate(dt, Vector3.ZERO, 40.0)


func _ambient_sounds() -> void:
	if _snd_t > 0.0:
		return
	_snd_t = randf_range(3.0, 7.0)
	var p := e.center()
	var a := Game.I.audio
	match d.snd:
		"bone":
			if Vector2(e.velocity.x, e.velocity.z).length() > 1.0:
				a.sfx("bone_rattle", p, 0.45)
		"spider":
			a.sfx("spider_skitter", p, 0.4 if d.get("small", false) else 0.6, 1.4 if d.get("small", false) else 1.0)
		"wolf":
			a.sfx("wolf_growl", p, 0.4)
		"golem":
			a.sfx("golem_rumble", p, 0.4, 0.85)
		"slime":
			a.sfx("slime_squelch", p, 0.35)
		"wraith":
			if randf() < 0.4:
				a.sfx("wraith_wail", p, 0.35, 1.2)
		"treant":
			a.sfx("treant_creak", p, 0.4)
		"bat":
			a.sfx("bat_flap", p, 0.4)
		"spirit":
			if randf() < 0.5:
				a.voice("whisper", p, 0.25)
		"ghoul":
			a.sfx("ghoul_snarl", p, 0.4)


# ---------------------------------------------------------------- clients
## A joined game: follow the host's creature and show its attacks from rig.combo.
func _puppet_tick(dt: float) -> void:
	e.update_common(dt)
	var want := e._net_pos + e._net_vel * 0.05
	e.global_position = e.global_position.lerp(want, minf(1.0, dt * 12.0))
	if e.global_position.distance_to(want) > 6.0:
		e.global_position = want
	e.velocity = e._net_vel
	if rig.combo != seen_combo:
		seen_combo = rig.combo
		var id: int = rig.combo % 16
		var phase: int = (rig.combo / 16) % 2
		var pitch := float((rig.combo / 4096) % 256) / 255.0 * PI - PI * 0.5
		aim_pitch = pitch
		if phase == 0:
			_windup_fx(id, _clip_for(id), e.windup)
		else:
			_client_release(id, pitch)
			if log_specials:
				var names: Array = ATTACKS.get(ai, [])
				_note("shown " + (names[id] if id < names.size() else "attack%d" % id))
	rig.rotation.y = e.yaw
	rig.scale = Vector3.ONE * e.scale_base * e.size_scale
	rig.animate(dt, Vector2(e._net_vel.x, e._net_vel.z).length(), e.can_act(), absf(e._net_vel.y) < 1.5 or fly > 0.0)
	rig.position.y = 0.0
	e._update_bars()


func _client_release(id: int, pitch: float) -> void:
	# leaps and hops are motion only; the snapshot moves the body
	if (ai == "leaper" or ai == "spider") and id == 1:
		rig.force_base = "leap_air"
		Game.I.get_tree().create_timer(0.6).timeout.connect(func() -> void:
			if is_instance_valid(rig):
				rig.force_base = "")
	_release_fx(id, pitch)


func _clip_for(id: int) -> String:
	match ai:
		"melee": return "shield_bash" if id == 1 else "sword_a"
		"archer": return "bow_aim" if id > 0 else "punch"
		"leaper": return "leap_start" if id == 1 else "zombie_scratch"
		"wraith": return "roar" if id == 2 else ("cast_shoot" if id == 1 else "hook")
		"spider", "spider_queen": return ["bite", "leap_start", "web", "roar", "spit"][clampi(id, 0, 4)]
		"pack": return "howl" if id == 4 else "bite"
		"golem", "colossus": return ["punch", "slam", "throw", "roar"][clampi(id, 0, 3)]
		"treant": return "cast_shoot" if id == 1 else "slam"
		"bone_lord": return ["sword_c", "sword_c", "roar", "cast_enter"][clampi(id, 0, 3)]
		"lich": return "cast_enter" if id == 3 else "cast_shoot"
		"slime": return "squash"
		"bat": return "bite"
		"spirit": return "spit" if id == 1 else "bite"
	return "punch"


# ---------------------------------------------------------------- damage and death
func on_hurt(_dealt: float, source: Actor) -> void:
	var p := e.center()
	match d.snd:
		"bone":
			Game.I.audio.sfx("bone_rattle", p, 0.6)
		"golem":
			Game.I.audio.sfx("debris", p, 0.5)
		"slime":
			Game.I.audio.sfx("slime_squelch", p, 0.5)
		"spider":
			Game.I.audio.sfx("spider_hiss", p, 0.5, 1.2 if d.get("small", false) else 1.0)
		"wolf":
			Game.I.audio.sfx("wolf_growl", p, 0.5, 1.15)
		"treant":
			Game.I.audio.play("chop", p)
		_:
			Game.I.audio.play("hurt", p, 0.5)
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = e.global_position - source.global_position
	rig.hit(dir)
	if source and is_instance_valid(source) and source.alive and source.team != e.team and (e.target == null or randf() < 0.3):
		e.target = source
		e._target_t = 2.0


func on_status(t: String) -> void:
	if t == "freeze":
		Game.I.audio.play("freeze", e.center())
	if t == "burn" and kind in ["treant", "wolf", "ghoul", "giant_spider", "spiderling", "bat"] and randf() < 0.6:
		e._panic = true
		e._panic_t = 0.0
		_cancel()
	if t == "stun" or t == "freeze":
		_cancel()


func _cancel() -> void:
	if atk_id >= 0:
		atk_id = -1
		e.windup = 0.0
		rig.stop_clip()
	e.pending = {}


## Returns true when the death counts (false: a skeleton that will rise again).
func on_death(_source: Actor) -> bool:
	state = ""
	rig.force_base = ""
	atk_id = -1
	e.windup = 0.0
	var p := e.center()
	var a := Game.I.audio
	var v := Game.I.vfx
	_was_alive = false
	match kind:
		"skeleton", "skeleton_archer", "bone_lord":
			a.sfx("bone_collapse", p, 1.0, 0.8 if kind == "bone_lord" else 1.0)
			if kind == "bone_lord":
				a.sfx("boss_roar", p, 1.0, 0.8)
				v.burst(p, 60, Color("ff4020"), Color("8a40ff"), 7.0, 0.8, 0.9)
			var holy := e.last_element in ["holy", "fire"]
			if rise_left > 0 and not holy and not Game.I.mp.puppet():
				rise_left -= 1
				state = "pile"
				state_t = randf_range(4.0, 6.0)
				return false
		"ghoul":
			a.sfx("ghoul_snarl", p, 1.0, 0.8)
			v.burst(p, 20, Color("6a7a3a"), Color("2a3a1a"), 3.0, 0.8, 0.8, Vector3.ZERO, 1.0, {additive = false})
		"wraith":
			a.sfx("wraith_wail", p, 1.0, 0.85)
			for i in 30:
				v.glow(p + Vfx.rand_dir() * 0.5, Vector3(0, randf_range(1.0, 3.0), 0) + Vfx.rand_dir(), Color("9fe6ff"), 0.35, 1.2, 1.0)
		"giant_spider", "spiderling", "spider_queen":
			a.sfx("queen_screech" if kind == "spider_queen" else "spider_hiss", p, 1.0, 0.7 if kind != "spiderling" else 1.5)
			v.burst(p, 24 if kind != "spiderling" else 8, Color("9adf3a"), Color("3a5a1a"), 4.0, 0.5 * e.scale_base, 0.6, Vector3.UP, 0.8,
				{gravity = 9.0})
		"wolf":
			a.sfx("wolf_growl", p, 0.8, 0.7)
		"golem", "stone_colossus":
			a.sfx("golem_slam", p, 1.0, 0.7)
			a.sfx("golem_rumble", p, 1.0, 0.6)
			v.debris("rock", p, 26 if kind == "golem" else 40, 6.0, 0.5 * e.scale_base, 2.0)
			v.burst(p, 30, Color("8a7a66"), Color("6a5d50"), 4.0, 1.5 * e.scale_base, 1.4, Vector3.UP, 1.0, {additive = false, spread = 1.5})
		"slime":
			a.sfx("slime_squelch", p, 1.0, 0.8)
			var c: Array = Creatures.SLIME.get(variant, Creatures.SLIME.green)
			v.burst(p, 26, c[0], c[1], 5.0, 0.5, 0.6, Vector3.UP, 0.9, {gravity = 12.0})
			if size_level < 2 and not Game.I.mp.puppet():
				_split()
		"bat":
			a.sfx("bat_screech", p, 0.8, 0.8)
			v.burst(p, 10, Color("3a3030"), Color("1a1515"), 2.0, 0.4, 0.8, Vector3.ZERO, 1.0, {additive = false})
		"spirit":
			a.sfx("blink", p, 0.6, 1.3)
			v.burst(p, 26, Color(Creatures.ORB.spirit), Color.WHITE, 4.0, 0.25, 0.6, Vector3.UP, 1.0)
			v.flash(p, Color(Creatures.ORB.spirit), 4.0, 6.0, 0.3)
		"treant":
			a.sfx("treant_creak", p, 1.0, 0.7)
			v.debris("leaf", p + Vector3(0, 2.0, 0), 40, 3.0, 0.3, 3.0)
		"lich":
			a.sfx("lich_laugh", p, 1.0, 0.8)
			v.burst(p, 70, Color("40ffb0"), Color("8040ff"), 8.0, 0.7, 1.0)
			v.shockwave(p, Color("40ffb0"), 6.0, 0.6, 0.05)
	return true


func _split() -> void:
	_note("split")
	for i in 2:
		var a := e.yaw + PI * 0.5 + PI * i
		var p := e.global_position + Vector3(cos(a), 0, sin(a)) * 0.7
		var o := {pos = p, tier = e.tier, creature = "slime", team = e.team, variant = variant, size = size_level + 1,
			indoor = not e.outdoor, level = 1.0}
		if home != Vector3.ZERO:
			o.home = home
			o.leash = leash
		var s: Enemy = Game.I.spawn_bot(o)
		s.velocity = Vector3(cos(a), 0, sin(a)) * 4.0 + Vector3(0, 5.0, 0)


## Dead (or a heap of bones waiting to rise).
func _dead_tick(dt: float) -> void:
	e.dead_t += dt
	if kind in ["skeleton", "skeleton_archer", "bone_lord"]:
		_bones_tick(dt)
		return
	if not e._landed and e.dead_t > 0.8 and kind not in ["wraith", "slime", "golem", "stone_colossus", "bat", "spirit"]:
		e._landed = true
		Game.I.audio.body_fall(e.global_position, false)
		Game.I.vfx.burst(e.global_position + Vector3(0, 0.2, 0), 8, Color("8a7a66"), Color("6a5d50"), 2.5, 1.0, 1.0, Vector3.UP, 1.0,
			{additive = false, spread = 1.0})
	match kind:
		"wraith", "lich":
			_fade(1.0 - e.dead_t / 1.6)
		"golem", "stone_colossus", "slime":
			if rig.visible and e.dead_t > 0.05:
				rig.visible = false
		"bat":
			if e.dead_t > 0.5:
				rig.visible = false
		"spirit":
			if e.dead_t > 0.6:
				rig.visible = false
	if e.dead_t > (4.0 if not Game.I.mp.puppet() else 12.0):
		e.remove_me = true
	rig.animate(dt, 0.0, false, true)


func _fade(k: float) -> void:
	if _fade_mats.is_empty():
		for mi in rig.find_children("*", "MeshInstance3D", true, false):
			var m := (mi as MeshInstance3D).get_active_material(0)
			if m is ShaderMaterial and (m as ShaderMaterial).shader and (m as ShaderMaterial).shader.code.contains("uniform float fade"):
				var dup := (m as ShaderMaterial).duplicate()
				_fade_mats.append(dup)
				for i in (mi as MeshInstance3D).get_surface_override_material_count():
					if (mi as MeshInstance3D).get_active_material(i) == m:
						(mi as MeshInstance3D).set_surface_override_material(i, dup)
		if _fade_mats.is_empty():
			_fade_mats.append(null)
	for m in _fade_mats:
		if m:
			(m as ShaderMaterial).set_shader_parameter("fade", clampf(k, 0.0, 1.0))
	if k <= 0.0:
		rig.visible = false


## A skeleton falls apart into a heap; unless fire or holy light finished it, it may rise again once.
func _bones_tick(dt: float) -> void:
	if pile == null and e.dead_t > 0.55:
		pile = Mats.model("res://assets/models/chars/bone_pile.glb")
		CharMats.apply(pile)
		pile.scale = Vector3.ONE * e.scale_base * 0.9
		pile.rotation.y = randf() * TAU
		e.add_child(pile)
		pile.position = Vector3(0, 0.0, 0)
		rig.visible = false
		Game.I.vfx.burst(e.global_position + Vector3(0, 0.3, 0), 12, Color("d8d0b8"), Color("a09880"), 3.0, 0.6, 0.6, Vector3.UP, 1.0,
			{additive = false, spread = 0.8})
	elif pile == null:
		rig.animate(dt, 0.0, false, true)
	var puppet := Game.I.mp.puppet()
	if state == "pile":
		state_t -= dt
		if state_t < 1.2 and randf() < 0.4:
			Game.I.vfx.glow(e.global_position + Vector3(randf() - 0.5, 0.2, randf() - 0.5), Vector3(0, 1.5, 0), Color("6fe0ff"), 0.25, 0.8)
		if state_t <= 0.0 and not puppet:
			_revive()
		return
	if puppet and e.hp > 0.5 and e.dead_t > 1.0:
		_revive()
		return
	if e.dead_t > (5.0 if not puppet else 14.0):
		e.remove_me = true


## Back on its feet (a risen skeleton): the host decides, clients follow the snapshot's health.
func _revive() -> void:
	state = "rising"
	state_t = 1.7
	e.alive = true
	if not Game.I.mp.puppet():
		e.hp = e.max_hp * 0.6
	e.dead_t = 0.0
	e._landed = false
	e.collision_layer = 2
	e.plate.visible = true
	e.bar_bg.visible = true
	e.bar_fg.visible = true
	rig.visible = true
	rig.dead_t = -1.0
	if pile:
		pile.queue_free()
		pile = null
	Game.I.audio.sfx("bone_rise", e.global_position, 1.0)
	Game.I.vfx.burst(e.center(), 24, Color("6fe0ff"), Color("ffffff"), 4.0, 0.5, 0.6)
	if not Game.I.mp.puppet():
		Game.I.ui.feed("☠ [b]%s[/b] rises again!" % e.display_name)
		_note("rise")


## Twisting roots burst from the ground (the treant's grab).
func _root_burst(at: Vector3) -> void:
	var gp := at
	gp.y = Game.I.spells.ground_at(at.x, at.z, at.y + 2.0) if e.outdoor else at.y
	var holder := Node3D.new()
	Game.I.main.add_child(holder)
	holder.global_position = gp
	var mat: Material = CharMats.get_mat("c_bark")
	for i in 7:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.01
		cm.bottom_radius = randf_range(0.08, 0.14)
		cm.height = randf_range(1.4, 2.4)
		cm.radial_segments = 6
		mi.mesh = cm
		mi.material_override = mat
		var a := TAU * i / 7.0 + randf() * 0.4
		var r := randf_range(0.6, 1.6)
		mi.position = Vector3(cos(a) * r, -cm.height * 0.5, sin(a) * r)
		mi.rotation = Vector3(randf_range(-0.5, 0.5), randf() * TAU, randf_range(-0.5, 0.5))
		holder.add_child(mi)
	Game.I.vfx.debris("rock", gp + Vector3(0, 0.2, 0), 10, 4.0, 0.2, 1.0)
	Game.I.vfx.burst(gp + Vector3(0, 0.3, 0), 18, Color("5a4630"), Color("3a2e20"), 3.0, 1.0, 1.0, Vector3.UP, 0.8, {additive = false, spread = 2.0})
	Game.I.audio.sfx("treant_creak", gp, 0.9, 1.2)
	var tw := holder.create_tween()
	for c in holder.get_children():
		var n := c as Node3D
		tw.parallel().tween_property(n, "position:y", n.position.y + (n as MeshInstance3D).mesh.height * 0.75, 0.25).set_trans(Tween.TRANS_BACK)
	tw.tween_interval(2.6)
	for c in holder.get_children():
		var n2 := c as Node3D
		tw.parallel().tween_property(n2, "position:y", n2.position.y - 0.4, 0.8)
	tw.tween_callback(holder.queue_free)
