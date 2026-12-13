class_name Grab
extends Node3D
## Telekinesis: the "grab" effect (public/js/spell-schema.js). It acts on what the caster LOOKS at (a ray from the
## eyes along the aim, with a small aim-assist cone that widens with distance; the first wall stops it):
##   - an enemy actor (players, bots, creatures, decoys): mode "pull" draws it to the caster's feet, "hold" lifts it
##     in front of the caster for `duration` (then drops it, or flings it when `force` > 0), "throw" pulls, then flings
##     it where the caster looks. A held target floats and can still cast. Damage only when a thrown body slams into a
##     wall or the ground (at most THROW_DMG_MAX). Heavy creatures resist, bosses barely move (mass_of).
##   - an item: any Node3D in group "grabbable" with grab_rule(caster) -> {allowed, max_distance, to_hand, net} and
##     grab_to(pos: Vector3); optional grab_take(caster) -> bool runs when a to_hand item reaches the hand.
##     to_hand items fly into the caster's hand (weapons lying on the ground: as if E was pressed next to them);
##     the others are dragged along the ground toward the caster, at most max_distance m and never closer than
##     DRAG_KEEP m (they must still be touched). net "local": only the caster's own computer moves it (weapon pickups
##     are not synced); net "host" (default): only the host moves it (a synced item such as a flag).
## "auto" picks an enemy or an item, "actor" only actors (a friend only with mode "pull", to rescue it), "item" only items.
##
## Network: every computer plays every spell. The host picks the actor and moves it; it tells the others which actor
## it took (MP.grab_target) so every tether ends on the same body. Bodies the host owns move by velocity (enemies
## replicate like knockback); a joined player's own computer steers its player toward the goal the host sends
## (MP.grab_hold_peer / grab_free_peer).

const AIM_ASSIST := 0.55        # m of slack around a target at the caster, plus AIM_WIDEN per meter of distance
const AIM_WIDEN := 0.06
const PULL_KEEP := 2.4          # m: a pulled body stops this far from the caster
const DRAG_KEEP := 2.2          # m: a dragged item stops this far from the caster
const THROW_DMG_MAX := 18.0
const THROW_DMG_SPEED := 9.0    # m/s: a body that hits something faster than this gets hurt
const ITEM_SPEED := 26.0
const MAX_GRABS := 8
const NET_SEND := 1.0 / 15.0
const Look := preload("res://scripts/illusion_look.gd")

var sp: Spells
var grabs: Array = []           # {e, ctx, caster, actor, item, mode, phase, t, ...}
var thrown: Array = []          # host: {actor, src, t, prev, strength}
var held_me := {}               # a joined computer: the host holds my player {goal, gain, vmax, left}
var stats := {}                 # numbers for tests
var _pending := {}              # network: caster instance id -> [actor or null, msec] (the host's choice came first)
var _serial := 0


func clear() -> void:
	for g in grabs:
		_end_visuals(g)
	grabs.clear()
	thrown.clear()
	held_me = {}
	_pending.clear()


# ---------------------------------------------------------------- casting
func cast(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster if is_instance_valid(ctx.caster) else null
	if c == null:
		return
	if grabs.size() >= MAX_GRABS:
		_end(grabs[0])
	var color := sp.col(e)
	var c2 := sp.spell_col2(ctx)
	var st := sp.style(e, ctx)
	var mode: String = e.get("mode", "pull")
	var pick := pick_target(e, ctx)
	_serial += 1
	var g := {e = e, ctx = ctx, caster = c, actor = pick.get("actor"), item = pick.get("item"), mode = mode, phase = "reach",
		t = 0.0, color = color, c2 = c2, style = st, rule = pick.get("rule", {}), serial = _serial, net_t = 0.0,
		eff = 0.0, strength = float(e.get("strength", 0.6)), dur = float(e.get("duration", 2.0)), force = float(e.get("force", 0.0)),
		rng = float(e.get("range", 20.0)), still = 0.0, last = Vector3.INF, reach_k = 0.0, end_at = pick.get("point", Vector3.INF)}
	var puppet: bool = Game.I.mp.puppet()
	if puppet and g.item == null:
		# a joined computer: the host decides which actor is taken; it may have said so already
		var key := c.get_instance_id()
		if _pending.has(key) and Time.get_ticks_msec() - int(_pending[key][1]) < 1500:
			var a = _pending[key][0]
			g.actor = a if a != null and is_instance_valid(a) else null
			_pending.erase(key)
	elif not puppet and Game.I.mp.has_method("grab_target"):
		Game.I.mp.call("grab_target", c, g.actor, g.serial)
	if g.actor:
		g.eff = effect_on(g.actor, g.strength)
		stats.actor_grabs = int(stats.get("actor_grabs", 0)) + 1
	elif g.item:
		stats.item_grabs = int(stats.get("item_grabs", 0)) + 1
	else:
		stats.misses = int(stats.get("misses", 0)) + 1
	_begin_visuals(g)
	grabs.append(g)


## What the grab takes: {actor} or {item, rule} or {point} (nothing: the tether snaps at the point it reached).
func pick_target(e: Dictionary, ctx: Dictionary) -> Dictionary:
	var c: Actor = ctx.caster
	var want: String = e.get("target", "auto")
	var mode: String = e.get("mode", "pull")
	var rng := float(e.get("range", 20.0))
	var origin: Vector3 = c.eye() if ctx.root else ctx.pos
	var dir: Vector3 = ctx.dir
	if ctx.root:
		var aim: Dictionary = c.get_aim()
		var f = aim.get("fwd", aim.dir)
		dir = f if f is Vector3 and (f as Vector3).length() > 0.1 else aim.dir
		dir = dir.normalized()
	# a grab inside a hit (onHit) takes what was hit
	var hit = ctx.get("hit_actor")
	if hit is Actor and is_instance_valid(hit) and hit.alive and hit != c and hit.team != ctx.team and want != "item":
		return {actor = hit}
	var h := sp.ray(origin, origin + dir * rng)
	var wall: float = rng if h.is_empty() else origin.distance_to(h.position)
	var best := {}
	var best_s := INF
	if want != "item":
		var allies: Array = []
		var pref = ctx.get("target")
		for a in sp.actors():
			if not is_instance_valid(a) or not a.alive or a == c:
				continue
			if a.team == ctx.team:
				if want == "actor" and mode == "pull":
					allies.append(a)
				continue
			if sp.kinds.is_invisible(a):
				continue
			var s := _score(origin, dir, a.center(), a.radius * a.size_scale + 0.2, rng, wall, ctx.team)
			if s < INF and a == pref:
				s *= 0.5
			if s < best_s:
				best_s = s
				best = {actor = a}
		if best.is_empty():
			for a in allies:
				var s := _score(origin, dir, a.center(), a.radius * a.size_scale + 0.2, rng, wall, ctx.team)
				if s < best_s:
					best_s = s
					best = {actor = a}
	if want != "actor":
		for it in get_tree().get_nodes_in_group("grabbable"):
			if not (it is Node3D) or not is_instance_valid(it) or not (it as Node3D).is_inside_tree():
				continue
			var rule := rule_of(it, c)
			if not rule.allowed:
				continue
			var p: Vector3 = (it as Node3D).global_position + Vector3(0, 0.5, 0)
			var s := _score(origin, dir, p, 0.6, rng, wall + 1.0, ctx.team)
			if s < best_s:
				best_s = s
				best = {item = it, rule = rule}
	if best.is_empty():
		best = {point = origin + dir * minf(rng, wall)}
	return best


## How well a point fits the aim (lower is better; INF = not in the cone, out of range or behind a wall or barrier).
func _score(origin: Vector3, dir: Vector3, p: Vector3, r: float, rng: float, wall: float, team: int) -> float:
	var to := p - origin
	var t := to.dot(dir)
	if t < 0.3 or t > rng + r:
		return INF
	var perp := (to - dir * t).length()
	var allow := r + AIM_ASSIST + t * AIM_WIDEN
	if perp > allow:
		return INF
	var d := to.length()
	if t > wall + r + 0.3:
		return INF
	# a straight line from the eyes to it, stopped at the first wall or enemy barrier
	var n := to / maxf(d, 0.001)
	if not sp.ray(origin, p - n * minf(r, d * 0.5)).is_empty():
		return INF
	if sp.kinds.clip_beam(origin, n, d, team) < d - 0.1:
		return INF
	return perp / allow + t / maxf(rng, 1.0) * 0.35


static func rule_of(it: Node, caster: Actor) -> Dictionary:
	var r := {allowed = true, max_distance = 30.0, to_hand = false, net = "host"}
	if it.has_method("grab_rule"):
		var got = it.call("grab_rule", caster)
		if got is Dictionary:
			r.merge(got, true)
	r.allowed = bool(r.allowed)
	r.max_distance = float(r.max_distance)
	r.to_hand = bool(r.to_hand)
	return r


## How heavy a body is for telekinesis: a wizard or a common creature 1, big ones 2-3, bosses 12.
static func mass_of(a: Actor) -> float:
	var m := 1.0
	var kind = a.get("creature")
	if kind is String and kind != "":
		var d := Creatures.info(kind)
		if d.get("boss", false):
			m = 20.0
		elif d.get("heavy", false):
			m = 3.0
		elif d.get("small", false):
			m = 0.6
		elif float(d.get("scale", 1.0)) >= 1.3:
			m = 1.8
	if a.get("boss") == true:
		m = maxf(m, 20.0)
	if a.get("dummy") == true:
		m = maxf(m, 6.0)
	return m * a.size_scale * a.size_scale


## 0..1: how far the grab's strength moves this body (1 = fully; bosses about 0.05 to 0.08).
static func effect_on(a: Actor, strength: float) -> float:
	return clampf(strength * 1.6 / mass_of(a), 0.04, 1.0)


# ---------------------------------------------------------------- per frame
func tick(dt: float) -> void:
	for g in grabs.duplicate():
		if not _update(g, dt):
			_end(g)
	_tick_thrown(dt)
	_tick_held_me(dt)


func _update(g: Dictionary, dt: float) -> bool:
	g.t += dt
	var c: Actor = g.caster if is_instance_valid(g.caster) else null
	if c == null or not c.alive:
		_release(g, false)
		return false
	g.reach_k = minf(1.0, g.reach_k + dt * 7.0)
	if g.item != null:
		return _update_item(g, dt, c)
	if g.actor == null:
		# nothing to take: the tether flicks out to where it reached and snaps back
		return g.t < 0.35
	var a: Actor = g.actor if is_instance_valid(g.actor) else null
	if a == null or not a.alive:
		return false
	var puppet: bool = Game.I.mp.puppet()
	var aim := _aim(c)
	var goal: Vector3
	var gain := 6.0
	var vmax := 18.0
	match g.mode:
		"pull":
			var f := Vector3(aim.x, 0, aim.z).normalized() if Vector2(aim.x, aim.z).length() > 0.05 else c.forward()
			goal = c.global_position + f * (PULL_KEEP + a.radius) + Vector3(0, a.height * 0.55 + 0.3, 0)
			gain = 5.0
			vmax = 0.3 + 21.0 * g.eff
			var flat := Vector2(a.global_position.x - c.global_position.x, a.global_position.z - c.global_position.z).length()
			if g.t > 0.15 and (flat < PULL_KEEP + a.radius + 0.4 or g.t > 1.4 or g.still > 0.25):
				_release(g, false)
				return false
		_:
			goal = c.eye() + aim * (2.4 + a.radius * 2.0) + Vector3(0, 0.3, 0)
			gain = 7.0 * maxf(g.eff, 0.3)
			vmax = 0.3 + 18.0 * g.eff
			var hold_for: float = g.dur if g.mode == "hold" else 0.25
			if g.phase == "reach" and (a.center().distance_to(goal) < 1.2 or g.t > 0.8):
				g.phase = "hold"
				g.hold_t = 0.0
			if g.phase == "hold":
				g.hold_t = float(g.get("hold_t", 0.0)) + dt
				if g.hold_t >= hold_for or g.still > 0.6 and g.t > 1.0 and g.eff < 0.2:
					_release(g, g.mode == "throw" or g.force > 0.0)
					return false
			if g.t > (g.dur if g.mode == "hold" else 0.0) + 1.2:
				_release(g, g.mode == "throw" or g.force > 0.0)
				return false
	g.goal = goal
	# stuck against a wall: it stays there (a grab never drags a body through walls)
	var moved: float = 0.0 if g.last == Vector3.INF else a.global_position.distance_to(g.last)
	g.still = g.still + dt if moved < 0.02 and g.t > 0.1 else 0.0
	g.last = a.global_position
	if not puppet:
		_steer(g, a, goal, gain, vmax, dt)
	_tick_visuals(g, dt)
	return true


## The caster's look direction (for the player: the camera; for the others: the aim).
func _aim(c: Actor) -> Vector3:
	var aim: Dictionary = c.get_aim()
	var f = aim.get("fwd", aim.get("dir", c.forward()))
	if f is Vector3 and (f as Vector3).length() > 0.1:
		return (f as Vector3).normalized()
	return c.forward()


## Host or single player: move the body toward the goal (a joined player's computer does it for its own body).
func _steer(g: Dictionary, a: Actor, goal: Vector3, gain: float, vmax: float, dt: float) -> void:
	if a is RemotePlayer:
		g.net_t -= dt
		if g.net_t <= 0.0:
			g.net_t = NET_SEND
			if Game.I.mp.has_method("grab_hold_peer"):
				Game.I.mp.call("grab_hold_peer", (a as RemotePlayer).peer_id, goal, gain, vmax, 0.35)
		return
	var want := steer_vel(a.center(), goal, gain, vmax, a.velocity, g.eff, dt)
	a.velocity = want


## The velocity that carries a body's center toward goal (weak grabs only nudge, gravity is held off).
static func steer_vel(center: Vector3, goal: Vector3, gain: float, vmax: float, cur: Vector3, eff: float, dt: float) -> Vector3:
	var v := (goal - center) * gain
	if v.length() > vmax:
		v = v.normalized() * vmax
	var k := clampf(eff * 1.2, 0.08, 1.0)
	var out := cur.lerp(v, k)
	if eff > 0.25:
		out.y += Actor.GRAVITY * dt * minf(1.0, eff * 1.5)
	return out


## The grab lets go: a throw flings the body where the caster looks; otherwise it drops (pull: lands at the feet).
func _release(g: Dictionary, fling: bool) -> void:
	if g.get("released", false):
		return
	g.released = true
	var a: Actor = g.actor if g.actor != null and is_instance_valid(g.actor) else null
	var c: Actor = g.caster if is_instance_valid(g.caster) else null
	if a == null or not a.alive or c == null:
		return
	var v := Vector3.ZERO
	if fling and g.force > 0.0:
		var dir := _aim(c)
		dir = (dir + Vector3(0, 0.22, 0)).normalized()
		v = dir * g.force * (0.25 + 0.45 * g.eff)
		Game.I.audio.sfx("whoosh", a.center(), 0.9, 0.8)
		Game.I.vfx.burst(a.center(), 18, SpellFx.bright(g.color, g.c2), g.c2, 6.0, 0.3, 0.35, dir, 0.5)
		stats.throws = int(stats.get("throws", 0)) + 1
	elif g.mode == "pull":
		v = a.velocity * 0.15
	if Game.I.mp.puppet():
		return
	if a is RemotePlayer:
		if Game.I.mp.has_method("grab_free_peer"):
			Game.I.mp.call("grab_free_peer", (a as RemotePlayer).peer_id, v)
	else:
		a.velocity = v
	if v.length() > THROW_DMG_SPEED:
		thrown.append({actor = a, src = c, t = 0.0, prev = v.length(), strength = g.strength})


## Host: a thrown body that slams into a wall or the ground gets hurt (once, clamped).
func _tick_thrown(dt: float) -> void:
	for th in thrown.duplicate():
		th.t += dt
		var a: Actor = th.actor if is_instance_valid(th.actor) else null
		if a == null or not a.alive or th.t > 4.0:
			thrown.erase(th)
			continue
		var s := a.velocity.length()
		if th.t > 0.08 and th.prev > THROW_DMG_SPEED and s < th.prev * 0.45:
			var dmg := clampf((th.prev - THROW_DMG_SPEED) * 1.1, 2.0, THROW_DMG_MAX) * (0.6 + 0.4 * float(th.strength))
			Actor.hint_element = "physical"
			a.take_damage(dmg, th.src if is_instance_valid(th.src) else null, Color(0.85, 0.8, 0.7))
			var p := a.global_position + Vector3(0, 0.3, 0)
			Game.I.vfx.burst(p, 16, Color("8a7a66"), Color("6a5d50"), 4.0, 0.8, 0.7, Vector3.UP, 1.0, {additive = false})
			Game.I.vfx.debris("rock", p, 6, 4.0, 0.15, 1.0, Vector3.UP, 0.9)
			Game.I.audio.body_fall(p, true)
			Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.15)
			stats.slams = int(stats.get("slams", 0)) + 1
			stats.slam_dmg = float(stats.get("slam_dmg", 0.0)) + dmg
			thrown.erase(th)
			continue
		th.prev = maxf(s, th.prev * 0.97) if s > th.prev * 0.45 else th.prev


# ---------------------------------------------------------------- items
func _update_item(g: Dictionary, dt: float, c: Actor) -> bool:
	var it = g.item
	if not is_instance_valid(it) or not (it as Node3D).is_inside_tree():
		return false
	var node: Node3D = it
	var rule: Dictionary = g.rule
	var acts: bool = (rule.get("net", "host") == "local" and c == Game.I.player) or (rule.get("net", "host") != "local" and not Game.I.mp.puppet())
	if rule.to_hand:
		if acts:
			var hand := c.hand_pos()
			var p := node.global_position + Vector3(0, 0.5, 0)
			var to := hand - p
			var step := ITEM_SPEED * dt * minf(1.0, g.t * 3.0 + 0.3)
			if to.length() <= maxf(step, 0.6):
				_take(it, c)
				return false
			node.call("grab_to", node.global_position + to.normalized() * step)
		elif g.t > 1.5:
			return false
	else:
		if not g.has("drag_to"):
			g.drag_from = node.global_position
			g.drag_to = _drag_goal(node.global_position, c, float(rule.max_distance))
			g.drag_len = maxf(0.3, g.drag_from.distance_to(g.drag_to))
		var k := minf(1.0, g.t * 9.0 / g.drag_len)
		if acts:
			var q: Vector3 = (g.drag_from as Vector3).lerp(g.drag_to, k)
			q.y = sp.ground_at(q.x, q.z, q.y + 1.0)
			node.call("grab_to", q)
		if k >= 1.0:
			stats.drags = int(stats.get("drags", 0)) + 1
			return false
	_tick_visuals(g, dt)
	return true


## Where a drag-only item ends: toward the caster along the ground, at most max_d, never nearer than DRAG_KEEP; a wall stops it.
func _drag_goal(from: Vector3, c: Actor, max_d: float) -> Vector3:
	var to := Vector3(c.global_position.x - from.x, 0, c.global_position.z - from.z)
	var dist := to.length()
	var go := clampf(minf(max_d, dist - DRAG_KEEP), 0.0, max_d)
	if go <= 0.01:
		return from
	var dir := to / dist
	var up := Vector3(0, 0.5, 0)
	var end := from + dir * (go + 0.4)
	end.y = sp.ground_at(end.x, end.z, from.y + 3.0)
	var h := sp.ray(from + up, end + up)
	if not h.is_empty():
		go = maxf(0.0, from.distance_to(Vector3(h.position.x, from.y, h.position.z)) - 0.5)
	return from + dir * go


func _take(it, c: Actor) -> void:
	var ok := false
	if it.has_method("grab_take"):
		ok = bool(it.call("grab_take", c))
	else:
		it.call("grab_to", c.global_position)
		ok = true
	if ok:
		stats.taken = int(stats.get("taken", 0)) + 1
		Game.I.vfx.burst(c.hand_pos(), 14, Color(1.0, 0.9, 0.6), Color.WHITE, 3.0, 0.3, 0.3)


## A weapon lying on the ground (Weapons.Pickup, see its grab hooks): only the local player's own grab takes it.
static func pickup_rule(_p: Node3D, caster) -> Dictionary:
	return {allowed = caster != null and caster == Game.I.player and Game.I.player.alive, max_distance = 30.0, to_hand = true, net = "local"}


## The pickup reaches the hand: the same as pressing E next to it (the old weapon drops at the feet).
static func take_pickup(p: Node3D, caster) -> bool:
	var g := Game.I
	if caster != g.player or not g.player.alive or not g.pickups.has(p):
		return false
	var old: Dictionary = g.player.weapon
	var w: Dictionary = p.get("weapon")
	g.player.set_weapon(w)
	g.pickups.erase(p)
	p.queue_free()
	var drop := g.player.global_position
	drop.y = g.spells.ground_at(drop.x, drop.z, drop.y + 0.5)
	g.call("_add_pickup", old, drop)
	g.audio.play("pickup", g.player.center())
	var d: Dictionary = Weapons.DATA[w.type]
	g.ui.feed("Your spell brings you the [b]%s[/b]." % d.name)
	return true


# ---------------------------------------------------------------- network
## A joined computer: the host says which actor this caster's grab took (null = none).
func net_target(caster: Actor, target: Actor) -> void:
	if caster == null:
		return
	for i in range(grabs.size() - 1, -1, -1):
		var g: Dictionary = grabs[i]
		if g.caster == caster and g.item == null and g.t < 1.5:
			if g.actor != target:
				_set_glow(g, false)
				g.actor = target
				g.eff = effect_on(target, g.strength) if target else 0.0
				_set_glow(g, true)
			return
	_pending[caster.get_instance_id()] = [target, Time.get_ticks_msec()]
	if _pending.size() > 32:
		_pending.clear()


## A joined computer: the host holds my player (sent about 15 times a second while it lasts).
func held_by_host(goal: Vector3, gain: float, vmax: float, left: float) -> void:
	held_me = {goal = goal, gain = gain, vmax = vmax, left = left}


func freed_by_host(v: Vector3) -> void:
	held_me = {}
	var p: Player = Game.I.player
	if p and p.alive:
		p.velocity = v


func _tick_held_me(dt: float) -> void:
	if held_me.is_empty():
		return
	held_me.left -= dt
	var p: Player = Game.I.player
	if held_me.left <= 0.0 or p == null or not p.alive:
		held_me = {}
		return
	p.velocity = steer_vel(p.center(), held_me.goal, held_me.gain, held_me.vmax, p.velocity, 1.0, dt)


# ---------------------------------------------------------------- looks
func _begin_visuals(g: Dictionary) -> void:
	var node := Node3D.new()
	var core := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 1.0
	cm.bottom_radius = 1.0
	cm.height = 1.0
	cm.radial_segments = 8
	core.mesh = cm
	var mat := sp.fx.beam_mat(g.color, g.c2, g.style)
	core.material_override = mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core)
	var outer := MeshInstance3D.new()
	outer.mesh = cm
	outer.material_override = Vfx.fresnel_mat(SpellFx.bright(g.color, g.c2), 2.0)
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(outer)
	add_child(node)
	g.node = node
	g.core = core
	g.outer = outer
	g.mat = mat
	g.crackle = 0.0
	g.light = sp.lights.request(null, g.caster.hand_pos(), SpellFx.bright(g.color, g.c2), 1.6, 6.0, g.style, 0.0, 1.5)
	var hand: Vector3 = g.caster.hand_pos()
	Game.I.audio.sfx("whoosh", hand, 0.7, 1.25)
	Game.I.audio.sfx("chant", hand, 0.25, 1.4)
	Game.I.vfx.burst(hand, 12, SpellFx.bright(g.color, g.c2), g.c2, 3.0, 0.25, 0.3)
	_set_glow(g, true)
	_tick_visuals(g, 0.0)


## The tether from the staff to the target, crackling in the spell's colors; the target glows and motes circle it.
func _tick_visuals(g: Dictionary, dt: float) -> void:
	if not is_instance_valid(g.get("node")):
		return
	var c: Actor = g.caster if is_instance_valid(g.caster) else null
	if c == null:
		return
	var a: Vector3 = c.hand_pos()
	var b := _target_point(g)
	if b == Vector3.INF:
		return
	b = a.lerp(b, g.reach_k)
	var d := b - a
	var L := d.length()
	if L < 0.05:
		g.node.visible = false
		return
	g.node.visible = true
	var dir := d / L
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	g.node.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, PI / 2.0), a + d * 0.5)
	var fade := 1.0 if g.actor != null or g.item != null else clampf(1.0 - g.t / 0.35, 0.0, 1.0)
	var w := (0.045 + 0.015 * sin(g.t * 31.0)) * fade
	g.core.scale = Vector3(w, L, w)
	g.outer.scale = Vector3(w * 2.6, L, w * 2.6)
	g.mat.set_shader_parameter("length_m", L)
	g.mat.set_shader_parameter("alpha", fade)
	g.light.pos = b
	g.crackle -= dt
	var vfx: Vfx = Game.I.vfx
	if g.crackle <= 0.0 and fade > 0.3:
		g.crackle = 0.09
		sp.fx.bolt(a, b, SpellFx.bright(g.color, g.c2).lerp(Color.WHITE, 0.2), 0.035, 0.1, false)
	if randf() < 0.6:
		vfx.glow(a.lerp(b, randf()), Vfx.rand_dir() * 0.4, g.c2 if randf() < 0.5 else g.color, 0.08, 0.35)
	if g.actor != null or g.item != null:
		# motes circle the held thing
		var ang: float = g.t * 7.0 + randf() * 0.6
		var r := 0.7
		if g.actor != null and is_instance_valid(g.actor):
			r = (g.actor as Actor).radius * (g.actor as Actor).size_scale + 0.45
		vfx.glow(b + Vector3(cos(ang) * r, randf_range(-0.6, 0.6), sin(ang) * r), Vector3(0, 0.6, 0), SpellFx.bright(g.color, g.c2), 0.12, 0.45)
		if g.actor != null and is_instance_valid(g.actor):
			_keep_glow(g)


func _target_point(g: Dictionary) -> Vector3:
	if g.actor != null:
		return (g.actor as Actor).center() if is_instance_valid(g.actor) else Vector3.INF
	if g.item != null:
		return (g.item as Node3D).global_position + Vector3(0, 0.5, 0) if is_instance_valid(g.item) else Vector3.INF
	return g.end_at


## The held body glows with the spell's rim light.
func _set_glow(g: Dictionary, on: bool) -> void:
	var a = g.actor
	if a == null or not is_instance_valid(a):
		return
	var rig = (a as Actor).get("rig")
	if not (rig is Rig):
		return
	if on:
		if not g.has("glow"):
			g.glow = Look.rim_mat(SpellFx.bright(g.color, g.c2), 6.0)
		_keep_glow(g)
	elif g.has("glow"):
		for mi in (rig as Rig)._meshes:
			if is_instance_valid(mi) and (mi as GeometryInstance3D).material_overlay == g.glow:
				(mi as GeometryInstance3D).material_overlay = (rig as Rig)._overlay


func _keep_glow(g: Dictionary) -> void:
	var rig = (g.actor as Actor).get("rig")
	if not (rig is Rig) or not g.has("glow"):
		return
	for mi in (rig as Rig)._meshes:
		if is_instance_valid(mi) and (mi as GeometryInstance3D).material_overlay != g.glow:
			(mi as GeometryInstance3D).material_overlay = g.glow


func _end(g: Dictionary) -> void:
	if not g.get("released", false) and g.actor != null:
		_release(g, false)
	_end_visuals(g)
	grabs.erase(g)


func _end_visuals(g: Dictionary) -> void:
	_set_glow(g, false)
	if g.has("light"):
		sp.lights.release(g.light)
	if is_instance_valid(g.get("node")):
		var tgt := _target_point(g)
		if tgt != Vector3.INF and g.actor != null:
			Game.I.vfx.burst(tgt, 10, SpellFx.bright(g.color, g.c2), Color.WHITE, 2.5, 0.25, 0.3)
		g.node.queue_free()
