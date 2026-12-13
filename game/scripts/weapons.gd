class_name Weapons
## Weapon data (same numbers as public/js/weapons.js) and the pickups lying in the world.

const DATA := {
	staff = {name = "Oak Staff", kind = "melee", damage = 9, reach = 2.6, arc = 70, cooldown = 0.6, knockback = 7, windup = 0.12, style = "slash", model = "staff"},
	sword = {name = "Knight's Longsword", kind = "melee", damage = 20, reach = 2.8, arc = 90, cooldown = 0.55, knockback = 6, windup = 0.1, style = "slash", model = "sword"},
	axe = {name = "Bearded War Axe", kind = "melee", damage = 30, reach = 2.6, arc = 75, cooldown = 0.9, knockback = 9, windup = 0.22, style = "chop", model = "axe"},
	hammer = {name = "Stonebreaker Maul", kind = "melee", damage = 27, reach = 2.6, arc = 110, cooldown = 1.05, knockback = 20, windup = 0.3, style = "chop", model = "hammer"},
	spear = {name = "Ashwood Spear", kind = "melee", damage = 19, reach = 4.0, arc = 30, cooldown = 0.6, knockback = 5, windup = 0.1, style = "thrust", model = "spear"},
	dagger = {name = "Rogue's Dagger", kind = "melee", damage = 12, reach = 2.2, arc = 70, cooldown = 0.3, knockback = 2, windup = 0.05, style = "slash", model = "ornate_medieval_dagger"},
	bow = {name = "Elven Longbow", kind = "bow", damage = 22, cooldown = 0.75, speed = 70, knockback = 4, windup = 0.18, style = "bow", model = "bow"},
}

const ARROW := {type = "projectile", color = "#d8c8a0", count = 1, spread = 0, speed = 70.0, size = 0.5, damage = 22.0,
	gravity = 0.35, homing = 0, bounces = 0, pierce = false, lifetime = 4.0, knockback = 4.0, path = "straight",
	shape = "spear", trail = false, plain = true, onHit = [], onExpire = []}


static func model(type: String) -> Node3D:
	var d: Dictionary = DATA.get(type, DATA.staff)
	var scene: PackedScene = load("res://assets/models/%s.glb" % d.model)
	var n: Node3D = scene.instantiate()
	CharMats.apply(n, CharMats.weapon_overrides())
	if type == "dagger":
		# the Poly Haven dagger has its grip at the origin and the blade along +Y already
		n.scale = Vector3.ONE * 1.3
	return n


## Distance from the grip to the far end, for effects that start at the tip.
static func tip_len(type: String) -> float:
	match type:
		"spear": return 1.3
		"staff": return 0.95
		"sword": return 0.95
		"dagger": return 0.4
		"bow": return 0.3
	return 0.6


## One blow or arrow of weapon by actor a (the local player or a joined player's wizard).
static func strike(a: Actor, weapon: Dictionary) -> void:
	var g: Game = Game.I
	var d: Dictionary = DATA[weapon.type]
	var ench = weapon.get("enchant")
	var aim: Dictionary = a.call("get_aim", 90.0)
	var is_local: bool = a == g.player
	var spell: Dictionary = ench if ench is Dictionary else {name = "Strike", colors = ["#ffffff", "#ffd080"], effects = []}
	if ench is Dictionary and not ench.get("onSwing", []).is_empty():
		var cost := float(ench.get("swingMana", 0))
		if not is_local or a.mana >= cost:
			if is_local:
				a.mana -= cost
			var tip: Vector3 = a.tip_pos()
			g.spells.run_list(ench.onSwing, {caster = a, spell = spell, team = a.team, depth = 1, root = false,
				pos = tip, dir = (aim.point - tip).normalized(), point = aim.point, target = aim.target, hit_actor = null})
		elif is_local:
			g.ui.ptt("bad", "Not enough mana for the enchantment")
	var dmg := float(d.damage) + (float(ench.get("bonusDamage", 0)) if ench is Dictionary else 0.0)
	if d.kind == "bow":
		var origin: Vector3 = a.tip_pos()
		var dir: Vector3 = aim.point - origin
		if dir.length() < 3.0 or dir.dot(aim.fwd) < 0.0:
			dir = aim.fwd
		dir = dir.normalized()
		var e := ARROW.duplicate()
		e.damage = dmg
		e.knockback = float(d.knockback)
		e.onHit = ench.get("onHit", []) if ench is Dictionary else []
		if ench is Dictionary:
			e.color = ench.colors[0]
			e.trail = true
			e.plain = false
			e.size = 0.35
		g.spells.add_projectile(e, {caster = a, spell = spell, team = a.team, depth = 1, root = false, pos = origin, dir = dir,
			point = aim.point, target = aim.target, hit_actor = null}, origin, dir)
		g.audio.play("bow", origin)
		return
	var e2: Vector3 = a.eye()
	var fwd: Vector3 = aim.get("fwd", a.forward())
	var flat := Vector3(fwd.x, 0, fwd.z).normalized()
	var cos_arc := cos(deg_to_rad(float(d.arc) / 2.0))
	var hits := 0
	var c1 := Color(ench.colors[0]) if ench is Dictionary else Color("fff3d0")
	var c2 := Color(ench.colors[1]) if ench is Dictionary else Color("ff4030")
	for t in g.actors:
		if not t.alive or t.team == a.team:
			continue
		var c: Vector3 = t.center()
		var to := Vector3(c.x - e2.x, 0, c.z - e2.z)
		var hd := to.length()
		if hd - t.radius * t.size_scale > float(d.reach):
			continue
		if absf(c.y - (e2.y - 0.4)) > 1.6 + t.height * t.size_scale * 0.5:
			continue
		if hd > 0.6 and (to / hd).dot(flat) < cos_arc:
			continue
		if not g.spells.line_of_sight(e2, c):
			continue
		hits += 1
		var point: Vector3 = Vector3(t.global_position.x, minf(c.y + 0.2, e2.y - 0.2), t.global_position.z) - flat * t.radius * 0.8
		t.take_damage(dmg, a, c1)
		t.knockback(flat, float(d.knockback))
		g.vfx.burst(point, 14, c1, c2, 5.0, 0.5, 0.3, flat, 0.8)
		if ench is Dictionary and not ench.get("onHit", []).is_empty():
			g.spells.run_list(ench.onHit, {caster = a, spell = spell, team = a.team, depth = 1, root = false, pos = point,
				dir = flat, point = point, target = t, hit_actor = t})
	if hits > 0:
		g.audio.play("clang" if d.style != "chop" else "chop", e2)
		if is_local:
			g.vfx.shake = minf(1.0, g.vfx.shake + 0.15)
			g.player.recoil = 0.5
	else:
		var h := g.spells.ray(e2, e2 + fwd * (float(d.reach) + 0.6))
		if not h.is_empty():
			g.audio.play("thud", h.position)
			g.vfx.burst(h.position - fwd * 0.1, 10, Color("b8a888"), Color("6a6050"), 3.0, 0.6, 0.4, Vector3.ZERO, 1.0, {additive = false, gravity = 8.0})


class Pickup extends Node3D:
	var weapon := {}          # {type, enchant}
	var t := randf() * 10.0
	var holder: Node3D
	var label: Label3D

	func setup(w: Dictionary, pos: Vector3) -> void:
		weapon = w
		position = pos
		add_to_group("grabbable")   # SPELLS3 hook: a grab spell can fetch it (Grab.pickup_rule / take_pickup)
		holder = Node3D.new()
		add_child(holder)
		var m := Weapons.model(w.type)
		m.rotation.z = PI / 2.0
		holder.add_child(m)
		var l := OmniLight3D.new()
		l.light_color = Color(w.enchant.colors[0]) if w.get("enchant") else Color(1.0, 0.85, 0.5)
		l.light_energy = 0.8
		l.omni_range = 2.5
		l.position.y = 0.6
		add_child(l)
		label = Label3D.new()
		label.text = Weapons.DATA[w.type].name + ("\n" + w.enchant.name if w.get("enchant") else "")
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.003
		label.font_size = 36
		label.outline_size = 8
		label.position.y = 1.3
		label.visible = false
		add_child(label)

	# SPELLS3 hook: telekinesis (grab.gd) brings a weapon on the ground into the caster's hand
	func grab_rule(caster) -> Dictionary:
		return Grab.pickup_rule(self, caster)

	func grab_to(pos: Vector3) -> void:
		global_position = pos

	func grab_take(caster) -> bool:
		return Grab.take_pickup(self, caster)

	func _process(dt: float) -> void:
		t += dt
		holder.position.y = 0.55 + sin(t * 2.0) * 0.08
		holder.rotation.y = t * 0.8
		if Game.I and Game.I.player:
			label.visible = Game.I.player.global_position.distance_to(global_position) < 4.0
		if randf() < 0.1 and Game.I:
			var c := Color(weapon.enchant.colors[0]) if weapon.get("enchant") else Color(1.0, 0.9, 0.6)
			Game.I.vfx.puff(global_position + Vector3(randf() - 0.5, 0.3 + randf() * 0.6, randf() - 0.5) * 0.8, c, 0.15, 0.8, Vector3(0, 0.4, 0))
