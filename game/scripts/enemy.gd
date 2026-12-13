class_name Enemy
extends Actor
## Knights (melee), wizards (cast preset spells), the boss Archmage, training dummies and monsters
## (opts.creature: see Creatures for the kinds and the spawn options; CreatureAI is their brain).
## Same behavior as the web bots (public/js/bot.js) for knights and wizards.

const TABARDS := [["8c2f3a", "e8d070"], ["2f3f8c", "e0e0e0"], ["2f6b3a", "ffcc40"], ["4a2a5a", "ff7040"], ["6b5a2f", "d02030"]]
const ROBES := [["5a1d24", "ff5040"], ["1d4a24", "60ff70"], ["1d245a", "60a0ff"], ["3d1d5a", "d060ff"], ["5a3d1d", "ffc040"], ["16161f", "ff2bd6"]]
const SYL1 := ["Grim", "Mor", "Zal", "Fen", "Quib", "Bal", "Thra", "Nim", "Ozz", "Vor", "Dun", "Pel", "Ash", "Wick", "Gor"]
const SYL2 := ["ble", "zar", "dred", "wick", "nus", "gar", "thos", "mir", "bottom", "wort", "fizz", "rick", "dor", "kin"]
const TITLES := ["the Grey", "the Unwashed", "of the Bog", "the Loud", "the Damp", "Half-Beard", "the Mildly Cursed", "Spellsnort", "the Tall", "of Many Socks"]
const KN := ["Aldric", "Bertram", "Cedric", "Gawain", "Osric", "Roderick", "Tristan", "Wulfric", "Edmund", "Godfrey", "Leofric", "Percival"]
const KT := ["the Rusty", "of Greywatch", "the Bold", "Ironshins", "the Late", "of the Mud", "the Squeaky", "Dragonsnack", "the Stern", "Oathbreaker"]

var display_name := ""
var dummy := false
var boss := false
var knight := false
var tier := 0
var kit: Array = []
var rig: Rig
var plate: Label3D
var bar_bg: MeshInstance3D
var bar_fg: MeshInstance3D
var home := Vector3.ZERO
var scale_base := 1.0
var skill := 0.4
var attack_cd := 0.0
var windup := 0.0
var pending: Dictionary = {}
var cast_t := 2.0
var strafe := 1.0
var strafe_t := 1.5
var keep_range := 15.0
var los_t := 0.0
var has_los := true
var lost_t := 0.0
var stuck_t := 0.0
var dodge_t := 0.0
var dodge_dir := Vector3.ZERO
var avoid_t := 0.0
var avoid_ang := 0.0
var avoid_side := 1.0
var dead_t := 0.0
var remove_me := false
var ice: MeshInstance3D
var orb_color := Color.WHITE
var _landed := false
var net_id := 0
var net_opts := {}
var aim_override := {}
var pending_color := Color.WHITE
var target: Actor
var _target_t := 0.0
var _net_pos := Vector3.ZERO
var _net_vel := Vector3.ZERO
var _net_has := false
var _last_hit_dir := Vector3.ZERO
var _panic := false
var _panic_t := 0.0
var _panic_dir := Vector3.FORWARD
## Monsters: the kind (Creatures.KINDS) and its brain; null for knights, wizards and dummies.
var creature := ""
var elite := false
var ai: CreatureAI
## Pathfinding (Nav.follow): this walker's path, and the push away from walkers too close (Nav).
var route: Nav.Route
var sep := Vector3.ZERO
## CTF hook: where a capture-the-flag bot walks (ctf_bot.gd); INF = the normal wizard.
var ctf_goal := Vector3.INF


static func rname(a: Array) -> String:
	return a[randi() % a.size()]


func setup(opts: Dictionary) -> void:
	var ck := String(opts.get("creature", ""))
	if ck != "":
		if Creatures.has(ck):
			_setup_creature(opts)
			return
		opts.erase("creature")     # unknown kinds fall back to a knight
		opts.knight = true
	team = int(opts.get("team", 1))
	collision_layer = 2
	collision_mask = 1
	dummy = opts.get("dummy", false)
	boss = opts.get("boss", false)
	knight = opts.get("knight", false)
	tier = opts.get("tier", 0)
	for k in opts.get("kit", []):
		if Game.I.presets.has(k):
			kit.append(Game.I.presets[k])
	max_hp = 250.0 if dummy else (220.0 + tier * 30.0 if boss else (70.0 + tier * 18.0 if knight else 55.0 + tier * 12.0))
	hp = max_hp
	if boss:
		scale_base = 1.45
		radius = 0.6
	height = 1.8 * scale_base
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	var cs := CollisionShape3D.new()
	cs.shape = cap
	cs.position.y = height / 2.0
	add_child(cs)
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50.0)
	# look and name are chosen once (by the host in a network game) and kept in opts
	if knight:
		var li: int = opts.get("look", randi() % TABARDS.size())
		var t: Array = TABARDS[li % TABARDS.size()]
		rig = Rig.make("knight", Color(t[0]), Color(t[1]), "sword")
		orb_color = Color(t[1])
		display_name = opts.get("name", "Sir %s %s" % [rname(KN), rname(KT)])
		opts.look = li
	else:
		var li2: int = opts.get("look", randi() % ROBES.size())
		var r: Array = ["6b5a2f", "ffd060"] if dummy else ROBES[li2 % ROBES.size()]
		if boss:
			r = ["2a1a4a", "b0b0ff"]
		rig = Rig.make("dummy" if dummy else ("archmage" if boss else "wizard"), Color(r[0]), Color(r[1]), "" if dummy else "staff")
		orb_color = Color(r[1])
		display_name = opts.get("name", "Training Dummy" if dummy else ("Archmage " if boss else "") + rname(SYL1) + rname(SYL2) + " " + rname(TITLES))
		opts.look = li2
	opts.name = display_name
	net_opts = opts.duplicate()
	rig.scale = Vector3.ONE * scale_base
	add_child(rig)
	mana_regen = 10.0 + tier * 2.0
	skill = minf(0.9, 0.35 + tier * 0.1 + (0.2 if boss else 0.0))
	cast_t = randf_range(1.5, 3.0)
	strafe = 1.0 if randf() < 0.5 else -1.0
	keep_range = randf_range(11.0, 20.0)
	avoid_side = 1.0 if randf() < 0.5 else -1.0
	_make_plate()


## A monster: body, stats and brain from Creatures.DATA (see Creatures for the options).
func _setup_creature(opts: Dictionary) -> void:
	creature = opts.creature
	var d := Creatures.info(creature)
	team = int(opts.get("team", 1))
	collision_layer = 2
	collision_mask = 1
	tier = int(opts.get("tier", 0))
	elite = opts.get("elite", false)
	var big: bool = opts.get("boss", false) and not d.get("boss", false)
	boss = d.get("boss", false) or big
	var extra := (1.22 if elite else 1.0) * (1.45 if big else 1.0)
	if creature == "slime":
		if not opts.has("variant") or not Creatures.SLIME.has(opts.variant):
			opts.variant = Creatures.SLIME.keys()[randi() % Creatures.SLIME.size()]
		extra *= [1.0, 0.66, 0.44][clampi(int(opts.get("size", 0)), 0, 2)]
	scale_base = float(d.get("scale", 1.0)) * extra
	radius = float(d.get("radius", 0.42)) * extra
	height = float(d.get("height", 1.8)) * scale_base
	# below the terrain (a dungeon) there is no terrain floor, water or play-area limit
	var p: Vector3 = opts.pos
	outdoor = not opts.get("indoor", false) and p.y > TD.height_at(p.x, p.z) - 4.0
	opts.indoor = not outdoor
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = maxf(height, radius * 2.0 + 0.02)
	var cs := CollisionShape3D.new()
	cs.shape = cap
	cs.position.y = cap.height / 2.0
	add_child(cs)
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50.0)
	var tint := Color.WHITE
	var trim := Color.WHITE
	if creature == "slime":
		var sc: Array = Creatures.SLIME[opts.variant]
		tint = sc[0]
		trim = sc[1]
	elif elite or boss:
		trim = Color("ff5030")
	if d.body == "archivist":
		rig = ArchivistRig.new()   # BOSS
	elif CreatureRig.BODIES.has(d.body):
		rig = CreatureRig.make_body(d.body, tint, trim)
		(rig as CreatureRig).spec = {kind = creature, elite = elite, boss = boss}
	else:
		rig = Rig.make(d.body, tint, trim, String(d.get("weapon", "")))
	rig.loco_scale = scale_base
	orb_color = Color(Creatures.ORB.get(creature, "c8c0b0"))
	var nm := String(d.name)
	if elite:
		nm = "Dread " + nm
	if big:
		nm = "Elder " + nm
	if creature == "slime":
		nm = {"green": "Bog", "blue": "Frost", "red": "Ember", "purple": "Hex"}.get(opts.variant, "") + " " + nm
	display_name = String(opts.get("name", nm))
	opts.name = display_name
	net_opts = opts.duplicate()
	rig.scale = Vector3.ONE * scale_base
	add_child(rig)
	ai = ArchivistAI.new() if d.ai == "archivist" else CreatureAI.new()   # BOSS
	ai.setup(self, opts)
	avoid_side = 1.0 if randf() < 0.5 else -1.0
	_make_plate()
	if team != 1:
		plate.modulate = Color("a0ffa0")
	elif elite:
		plate.modulate = Color("ffd070")


func _make_plate() -> void:
	plate = Label3D.new()
	plate.text = display_name
	plate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	plate.no_depth_test = false
	plate.fixed_size = false
	plate.pixel_size = 0.004
	plate.font_size = 40
	plate.outline_size = 10
	plate.modulate = Color("ff9a40") if boss else (Color("e0d0a0") if dummy else Color(1, 1, 1, 0.95))
	plate.position.y = height + 0.75
	add_child(plate)
	for i in 2:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(1.0, 0.08)
		mi.mesh = q
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
		m.no_depth_test = true
		m.albedo_color = Color(0.1, 0.1, 0.1, 0.8) if i == 0 else Color(0.85, 0.15, 0.12)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.render_priority = i
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position.y = height + 0.5
		add_child(mi)
		if i == 0:
			bar_bg = mi
		else:
			bar_fg = mi


func hand_pos() -> Vector3:
	return rig.tip_pos() if rig else center()


## The nearest living foe it can see: players, their summoned creatures, decoys (SpellKinds).
## Creatures use their own brain (CreatureAI), which asks SpellKinds about decoys and invisibility.
func pick_target() -> Actor:
	if ai:
		return ai.pick_target()
	return Game.I.spells.kinds.ai_pick_target(self)


func net_target(pos: Vector3, y: float, vel: Vector3) -> void:
	_net_pos = pos
	_net_vel = vel
	yaw = y
	if not _net_has:
		global_position = pos
		_net_has = true


func get_aim(_max_d := 200.0) -> Dictionary:
	if not aim_override.is_empty():
		return aim_override
	var tgt: Actor = target if target and is_instance_valid(target) else Game.I.player
	var origin := hand_pos()
	var tc := tgt.center()
	var first := {}
	if not pending.is_empty():
		for e in pending.get("effects", []):
			if e.get("type", "") == "projectile":
				first = e
				break
	var dist := origin.distance_to(tc)
	var lead := 0.0
	if not first.is_empty():
		lead = dist / float(first.get("speed", 30.0)) * skill
	var point := tc + Vector3(tgt.velocity.x, tgt.velocity.y * 0.3, tgt.velocity.z) * lead
	var err := (1.0 - skill) * 0.09 * dist + 0.3
	if statuses.has("blind"):
		err *= 4.0
	point += Vector3(randf_range(-err, err), randf_range(-err, err) * 0.5, randf_range(-err, err))
	if not first.is_empty() and float(first.get("gravity", 0.0)) > 0.0:
		point.y += float(first.gravity) * dist * dist * 0.012
	return {origin = origin, dir = (point - origin).normalized(), point = point, target = tgt}


func _pick_spell() -> Dictionary:
	var hurt := hp < max_hp * 0.45
	var options := kit.filter(func(s: Dictionary) -> bool: return not cooldowns.has(s.name) and float(s.manaCost) <= mana)
	if options.is_empty():
		return {}
	var defs: Array = Game.I.defensive_names
	var def := options.filter(func(s: Dictionary) -> bool: return defs.has(s.name))
	if hurt and not def.is_empty() and randf() < 0.6:
		return def[randi() % def.size()]
	var off := options.filter(func(s: Dictionary) -> bool: return not defs.has(s.name))
	var pool := off if not off.is_empty() else options
	return pool[randi() % pool.size()]


## Is the way 1.6 m ahead blocked by a wall, a cliff or deep water?
func _blocked_at(d: Vector3) -> bool:
	var p := global_position
	var ahead := 1.6 + maxf(0.0, radius - 0.45)
	var x := p.x + d.x * ahead
	var z := p.z + d.z * ahead
	var sp: Spells = Game.I.spells
	var eye_h := clampf(height * 0.5, 0.3, 0.9)
	if not outdoor:
		# dungeons: walls and pits
		var gi := sp.ground_at(x, z, p.y + eye_h)
		if gi - p.y > 0.9 or gi < p.y - 2.5:
			return true
		return not sp.ray(p + Vector3(0, eye_h, 0), Vector3(x, p.y + eye_h, z) + d * radius).is_empty()
	if absf(x) > TD.PLAY_HALF - 3.0 or absf(z) > TD.PLAY_HALF - 3.0:
		return true
	var gh := sp.ground_at(x, z, p.y + 0.9)
	if gh - p.y > 0.9:
		return true
	if TD.height_at(x, z) < TD.WATER_Y - 0.6 and not swimming and gh < TD.WATER_Y:
		return true
	var h := sp.ray(p + Vector3(0, eye_h, 0), Vector3(x, p.y + eye_h, z) + d * radius)
	return not h.is_empty()


func _steer(wish: Vector3, dt: float) -> Vector3:
	var len := wish.length()
	if len < 1e-3:
		return wish
	var dir := wish / len
	if avoid_t > 0.0:
		avoid_t -= dt
		var d := dir.rotated(Vector3.UP, avoid_ang)
		if not _blocked_at(d):
			return d * len
	if not _blocked_at(dir):
		return wish
	for ang in [0.6, 1.2, 1.8, 2.4]:
		for sgn in [avoid_side, -avoid_side]:
			var d := dir.rotated(Vector3.UP, ang * sgn)
			if not _blocked_at(d):
				avoid_ang = ang * sgn
				avoid_side = sgn
				avoid_t = 0.7
				return d * len
	return wish


## Walk toward dest along a navigation path (Nav.follow): the wish velocity, or Vector3.INF when there
## is no navigation mesh here yet (then the caller steers straight, the old way).
func nav_wish(dest: Vector3, spd: float, dt: float, jump_v := 0.0) -> Vector3:
	var nv: Nav = Game.I.nav
	if nv == null:
		return Vector3.INF
	if route == null:
		route = Nav.Route.new()
	return nv.follow(self, route, dest, spd, dt, jump_v)


## Is it walking a path and getting somewhere (then it is not lost, even out of sight)?
func nav_progressing() -> bool:
	return route != null and route.progressing(Game.I.time)


func _update_knight(dt: float, dist: float, to_p: Vector3) -> Vector3:
	var player: Actor = target
	var wish := Vector3.ZERO
	if windup > 0.0:
		windup -= dt
		if windup <= 0.0:
			var dy := absf(player.global_position.y - global_position.y)
			if player.alive and dist < 3.1 and dy < 2.0 and forward().dot(to_p) > 0.4:
				player.take_damage(8.0 + tier * 2.0 + (8.0 if boss else 0.0), self, Color("ff6060"))
				player.knockback(to_p, 9.0)
				Game.I.audio.play("clang", player.center())
			else:
				Game.I.audio.play("swing", center())
			rig.swing = 1.0
			attack_cd = (0.55 if rig.combo == 0 and randf() < 0.6 else 1.35) - tier * 0.1
		return wish
	attack_cd -= dt
	if dist > 2.1:
		wish = to_p
	else:
		strafe_t -= dt
		if strafe_t <= 0.0:
			strafe *= -1.0
			strafe_t = randf_range(0.8, 2.0)
		wish = Vector3(-to_p.z, 0, to_p.x) * strafe * 0.4
	if dist < 2.7 and attack_cd <= 0.0 and can_act():
		windup = 0.5 - tier * 0.04
		rig.combo = 1 - rig.combo if attack_cd > -0.5 else 0
		Game.I.audio.sfx("blade", center(), 0.35, 1.1)
		Game.I.audio.voice("grunt", center(), 0.8)
		if randf() < 0.3:
			Game.I.audio.shout(["Have at thee!", "For the king!", "Yield, sorcerer!", "Huzzah!"][randi() % 4], center())
	return wish


func tick(dt: float) -> void:
	if ai:
		ai.tick(dt)
		return
	if not alive:
		dead_t += dt
		if not _landed and dead_t > (0.6 if dummy else 0.95):
			_landed = true
			var at := rig.global_position - rig.global_transform.basis.z.normalized() * rig.fall_sign * 0.9
			Game.I.vfx.burst(at + Vector3(0, 0.2, 0), 10, Color("8a7a66"), Color("6a5d50"), 2.5, 1.2, 1.2, Vector3.UP, 1.0,
				{additive = false, spread = 1.2})
			Game.I.audio.body_fall(at, knight)
		if dead_t > 2.4 and randf() < 0.5:
			# the spirit leaves as the body sinks
			Game.I.vfx.glow(global_position + Vector3(randf_range(-0.6, 0.6), 0.3, randf_range(-0.6, 0.6)), Vector3(0, 2.0, 0), orb_color, 0.25, 1.0, 0.5)
		if dead_t > 4.2:
			remove_me = true
		rig.animate(dt, 0.0, false, true)
		return
	if Game.I.mp.puppet():
		_puppet_tick(dt)
		return
	update_common(dt)
	if not alive:
		return
	_target_t -= dt
	if _target_t <= 0.0 or target == null or not is_instance_valid(target) or not target.alive:
		_target_t = 0.5
		target = pick_target()
	var player: Actor = target
	var to_p := Vector3(player.global_position.x - global_position.x, 0, player.global_position.z - global_position.z)
	var dist := to_p.length()
	to_p = to_p / maxf(dist, 0.001)
	var wish := Vector3.ZERO
	var down := rig.is_down()
	var active := not dummy and player.alive and player.team != team and can_act() and not down and not _panic
	if _panic and can_act() and not down:
		# on fire: run about wildly until the flames die
		_panic_t -= dt
		if _panic_t <= 0.0:
			_panic_t = randf_range(0.5, 1.1)
			var a := randf() * TAU
			_panic_dir = Vector3(sin(a), 0, cos(a))
		wish = _steer(_panic_dir * 6.2 * speed_mul(), dt)
		yaw += wrapf(atan2(-_panic_dir.x, -_panic_dir.z) - yaw, -PI, PI) * minf(1.0, dt * 6.0)
	if active:
		los_t -= dt
		if los_t <= 0.0:
			los_t = 0.3
			has_los = Game.I.spells.line_of_sight(eye(), player.center())
		var hs0 := Vector2(velocity.x, velocity.z).length()
		if nav_progressing() and hs0 > 1.0:
			lost_t = maxf(0.0, lost_t - dt)   # out of sight, but on its way along a path
		elif not has_los or (knight and dist > 3.0 and hs0 < 1.0):
			lost_t += dt
		else:
			lost_t = maxf(0.0, lost_t - dt * 2.0)
		if lost_t > (5.0 if knight else 7.0):
			lost_t = 0.0
			Game.I.relocate(self)
	if knight and active:
		wish = _update_knight(dt, dist, to_p)
		if wish.length_squared() > 0.0:
			var spd := 6.0 * speed_mul() * (0.3 if windup > 0.0 else 1.0)
			var nw := nav_wish(player.global_position, spd, dt, 8.2) if dist > 2.1 and windup <= 0.0 and ctf_goal == Vector3.INF else Vector3.INF   # CTF hook
			if nw != Vector3.INF:
				wish = nw
			else:
				wish = _steer(wish.normalized() * spd + sep * spd * 0.5, dt)
		var hs := Vector2(velocity.x, velocity.z).length()
		stuck_t = stuck_t + dt if hs < 1.0 and wish.length_squared() > 1.0 else 0.0
		if stuck_t > 0.5 and is_on_floor():
			velocity.y = 8.2
			stuck_t = 0.0
			avoid_side *= -1.0
	elif active:
		strafe_t -= dt
		if strafe_t <= 0.0:
			strafe *= -1.0
			strafe_t = randf_range(0.8, 2.6)
		var side := Vector3(-to_p.z, 0, to_p.x) * strafe
		# out of sight or out of range: walk a path toward the foe (to see it again)
		var chase := not has_los or dist > keep_range + 4.0
		if not has_los:
			wish = to_p + side * 0.6
		elif dist > keep_range + 4.0:
			wish = to_p + side * 0.4
		elif dist < keep_range - 5.0:
			wish = -to_p + side * 0.6
		else:
			wish = side
		dodge_t -= dt
		if dodge_t <= 0.0:
			dodge_t = 0.2
			for p in Game.I.spells.projectiles:
				if p.team == team:
					continue
				var rel: Vector3 = center() - p.pos
				var d := rel.length()
				if d > 9.0 or d < 0.5:
					continue
				var v: Vector3 = p.vel.normalized()
				if rel.dot(v) / d < 0.85:
					continue
				if randf() < skill * 0.8:
					dodge_dir = Vector3(-v.z, 0, v.x) * (1.0 if randf() < 0.5 else -1.0)
					dodge_t = 0.5
					if randf() < 0.3 and is_on_floor():
						velocity.y = 8.0
				break
		if dodge_t > 0.25 and dodge_dir.length_squared() > 0.0:
			wish = dodge_dir
		else:
			dodge_dir = Vector3.ZERO
		if wish.length_squared() > 0.0:
			wish = wish.normalized() * 5.2 * speed_mul() * (0.85 if boss else 1.0)
		if wish.length_squared() > 0.0 and dodge_t <= 0.25:
			var nw := nav_wish(player.global_position, 5.2 * speed_mul() * (0.85 if boss else 1.0), dt, 8.2) if chase and ctf_goal == Vector3.INF else Vector3.INF   # CTF hook: one route (to ctf_goal)
			if nw != Vector3.INF:
				wish = nw
			else:
				wish = _steer(wish + sep * 2.5, dt)
		var hs := Vector2(velocity.x, velocity.z).length()
		stuck_t = stuck_t + dt if hs < 1.0 and wish.length_squared() > 1.0 else 0.0
		if (stuck_t > 0.4 or randf() < 0.002) and is_on_floor():
			velocity.y = 8.2
			stuck_t = 0.0
		# casting
		if windup > 0.0:
			windup -= dt
			if windup <= 0.0 and not pending.is_empty():
				var s := pending
				if float(s.manaCost) <= mana and can_act():
					mana -= float(s.manaCost)
					cooldowns[s.name] = float(s.cooldown) + 1.0
					aim_override = get_aim()
					Game.I.mp.send_enemy_cast(self, s, aim_override)
					Game.I.spells.cast(self, s)
					aim_override = {}
				pending = {}
				plate.text = display_name
		else:
			cast_t -= dt
			if cast_t <= 0.0 and has_los and dist < 45.0:
				var s := _pick_spell()
				if not s.is_empty():
					pending = s
					windup = 0.45 if boss else 0.75 - tier * 0.05
					CastAnim.on_cast(self, s, windup)   # CASTFX hook: the wind-up of the spell's cast animation
					var c0 := Color(s.colors[0]) if s.has("colors") else orb_color
					var c1 := Color(s.colors[1]) if s.has("colors") and s.colors.size() > 1 else Color.WHITE
					Game.I.spells.fx.runes(global_position, 1.3 * scale_base, c0, c1, windup + 0.35, true, Vector3.UP, 5.0, 2.0)
					Game.I.audio.sfx("charge", center(), 0.45)
					Game.I.audio.voice("whisper" if randf() < 0.6 else "chant", center(), 0.7)
					plate.text = display_name + "\n« " + s.name + " »"
					if dist < 30.0:
						Game.I.audio.shout(s.name, center())
				cast_t = randf_range(1.4, 3.2) / (1.0 + tier * 0.15) * (0.7 if boss else 1.0)
	elif dummy and home != Vector3.ZERO:
		var back := home - global_position
		back.y = 0.0
		if back.length() > 0.5:
			wish = back.normalized() * 2.0
	if ctf_goal != Vector3.INF:
		wish = _ctf_walk(dt, wish, down)   # CTF hook
	integrate(dt, wish if wish.length_squared() > 0.0 else Vector3.INF, 40.0)
	if not dummy and player.alive and can_act() and not down and not _panic:
		var target_yaw := atan2(-to_p.x, -to_p.z)
		yaw += wrapf(target_yaw - yaw, -PI, PI) * minf(1.0, dt * 8.0)
	if ctf_goal != Vector3.INF and (not has_los or not player.alive) and Vector2(velocity.x, velocity.z).length() > 0.5:
		yaw += wrapf(atan2(-velocity.x, -velocity.z) - yaw, -PI, PI) * minf(1.0, dt * 8.0)   # CTF hook: face the way
	_animate(dt)


## CTF hook: walk a path to ctf_goal (the wizard still casts at its foe on the way). Never "lost"
## (Game.relocate would teleport it, and a teleport must not carry a flag).
func _ctf_walk(dt: float, wish: Vector3, down: bool) -> Vector3:
	lost_t = 0.0
	if dummy or not can_act() or down or _panic or dodge_t > 0.25:
		return wish
	var spd := 5.2 * speed_mul()
	if Vector2(ctf_goal.x - global_position.x, ctf_goal.z - global_position.z).length() < 0.6:
		return Vector3.ZERO
	var nw := nav_wish(ctf_goal, spd, dt, 8.2)
	if nw != Vector3.INF:
		return nw
	var d := ctf_goal - global_position
	d.y = 0.0
	return _steer(d.normalized() * spd, dt)


## In a joined game the host runs this enemy; here it only follows the host's state.
func _puppet_tick(dt: float) -> void:
	update_common(dt)
	var want := _net_pos + _net_vel * 0.05
	global_position = global_position.lerp(want, minf(1.0, dt * 12.0))
	if global_position.distance_to(want) > 6.0:
		global_position = want
	velocity = _net_vel
	rig.rotation.y = yaw
	rig.scale = Vector3.ONE * scale_base * size_scale
	rig.windup = windup if windup > 0.0 else 0.0
	rig.animate(dt, Vector2(_net_vel.x, _net_vel.z).length(), can_act(), absf(_net_vel.y) < 1.5)
	if windup > 0.0 and not knight:
		var tip := hand_pos()
		var d := Vfx.rand_dir()
		Game.I.vfx.glow(tip + d * 0.9, -d * 2.6, pending_color, 0.16, 0.33, 0.2)
	var f := clampf(hp / max_hp, 0.0, 1.0)
	bar_fg.scale.x = maxf(0.001, f)
	(bar_fg.mesh as QuadMesh).center_offset = Vector3(-(1.0 - f) * 0.5 / maxf(f, 0.001), 0, 0)
	plate.text = display_name + ("  ◈%d" % int(shield) if shield > 0.0 else "")


func _animate(dt: float) -> void:
	rig.rotation.y = yaw
	rig.look_at_point = target.eye() if target and is_instance_valid(target) and target.alive and not dummy else Vector3.INF
	rig.scale = Vector3.ONE * scale_base * size_scale
	rig.windup = windup if (not pending.is_empty() or knight) else 0.0
	rig.animate(dt, Vector2(velocity.x, velocity.z).length(), can_act(), is_on_floor())
	if windup > 0.0 and not knight and not pending.is_empty():
		# motes spiral into the staff tip
		var tip := hand_pos()
		for i in 2:
			var d := Vfx.rand_dir()
			Game.I.vfx.glow(tip + d * 0.9, -d * 2.6, Color(pending.colors[0]), 0.16, 0.33, 0.2)
		if randf() < 0.3:
			Game.I.vfx.puff(tip, Color(pending.colors[0]), 0.4, 0.25)
	var f := clampf(hp / max_hp, 0.0, 1.0)
	bar_fg.scale.x = maxf(0.001, f)
	(bar_fg.mesh as QuadMesh).center_offset = Vector3(-(1.0 - f) * 0.5 / maxf(f, 0.001), 0, 0)
	var sh := "  ◈%d" % int(shield) if shield > 0.0 else ""
	var st := ""
	for k in statuses:
		st += " " + k
	if pending.is_empty():
		plate.text = display_name + sh + st
	plate.position.y = height * size_scale + 0.75
	bar_bg.position.y = height * size_scale + 0.5
	bar_fg.position.y = bar_bg.position.y


## Health bar, name plate (shield and statuses) and their height (monsters call this every frame).
func _update_bars() -> void:
	var f := clampf(hp / max_hp, 0.0, 1.0)
	bar_fg.scale.x = maxf(0.001, f)
	(bar_fg.mesh as QuadMesh).center_offset = Vector3(-(1.0 - f) * 0.5 / maxf(f, 0.001), 0, 0)
	var txt := display_name + ("  ◈%d" % int(shield) if shield > 0.0 else "")
	for k in statuses:
		txt += " " + k
	if plate.text != txt:
		plate.text = txt
	var top := height * size_scale
	plate.position.y = top + 0.75
	bar_bg.position.y = top + 0.5
	bar_fg.position.y = bar_bg.position.y


func _on_status(t: String) -> void:
	if ai:
		ai.on_status(t)
		return
	if t == "freeze":
		Game.I.audio.play("freeze", center())
	if t == "burn" and not boss and not dummy and randf() < 0.65:
		_panic = true
		_panic_t = 0.0
		if not pending.is_empty():
			pending = {}
			windup = 0.0
		if randf() < 0.4:
			Game.I.audio.shout(["Aaargh!", "I'm on fire!", "Hot, hot, hot!"][randi() % 3], center())
	if (t == "stun" or t == "freeze") and not pending.is_empty():
		pending = {}
		windup = 0.0


func _on_status_end(t: String) -> void:
	if t == "burn":
		_panic = false


func _on_hurt(_dealt: float, source: Actor) -> void:
	if ai:
		ai.on_hurt(_dealt, source)
		return
	Game.I.audio.play("hurt", center(), 0.6)
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = global_position - source.global_position
	rig.hit(dir)


func _on_death(_source: Actor) -> void:
	if ai:
		rig.dead_t = 0.0
		plate.visible = false
		bar_bg.visible = false
		bar_fg.visible = false
		collision_layer = 0
		if ai.on_death(_source):
			Game.I.on_enemy_death(self)
		return
	Game.I.audio.voice("death", center())
	rig.dead_t = 0.0
	plate.visible = false
	bar_bg.visible = false
	bar_fg.visible = false
	collision_layer = 0
	Game.I.vfx.burst(center(), 30, orb_color, Color.WHITE, 4.0, 0.7, 0.8)
	Game.I.vfx.shockwave(center(), orb_color, 2.0, 0.3, 0.03)
	Game.I.on_enemy_death(self)
