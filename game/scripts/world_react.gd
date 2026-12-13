extends Node3D
## Spells change the world. Every forged spell has an element and shapes (projectile, explosion, zone,
## beam, chain, rain, wall); Spells calls hit() where one of them lands, and Actor.take_damage calls
## on_damage() for every blow. The rules (README, "Elements and the world"):
##   fire       sets grass, bushes and trees alight (world_fire.gd); melts ice discs; dries the wet
##   water      soaks actors (wet) and puts fires out; rain of any element but fire does too
##   ice        freezes water into walkable ice (world_terrain.gd); puts fires out; freezes the wet
##   lightning  in water it shocks everyone in the water; on a wet target it jumps to the wet around it
##   earth      raises rock columns you can climb (and steps by earth walls); shatters the frozen
##   wind       fans fires downwind, blows fog zones away, turns missiles aside
## Combos between states, each with a short text pop: wet + lightning = "Conducted!" (+50% and it
## jumps), wet + ice = "Frozen!", wet + fire = "Steam!" (half damage, dried), frozen + earth or a
## physical blow = "Shatter!" (+50% +8), burning + water or ice = "Doused!", burning + wind = "Fanned!"
## (the flames jump to those near), poisoned + fire = "Ignite!" (a small burst).
##
## Network: the host decides every world change and every combo; emit() queues an event that goes to
## the others once per frame (MP.world_events), and pack() is the whole state for a late joiner.
## Deterministic spell-local effects (wind turning missiles, blowing a fog zone away) run everywhere,
## because every computer plays every spell.

const Fire := preload("res://scripts/world_fire.gd")
const Land := preload("res://scripts/world_terrain.gd")
const WET_TIME := 8.0
const ROCK_CD := 0.9          # s between two rocks raised by one caster
const MAX_POPS := 10
const POP_COLORS := {
	"Conducted!": Color(0.6, 0.75, 1.0), "Frozen!": Color(0.7, 0.92, 1.0), "Steam!": Color(0.9, 0.92, 0.95),
	"Shatter!": Color(0.75, 0.95, 1.0), "Doused!": Color(0.6, 0.85, 1.0), "Fanned!": Color(1.0, 0.62, 0.25),
	"Ignite!": Color(1.0, 0.5, 0.2), "Frozen in!": Color(0.7, 0.9, 1.0), "Dispersed!": Color(0.85, 1.0, 0.95),
}

var sp                        # Spells
var fire                      # world_fire.gd
var land                      # world_terrain.gd
var wet := {}                 # actor instance id -> {a, t, sheen}
var wind_vec := Vector3.ZERO  # the last wind (decays): fires spread and smoke drifts downwind
var blockers: Array = []      # rock blocks for Nav (same keys as Spells.walls: pos, yaw, length, dying)
var stats := {}               # counters for tests
var _out: Array = []
var _pops: Array = []
var _next_id := 1
var _conducting := false
var _rock_cd := {}
var _pop_t := {}


func _ready() -> void:
	fire = Fire.new()
	fire.name = "Fire"
	fire.react = self
	add_child(fire)
	land = Land.new()
	land.name = "Land"
	land.react = self
	add_child(land)


## Foliage arrives after the spells are made (Game.setup).
func _foliage() -> Foliage:
	if fire.foliage == null and Game.I and Game.I.foliage:
		fire.foliage = Game.I.foliage
	return fire.foliage


func new_id() -> int:
	_next_id += 1
	return _next_id


func host() -> bool:
	return not Game.I.mp.puppet()


# ---------------------------------------------------------------- where spells land
## A spell part of `style` landed at pos with reach R. kind: impact, blast, zone, beam, chain, rain, wall.
## dir: its travel (wind), dmg: its damage (lightning in water).
func hit(pos: Vector3, style: String, R: float, ctx: Dictionary, dir := Vector3.ZERO, kind := "impact", dmg := 0.0) -> void:
	if Game.I == null or not pos.is_finite():
		return
	_foliage()
	if style == "wind":
		_wind_local(pos, R, dir, ctx)
	if not host():
		return
	var rainy: bool = kind == "rain" and style != "fire"
	var in_water := _water_hit(pos, R)
	match style:
		"fire":
			if not in_water:
				fire.ignite_area(pos, R * (1.0 if kind != "impact" else 0.8))
			if land.melt(pos, R) == 0 and in_water and kind != "zone":
				fire_steam(Vector3(pos.x, TD.WATER_Y + 0.2, pos.z), minf(R, 3.0))
		"ice":
			_douse(pos, R + 0.5)
			if in_water:
				var d: Dictionary = land.freeze(Vector3(pos.x, TD.WATER_Y, pos.z), _ice_r(R, kind))
				if not d.is_empty():
					emit(["ice", d.id, d.pos, d.r, d.life])
		"water":
			_douse(pos, R + 1.0)
			_soak(pos, R + 0.5, ctx)
		"lightning":
			if in_water:
				conduct(Vector3(pos.x, TD.WATER_Y, pos.z), ctx, maxf(10.0, dmg * 0.8), null)
		"earth":
			if kind in ["blast", "zone", "wall"] or (kind == "impact" and R >= 1.7):
				_rock(pos, R, ctx, kind, dmg)
		"wind":
			_wind_host(pos, R, dir, ctx)
	if rainy and style != "water" and style != "ice":
		_douse(pos, R + 1.0)
		_soak(pos, R, ctx)


## A zone of `style` every second while it lasts (z: Spells zone record).
func zone_tick(z: Dictionary, dt: float) -> void:
	z["_wt"] = float(z.get("_wt", 0.6)) - dt
	if z["_wt"] > 0.0:
		return
	z["_wt"] = 1.0
	var R: float = z.R
	var pos: Vector3 = z.pos
	if z.style == "wind":
		var a := randf() * TAU
		_wind_local(pos, R, Vector3(cos(a), 0, sin(a)), z.ctx)
	if not host():
		return
	match z.style:
		"fire":
			var a := randf() * TAU
			var r := sqrt(randf()) * R * 0.8
			fire.ignite_area(pos + Vector3(cos(a) * r, 0, sin(a) * r), 1.8)
			land.melt(pos, R)
		"water":
			_douse(pos, R)
			_soak(pos, R, z.ctx)
		"ice":
			_douse(pos, R)
			if _water_hit(pos, 2.0) and land.ice_at(pos).is_empty():
				var d: Dictionary = land.freeze(Vector3(pos.x, TD.WATER_Y, pos.z), _ice_r(R, "zone"))
				if not d.is_empty():
					emit(["ice", d.id, d.pos, d.r, d.life])
		"lightning":
			if _water_hit(pos, 2.0):
				conduct(Vector3(pos.x, TD.WATER_Y, pos.z), z.ctx, maxf(6.0, float(z.e.get("dps", 8.0)) * 0.6), null)
		"wind":
			_wind_host(pos, R, Vector3.ZERO, z.ctx)


func _ice_r(R: float, kind: String) -> float:
	match kind:
		"impact", "beam":
			return clampf(2.2 + R * 0.6, 2.4, 4.0)
		"zone", "rain":
			return clampf(R, 3.0, 7.0)
	return clampf(R * 1.1, 2.6, 7.0)


## Does a hit at p (reach R) land in open water (the river or the lake)?
func _water_hit(p: Vector3, R: float) -> bool:
	if not Land.water_under(p) or not land.ice_at(p).is_empty():
		return false
	return p.y < TD.WATER_Y + maxf(1.2, R * 0.5) and p.y > TD.height_at(p.x, p.z) - 1.0


## Where the segment a -> b goes down through the open water surface (Spells: projectiles splash on
## the water instead of flying on to the river bed). {} when it does not.
func water_ray(a: Vector3, b: Vector3) -> Dictionary:
	if a.y < TD.WATER_Y or b.y >= TD.WATER_Y or a.y > 60.0:
		return {}
	var k := (a.y - TD.WATER_Y) / (a.y - b.y)
	var p := a.lerp(b, k)
	if not Land.water_under(p) or not land.ice_at(p).is_empty():
		return {}
	return {position = p, normal = Vector3.UP, collider = null}


func _douse(p: Vector3, R: float) -> void:
	var n: int = fire.douse(p, R)
	if n > 0:
		pop(p + Vector3(0, 1.5, 0), "Doused!")
	# burning actors in reach are doused too
	for a in Game.I.actors:
		if a.alive and a.has_status("burn") and a.center().distance_to(p) < R + 1.0:
			a.statuses.erase("burn")
			a.call("_on_status_end", "burn")
			steam_actor(a)


func fire_steam(p: Vector3, r: float) -> void:
	_steam_fx(p, r)
	emit(["steam", p, r])


func _steam_fx(p: Vector3, r: float) -> void:
	var vfx: Vfx = Game.I.vfx
	for i in int(5 + r * 3.0):
		var o := Vector3(randf_range(-r, r), randf_range(0.0, 0.6), randf_range(-r, r)) * 0.7
		vfx.smoke(p + o, Vector3(randf_range(-0.4, 0.4), randf_range(1.5, 3.0), randf_range(-0.4, 0.4)), Color(0.92, 0.94, 0.96),
			randf_range(1.0, 2.0), randf_range(1.4, 2.4), 0.5)
	Game.I.audio.sfx("fizzle", p, 0.8)


# ---------------------------------------------------------------- wet
func is_wet(a: Actor) -> bool:
	return wet.has(a.get_instance_id())


## Soaks every actor within R of p (host).
func _soak(p: Vector3, R: float, _ctx: Dictionary) -> void:
	for a in Game.I.actors:
		if a.alive and Vector2(a.global_position.x - p.x, a.global_position.z - p.z).length() < R + a.radius \
				and absf(a.global_position.y - p.y) < R + 2.0:
			set_wet(a, WET_TIME)


func set_wet(a: Actor, dur: float, net := true) -> void:
	var id := a.get_instance_id()
	var fresh := true
	if wet.has(id):
		fresh = float(wet[id].t) < dur - 2.0     # tell the others only when it was drying off
		wet[id].t = maxf(float(wet[id].t), dur)
	else:
		var sheen := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 16
		sm.rings = 8
		sheen.mesh = sm
		var m := Vfx.fresnel_mat(Color(0.45, 0.72, 1.0), 0.55)
		sheen.material_override = m
		sheen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		a.add_child(sheen)
		sheen.position = Vector3(0, a.height * 0.52, 0)
		sheen.scale = Vector3(a.radius * 1.6, a.height * 0.58, a.radius * 1.6)
		wet[id] = {a = a, t = dur, sheen = sheen}
		stats.wet = int(stats.get("wet", 0)) + 1
		if a.has_status("burn") and host():
			a.statuses.erase("burn")
			a.call("_on_status_end", "burn")
			steam_actor(a)
	if net and fresh and host():
		var k: int = Game.I.mp.call("_actor_key", a)
		if k != 0:
			emit(["wet", k, dur])


func unwet(a: Actor) -> void:
	var id := a.get_instance_id()
	if wet.has(id):
		var w: Dictionary = wet[id]
		if is_instance_valid(w.sheen):
			w.sheen.queue_free()
		wet.erase(id)
		if host():
			var k: int = Game.I.mp.call("_actor_key", a)
			if k != 0:
				emit(["dry", k])


func steam_actor(a: Actor) -> void:
	_steam_fx(a.center(), 0.6)


## In the water (swimming or wading in the river or the lake, not on ice).
static func in_water(a: Actor) -> bool:
	if not a.outdoor:
		return false
	var p := a.global_position
	return p.y < TD.WATER_Y + 0.02 and p.y < 60.0 and TD.height_at(p.x, p.z) < TD.WATER_Y - 0.1


# ---------------------------------------------------------------- blows (Actor.take_damage, host only)
## Changes a blow by the target's state. Returns the new amount.
func on_damage(a: Actor, amount: float, source: Actor, element: String) -> float:
	var w := is_wet(a)
	match element:
		"lightning":
			if w or in_water(a):
				amount *= 1.5
				pop(a.center() + Vector3(0, 1.0, 0), "Conducted!")
				stats.conducted_hits = int(stats.get("conducted_hits", 0)) + 1
				if not _conducting:
					var ctx := {team = source.team if is_instance_valid(source) else -999, caster = source}
					var at := a.center()
					var dmg := amount
					var first := a
					# after this blow (no nested damage inside take_damage)
					(func() -> void: conduct(at, ctx, dmg * 0.6, first)).call_deferred()
		"ice":
			if a.has_status("burn"):
				_actor_douse(a)
			if w:
				unwet(a)
				a.apply_status({type = "freeze", duration = 1.5, strength = 1.0}, source)
				pop(a.center() + Vector3(0, 1.0, 0), "Frozen!")
				stats.frozen = int(stats.get("frozen", 0)) + 1
		"water":
			set_wet(a, WET_TIME)
			if a.has_status("burn"):
				_actor_douse(a)
		"fire":
			if w:
				amount *= 0.5
				unwet(a)
				steam_actor(a)
				emit(["steam", a.center(), 0.6])
				pop(a.center() + Vector3(0, 1.0, 0), "Steam!")
			elif a.has_status("poison") and amount >= 4.0:
				a.statuses.erase("poison")
				a.call("_on_status_end", "poison")
				_ignite_burst(a, source)
			if a.has_status("freeze") and amount >= 4.0:
				a.statuses.erase("freeze")
				a.call("_on_status_end", "freeze")
		"earth", "physical":
			if a.has_status("freeze") and amount >= 6.0:
				var bonus := amount * 0.5 + 8.0
				amount += bonus
				a.statuses.erase("freeze")
				a.call("_on_status_end", "freeze")
				_shatter_fx(a.center())
				emit(["shatter", a.center()])
				pop(a.center() + Vector3(0, 1.0, 0), "Shatter!")
				stats.shattered = int(stats.get("shattered", 0)) + 1
		"wind":
			if a.has_status("burn"):
				_fan_actor(a, source)
	return amount


func _actor_douse(a: Actor) -> void:
	a.statuses.erase("burn")
	a.call("_on_status_end", "burn")
	steam_actor(a)
	emit(["steam", a.center(), 0.6])
	pop(a.center() + Vector3(0, 1.0, 0), "Doused!")


func _shatter_fx(p: Vector3) -> void:
	Game.I.vfx.debris("ice", p, 14, 6.0, 0.35, 1.4, Vector3.UP, 1.0)
	Game.I.vfx.burst(p, 18, Color(0.75, 0.92, 1.0), Color.WHITE, 6.0, 0.4, 0.35)
	Game.I.audio.sfx("shatter", p, 1.0)


## Poison + fire: the venom flares up around the target.
func _ignite_burst(a: Actor, source: Actor) -> void:
	var p := a.center()
	var team: int = source.team if is_instance_valid(source) else -999
	pop(p + Vector3(0, 1.0, 0), "Ignite!")
	_ignite_fx(p)
	emit(["ignite", p])
	stats.ignite_burst = int(stats.get("ignite_burst", 0)) + 1
	for b in Game.I.actors:
		if b.alive and b != a and b.team != team and b.center().distance_to(p) < 3.2:
			Actor.hint_element = "fire"
			b.take_damage(12.0, source if is_instance_valid(source) else null, Color(1.0, 0.5, 0.15))
			b.apply_status({type = "burn", duration = 2.5, strength = 0.5}, source)
	fire.ignite_area(a.global_position, 2.0)


func _ignite_fx(p: Vector3) -> void:
	var vfx: Vfx = Game.I.vfx
	for i in 16:
		vfx.flame(p + Vfx.rand_dir() * 0.8, Vfx.rand_dir() * 3.0 + Vector3(0, 2.0, 0), Color(0.7, 1.0, 0.2) if i % 3 == 0 else Color(1.0, 0.5, 0.1),
			randf_range(0.8, 1.4), 0.6)
	Game.I.audio.sfx("imp_fire", p, 1.0)


## Burning + wind: the flames jump to whoever is near (downwind of the gust) and to the plants there.
func _fan_actor(a: Actor, source: Actor) -> void:
	var p := a.global_position
	var n := 0
	for b in Game.I.actors:
		if b.alive and b != a and b != source and b.global_position.distance_to(p) < 4.0 and not is_wet(b):
			b.apply_status({type = "burn", duration = 2.5, strength = 0.5}, source)
			n += 1
	n += fire.ignite_area(p, 2.5)
	if n > 0:
		pop(a.center() + Vector3(0, 1.0, 0), "Fanned!")
		stats.fanned = int(stats.get("fanned", 0)) + 1


# ---------------------------------------------------------------- lightning in water
## Shocks every actor in the water near p (and the wet ones near them), except the caster's side.
## first: already hit by the spell itself (the chain starts from it).
func conduct(p: Vector3, ctx: Dictionary, dmg: float, first: Actor) -> int:
	if _conducting or not host():
		return 0
	_conducting = true
	var team: int = int(ctx.get("team", -999))
	var src = ctx.get("caster")
	var caster: Actor = src if src is Actor and is_instance_valid(src) else null
	var from_water := first == null
	var hit: Array = []
	var pts: Array = [p]
	var frontier: Array = [p]
	# everyone in the water within reach of a water hit
	if from_water:
		for a in Game.I.actors:
			if a.alive and a != caster and a.team != team and in_water(a) and a.global_position.distance_to(p) < 18.0:
				hit.append(a)
				frontier.append(a.center())
	# the wet ones near any of them (and near the first target), a few steps out
	for step in 3:
		var added := false
		for a in Game.I.actors:
			if not a.alive or a == caster or a == first or a.team == team or hit.has(a) or not is_wet(a):
				continue
			for q in frontier:
				if a.center().distance_to(q) < 7.0:
					hit.append(a)
					frontier.append(a.center())
					added = true
					break
		if not added:
			break
	hit.sort_custom(func(x: Actor, y: Actor) -> bool: return x.center().distance_squared_to(p) < y.center().distance_squared_to(p))
	# the arcs jump from one to the next, nearest first; their ends stay above the water (a swimmer's
	# middle is under it, and an arc under the surface does not show)
	var prev := Vector3(p.x, maxf(p.y, TD.WATER_Y + 0.15), p.z)
	for a in hit:
		var c: Vector3 = a.center()
		var cv := Vector3(c.x, maxf(c.y, TD.WATER_Y + 0.45), c.z)
		arc(prev, cv)
		prev = cv
		var k := 1.5 if is_wet(a) or in_water(a) else 1.0
		Actor.hint_element = "lightning"
		a.take_damage(dmg * k, caster, Color(0.6, 0.75, 1.0))
		pts.append(c)
	if not hit.is_empty():
		pop((hit[0] as Actor).center() + Vector3(0, 1.2, 0), "Conducted!")
		stats.conducted = int(stats.get("conducted", 0)) + hit.size()
		Game.I.audio.chain_sound(p)
	if from_water:
		# the water itself lights up
		_water_flash(p)
		emit(["wflash", p])
	_conducting = false
	return hit.size()


func arc(a: Vector3, b: Vector3) -> void:
	sp.add_arc(a, b, Color(0.55, 0.7, 1.0), Color(0.85, 0.95, 1.0))
	emit(["arc", a, b])


func _water_flash(p: Vector3) -> void:
	var vfx: Vfx = Game.I.vfx
	vfx.flash(p + Vector3(0, 0.5, 0), Color(0.55, 0.7, 1.0), 12.0, 14.0, 0.3)
	vfx.ring(p + Vector3(0, 0.05, 0), Color(0.6, 0.8, 1.0), 6.0, 0.5)
	for i in 6:
		var a := randf() * TAU
		var r := randf_range(1.0, 6.0)
		sp.fx.bolt(p + Vector3(0, 0.05, 0), p + Vector3(cos(a) * r, 0.05, sin(a) * r), Color(0.6, 0.8, 1.0), 0.05, 0.2, false)


# ---------------------------------------------------------------- earth
func _rock(pos: Vector3, R: float, ctx: Dictionary, kind: String, dmg := 0.0) -> void:
	var c = ctx.get("caster")
	if c is Enemy and is_instance_valid(c):
		return    # only wizards' (players') earth spells raise rock: hordes of foes would wall the map in
	var key: int = c.get_instance_id() if c is Actor and is_instance_valid(c) else 0
	var now := Time.get_ticks_msec() / 1000.0
	if kind != "wall" and float(_rock_cd.get(key, -9.0)) > now:
		return
	_rock_cd[key] = now + ROCK_CD
	var g: float = sp.ground_at(pos.x, pos.z, pos.y + 2.0)
	if absf(g - pos.y) > 3.0 and kind != "wall":
		return    # in the air (a wall or a roof took it): no rock
	var base := maxf(g, TD.WATER_Y) if pos.y < 60.0 else g
	var to := Vector3.ZERO
	if c is Actor and is_instance_valid(c):
		to = (c as Actor).global_position - pos
	to.y = 0.0
	to = to.normalized() if to.length() > 0.1 else Vector3(1, 0, 0)
	var blocks: Array = []
	if kind == "wall":
		# steps up the side of an earth wall that faces the caster (the wall's top is ~3 m)
		var side := to
		blocks.append([pos.x + side.x * 1.3, pos.z + side.z * 1.3, 0.75, base + 2.0, g - 1.0])
		blocks.append([pos.x + side.x * 2.4, pos.z + side.z * 2.4, 0.8, base + 1.0, g - 1.0])
	else:
		var big := R >= 5.0
		var rm := clampf(0.9 + R * 0.12, 1.0, 1.6)
		var hm := 3.0 if big else 2.1
		blocks.append([pos.x, pos.z, rm, base + hm, g - 1.0])
		var o1 := pos + to * (rm + 0.45)
		blocks.append([o1.x, o1.z, 0.8, base + (2.0 if big else 1.0), sp.ground_at(o1.x, o1.z, base + 3.0) - 1.0])
		if big:
			var o2 := pos + to * (rm + 1.6)
			blocks.append([o2.x, o2.z, 0.8, base + 1.0, sp.ground_at(o2.x, o2.z, base + 3.0) - 1.0])
	var d: Dictionary = land.raise(blocks, clampf(dmg, 3.0, 30.0) if kind == "wall" else Land.ROCK_LIFE)
	if not d.is_empty():
		emit(["rock", d.id, blocks, d.life])


# ---------------------------------------------------------------- wind
## Wind that every computer runs alike (the spell plays everywhere): foes' missiles turn aside, fog
## zones blow away.
func _wind_local(pos: Vector3, R: float, dir: Vector3, ctx: Dictionary) -> void:
	var team: int = int(ctx.get("team", -999))
	var push := Vector3(dir.x, 0, dir.z)
	for p in sp.projectiles:
		if p.dead or p.team == team or (p.pos as Vector3).distance_to(pos) > R + 2.0:
			continue
		var away: Vector3 = (p.pos - pos)
		away.y = 0.0
		var d := push.normalized() if push.length() > 0.1 else (away.normalized() if away.length() > 0.1 else Vector3(1, 0, 0))
		p.vel += d * maxf(10.0, (p.vel as Vector3).length() * 0.6)
		p.core += d * 0.2
	for z in sp.zones:
		if z.style in ["shadow", "void", "blood", "nature"] and z.ctx.team != team and (z.pos as Vector3).distance_to(pos) < R + float(z.R):
			var dur := float(z.e.get("duration", 5.0))
			if z.t < dur - 0.6:
				z.t = dur - 0.6
				if host():
					pop(z.pos + Vector3(0, 1.5, 0), "Dispersed!")
					stats.dispersed = int(stats.get("dispersed", 0)) + 1


func _wind_host(pos: Vector3, R: float, dir: Vector3, _ctx: Dictionary) -> void:
	var d := Vector3(dir.x, 0, dir.z)
	if d.length() < 0.1:
		d = Vector3(randf() - 0.5, 0, randf() - 0.5)
	wind_vec = d.normalized() * 6.0
	emit(["wind", wind_vec])
	var n: int = fire.fan(pos, R + 1.0, d)
	if n > 0:
		pop(pos + Vector3(0, 2.0, 0), "Fanned!")
		stats.fanned = int(stats.get("fanned", 0)) + 1


# ---------------------------------------------------------------- text pops
func pop(p: Vector3, text: String, color := Color(-1, 0, 0), net := true) -> void:
	if color.r < 0.0:
		color = POP_COLORS.get(text, Color.WHITE)
	var key := text + str(Vector3i(p / 3.0))
	var now := Time.get_ticks_msec()
	if int(_pop_t.get(key, 0)) > now:
		return
	_pop_t[key] = now + 500
	if _pop_t.size() > 100:
		_pop_t.clear()
	if net and host():
		emit(["pop", p, text, color])
	stats["pop_" + text] = int(stats.get("pop_" + text, 0)) + 1
	if _pops.size() >= MAX_POPS:
		var old: Dictionary = _pops.pop_front()
		old.label.queue_free()
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.fixed_size = true
	l.pixel_size = 0.0009
	var f = Game.I.ui.get("title_font")
	if f is Font:
		l.font = f
	l.font_size = 44
	l.outline_size = 14
	l.modulate = color.lerp(Color.WHITE, 0.15)
	l.outline_modulate = Color(0.05, 0.03, 0.02, 1)
	add_child(l)
	l.global_position = p + Vector3(0, 1.4, 0)    # above the name tag and health bar
	_pops.append({label = l, t = 0.0})


func _tick_pops(dt: float) -> void:
	for x in _pops.duplicate():
		x.t += dt
		var l: Label3D = x.label
		var k: float = x.t
		l.global_position.y += dt * (1.6 - k)
		l.scale = Vector3.ONE * (1.0 + 0.5 * maxf(0.0, 0.15 - k) / 0.15)
		l.modulate.a = clampf((1.4 - k) / 0.4, 0.0, 1.0)
		l.outline_modulate.a = l.modulate.a
		if k >= 1.4:
			l.queue_free()
			_pops.erase(x)


# ---------------------------------------------------------------- per frame
func _physics_process(dt: float) -> void:
	if Game.I == null or Game.I.paused:
		return
	if _foliage() == null:
		return
	var h := host()
	fire.tick(dt, h)
	land.tick(dt, h)
	wind_vec = wind_vec.move_toward(Vector3.ZERO, dt * 0.6)
	# wet actors drip; swimmers get (and stay) wet; the wet cannot burn
	for a in Game.I.actors:
		if a.alive and in_water(a):
			if not wet.has(a.get_instance_id()):
				set_wet(a, 6.0, false)
			else:
				wet[a.get_instance_id()].t = maxf(float(wet[a.get_instance_id()].t), 6.0)
	for id in wet.keys():
		var w: Dictionary = wet[id]
		var a = w.a
		if not is_instance_valid(a) or not a.alive:
			if is_instance_valid(w.sheen):
				w.sheen.queue_free()
			wet.erase(id)
			continue
		w.t -= dt
		if w.t <= 0.0:
			if is_instance_valid(w.sheen):
				w.sheen.queue_free()
			wet.erase(id)
			continue
		if randf() < dt * 10.0:
			var c: Vector3 = (a as Actor).center()
			Game.I.vfx.drop(c + Vector3(randf_range(-0.3, 0.3), randf_range(-0.5, 0.4), randf_range(-0.3, 0.3)), Vector3(0, -1.0, 0),
				Color(0.7, 0.85, 1.0), 0.07, 0.5, 12.0, 0.8)
		if h and (a as Actor).has_status("burn"):
			(a as Actor).statuses.erase("burn")
			a.call("_on_status_end", "burn")
			steam_actor(a)
	_tick_pops(dt)
	if not _out.is_empty():
		if Game.I.mp.active and Game.I.mp.is_host:
			Game.I.mp.call("world_events", _out)
		_out = []


# ---------------------------------------------------------------- network
## Host: queue a world change for the others.
func emit(ev: Array) -> void:
	if Game.I and Game.I.mp.active and Game.I.mp.is_host and _out.size() < 400:
		_out.append(ev)


## Everything that lasts, for a player who joins during a match.
func pack() -> Dictionary:
	return {f = fire.pack(), l = land.pack(), n = _next_id}


func unpack(st: Dictionary) -> void:
	_foliage()
	if st.get("f") is Dictionary:
		fire.unpack(st.f)
	if st.get("l") is Dictionary:
		land.unpack(st.l)


## Client: world changes from the host.
func net_apply(list: Array) -> void:
	_foliage()
	if fire.foliage == null:
		return
	for ev in list:
		if not (ev is Array) or ev.is_empty():
			continue
		var n: int = ev.size()
		match str(ev[0]):
			"ig":
				if n >= 3:
					fire.ignite(int(ev[1]), Fire.MAX_GEN, {}, clampf(float(ev[2]), 0.0, 60.0), false)
			"ex":
				if n >= 2:
					fire.put_out(int(ev[1]), false)
			"sc":
				if n >= 3 and ev[1] is Vector3:
					fire.add_scorch(ev[1], clampf(float(ev[2]), 0.5, 12.0), false)
			"ice":
				if n >= 5 and ev[2] is Vector3:
					land.freeze(ev[2], float(ev[3]), clampf(float(ev[4]), 0.1, 60.0), int(ev[1]))
			"icx":
				if n >= 3:
					land.set_ice_life(int(ev[1]), clampf(float(ev[2]), 0.0, 60.0))
			"rock":
				if n >= 4 and ev[2] is Array:
					land.raise(Land.clean_blocks(ev[2]), clampf(float(ev[3]), 1.0, 60.0), int(ev[1]))
			"rkx":
				if n >= 2:
					land.crumble_id(int(ev[1]))
			"wet", "dry":
				if n >= 2:
					var a: Actor = Game.I.mp.call("_actor_of_key", int(ev[1]))
					if a:
						if ev[0] == "wet" and n >= 3:
							set_wet(a, clampf(float(ev[2]), 0.1, 30.0), false)
						elif ev[0] == "dry":
							unwet(a)
			"pop":
				if n >= 4 and ev[1] is Vector3 and ev[2] is String and ev[3] is Color:
					pop(ev[1], String(ev[2]).left(24), ev[3], false)
			"arc":
				if n >= 3 and ev[1] is Vector3 and ev[2] is Vector3:
					sp.add_arc(ev[1], ev[2], Color(0.55, 0.7, 1.0), Color(0.85, 0.95, 1.0))
			"steam":
				if n >= 3 and ev[1] is Vector3:
					_steam_fx(ev[1], clampf(float(ev[2]), 0.2, 6.0))
			"shatter":
				if n >= 2 and ev[1] is Vector3:
					_shatter_fx(ev[1])
			"ignite":
				if n >= 2 and ev[1] is Vector3:
					_ignite_fx(ev[1])
			"wflash":
				if n >= 2 and ev[1] is Vector3:
					_water_flash(ev[1])
			"wind":
				if n >= 2 and ev[1] is Vector3:
					wind_vec = (ev[1] as Vector3).limit_length(10.0)


func clear() -> void:
	fire.clear()
	land.clear()
	for id in wet:
		if is_instance_valid(wet[id].sheen):
			wet[id].sheen.queue_free()
	wet.clear()
	for x in _pops:
		x.label.queue_free()
	_pops.clear()
	_out.clear()
	_rock_cd.clear()
	wind_vec = Vector3.ZERO
	stats.clear()
