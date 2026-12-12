class_name Player
extends Actor
## First-person player: movement, weapon in the right hand, spellbook in the left hand.

const WALK := 6.5
const SPRINT := 10.0
const JUMP := 8.2

var camera: Camera3D
var pitch := 0.0
var weapon := {type = "staff", enchant = null}
var practice_immortal := false
var attack_cd := 0.0
var swing_t := -1.0          # time since the attack started, -1 = idle
var _struck := false
var recoil := 0.0
var bob := 0.0
var book_flash := 0.0
var weave_color := Color(0, 0, 0, 0)
var fov_kick := 0.0           # degrees added to the view (blink, big blasts)
var cast_anim := 0.0          # 1 at the moment of a cast, falls to 0
var land_dip := 0.0
var _air_vy := 0.0
var _was_floor := true
var _step_t := 0.0
var _fp: Node3D               # camera-space rig
var _r_pivot: Node3D
var _l_pivot: Node3D
var _weapon_node: Node3D
var _weapon_light: OmniLight3D
var _page_left: Label3D
var _page_right: Label3D
var _book_light: OmniLight3D
var _grip_r := Transform3D()
var _grip_l := Transform3D()


func _ready() -> void:
	team = 0
	collision_layer = 2
	collision_mask = 1
	height = 1.8
	radius = 0.4
	max_hp = 100.0
	hp = 100.0
	floor_snap_length = 0.5
	floor_max_angle = deg_to_rad(50.0)
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	var cs := CollisionShape3D.new()
	cs.shape = cap
	cs.position.y = height / 2.0
	add_child(cs)
	camera = Camera3D.new()
	camera.fov = 78.0
	camera.near = 0.03
	camera.far = 900.0
	camera.position.y = height * 0.92
	add_child(camera)
	_build_fp()


# ---------------------------------------------------------------- first-person view
func _build_fp() -> void:
	_fp = Node3D.new()
	camera.add_child(_fp)
	var knight := Mats.model("res://assets/models/knight.glb", {})
	_r_pivot = Node3D.new()
	_l_pivot = Node3D.new()
	_fp.add_child(_r_pivot)
	_fp.add_child(_l_pivot)
	for side in ["r", "l"]:
		var arm: Node3D = knight.find_child("lower_arm_" + side, true, false)
		var hand: Node3D = arm.find_child("hand_" + side, true, false)
		var grip: Node3D = hand.find_child("grip_" + side, true, false)
		# bend the wrist so the forearm comes from below the view and the weapon points up
		hand.transform = Transform3D(Basis(Vector3.RIGHT, -0.95), hand.transform.origin)
		var rel := hand.transform * grip.transform
		arm.get_parent().remove_child(arm)
		arm.owner = null
		var pivot := _r_pivot if side == "r" else _l_pivot
		pivot.add_child(arm)
		# place the forearm so its grip sits on the pivot
		arm.transform = rel.affine_inverse()
		if side == "r":
			_grip_r = rel
		else:
			_grip_l = rel
	knight.free()
	for mi in _fp.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_book()
	set_weapon(weapon)


func _build_book() -> void:
	var book := Node3D.new()
	_l_pivot.add_child(book)
	# held open in the left hand, pages toward the camera
	book.position = Vector3(0.0, 0.07, 0.02)
	book.rotation = Vector3(PI / 2.0 - 0.55, 0, 0)
	var leather: Material = Mats.get_mat("leather")
	var paper := Mats.plain(Color(0.93, 0.88, 0.74), 0.9)
	for s in [-1.0, 1.0]:
		var cover := MeshInstance3D.new()
		var cb := BoxMesh.new()
		cb.size = Vector3(0.17, 0.012, 0.24)
		cover.mesh = cb
		cover.material_override = leather
		cover.position = Vector3(s * 0.088, -0.01, 0)
		cover.rotation.z = -s * 0.12
		book.add_child(cover)
		var pages := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.16, 0.02, 0.225)
		pages.mesh = pb
		pages.material_override = paper
		pages.position = Vector3(s * 0.085, 0.006, 0)
		pages.rotation.z = -s * 0.12
		book.add_child(pages)
		var lbl := Label3D.new()
		lbl.pixel_size = 0.00028
		lbl.font_size = 40
		lbl.modulate = Color(0.25, 0.14, 0.06)
		lbl.outline_size = 0
		lbl.width = 520
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.double_sided = false
		lbl.position = Vector3(s * 0.085, 0.0175 + 0.01 * (0.12 * s), 0)
		lbl.rotation = Vector3(-PI / 2.0, 0, -s * 0.12)
		lbl.shaded = true
		book.add_child(lbl)
		if s < 0.0:
			_page_left = lbl
		else:
			_page_right = lbl
	_book_light = OmniLight3D.new()
	_book_light.light_energy = 0.0
	_book_light.omni_range = 1.2
	_book_light.position = Vector3(0, 0.15, 0)
	book.add_child(_book_light)
	write_page({}, 0)


func write_page(spell: Dictionary, count: int) -> void:
	if spell.is_empty():
		_page_left.text = "Spellbook\n\nHold V and speak.\nEvery spell you forge is written here."
		_page_right.text = ""
		return
	_page_left.text = "Page %d\n\n%s\n\n%s" % [count, spell.get("name", ""), spell.get("flavor", "")]
	var lines := "%s\n\nMana %d\nCooldown %.1fs\nPower %d\n\n" % [String(spell.get("element", "")).capitalize(), spell.get("manaCost", 0), spell.get("cooldown", 0), spell.get("power", 0)]
	for e in spell.get("effects", []):
		lines += "• " + String(e.get("type", "")) + "\n"
	_page_right.text = lines


func set_weapon(w: Dictionary) -> void:
	weapon = w
	if _weapon_node:
		_weapon_node.queue_free()
	_weapon_node = Weapons.model(w.type)
	_r_pivot.add_child(_weapon_node)
	if w.type == "bow":
		_weapon_node.rotation = Vector3(0, PI / 2.0, 0)
	_weapon_light = OmniLight3D.new()
	_weapon_light.omni_range = 1.5
	_weapon_light.light_energy = 0.0
	_weapon_light.position = Vector3(0, Weapons.tip_len(w.type), 0)
	_weapon_node.add_child(_weapon_light)
	for mi in _weapon_node.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_apply_enchant_look()


func set_enchant(en: Dictionary) -> void:
	weapon.enchant = en
	_apply_enchant_look()


func _apply_enchant_look() -> void:
	var en = weapon.get("enchant")
	if en is Dictionary:
		_weapon_light.light_color = Color(en.colors[0])
		_weapon_light.light_energy = 1.2
	else:
		_weapon_light.light_energy = 0.0


func tip_pos() -> Vector3:
	return _weapon_node.global_transform * Vector3(0, Weapons.tip_len(weapon.type), 0) if _weapon_node else eye()


func hand_pos() -> Vector3:
	return _l_pivot.global_position + Vector3(0, 0.1, 0) if _l_pivot else eye()


func forward() -> Vector3:
	return -camera.global_transform.basis.z


func get_aim(max_d := 200.0) -> Dictionary:
	var origin := camera.global_position
	var dir := forward()
	var h := Game.I.spells.ray(origin, origin + dir * max_d)
	var point: Vector3 = origin + dir * max_d if h.is_empty() else h.position
	var target: Actor = null
	var best := 0.985
	for a in Game.I.actors:
		if a == self or not a.alive or a.team == team:
			continue
		var to: Vector3 = a.center() - origin
		var d := to.length()
		if d > max_d:
			continue
		var dot := to.normalized().dot(dir)
		if dot > best:
			best = dot
			target = a
	var hand := hand_pos() + dir * 0.3
	return {origin = hand, dir = (point - hand).normalized() if point.distance_to(hand) > 2.0 else dir, point = point, target = target, fwd = dir}


func look(dx: float, dy: float, sens: float) -> void:
	yaw -= dx * 0.0022 * sens
	pitch = clampf(pitch - dy * 0.0022 * sens, -1.5, 1.5)


func reset(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	hp = max_hp
	mana = max_mana
	alive = true
	statuses.clear()
	buffs.clear()
	cooldowns.clear()
	shield = 0.0
	shield_time = 0.0
	size_scale = 1.0
	swing_t = -1.0
	yaw = 0.0
	pitch = 0.0


# ---------------------------------------------------------------- combat
func attack() -> void:
	if not alive or not can_act() or attack_cd > 0.0 or swing_t >= 0.0:
		return
	var d: Dictionary = Weapons.DATA[weapon.type]
	var speed := 1.0 + buff("speed") * 0.5
	attack_cd = float(d.cooldown) / speed
	swing_t = 0.0
	_struck = false
	Game.I.audio.play("bow_draw" if d.kind == "bow" else "swing", eye(), 0.7)


func _strike() -> void:
	var g: Game = Game.I
	var d: Dictionary = Weapons.DATA[weapon.type]
	var ench = weapon.get("enchant")
	var aim := get_aim(90.0)
	var spell: Dictionary = ench if ench is Dictionary else {name = "Strike", colors = ["#ffffff", "#ffd080"], effects = []}
	if ench is Dictionary and not ench.get("onSwing", []).is_empty():
		var cost := float(ench.get("swingMana", 0))
		if mana >= cost:
			mana -= cost
			var tip := tip_pos()
			g.spells.run_list(ench.onSwing, {caster = self, spell = spell, team = team, depth = 1, root = false,
				pos = tip, dir = (aim.point - tip).normalized(), point = aim.point, target = aim.target, hit_actor = null})
		else:
			g.ui.ptt("bad", "Not enough mana for the enchantment")
	var dmg := float(d.damage) + (float(ench.get("bonusDamage", 0)) if ench is Dictionary else 0.0)
	if d.kind == "bow":
		var origin := tip_pos()
		var dir: Vector3 = aim.point - origin
		if dir.length() < 3.0 or dir.dot(aim.fwd) < 0.0:
			dir = aim.fwd
		dir = dir.normalized()
		var e := Weapons.ARROW.duplicate()
		e.damage = dmg
		e.knockback = float(d.knockback)
		e.onHit = ench.get("onHit", []) if ench is Dictionary else []
		if ench is Dictionary:
			e.color = ench.colors[0]
			e.trail = true
			e.plain = false
			e.size = 0.35
		g.spells.add_projectile(e, {caster = self, spell = spell, team = team, depth = 1, root = false, pos = origin, dir = dir,
			point = aim.point, target = aim.target, hit_actor = null}, origin, dir)
		g.audio.play("bow", origin)
		return
	var e2 := eye()
	var fwd := forward()
	var flat := Vector3(fwd.x, 0, fwd.z).normalized()
	var cos_arc := cos(deg_to_rad(float(d.arc) / 2.0))
	var hits := 0
	var c1 := Color(ench.colors[0]) if ench is Dictionary else Color("fff3d0")
	var c2 := Color(ench.colors[1]) if ench is Dictionary else Color("ff4030")
	for a in g.actors:
		if not a.alive or a.team == team:
			continue
		var c: Vector3 = a.center()
		var to := Vector3(c.x - e2.x, 0, c.z - e2.z)
		var hd := to.length()
		if hd - a.radius * a.size_scale > float(d.reach):
			continue
		if absf(c.y - (e2.y - 0.4)) > 1.6 + a.height * a.size_scale * 0.5:
			continue
		if hd > 0.6 and (to / hd).dot(flat) < cos_arc:
			continue
		if not g.spells.line_of_sight(e2, c):
			continue
		hits += 1
		var point: Vector3 = Vector3(a.global_position.x, minf(c.y + 0.2, e2.y - 0.2), a.global_position.z) - flat * a.radius * 0.8
		a.take_damage(dmg, self, c1)
		a.knockback(flat, float(d.knockback))
		g.vfx.burst(point, 14, c1, c2, 5.0, 0.5, 0.3, flat, 0.8)
		if ench is Dictionary and not ench.get("onHit", []).is_empty():
			g.spells.run_list(ench.onHit, {caster = self, spell = spell, team = team, depth = 1, root = false, pos = point,
				dir = flat, point = point, target = a, hit_actor = a})
	if hits > 0:
		g.audio.play("clang" if d.style != "chop" else "chop", e2)
		g.vfx.shake = minf(1.0, g.vfx.shake + 0.15)
		recoil = 0.5
	else:
		var h := g.spells.ray(e2, e2 + fwd * (float(d.reach) + 0.6))
		if not h.is_empty():
			g.audio.play("thud", h.position)
			g.vfx.burst(h.position - fwd * 0.1, 10, Color("b8a888"), Color("6a6050"), 3.0, 0.6, 0.4, Vector3.ZERO, 1.0, {additive = false, gravity = 8.0})


# ---------------------------------------------------------------- per frame
func tick(dt: float, input_dir: Vector2, sprint: bool, jump: bool) -> void:
	update_common(dt)
	attack_cd = maxf(0.0, attack_cd - dt)
	var en = weapon.get("enchant")
	if en is Dictionary and en.get("passive") is Dictionary:
		var pas: Dictionary = en.passive
		if not buffs.has(pas.stat) or buffs[pas.stat].amount <= float(pas.amount):
			buffs[pas.stat] = {amount = float(pas.amount), time = 0.3}
	var wish := Vector3.ZERO
	if alive:
		var basis := Basis(Vector3.UP, yaw)
		wish = basis * Vector3(input_dir.x, 0, input_dir.y)
		if wish.length() > 1.0:
			wish = wish.normalized()
		wish *= (SPRINT if sprint and input_dir.y < 0.0 else WALK) * speed_mul()
		if jump and is_on_floor() and can_act():
			velocity.y = JUMP * (1.0 + buff("jump") * 0.6)
			Game.I.audio.play("jump", global_position, 0.4)
	integrate(dt, wish, 60.0)
	# swing timing
	if swing_t >= 0.0:
		var d: Dictionary = Weapons.DATA[weapon.type]
		swing_t += dt
		if not _struck and swing_t >= float(d.windup):
			_struck = true
			if alive:
				_strike()
		if swing_t > float(d.windup) + 0.3:
			swing_t = -1.0
	_view(dt)


func _view(dt: float) -> void:
	rotation.y = yaw
	if not alive:
		return
	camera.rotation = Vector3(pitch, 0, 0)
	camera.position.y = height * 0.92 * size_scale
	var hs := Vector2(velocity.x, velocity.z).length()
	if is_on_floor():
		bob += dt * hs * 1.4
	var bob_amt := minf(1.0, hs / 6.0)
	var shake: float = Game.I.vfx.shake
	camera.h_offset = sin(bob) * 0.03 * bob_amt + randf_range(-1, 1) * shake * 0.06
	camera.v_offset = absf(cos(bob)) * 0.04 * bob_amt + randf_range(-1, 1) * shake * 0.06
	recoil = maxf(0.0, recoil - dt * 4.0)
	book_flash = maxf(0.0, book_flash - dt)
	cast_anim = maxf(0.0, cast_anim - dt * 3.5)
	fov_kick = move_toward(fov_kick, 0.0, dt * 30.0)
	# landing: the view dips by how hard you hit the ground
	var on_floor := is_on_floor()
	if not on_floor:
		_air_vy = minf(_air_vy, velocity.y)
	elif not _was_floor:
		land_dip = clampf(-_air_vy / 14.0, 0.0, 1.0) * 0.18
		if _air_vy < -6.0:
			Game.I.audio.sfx("step", global_position, 0.7, 0.8)
		_air_vy = 0.0
	_was_floor = on_floor
	land_dip = move_toward(land_dip, 0.0, dt * 0.6)
	camera.position.y -= land_dip
	if on_floor and hs > 1.0:
		_step_t -= dt * hs / 2.6
		if _step_t <= 0.0:
			_step_t = 1.0
			Game.I.audio.sfx("step", global_position, 0.25, randf_range(0.9, 1.1))
	var sprinting := hs > WALK + 1.0
	camera.fov = lerpf(camera.fov, 78.0 + (6.0 if sprinting else 0.0) + fov_kick, minf(1.0, dt * 8.0))
	# right hand: rest -> wind-up -> strike -> rest
	var d: Dictionary = Weapons.DATA[weapon.type]
	var rest_p := Vector3(0.3, -0.3, -0.5)
	var rest_r := Vector3(-0.35, 0.3, -0.25)
	var p := rest_p + Vector3(sin(bob) * 0.012, absf(cos(bob)) * 0.015, 0) * bob_amt
	var r := rest_r
	if d.kind == "bow":
		rest_p = Vector3(0.12, -0.2, -0.55)
		p = rest_p
		r = Vector3(0.0, 0.0, -0.15)
	if swing_t >= 0.0:
		var wu := float(d.windup)
		var a_p := p + Vector3(0.08, 0.12, 0.08)
		var a_r := r + Vector3(0.7, 0.1, -0.5)
		var b_p := p + Vector3(-0.3, -0.05, -0.15)
		var b_r := r + Vector3(-0.9, -0.4, 0.9)
		if d.style == "thrust":
			a_p = p + Vector3(0, 0, 0.12)
			a_r = r + Vector3(-1.2, 0, 0)
			b_p = p + Vector3(0, 0.05, -0.45)
			b_r = r + Vector3(-1.4, 0, 0)
		elif d.style == "chop":
			a_r = r + Vector3(0.9, 0, 0.1)
			b_r = r + Vector3(-1.3, 0, 0.1)
			b_p = p + Vector3(-0.05, -0.15, -0.15)
		elif d.kind == "bow":
			a_p = p + Vector3(0, 0, 0.08)
			a_r = r
			b_p = p
			b_r = r
		if swing_t < wu:
			var k := ease(swing_t / maxf(wu, 0.01), 0.5)
			p = p.lerp(a_p, k)
			r = r.lerp(a_r, k)
		else:
			var k2 := clampf((swing_t - wu) / 0.12, 0.0, 1.0)
			var k3 := clampf((swing_t - wu - 0.12) / 0.18, 0.0, 1.0)
			p = a_p.lerp(b_p, ease(k2, 0.4)).lerp(p, k3)
			r = a_r.lerp(b_r, ease(k2, 0.4)).lerp(r, k3)
	# casting: the weapon hand pushes forward, the book opens toward the target
	var ca := ease(cast_anim, 0.6)
	p += Vector3(-0.06, 0.06, -0.2) * ca
	r += Vector3(-0.5, 0.1, 0.15) * ca
	_r_pivot.position = p - Vector3(0, 0, -recoil * 0.05)
	_r_pivot.rotation = r
	# left hand: the spellbook
	var lp := Vector3(-0.27, -0.27, -0.42) + Vector3(-sin(bob) * 0.01, absf(cos(bob)) * 0.012, 0) * bob_amt
	if book_flash > 0.0:
		lp += Vector3(0.03, 0.03, -0.04) * book_flash
	lp += Vector3(0.08, 0.05, -0.12) * ca
	_l_pivot.position = lp
	_l_pivot.rotation = Vector3(0.1 - 0.3 * ca, -0.35 + 0.25 * ca, 0.25)
	if weave_color.a > 0.0:
		_book_light.light_color = weave_color
		_book_light.light_energy = 1.0 + sin(Time.get_ticks_msec() * 0.012) * 0.4
		if randf() < 0.4:
			Game.I.vfx.puff(_l_pivot.global_position + Vector3(randf() - 0.5, randf(), randf() - 0.5) * 0.15, weave_color, 0.06, 0.5, Vector3(0, 0.3, 0))
	else:
		_book_light.light_energy = book_flash * 2.0
	var en = weapon.get("enchant")
	if en is Dictionary and randf() < 0.3:
		Game.I.vfx.puff(tip_pos() + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.1, Color(en.colors[0 if randf() < 0.6 else 1]), 0.05, 0.4, Vector3(0, 0.2, 0))


func _on_hurt(_dealt: float, _source: Actor) -> void:
	Game.I.ui.hurt_flash()
	Game.I.audio.play("hurt", center(), 0.5)


func _on_death(source: Actor) -> void:
	if practice_immortal:
		alive = true
		hp = max_hp
		return
	Game.I.on_player_death(source)
