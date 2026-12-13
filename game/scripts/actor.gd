class_name Actor
extends CharacterBody3D
## Shared rules for the player and enemies: health, mana, shield, statuses, buffs, knockback.

const GRAVITY := 22.0
const STATUS_COLORS := {
	burn = Color("ff9a40"), poison = Color("9aff40"), freeze = Color("9fe6ff"), slow = Color("c0c0ff"),
	stun = Color("ffe060"), levitate = Color("e0d0ff"), blind = Color("404040"), shrink = Color("ffa0e0"), weaken = Color("ff6070"),
}

var team := 0
var max_hp := 100.0
var hp := 100.0
var max_mana := 100.0
var mana := 100.0
var mana_regen := 14.0
var radius := 0.45
var height := 1.8
var size_scale := 1.0
var shield := 0.0
var shield_time := 0.0
var shield_reflect := false
var statuses := {}        # type -> {time, strength, source}
var buffs := {}           # stat -> {amount, time}
var cooldowns := {}       # key -> seconds
var alive := true
var channeling := 0.0
var hot_left := 0.0
var hot_rate := 0.0
var invuln := 0.0
var swimming := false
var ctf_carry := false     # CTF hook: carries a flag (ctf_flag.gd): 10 % slower, no blink
var yaw := 0.0
var _dot_acc := 0.0
var _shield_fx: MeshInstance3D
var _floor_pos := Vector3.INF     # indoors: where it last stood on a floor
## Creatures: damage multiplier per element ("physical", "fire", "holy", ...; 1 = normal, 0 = immune).
var resist := {}
## The element of the last blow taken (for death effects: a skeleton burnt or blessed stays down).
var last_element := ""
## false for actors in a dungeon below the terrain: no terrain floor, no water, no play-area clamp.
var outdoor := true
## Statuses that do not take hold (a skeleton cannot be poisoned).
var status_immune: Array = []
## Set by a caller right before take_damage to name the element of a blow (else it is read from the color).
static var hint_element := ""
## How many bodies _catch_fall put back on a dungeon floor (tests print it).
static var falls_caught := 0


func center() -> Vector3:
	return global_position + Vector3(0, height * 0.55 * size_scale, 0)


func eye() -> Vector3:
	return global_position + Vector3(0, height * 0.92 * size_scale, 0)


func buff(stat: String) -> float:
	return buffs[stat].amount if buffs.has(stat) else 0.0


func has_status(t: String) -> bool:
	return statuses.has(t)


func can_act() -> bool:
	return alive and not statuses.has("stun") and not statuses.has("freeze")


func speed_mul() -> float:
	var m := 1.0 + buff("speed")
	if statuses.has("slow"):
		m *= 1.0 - 0.65 * statuses.slow.strength
	if statuses.has("freeze") or statuses.has("stun"):
		m = 0.0
	if channeling > 0.0:
		m *= 0.65
	if swimming:
		m *= 0.55
	if ctf_carry:
		m *= Ctf.CARRY_SPEED   # CTF hook
	return m


func damage_mul() -> float:
	var m := 1.0 + buff("damage")
	if statuses.has("weaken"):
		m *= 1.0 - 0.5 * statuses.weaken.strength
	if statuses.has("shrink"):
		m *= 1.0 - 0.4 * statuses.shrink.strength
	return m


## Returns the damage dealt.
func take_damage(amount: float, source: Actor = null, color := Color.WHITE, silent := false) -> float:
	var el_hint := hint_element
	hint_element = ""
	if not alive or amount <= 0.0 or invuln > 0.0 or Game.I.mp.puppet():
		return 0.0
	if source and source != self:
		amount *= source.damage_mul()
	last_element = el_hint if el_hint != "" else Creatures.element_of(color)
	# WORLD hook (world_react.gd): wet, frozen, burning and poisoned targets react to the element
	if Game.I.spells and Game.I.spells.world:
		amount = Game.I.spells.world.on_damage(self, amount, source, last_element)
	if not resist.is_empty():
		amount *= float(resist.get(last_element, 1.0))
		if amount <= 0.0:
			return 0.0
	if statuses.has("shrink"):
		amount *= 1.0 + 0.3 * statuses.shrink.strength
	var dealt := amount
	if shield > 0.0:
		var absorbed := minf(shield, amount)
		shield -= absorbed
		dealt -= absorbed
		if absorbed > 0.0:
			Game.I.audio.shield_hit(center())
			Game.I.vfx.burst(center(), 6, Color("8fd8ff"), Color.WHITE, 3.0, 0.6, 0.3)
	if dealt > 0.0:
		hp -= dealt
		_on_hurt(dealt, source)
	if source and source != self and source.alive:
		var ls := source.buff("lifesteal")
		if ls > 0.0:
			source.heal(amount * ls * 0.5, true)
	if not silent:
		Game.I.ui.damage_number(center() + Vector3(0, 0.6, 0), amount, color, self)
		Game.I.mp.damage_fx(self, amount, color)
	if hp <= 0.0:
		hp = 0.0
		die(source)
	return amount


func heal(n: float, silent := false) -> void:
	if not alive or n <= 0.0 or Game.I.mp.puppet():
		return
	var before := hp
	hp = minf(max_hp, hp + n)
	if not silent and hp - before >= 1.0:
		Game.I.ui.damage_number(center() + Vector3(0, 0.7, 0), hp - before, Color("6dff8a"), self, true)


func apply_status(s: Dictionary, source: Actor) -> void:
	if s.is_empty() or not alive or Game.I.mp.puppet():
		return
	var type: String = s.get("type", "")
	if not STATUS_COLORS.has(type) or status_immune.has(type):
		return
	var dur := float(s.get("duration", 2.0))
	if type == "freeze" or type == "stun":
		dur = minf(dur, 3.0)
	var strength := float(s.get("strength", 0.5))
	if statuses.has(type):
		var cur: Dictionary = statuses[type]
		cur.time = maxf(cur.time, dur)
		cur.strength = maxf(cur.strength, strength)
		cur.source = source
	else:
		statuses[type] = {time = dur, strength = strength, source = source}
		_on_status(type)


func knockback(dir: Vector3, force: float) -> void:
	if alive and force != 0.0:
		var r = get("rig")
		if r is Rig:
			(r as Rig).push(dir, absf(force) / (0.6 if statuses.has("shrink") else 1.0))
	# in a network game only the host pushes; it sends joined players their pushes
	if not alive or force == 0.0 or Game.I.mp.puppet():
		return
	var k := force / (0.6 if statuses.has("shrink") else 1.0)
	velocity.x += dir.x * k
	velocity.z += dir.z * k
	velocity.y += maxf(dir.y * k, absf(k) * 0.35)


## A change of speed from a spell (pull, lift). Joined players get it from the host.
func add_velocity(v: Vector3) -> void:
	if not Game.I.mp.puppet():
		velocity += v


func add_buff(stat: String, amount: float, duration: float) -> void:
	buffs[stat] = {amount = amount, time = duration}


func set_shield(amount: float, duration: float, reflect: bool, color: Color) -> void:
	shield = maxf(shield, amount)
	shield_time = maxf(shield_time, duration)
	shield_reflect = shield_reflect or reflect
	if _shield_fx == null:
		_shield_fx = MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		_shield_fx.mesh = sm
		_shield_fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_shield_fx)
	_shield_fx.material_override = Vfx.fresnel_mat(Color("ffe08a") if shield_reflect else color)
	_shield_fx.position = Vector3(0, height * 0.55, 0)
	_shield_fx.scale = Vector3(0.9, 1.15, 0.9) * maxf(1.0, height * 0.6)
	_shield_fx.visible = true


func update_common(dt: float) -> void:
	if not alive:
		return
	invuln = maxf(0.0, invuln - dt)
	mana = minf(max_mana, mana + mana_regen * (1.0 + buff("manaRegen")) * dt)
	var regen := buff("regen")
	if regen > 0.0:
		heal(regen * 8.0 * dt, true)
	if hot_left > 0.0:
		var h := minf(hot_left, hot_rate * dt)
		hot_left -= h
		heal(h, true)
	if shield_time > 0.0:
		shield_time -= dt
		if shield_time <= 0.0:
			shield = 0.0
			shield_reflect = false
	if _shield_fx:
		_shield_fx.visible = shield > 0.0
	for k in cooldowns.keys():
		cooldowns[k] -= dt
		if cooldowns[k] <= 0.0:
			cooldowns.erase(k)
	for k in buffs.keys():
		buffs[k].time -= dt
		if buffs[k].time <= 0.0:
			buffs.erase(k)
	_dot_acc += dt
	var tick := _dot_acc >= 0.5
	if tick:
		_dot_acc -= 0.5
	for type in statuses.keys():
		var s: Dictionary = statuses[type]
		s.time -= dt
		if tick and (type == "burn" or type == "poison"):
			var dps: float = (7.0 if type == "burn" else 5.0) * (0.5 + s.strength)
			var src: Actor = s.source if is_instance_valid(s.source) else null
			take_damage(dps * 0.5, src, STATUS_COLORS[type])
			if not alive:
				return
		if type == "burn" and randf() < 0.5:
			Game.I.vfx.puff(center() + Vector3(randf() - 0.5, randf() * 1.2 - 0.4, randf() - 0.5) * 0.6, Color("ff7020"), 0.7, 0.5, Vector3(0, 2, 0))
		if type == "poison" and randf() < 0.3:
			Game.I.vfx.puff(center(), Color("7aff3a"), 0.6, 0.6, Vector3(randf() - 0.5, 1, randf() - 0.5))
		if type == "freeze" and randf() < 0.2:
			Game.I.vfx.puff(center() + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5), Color("d0f4ff"), 0.4, 0.6, Vector3.ZERO)
		if type == "levitate":
			velocity.y = maxf(velocity.y, 2.5 * (0.6 + s.strength) * (1.0 if s.time > 0.3 else 0.0))
		if s.time <= 0.0:
			statuses.erase(type)
			_on_status_end(type)
	var target_scale: float = 1.0 - 0.5 * statuses.shrink.strength if statuses.has("shrink") else 1.0
	size_scale += (target_scale - size_scale) * minf(1.0, dt * 6.0)


## Gravity, steering toward wish_vel, collisions (move_and_slide), water.
func integrate(dt: float, wish_vel := Vector3.INF, accel := 50.0) -> void:
	if not outdoor:
		_integrate_indoor(dt, wish_vel, accel)
		return
	var g := GRAVITY * (0.15 if statuses.has("levitate") else 1.0)
	if wish_vel != Vector3.INF:
		var k := minf(1.0, (accel if is_on_floor() else accel * 0.25) * dt / 10.0)
		velocity.x += (wish_vel.x - velocity.x) * k
		velocity.z += (wish_vel.z - velocity.z) * k
	elif is_on_floor():
		velocity.x *= maxf(0.0, 1.0 - 8.0 * dt)
		velocity.z *= maxf(0.0, 1.0 - 8.0 * dt)
	# deep water: float and wade
	var ground := TD.height_at(global_position.x, global_position.z)
	swimming = ground < TD.WATER_Y - 0.6 and global_position.y < TD.WATER_Y - 0.3
	if swimming:
		velocity.y += (TD.WATER_Y - 1.25 - global_position.y) * 6.0 * dt
		velocity.y *= maxf(0.0, 1.0 - 3.0 * dt)
		if randf() < minf(1.0, Vector2(velocity.x, velocity.z).length() * dt * 3.0):
			Game.I.vfx.puff(Vector3(global_position.x + randf() - 0.5, TD.WATER_Y + 0.05, global_position.z + randf() - 0.5), Color("dff4ff"), 0.5, 0.5, Vector3(0, 0.8, 0))
	else:
		velocity.y -= g * dt
	move_and_slide()
	_catch_fall()
	# never fall through the terrain
	var gh := TD.height_at(global_position.x, global_position.z)
	if global_position.y < gh - 0.3:
		global_position.y = gh
		velocity.y = maxf(velocity.y, 0.0)
	var lim := TD.PLAY_HALF
	global_position.x = clampf(global_position.x, -lim, lim)
	global_position.z = clampf(global_position.z, -lim, lim)
	if global_position.y > 60.0 and global_position.y < 150.0:   # dungeons live above y = 150
		global_position.y = 60.0
		velocity.y = minf(0.0, velocity.y)


## Below the terrain (dungeons): plain gravity and collisions, no terrain floor, water or play-area limit.
func _integrate_indoor(dt: float, wish_vel: Vector3, accel: float) -> void:
	swimming = false
	if wish_vel != Vector3.INF:
		var k := minf(1.0, (accel if is_on_floor() else accel * 0.25) * dt / 10.0)
		velocity.x += (wish_vel.x - velocity.x) * k
		velocity.z += (wish_vel.z - velocity.z) * k
	elif is_on_floor():
		velocity.x *= maxf(0.0, 1.0 - 8.0 * dt)
		velocity.z *= maxf(0.0, 1.0 - 8.0 * dt)
	velocity.y -= GRAVITY * (0.15 if statuses.has("levitate") else 1.0) * dt
	move_and_slide()
	_catch_fall()


## Bodies sometimes slip through the trimesh shell of a dungeon (high above the vale) and drop out of
## it: one falling fast, far below the floor it last stood on (and near it, not a teleport) goes back.
func _catch_fall() -> void:
	if is_on_floor():
		_floor_pos = global_position
	elif _floor_pos.y >= Dungeon.ZONE_Y and _floor_pos != Vector3.INF and velocity.y < -10.0 and global_position.y < _floor_pos.y - 6.0 \
			and Vector2(global_position.x - _floor_pos.x, global_position.z - _floor_pos.z).length() < 12.0:
		global_position = _floor_pos + Vector3(0, 0.3, 0)
		velocity = Vector3.ZERO
		falls_caught += 1


func die(source: Actor) -> void:
	alive = false
	statuses.clear()
	_on_death(source)


func _on_hurt(_dealt: float, _source: Actor) -> void:
	pass


func _on_status(_t: String) -> void:
	pass


func _on_status_end(_t: String) -> void:
	pass


func _on_death(_source: Actor) -> void:
	pass


## Where spells come from and where they aim. Overridden by player and enemies.
func get_aim() -> Dictionary:
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	return {origin = eye() + fwd * 0.6, dir = fwd, point = eye() + fwd * 20.0, target = null}


func hand_pos() -> Vector3:
	return get_aim().origin


func forward() -> Vector3:
	return Vector3(-sin(yaw), 0, -cos(yaw))
