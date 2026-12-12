extends SceneTree
## Screenshots of illusions, summons and barriers in practice mode, each from a set camera at set times:
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       -s tools/illusion_shot.gd -- --out /tmp/shots/ill --start practice [--only decoys,summon]
## The player's body is drawn by a stand-in rig dressed as IllusionLook.appearance(player) unless the player
## has a body of its own (Player.body). Scenes: decoys (two copies run out of the caster, then one is
## shot and shatters), mirror (mirror images at the caster's sides), summon (skeletons climb out of their
## gates), wolves, army (phantom knights) and barrier (a dome takes an enemy blast aimed inside it).

const Rules := preload("res://scripts/spell_rules.gd")
const Look := preload("res://scripts/illusion_look.gd")

var main: Node
var cam: Camera3D
var frame := 0
var prefix := "/tmp/ill"
var only: Array = []
var scenes: Array = []
var si := -1
var t := 0.0
var cur := {}
var spot := {}
var stand_in: Rig
var foe: Enemy
var shots_done := 0


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i] == "--out":
			prefix = a[i + 1]
		if a[i] == "--only":
			only = Array(a[i + 1].split(","))
	scenes = [
		{name = "decoys", run = 3.4, shots = [0.7, 2.2, 3.15], kill = 3.0, cam = "front34",
			spell = {"name": "Imago Fallax", "element": "arcane", "colors": ["#b45cff", "#ff9cf5"],
				"effects": [{"type": "illusion", "kind": "decoy", "count": 2, "duration": 8, "color": "#b45cff"}]}},
		{name = "mirror", run = 1.8, shots = [1.6], cam = "front",
			spell = {"name": "Speculum", "element": "arcane", "colors": ["#a070ff", "#ffffff"],
				"effects": [{"type": "illusion", "kind": "mirror", "count": 2, "duration": 8}]}},
		{name = "summon", run = 2.9, shots = [1.25, 2.8], cam = "summon", aim = 7.0,
			spell = {"name": "Ossa Surgite", "element": "shadow", "colors": ["#5a2a8a", "#c080ff"],
				"effects": [{"type": "summon", "kind": "creature", "at": "aim", "creature": "skeleton", "count": 3, "duration": 15, "level": 1, "color": "#7a3ab0"}]}},
		{name = "wolves", run = 2.6, shots = [2.5], cam = "summon", aim = 7.0,
			spell = {"name": "Lupi Umbrae", "element": "shadow", "colors": ["#1a0b2e", "#6a3fbf"],
				"effects": [{"type": "summon", "kind": "creature", "at": "aim", "creature": "wolf", "count": 3, "duration": 15, "level": 1.2, "color": "#6a3fbf"}]}},
		{name = "army", run = 1.6, shots = [1.5], cam = "wide",
			spell = {"name": "Legio Spectralis", "element": "shadow", "colors": ["#5fe0d0", "#1c2a3a"],
				"effects": [{"type": "illusion", "kind": "army", "count": 6, "duration": 8, "color": "#5fe0d0"}]}},
		{name = "barrier", run = 1.3, shots = [0.9, 1.2], cam = "barrier", foe_cast = 0.75,
			spell = {"name": "Tholus Sanctus", "element": "holy", "colors": ["#ffe9a0", "#ffffff"],
				"effects": [{"type": "barrier", "shape": "dome", "at": "self", "radius": 4, "duration": 10, "hp": 400, "blocks": "enemy"}]}},
	]
	if not only.is_empty():
		scenes = scenes.filter(func(s: Dictionary) -> bool: return only.has(s.name))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(dt: float) -> bool:
	frame += 1
	var g: Game = Game.I
	if frame == 5:
		for c in root.find_children("*", "CanvasLayer", true, false):
			(c as CanvasLayer).visible = false
		cam = Camera3D.new()
		cam.fov = 50.0
		cam.far = 600.0
		root.add_child(cam)
		cam.current = true
		_pick_spot(g)
	if frame < 40:
		return false
	if si == -1 or t >= float(cur.run):
		si += 1
		if si >= scenes.size():
			print("ILLUSION SHOTS DONE %d" % shots_done)
			quit()
			return true
		_begin(g, scenes[si])
	t += dt
	_hold(g)
	if cur.has("kill") and t >= float(cur.kill) and not cur.has("killed"):
		cur.killed = true
		var k: SpellKinds = g.spells.kinds
		if not k.decoys.is_empty():
			var d: Decoy = k.decoys[0]
			d.take_damage(999.0, foe, Color.WHITE)
	if cur.has("foe_cast") and t >= float(cur.foe_cast) and not cur.has("cast_done"):
		cur.cast_done = true
		var o: Vector3 = foe.eye()
		var pt: Vector3 = spot.pos + Vector3(0, 0.2, 0) + spot.fwd * 0.5
		foe.aim_override = {origin = o, dir = (pt - o).normalized(), point = pt, target = g.player}
		g.spells.cast(foe, Rules.normalize_spell({"name": "Ignis", "element": "fire", "colors": ["#ff6a1a", "#ffd23a"],
			"effects": [{"type": "explosion", "at": "aim", "radius": 4.0, "damage": 30, "knockback": 8}]}))
		foe.aim_override = {}
	var shots: Array = cur.shots
	if cur.get("shot_i", 0) < shots.size() and t >= float(shots[cur.get("shot_i", 0)]):
		var path := "%s_%s_%.2fs.png" % [prefix, cur.name, t]
		if DisplayServer.get_name() != "headless":
			root.get_viewport().get_texture().get_image().save_png(path)
		print("saved ", path, "  decoys %d mirrors %d summoned %d barriers %d" % [g.spells.kinds.decoys.size(), g.spells.kinds.mirrors.size(),
			g.spells.kinds.summoned.size(), g.spells.kinds.barriers.size()])
		shots_done += 1
		cur.shot_i = cur.get("shot_i", 0) + 1
	return false


func _pick_spot(g: Game) -> void:
	var dummies: Array = g.actors.filter(func(x: Actor) -> bool: return x.get("dummy") == true)
	var target: Vector3 = dummies[0].global_position if not dummies.is_empty() else g.player.global_position + Vector3(0, 0, -13)
	var away: Vector3 = g.player.global_position - target
	away.y = 0.0
	away = away.normalized() if away.length() > 0.5 else Vector3(0, 0, 1)
	var p := target + away * 13.0
	p.y = TD.height_at(p.x, p.z)
	var fwd := -away
	spot = {pos = p, yaw = atan2(away.x, away.z), fwd = fwd, side = away.cross(Vector3.UP).normalized(), target = target}


func _hold(g: Game) -> void:
	var pl: Player = g.player
	pl.global_position = spot.pos
	pl.velocity = Vector3.ZERO
	pl.yaw = spot.yaw
	pl.pitch = -0.05
	if stand_in and is_instance_valid(stand_in):
		stand_in.global_position = spot.pos
		stand_in.rotation.y = spot.yaw
		stand_in.animate(1.0 / 30.0, 0.0, true, true)


func _begin(g: Game, s: Dictionary) -> void:
	cur = s
	t = 0.0
	g.spells.clear()
	g.spells.kinds.stats = {}
	VfxLayers.clear_all()
	for f in g.actors.duplicate():
		if f is Enemy and not f.dummy:
			g.actors.erase(f)
			f.queue_free()
	var pl: Player = g.player
	pl.cooldowns.clear()
	pl.mana = pl.max_mana
	pl.hp = pl.max_hp
	pl.practice_immortal = true
	pl.fp_root().visible = false
	if pl.camera:
		pl.camera.current = false
	cam.current = true
	_hold(g)
	if stand_in == null and not (pl.get("body") is Rig):
		stand_in = Look.make_rig(Look.appearance(pl))
		main.add_child(stand_in)
		Look.finish_rig(stand_in, Look.appearance(pl))
		_hold(g)
	var fp: Vector3 = spot.pos + spot.fwd * 15.0 + spot.side * 2.0
	fp.y = g.spells.ground_at(fp.x, fp.z, fp.y + 5.0)
	foe = g.spawn_bot({pos = fp, tier = 1, kit = [], knight = false})
	foe.set_physics_process(false)
	foe.yaw = spot.yaw
	foe.rig.rotation.y = spot.yaw + PI
	var P: Vector3 = spot.pos
	var F: Vector3 = spot.fwd
	var S: Vector3 = spot.side
	var cp: Vector3
	var look: Vector3
	match s.cam:
		"front34":
			cp = P + F * 10.0 + S * 6.0 + Vector3(0, 2.4, 0)
			look = P + F * 3.0 + Vector3(0, 0.9, 0)
		"front":
			cp = P + F * 5.5 + S * 1.0 + Vector3(0, 1.6, 0)
			look = P + Vector3(0, 1.0, 0)
		"summon":
			cp = P + F * 2.0 - S * 3.5 + Vector3(0, 2.0, 0)
			look = P + F * 7.0 + Vector3(0, 0.9, 0)
		"wide":
			cp = P - F * 3.0 + S * 5.0 + Vector3(0, 3.0, 0)
			look = P + F * 5.0 + Vector3(0, 0.8, 0)
		"barrier":
			cp = P + F * 1.0 - S * 10.0 + Vector3(0, 3.0, 0)
			look = P + F * 2.5 + Vector3(0, 1.2, 0)
	cp.y = maxf(cp.y, TD.height_at(cp.x, cp.z) + 1.0)
	cam.look_at_from_position(cp, look, Vector3.UP)
	var sp: Dictionary = Rules.normalize_spell(s.spell)
	var o: Vector3 = P + Vector3(0, 1.5, 0)
	var pt: Vector3 = P + F * float(s.get("aim", 10.0))
	pt.y = g.spells.ground_at(pt.x, pt.z, pt.y + 2.0)
	var ctx := {caster = pl, spell = sp, team = pl.team, depth = 1, root = true, pos = o, dir = (pt - o).normalized(), point = pt,
		target = null, hit_actor = null}
	g.spells.run_list(sp.effects, ctx)
	print("SCENE %s" % s.name)
