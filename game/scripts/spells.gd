class_name Spells
extends Node3D
## The spell engine. A spell is a tree of effects (see public/js/spell-schema.js):
## projectile, beam, explosion, zone, chain, rain, wall, summon, heal, shield, blink, buff, light,
## the newer kinds in SpellKinds: barrier, support, illusion, morph and creature summons, and grab (Grab: telekinesis).
## Every visible spell part asks SpellLights for real light (lights.request), so spells light the world.
## Same rules as the web version (public/js/spells.js), drawn with Godot meshes and lights.

const LIMITS := {projectiles = 260, beams = 12, zones = 14, walls = 40, summons = 24, glows = 10}
const WORLD_MASK := 1
const ALIGNED := ["shard", "spear", "crescent"]
const FACING := ["bird", "skull", "bolt", "blade"]
const WorldReact := preload("res://scripts/world_react.gd")

var timers: Array = []         # {t, fn}
var projectiles: Array = []
var beams: Array = []
var zones: Array = []
var walls: Array = []
var summons: Array = []
var arcs: Array = []
var glows: Array = []          # light spells
var _shapes := {}
var _mat_cache := {}
var fx: SpellFx
var lights: SpellLights
var kinds: SpellKinds
var world: WorldReact          # spells change the world (world_react.gd): fire, ice, rock, wet, combos
var grab: Grab                 # SPELLS3: telekinesis (grab.gd)
var reflect_stats := {}        # SPELLS3: beams and chains sent back by reflecting shields (tests read it)
var _cone_shader: Shader
var charging := {}             # the player's spell while it charges up: {caster, spell, t, dur, st}
var _snd_t := {}               # generated sounds: "<id><kind>" -> next time (ms) it may play again


func _ready() -> void:
	var orb := SphereMesh.new(); orb.radius = 0.5; orb.height = 1.0; orb.radial_segments = 16; orb.rings = 8
	var shard := PrismMesh.new(); shard.size = Vector3(0.5, 1.6, 0.5)
	var spear := CylinderMesh.new(); spear.top_radius = 0.0; spear.bottom_radius = 0.22; spear.height = 2.2; spear.radial_segments = 6
	var ring := TorusMesh.new(); ring.inner_radius = 0.38; ring.outer_radius = 0.5; ring.rings = 24; ring.ring_segments = 6
	var cube := BoxMesh.new(); cube.size = Vector3(0.7, 0.7, 0.7)
	var star := SphereMesh.new(); star.radius = 0.55; star.height = 1.1; star.radial_segments = 5; star.rings = 2
	var disc := CylinderMesh.new(); disc.top_radius = 0.5; disc.bottom_radius = 0.5; disc.height = 0.08; disc.radial_segments = 20
	var cres := TorusMesh.new(); cres.inner_radius = 0.3; cres.outer_radius = 0.5; cres.rings = 20; cres.ring_segments = 6
	_shapes = {orb = orb, shard = shard, spear = spear, ring = ring, cube = cube, star = star, disc = disc, crescent = cres}
	fx = SpellFx.new()
	add_child(fx)
	lights = SpellLights.new()
	add_child(lights)
	kinds = SpellKinds.new()
	kinds.name = "Kinds"
	kinds.sp = self
	add_child(kinds)
	world = WorldReact.new()
	world.name = "World"
	world.sp = self
	add_child(world)
	grab = Grab.new()
	grab.name = "Grab"
	grab.sp = self
	add_child(grab)
	# the lights of custom particle layers share the spell light budget
	VfxLayers.light_provider = lights
	_cone_shader = load("res://shaders/fx/lightcone.gdshader")


func clear() -> void:
	for p in projectiles:
		_kill_projectile(p)
	for b in beams:
		b.node.queue_free()
	for z in zones:
		z.node.queue_free()
	for w in walls:
		w.node.queue_free()
		w.body.queue_free()
	for s in summons:
		s.node.queue_free()
	for a in arcs:
		a.node.queue_free()
	for g in glows:
		if is_instance_valid(g.node):
			g.node.queue_free()
	glows.clear()
	kinds.clear()
	world.clear()
	grab.clear()
	lights.clear()
	timers.clear(); projectiles.clear(); beams.clear(); zones.clear(); walls.clear(); summons.clear(); arcs.clear()
	if not charging.is_empty():
		fx.charge_end(charging.st)
		charging = {}
	fx.clear()


# ---------------------------------------------------------------- helpers
func glow_mat(color: Color, boost := 2.6) -> StandardMaterial3D:
	var key := color.to_html() + str(boost)
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color.lerp(Color.WHITE, 0.35) * boost
	_mat_cache[key] = m
	return m


func col(e: Dictionary, key := "color", def := Color.WHITE) -> Color:
	var v = e.get(key, null)
	if v is String and v.begins_with("#"):
		return Color(v)
	return def


func spell_col2(ctx: Dictionary) -> Color:
	var c: Array = ctx.spell.get("colors", ["#ffffff", "#ffffff"])
	return Color(c[1]) if c.size() > 1 else Color.WHITE


func style(e: Dictionary, ctx: Dictionary) -> String:
	return SpellFx.style_of(e, ctx.spell)


func intensity(ctx: Dictionary) -> float:
	return float(SpellFx.look(ctx.spell).get("intensity", 1.0))


func actors() -> Array:
	return Game.I.actors


func dist_to_actor(p: Vector3, a: Actor) -> float:
	var base := a.global_position
	var r := a.radius * a.size_scale
	var y0 := base.y + r
	var y1 := base.y + maxf(r, a.height * a.size_scale - r)
	var q := Vector3(base.x, clampf(p.y, y0, y1), base.z)
	return p.distance_to(q)


func nearest_enemy(team: int, pos: Vector3, max_d: float, exclude := [], filter := Callable()) -> Actor:
	var best: Actor = null
	var bd := max_d
	for a in actors():
		if not a.alive or a.team == team or exclude.has(a):
			continue
		var d: float = a.center().distance_to(pos)
		if d < bd and (not filter.is_valid() or filter.call(a)):
			bd = d
			best = a
	return best


func ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, WORLD_MASK)
	return get_world_3d().direct_space_state.intersect_ray(q)


func line_of_sight(a: Vector3, b: Vector3) -> bool:
	return ray(a, b).is_empty()


func ground_at(x: float, z: float, from_y: float) -> float:
	var h := ray(Vector3(x, from_y, z), Vector3(x, from_y - 60.0, z))
	if h.is_empty():
		return TD.height_at(x, z)
	return h.position.y


func clamp_bounds(p: Vector3, m := 1.0) -> Vector3:
	var lim := TD.PLAY_HALF - m
	return Vector3(clampf(p.x, -lim, lim), p.y, clampf(p.z, -lim, lim))


# ---------------------------------------------------------------- entry point
## How long the player's spell charges before it is released (0 = at once). vfx.charge sets it;
## otherwise strong spells charge longer. Self spells (blink, shield, heal, buff) never wait.
static func charge_time(spell: Dictionary) -> float:
	var c: float = SpellFx.look_of(spell).charge
	if c >= 0.0:
		return 0.0 if c < 0.05 else 0.15 + 0.45 * c
	var only_self := true
	for e in spell.get("effects", []):
		if e is Dictionary and not (e.get("type", "") in ["blink", "shield", "heal", "buff", "support", "barrier", "illusion", "morph"]):
			only_self = false
	if only_self:
		return 0.0
	var pw := float(spell.get("power", float(spell.get("manaCost", 10)) * 2.0))
	if pw < 30.0:
		return 0.0
	return lerpf(0.15, 0.6, clampf((pw - 30.0) / 170.0, 0.0, 1.0))


func cast(caster: Actor, spell: Dictionary) -> void:
	var pl: Player = Game.I.player
	if caster == pl:
		if not charging.is_empty():
			_release_charge()
		var dur := charge_time(spell)
		CastAnim.on_cast(caster, spell, dur)   # CASTFX hook: the spell's cast animation (a visual; the release time stays)
		if dur > 0.0:
			charging = {caster = caster, spell = spell, t = 0.0, dur = dur, st = fx.charge_begin(spell, dur)}
			pl.charge_begin(dur, Color(spell.colors[0]) if spell.has("colors") else Color.WHITE)
			Game.I.audio.sfx("charge", pl.hand_pos(), 0.35 + dur, clampf(1.3 - dur, 0.7, 1.2))
			return
	else:
		CastAnim.on_cast(caster, spell, 0.0)   # CASTFX hook: joined players, NPC wizards (their release is now)
	_cast_now(caster, spell)


func _tick_charge(dt: float) -> void:
	var c: Dictionary = charging
	var pl: Player = Game.I.player
	if not is_instance_valid(c.caster) or not pl.alive:
		fx.charge_end(c.st)
		pl.charge_cancel()
		charging = {}
		return
	c.t += dt
	var k := clampf(c.t / c.dur, 0.0, 1.0)
	pl.charge_k = k
	fx.charge_tick(c.st, pl.hand_pos(), pl.forward(), k)
	if c.t >= c.dur:
		_release_charge()


func _release_charge() -> void:
	var c: Dictionary = charging
	charging = {}
	fx.charge_end(c.st)
	if is_instance_valid(c.caster) and c.caster.alive:
		_cast_now(c.caster, c.spell)


func _cast_now(caster: Actor, spell: Dictionary) -> void:
	var aim := caster.get_aim()
	if caster == Game.I.player:
		Game.I.player.cast_anim = 1.0
		Game.I.player.cast_release(clampf(float(spell.get("power", 20.0)) / 120.0, 0.0, 1.0))
		Game.I.mp.send_cast(spell, aim)
	if not _custom_sound(spell, "cast", aim.origin):
		Game.I.audio.cast_sound(spell, aim.origin)
	fx.cast_flourish(caster, aim.origin, aim.dir, spell)
	var lk := SpellFx.look_of(spell)
	if not lk.layers.is_empty():
		# the spell's own cast particles, a little in front of the hand (for the player: of the camera)
		var at: Vector3 = aim.origin + aim.dir * (1.1 if caster == Game.I.player else 0.4)
		VfxLayers.attach("cast", lk.layers, at, lk.pal, lk.seed, {dir = aim.dir, scale = 0.7 if caster == Game.I.player else 1.0})
	var ctx := {caster = caster, spell = spell, team = caster.team, depth = 1, root = true,
		pos = aim.origin, dir = aim.dir, point = aim.point, target = aim.target, hit_actor = null}
	run_list(spell.get("effects", []), ctx)
	kinds.on_cast(caster, spell, aim)
	var m := kinds.morph_of(caster)
	if m:
		m.after_cast(spell, aim)


## Damage of a list of follow-up effects (a rough sum, for barriers that stop them).
static func list_damage(list) -> float:
	var d := 0.0
	if list is Array:
		for x in list:
			if x is Dictionary:
				d += float(x.get("damage", 0.0)) * float(x.get("count", 1))
	return d


## Plays a generated sound of the spell (SpellSounds), at most every 150 ms per spell and kind.
## True when the spell has its own sound for this kind (then the element sound is skipped).
func _custom_sound(spell: Dictionary, kind: String, pos: Vector3, vol := 1.0) -> bool:
	var id := SpellSounds.id_of(spell)
	if id == "" or not SpellSounds.has_for(spell, kind):
		return false
	var key := id + kind
	var now := Time.get_ticks_msec()
	if int(_snd_t.get(key, 0)) > now:
		return true
	_snd_t[key] = now + 150
	if _snd_t.size() > 200:
		_snd_t.clear()
	return SpellSounds.play_for(spell, kind, pos, vol)


## The spell's "impact" particle layers at a hit or a blast. R: size of the hit (blast radius).
func _impact_layers(lk: Dictionary, pos: Vector3, normal: Vector3, R: float) -> void:
	if lk.get("layers", []).is_empty():
		return
	VfxLayers.attach("impact", lk.layers, pos, lk.pal, lk.seed, {dir = normal if normal.length_squared() > 0.01 else Vector3.UP,
		scale = clampf(R / 3.0, 0.4, 3.0)})


## Does this list of follow-up effects start with its own blast (which shows the impact layers itself)?
static func _has_blast(list) -> bool:
	if list is Array:
		for x in list:
			if x is Dictionary and x.get("type", "") == "explosion" and float(x.get("delay", 0.0)) < 0.3:
				return true
	return false


func run_list(list, ctx: Dictionary) -> void:
	if not (list is Array):
		return
	for e in list:
		if e is Dictionary:
			run(e, ctx)


func run(e: Dictionary, ctx: Dictionary) -> void:
	var rep := clampi(int(e.get("repeat", 1)), 1, 8)
	for i in rep:
		var t := float(e.get("delay", 0.0)) + i * float(e.get("interval", 0.25))
		var go := func() -> void:
			var c := ctx
			if ctx.root and i > 0 and is_instance_valid(ctx.caster) and ctx.caster.alive:
				var aim: Dictionary = ctx.caster.get_aim()
				c = ctx.duplicate()
				c.pos = aim.origin; c.dir = aim.dir; c.point = aim.point; c.target = aim.target
			exec(e, c)
		if t <= 0.0:
			go.call()
		else:
			timers.append({t = t, fn = go})


func child(ctx: Dictionary, pos: Vector3, dir: Vector3, hit_actor: Actor = null) -> Dictionary:
	var c := ctx.duplicate()
	c.depth = ctx.depth + 1
	c.root = false
	c.pos = pos
	c.dir = dir.normalized() if dir.length() > 0.001 else Vector3.FORWARD
	c.point = pos
	c.hit_actor = hit_actor
	c.target = null
	return c


## Where a placed effect goes ("self" or "aim"); ground = snap to the floor.
func place(e: Dictionary, ctx: Dictionary, ground: bool) -> Vector3:
	var c: Actor = ctx.caster
	var p: Vector3
	if e.get("at", "aim") == "self":
		p = c.global_position if is_instance_valid(c) and (c.alive or c == Game.I.player) else ctx.pos
	else:
		p = ctx.point
		if ctx.root and is_instance_valid(c):
			var from := c.global_position
			var h := Vector3(p.x - from.x, 0, p.z - from.z)
			if h.length() > 38.0:
				h = h.normalized() * 38.0
				p.x = from.x + h.x
				p.z = from.z + h.z
				p.y = minf(p.y, from.y + 6.0)
	p = clamp_bounds(p, 1.0)
	if ground:
		p.y = ground_at(p.x, p.z, p.y + 0.5)
	elif e.get("at", "aim") == "self":
		p.y += c.height * 0.5
	return p


func exec(e: Dictionary, ctx: Dictionary) -> void:
	match e.get("type", ""):
		"projectile": spawn_projectiles(e, ctx)
		"beam": spawn_beam(e, ctx)
		"explosion": explode(e, ctx)
		"zone": spawn_zone(e, ctx)
		"chain": chain(e, ctx)
		"rain": rain(e, ctx)
		"wall": spawn_wall(e, ctx)
		"summon": summon(e, ctx)
		"heal": heal(e, ctx)
		"shield": shield(e, ctx)
		"blink": blink(e, ctx)
		"buff": buff(e, ctx)
		"light": light(e, ctx)
		"barrier": kinds.barrier(e, ctx)
		"support": kinds.support(e, ctx)
		"illusion": kinds.illusion(e, ctx)
		"morph": kinds.morph(e, ctx)
		"grab": grab.cast(e, ctx)


# ---------------------------------------------------------------- projectiles
func spawn_projectiles(e: Dictionary, ctx: Dictionary) -> void:
	var n := clampi(int(e.get("count", 1)), 1, 24)
	var spread := float(e.get("spread", 20.0 if n > 1 else 0.0))
	var base: Vector3 = ctx.dir
	var is_ring := spread >= 359.0 and n > 1
	if is_ring and absf(base.y) > 0.9:
		base = Vector3(1, 0, 0)
	for i in n:
		var ang := 0.0
		if n > 1:
			ang = float(i) / n * TAU if is_ring else deg_to_rad(-spread / 2.0 + spread * i / (n - 1))
		var d := base.rotated(Vector3.UP, ang)
		if n > 1 and spread > 0.0:
			d.y += randf_range(-0.03, 0.03)
			d = d.normalized()
		add_projectile(e, ctx, ctx.pos, d, i, n)


## idx, n: this projectile's number in a volley of n (only the first ones carry particle layers and sounds).
func add_projectile(e: Dictionary, ctx: Dictionary, pos: Vector3, dir: Vector3, idx := 0, n := 1) -> Dictionary:
	if projectiles.size() >= LIMITS.projectiles:
		return {}
	var size := float(e.get("size", 0.4))
	var color := col(e)
	var plain: bool = e.get("plain", false)
	var shape: String = e.get("shape", "orb")
	var st := style(e, ctx)
	var c2 := spell_col2(ctx)
	var lk := SpellFx.look_of(ctx.spell, e)
	var node := Node3D.new()
	var mi: Node3D
	var wings: Array = []
	var is_form := false
	var rain_drop: bool = e.get("_drop", false)
	if plain:
		var arrow := MeshInstance3D.new()
		arrow.mesh = _shapes.spear
		arrow.material_override = Mats.get_mat("wood")
		arrow.scale = Vector3(size * 0.25, size * 0.9, size * 0.25)
		arrow.rotation.x = -PI / 2.0
		arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(arrow)
		mi = arrow
	else:
		# custom look: a composed body (vfx.form) and/or a surface formula instead of the element core
		var smat := SpellFx.surface_mat(lk, "sphere")
		var form_node: Node3D = SpellShapes.build(lk.form, lk.pal, smat, lk.seed) if not lk.form.is_empty() else null
		var body := fx.build_form(form_node, st, color, c2, size, lk) if form_node else fx.build_projectile(shape, st, color, c2, size, _shapes, lk, smat)
		node.add_child(body.node)
		mi = body.mesh
		wings = body.wings
		is_form = body.get("form", false)
	var lreq := {}
	if size >= 0.15 and not plain:
		lreq = lights.request(node, pos, SpellFx.bright(color, c2), (1.0 + size * 1.6) * float(lk.glow), 3.5 + size * 6.0, st, 0.0,
			1.0 + size, size >= 0.7)
	add_child(node)
	node.global_position = pos
	if not plain:
		var loop: AudioStreamPlayer3D = SpellSounds.flight_for(ctx.spell, node) if idx < 3 and not rain_drop else null
		if loop == null and size >= 0.35:
			Game.I.audio.flight_loop(st, shape, node)
	var flayers: Node3D = null
	var lead := idx < 6 if not rain_drop else idx % 4 == 0
	if not plain and lead and not lk.layers.is_empty():
		flayers = VfxLayers.attach("flight", lk.layers, node, lk.pal, lk.seed, {dir = dir,
			density = 0.35 if rain_drop else 1.0 / sqrt(maxf(float(n), 1.0)), scale = clampf(size / 0.5, 0.5, 2.5)})
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 1e-4:
		side = Vector3(1, 0, 0)
	side = side.normalized()
	var p := {
		e = e, ctx = ctx, team = ctx.team, caster = ctx.caster,
		core = pos, pos = pos, vel = dir * float(e.get("speed", 30.0)), t = 0.0, life = float(e.get("lifetime", 3.0)),
		bounces = int(e.get("bounces", 0)), hit = [], node = node, mesh = mi, light = lreq, side = side,
		up2 = side.cross(dir).normalized(), phase = randf() * 6.0, dead = false,
		homing_target = null, homing_t = 0.0, returning = false, color = color, color2 = c2, size = size,
		shape = shape, style = st, wings = wings, trail_mode = "none", look = lk,
		form = is_form, layers = flayers, lead = lead,
	}
	if not plain and e.get("trail", true):
		var mode: String = SpellFx.look(ctx.spell).get("trail", "auto")
		p.trail_mode = "auto" if mode == "ribbon" else mode
		var want_ribbon: bool = mode == "ribbon" or (mode == "auto" and SpellFx.STYLES[st].ribbon)
		if flayers != null and mode != "ribbon" and SpellFx.has_phase(lk, "flight", "trail"):
			want_ribbon = false   # its own trail particles draw the tail
		if want_ribbon and projectiles.size() < 60:
			var tl: float = lk.trail_len
			var wisp := 0.9 if st in ["fire", "shadow", "void", "chaos", "wind"] or lk.core == "smoky" else (0.25 if st in ["ice", "holy", "lightning"] else 0.55)
			p.trail_r = fx.trail_new(SpellFx.bright(color, c2).lerp(c2, 0.3), (size * 0.6 + 0.09) * (0.75 + 0.25 * tl),
				(0.2 + size * 0.2) * tl, wisp)
	projectiles.append(p)
	return p


func _kill_projectile(p: Dictionary) -> void:
	if p.dead and not is_instance_valid(p.node):
		return
	p.dead = true
	if p.has("trail_r"):
		fx.trail_end(p.trail_r)
	if p.light is Dictionary and not p.light.is_empty():
		lights.release(p.light)
		p.light = {}
	if is_instance_valid(p.node):
		p.node.queue_free()


func _path_offset(p: Dictionary) -> Vector3:
	var t: float = p.t
	var amp := minf(1.4, 0.5 + p.size * 0.5)
	match p.e.get("path", "straight"):
		"wave":
			return p.side * sin(t * 9.0 + p.phase) * amp
		"spiral":
			return p.side * cos(t * 11.0 + p.phase) * amp * 0.8 + p.up2 * sin(t * 11.0 + p.phase) * amp * 0.8
		"zigzag":
			var x := fmod(t * 3.0 + p.phase, 2.0)
			return p.side * (((x if x < 1.0 else 2.0 - x) * 2.0 - 1.0) * amp)
	return Vector3.ZERO


func _update_projectile(p: Dictionary, dt: float) -> void:
	var e: Dictionary = p.e
	p.t += dt
	p.life -= dt
	var homing := float(e.get("homing", 0.0))
	if homing > 0.0 and not p.returning:
		p.homing_t -= dt
		if p.homing_t <= 0.0:
			p.homing_t = 0.25
			var fwd: Vector3 = p.vel.normalized()
			var core: Vector3 = p.core
			p.homing_target = nearest_enemy(p.team, core, 50.0, [], func(a: Actor) -> bool: return (a.center() - core).normalized().dot(fwd) > 0.1)
		if p.homing_target and is_instance_valid(p.homing_target) and p.homing_target.alive:
			var speed: float = p.vel.length()
			var want: Vector3 = (p.homing_target.center() - p.core).normalized() * speed
			p.vel = p.vel.lerp(want, minf(1.0, homing * dt * 5.0)).normalized() * speed
	if e.get("path", "") == "boomerang":
		if not p.returning and p.t > float(e.get("lifetime", 3.0)) * 0.4:
			p.returning = true
			p.hit.clear()
		if p.returning and is_instance_valid(p.caster):
			var speed: float = p.vel.length()
			var home: Vector3 = p.caster.center() - p.core
			if home.length() < 1.2:
				_kill_projectile(p)
				return
			p.vel = p.vel.lerp(home.normalized() * speed, minf(1.0, dt * 5.0)).normalized() * speed
	p.vel.y -= 20.0 * float(e.get("gravity", 0.0)) * dt
	var step_len: float = p.vel.length() * dt
	var steps := clampi(ceili(step_len / 0.6), 1, 8)
	var sdt := dt / steps
	for s in steps:
		if p.dead:
			break
		var prev: Vector3 = p.pos
		p.core += p.vel * sdt
		p.pos = p.core + _path_offset(p)
		_collide_projectile(p, prev)
	if p.dead:
		return
	if p.life <= 0.0:
		run_list(e.get("onExpire", []), child(p.ctx, p.pos, p.vel))
		if not e.get("plain", false):
			fx.impact(p.pos, -p.vel.normalized(), p.color, p.color2, p.style, p.size * 0.7, false, p.look)
			if p.lead and not _has_blast(e.get("onExpire", [])):
				_impact_layers(p.look, p.pos, -p.vel.normalized(), p.size * 2.0)
		_kill_projectile(p)
		return
	var node: Node3D = p.node
	node.global_position = p.pos
	var shape: String = p.shape
	var is_form: bool = p.get("form", false)
	if is_form or shape in ALIGNED or shape in FACING or e.get("plain", false):
		if p.vel.length() > 0.01:
			var up := Vector3.UP if absf(p.vel.normalized().y) < 0.99 else Vector3.RIGHT
			node.look_at(p.pos + p.vel, up)
		if shape in ALIGNED and not e.get("plain", false) and not is_form:
			p.mesh.rotation.z = p.t * 8.0
	elif shape == "disc":
		p.mesh.rotation.y += dt * 25.0
	elif shape == "orb" or shape == "cube" or shape == "star" or shape == "ring":
		p.mesh.rotation.x += dt * 4.0
		p.mesh.rotation.y += dt * 6.0
	fx.animate_projectile(p, dt)
	if not e.get("plain", false):
		fx.projectile_tick(p, dt)


func _collide_projectile(p: Dictionary, prev: Vector3) -> void:
	var e: Dictionary = p.e
	var r: float = p.size * 0.5
	for a in actors():
		if not a.alive or a.team == p.team or p.hit.has(a):
			continue
		if dist_to_actor(p.pos, a) > a.radius * a.size_scale + r:
			continue
		if a.shield > 0.0 and a.shield_reflect:
			p.vel = -p.vel
			p.team = a.team
			p.caster = a
			p.ctx = p.ctx.duplicate()
			p.ctx.caster = a
			p.ctx.team = a.team
			p.core += p.vel.normalized()
			p.hit.clear()
			Game.I.vfx.burst(p.pos, 16, Color("ffe08a"), Color.WHITE, 5.0, 0.6, 0.3)
			Game.I.audio.play("chime", p.pos)
			return
		_projectile_hit_actor(p, a)
		if not e.get("pierce", false):
			_kill_projectile(p)
			return
		p.hit.append(a)
	var h := ray(prev, p.pos + (p.pos - prev).normalized() * maxf(0.05, r * 0.7))
	# world: missiles splash on open water instead of flying on to the river bed
	var wh: Dictionary = world.water_ray(prev, p.pos)
	if not wh.is_empty() and (h.is_empty() or prev.distance_to(wh.position) < prev.distance_to(h.position)):
		h = wh
	if h.is_empty():
		if p.pos.y < TD.height_at(p.pos.x, p.pos.z):
			h = {position = p.pos, normal = TD.normal_at(p.pos.x, p.pos.z), collider = null}
		else:
			return
	var collider = h.get("collider")
	if collider and is_instance_valid(collider) and collider.has_meta("wall"):
		damage_wall(collider.get_meta("wall"), float(e.get("damage", 12.0)))
	var normal: Vector3 = h.normal
	if p.bounces > 0:
		p.bounces -= 1
		var vn: float = p.vel.dot(normal)
		if vn < 0.0:
			p.vel = (p.vel - normal * 2.0 * vn) * 0.85
		p.core = h.position + normal * 0.25
		p.pos = p.core
		Game.I.audio.play("hit", p.pos)
		return
	p.pos = h.position
	_impact(p, normal)


func _projectile_hit_actor(p: Dictionary, a: Actor) -> void:
	var e: Dictionary = p.e
	var dmg := float(e.get("damage", 12.0))
	if dmg > 0.0:
		Actor.hint_element = "physical" if e.get("plain", false) else p.style
		a.take_damage(dmg, p.caster if is_instance_valid(p.caster) else null, p.color)
	if e.get("status") is Dictionary:
		a.apply_status(e.status, p.caster)
	var kb := float(e.get("knockback", 3.0))
	if kb != 0.0:
		a.knockback(p.vel.normalized(), kb)
	if e.get("plain", false):
		Game.I.audio.play("thud", p.pos)
	if not e.get("plain", false):
		fx.impact(p.pos, -p.vel.normalized(), p.color, p.color2, p.style, maxf(0.3, p.size), false, p.look)
		var blast := _has_blast(e.get("onHit", []))
		if not blast and not _custom_sound(p.ctx.spell, "impact", p.pos, clampf(0.6 + p.size * 0.5, 0.5, 1.2)):
			Game.I.audio.impact_sound(p.style, p.pos, p.size)
		if p.lead and not blast:
			_impact_layers(p.look, p.pos, -p.vel.normalized(), p.size * 2.5)
	run_list(e.get("onHit", []), child(p.ctx, p.pos, p.vel, a))


func _impact(p: Dictionary, normal: Vector3) -> void:
	var e: Dictionary = p.e
	var pos: Vector3 = p.pos + normal * 0.2
	if e.get("plain", false):
		Game.I.vfx.burst(pos, 6, Color("8a7a60"), Color("5a4a3a"), 2.0, 0.3, 0.5, normal, 0.9, {additive = false, gravity = 6.0})
		Game.I.audio.play("thud", pos)
	else:
		fx.impact(pos, normal, p.color, p.color2, p.style, maxf(0.3, p.size), true, p.look)
		var blast := _has_blast(e.get("onHit", []))
		if not blast and not _custom_sound(p.ctx.spell, "impact", pos, clampf(0.6 + p.size * 0.5, 0.5, 1.2)) and e.get("onHit", []).is_empty():
			Game.I.audio.impact_sound(p.style, pos, p.size)
		if p.lead and not blast:
			_impact_layers(p.look, pos, normal, p.size * 2.5)
	var on_hit: Array = e.get("onHit", [])
	if not on_hit.is_empty():
		var v: Vector3 = p.vel
		var vn := v.dot(normal)
		v -= normal * 2.0 * vn
		if v.y < 0.2 * v.length():
			v.y = 0.2 * v.length()
		run_list(on_hit, child(p.ctx, pos, v))
	if not e.get("plain", false):
		world.hit(pos, p.style, maxf(1.0, p.size * 3.0), p.ctx, p.vel, "impact", float(e.get("damage", 12.0)))
	_kill_projectile(p)


# ---------------------------------------------------------------- beams
func spawn_beam(e: Dictionary, ctx: Dictionary) -> void:
	if beams.size() >= LIMITS.beams:
		return
	var color := col(e)
	var node := Node3D.new()
	var core := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 1.0; cm.bottom_radius = 1.0; cm.height = 1.0; cm.radial_segments = 12
	core.mesh = cm
	var st := style(e, ctx)
	var lk := SpellFx.look_of(ctx.spell, e)
	var smat := SpellFx.surface_mat(lk, "beam", true)
	var bmat: ShaderMaterial = smat if smat else fx.beam_mat(color, spell_col2(ctx), st)
	core.material_override = bmat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var outer := MeshInstance3D.new()
	outer.mesh = cm
	outer.material_override = Vfx.fresnel_mat(color if smat == null else spell_col2(ctx), 3.0 if smat == null else 0.35)
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(core)
	node.add_child(outer)
	var w0 := float(e.get("width", 0.3))
	var light := lights.request(null, ctx.pos, SpellFx.bright(color, spell_col2(ctx)), 2.2 + w0 * 2.0, 8.0 + w0 * 6.0, st, 0.0, 3.0, true)
	var light2 := lights.request(null, ctx.pos, SpellFx.bright(color, spell_col2(ctx)), 1.2 + w0, 4.0 + w0 * 3.0, st, 0.0, 2.0)
	add_child(node)
	var bl: Node3D = null
	if not lk.layers.is_empty():
		bl = VfxLayers.attach("flight", lk.layers, ctx.pos, lk.pal, lk.seed, {dir = ctx.dir, line = float(e.get("range", 30.0)),
			scale = clampf(w0 / 0.3, 0.5, 2.5)})
	beams.append({e = e, ctx = ctx, t = 0.0, node = node, core = core, outer = outer, tick = 0.0, dir = ctx.dir,
		root = ctx.root, origin = ctx.pos, light = light, light2 = light2, color = color, style = st, mat = bmat, mark = 0.0,
		circle = fx.runes(ctx.pos, 0.5, color, spell_col2(ctx), float(e.get("duration", 1.5)), false, ctx.dir, 6.0, 2.5),
		surf = smat != null, layers = bl, look = lk, hit_t = 0.0})
	ctx.caster.channeling = maxf(ctx.caster.channeling, float(e.get("duration", 1.5)))
	if SpellSounds.flight_for(ctx.spell, node) == null:
		Game.I.audio.beam_start(st, ctx.pos, float(e.get("duration", 1.5)))


func _update_beam(b: Dictionary, dt: float) -> bool:
	var e: Dictionary = b.e
	var c: Actor = b.ctx.caster if is_instance_valid(b.ctx.caster) else null
	var dur := float(e.get("duration", 1.5))
	b.t += dt
	if b.t >= dur or (b.root and (c == null or not c.can_act())):
		b.node.queue_free()
		lights.release(b.light)
		lights.release(b.light2)
		VfxLayers.stop(b.layers)
		if is_instance_valid(b.circle):
			b.circle.queue_free()
		return false
	var origin: Vector3 = b.origin
	if b.root and c:
		origin = c.hand_pos()
		var want: Vector3 = c.get_aim().dir
		b.dir = want if c == Game.I.player else b.dir.lerp(want, minf(1.0, dt * 2.5)).normalized()
	var dir: Vector3 = b.dir
	var rng := float(e.get("range", 30.0))
	var h := ray(origin, origin + dir * rng)
	var length := rng if h.is_empty() else origin.distance_to(h.position)
	length = kinds.clip_beam(origin, dir, length, b.ctx.team)
	var target: Actor = null
	var w := float(e.get("width", 0.3)) * 0.5
	for a in actors():
		if not a.alive or a.team == b.ctx.team:
			continue
		var t: float = (a.center() - origin).dot(dir)
		if t < 0.0 or t > length:
			continue
		if dist_to_actor(origin + dir * t, a) < a.radius * a.size_scale + w + 0.1:
			length = t
			target = a
	var end := origin + dir * length
	# SPELLS3: a reflecting shield cuts the beam and sends the rest back along its line at the caster
	var refl: Actor = target if target and c and c != target and target.shield > 0.0 and target.shield_reflect else null
	var back_end := _beam_return(b, refl, end, c)
	b.tick -= dt
	if b.tick <= 0.0:
		b.tick = 0.15
		var dps := float(e.get("dps", 30.0))
		if refl:
			_beam_reflect_tick(b, refl, c, dps, back_end, dir)
		elif target:
			if dps > 0.0:
				Actor.hint_element = b.style
				target.take_damage(dps * 0.15, c, b.color)
			if e.get("status") is Dictionary:
				target.apply_status(e.status, c)
			var kb := float(e.get("knockback", 0.0))
			if kb != 0.0:
				target.knockback(dir, kb * 0.25)
		if not h.is_empty() and h.collider and h.collider.has_meta("wall") and length >= origin.distance_to(h.position) - 0.01:
			damage_wall(h.collider.get_meta("wall"), dps * 0.15)
	var flick := 1.0 + sin(b.t * 60.0) * 0.15
	var node: Node3D = b.node
	node.global_position = origin + dir * length * 0.5
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	node.basis = Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, PI / 2.0)
	var fade := minf(1.0, (dur - b.t) * 5.0)
	var grow := minf(1.0, b.t * 8.0)
	b.core.scale = Vector3(w * 1.1 * flick * fade * grow, length, w * 1.1 * flick * fade * grow)
	b.outer.scale = Vector3(w * 1.6 * flick * grow, length, w * 1.6 * flick * grow)
	if b.surf:
		# surface formula: uv.y runs along the beam, two meters per unit so patterns do not stretch
		b.mat.set_shader_parameter("uv_scale", Vector2(1.0, length / 2.0))
		b.mat.set_shader_parameter("fade", fade)
	else:
		b.mat.set_shader_parameter("length_m", length)
		b.mat.set_shader_parameter("alpha", fade)
	if b.layers != null:
		VfxLayers.set_line(b.layers, origin, end)
	b.hit_t -= dt
	if b.hit_t <= 0.0 and (target != null or not h.is_empty()) and not b.look.layers.is_empty():
		b.hit_t = 0.7
		_impact_layers(b.look, end, -dir, 1.5 + w * 2.0)
	b.light.pos = end - dir * 0.3
	b.light2.pos = origin + dir * minf(length * 0.5, 6.0)
	b.light.energy = (2.2 + w * 4.0) * fade
	if is_instance_valid(b.circle):
		var up2 := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
		b.circle.global_transform = Transform3D(Basis.looking_at(-dir, up2), origin + dir * 0.4)
	var c2 := spell_col2(b.ctx)
	var vfx: Vfx = Game.I.vfx
	var back := -dir
	if not h.is_empty() and target == null:
		back = h.normal
	for i in 2:
		vfx.streak(end, (back + Vfx.rand_dir() * 0.9).normalized() * randf_range(4.0, 9.0), c2 if randf() < 0.5 else b.color, 0.08 + w * 0.2, 0.35, 9.0)
	vfx.glow(end, Vector3.ZERO, b.color, 1.2 + w * 3.0, 0.08)
	match b.style:
		"fire", "chaos":
			vfx.flame(end, back * 2.0 + Vector3(0, 1.5, 0), b.color, 0.8 + w * 2.0, 0.4)
			if randf() < 0.3:
				vfx.smoke(end, Vector3(0, 1.5, 0), SpellFx.STYLES.fire.smoke, 1.0, 1.5, 0.4)
		"lightning":
			if randf() < 0.3:
				fx.bolt(origin, end, b.color, 0.06 + w * 0.2, 0.08, false)
		"ice":
			if randf() < 0.2:
				vfx.debris("ice", end, 1, 4.0, 0.3, 1.0, back, 0.8)
		"shadow", "void":
			vfx.smoke(end, back, SpellFx.STYLES.shadow.smoke, 1.0 + w, 0.6, 0.6)
		"water", "blood":
			vfx.drop(end, (back + Vfx.rand_dir()).normalized() * 4.0, b.color, 0.2, 0.6)
	if randf() < 0.5:
		vfx.glow(origin + dir * randf() * length, Vfx.rand_dir() * 0.5, b.color, 0.2 + w, 0.3)
	b.wt = float(b.get("wt", 0.0)) - dt
	if b.wt <= 0.0 and (target != null or not h.is_empty()):
		b.wt = 0.4
		world.hit(end, b.style, 1.0 + w * 2.0, b.ctx, dir, "beam", float(e.get("dps", 30.0)) * 0.4)
	b.mark -= dt
	if b.mark <= 0.0 and not h.is_empty() and target == null and h.normal.y > 0.5:
		b.mark = 0.5
		fx.decal(end, SpellFx.STYLES[b.style].decal, 1.6 + w * 2.0, 8.0, b.color)
	return true


## SPELLS3: the returned part of a beam (shield colors) from the reflecting actor toward the caster.
## Returns where it ends (the caster, or the first wall or barrier in between; INF when there is none).
func _beam_return(b: Dictionary, refl: Actor, from: Vector3, c: Actor) -> Vector3:
	if refl == null or c == null:
		if b.has("ret") and is_instance_valid(b.ret):
			b.ret.visible = false
		return Vector3.INF
	var to := c.center()
	var d := to - from
	var L := d.length()
	if L < 0.2:
		return Vector3.INF
	var dir := d / L
	var h := ray(from + dir * 0.3, to)
	if not h.is_empty():
		L = from.distance_to(h.position)
	L = kinds.clip_beam(from, dir, L, refl.team)
	var end := from + dir * L
	if not b.has("ret") or not is_instance_valid(b.ret):
		var cols: Array = refl.get_meta("shield_cols", [Color("ffe08a"), Color.WHITE])
		var node := Node3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 1.0; cm.bottom_radius = 1.0; cm.height = 1.0; cm.radial_segments = 12
		var core := MeshInstance3D.new()
		core.mesh = cm
		var m := fx.beam_mat(cols[0], cols[1], "holy")
		core.material_override = m
		core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var outer := MeshInstance3D.new()
		outer.mesh = cm
		outer.material_override = Vfx.fresnel_mat(cols[0], 3.0)
		outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(core)
		node.add_child(outer)
		b.node.add_child(node)
		b.ret = node
		b.ret_mat = m
		b.ret_col = cols[0]
		Game.I.audio.play("chime", from)
		Game.I.audio.shield_hit(from)
	var node2: Node3D = b.ret
	node2.visible = true
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	# thinner than the beam and a little above it, so the beam going in and the part coming back read as two
	var w := float(b.e.get("width", 0.3)) * 0.5 * (1.0 + sin(b.t * 50.0) * 0.12)
	var lift := Vector3(0, clampf(w * 2.2, 0.2, 0.6), 0) * clampf(L / 3.0, 0.0, 1.0)
	node2.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, PI / 2.0), from + dir * L * 0.5 + lift)
	(node2.get_child(0) as Node3D).scale = Vector3(w * 0.6, L, w * 0.6)
	(node2.get_child(1) as Node3D).scale = Vector3(w * 1.0, L, w * 1.0)
	b.ret_mat.set_shader_parameter("length_m", L)
	b.ret_mat.set_shader_parameter("alpha", 1.0)
	var vfx: Vfx = Game.I.vfx
	vfx.glow(from, Vector3.ZERO, b.ret_col, 1.4 + w * 3.0, 0.08)
	if randf() < 0.6:
		vfx.streak(from, (-dir + Vfx.rand_dir()).normalized() * randf_range(4.0, 8.0), b.ret_col, 0.08, 0.3, 6.0)
	vfx.glow(end, Vector3.ZERO, b.ret_col, 0.8 + w * 2.0, 0.08)
	return end


## SPELLS3: a tick of a reflected beam: the shield pays the beam's damage and the caster gets it (if the way back is clear).
func _beam_reflect_tick(b: Dictionary, refl: Actor, c: Actor, dps: float, back_end: Vector3, dir: Vector3) -> void:
	var e: Dictionary = b.e
	var amt := dps * 0.15
	if not Game.I.mp.puppet():
		refl.shield = maxf(0.0, refl.shield - amt)
	reflect_stats.beam_ticks = int(reflect_stats.get("beam_ticks", 0)) + 1
	reflect_stats.beam_drained = float(reflect_stats.get("beam_drained", 0.0)) + amt
	if back_end == Vector3.INF or back_end.distance_to(c.center()) > c.radius * c.size_scale + 0.6:
		return
	if amt > 0.0:
		Actor.hint_element = b.style
		var dealt := c.take_damage(amt, refl, b.color)
		reflect_stats.beam_returned = float(reflect_stats.get("beam_returned", 0.0)) + dealt
	if e.get("status") is Dictionary:
		c.apply_status(e.status, refl)
	var kb := float(e.get("knockback", 0.0))
	if kb != 0.0:
		c.knockback(-dir, kb * 0.25)


# ---------------------------------------------------------------- explosion
func _clamp_along_ray(ctx: Dictionary, mx: float) -> Vector3:
	var d: float = ctx.point.distance_to(ctx.pos)
	return ctx.point if d <= mx else ctx.pos + ctx.dir * mx


func explode(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster if is_instance_valid(ctx.caster) else null
	var pos: Vector3
	if e.get("at", "aim") == "self" and c:
		pos = c.center()
	else:
		pos = _clamp_along_ray(ctx, 40.0) if ctx.root else ctx.point
		if ctx.root:
			pos = kinds.shell_point(ctx.pos, pos, ctx.team)   # aimed into a foe's barrier: it goes off on the shell
	var R := float(e.get("radius", 4.0))
	var color := col(e)
	var c2 := spell_col2(ctx)
	var vfx: Vfx = Game.I.vfx
	var st := style(e, ctx)
	var lk := SpellFx.look_of(ctx.spell, e)
	fx.explosion(pos, R, color, c2, st, intensity(ctx), lk)
	_impact_layers(lk, pos, Vector3.UP, R)
	var big := R * intensity(ctx)
	lights.request(null, pos + Vector3(0, 0.6, 0), SpellFx.bright(color, c2), 3.0 + big * 0.8, R * 3.0 + 4.0, st,
		(1.6 if st in ["fire", "chaos"] else 0.7) + R * 0.06, 2.0 + big * 0.3, big >= 4.0)
	if not _custom_sound(ctx.spell, "impact", pos, clampf(R / 4.0, 0.6, 1.4)):
		Game.I.audio.explosion_sound(st, pos, R * intensity(ctx), SpellFx.look(ctx.spell).get("sfx", "auto"))
	var pd := Game.I.player.center().distance_to(pos)
	vfx.shake = minf(2.0, vfx.shake + maxf(0.0, 1.0 - pd / (R * 4.0 + 4.0)) * (0.3 + R / 8.0) * intensity(ctx))
	var dmg := float(e.get("damage", 20.0))
	var kb := float(e.get("knockback", 10.0))
	var guard: Array = kinds.blast_guard(pos, R, ctx.team, maxf(dmg, absf(kb) * 0.5))   # barriers in reach take the blast
	for a in actors():
		if not a.alive:
			continue
		var d := dist_to_actor(pos, a)
		if d > R + a.radius:
			continue
		var fall := 1.0 - 0.5 * minf(1.0, d / R)
		var away: Vector3 = a.center() - pos
		away = Vector3.UP if away.length_squared() < 0.01 else away.normalized()
		if a.team != ctx.team and kinds.sheltered(guard, pos, a):
			continue
		if a.team != ctx.team:
			if dmg > 0.0:
				Actor.hint_element = st
				a.take_damage(dmg * fall, c, color)
			if e.get("status") is Dictionary:
				a.apply_status(e.status, c)
			if kb != 0.0:
				a.knockback(away, kb * fall)
		elif a == c and kb > 0.0 and e.get("at", "aim") != "self":
			a.knockback(away, kb * fall * 0.6)
	for w in walls.duplicate():
		if w.pos.distance_to(pos) < R + w.length * 0.5:
			damage_wall(w, dmg * 1.5)
	world.hit(pos, st, R, ctx, ctx.dir, "blast", dmg)
	if dmg >= 8.0 or absf(kb) >= 15.0:
		for p in projectiles:
			if not p.dead and p.team != ctx.team and p.pos.distance_to(pos) < R * 0.8:
				fx.impact(p.pos, Vector3.UP, p.color, Color.WHITE, p.style, 0.3)
				_kill_projectile(p)


# ---------------------------------------------------------------- zone
func spawn_zone(e: Dictionary, ctx: Dictionary) -> void:
	if zones.size() >= LIMITS.zones:
		_remove_zone(zones[0])
	var pos := place(e, ctx, true)
	if ctx.root and e.get("at", "aim") != "self":
		pos = kinds.shell_point(ctx.pos, pos, ctx.team, true)   # aimed into a foe's barrier: it pools outside
	var R := float(e.get("radius", 4.0))
	var color := col(e)
	var node := Node3D.new()
	var disc := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = 1.0; dm.bottom_radius = 1.0; dm.height = 0.02; dm.radial_segments = 40
	disc.mesh = dm
	var dmat := StandardMaterial3D.new()
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	dmat.albedo_color = Color(color.r, color.g, color.b, 0.0)
	disc.material_override = dmat
	disc.scale = Vector3(R, 1, R)
	var rg := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.95; tm.outer_radius = 1.0; tm.rings = 48; tm.ring_segments = 4
	rg.mesh = tm
	rg.material_override = glow_mat(color, 2.5)
	rg.scale = Vector3(R, 1.5, R)
	var inner := MeshInstance3D.new()
	inner.mesh = tm
	inner.material_override = rg.material_override
	inner.scale = Vector3(R * 0.55, 1.5, R * 0.55)
	for m in [disc, rg, inner]:
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(m)
	var st := style(e, ctx)
	var c2 := spell_col2(ctx)
	# glowing mist that fills the zone (seen when volumetric fog is on)
	var fog := FogVolume.new()
	fog.shape = RenderingServer.FOG_VOLUME_SHAPE_CYLINDER
	fog.size = Vector3(R * 2.0, 2.4, R * 2.0)
	fog.position.y = 0.9
	var fm := FogMaterial.new()
	fm.density = 0.35 if st in ["shadow", "void"] else 0.18
	fm.albedo = SpellFx.STYLES[st].smoke
	fm.emission = color * (0.05 if st in ["shadow", "void"] else 0.35)
	fm.height_falloff = 1.2
	fm.edge_fade = 0.4
	fog.material = fm
	node.add_child(fog)
	add_child(node)
	node.global_position = pos + Vector3(0, 0.12, 0)
	var circle := fx.runes(pos, R, color, c2, float(e.get("duration", 5.0)), true, Vector3.UP, 5.0 + float(randi() % 4), 2.2)
	var zl := lights.request(null, pos + Vector3(0, 1.5, 0), SpellFx.bright(color, c2), 1.4, R * 2.5, st, 0.0, 1.5)
	# custom look: a ground disc painted by the surface formula, and the spell's lingering particles
	var lk := SpellFx.look_of(ctx.spell, e)
	var smat := SpellFx.surface_mat(lk, "disc", true)
	if smat:
		var sd := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(2, 2)
		sd.mesh = pm
		sd.material_override = smat
		sd.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sd.position.y = 0.04
		smat.set_shader_parameter("uv_scale", Vector2.ONE * maxf(1.0, R / 3.0))
		smat.set_shader_parameter("fade", 0.0)
		disc.add_child(sd)
		dmat.albedo_color.a = 0.0
	var zlay: Node3D = null
	if not lk.layers.is_empty():
		zlay = VfxLayers.attach("linger", lk.layers, pos + Vector3(0, 0.1, 0), lk.pal, lk.seed, {duration = float(e.get("duration", 5.0)),
			scale = clampf(R / 3.0, 0.4, 3.0), dir = Vector3.UP})
	zones.append({e = e, ctx = ctx, pos = pos, node = node, disc = disc, dmat = dmat, ring = rg, inner = inner, t = 0.0, tick = 0.0,
		color = color, R = R, style = st, fog = fm, circle = circle, light = zl, smat = smat, layers = zlay,
		dens = SpellFx.LAYERED_DENSITY if zlay != null else 1.0})
	fx.decal(pos, SpellFx.STYLES[st].decal, R * 2.0, float(e.get("duration", 5.0)) + 4.0, color)
	Game.I.audio.zone_sound(st, pos)
	world.hit(pos, st, R, ctx, Vector3.ZERO, "zone")


func _remove_zone(z: Dictionary) -> void:
	z.node.queue_free()
	lights.release(z.light)
	VfxLayers.stop(z.layers)
	if is_instance_valid(z.circle):
		z.circle.queue_free()
	zones.erase(z)


func _update_zone(z: Dictionary, dt: float) -> void:
	var e: Dictionary = z.e
	var dur := float(e.get("duration", 5.0))
	z.t += dt
	if z.t >= dur:
		_remove_zone(z)
		return
	var f := minf(1.0, z.t * 4.0) * minf(1.0, (dur - z.t) * 3.0)
	if z.smat:
		z.smat.set_shader_parameter("fade", f * 0.8)
	else:
		z.dmat.albedo_color.a = 0.22 * f
	var pull := float(e.get("pull", 0.0))
	var lift := float(e.get("lift", 0.0))
	z.inner.rotation.y += dt * (signf(pull) * 2.5 if pull != 0.0 else 0.6)
	z.ring.rotation.y -= dt * 0.4
	z.node.scale = Vector3.ONE * maxf(0.01, f)
	z.fog.density = (0.35 if z.style in ["shadow", "void"] else 0.18) * f
	z.light.energy = 1.4 * f
	var R: float = z.R
	var pos: Vector3 = z.pos
	var vfx: Vfx = Game.I.vfx
	var c2 := spell_col2(z.ctx)
	for i in ceili(R * 0.8 * float(z.dens)):
		var a := randf() * TAU
		var r := sqrt(randf()) * R
		var v := Vector3(0, randf_range(0.8, 2.5) + lift * 0.3, 0)
		if pull != 0.0:
			var k := -1.0 if pull > 0.0 else 1.0
			v.x = cos(a) * k * 2.0 - sin(a) * 2.0
			v.z = sin(a) * k * 2.0 + cos(a) * 2.0
		var at := Vector3(pos.x + cos(a) * r, pos.y + 0.1, pos.z + sin(a) * r)
		match z.style:
			"fire", "chaos":
				if randf() < 0.6:
					vfx.flame(at, v * 0.8, z.color, randf_range(0.6, 1.2), randf_range(0.4, 0.8), 1.0, 0.4)
				elif randf() < 0.3:
					vfx.smoke(at + Vector3(0, 1.0, 0), v * 0.5, SpellFx.STYLES.fire.smoke, 1.0, 2.0, 0.3)
			"ice", "water":
				if randf() < 0.4:
					vfx.smoke(at, Vector3(v.x * 0.3, 0.2, v.z * 0.3), SpellFx.STYLES[z.style].smoke, 1.0, 1.8, 0.18)
				vfx.glow(at, v * 0.4, c2.lerp(Color.WHITE, 0.5), 0.15, 1.2, 0.5)
			"shadow", "void":
				vfx.smoke(at, v * 0.5, SpellFx.STYLES.shadow.smoke, randf_range(0.8, 1.4), randf_range(1.0, 1.6), 0.55)
				if randf() < 0.3:
					vfx.glow(at, v, c2, 0.3, 0.8)
			"lightning":
				vfx.glow(at, v, z.color, 0.3, 0.6)
				if randf() < 0.06:
					fx.bolt(at, at + Vector3(randf_range(-2, 2), randf_range(1, 3), randf_range(-2, 2)), z.color, 0.05, 0.12, false)
			"nature":
				vfx.glow(at, v * 0.5, z.color, 0.3, 1.0)
				if randf() < 0.05:
					vfx.debris("leaf", at + Vector3(0, 2, 0), 1, 1.0, 0.3, 2.5, Vector3.UP, 1.0, z.color.lerp(Color(0.4, 0.7, 0.2), 0.5))
			"earth":
				if randf() < 0.4:
					vfx.smoke(at, v * 0.3, SpellFx.STYLES.earth.smoke, 1.0, 1.5, 0.3)
			_:
				vfx.puff(at, z.color if randf() < 0.6 else c2, randf_range(0.4, 0.9), randf_range(0.5, 1.1), v)
	world.zone_tick(z, dt)
	z.tick -= dt
	var tick: bool = z.tick <= 0.0
	if tick:
		z.tick = 0.25
	var c: Actor = z.ctx.caster if is_instance_valid(z.ctx.caster) else null
	var guard: Array = kinds.blast_guard(pos, R, z.ctx.team, float(e.get("dps", 8.0)) * 0.25 if tick else 0.0)
	for a in actors():
		if not a.alive:
			continue
		var ap: Vector3 = a.global_position
		var dx: float = pos.x - ap.x
		var dz: float = pos.z - ap.z
		var d := sqrt(dx * dx + dz * dz)
		if d > R + a.radius or ap.y - pos.y > 3.0 + lift * 0.4 or ap.y < pos.y - 1.5:
			continue
		if a.team != z.ctx.team and kinds.sheltered(guard, pos + Vector3(0, 0.6, 0), a):
			continue
		if a.team != z.ctx.team:
			if pull != 0.0 and d > 0.3:
				var k := pull * 1.1 * dt / maxf(0.6, d / R + 0.4)
				a.add_velocity(Vector3(dx / d * k, 0, dz / d * k))
			if lift > 0.0:
				var vy := minf(lift * 0.6, a.velocity.y + lift * dt * 3.0)
				a.add_velocity(Vector3(0, vy - a.velocity.y, 0))
			if tick:
				var dps := float(e.get("dps", 8.0))
				if dps > 0.0:
					Actor.hint_element = z.style
					a.take_damage(dps * 0.25, c, z.color)
				if e.get("status") is Dictionary:
					a.apply_status(e.status, c)
		elif tick and float(e.get("heal", 0.0)) > 0.0:
			a.heal(float(e.heal) * 0.25)
	if pull != 0.0:
		for p in projectiles:
			if p.dead or p.team == z.ctx.team:
				continue
			var to: Vector3 = pos + Vector3(0, 1, 0) - p.pos
			if to.length() > R * 1.2:
				continue
			p.vel += to.normalized() * pull * dt * 1.5


# ---------------------------------------------------------------- chain lightning
func chain(e: Dictionary, ctx: Dictionary) -> void:
	var hit_set := []
	if ctx.hit_actor:
		hit_set.append(ctx.hit_actor)
	var pts: Array = [ctx.pos]
	var targets: Array = []
	var rng := float(e.get("range", 10.0))
	var first: Actor = null
	if ctx.root:
		if ctx.target and is_instance_valid(ctx.target) and ctx.target.alive:
			first = ctx.target
		if first == null:
			var best := 0.93
			for a in actors():
				if not a.alive or a.team == ctx.team:
					continue
				var to: Vector3 = a.center() - ctx.pos
				if to.length() > rng * 3.0:
					continue
				var dot := to.normalized().dot(ctx.dir)
				if dot > best and line_of_sight(ctx.pos, a.center()):
					best = dot
					first = a
	else:
		first = nearest_enemy(ctx.team, ctx.pos, rng, hit_set)
	var cur := first
	var jumps := int(e.get("jumps", 3))
	var cst: Actor = ctx.caster if is_instance_valid(ctx.caster) else null
	var reflector: Actor = null    # SPELLS3: a reflecting shield sends the chain back to its caster
	while cur and targets.size() < jumps:
		if cur.shield > 0.0 and cur.shield_reflect and cst and cst.alive and cst != cur:
			reflector = cur
			pts.append(cur.center())
			break
		targets.append(cur)
		hit_set.append(cur)
		pts.append(cur.center())
		cur = nearest_enemy(ctx.team, cur.center(), rng, hit_set)
	if targets.is_empty():
		pts.append(_clamp_along_ray(ctx, rng * 2.0) if ctx.root else ctx.pos + ctx.dir * rng * 0.5)
	# a barrier stops the arc where it crosses (the targets behind it are spared)
	for i in pts.size() - 1:
		var seg: Vector3 = pts[i + 1] - pts[i]
		var l := seg.length()
		if l < 0.01:
			continue
		var cl := kinds.clip_beam(pts[i], seg / l, l, ctx.team)
		if cl < l - 0.05:
			pts = pts.slice(0, i + 1)
			pts.append(pts[i] + seg / l * cl)
			targets = targets.slice(0, i)
			reflector = null
			break
	var color := col(e)
	for i in pts.size() - 1:
		add_arc(pts[i], pts[i + 1], color, spell_col2(ctx))
	Game.I.audio.chain_sound(ctx.pos)
	var c: Actor = ctx.caster if is_instance_valid(ctx.caster) else null
	if reflector:
		_chain_back(e, ctx, reflector, cst, targets.size(), color)
	elif targets.is_empty():
		world.hit(pts[pts.size() - 1], style(e, ctx), 2.0, ctx, ctx.dir, "chain", float(e.get("damage", 15.0)))
	for i in targets.size():
		var a: Actor = targets[i]
		var dmg := float(e.get("damage", 15.0)) * pow(0.85, i)
		if dmg > 0.0:
			Actor.hint_element = style(e, ctx)
			a.take_damage(dmg, c, color)
		if e.get("status") is Dictionary:
			a.apply_status(e.status, c)
		fx.impact(a.center(), Vector3.UP, color, Color.WHITE, style(e, ctx), 0.5, false, SpellFx.look_of(ctx.spell, e))
		run_list(e.get("onHit", []), child(ctx, a.center(), ctx.dir, a))


## SPELLS3: the chain reached a reflecting shield: it jumps back to its caster (the shield pays the damage).
func _chain_back(e: Dictionary, ctx: Dictionary, refl: Actor, cst: Actor, i: int, color: Color) -> void:
	var dmg := float(e.get("damage", 15.0)) * pow(0.85, i)
	var cols: Array = refl.get_meta("shield_cols", [Color("ffe08a"), Color.WHITE])
	var from := refl.center()
	var to := cst.center()
	var h := ray(from, to)
	var clear := h.is_empty() and kinds.clip_beam(from, (to - from).normalized(), from.distance_to(to), refl.team) >= from.distance_to(to) - 0.1
	add_arc(from, to if clear else (from if h.is_empty() else h.position), cols[0], cols[1])
	Game.I.vfx.burst(from, 16, cols[0], Color.WHITE, 5.0, 0.6, 0.3)
	Game.I.audio.play("chime", from)
	if not Game.I.mp.puppet():
		refl.shield = maxf(0.0, refl.shield - dmg)
	reflect_stats.chains = int(reflect_stats.get("chains", 0)) + 1
	if not clear:
		return
	if dmg > 0.0:
		Actor.hint_element = style(e, ctx)
		var dealt := cst.take_damage(dmg, refl, color)
		reflect_stats.chain_returned = float(reflect_stats.get("chain_returned", 0.0)) + dealt
	if e.get("status") is Dictionary:
		cst.apply_status(e.status, refl)
	fx.impact(to, Vector3.UP, cols[0], Color.WHITE, style(e, ctx), 0.5, false, SpellFx.look_of(ctx.spell, e))


func add_arc(a: Vector3, b: Vector3, color: Color, color2: Color) -> void:
	fx.bolt(a, b, color.lerp(color2, 0.25), 0.12, 0.35)
	fx.bolt(a, b, Color.WHITE * 0.8, 0.04, 0.25, false)
	Game.I.vfx.flash(b, color, 10.0, 8.0, 0.25)


func _add_arc_old(a: Vector3, b: Vector3, color: Color, color2: Color) -> void:
	var n := maxi(6, ceili(a.distance_to(b) * 1.5))
	var node := Node3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.06, 0.06, 1.0)
	var mat := glow_mat(color.lerp(Color.WHITE, 0.5), 3.0)
	for i in n:
		var mi := MeshInstance3D.new()
		mi.mesh = bm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi)
	add_child(node)
	arcs.append({node = node, a = a, b = b, n = n, t = 0.0, dur = 0.35, regen = 0.0, color = color, color2 = color2})


func _update_arc(arc: Dictionary, dt: float) -> bool:
	arc.t += dt
	if arc.t >= arc.dur:
		arc.node.queue_free()
		return false
	arc.regen -= dt
	if arc.regen <= 0.0:
		arc.regen = 0.04
		var prev: Vector3 = arc.a
		for i in arc.n:
			var p: Vector3 = arc.a.lerp(arc.b, float(i + 1) / arc.n)
			if i < arc.n - 1:
				p += Vector3(randf_range(-0.35, 0.35), randf_range(-0.35, 0.35), randf_range(-0.35, 0.35))
			var mi: MeshInstance3D = arc.node.get_child(i)
			var mid := (prev + p) * 0.5
			var d := p - prev
			if d.length() > 0.001:
				var up := Vector3.UP if absf(d.normalized().y) < 0.99 else Vector3.RIGHT
				mi.global_transform = Transform3D(Basis.looking_at(d, up).scaled(Vector3(1, 1, d.length())), mid)
			if randf() < 0.3:
				Game.I.vfx.puff(p, arc.color if randf() < 0.5 else arc.color2, 0.45, 0.2)
			prev = p
	var w: float = 1.0 - arc.t / arc.dur
	for mi in arc.node.get_children():
		mi.scale = Vector3(w, w, mi.scale.z)
	return true


# ---------------------------------------------------------------- rain
func rain(e: Dictionary, ctx: Dictionary) -> void:
	var c := place(e, ctx, true)
	var R := float(e.get("radius", 5.0))
	var color := col(e)
	Game.I.vfx.ring(c + Vector3(0, 0.08, 0), color, R, maxf(0.6, float(e.get("duration", 2.0))))
	var st := style(e, ctx)
	Game.I.audio.rain_sound(st, c, float(e.get("duration", 2.0)))
	fx.runes(c, R, color, spell_col2(ctx), float(e.get("duration", 2.0)) + 0.6, true, Vector3.UP, 7.0, 1.6)
	world.hit(c, st, R, ctx, Vector3.ZERO, "rain")
	var cloud: Color = SpellFx.STYLES[st].smoke.lerp(Color(0.15, 0.15, 0.18), 0.6)
	for i in int(8 + R * 2):
		var a0 := randf() * TAU
		var r0 := sqrt(randf()) * R * 1.1
		Game.I.vfx.smoke(Vector3(c.x + cos(a0) * r0, c.y + randf_range(17, 21), c.z + sin(a0) * r0), Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3)),
			cloud, R * 0.45 + 2.0, float(e.get("duration", 2.0)) + 2.5, 0.75, 0.3)
	var drop := {
		type = "projectile", color = e.get("color", "#ffffff"), count = 1, spread = 0, speed = float(e.get("speed", 30.0)),
		size = float(e.get("size", 0.5)), damage = float(e.get("damage", 8.0)), gravity = 0.3, homing = 0, bounces = 0,
		pierce = false, lifetime = 4.0, knockback = 3.0, path = "straight", shape = e.get("shape", "shard"), trail = true, style = e.get("style"),
		status = e.get("status"), onHit = e.get("onHit", []), onExpire = [],
	}
	for k in ["core", "impact", "vfx"]:
		if e.has(k):
			drop[k] = e[k]
	drop["_drop"] = true
	var count := clampi(int(e.get("count", 12)), 1, 40)
	var dur := float(e.get("duration", 2.0))
	var lk := SpellFx.look_of(ctx.spell, e)
	if not lk.layers.is_empty():
		VfxLayers.attach("linger", lk.layers, c + Vector3(0, 0.1, 0), lk.pal, lk.seed, {duration = dur + 0.5, scale = clampf(R / 3.0, 0.4, 3.0),
			dir = Vector3.UP})
	for i in count:
		var t := (0.0 if count == 1 else float(i) / (count - 1)) * dur + randf() * 0.05
		timers.append({t = t, fn = func() -> void:
			var a := randf() * TAU
			var r := sqrt(randf()) * R
			var start := Vector3(c.x + cos(a) * r + randf_range(-2, 2), c.y + randf_range(16, 22), c.z + sin(a) * r + randf_range(-2, 2))
			var target := Vector3(c.x + cos(a) * r, c.y, c.z + sin(a) * r)
			add_projectile(drop, ctx, start, (target - start).normalized(), i, count)})


# ---------------------------------------------------------------- walls
func spawn_wall(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var facing := Vector3(ctx.dir.x, 0, ctx.dir.z)
	if facing.length_squared() < 1e-4:
		facing = Vector3(0, 0, -1)
	facing = facing.normalized()
	var center: Vector3
	var length := float(e.get("length", 8.0))
	if e.get("at", "aim") == "self":
		center = c.global_position
		if e.get("shape", "line") == "line":
			center += facing * 2.6
		center.y = ground_at(center.x, center.z, c.global_position.y + 0.5)
	else:
		center = place(e, ctx, true)
	if e.get("shape", "line") == "ring":
		var R := maxf(2.4, length / 2.0)
		var n := clampi(roundi(TAU * R / 2.2), 6, 16)
		var seg := TAU * R / n + 0.25
		for i in n:
			var a := float(i) / n * TAU
			var p := Vector3(center.x + cos(a) * R, center.y, center.z + sin(a) * R)
			p.y = ground_at(p.x, p.z, center.y + 2.0)
			_add_wall_segment(e, ctx, p, -a + PI / 2.0, seg)
	else:
		_add_wall_segment(e, ctx, center, atan2(facing.x, facing.z), length)
		# world: an earth wall gets rock steps on the caster's side, so it can be climbed
		if style(e, ctx) == "earth" and float(e.get("height", 3.0)) <= 4.5:
			world.hit(center, "earth", length * 0.5, ctx, facing, "wall", float(e.get("duration", 6.0)))
	Game.I.audio.wall_sound(style(e, ctx), center)
	Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.25)
	var lk := SpellFx.look_of(ctx.spell, e)
	if not lk.layers.is_empty():
		VfxLayers.attach("linger", lk.layers, center + Vector3(0, 0.2, 0), lk.pal, lk.seed, {duration = float(e.get("duration", 6.0)),
			scale = clampf(length / 6.0, 0.4, 3.0), dir = Vector3.UP})


func _add_wall_segment(e: Dictionary, ctx: Dictionary, pos: Vector3, yaw: float, length: float) -> void:
	if walls.size() >= LIMITS.walls:
		_destroy_wall(walls[0], true)
	var h := float(e.get("height", 3.0))
	var th := float(e.get("thickness", 0.8))
	var color := col(e)
	var sink := 2.0
	var bm := BoxMesh.new()
	bm.size = Vector3(length, h + sink, th)
	bm.subdivide_width = maxi(1, roundi(length / 1.5))
	bm.subdivide_height = maxi(1, roundi(h / 1.5))
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	var st := style(e, ctx)
	var look := fx.wall_mat(st, color, spell_col2(ctx))
	var mat: ORMMaterial3D = (Mats.get_mat("rock") as ORMMaterial3D).duplicate()
	mat.albedo_color = color.lerp(Color(0.6, 0.58, 0.62), 0.55)
	mat.emission_enabled = true
	mat.emission = color * 0.35
	# an energy or ice wall painted by the spell's surface formula
	var smat: ShaderMaterial = SpellFx.surface_mat(SpellFx.look_of(ctx.spell, e), "wall", true) if look.kind != "rock" else null
	if smat:
		smat.set_shader_parameter("uv_scale", Vector2(length / 2.0, (h + sink) / 2.0))
		look.mat = smat
		look.kind = "energy"
		mi.material_override = smat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif look.mat:
		mi.material_override = look.mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if look.kind == "energy" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if look.kind == "energy":
			(look.mat as ShaderMaterial).set_shader_parameter("scale", Vector2(length / 2.0, (h + sink) / 2.0))
	else:
		mi.material_override = mat
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = bm.size
	cs.shape = sh
	body.add_child(cs)
	var node := Node3D.new()
	node.add_child(mi)
	node.add_child(body)
	add_child(node)
	node.global_position = pos
	node.rotation.y = yaw
	var w := {e = e, ctx = ctx, node = node, body = body, mesh = mi, mat = mat, hp = float(e.get("hp", 80.0)), t = 0.0,
		base = pos.y, dying = 0.0, tick = 0.0, flash = 0.0, color = color, pos = pos, length = length, h = h, sink = sink,
		style = st, kind = look.kind, yaw = yaw}
	body.set_meta("wall", w)
	if look.kind != "rock":
		w.light = lights.request(null, pos + Vector3(0, h * 0.6, 0), SpellFx.bright(color, spell_col2(ctx)), 0.9 if look.kind == "ice" else 1.4,
			length * 0.6 + 3.0, st, 0.0, 1.0)
	_set_wall_height(w, 0.0)
	walls.append(w)
	var along := Vector3(cos(yaw), 0, -sin(yaw))
	for i in int(4 + length):
		var at := pos + along * randf_range(-0.5, 0.5) * length + Vector3(0, 0.3, 0)
		Game.I.vfx.smoke(at, Vector3(randf_range(-1, 1), randf_range(1.0, 2.5), randf_range(-1, 1)), SpellFx.STYLES.earth.smoke if look.kind == "rock" else SpellFx.STYLES[st].smoke, 1.4, 1.6, 0.5)
	if look.kind == "rock":
		Game.I.vfx.debris("rock", pos, int(4 + length), 6.0, 0.5, 1.6, Vector3.UP, 0.8)
	elif look.kind == "ice":
		Game.I.vfx.debris("ice", pos, int(4 + length), 6.0, 0.4, 1.4, Vector3.UP, 0.8)


func _set_wall_height(w: Dictionary, cur: float) -> void:
	# the box is (h + sink) tall; its top sits at base + cur
	var y: float = w.base + cur - (w.h + w.sink) / 2.0
	w.node.global_position.y = y


func damage_wall(w: Dictionary, dmg: float) -> void:
	if w.is_empty() or w.dying > 0.0 or dmg <= 0.0:
		return
	w.hp -= dmg
	if w.kind == "rock":
		w.mat.emission = Color(0.6, 0.6, 0.6)
	w.flash = 0.08
	if w.hp <= 0.0:
		_destroy_wall(w)


func _destroy_wall(w: Dictionary, instant := false) -> void:
	if w.dying > 0.0 and not instant:
		return
	w.dying = 99.0 if instant else 0.001
	w.body.collision_layer = 0
	if w.has("light"):
		lights.release(w.light)
	var mid := Vector3(w.pos.x, w.base + w.h * 0.5, w.pos.z)
	match w.kind:
		"rock":
			Game.I.vfx.debris("rock", mid, int(8 + w.length), 7.0, 0.6, 2.0, Vector3.UP, 1.0)
			Game.I.vfx.burst(mid, 16, Color("9a8a78"), w.color, 4.0, 1.4, 1.0, Vector3.ZERO, 1.0, {additive = false, spread = 1.5})
		"ice":
			Game.I.vfx.debris("ice", mid, int(10 + w.length), 7.0, 0.5, 1.8, Vector3.UP, 1.0)
		_:
			Game.I.vfx.burst(mid, 30, w.color, Color.WHITE, 6.0, 0.6, 0.6, Vector3.ZERO, 1.0, {spread = 1.5})
	if instant:
		w.node.queue_free()
		walls.erase(w)


func _update_wall(w: Dictionary, dt: float) -> bool:
	var e: Dictionary = w.e
	if w.dying > 0.0:
		w.dying += dt
		w.node.global_position.y -= dt * w.h * 2.5
		if w.dying > 0.5:
			w.node.queue_free()
			return false
		return true
	w.t += dt
	if randf() < 0.5:
		fx.wall_tick(Vector3(w.pos.x, w.base, w.pos.z), w.yaw, w.length, w.h, w.color, w.style)
	var rise := minf(1.0, w.t / 0.3)
	_set_wall_height(w, w.h * (1.0 - (1.0 - rise) * (1.0 - rise)))
	if w.flash > 0.0:
		w.flash -= dt
		if w.flash <= 0.0 and w.kind == "rock":
			w.mat.emission = w.color * 0.35
	if w.t >= float(e.get("duration", 6.0)):
		_destroy_wall(w)
		return true
	var dps := float(e.get("dps", 0.0))
	if dps > 0.0 or e.get("status") is Dictionary:
		w.tick -= dt
		if w.tick <= 0.0:
			w.tick = 0.3
			var c: Actor = w.ctx.caster if is_instance_valid(w.ctx.caster) else null
			var inv: Transform3D = w.node.global_transform.affine_inverse()
			for a in actors():
				if not a.alive or a.team == w.ctx.team:
					continue
				var lp: Vector3 = inv * a.global_position
				var th: float = float(e.get("thickness", 0.8))
				if absf(lp.x) < w.length / 2.0 + a.radius + 0.35 and absf(lp.z) < th / 2.0 + a.radius + 0.35 and a.global_position.y < w.base + w.h + 0.2:
					if dps > 0.0:
						a.take_damage(dps * 0.3, c, w.color)
					if e.get("status") is Dictionary:
						a.apply_status(e.status, c)
	return true


# ---------------------------------------------------------------- summons
func summon(e: Dictionary, ctx: Dictionary) -> void:
	if e.get("kind", "") == "creature":
		kinds.summon_creatures(e, ctx)
		return
	var c: Actor = ctx.caster
	var kind: String = e.get("kind", "turret")
	var count := clampi(int(e.get("count", 1)), 1, 8)
	var size := float(e.get("size", 0.4))
	var color := col(e)
	for i in count:
		if summons.size() >= LIMITS.summons:
			break
		var node := Node3D.new()
		var lk := SpellFx.look_of(ctx.spell, e)
		var smat := SpellFx.surface_mat(lk, "sphere")
		var core: Node3D
		var is_form := false
		if not lk.form.is_empty():
			# custom look: the spell's composed body (vfx.form) instead of the plain star or orb
			var fnode := SpellShapes.build(lk.form, lk.pal, smat, lk.seed + i)
			if fnode:
				var body := fx.build_form(fnode, style(e, ctx), color, spell_col2(ctx), maxf(0.9, size * 2.4) if kind == "turret" else maxf(0.6, size * 1.8), lk)
				core = body.node
				is_form = true
		if core == null:
			var mi := MeshInstance3D.new()
			mi.mesh = _shapes.star if kind == "turret" else _shapes.orb
			mi.material_override = smat if smat else fx.core_mat(style(e, ctx), color, spell_col2(ctx), 3.0)
			mi.scale = Vector3.ONE * (maxf(0.6, size * 1.6) if kind == "turret" else size)
			core = mi
		node.add_child(core)
		var rg: MeshInstance3D = null
		if kind == "turret":
			rg = MeshInstance3D.new()
			rg.mesh = _shapes.ring
			rg.material_override = glow_mat(spell_col2(ctx), 2.0)
			rg.scale = Vector3.ONE * 2.4
			node.add_child(rg)
			lights.request(node, Vector3.ZERO, SpellFx.bright(color, spell_col2(ctx)), 1.4, 7.0, style(e, ctx), 0.0, 1.2)
		add_child(node)
		var s := {e = e, ctx = ctx, node = node, core = core, ring = rg, t = 0.0, fire_t = randf_range(0.2, 0.6),
			angle = float(i) / count * TAU, hit_cd = {}, pos = Vector3.ZERO, color = color, kind = kind, size = size, form = is_form}
		if kind == "turret":
			var p := place(e, ctx, true)
			if e.get("at", "aim") == "self" or count > 1:
				var a := float(i) / count * TAU + c.yaw
				p = (c.global_position if e.get("at", "aim") == "self" else p) + Vector3(cos(a) * 1.8, 0, sin(a) * 1.8)
			s.pos = Vector3(p.x, p.y + 2.4, p.z)
			node.global_position = s.pos
			var gp := Vector3(s.pos.x, ground_at(s.pos.x, s.pos.z, s.pos.y), s.pos.z)
			fx.pillar(gp, color, 0.5, 6.0, 0.8)
			s.circle = fx.runes(gp, 1.2, color, spell_col2(ctx), float(e.get("duration", 8.0)), true, Vector3.UP, 3.0, 2.0)
		else:
			node.global_position = c.center()
			s.trail_r = fx.trail_new(color, size * 0.4, 0.25)
			lights.request(node, Vector3.ZERO, SpellFx.bright(color, spell_col2(ctx)), 0.6 + size, 3.0 + size * 4.0, style(e, ctx), 0.0, 0.6)
		summons.append(s)
		Game.I.vfx.burst(s.pos if kind == "turret" else c.center(), 25, color, spell_col2(ctx), 4.0, 0.6, 0.5)
	Game.I.audio.summon_sound(c.center())


func _update_summon(s: Dictionary, dt: float) -> bool:
	var e: Dictionary = s.e
	var c: Actor = s.ctx.caster if is_instance_valid(s.ctx.caster) else null
	s.t += dt
	if s.t >= float(e.get("duration", 8.0)) or (s.kind == "orbiter" and (c == null or not c.alive)):
		Game.I.vfx.burst(s.node.global_position, 15, s.color, Color.WHITE, 3.0, 0.5, 0.4)
		s.node.queue_free()
		if s.has("trail_r"):
			fx.trail_end(s.trail_r)
		if s.has("circle") and is_instance_valid(s.circle):
			s.circle.queue_free()
		return false
	var pulse := 1.0 + sin(s.t * 6.0) * 0.1
	if s.form:
		if s.kind == "turret":
			s.core.rotation.y += dt * 1.2
	else:
		s.core.rotation.y += dt * 2.0
		s.core.rotation.x += dt * 1.3
	if s.kind == "turret":
		s.ring.rotation = Vector3(s.t * 1.7, s.t * 1.1, 0)
		s.node.global_position = s.pos + Vector3(0, sin(s.t * 2.0) * 0.2, 0)
		s.node.scale = Vector3.ONE * pulse * minf(1.0, s.t * 3.0)
		s.fire_t -= dt
		if s.fire_t <= 0.0:
			s.fire_t = float(e.get("interval", 1.0))
			var from: Vector3 = s.node.global_position
			var target := nearest_enemy(s.ctx.team, from, 40.0, [], func(a: Actor) -> bool: return line_of_sight(from, a.center()))
			if target:
				var aim_at := target.center() + target.velocity * 0.25
				var dir := (aim_at - from).normalized()
				var cctx := child(s.ctx, from, dir)
				cctx.point = aim_at
				cctx.target = target
				var fire: Array = e.get("fire", [])
				if fire.is_empty():
					fire = [{type = "projectile", color = e.get("color", "#ffffff"), count = 1, speed = 35.0, size = 0.3,
						damage = float(e.get("damage", 6.0)) if float(e.get("damage", 0.0)) > 0.0 else 6.0, knockback = 2.0,
						shape = "orb", trail = true, status = e.get("status"), onHit = [], onExpire = []}]
				run_list(fire, cctx)
				Game.I.vfx.burst(from, 8, s.color, Color.WHITE, 3.0, 0.4, 0.2, dir, 0.4)
	else:
		s.angle += dt * 3.2
		var R: float = 1.7 + s.size
		var ctr := c.center()
		var p := Vector3(ctr.x + cos(s.angle) * R, ctr.y + sin(s.angle * 2.0) * 0.3, ctr.z + sin(s.angle) * R)
		s.node.global_position = p
		if s.form:
			# a composed body faces where it flies (forms point along -Z)
			s.node.look_at(p + Vector3(-sin(s.angle), 0, cos(s.angle)), Vector3.UP)
		if s.has("trail_r"):
			fx.trail_push(s.trail_r, p)
		if randf() < 0.4:
			Game.I.vfx.puff(p, s.color, s.size * 1.2, 0.25)
		for k in s.hit_cd.keys():
			s.hit_cd[k] -= dt
			if s.hit_cd[k] <= 0.0:
				s.hit_cd.erase(k)
		for a in actors():
			if not a.alive or a.team == s.ctx.team or s.hit_cd.has(a):
				continue
			if dist_to_actor(p, a) < a.radius + s.size + 0.2:
				var dmg := float(e.get("damage", 8.0))
				if dmg > 0.0:
					a.take_damage(dmg, c, s.color)
				if e.get("status") is Dictionary:
					a.apply_status(e.status, c)
				a.knockback((a.center() - ctr).normalized(), 4.0)
				s.hit_cd[a] = 0.6
				Game.I.audio.play("hit", p)
		for pr in projectiles:
			if not pr.dead and pr.team != s.ctx.team and pr.pos.distance_to(p) < s.size + 0.4 + pr.size * 0.5:
				Game.I.vfx.burst(pr.pos, 10, s.color, Color.WHITE, 4.0, 0.5, 0.25)
				_kill_projectile(pr)
	return true


# ---------------------------------------------------------------- self effects
func heal(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var amount := float(e.get("amount", 20.0))
	var dur := float(e.get("duration", 0.0))
	if dur > 0.0:
		c.hot_left += amount
		c.hot_rate = amount / dur
	else:
		c.heal(amount)
	var color := col(e, "color", Color("6dff8a"))
	fx.heal_fx(c, color)
	Game.I.vfx.ring(c.global_position + Vector3(0, 0.1, 0), color, 2.2, 0.6)
	Game.I.audio.sfx("heal", c.center())


func shield(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	var reflect: bool = e.get("reflect", false)
	c.set_shield(float(e.get("amount", 30.0)), float(e.get("duration", 5.0)), reflect, col(e))
	c.set_meta("shield_cols", [col(e), spell_col2(ctx)])   # SPELLS3: a reflected beam or chain comes back in these colors
	var lk := SpellFx.look_of(ctx.spell, e)
	var smat := SpellFx.surface_mat(lk, "sphere", true)
	var bubble = c.get("_shield_fx")
	if smat and bubble is MeshInstance3D:
		smat.set_shader_parameter("energy", 0.7)
		(bubble as MeshInstance3D).material_override = smat
	if not lk.layers.is_empty():
		VfxLayers.attach("linger", lk.layers, c, lk.pal, lk.seed, {duration = float(e.get("duration", 5.0)), dir = Vector3.UP})
	Game.I.vfx.shell(c.center(), Color("ffe08a") if reflect else col(e), 1.8, 0.5, 0.5)
	Game.I.vfx.shockwave(c.center(), col(e), 2.5, 0.35, 0.04)
	Game.I.audio.shield_sound(c.center(), reflect)


func blink(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	if c.ctf_carry and Game.I.ctf and Game.I.ctf.no_blink(c):
		return   # CTF hook: a flag carrier cannot blink
	var start := c.center()
	var fwd := c.forward()
	fwd.y = 0.0
	if fwd.length_squared() < 1e-4:
		fwd = Vector3(0, 0, -1)
	fwd = fwd.normalized()
	var dist := float(e.get("distance", 10.0))
	match e.get("direction", "forward"):
		"back":
			_move_blink(c, -fwd, dist)
		"up":
			c.velocity.y = 10.0 + dist * 0.6
		"random":
			var a := randf() * TAU
			_move_blink(c, Vector3(cos(a), 0, sin(a)), dist)
		"aim":
			var t: Vector3 = ctx.point
			var h := Vector3(t.x - c.global_position.x, 0, t.z - c.global_position.z)
			_move_blink(c, h.normalized(), minf(dist, h.length()))
		_:
			_move_blink(c, fwd, dist)
	var end := c.center()
	var color := col(e)
	fx.blink_fx(start, end, color, spell_col2(ctx))
	Game.I.audio.blink_sound(start, end)
	if c == Game.I.player:
		Game.I.player.fov_kick = 14.0


## Step along the direction; stop before anything solid.
func _move_blink(c: Actor, dir: Vector3, dist: float) -> void:
	if dir.length_squared() < 1e-4:
		return
	var from := c.global_position
	var last := from
	var space := get_world_3d().direct_space_state
	var shape := CapsuleShape3D.new()
	shape.radius = c.radius
	shape.height = c.height
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = WORLD_MASK
	var t := 0.5
	while t <= dist:
		var p := from + dir * t
		if absf(p.x) > TD.PLAY_HALF - 1.0 or absf(p.z) > TD.PLAY_HALF - 1.0:
			break
		var gy := ground_at(p.x, p.z, p.y + 1.5)
		if gy > p.y + 1.2:
			t += 0.5
			continue
		p.y = maxf(p.y, gy)
		q.transform = Transform3D(Basis(), p + Vector3(0, c.height * 0.5 + 0.05, 0))
		if space.intersect_shape(q, 1).is_empty():
			last = p
		t += 0.5
	c.global_position = last
	c.velocity.x *= 0.2
	c.velocity.z *= 0.2


func buff(e: Dictionary, ctx: Dictionary) -> void:
	var c: Actor = ctx.caster
	c.add_buff(e.get("stat", "speed"), float(e.get("amount", 0.5)), float(e.get("duration", 6.0)))
	var color := col(e)
	var p := c.global_position
	for i in 40:
		var a := float(i) / 40.0 * TAU * 2.0
		Game.I.vfx.glow(Vector3(p.x + cos(a) * 0.8, p.y + i * 0.05, p.z + sin(a) * 0.8), Vector3(-sin(a), 1.2, cos(a)) * 1.5, color, 0.35, 0.8, 1.0)
	fx.runes(p, 1.3, color, spell_col2(ctx), 0.9, true, Vector3.UP, 4.0, 2.5)
	Game.I.audio.sfx("charge", c.center(), 0.7)


# ---------------------------------------------------------------- light spells
## A light the caster makes: an orb or wisp that hangs or follows, a flare shot up into the sky,
## a halo around the caster or a cone of light from the hand. It lights the world for real and can
## blind enemies who look into it (blind > 0).
func light(e: Dictionary, ctx: Dictionary) -> void:
	if glows.size() >= LIMITS.glows:
		_end_glow(glows[0])
		glows.remove_at(0)
	var c: Actor = ctx.caster if is_instance_valid(ctx.caster) else null
	var kind: String = e.get("kind", "orb")
	var at: String = e.get("at", "aim")
	var color := col(e)
	var c2 := spell_col2(ctx)
	var st := style(e, ctx)
	var R := clampf(float(e.get("radius", 10.0)), 2.0, 40.0)
	var energy := clampf(float(e.get("energy", 2.0)), 0.2, 8.0)
	var dur := clampf(float(e.get("duration", 20.0)), 1.0, 120.0)
	var lk := SpellFx.look_of(ctx.spell, e)
	var pos: Vector3 = ctx.pos
	var start: Vector3 = ctx.pos
	if c and (at != "aim" or kind in ["halo", "spot"]):
		pos = c.center() + Vector3(0, c.height * 0.6, 0)
	elif ctx.root:
		pos = place(e, ctx, true) + Vector3(0, 2.6, 0)
	else:
		var gy := ground_at(pos.x, pos.z, pos.y + 0.5)
		pos.y = maxf(pos.y, gy + 0.6)
	if kind == "flare":
		start = c.hand_pos() if c and ctx.root else pos
		pos += Vector3(0, 11.0 if at == "aim" else 13.0, 0)
	else:
		start = pos
	var node := Node3D.new()
	add_child(node)
	node.global_position = start
	var cb := SpellFx.bright(color, c2)
	var acc: Color = lk.accent
	var glow: float = lk.glow
	var halo: MeshInstance3D = null
	var cone: MeshInstance3D = null
	match kind:
		"spot":
			cone = MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.02
			cm.bottom_radius = 1.0
			cm.height = 1.0
			cm.radial_segments = 24
			cm.cap_top = false
			cm.cap_bottom = false
			cone.mesh = cm
			var m := ShaderMaterial.new()
			m.shader = _cone_shader
			m.set_shader_parameter("noise_tex", Vfx.noise())
			m.set_shader_parameter("color", cb)
			m.set_shader_parameter("energy", 0.16 + energy * 0.04)
			cone.material_override = m
			cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(cone)
			halo = fx.halo_node(cb, acc, 0.18 * glow, glow, 1.0, 0, 0.004)
		"halo":
			halo = fx.halo_node(cb, acc, 0.3 * glow, glow * 0.6, 0.6, 0, 0.0)
		"wisp":
			halo = fx.halo_node(cb, acc, (0.25 + energy * 0.03) * glow, glow, 0.9, 0, 0.006)
		"flare":
			halo = fx.halo_node(cb, acc, (0.5 + energy * 0.08) * glow, glow * 1.2, 1.0, 0, 0.008)
		_:
			halo = fx.halo_node(cb, acc, (0.45 + energy * 0.06) * glow, glow, 0.9, 0, 0.006)
			var core := MeshInstance3D.new()
			core.mesh = _shapes.orb
			var lsm := SpellFx.surface_mat(lk, "sphere")
			core.material_override = lsm if lsm else fx.core_mat(st, cb, acc, 3.0, 4)
			core.scale = Vector3.ONE * (0.18 + energy * 0.02)
			core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(core)
	if halo:
		node.add_child(halo)
	if not lk.form.is_empty() and kind in ["orb", "wisp"]:
		# custom look: the spell's composed body (a lantern, a crystal ...) inside the glow
		var fnode := SpellShapes.build(lk.form, lk.pal, SpellFx.surface_mat(lk, "sphere"), lk.seed)
		if fnode:
			for ch in node.get_children():
				if ch != halo:
					ch.queue_free()
			fnode.scale = Vector3.ONE * (0.32 + energy * 0.03) * (0.8 if kind == "wisp" else 1.0)
			node.add_child(fnode)
	var ring: MeshInstance3D = null
	if kind == "halo" and c:
		ring = fx.halo_node(cb, acc, 1.2, glow, 1.0, 2, 0.0)
		ring.set_instance_shader_parameter("billboard", 0.0)
		ring.set_instance_shader_parameter("ring", 0.8)
		add_child(ring)
	var want_shadow: bool = e.get("shadows", false) and glows.filter(func(g: Dictionary) -> bool: return g.shadow).size() < 2
	var req := lights.request(null, start, cb, energy, R, st, 0.0, 1.5 + energy * 0.2, want_shadow, kind == "spot")
	req.flicker = clampf(float(e.get("flicker", 0.2)), 0.0, 1.0)
	req.pulse = clampf(float(e.get("pulse", 0.0)), 0.0, 2.0)
	req.angle = 24.0
	var trail := {}
	if kind in ["wisp", "flare"]:
		trail = fx.trail_new(cb, 0.08 if kind == "wisp" else 0.14, 0.45 if kind == "wisp" else 0.7, 0.6)
	glows.append({e = e, ctx = ctx, node = node, halo = halo, cone = cone, ring = ring, kind = kind, at = at, t = 0.0, dur = dur,
		R = R, energy = energy, color = cb, acc = acc, style = st, req = req, pos = pos, start = start, tick = 0.0, trail = trail,
		blind = clampf(float(e.get("blind", 0.0)), 0.0, 1.0), shadow = want_shadow, phase = randf() * TAU})
	fx.flare(start, cb, acc, 0.6 + energy * 0.1, 0.3, 1)
	if not lk.layers.is_empty():
		VfxLayers.attach("linger", lk.layers, node, lk.pal, lk.seed, {duration = dur, scale = 0.6, dir = Vector3.UP})
	if not _custom_sound(ctx.spell, "impact", start, 0.7):
		Game.I.audio.sfx("charge", start, 0.4, 1.4)


func _end_glow(g: Dictionary) -> void:
	if is_instance_valid(g.node):
		Game.I.vfx.burst(g.node.global_position, 12, g.color, g.acc, 2.5, 0.4, 0.4)
		g.node.queue_free()
	for k in ["cone", "ring"]:
		if g[k] != null and is_instance_valid(g[k]):
			g[k].queue_free()
	lights.release(g.req)
	fx.trail_end(g.trail)


func _update_glow(g: Dictionary, dt: float) -> bool:
	g.t += dt
	var c: Actor = g.ctx.caster if is_instance_valid(g.ctx.caster) else null
	if g.t >= g.dur or ((g.at == "follow" or g.kind in ["halo", "spot"]) and (c == null or not c.alive)):
		_end_glow(g)
		return false
	var f := minf(1.0, g.t / 0.3) * minf(1.0, (g.dur - g.t) / 0.8)
	var t: float = g.t
	var p: Vector3 = g.node.global_position
	var dir := Vector3.FORWARD
	match g.kind:
		"flare":
			# shot up, then it hangs and slowly sinks
			var k := minf(1.0, t / 0.9)
			var hang: Vector3 = g.pos - Vector3(0, maxf(0.0, t - 0.9) * 0.25, 0)
			p = g.start.lerp(hang, 1.0 - pow(1.0 - k, 3.0)) + Vector3(sin(t * 1.3 + g.phase), 0, cos(t * 1.1)) * 0.15 * k
		"halo", "spot":
			if c:
				p = c.center() + Vector3(0, c.height * 0.25, 0) if g.kind == "halo" else c.hand_pos()
				dir = c.forward()
		_:
			if g.at == "follow" and c:
				var fwd := c.forward()
				fwd.y = 0.0
				fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
				var right := fwd.cross(Vector3.UP)
				var want := c.global_position + Vector3(0, c.height + 0.15, 0) + right * 0.7 + fwd * 0.5
				p = p.lerp(want, 1.0 - exp(-dt * 4.0))
				p.y += sin(t * 2.1 + g.phase) * 0.004
			else:
				p = g.pos + Vector3(0, sin(t * 1.6 + g.phase) * 0.15, 0)
			if g.kind == "wisp":
				p += Vector3(sin(t * 3.1 + g.phase), sin(t * 4.3) * 0.5, cos(t * 2.7 + g.phase)) * 0.03
	g.node.global_position = p
	g.req.pos = p
	g.req.energy = g.energy * f
	var vfx: Vfx = Game.I.vfx
	if not g.trail.is_empty():
		fx.trail_push(g.trail, p)
	if g.halo and is_instance_valid(g.halo):
		g.halo.set_instance_shader_parameter("energy", f * (0.9 + 0.1 * sin(t * 9.0)))
	match g.kind:
		"spot":
			g.req.dir = dir
			var L: float = g.R
			var rad := L * tan(deg_to_rad(g.req.angle)) * 0.9
			var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
			# the cone mesh's narrow top sits at the hand, its wide end along the aim
			var b := Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, PI / 2.0) * Basis.from_scale(Vector3(rad, L, rad))
			g.cone.global_transform = Transform3D(b, p + dir * L * 0.5)
			g.cone.material_override.set_shader_parameter("alpha", f)
			if randf() < 0.5:
				var d := randf_range(0.2, 1.0)
				var q := p + dir * L * d + Vfx.rand_dir() * rad * d * 0.6
				vfx.glow(q, Vfx.rand_dir() * 0.1, g.color * 0.6, 0.04, randf_range(0.8, 1.5), 0.5)
		"halo":
			if g.ring and is_instance_valid(g.ring):
				g.ring.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0).rotated(Vector3.UP, t * 0.8).scaled(Vector3.ONE * 1.1),
					c.global_position + Vector3(0, 0.1, 0) if c else p)
				g.ring.set_instance_shader_parameter("energy", f * 0.8)
			if randf() < 0.6:
				var a := randf() * TAU
				var base := (c.global_position if c else p) + Vector3(cos(a) * 1.0, 0.1, sin(a) * 1.0)
				vfx.glow(base, Vector3(0, randf_range(0.8, 1.6), 0), g.color, 0.1, randf_range(0.8, 1.3), 0.5)
		"flare":
			if randf() < 0.7:
				vfx.streak(p, Vector3(randf_range(-1, 1), -randf_range(1.0, 3.0), randf_range(-1, 1)), g.acc, 0.05, randf_range(0.4, 0.8), 6.0)
			if t < 0.9 and randf() < 0.6:
				vfx.smoke(p, Vector3(0, -0.5, 0), Color(0.75, 0.72, 0.7), 0.5, 1.4, 0.3)
		_:
			if randf() < 0.45:
				vfx.glow(p + Vfx.rand_dir() * 0.3, Vfx.rand_dir() * 0.3 + Vector3(0, 0.2, 0), g.acc if randf() < 0.4 else g.color, 0.06, randf_range(0.6, 1.1), 0.8)
	# enemies who look into the light are dazzled
	if g.blind > 0.0:
		g.tick -= dt
		if g.tick <= 0.0:
			g.tick = 0.3
			for a in actors():
				if not a.alive or a.team == g.ctx.team:
					continue
				var to: Vector3 = p - a.eye()
				if to.length() > g.R:
					continue
				var looks: bool = a.forward().dot(to.normalized()) > 0.45
				if g.kind == "spot":
					looks = looks and (a.center() - p).normalized().dot(dir) > cos(deg_to_rad(g.req.angle))
				if looks and line_of_sight(p, a.eye()):
					a.apply_status({type = "blind", duration = 1.2, strength = g.blind}, c)
	return true


# ---------------------------------------------------------------- tick
func _physics_process(dt: float) -> void:
	if Game.I == null or Game.I.paused:
		return
	if not charging.is_empty():
		_tick_charge(dt)
	var i := timers.size() - 1
	while i >= 0:
		var t: Dictionary = timers[i]
		t.t -= dt
		if t.t <= 0.0:
			timers.remove_at(i)
			t.fn.call()
		i -= 1
	var n := projectiles.size()
	for k in n:
		var p: Dictionary = projectiles[k]
		if not p.dead:
			_update_projectile(p, dt)
	projectiles = projectiles.filter(func(p: Dictionary) -> bool: return not p.dead)
	beams = beams.filter(func(b: Dictionary) -> bool: return _update_beam(b, dt))
	for z in zones.duplicate():
		_update_zone(z, dt)
	walls = walls.filter(func(w: Dictionary) -> bool: return _update_wall(w, dt))
	summons = summons.filter(func(s: Dictionary) -> bool: return _update_summon(s, dt))
	arcs = arcs.filter(func(a: Dictionary) -> bool: return _update_arc(a, dt))
	glows = glows.filter(func(g: Dictionary) -> bool: return _update_glow(g, dt))
	kinds.tick(dt)
	grab.tick(dt)
	for a in actors():
		if a.channeling > 0.0:
			a.channeling -= dt
