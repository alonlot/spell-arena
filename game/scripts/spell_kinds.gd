class_name SpellKinds
extends Node3D
## The newer spell kinds (see public/js/spell-schema.js): barrier, support, illusion (decoy, mirror,
## invisible, army, fakewall), creature summons and morph (body parts, see Morph). Spells owns one of
## these (Spells.kinds) and calls it from exec() and its tick.
##
## Network: every computer plays every spell (the JSON goes to all), so most of this runs everywhere.
## Only the host applies damage, heals, statuses and spawns creatures (Actor guards most of it).
## The host tells the others when a decoy pops (MP.kinds_event).
##
## AI hooks (enemy.gd and the creature framework call these on the host):
##   ai_pick_target(ai)  the actor an AI should attack: the nearest visible foe; decoys draw aggro,
##                       ranged attackers prefer flyers, invisible wizards and fake walls hide. When
##                       nothing is visible it returns a placeholder that is not alive (the AI idles).
##   ai_can_see(ai, a)   false when a is invisible or behind a hostile fake wall.

const Rules := preload("res://scripts/spell_rules.gd")
const Look := preload("res://scripts/illusion_look.gd")
const MAX_CREATURES := 8          # alive per caster
const MAX_BARRIERS := 10
const MAX_DECOYS := 6
const ALLY_SCALE := 1.15         # summoned creatures stand a little taller than their wild kin
const ALLY_LEASH := 16.0         # m: how far a summoned creature chases away from its caster
const SUMMON_DELAY := 0.55
const RISE_T := 1.2
const HARMFUL := ["burn", "poison", "freeze", "slow", "stun", "levitate", "blind", "shrink", "weaken"]
const ECHO_TYPES := ["projectile", "beam", "explosion", "zone", "chain", "rain"]

var sp: Spells
var barriers: Array = []
var auras: Array = []
var decoys: Array = []           # Decoy actors
var mirrors: Array = []          # {caster, node, rigs, t, dur, color}
var armies: Array = []           # {rigs, t, dur, dir, team, caster, ...}
var fakewalls: Array = []        # {a, b, h, team, node, t, dur}
var invis := {}                  # actor instance id -> {actor, t, dur, color}
var fear := {}                   # actor instance id -> {actor, t, from}
var summoned: Array = []         # {bot, owner, t, dur, rise}
var bleeds: Array = []           # {actor, src, t, tick, dps}
var morphs := {}                 # actor instance id -> Morph
var stats := {}                  # numbers for tests
var fp_tasks: Array = []         # Callable(dt) -> bool, short first-person effects of morphs
var _nobody: Actor
var _ghost_mat: ShaderMaterial
var _serial := 0


func _ready() -> void:
	_nobody = Actor.new()
	_nobody.name = "NoTarget"
	_nobody.alive = false
	_nobody.collision_layer = 0
	_nobody.collision_mask = 0
	_nobody.team = -99
	add_child(_nobody)


func clear() -> void:
	for b in barriers:
		_free_barrier(b)
	barriers.clear()
	for a in auras:
		if is_instance_valid(a.node):
			a.node.queue_free()
	auras.clear()
	for d in decoys:
		if is_instance_valid(d):
			Game.I.actors.erase(d)
			d.queue_free()
	decoys.clear()
	for m in mirrors:
		_free_nodes(m.rigs)
	mirrors.clear()
	for a in armies:
		_free_nodes(a.rigs)
	armies.clear()
	for f in fakewalls:
		if is_instance_valid(f.node):
			f.node.queue_free()
	fakewalls.clear()
	for k in invis.keys():
		_free_haze(invis[k])
		_set_cloak(invis[k].actor, 0.0)
	invis.clear()
	fear.clear()
	summoned.clear()
	_risers.clear()
	for a in _allies:
		if is_instance_valid(a.ring):
			a.ring.queue_free()
		if a.get("el") is Dictionary:
			ElementAlly.detach(sp, a.el)
	_allies.clear()
	bleeds.clear()
	for k in morphs.keys():
		(morphs[k] as Morph).finish(true)
	morphs.clear()
	fp_tasks.clear()


func _free_nodes(list: Array) -> void:
	for n in list:
		if is_instance_valid(n):
			n.queue_free()


static func _col(e: Dictionary, def := Color.WHITE) -> Color:
	var v = e.get("color", null)
	return Color(v) if v is String and (v as String).begins_with("#") else def


func _c2(ctx: Dictionary) -> Color:
	return sp.spell_col2(ctx)


func _is_player(a) -> bool:
	return a is Player or a is RemotePlayer


## Friendly wizards of a team (players and joined players), alive or not.
func _wizards(team: int) -> Array:
	return Game.I.actors.filter(func(a: Actor) -> bool: return is_instance_valid(a) and _is_player(a) and a.team == team)


## "ally": the nearest friendly wizard in front of the caster (co-op), else the caster.
func _ally(c: Actor, need_alive := true) -> Actor:
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	var best: Actor = c
	var bd := 40.0
	for a in _wizards(c.team):
		if a == c or (need_alive and not a.alive):
			continue
		var to: Vector3 = a.global_position - c.global_position
		to.y = 0.0
		var d := to.length()
		if d < 0.1 or d > bd or to.normalized().dot(fwd) < 0.2:
			continue
		bd = d
		best = a
	return best


# ================================================================ barrier
## A dome (half sphere on the ground), a bubble (around one wizard, moves with them) or a ward (a glowing
## line). Friends walk through; it stops projectiles of enemies (or all of them), and beams. With absorb it
## stores the damage it blocks and releases it as a burst when it ends or breaks.
func barrier(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	if barriers.size() >= MAX_BARRIERS:
		_end_barrier(barriers[0], false)
	var shape: String = e.get("shape", "dome")
	var at: String = e.get("at", "self")
	var R := clampf(float(e.get("radius", 4.0)), 1.5, 10.0)
	var color := _col(e, Color("8fd8ff"))
	var c2 := _c2(ctx)
	var lk := SpellFx.look_of(ctx.spell, e)
	var owner: Actor = null
	var center: Vector3
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	if at == "ally":
		owner = _ally(c)
		center = owner.global_position
	elif at == "aim" and shape != "bubble":
		center = sp.place(e, ctx, true)
	else:
		owner = c
		center = c.global_position
	if shape == "bubble":
		if owner == null:
			owner = c
		R = clampf(R, 1.2, 3.0)
	center.y = sp.ground_at(center.x, center.z, center.y + 1.0)
	var length := clampf(float(e.get("length", 8.0)), 2.0, 20.0)
	var H := clampf(length * 0.3 + 1.6, 2.6, 4.5)
	if shape == "ward" and at != "aim":
		center += fwd * 3.0
		center.y = sp.ground_at(center.x, center.z, center.y + 1.5)
	var node := Node3D.new()
	add_child(node)
	var mesh := MeshInstance3D.new()
	var smat := SpellFx.surface_mat(lk, "sphere" if shape != "ward" else "wall", true)
	var mat: ShaderMaterial
	if shape == "ward":
		var q := QuadMesh.new()
		q.size = Vector2(length, H)
		mesh.mesh = q
		mesh.position = Vector3(0, H * 0.5, 0)
	else:
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 1.0 if shape == "dome" else 2.0
		sm.is_hemisphere = shape == "dome"
		sm.radial_segments = 48
		sm.rings = 16 if shape == "dome" else 24
		mesh.mesh = sm
	if smat:
		smat.set_shader_parameter("energy", 0.8)
		if shape == "ward":
			smat.set_shader_parameter("uv_scale", Vector2(length / 2.0, H / 2.0))
		mat = smat
	else:
		mat = sp.fx.shield_mat(color.lerp(c2, 0.25))
		mat.set_shader_parameter("energy", 1.6)
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mesh)
	# a second, faint inner shell gives the dome depth (and the hex cells read from inside too)
	var inner: MeshInstance3D = null
	if shape != "ward":
		inner = MeshInstance3D.new()
		inner.mesh = mesh.mesh
		inner.material_override = Vfx.fresnel_mat(color.lerp(Color.WHITE, 0.2), 0.45)
		inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inner.scale = Vector3.ONE * 0.97
		mesh.add_child(inner)
	var posts: Array = []
	var yaw := atan2(fwd.x, fwd.z)
	if shape == "ward":
		# glowing posts at the two ends and a rune line on the ground
		for s in [-1.0, 1.0]:
			var post := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.06
			cm.bottom_radius = 0.12
			cm.height = H + 0.4
			cm.radial_segments = 8
			post.mesh = cm
			post.material_override = sp.fx.core_mat(SpellFx.style_of(e, ctx.spell), color, c2, 3.0)
			post.position = Vector3(s * length * 0.5, (H + 0.4) * 0.5, 0)
			post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(post)
			posts.append(post)
	node.global_position = center if owner == null else owner.global_position
	if shape == "ward":
		node.rotation.y = yaw   # the quad faces the aim: it stands across the way
	var circle: Node3D = null
	if shape == "dome":
		circle = sp.fx.runes(center + Vector3(0, 0.05, 0), R * 1.02, color, c2, float(e.get("duration", 8.0)) + 0.4, true, Vector3.UP, 8.0, 1.6)
	var light := sp.lights.request(node, Vector3(0, R * 0.6 if shape != "ward" else H * 0.6, 0), SpellFx.bright(color, c2), 1.2, R * 2.2 + 4.0,
		SpellFx.style_of(e, ctx.spell), 0.0, 1.5)
	var b := {e = e, ctx = ctx, shape = shape, node = node, mesh = mesh, mat = mat, posts = posts, circle = circle, light = light,
		owner = owner, center = center, R = R, length = length, H = H, yaw = yaw + PI / 2.0, t = 0.0,
		dur = float(e.get("duration", 8.0)), hp = float(e.get("hp", 120.0)), hp0 = float(e.get("hp", 120.0)),
		team = ctx.team, all = e.get("blocks", "enemy") == "all", absorb = bool(e.get("absorb", false)), stored = 0.0,
		color = color, c2 = c2, hit_t = 10.0, id = _next_serial(), surf = smat != null, layers = null, dying = -1.0}
	_place_barrier(b)
	if not lk.layers.is_empty():
		b.layers = VfxLayers.attach("linger", lk.layers, node, lk.pal, lk.seed, {duration = b.dur, scale = clampf(R / 3.0, 0.5, 2.5), dir = Vector3.UP})
	barriers.append(b)
	stats.barriers = int(stats.get("barriers", 0)) + 1
	# raising it: a flash ring, motes that rise along the shell
	var vfx: Vfx = Game.I.vfx
	vfx.ring(center + Vector3(0, 0.1, 0), color, R + 0.5, 0.5)
	vfx.shockwave(center + Vector3(0, 0.8, 0), color, R, 0.35, 0.03)
	for i in 30:
		var a := randf() * TAU
		var p := center + Vector3(cos(a) * R, 0.2, sin(a) * R) if shape != "ward" else center + Vector3(cos(yaw), 0, -sin(yaw)) * randf_range(-0.5, 0.5) * length
		vfx.glow(p, Vector3(0, randf_range(2.0, 4.0), 0), color.lerp(c2, randf() * 0.5), 0.12, randf_range(0.6, 1.2), 0.8)
	if not sp._custom_sound(ctx.spell, "impact", center, 0.8):
		Game.I.audio.shield_sound(center + Vector3(0, 1, 0), false)
		Game.I.audio.sfx("wall_energy", center, 0.5, 1.2)


func _next_serial() -> int:
	_serial += 1
	return _serial


func _place_barrier(b: Dictionary) -> void:
	if b.shape == "bubble" and b.owner != null and is_instance_valid(b.owner):
		b.center = (b.owner as Actor).center()
	var grow := minf(1.0, b.t / 0.35)
	grow = 1.0 - (1.0 - grow) * (1.0 - grow)
	var fade := 1.0 if b.dying < 0.0 else maxf(0.0, 1.0 - b.dying / 0.4)
	b.node.global_position = b.center
	match b.shape:
		"ward":
			b.mesh.scale = Vector3(1.0, grow, 1.0)
			b.mesh.position.y = b.H * 0.5 * grow
		"bubble":
			b.mesh.scale = Vector3.ONE * b.R * grow
		_:
			b.mesh.scale = Vector3(b.R, b.R, b.R) * grow
	b.mat.set_shader_parameter("alpha", fade * (0.45 + 0.3 * clampf(b.hp / maxf(1.0, b.hp0), 0.0, 1.0)))


## True when this barrier stops things of team (enemy projectiles; with blocks "all" everybody's).
func _stops(b: Dictionary, team: int) -> bool:
	return b.all or team != b.team


## Signed distance of p to the barrier's surface (negative inside a dome or bubble, or behind a ward).
func _side(b: Dictionary, p: Vector3) -> float:
	if b.shape == "ward":
		var n := Vector3(sin(b.yaw - PI / 2.0), 0, cos(b.yaw - PI / 2.0))
		return (p - b.center).dot(n)
	return p.distance_to(b.center) - b.R


func _inside_extent(b: Dictionary, p: Vector3) -> bool:
	if b.shape == "ward":
		var along := Vector3(cos(b.yaw - PI / 2.0), 0, -sin(b.yaw - PI / 2.0))
		var l := absf((p - b.center).dot(along))
		return l <= b.length * 0.5 + 0.2 and p.y >= b.center.y - 0.5 and p.y <= b.center.y + b.H + 0.3
	if b.shape == "dome":
		return p.y >= b.center.y - 0.3
	return true


func _update_barrier(b: Dictionary, dt: float) -> bool:
	b.t += dt
	if b.dying >= 0.0:
		b.dying += dt
		_place_barrier(b)
		if b.dying > 0.4:
			_free_barrier(b)
			return false
		return true
	if b.owner != null and (not is_instance_valid(b.owner) or not b.owner.alive):
		b.owner = null if b.shape != "bubble" else b.owner
		if b.shape == "bubble":
			_end_barrier(b, true)
			return true
	b.hit_t += dt
	b.mat.set_shader_parameter("hit_t", b.hit_t)
	_place_barrier(b)
	# projectiles that cross the shell stop on it
	for p in sp.projectiles:
		if p.dead or not _stops(b, p.team):
			continue
		var key := "_bs%d" % b.id
		var s := _side(b, p.pos)
		var prev = p.get(key, null)
		p[key] = s
		if prev == null or signf(float(prev)) == signf(s) or not _inside_extent(b, p.pos):
			continue
		_block(b, p)
		if b.dying >= 0.0:
			return true
	if b.t >= b.dur:
		_end_barrier(b, false)
		return true
	_repel(b, dt)
	# ambient: motes drift up the shell, sparks on the ward posts
	if randf() < 0.35:
		var vfx: Vfx = Game.I.vfx
		if b.shape == "ward":
			var along := Vector3(cos(b.yaw - PI / 2.0), 0, -sin(b.yaw - PI / 2.0))
			vfx.glow(b.center + along * randf_range(-0.5, 0.5) * b.length + Vector3(0, randf() * b.H, 0), Vector3(0, 0.8, 0), b.color, 0.07, 0.8, 0.5)
		else:
			var d := Vfx.rand_dir()
			if b.shape == "dome":
				d.y = absf(d.y)
			vfx.glow(b.center + d * b.R, d * 0.3 + Vector3(0, 0.5, 0), b.color.lerp(b.c2, randf()), 0.08, 0.9, 0.5)
	return true


## A projectile hits the barrier: it stops there, the shell ripples and loses hp.
func _block(b: Dictionary, p: Dictionary) -> void:
	var dmg := float(p.e.get("damage", 10.0))
	var pos: Vector3 = p.pos
	# it crossed during the last step: back along its path to the shell itself
	var vb: Vector3 = (p.vel as Vector3)
	if vb.length() > 0.1:
		var back0 := -vb.normalized()
		var s_in := signf(_side(b, pos))
		for i in 80:
			if signf(_side(b, pos)) != s_in:
				break
			pos += back0 * 0.05
		p.pos = pos
	var n: Vector3 = (pos - b.center).normalized() if b.shape != "ward" else Vector3(sin(b.yaw - PI / 2.0), 0, cos(b.yaw - PI / 2.0)) * signf(_side(b, pos - p.vel.normalized() * 0.5))
	sp.fx.impact(pos, n, p.color, p.color2, p.style, maxf(0.3, p.size), false, p.look)
	Game.I.audio.shield_hit(pos, 0.9)
	# its blast (or pool) still goes off, on the outside of the shell: the barrier takes it, not those inside
	var follow: Array = []
	for x in p.e.get("onHit", []):
		if x is Dictionary and x.get("type", "") in ["explosion", "zone"]:
			follow.append(x)
	var back: Vector3 = -(p.vel as Vector3).normalized() if (p.vel as Vector3).length() > 0.1 else n
	sp._kill_projectile(p)
	if not follow.is_empty() and int(p.ctx.get("depth", 1)) < 4:
		sp.run_list(follow, sp.child(p.ctx, pos + back * 0.25, back))
	else:
		dmg += Spells.list_damage(p.e.get("onHit", [])) * 0.5
	b.hit_t = 0.0
	b.mat.set_shader_parameter("hit_dir", n)
	b.hp -= dmg
	b.stored += dmg
	stats.blocked = int(stats.get("blocked", 0)) + 1
	Game.I.vfx.burst(pos, 10, b.color, Color.WHITE, 4.0, 0.4, 0.3, n, 0.6)
	if b.hp <= 0.0:
		_end_barrier(b, true)


## A beam stops at the first barrier it crosses that blocks its team. Returns the new length.
func clip_beam(origin: Vector3, dir: Vector3, length: float, team: int) -> float:
	var best := length
	for b in barriers:
		if b.dying >= 0.0 or not _stops(b, team):
			continue
		var s0 := _side(b, origin)
		var steps := int(ceil(best / 0.5))
		for i in range(1, steps + 1):
			var t := minf(best, i * 0.5)
			var q := origin + dir * t
			var s := _side(b, q)
			if signf(s) != signf(s0) and _inside_extent(b, q):
				best = t
				b.hit_t = 0.0 if b.hit_t > 0.15 else b.hit_t
				b.mat.set_shader_parameter("hit_dir", (q - b.center).normalized())
				b.hp -= 0.6
				break
	return best


# ---------------------------------------------------------------- barriers against blasts and placed spells
## Where a spell of team placed from `from` toward `to` lands: on the shell of the first barrier between them
## that stops the team (a little on the caster's side), else `to`. ground: snap to the floor just outside
## the shell (zones). Allies' own spells pass (a barrier stops enemies unless it blocks "all").
func shell_point(from: Vector3, to: Vector3, team: int, ground := false) -> Vector3:
	var best := INF
	var hit := to
	var hb: Dictionary = {}
	for b in barriers:
		if b.dying >= 0.0 or not _stops(b, team):
			continue
		var s0 := _side(b, from)
		var s1 := _side(b, to)
		if signf(s0) == signf(s1):
			continue
		# bisection along the segment to the shell
		var lo := 0.0
		var hi := 1.0
		for i in 18:
			var m := (lo + hi) * 0.5
			if signf(_side(b, from.lerp(to, m))) == signf(s0):
				lo = m
			else:
				hi = m
		var q := from.lerp(to, lo)
		if not _inside_extent(b, q) and not (b.shape == "dome" and _side(b, to) < 0.0 and to.y >= b.center.y - 0.5):
			continue
		if lo < best:
			best = lo
			hit = q
			hb = b
	if hb.is_empty():
		return to
	var back := (from - to).normalized() if from.distance_to(to) > 0.01 else Vector3.UP
	var p := hit + back * 0.2
	if ground:
		if hb.shape == "ward":
			p = hit + Vector3(back.x, 0, back.z).normalized() * 0.4
		else:
			# a dome or a bubble: on the ground just outside its rim, on the caster's side
			var fl: Vector3 = hit - hb.center
			fl.y = 0.0
			if fl.length() < 0.05:
				fl = Vector3(back.x, 0, back.z)
			p = hb.center + fl.normalized() * (float(hb.R) + 0.35)
		p.y = sp.ground_at(p.x, p.z, p.y + 2.0)
	_shell_hit(hb, hit, 0.0)
	stats.placed_stopped = int(stats.get("placed_stopped", 0)) + 1
	return p


## The barriers a blast (or a zone) of team at pos with radius R touches; they take dmg (0: only look).
## Pass the list to sheltered() for each actor the blast would hit.
func blast_guard(pos: Vector3, R: float, team: int, dmg := 0.0) -> Array:
	var out: Array = []
	for b in barriers:
		if b.dying >= 0.0 or not _stops(b, team):
			continue
		var s := _side(b, pos)
		if absf(s) > R + 0.5:
			continue
		if b.shape == "ward":
			var along := Vector3(cos(b.yaw - PI / 2.0), 0, -sin(b.yaw - PI / 2.0))
			if absf((pos - b.center).dot(along)) > b.length * 0.5 + R:
				continue
		elif b.shape == "dome" and pos.y < b.center.y - R:
			continue
		out.append(b)
		if dmg > 0.0:
			var n := _normal_at(b, pos)
			_shell_hit(b, pos - n * s, dmg)
	return out


## True when one of the barriers in guard stands between a blast at pos and actor a.
func sheltered(guard: Array, pos: Vector3, a: Actor) -> bool:
	if guard.is_empty() or not is_instance_valid(a):
		return false
	var q := a.center()
	for b in guard:
		var s0 := _side(b, pos)
		var s1 := _side(b, q)
		if signf(s0) == signf(s1):
			continue
		if b.shape == "ward":
			var t := s0 / (s0 - s1)
			if not _inside_extent(b, pos.lerp(q, t)):
				continue
		elif b.shape == "dome" and q.y < b.center.y - 0.5:
			continue
		stats.sheltered = int(stats.get("sheltered", 0)) + 1
		return true
	return false


func _normal_at(b: Dictionary, p: Vector3) -> Vector3:
	if b.shape == "ward":
		var n := Vector3(sin(b.yaw - PI / 2.0), 0, cos(b.yaw - PI / 2.0))
		return n * signf(_side(b, p)) if absf(_side(b, p)) > 0.01 else n
	var d: Vector3 = p - b.center
	return d.normalized() if d.length_squared() > 0.001 else Vector3.UP


## A blow lands on the shell at p: it ripples there and loses hp (may break).
func _shell_hit(b: Dictionary, p: Vector3, dmg: float) -> void:
	var n := _normal_at(b, p)
	b.hit_t = 0.0
	b.mat.set_shader_parameter("hit_dir", n if b.shape != "ward" else (p - b.center).normalized())
	Game.I.vfx.burst(p, 14, b.color, Color.WHITE, 4.0, 0.45, 0.35, n, 0.7)
	Game.I.audio.shield_hit(p, 0.9)
	if dmg <= 0.0:
		return
	b.hp -= dmg
	b.stored += dmg
	stats.blast_blocked = int(stats.get("blast_blocked", 0)) + 1
	if b.hp <= 0.0:
		_end_barrier(b, true)


## Host: foes cannot walk into a dome or a bubble, nor through a ward (pushed back to the outside).
func _repel(b: Dictionary, dt: float) -> void:
	if Game.I.mp.puppet():
		return
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == b.team or a is Decoy or a.get("dummy") == true:
			continue
		var p: Vector3 = a.global_position
		var key := "_rp%d" % a.get_instance_id()
		var push := Vector3.ZERO
		if b.shape == "ward":
			var along := Vector3(cos(b.yaw - PI / 2.0), 0, -sin(b.yaw - PI / 2.0))
			if absf((p - b.center).dot(along)) > b.length * 0.5 + a.radius or p.y > b.center.y + b.H:
				b.erase(key)
				continue
			var s := _side(b, p + Vector3(0, 0.5, 0))
			var m: float = a.radius + 0.25
			if absf(s) > m:
				b[key] = signf(s)
				continue
			var keep_side: float = b.get(key, signf(s) if s != 0.0 else 1.0)
			var n := Vector3(sin(b.yaw - PI / 2.0), 0, cos(b.yaw - PI / 2.0))
			push = n * keep_side * (m - s * keep_side)
		else:
			if b.shape == "dome" and p.y > b.center.y + b.R * 0.85:
				continue
			var fl: Vector3 = p - b.center
			fl.y = 0.0
			var m: float = b.R + a.radius * 0.6
			var d := fl.length()
			if d >= m:
				continue
			var dir := fl / d if d > 0.05 else Vector3(1, 0, 0)
			push = dir * (m - d)
		if a is Player or a is RemotePlayer:
			if float(b.get(key + "t", 0.0)) <= b.t:
				b[key + "t"] = b.t + 0.25
				a.knockback(push.normalized() + Vector3(0, 0.1, 0), 7.0)
		else:
			a.global_position += push * minf(1.0, dt * 14.0)
			if a.velocity.dot(push) < 0.0:
				a.velocity -= push.normalized() * a.velocity.dot(push.normalized())
		if randf() < dt * 4.0:
			_shell_hit(b, a.center() + push.normalized() * 0.3, 0.0)


func _end_barrier(b: Dictionary, broke: bool) -> void:
	if b.dying >= 0.0:
		return
	b.dying = 0.0
	var vfx: Vfx = Game.I.vfx
	var c: Vector3 = b.center + Vector3(0, b.R * 0.4 if b.shape == "dome" else (0.0 if b.shape == "bubble" else b.H * 0.5), 0)
	if broke:
		vfx.burst(c, 60, b.color, Color.WHITE, 7.0, 0.5, 0.6, Vector3.ZERO, 1.0, {spread = b.R})
		Game.I.audio.sfx("shatter", c, 0.9)
		vfx.shockwave(c, b.color, b.R + 1.5, 0.35, 0.05)
	else:
		vfx.burst(c, 24, b.color, b.c2, 2.0, 0.3, 0.8, Vector3.UP, 0.8, {spread = b.R})
	if b.absorb and b.stored > 1.0:
		# the stored damage comes back out as a blast (capped)
		var dmg := minf(60.0, b.stored * 0.6)
		var ex := {type = "explosion", color = b.color.to_html(false), at = "aim", radius = clampf(b.R + 2.0, 3.0, 12.0), damage = dmg,
			knockback = 16.0, delay = 0.0, repeat = 1, interval = 0.25}
		var cc: Dictionary = sp.child(b.ctx, b.center + Vector3(0, 0.6, 0), Vector3.UP)
		sp.explode(ex, cc)
		stats.absorb_release = dmg


func _free_barrier(b: Dictionary) -> void:
	if b.layers != null:
		VfxLayers.stop(b.layers)
	sp.lights.release(b.light)
	if b.circle != null and is_instance_valid(b.circle):
		b.circle.queue_free()
	if is_instance_valid(b.node):
		b.node.queue_free()


# ================================================================ support
func support(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var kind: String = e.get("kind", "heal")
	var target: String = e.get("target", "self")
	var R := clampf(float(e.get("radius", 8.0)), 2.0, 15.0)
	var amount := clampf(float(e.get("amount", 25.0)), 1.0, 60.0)
	var dur := clampf(float(e.get("duration", 0.0)), 0.0, 20.0)
	var color := _col(e, Color("6dff8a"))
	var c2 := _c2(ctx)
	var list: Array = []
	match target:
		"ally":
			list = [_ally(c, kind != "revive")]
		"allies":
			for a in Game.I.actors:
				if is_instance_valid(a) and a.team == c.team and (a.alive or kind == "revive") and not (a is Decoy) \
						and a.global_position.distance_to(c.global_position) <= (R if a.alive else maxf(R, 60.0)):
					list.append(a)
		_:
			list = [c]
	var vfx: Vfx = Game.I.vfx
	if target != "self":
		# a wave of light rolls out from the caster
		vfx.ring(c.global_position + Vector3(0, 0.15, 0), color, R, 0.7)
		sp.fx.runes(c.global_position, minf(R, 4.0), color, c2, 0.9, true, Vector3.UP, 6.0, 2.5)
	match kind:
		"aura":
			_aura(e, ctx, c, R, amount, dur, color, c2)
			return
		"revive":
			_revive(e, ctx, c, list, amount, color, c2)
			return
	var healed := 0.0
	for a in list:
		match kind:
			"heal":
				var before: float = a.hp
				if dur > 0.0:
					a.hot_left += amount
					a.hot_rate = amount / dur
				else:
					a.heal(amount)
				healed += a.hp - before
				sp.fx.heal_fx(a, color)
			"haste":
				a.add_buff("speed", clampf(amount / 100.0, 0.1, 0.8), maxf(dur, 2.0))
				for i in 24:
					var q: float = randf() * TAU
					vfx.streak(a.global_position + Vector3(cos(q) * 0.6, randf() * 1.6, sin(q) * 0.6), Vector3(0, 0, 0) - a.forward() * 6.0, color, 0.05, 0.3, 0.0)
				Game.I.audio.sfx("whoosh", a.center(), 0.6, 1.3)
			"mana":
				a.mana = minf(a.max_mana, a.mana + amount)
				for i in 30:
					var d := Vfx.rand_dir()
					vfx.glow(a.center() + d * 1.5, -d * 3.0, Color("6fa8ff").lerp(color, 0.4), 0.12, 0.5, 0.3)
				Game.I.audio.sfx("enchant", a.center(), 0.5, 1.2)
			"cleanse":
				for k in a.statuses.keys():
					if k in HARMFUL:
						a.statuses.erase(k)
						a._on_status_end(k)
				bleeds = bleeds.filter(func(x: Dictionary) -> bool: return x.actor != a)
				vfx.shell(a.center(), color, 1.6, 0.5, 0.5)
				vfx.burst(a.center(), 30, color, Color.WHITE, 3.5, 0.3, 0.6, Vector3.UP, 0.6)
				Game.I.audio.play("chime", a.center(), 0.6)
	stats.healed = float(stats.get("healed", 0.0)) + healed
	stats.support_targets = list.size()
	if kind == "heal":
		Game.I.audio.sfx("heal", c.center())


## A ring on the ground around the caster: friends inside get a buff while it lasts.
func _aura(e: Dictionary, ctx: Dictionary, c: Actor, R: float, amount: float, dur: float, color: Color, c2: Color) -> void:
	for a in auras:
		if a.caster == c:
			a.t = a.dur   # a new aura replaces the old one of this caster
	var node := sp.fx.halo_node(color, c2, R, 0.8, 0.5, 2, 0.0)
	node.set_instance_shader_parameter("billboard", 0.0)
	node.set_instance_shader_parameter("ring", 0.92)
	add_child(node)
	var stat: String = e.get("stat", "regen")
	var amt := clampf(amount / 100.0, 0.05, 1.0)
	if stat == "regen":
		amt = clampf(amount / 40.0, 0.1, 1.5)     # regen: 8 HP/s per 1.0
	var lk := SpellFx.look_of(ctx.spell, e)
	var lay: Node3D = null
	if not lk.layers.is_empty():
		lay = VfxLayers.attach("linger", lk.layers, c, lk.pal, lk.seed, {duration = maxf(dur, 1.0), scale = clampf(R / 4.0, 0.5, 2.5), dir = Vector3.UP})
	auras.append({caster = c, node = node, t = 0.0, dur = maxf(dur, 1.0), R = R, stat = stat, amount = amt, color = color, c2 = c2, tick = 0.0, team = ctx.team,
		layers = lay})
	Game.I.audio.sfx("chant", c.center(), 0.5)
	Game.I.audio.play("chime", c.center(), 0.5)


func _update_aura(a: Dictionary, dt: float) -> bool:
	a.t += dt
	var c: Actor = a.caster if is_instance_valid(a.caster) else null
	if a.t >= a.dur or c == null or not c.alive:
		if is_instance_valid(a.node):
			a.node.queue_free()
		if a.layers != null:
			VfxLayers.stop(a.layers)
		return false
	var f := minf(1.0, a.t / 0.4) * minf(1.0, (a.dur - a.t) / 0.5)
	var p := c.global_position
	p.y = sp.ground_at(p.x, p.z, p.y + 0.5) + 0.08
	a.node.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0).rotated(Vector3.UP, a.t * 0.4), p)
	a.node.set_instance_shader_parameter("energy", f * (0.75 + 0.15 * sin(a.t * 3.0)))
	var vfx: Vfx = Game.I.vfx
	if randf() < 0.7:
		var q := randf() * TAU
		vfx.glow(p + Vector3(cos(q) * a.R, 0.05, sin(q) * a.R), Vector3(0, randf_range(0.6, 1.4), 0), a.color.lerp(a.c2, randf() * 0.4), 0.09, 1.1, 0.4)
	a.tick -= dt
	if a.tick <= 0.0:
		a.tick = 0.5
		var n := 0
		for x in Game.I.actors:
			if not is_instance_valid(x) or not x.alive or x.team != a.team or x is Decoy:
				continue
			if Vector2(x.global_position.x - p.x, x.global_position.z - p.z).length() <= a.R:
				x.add_buff(a.stat, a.amount, 0.7)
				n += 1
				if randf() < 0.5:
					vfx.glow(x.global_position + Vector3(randf() - 0.5, 0.2, randf() - 0.5), Vector3(0, 1.6, 0), a.color, 0.1, 0.8, 0.5)
		stats.aura_inside = n
	return true


## Raises fallen friends where they fell (network co-op). Alone it is a heal.
func _revive(e: Dictionary, ctx: Dictionary, c: Actor, list: Array, amount: float, color: Color, c2: Color) -> void:
	var dead: Array = []
	for a in list:
		if is_instance_valid(a) and not a.alive and _is_player(a) and a != c:
			dead.append(a)
	if dead.is_empty():
		# nobody to raise: a strong heal on the caster (and friends near)
		for a in list:
			if is_instance_valid(a) and a.alive:
				a.heal(amount)
				sp.fx.heal_fx(a, color)
		Game.I.audio.sfx("heal", c.center())
		stats.revived = 0
		return
	var n := 0
	for a in dead:
		var p: Vector3 = a.global_position
		sp.fx.pillar(p, color, 1.2, 16.0, 1.6)
		sp.fx.runes(p, 2.0, color, c2, 1.6, true, Vector3.UP, 7.0, 3.0)
		Game.I.vfx.shockwave(p + Vector3(0, 1, 0), color, 4.0, 0.5, 0.05)
		Game.I.audio.sfx("heal", p, 1.0, 0.8)
		Game.I.audio.sfx("gong", p, 0.4, 1.4)
		if Game.I.mp.active and Game.I.mp.is_host:
			if Game.I.mp.revive(a, amount):
				n += 1
	stats.revived = n


# ================================================================ creatures
## Calls creatures that fight for the caster: a rune circle opens on the ground, they rise from it.
## Only the host (or a single player game) makes them; the others see the circles and get the
## creatures through the normal enemy sync (with their team).
func summon_creatures(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var count := clampi(int(e.get("count", 2)), 1, 6)
	var kind: String = e.get("creature", "skeleton")
	var dur := clampf(float(e.get("duration", 20.0)), 5.0, 60.0)
	var level := clampf(float(e.get("level", 1.0)), 0.5, 2.0)
	var color := _col(e, Color("9a6bff"))
	var c2 := _c2(ctx)
	var glow := SpellFx.bright(color, c2)
	var st := SpellFx.style_of(e, ctx.spell)
	var center: Vector3
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	if e.get("at", "aim") == "self":
		center = c.global_position + fwd * 2.5
	else:
		center = sp.place(e, ctx, true)
		var to := center - c.global_position
		to.y = 0.0
		if to.length() > 22.0:
			center = c.global_position + to.normalized() * 22.0
	var spots: Array = []
	var big := float(Creatures.info(kind).get("scale", 1.0)) * ALLY_SCALE
	for i in count:
		var a := c.yaw + float(i) / count * TAU + 0.4
		var r := 0.0 if count == 1 else 1.4 + count * 0.3 + big * 0.3
		var p := center + Vector3(cos(a) * r, 0, sin(a) * r)
		p = sp.clamp_bounds(p, 2.0)
		p.y = sp.ground_at(p.x, p.z, center.y + 3.0)
		spots.append(p)
		# each creature's own gate: a rune circle that burns until it has climbed out
		sp.fx.runes(p + Vector3(0, 0.04, 0), (1.0 + level * 0.25) * big, color, c2, SUMMON_DELAY + RISE_T + 0.9, true, Vector3.UP, 5.0 + i % 3, 3.0)
	# the big circle and a column of light
	sp.fx.runes(center + Vector3(0, 0.03, 0), 2.2 + count * 0.5, color, c2, SUMMON_DELAY + RISE_T + 0.6, true, Vector3.UP, 7.0, 2.2)
	sp.fx.pillar(center, glow, 1.4, 9.0, 1.0)
	Game.I.vfx.shockwave(center + Vector3(0, 0.5, 0), color, 4.0 + count, 0.5, 0.04)
	Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.2)
	if not sp._custom_sound(ctx.spell, "cast", center, 0.9):
		Game.I.audio.summon_sound(center)
	Game.I.audio.sfx("debris", center, 0.6, 0.7)
	Game.I.audio.sfx("chant", center, 0.5, 0.8)
	var vfx: Vfx = Game.I.vfx
	var smoke: Color = SpellFx.STYLES.get(st, SpellFx.STYLES.arcane).smoke
	for p in spots:
		# motes spiral in toward the gate, smoke of the element pools on it
		for k in 24:
			var q := randf() * TAU
			vfx.glow(p + Vector3(cos(q) * 1.3, 0.05, sin(q) * 1.3), Vector3(-cos(q) * 1.6, randf_range(0.5, 2.5), -sin(q) * 1.6), glow.lerp(c2, randf() * 0.5), 0.1, 0.9, 0.6)
		vfx.smoke(p, Vector3(0, 0.6, 0), smoke.lerp(color.darkened(0.5), 0.4), 1.6, 1.6, 0.45)
	if Game.I.mp.puppet():
		return
	var owner_peer := 1
	if c is RemotePlayer:
		owner_peer = (c as RemotePlayer).peer_id
	var key := _next_serial()
	sp.timers.append({t = SUMMON_DELAY, fn = func() -> void:
		for i in spots.size():
			_spawn_creature(c, ctx.team, owner_peer, kind, level, dur, spots[i], color, key, c2, st)})


func _spawn_creature(c: Actor, team: int, owner_peer: int, kind: String, level: float, dur: float, pos: Vector3, color: Color, _key: int,
		c2 := Color.WHITE, st := "arcane") -> void:
	if Game.I.state == "menu" or Game.I.state == "lobby":
		return
	# at most MAX_CREATURES per caster: the oldest one leaves first
	var mine := summoned.filter(func(s: Dictionary) -> bool: return s.owner == c and is_instance_valid(s.bot) and s.bot.alive)
	if mine.size() >= MAX_CREATURES:
		_despawn(mine[0])
	var who := str(c.get("display_name")) if c.get("display_name") != null else str(Game.I.mp.my_name)
	var nm := "%s's %s" % [who, kind.replace("_", " ").capitalize()]
	var opts := {pos = pos, tier = clampi(roundi(level), 0, 2), creature = kind, team = team, owner_peer = owner_peer, level = level,
		summoned = true, knight = true, name = nm, look = randi() % 5, rise_in = true, sc = color.to_html(false), sc2 = c2.to_html(false), st = st}
	var bot: Actor = Game.I.spawn_bot(opts)
	if bot == null:
		return
	bot.team = team
	if bot.get("net_opts") is Dictionary:
		bot.net_opts.team = team
		bot.net_opts.summoned = true
	if not ("level" in bot):
		# the creature framework scales by level itself; the old knights get more health
		bot.max_hp *= level
		bot.hp = bot.max_hp
	var ai = bot.get("ai")
	if ai != null and "state_t" in ai:
		ai.state_t = RISE_T + 0.1      # it waits while it climbs out (no get-up from lying)
	var s := {bot = bot, owner = c, t = 0.0, dur = dur, rise = 0.0, color = color, far_t = 0.0}
	summoned.append(s)
	stats.summoned = int(stats.get("summoned", 0)) + 1
	_arrive(bot, color, c2, st)


## A summoned creature comes into the world (every computer): a bit larger than its wild kin, with a
## faint rim of its team's color and a soft ring at its feet, climbing out of its gate in a flash of the
## spell's light and the element's smoke.
func _arrive(bot: Actor, color: Color, c2: Color, st: String) -> void:
	if bot is Enemy:
		var en: Enemy = bot
		en.scale_base *= ALLY_SCALE
		en.height *= ALLY_SCALE
		en.rig.scale = Vector3.ONE * en.scale_base
	_ally_look(bot, st, color, c2)
	var r = bot.get("rig")
	var h: float = bot.height + 0.3
	if r is Node3D:
		(r as Node3D).position.y = -h
	var p: Vector3 = bot.global_position
	var vfx: Vfx = Game.I.vfx
	var glow := SpellFx.bright(color, c2)
	vfx.flash(p + Vector3(0, 1.0, 0), glow, 5.0, 9.0, 0.7)
	vfx.ring(p + Vector3(0, 0.08, 0), glow, 1.8 * ALLY_SCALE, 0.5)
	vfx.burst(p + Vector3(0, 0.2, 0), 45, glow, c2.lerp(Color.WHITE, 0.4), 7.0, 0.35, 0.8, Vector3.UP, 0.35, {up = 2.0})
	vfx.debris("rock", p + Vector3(0, 0.2, 0), 10, 4.5, 0.22, 1.2, Vector3.UP, 0.9)
	var smoke: Color = SpellFx.STYLES.get(st, SpellFx.STYLES.arcane).smoke
	for i in 8:
		var a := randf() * TAU
		vfx.smoke(p + Vector3(cos(a) * 0.6, 0.2, sin(a) * 0.6), Vector3(cos(a) * 0.8, randf_range(1.0, 2.2), sin(a) * 0.8),
			smoke.lerp(color.darkened(0.4), 0.35), randf_range(1.0, 1.6), randf_range(1.2, 1.8), 0.45)
	sp.fx.flare(p + Vector3(0, 0.3, 0), glow, c2, 2.2, 0.45, 2, Vector3.UP, 1.2)
	var kind := String(bot.get("creature")) if bot.get("creature") != null else ""
	var snd: String = {"skeleton": "bone_rise", "skeleton_archer": "bone_rise", "wolf": "wolf_howl", "golem": "golem_rumble",
		"treant": "treant_creak", "wraith": "wraith_wail", "ghoul": "ghoul_snarl", "giant_spider": "spider_hiss"}.get(kind, "")
	if snd != "":
		Game.I.audio.sfx(snd, p, 0.7, randf_range(0.9, 1.1), randf() * 0.15)
	Game.I.audio.sfx("crunch", p, 0.6, 0.8)
	_risers.append({bot = bot, t = 0.0, h = h, color = glow, smoke = smoke})


## Kept for callers: the plain climb out of the ground.
func _rise_start(bot: Actor) -> void:
	_arrive(bot, Color("9a6bff"), Color.WHITE, "shadow")


var _risers: Array = []
var _allies: Array = []          # {bot, mat, ring}: summoned creatures' rim light (every computer)


func _tick_risers(dt: float) -> void:
	for r in _risers.duplicate():
		r.t += dt
		var bot = r.bot
		if not is_instance_valid(bot):
			_risers.erase(r)
			continue
		var rig = bot.get("rig")
		var k := minf(1.0, r.t / RISE_T)
		var ek := 1.0 - pow(1.0 - k, 3.0)
		if rig is Node3D:
			(rig as Node3D).position.y = -float(r.h) * (1.0 - ek)
		var p: Vector3 = bot.global_position
		if randf() < 0.7:
			Game.I.vfx.smoke(p + Vector3(randf() - 0.5, 0.1, randf() - 0.5), Vector3(0, 0.9, 0), (r.smoke as Color).lerp(Color(0.3, 0.27, 0.25), 0.5), 0.8, 0.9, 0.4)
		if randf() < 0.8:
			# light runs up the body as it climbs out
			var y := float(r.h) * ek * randf()
			Game.I.vfx.glow(p + Vector3(randf_range(-0.4, 0.4), y, randf_range(-0.4, 0.4)), Vector3(0, 1.5, 0), r.color, 0.07, 0.5, 1.0)
		if k >= 1.0:
			_risers.erase(r)
			Game.I.vfx.burst(p + Vector3(0, 0.1, 0), 14, Color(0.5, 0.45, 0.4), Color(0.35, 0.3, 0.28), 2.5, 0.5, 0.6, Vector3.UP, 0.8, {additive = false})


## The ally tell: a soft ring at the feet in the team's color. A summoned creature's body takes its spell's element
## (SPELLS3, ElementAlly: fire burns, ice frosts, ...); without an element it gets a faint rim in the team's color.
func _ally_look(bot: Actor, st := "", color := Color(0, 0, 0, 0), c2 := Color(0, 0, 0, 0)) -> void:
	var col := _team_col(bot.team)
	var mat: ShaderMaterial = Look.rim_mat(col, 0.9)
	var el = null
	if st != "":
		var cs := ElementAlly.colors(st, color, c2)
		mat = ElementAlly.body_mat(st, cs[0], cs[1])
		el = ElementAlly.attach(sp, bot, st, cs[0], cs[1])
	var r = bot.get("rig")
	if st != "" and r is Rig and (r as Rig).has_method("spirit_colors") and bot.get("creature") == "spirit":
		# a wisp is all element: its own body takes the colors, the overlay only rims it
		(r as Rig).call("spirit_colors", (el.c1 as Color), (el.c2 as Color))
		mat = Look.rim_mat(el.c1, 0.6)
	if r is Rig:
		for mi in (r as Rig).find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_overlay = mat
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.9
	tm.outer_radius = 1.0
	tm.rings = 40
	tm.ring_segments = 3
	ring.mesh = tm
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.albedo_color = Color(col.r, col.g, col.b, 0.2)
	rm.no_depth_test = false
	ring.material_override = rm
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var rad: float = bot.radius * 1.3 + 0.25
	ring.scale = Vector3(rad, 0.4, rad)
	ring.position.y = 0.06
	bot.add_child(ring)
	_allies.append({bot = bot, mat = mat, ring = ring, el = el})


func _team_col(team: int) -> Color:
	return Color(0.45, 1.0, 0.72) if team == Game.I.player.team else Color(1.0, 0.42, 0.3)


func _tick_allies(dt: float) -> void:
	for a in _allies.duplicate():
		var bot = a.bot
		if not is_instance_valid(bot) or not bot.alive:
			if is_instance_valid(a.ring):
				a.ring.queue_free()
			if a.el is Dictionary:
				ElementAlly.detach(sp, a.el)
			_allies.erase(a)
			continue
		var r = bot.get("rig")
		if r is Rig:
			Look.keep(r, a.mat)
		if a.el is Dictionary:
			ElementAlly.tick(sp, bot, a.el, dt)


## Network: a creature made by the host arrived here.
func on_net_spawn(e: Actor, opts: Dictionary) -> void:
	if opts.has("team"):
		e.team = int(opts.team)
	if opts.get("summoned", false):
		_arrive(e, _hex(opts.get("sc"), Color("9a6bff")), _hex(opts.get("sc2"), Color.WHITE), String(opts.get("st", "arcane")))


static func _hex(v, def: Color) -> Color:
	return Color.from_string(v, def) if v is String and (v as String).length() <= 9 else def


func _despawn(s: Dictionary) -> void:
	var bot = s.bot
	summoned.erase(s)
	if not is_instance_valid(bot):
		return
	poof(bot.center(), s.color)
	if bot.get("remove_me") != null:
		bot.remove_me = true
	bot.alive = false


## A creature or an illusion leaves: smoke and motes.
func poof(p: Vector3, color: Color) -> void:
	var vfx: Vfx = Game.I.vfx
	vfx.burst(p, 30, color, Color.WHITE, 3.5, 0.4, 0.7, Vector3.UP, 0.8)
	vfx.burst(p, 14, Color(0.6, 0.58, 0.62), Color(0.4, 0.38, 0.42), 2.0, 1.2, 1.2, Vector3.UP, 1.0, {additive = false, spread = 0.8})
	vfx.shockwave(p, color, 1.8, 0.3, 0.03)
	Game.I.audio.sfx("blink", p, 0.6, 0.8)


## Host: summoned creatures stay with their caster. Their brain follows the owner when it has no foe;
## here their home moves with the owner (a leash), so a chase gives up when it drags them too far, and
## one left far behind (the caster blinked away) steps out of the air next to its caster.
func _update_summoned(dt: float) -> void:
	for s in summoned.duplicate():
		s.t += dt
		var bot = s.bot
		if not is_instance_valid(bot) or not bot.alive:
			summoned.erase(s)
			continue
		if s.t >= s.dur or (s.owner != null and not is_instance_valid(s.owner)):
			_despawn(s)
			continue
		var own = s.owner
		if own == null or not is_instance_valid(own) or not own.alive:
			continue
		var ai = bot.get("ai")
		if ai != null and "home" in ai and "leash" in ai:
			ai.home = own.global_position
			ai.leash = ALLY_LEASH
		var d: float = (bot.global_position - own.global_position).length()
		s.far_t = s.far_t + dt if d > ALLY_LEASH * 2.2 else 0.0
		if s.far_t > 1.5:
			s.far_t = 0.0
			var a := randf() * TAU
			var to: Vector3 = own.global_position + Vector3(cos(a), 0, sin(a)) * 2.5
			to.y = sp.ground_at(to.x, to.z, own.global_position.y + 2.0)
			poof(bot.center(), s.color)
			bot.global_position = to
			bot.velocity = Vector3.ZERO
			poof(to + Vector3(0, 1.0, 0), s.color)


# ================================================================ illusions
func illusion(e: Dictionary, ctx: Dictionary) -> void:
	match e.get("kind", "decoy"):
		"decoy": _decoy(e, ctx)
		"mirror": _mirror(e, ctx)
		"invisible": _invisible(e, ctx)
		"army": _army(e, ctx)
		"fakewall": _fakewall(e, ctx)


## What a wizard looks like (for copies), kept for callers: [kind, robe, trim, weapon]. See IllusionLook.appearance.
func _look_of(a: Actor) -> Array:
	var l := Look.appearance(a)
	return [l.kind, l.tint, l.trim, l.weapon]


func ghost_mat(color: Color, energy := 1.2) -> ShaderMaterial:
	if _ghost_mat == null:
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(0.6, 0.8, 1.0, 1.0);
uniform float energy = 1.2;
uniform float alpha = 1.0;
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.8);
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float scan = 0.7 + 0.3 * sin(wp.y * 24.0 - TIME * 6.0);
	float flick = 0.85 + 0.15 * sin(TIME * 17.0 + wp.x * 3.0);
	// mostly the silhouette glows, so the body under a phantom's robe barely shows through
	ALBEDO = color.rgb * energy * alpha * (0.06 + f * 1.15) * scan * flick;
}
"""
		_ghost_mat = ShaderMaterial.new()
		_ghost_mat.shader = sh
	var m: ShaderMaterial = _ghost_mat.duplicate()
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("energy", energy)
	return m


## Every mesh of a rig drawn with one material (kept for callers; the copies now keep their own look).
static func paint_rig(rig: Node3D, mat: Material, shadow := false) -> void:
	for mi in rig.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = mat
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The shimmer color of an illusion: the spell's color, lifted when it is too dark to glow.
func _illusion_col(e: Dictionary, ctx: Dictionary) -> Color:
	var color := _col(e)
	if color.get_luminance() < 0.2:
		color = color.lerp(_c2(ctx), 0.7)
	if color.get_luminance() < 0.2:
		color = color.lerp(Color(0.75, 0.7, 1.0), 0.6)
	return color


## Copies of the caster run out of it to both sides (which one is real?). The host (or a single player
## game) makes them; joined computers get them from the host (MP.decoy_spawned).
func _decoy(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var n := clampi(int(e.get("count", 1)), 1, 3)
	var dur := clampf(float(e.get("duration", 8.0)), 2.0, 20.0)
	var color := _illusion_col(e, ctx)
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	var right := fwd.cross(Vector3.UP)
	stats.decoys = int(stats.get("decoys", 0)) + n
	# the caster blurs for a moment: a puff, a shimmer and a whisper
	Game.I.vfx.smoke(c.global_position + Vector3(0, 0.8, 0), Vector3(0, 0.5, 0), Color(0.6, 0.6, 0.65), 1.2, 0.9, 0.35)
	for i in 16:
		Game.I.vfx.glow(c.global_position + Vector3(randf_range(-0.4, 0.4), randf() * 1.8, randf_range(-0.4, 0.4)),
			Vector3(randf_range(-1, 1), 0.3, randf_range(-1, 1)), color.lerp(Color.WHITE, 0.4), 0.05, randf_range(0.4, 0.8), 1.5)
	Game.I.audio.sfx("whisper", c.center(), 0.6)
	Game.I.audio.sfx("blink", c.center(), 0.4, 1.3)
	if Game.I.mp.puppet():
		return
	var look := Look.appearance(c)
	var first := -1.0 if randf() < 0.5 else 1.0
	for i in n:
		while decoys.size() >= MAX_DECOYS:
			_drop_decoy(decoys[0])
		var side := (float(i) - (n - 1) * 0.5) * 2.0 if n > 1 else first
		if n == 2:
			side = -1.0 if i == 0 else 1.0
		var p := c.global_position + right * side * 0.45
		p.y = sp.ground_at(p.x, p.z, p.y + 1.5)
		var dir := (fwd + right * side * (0.5 if n > 1 or side != 0.0 else 0.0)).normalized()
		var d := make_decoy(c, look, p, dir, dur, color, _next_serial(), false)
		Game.I.mp.decoy_spawned(d, c)


## A copy in the world (IllusionLook look). puppet: the host runs it, this one follows (MP).
func make_decoy(c: Actor, look: Dictionary, p: Vector3, dir: Vector3, dur: float, color: Color, id: int, puppet: bool) -> Decoy:
	var d := Decoy.new()
	d.name = "Decoy%d" % id
	d.net_id = id
	d.puppet = puppet
	Game.I.main.add_child(d)
	d.global_position = p
	d.setup(c, look, dur, dir, color, id)
	Game.I.actors.append(d)
	decoys.append(d)
	return d


## Host: a decoy fell; everybody else sees it shatter too.
func decoy_died(d: Decoy, dir := Vector3.ZERO) -> void:
	decoys.erase(d)
	stats.decoy_deaths = int(stats.get("decoy_deaths", 0)) + 1
	Game.I.mp.decoy_end(d.net_id, true, dir)


## Host: a decoy's time is up (or a newer one replaced it).
func decoy_ended(d: Decoy) -> void:
	decoys.erase(d)
	Game.I.mp.decoy_end(d.net_id, false, Vector3.ZERO)


func _drop_decoy(d) -> void:
	decoys.erase(d)
	if is_instance_valid(d):
		decoy_ended(d)
		d.vanish(true)


## Network (joined computers): the host made a decoy of caster c (null when it is not known here).
func net_decoy(id: int, c: Actor, pos: Vector3, y: float, dir: Vector3, dur: float, color: Color, look_net: Dictionary) -> void:
	for d in decoys:
		if is_instance_valid(d) and d.net_id == id:
			return
	var look := Look.from_net(look_net)
	if c != null and c == Game.I.player:
		look = Look.appearance(c)      # my own copy: as my body looks here
	var d := make_decoy(c, look, pos, dir, dur, color, id, true)
	d.yaw = y
	d.rig.rotation.y = y


## Network: the host's decoys now: [[id, pos, yaw, velocity, casts, swings], ...].
func net_decoy_states(list: Array) -> void:
	for s in list:
		if not (s is Array) or (s as Array).size() < 6:
			continue
		for d in decoys:
			if is_instance_valid(d) and d.net_id == int(s[0]):
				d.net_state(s[1], float(s[2]), s[3], int(s[4]), int(s[5]))
				d.net_updates += 1
				break


## Network: the host says a decoy broke (killed) or ended.
func net_decoy_end(id: int, killed: bool, dir: Vector3) -> void:
	for d in decoys.duplicate():
		if is_instance_valid(d) and d.net_id == id:
			decoys.erase(d)
			if killed:
				stats.decoy_deaths = int(stats.get("decoy_deaths", 0)) + 1
				d.burst(dir)
			else:
				d.vanish(true)
			return


## Network (old message): the host says a decoy near pos burst.
func net_event(kind: String, pos: Vector3) -> void:
	if kind == "decoy":
		var best: Decoy = null
		var bd := 4.0
		for d in decoys:
			if is_instance_valid(d) and d.alive and d.global_position.distance_to(pos) < bd:
				bd = d.global_position.distance_to(pos)
				best = d
		if best:
			decoys.erase(best)
			best.burst()


## Mirror images: copies that stand at the caster's sides, move with it and repeat its spells weakly.
## Every computer makes its own (they follow the caster, so they stand alike everywhere).
func _mirror(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	for m in mirrors.duplicate():
		if m.caster == c:
			_end_mirror(m)
	var n := clampi(int(e.get("count", 3)), 2, 4)
	var dur := clampf(float(e.get("duration", 8.0)), 2.0, 20.0)
	var color := _illusion_col(e, ctx)
	var look := Look.appearance(c)
	var mat := Look.shimmer_mat(color.lerp(Color(0.85, 0.92, 1.0), 0.4), 1.25)
	var rigs: Array = []
	var offs: Array = []
	var flick: Array = []
	for i in n:
		var rg := Look.make_rig(look)
		add_child(rg)
		Look.finish_rig(rg, look)
		Look.dress(rg, mat)
		var side := -1.0 if i % 2 == 0 else 1.0
		var row := i / 2
		offs.append(Vector3(side * (1.6 + row * 1.3), 0, 0.8 + row * 1.2))
		rigs.append(rg)
		flick.append(randf_range(0.5, 3.0))
	var m := {caster = c, rigs = rigs, offs = offs, t = 0.0, dur = dur, color = color, c2 = _c2(ctx), mat = mat, flick = flick, look = look}
	mirrors.append(m)
	_place_mirror(m, 0.0)
	for rg in rigs:
		# each image peels off the caster: a streak of shards and motes from the caster to its place
		var from: Vector3 = c.center()
		var to: Vector3 = (rg as Rig).global_position + Vector3(0, 1.0, 0)
		for k in 10:
			Game.I.vfx.glow(from.lerp(to, k / 9.0) + Vfx.rand_dir() * 0.15, Vector3(0, 0.3, 0), color.lerp(Color.WHITE, 0.5), 0.07, 0.4 + k * 0.03, 2.0)
		Game.I.vfx.burst(to, 14, color, Color.WHITE, 2.0, 0.25, 0.4)
	Game.I.audio.sfx("shatter", c.center(), 0.3, 1.6)
	Game.I.audio.sfx("whisper", c.center(), 0.5)
	stats.mirrors = n


func _place_mirror(m: Dictionary, dt: float) -> void:
	var c: Actor = m.caster
	var basis := Basis(Vector3.UP, c.yaw)
	var hs := Vector2(c.velocity.x, c.velocity.z).length()
	for i in m.rigs.size():
		var rg: Rig = m.rigs[i]
		if not is_instance_valid(rg):
			continue
		var want: Vector3 = c.global_position + basis * (m.offs[i] as Vector3)
		want.y = sp.ground_at(want.x, want.z, c.global_position.y + 1.5)
		if dt <= 0.0:
			rg.global_position = want
		else:
			rg.global_position = rg.global_position.lerp(want, minf(1.0, dt * 8.0))
		rg.rotation.y = c.yaw
		rg.animate(dt, hs, true, true)


func _update_mirror(m: Dictionary, dt: float) -> bool:
	m.t += dt
	var c: Actor = m.caster if is_instance_valid(m.caster) else null
	if c == null or not c.alive or m.t >= m.dur:
		_end_mirror(m)
		return false
	_place_mirror(m, dt)
	var fade_in := minf(1.0, m.t / 0.3)
	var fl := 0.0
	for i in m.rigs.size():
		var rg: Rig = m.rigs[i]
		if not is_instance_valid(rg):
			continue
		# each image flickers on its own now and then (the tell)
		m.flick[i] -= dt
		var f := 0.0
		if m.flick[i] < 0.0:
			f = clampf(1.0 + m.flick[i] / 0.2, 0.0, 1.0)
			if m.flick[i] < -0.2:
				m.flick[i] = randf_range(2.0, 4.5)
		fl = maxf(fl, f)
		var tr := maxf(1.0 - fade_in, f * 0.4)
		for mi in rg._meshes:
			if is_instance_valid(mi):
				(mi as GeometryInstance3D).transparency = tr
		Look.keep(rg, m.mat)
	(m.mat as ShaderMaterial).set_shader_parameter("flicker", fl)
	if randf() < 0.15:
		var rg: Rig = m.rigs[randi() % m.rigs.size()]
		if is_instance_valid(rg):
			Game.I.vfx.glow(rg.global_position + Vector3(randf() - 0.5, randf() * 1.8, randf() - 0.5) * 0.8, Vector3(0, 0.4, 0), m.color, 0.04, 0.6, 0.5)
	return true


func _end_mirror(m: Dictionary) -> void:
	mirrors.erase(m)
	for rg in m.rigs:
		if is_instance_valid(rg):
			Look.shatter((rg as Rig).global_position, float(m.look.get("height", 1.8)), m.look, m.color, Vector3.ZERO, 0.5)
			rg.queue_free()


## After a cast: mirror images repeat it from where they stand at 20 % damage (no self effects).
func on_cast(caster: Actor, spell: Dictionary, aim: Dictionary) -> void:
	if spell.get("_echo", false):
		return
	# attacking breaks invisibility (unless this spell is what makes you invisible)
	var key := caster.get_instance_id()
	if invis.has(key) and not _has_kind(spell, "illusion", "invisible"):
		_reveal(key)
	for m in mirrors:
		if m.caster != caster:
			continue
		var echo := _echo_spell(spell, 0.2)
		if echo.is_empty():
			return
		for rg in m.rigs:
			if not is_instance_valid(rg):
				continue
			var from: Vector3 = (rg as Rig).tip_pos() if rg.has_method("tip_pos") else rg.global_position + Vector3(0, 1.5, 0)
			var dir: Vector3 = (aim.point - from).normalized() if aim.point.distance_to(from) > 2.0 else aim.dir
			var ctx := {caster = caster, spell = echo, team = caster.team, depth = 1, root = false, pos = from, dir = dir,
				point = aim.point, target = aim.get("target"), hit_actor = null}
			if rg.has_method("play_cast"):
				rg.call("play_cast")
			sp.run_list(echo.effects, ctx)
			stats.echoes = int(stats.get("echoes", 0)) + 1
		return


static func _has_kind(spell: Dictionary, type: String, kind: String) -> bool:
	for e in spell.get("effects", []):
		if e is Dictionary and e.get("type", "") == type and e.get("kind", "") == kind:
			return true
	return false


## A copy of a spell with its offensive effects only and the damage scaled (mirror images, extra arms).
func _echo_spell(spell: Dictionary, f: float) -> Dictionary:
	var effs: Array = []
	for e in spell.get("effects", []):
		if e is Dictionary and e.get("type", "") in ECHO_TYPES:
			effs.append(e.duplicate(true))
	if effs.is_empty():
		return {}
	Rules.scale_damage(effs, f)
	var out := spell.duplicate()
	out.effects = effs
	out._echo = true
	return out


func _invisible(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var dur := clampf(float(e.get("duration", 8.0)), 2.0, 20.0)
	var color := _illusion_col(e, ctx)
	var key := c.get_instance_id()
	if invis.has(key):
		_free_haze(invis[key])
	var v := {actor = c, t = 0.0, dur = dur, color = color, haze = []}
	# a faint bend in the air where the wizard stands (the careful eye's tell); not in my own view
	if not (c == Game.I.player and Game.I.player.camera and Game.I.player.camera.current):
		for i in 3:
			var hz := sp.fx.haze_node(0.62 - i * 0.06, 0.0)
			c.add_child(hz)
			hz.position = Vector3(0, c.height * (0.25 + i * 0.32), 0)
			v.haze.append(hz)
	invis[key] = v
	Game.I.vfx.burst(c.center(), 40, color, Color.WHITE, 2.5, 0.25, 0.7, Vector3.ZERO, 1.0, {spread = 1.0})
	Game.I.vfx.shockwave(c.center(), color, 2.0, 0.4, 0.06)
	Game.I.audio.sfx("whisper", c.center(), 0.7)
	Game.I.audio.sfx("blink", c.center(), 0.3, 0.7)
	stats.invisible = true


func is_invisible(a: Actor) -> bool:
	return a != null and invis.has(a.get_instance_id())


func _free_haze(v: Dictionary) -> void:
	for hz in v.get("haze", []):
		if is_instance_valid(hz):
			hz.queue_free()
	v.haze = []


func _reveal(key: int) -> void:
	var v: Dictionary = invis[key]
	invis.erase(key)
	_free_haze(v)
	var a = v.actor
	if is_instance_valid(a):
		_set_cloak(a, 0.0)
		Game.I.vfx.burst(a.center(), 24, v.color, Color.WHITE, 3.0, 0.25, 0.5)
		Game.I.audio.sfx("blink", a.center(), 0.4, 1.3)


## How hidden an actor is drawn: 0 normal .. 1 a faint shimmer.
func _set_cloak(a, k: float) -> void:
	if not is_instance_valid(a):
		return
	if a.has_method("set_cloak"):
		a.call("set_cloak", k)
		return
	var r = a.get("rig")
	if r is Node3D:
		for mi in (r as Node3D).find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).transparency = 0.94 * k


func _update_invis(dt: float) -> void:
	for key in invis.keys():
		var v: Dictionary = invis[key]
		v.t += dt
		var a = v.actor
		if not is_instance_valid(a) or not a.alive or v.t >= v.dur:
			_reveal(key)
			continue
		var k := minf(1.0, v.t / 0.5) * minf(1.0, (v.dur - v.t) / 0.4 + 0.05)
		_set_cloak(a, k)
		# the bend in the air is stronger while it moves
		var hs := Vector2(a.velocity.x, a.velocity.z).length()
		for hz in v.haze:
			if is_instance_valid(hz):
				(hz as GeometryInstance3D).set_instance_shader_parameter("strength", k * (0.018 + minf(hs, 6.0) * 0.006))
		if randf() < 0.06 + minf(hs, 6.0) * 0.02:
			Game.I.vfx.glow(a.center() + Vfx.rand_dir() * 0.5, Vector3(0, 0.3, 0), v.color * 0.6, 0.035, 0.5, 0.5)


## A phantom army: spectral knights (their own armor and tabards, see-through, with a cold rim of light)
## march out in rows and foes in front of them flee.
func _army(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var n := clampi(int(e.get("count", 8)), 3, 12)
	var dur := clampf(float(e.get("duration", 8.0)), 2.0, 20.0)
	var color := _illusion_col(e, ctx)
	if e.get("color") == null:
		color = Color("9fc8ff")
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	var right := fwd.cross(Vector3.UP)
	var rigs: Array = []
	var offs: Array = []
	var per_row := mini(n, 6)
	var mat := Look.shimmer_mat(color.lerp(Color.WHITE, 0.15), 2.6)
	for i in n:
		var row := i / per_row
		var col := i % per_row
		var x := (float(col) - (per_row - 1) * 0.5) * 1.7 + (0.85 if row % 2 == 1 else 0.0)
		var off := right * x - fwd * row * 1.9 + fwd * 2.5
		var rg := Rig.make("knight", color.darkened(0.55).lerp(Color(0.3, 0.32, 0.36), 0.4), color, "sword" if i % 3 != 2 else "spear")
		add_child(rg)
		Look.dress(rg, mat)
		Look.spectral(rg, 1.0, false)
		var p := c.global_position + off
		p.y = sp.ground_at(p.x, p.z, p.y + 2.0)
		rg.global_position = p - Vector3(0, 1.6, 0)
		rg.rotation.y = atan2(-fwd.x, -fwd.z)
		rigs.append(rg)
		offs.append(off)
		Game.I.vfx.smoke(p + Vector3(0, 0.4, 0), Vector3(0, 1.0, 0), color.darkened(0.5), 1.3, 1.2, 0.35)
		for k in 6:
			Game.I.vfx.glow(p + Vector3(randf_range(-0.5, 0.5), 0.05, randf_range(-0.5, 0.5)), Vector3(0, randf_range(1.5, 3.0), 0), color, 0.07, 0.8, 0.6)
	armies.append({rigs = rigs, t = 0.0, dur = dur, dir = fwd, team = ctx.team, caster = c, color = color, tick = 0.0, mat = mat,
		speed = 3.2, rise = 0.6})
	sp.fx.runes(c.global_position + fwd * 2.5, 4.0, color, _c2(ctx), 1.2, true, Vector3.UP, 6.0, 2.0)
	Game.I.audio.play("horn", c.center(), 0.6)
	Game.I.audio.sfx("step_armor", c.global_position + fwd * 3.0, 0.8, 0.8)
	stats.army = n


func _update_army(a: Dictionary, dt: float) -> bool:
	a.t += dt
	var fade := minf(1.0, a.t / 0.6) * minf(1.0, (a.dur - a.t) / 0.8)
	if a.t >= a.dur:
		for rg in a.rigs:
			if is_instance_valid(rg):
				Game.I.vfx.smoke(rg.global_position + Vector3(0, 1, 0), Vector3(0, 0.8, 0), a.color.darkened(0.4), 1.2, 1.0, 0.3)
				rg.queue_free()
		return false
	(a.mat as ShaderMaterial).set_shader_parameter("strength", 2.6 * fade)
	var mid := Vector3.ZERO
	var n := 0
	var rise := clampf(a.t / a.rise, 0.0, 1.0)
	for rg in a.rigs:
		if not is_instance_valid(rg):
			continue
		var r: Rig = rg
		var p: Vector3 = r.global_position + a.dir * a.speed * dt * rise
		p = sp.clamp_bounds(p, 2.0)
		var gy := sp.ground_at(p.x, p.z, p.y + 3.5)
		# they climb out of the ground first, then march
		var want := gy - 1.6 * pow(1.0 - rise, 2.0)
		p.y = lerpf(p.y, want, minf(1.0, dt * 12.0)) if rise >= 1.0 else want
		r.global_position = p
		r.animate(dt, a.speed * rise, true, true)
		var tr := 1.0 - fade * 0.62
		for mi in r._meshes:
			if is_instance_valid(mi):
				(mi as GeometryInstance3D).transparency = tr
		Look.keep(r, a.mat)
		mid += p
		n += 1
		if randf() < 0.15:
			Game.I.vfx.smoke(p + Vector3(randf() - 0.5, 0.1, randf() - 0.5), -a.dir * 0.5 + Vector3(0, 0.3, 0), a.color.darkened(0.5), 0.7, 0.9, 0.25)
		if randf() < 0.06:
			Game.I.vfx.glow(p + Vector3(randf() - 0.5, randf() * 1.8, randf() - 0.5) * 0.7, Vector3(0, 0.5, 0), a.color, 0.05, 0.7, 0.5)
	if n == 0:
		return false
	mid /= n
	# foes in front of the phantom line run away (no damage)
	a.tick -= dt
	if a.tick <= 0.0:
		a.tick = 0.3
		for x in Game.I.actors:
			if not is_instance_valid(x) or not x.alive or x.team == a.team or x is Decoy:
				continue
			var to: Vector3 = x.global_position - mid
			to.y = 0.0
			if to.length() > 9.0 or to.dot(a.dir) < -2.0:
				continue
			scare(x, mid, 3.0)
	return true


## Fear: an AI runs away from a point for a while (host). Players are slowed instead.
func scare(x: Actor, from: Vector3, t: float) -> void:
	var key := x.get_instance_id()
	if not fear.has(key):
		stats.feared = int(stats.get("feared", 0)) + 1
		if x is Enemy and randf() < 0.5:
			Game.I.audio.shout(["Ghosts!", "Run!", "Fall back!", "The dead march!"][randi() % 4], x.center())
	fear[key] = {actor = x, t = t, from = from}
	if _is_player(x):
		x.apply_status({type = "slow", duration = 1.0, strength = 0.35}, null)


func _update_fear(dt: float) -> void:
	for key in fear.keys():
		var f: Dictionary = fear[key]
		f.t -= dt
		var x = f.actor
		if not is_instance_valid(x) or not x.alive or f.t <= 0.0:
			fear.erase(key)
			if is_instance_valid(x) and "_panic" in x:
				x.set("_panic", x.has_status("burn"))
			continue
		if "_panic" in x:
			var away: Vector3 = x.global_position - f.from
			away.y = 0.0
			away = away.normalized() if away.length_squared() > 0.01 else Vector3.FORWARD
			x.set("_panic", true)
			x.set("_panic_t", 0.4)
			x.set("_panic_dir", away)
			if x.get("pending") is Dictionary:
				x.set("pending", {})
				x.set("windup", 0.0)


func _fakewall(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var length := clampf(float(e.get("length", 8.0)), 2.0, 16.0)
	var dur := clampf(float(e.get("duration", 8.0)), 2.0, 20.0)
	var color := _col(e)
	var fwd := c.forward()
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
	var center: Vector3
	if e.get("at", "aim") == "self":
		center = c.global_position + fwd * 3.0
	else:
		center = sp.place(e, ctx, true)
		var to := center - c.global_position
		to.y = 0.0
		if to.length() > 25.0:
			center = c.global_position + to.normalized() * 25.0
	center.y = sp.ground_at(center.x, center.z, center.y + 1.5)
	var right := fwd.cross(Vector3.UP).normalized()
	var H := 3.4
	# a stone wall that looks real: same rock as a spell wall, but nothing collides with it
	var node := Node3D.new()
	add_child(node)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(length, H + 1.0, 0.9)
	bm.subdivide_width = maxi(1, roundi(length / 1.5))
	mi.mesh = bm
	var mat: ORMMaterial3D = (Mats.get_mat("rock") as ORMMaterial3D).duplicate()
	mat.albedo_color = Color(0.62, 0.6, 0.6)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	mi.material_override = mat
	mi.position.y = (H + 1.0) * 0.5 - 1.0
	node.add_child(mi)
	# a faint shimmer on the face gives the trick away to the caster's side
	var sh := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(length, H)
	sh.mesh = q
	sh.material_override = ghost_mat(color, 0.35)
	sh.position = Vector3(0, H * 0.5, 0.47)
	sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(sh)
	node.global_position = center
	node.rotation.y = atan2(fwd.x, fwd.z)
	var a := center - right * length * 0.5
	var b := center + right * length * 0.5
	fakewalls.append({a = a, b = b, h = H, base = center.y, team = ctx.team, node = node, mat = mat, t = 0.0, dur = dur, color = color})
	for i in int(4 + length):
		var p := center + right * randf_range(-0.5, 0.5) * length + Vector3(0, 0.3, 0)
		Game.I.vfx.smoke(p, Vector3(randf_range(-1, 1), randf_range(1.0, 2.0), randf_range(-1, 1)), Color(0.55, 0.52, 0.5), 1.2, 1.2, 0.45)
	Game.I.audio.wall_sound("earth", center)
	Game.I.audio.sfx("whisper", center, 0.4)
	stats.fakewalls = int(stats.get("fakewalls", 0)) + 1


func _update_fakewall(f: Dictionary, dt: float) -> bool:
	f.t += dt
	var k := minf(1.0, f.t / 0.3) * minf(1.0, (f.dur - f.t) / 0.5)
	f.mat.albedo_color.a = clampf(k, 0.0, 1.0)
	f.node.position.y = f.base - (1.0 - minf(1.0, f.t / 0.3)) * f.h
	if f.t >= f.dur:
		f.node.queue_free()
		return false
	return true


## Does a hostile fake wall stand between a and b (as seen by team)?
func _behind_fakewall(team: int, a: Vector3, b: Vector3) -> bool:
	for f in fakewalls:
		if f.team == team:
			continue
		if _seg_cross(Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(f.a.x, f.a.z), Vector2(f.b.x, f.b.z)):
			# both ends above the wall's top see over it
			var top: float = f.base + f.h
			if a.y < top or b.y < top:
				return true
	return false


static func _seg_cross(p1: Vector2, p2: Vector2, q1: Vector2, q2: Vector2) -> bool:
	var d1 := (p2 - p1).cross(q1 - p1)
	var d2 := (p2 - p1).cross(q2 - p1)
	var d3 := (q2 - q1).cross(p1 - q1)
	var d4 := (q2 - q1).cross(p2 - q1)
	return d1 * d2 < 0.0 and d3 * d4 < 0.0


# ================================================================ AI hooks (host)
func ai_can_see(ai: Actor, a: Actor) -> bool:
	if a == null or not is_instance_valid(a):
		return false
	if is_invisible(a):
		return false
	return not _behind_fakewall(ai.team, ai.eye(), a.center())


## The actor an AI should go for. Decoys draw aggro, ranged attackers prefer flyers.
func ai_pick_target(ai: Actor) -> Actor:
	var best: Actor = null
	var bd := INF
	var ranged := not bool(ai.get("knight")) if ai.get("knight") != null else false
	var hidden: Actor = null
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a == ai or a.team == ai.team:
			continue
		var target_kind := _is_player(a) or a is Decoy or (a is Enemy and not bool(a.get("dummy")))
		if a is Enemy and bool(a.get("dummy")) and ai.team != 1:
			target_kind = true   # summoned creatures may practice on dummies
		if not target_kind:
			continue
		if not ai_can_see(ai, a):
			hidden = a
			continue
		var d: float = a.global_position.distance_squared_to(ai.global_position)
		if a is Decoy:
			d *= 0.12
		elif ranged and is_flying(a):
			d *= 0.35
		if d < bd:
			bd = d
			best = a
	if best == null:
		if hidden != null:
			_nobody.global_position = hidden.global_position
		return _nobody
	return best


func is_flying(a: Actor) -> bool:
	var m: Morph = morphs.get(a.get_instance_id())
	return m != null and m.flying


# ================================================================ bleeding (claws)
func bleed(a: Actor, src: Actor, t: float, dps: float) -> void:
	for b in bleeds:
		if b.actor == a:
			b.t = maxf(b.t, t)
			return
	bleeds.append({actor = a, src = src, t = t, tick = 0.5, dps = dps})


func _update_bleeds(dt: float) -> void:
	for b in bleeds.duplicate():
		b.t -= dt
		b.tick -= dt
		var a = b.actor
		if not is_instance_valid(a) or not a.alive or b.t <= 0.0:
			bleeds.erase(b)
			continue
		if randf() < 0.4:
			Game.I.vfx.drop(a.center() + Vfx.rand_dir() * 0.25, Vector3(randf() - 0.5, -0.5, randf() - 0.5), Color(0.55, 0.02, 0.04), 0.06, 0.8)
		if b.tick <= 0.0:
			b.tick = 0.5
			a.take_damage(b.dps * 0.5, b.src if is_instance_valid(b.src) else null, Color("c0102a"))


# ================================================================ morph
func morph(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var key := c.get_instance_id()
	if morphs.has(key):
		(morphs[key] as Morph).finish(true)
		morphs.erase(key)
	var m := Morph.new()
	m.setup(self, c, e, ctx)
	morphs[key] = m
	stats.morphs = int(stats.get("morphs", 0)) + 1


func morph_of(a: Actor) -> Morph:
	return morphs.get(a.get_instance_id()) if a else null


## A melee blow of a: claws add a raking cut with bleeding; horns while sprinting charge (player only).
func on_strike(a: Actor) -> void:
	var key := a.get_instance_id()
	if invis.has(key):
		_reveal(key)
	for mr in mirrors:
		if mr.caster == a:
			for rg in mr.rigs:
				if is_instance_valid(rg):
					(rg as Rig).play_swing()
	var m := morph_of(a)
	if m:
		m.on_strike()


# ================================================================ tick
func tick(dt: float) -> void:
	barriers = barriers.filter(func(b: Dictionary) -> bool: return _update_barrier(b, dt))
	auras = auras.filter(func(a: Dictionary) -> bool: return _update_aura(a, dt))
	mirrors = mirrors.filter(func(m: Dictionary) -> bool: return _update_mirror(m, dt))
	armies = armies.filter(func(a: Dictionary) -> bool: return _update_army(a, dt))
	fakewalls = fakewalls.filter(func(f: Dictionary) -> bool: return _update_fakewall(f, dt))
	decoys = decoys.filter(func(d) -> bool: return is_instance_valid(d) and not d.gone)
	_update_invis(dt)
	_update_fear(dt)
	_update_summoned(dt)
	_tick_risers(dt)
	_tick_allies(dt)
	_update_bleeds(dt)
	for key in morphs.keys():
		var m: Morph = morphs[key]
		if not m.tick(dt):
			morphs.erase(key)
	fp_tasks = fp_tasks.filter(func(f: Callable) -> bool: return f.call(dt))
