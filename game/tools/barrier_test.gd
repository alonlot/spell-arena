extends SceneTree
## Barriers against blasts and placed spells (SpellKinds.shell_point, blast_guard, sheltered):
##   godot --headless --path . --fixed-fps 30 -s tools/barrier_test.gd -- --start practice
## The player stands in a holy dome (radius 4); a foe wizard 14 m away casts at it:
##   blast_outside  an explosion just outside the dome whose radius reaches the player
##   aim_inside     an explosion aimed at a point inside the dome (it must go off on the shell)
##   zone_inside    a poison pool aimed inside the dome (it must pool outside the rim)
##   fireball       a projectile with a blast on hit, aimed at the player
##   rain           a rain of blasting shards over the dome
##   walk_in        a foe that stands inside when the dome rises is pushed out
## and two controls: aim_inside without a dome (the player must be hurt, so the test can fail) and
## the player's own blast cast from inside at the foe (it must pass outwards and hurt the foe).
## Prints a line per case and "BARRIER TEST PASS" or "BARRIER TEST FAIL: ...".

const Rules := preload("res://scripts/spell_rules.gd")
const DOME := {"name": "Tholus Probatio", "element": "holy", "colors": ["#ffe9a0", "#ffffff"], "manaCost": 1, "cooldown": 0,
	"effects": [{"type": "barrier", "shape": "dome", "at": "self", "radius": 4, "duration": 12, "hp": 400, "blocks": "enemy"}]}

var main: Node
var frame := 0
var cases: Array = []
var ci := -1
var t := 0.0
var cur := {}
var fails: Array = []
var foe: Enemy
var walker: Enemy
var P := Vector3.ZERO
var ex := Vector3.RIGHT


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	var boom := func(r: float, d: float) -> Dictionary:
		return {"type": "explosion", "at": "aim", "radius": r, "damage": d, "knockback": 6}
	cases = [
		{name = "blast_outside", dome = true, stand = 0.0, aim = 5.6, fx = [boom.call(6.5, 30.0)], expect = "safe"},
		{name = "aim_inside", dome = true, stand = 2.2, aim = 1.0, fx = [boom.call(3.5, 30.0)], expect = "safe"},
		{name = "aim_inside_no_dome", dome = false, stand = 2.2, aim = 1.0, fx = [boom.call(3.5, 30.0)], expect = "hurt"},
		{name = "zone_inside", dome = true, stand = 2.2, aim = 1.0, run = 2.6,
			fx = [{"type": "zone", "at": "aim", "radius": 3.5, "duration": 2.0, "dps": 30, "status": {"type": "poison", "duration": 2, "strength": 4}}],
			expect = "safe"},
		{name = "fireball", dome = true, stand = 2.2, aim = 2.2, aim_up = 1.1,
			fx = [{"type": "projectile", "speed": 30, "size": 0.5, "damage": 15, "onHit": [boom.call(3.0, 25.0)]}], expect = "safe"},
		{name = "rain", dome = true, stand = 1.0, aim = 0.0, run = 3.2,
			fx = [{"type": "rain", "at": "aim", "radius": 3.0, "count": 12, "duration": 1.2, "damage": 6, "onHit": [boom.call(1.6, 8.0)]}],
			expect = "safe"},
		{name = "own_blast_outwards", dome = true, stand = 0.0, own = true, fx = [boom.call(2.5, 30.0)], expect = "foe_hurt"},
		{name = "walk_in", dome = true, stand = 0.0, walker = true, fx = [], expect = "pushed"},
	]


func _process(dt: float) -> bool:
	frame += 1
	if frame < 40:
		return false
	var g: Game = Game.I
	if ci == -1 or t >= float(cur.get("run", 2.2)):
		if ci >= 0:
			_report(g)
		ci += 1
		if ci >= cases.size():
			print("BARRIER TEST %s" % ("PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)))
			quit()
			return true
		_begin(g, cases[ci])
	t += dt
	var pl: Player = g.player
	pl.global_position = P + ex * float(cur.stand)
	pl.velocity = Vector3.ZERO
	if t >= 0.5 and not cur.has("cast"):
		cur.cast = true
		_cast(g)
	return false


func _begin(g: Game, c: Dictionary) -> void:
	cur = c
	t = 0.0
	g.spells.clear()
	g.spells.kinds.stats = {}
	for f in g.actors.duplicate():
		if f is Enemy and not f.dummy:
			g.actors.erase(f)
			f.queue_free()
	var pl: Player = g.player
	pl.practice_immortal = false
	if P == Vector3.ZERO:
		P = pl.global_position
		P.y = g.spells.ground_at(P.x, P.z, P.y + 2.0)
		var fwd := pl.forward()
		ex = Vector3(fwd.x, 0, fwd.z).normalized()
	pl.global_position = P
	pl.hp = pl.max_hp
	pl.statuses.clear()
	var fp := P + ex * 14.0
	fp.y = g.spells.ground_at(fp.x, fp.z, fp.y + 5.0)
	foe = g.spawn_bot({pos = fp, tier = 1, kit = [], knight = false})
	foe.set_physics_process(false)     # it only casts what the test tells it to
	foe.set_process(false)
	foe.max_hp = 500.0
	foe.hp = 500.0
	if c.get("walker", false):
		var wp := P + ex * 2.0 + ex.cross(Vector3.UP) * 0.5
		walker = g.spawn_bot({pos = wp, tier = 0, kit = [], knight = true})
		walker.set_physics_process(false)
		walker.set_process(false)
	if c.dome:
		g.spells.cast(pl, Rules.normalize_spell(DOME))
	c.hp0 = pl.hp
	c.foe0 = foe.hp


func _cast(g: Game) -> void:
	if cur.fx.is_empty():
		return
	var spell: Dictionary = Rules.normalize_spell({"name": "Probe " + cur.name, "element": "fire", "colors": ["#ff7020", "#ffd060"],
		"manaCost": 1, "cooldown": 0, "effects": cur.fx})
	if cur.get("own", false):
		var pl: Player = g.player
		var o := pl.eye()
		var pt := foe.global_position
		var ctx := {caster = pl, spell = spell, team = pl.team, depth = 1, root = true, pos = o, dir = (pt - o).normalized(), point = pt,
			target = null, hit_actor = null}
		g.spells.run_list(spell.effects, ctx)
		return
	var o2 := foe.eye()
	var point := P + ex * float(cur.aim) + Vector3(0, float(cur.get("aim_up", 0.0)), 0)
	foe.aim_override = {origin = o2, dir = (point - o2).normalized(), point = point, target = g.player}
	g.spells.cast(foe, spell)
	foe.aim_override = {}


func _report(g: Game) -> void:
	var pl: Player = g.player
	var k: SpellKinds = g.spells.kinds
	var lost: float = float(cur.hp0) - pl.hp
	var foe_lost: float = float(cur.foe0) - foe.hp if is_instance_valid(foe) else 0.0
	var bhp := -1.0
	for b in k.barriers:
		bhp = b.hp
	var ok := true
	var extra := ""
	match cur.expect:
		"safe":
			ok = lost <= 0.01 and not pl.statuses.has("poison")
		"hurt":
			ok = lost > 1.0
		"foe_hurt":
			ok = foe_lost > 1.0 and lost <= 0.01
		"pushed":
			var d := 0.0
			if is_instance_valid(walker):
				var fl := walker.global_position - P
				fl.y = 0.0
				d = fl.length()
			extra = "  walker %.1f m from the centre" % d
			ok = d >= 4.0
	print("BARRIER TEST %-20s player_dmg %5.1f  foe_dmg %5.1f  dome_hp %6.1f  kinds %s%s  -> %s" % [cur.name, lost, foe_lost, bhp,
		JSON.stringify(k.stats), extra, "ok" if ok else "WRONG"])
	if not ok:
		fails.append(cur.name)
