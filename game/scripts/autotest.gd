extends Node
## Automatic play test (main.gd adds it with "-- --autotest"). It fights waves, casts every
## preset spell, swings every weapon with an enchantment and prints a summary.

var f := 0
var names: Array = []
var weapons := ["sword", "axe", "hammer", "spear", "dagger", "bow", "staff"]
var casts := 0


func _ready() -> void:
	var g := Game.I
	names = g.presets.keys()
	g.start("battle")
	g.player.practice_immortal = true
	g.intermission = 0.2


func _physics_process(_dt: float) -> void:
	var g := Game.I
	var p := g.player
	f += 1
	p.mana = p.max_mana
	p.hp = maxf(p.hp, 50.0)
	# face the nearest enemy
	var tgt: Actor = g.spells.nearest_enemy(p.team, p.global_position, 200.0)
	if tgt:
		var d := tgt.center() - p.eye()
		p.yaw = atan2(-d.x, -d.z)
		p.pitch = atan2(d.y, Vector2(d.x, d.z).length())
		if d.length() > 14.0 and f % 60 == 0:
			p.global_position = tgt.global_position + (p.global_position - tgt.global_position).normalized() * 10.0
	if f % 25 == 0:
		var n: String = names[casts % names.size()]
		p.cooldowns.clear()
		g.cast_spell(g.presets[n])
		casts += 1
	if f % 9 == 0:
		p.attack()
	if f % 120 == 0:
		var w: String = weapons[(f / 120) % weapons.size()]
		p.set_weapon({type = w, enchant = null})
		var en := {name = "Test Storm", colors = ["#80d0ff", "#ffffff"], bonusDamage = 5, swingMana = 5,
			onSwing = g.presets.arcMissiles.effects if f % 240 == 0 else [], onHit = g.presets.zap.effects,
			passive = {stat = "speed", amount = 0.2}}
		g.apply_enchant(en, "claude")
	if f == 200:
		g.open_typebox()
		g.close_typebox("")
		g.toggle_book()
		g.toggle_book()
		g.toggle_map()
		g.toggle_map()
	if f % 200 == 0:
		print("frame %d: actors %d wave %d kills %d hp %d projectiles %d" % [f, g.actors.size(), g.wave, g.kills, p.hp, g.spells.projectiles.size()])
	if f == 1500:
		print("AUTOTEST DONE casts=%d wave=%d kills=%d" % [casts, g.wave, g.kills])
		get_tree().quit()
