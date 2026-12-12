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
	var n := Mats.model("res://assets/models/%s.glb" % d.model)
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


class Pickup extends Node3D:
	var weapon := {}          # {type, enchant}
	var t := randf() * 10.0
	var holder: Node3D
	var label: Label3D

	func setup(w: Dictionary, pos: Vector3) -> void:
		weapon = w
		position = pos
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

	func _process(dt: float) -> void:
		t += dt
		holder.position.y = 0.55 + sin(t * 2.0) * 0.08
		holder.rotation.y = t * 0.8
		if Game.I and Game.I.player:
			label.visible = Game.I.player.global_position.distance_to(global_position) < 4.0
		if randf() < 0.1 and Game.I:
			var c := Color(weapon.enchant.colors[0]) if weapon.get("enchant") else Color(1.0, 0.9, 0.6)
			Game.I.vfx.puff(global_position + Vector3(randf() - 0.5, 0.3 + randf() * 0.6, randf() - 0.5) * 0.8, c, 0.15, 0.8, Vector3(0, 0.4, 0))
