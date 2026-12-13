class_name Player
extends Actor
## First-person player: movement, weapon in the right hand, spellbook in the left hand.
## The arms are built here (robe sleeves, leather gloves, fingers around the grip). Their motion is
## keyed poses plus springs: a charge-up pulls the hands back, a release thrusts them forward with
## overshoot, swings follow through. The camera gets spring kicks (cast recoil, blasts) and smooth shake.
## The player also has a full third-person body (`body`, a Rig like the one other players see): it walks,
## jumps, casts, swings and reacts to hits. Render layers keep the two apart: the first-person arms are
## on FP_LAYER, which only the player's own camera draws (new cameras leave it out by default); the body
## is on BODY_LAYER, which every camera draws except the player's own (its shadow still falls there).

const WALK := 6.5
const SPRINT := 10.0
const JUMP := 8.2
## Render layers: the first-person arms (a bit past the 20 editor layers, so cameras made with the
## default cull mask never draw them) and the third-person body (layer 20, hidden from the own camera).
const FP_LAYER := 1 << 20
const BODY_LAYER := 1 << 19
const DEFAULT_CULL := 0xFFFFF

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
var book_read := 0.0      # seconds left of lifting the book to read a page just turned
var read_k := 0.0
var weave_color := Color(0, 0, 0, 0)
var fov_kick := 0.0           # degrees added to the view (blink, big blasts)
var base_fov := 78.0          # SETTINGS hook: field of view (Settings > Controls)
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
var _page_title: Label3D
var _page_foot: Label3D
var _book_light: OmniLight3D
var charge_k := 0.0           # 0..1 while a spell charges up, else 0
var _charging := false
var _charge_color := Color.WHITE
# springs: right and left hand offsets (position, rotation) and the camera kick (pitch, yaw, roll)
var _rp := Vector3.ZERO
var _rp_v := Vector3.ZERO
var _rr := Vector3.ZERO
var _rr_v := Vector3.ZERO
var _lp := Vector3.ZERO
var _lp_v := Vector3.ZERO
var _lr := Vector3.ZERO
var _lr_v := Vector3.ZERO
var _kick := Vector3.ZERO
var _kick_v := Vector3.ZERO
var _shake_t := 0.0
var _book: Node3D
var _sprinting := false
## The third-person body (others' cameras, trailer, screenshots). Its shadow shows in first person too.
var body: Rig
var _body_key := ""
var _body_charging := false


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
	camera.cull_mask = (DEFAULT_CULL & ~BODY_LAYER) | FP_LAYER
	add_child(camera)
	_build_body()
	_build_fp()


# ---------------------------------------------------------------- first-person view
## The camera-space node of the first-person arms (morph parts hang there).
func fp_root() -> Node3D:
	return _fp


## The first-person hand (right holds the weapon, left the book).
func fp_hand(right: bool) -> Node3D:
	var pv := _r_pivot if right else _l_pivot
	return pv.get_child(0) if pv.get_child_count() > 0 else pv


## Invisibility: the arms fade to a shimmer (k 1 = hidden).
func set_cloak(k: float) -> void:
	for mi in _fp.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).transparency = 0.75 * k
	if body:
		for mi in body.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).transparency = 0.94 * k


# ---------------------------------------------------------------- third-person body
## The robe colors: the same ones the other players see for this player (and the hooded wizard in
## network games, as they see it).
func _body_look() -> Array:
	var mp = Game.I.mp if Game.I else null
	var id: int = mp.my_id() if mp else 1
	var robes: Array = RemotePlayer.ROBES
	var row: Array = robes[absi(id) % robes.size()]
	var hood: bool = mp != null and mp.active
	return [Color(row[0]), Color(row[1]), "wizard_hood" if hood else "wizard"]


func _build_body() -> void:
	var look := _body_look()
	_body_key = "%s|%s|%s" % look
	if body:
		body.queue_free()
	body = Rig.make("wizard", look[0], look[1], weapon.type)
	body.variant = look[2]
	body.name = "Body"
	add_child(body)
	_body_weapon()


## Puts every visual under n on a render layer (FP_LAYER or BODY_LAYER). Nodes with the meta
## "own_layer" keep theirs (morph wings and tail, which the player's own view may show).
static func set_layer(n: Node, mask: int) -> void:
	if n.has_meta("own_layer"):
		return
	if n is VisualInstance3D:
		(n as VisualInstance3D).layers = mask
	for c in n.get_children():
		set_layer(c, mask)


## After parts were added to the body or the arms (weapons, morph parts): puts them on their layers.
func refresh_layers() -> void:
	if body:
		set_layer(body, BODY_LAYER)
	if _fp:
		set_layer(_fp, FP_LAYER)


func _body_weapon() -> void:
	if body == null:
		return
	var en = weapon.get("enchant")
	var col := Color(0, 0, 0, 0)
	if en is Dictionary and (en.get("colors", []) as Array).size() > 0:
		col = Color(str(en.colors[0]))
	body.set_weapon(String(weapon.type), col)
	set_layer(body, BODY_LAYER)


## True while the player's own camera draws the view (first person).
func fp_view() -> bool:
	return camera != null and camera.current


func _tick_body(dt: float) -> void:
	if body == null:
		return
	var key := "%s|%s|%s" % _body_look()
	if key != _body_key:
		_build_body()
	body.scale = Vector3.ONE * maxf(size_scale, 0.05)
	if not alive:
		if body.dead_t < 0.0:
			body.dead_t = 0.0
	elif body.dead_t >= 0.0:
		body.dead_t = -1.0
		body.position = Vector3.ZERO
		body.rotation = Vector3.ZERO
	var hs := Vector2(velocity.x, velocity.z).length()
	body.windup = 1.0 if _body_charging else 0.0
	body.look_at_point = eye() + forward() * 10.0
	body.animate(dt, hs, alive, is_on_floor())


# ---------------------------------------------------------------- first-person view builders
func _build_fp() -> void:
	_fp = Node3D.new()
	camera.add_child(_fp)
	_r_pivot = Node3D.new()
	_l_pivot = Node3D.new()
	_fp.add_child(_r_pivot)
	_fp.add_child(_l_pivot)
	_build_arm(_r_pivot, 1.0)
	_build_arm(_l_pivot, -1.0)
	for mi in _fp.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_book()
	set_weapon(weapon)
	set_layer(_fp, FP_LAYER)


## A capsule from a to b (fingers, thumb).
func _limb(parent: Node3D, a: Vector3, b: Vector3, r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = r
	cm.height = a.distance_to(b) + r * 2.0
	cm.radial_segments = 10
	cm.rings = 3
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	mi.transform = Transform3D(_basis_y(b - a), (a + b) * 0.5)
	return mi


## A tapered tube from a (radius ra) to b (radius rb): forearm, cuff, sleeve.
func _tube(parent: Node3D, a: Vector3, b: Vector3, ra: float, rb: float, mat: Material, segs := 14) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.bottom_radius = ra
	cm.top_radius = rb
	cm.height = a.distance_to(b)
	cm.radial_segments = segs
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	mi.transform = Transform3D(_basis_y(b - a), (a + b) * 0.5)
	return mi


func _basis_y(d: Vector3) -> Basis:
	var y := d.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	return Basis(x, y, x.cross(y))


## One first-person arm around its pivot: the pivot is the grip (the weapon or book runs along +Y).
## A gloved fist (back of the hand outward, four curled fingers, thumb over the top), a cuff,
## the forearm in a wide robe sleeve with a gold trim. side: 1 right, -1 left (mirrored).
func _build_arm(pivot: Node3D, side: float) -> void:
	var glove: Material = Mats.get_mat("leather")
	var glove_dark := Mats.plain(Color(0.2, 0.13, 0.09), 0.55)
	var robe: Material = Mats.get_mat("robe")
	var trim: Material = Mats.get_mat("robe_trim")
	var m := Vector3(side, 1, 1)
	var hand := Node3D.new()
	pivot.add_child(hand)
	# back of the hand: a flattened ellipsoid on the outer side of the grip
	var back := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0; sm.height = 2.0; sm.radial_segments = 16; sm.rings = 8
	back.mesh = sm
	back.material_override = glove
	back.scale = Vector3(0.024, 0.05, 0.04)
	back.position = Vector3(0.036, -0.006, 0.004) * m
	hand.add_child(back)
	# four fingers wrap around the far side of the grip, index on top
	var ys := [0.031, 0.011, -0.009, -0.027]
	for i in 4:
		var y: float = ys[i]
		var r := 0.0105 - i * 0.0006
		var k0 := Vector3(0.042, y, -0.012) * m
		var k1 := Vector3(0.012, y, -0.038) * m
		var k2 := Vector3(-0.026, y - 0.002, -0.026) * m
		var k3 := Vector3(-0.034, y - 0.003, 0.002) * m
		_limb(hand, k0, k1, r, glove)
		_limb(hand, k1, k2, r * 0.95, glove)
		_limb(hand, k2, k3, r * 0.88, glove_dark)
	# thumb: from the heel of the hand over the top of the fist, on the near side
	var t0 := Vector3(0.03, -0.012, 0.03) * m
	var t1 := Vector3(0.008, 0.022, 0.04) * m
	var t2 := Vector3(-0.018, 0.036, 0.026) * m
	_limb(hand, t0, t1, 0.012, glove)
	_limb(hand, t1, t2, 0.0105, glove_dark)
	# wrist, cuff and forearm: they leave the hand down and back toward the shoulder
	var fdir := (Vector3(0.32 * side, -0.8, 0.52)).normalized()
	var wrist := Vector3(0.03, -0.05, 0.012) * m
	_tube(hand, wrist - fdir * 0.02, wrist + fdir * 0.05, 0.03, 0.034, glove)
	_tube(hand, wrist + fdir * 0.04, wrist + fdir * 0.12, 0.043, 0.047, glove_dark)
	_tube(hand, wrist + fdir * 0.12, wrist + fdir * 0.135, 0.06, 0.062, trim)
	_tube(hand, wrist + fdir * 0.13, wrist + fdir * 0.55, 0.066, 0.085, robe)


func _build_book() -> void:
	var book := Node3D.new()
	_l_pivot.add_child(book)
	_book = book
	# held open by the spine in the left fist, pages toward the camera
	book.position = Vector3(0.0, 0.1, 0.0)
	book.rotation = Vector3(PI / 2.0 - 0.55, 0, 0)
	book.scale = Vector3.ONE * 0.85
	var leather: Material = Mats.get_mat("leather")
	# parchment, not white: a white page in the sun glows (bloom) over the thin ink
	var paper := Mats.plain(Color(0.84, 0.77, 0.6), 0.9)
	# an old hand: IM Fell (a 1670s printer's type) for the text, blackletter for the spell's name.
	# IM Fell's hairlines are too thin for a page seen at an angle (the letters broke into dots and went
	# pale), so both faces are drawn bolder.
	var body_font := _bold_font("res://assets/fonts/IMFellEnglish.ttf", 0.75)
	var name_font := _bold_font("res://assets/fonts/UnifrakturMaguntia.ttf", 0.45)
	var quote_font := _bold_font("res://assets/fonts/IMFellEnglish-Italic.ttf", 0.9)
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
		lbl.font = body_font
		lbl.font_size = 48
		lbl.modulate = Color(0.25, 0.14, 0.06)
		lbl.outline_size = 0
		lbl.width = 520
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.double_sided = false
		# lie on the tilted page: the page's tilt, then face up (a z rotation after the x one would only spin the text)
		var tilt: float = -s * 0.12
		var nrm := Vector3(-sin(tilt), cos(tilt), 0.0)
		lbl.basis = Basis(Vector3(0, 0, 1), tilt) * Basis(Vector3(1, 0, 0), -PI / 2.0)
		lbl.position = Vector3(s * 0.085, 0.006, 0) + nrm * 0.0106
		lbl.shaded = true
		book.add_child(lbl)
		if s < 0.0:
			_page_left = lbl
			lbl.font = quote_font   # the left page is the spell's words: italic, like a handwritten note
			# the spell's name, big, at the top of the left page (label space: +y is up the page)
			_page_title = lbl.duplicate()
			_page_title.font = name_font
			_page_title.font_size = 70
			_page_title.transform = Transform3D(Basis(), Vector3(0, 0.072, 0.0004))
			_page_title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			lbl.add_child(_page_title)
		else:
			_page_right = lbl
			_page_foot = lbl.duplicate()
			_page_foot.font_size = 32
			_page_foot.transform = Transform3D(Basis(), Vector3(0, -0.092, 0.0004))
			_page_foot.modulate = Color(0.25, 0.14, 0.06, 0.75)
			lbl.add_child(_page_foot)
	_book_light = OmniLight3D.new()
	_book_light.light_energy = 0.0
	_book_light.omni_range = 1.2
	_book_light.position = Vector3(0, 0.15, 0)
	# it glows on the world around the wizard; 15 cm from the pages it blew them out to white and the ink
	# went pale with them (the glow on the pages comes from book_forge's ring instead)
	_book_light.light_cull_mask &= ~FP_LAYER
	book.add_child(_book_light)
	show_page({}, 0, 0)


var READ_POS := Vector3(-0.16, -0.19, -0.36)
var READ_ROT := Vector3(0.62, 0.3, 0.0)


## A font drawn with thicker strokes (embolden 0..1 or more).
static func _bold_font(path: String, embolden: float) -> Font:
	var v := FontVariation.new()
	v.base_font = load(path)
	v.variation_embolden = embolden
	return v


## Writes the open page of the hand-held spellbook. index 0 is the Spell Creator page.
func show_page(spell: Dictionary, index: int, total: int, listen := "hands_free") -> void:
	if _page_left == null:
		return
	book_read = 1.8
	_page_foot.text = "%d / %d" % [index + 1, total + 1]
	if spell.is_empty():
		_page_title.text = "Spell Creator"
		_page_title.modulate = Color(0.42, 0.1, 0.06)
		_page_left.text = "\n\n\nHold V and speak\nwhat your spell does.\n\nThe forge writes it\non a new page."
		_page_right.text = ("Turn the page\n(mouse wheel)\nto your spells.\n\n%s" % (
			"On a spell page,\njust say its name." if listen == "hands_free" else "On a spell page,\nhold V and say its name.")) \
			if total > 0 else "Your spells\nwill be written\non the next pages."
		return
	var col := Color(String(spell.get("colors", ["#6a2a10"])[0]))
	_page_title.text = String(spell.get("name", ""))
	_page_title.modulate = Color(col.r * 0.55, col.g * 0.55, col.b * 0.55).lerp(Color(0.25, 0.12, 0.05), 0.35)
	var meaning := String(spell.get("meaning", ""))
	if meaning == "":
		meaning = String(spell.get("incantation", "")).left(40)
	_page_left.text = "\n\n\n\"%s\"\n\n%s" % [meaning, String(spell.get("flavor", "")).left(110)]
	var lines := "%s\n\nMana %d\nCooldown %.1fs\nPower %d\n\n" % [String(spell.get("element", "")).capitalize(),
		spell.get("manaCost", 0), spell.get("cooldown", 0), spell.get("power", 0)]
	var kinds: PackedStringArray = []
	for e in spell.get("effects", []):
		var t := String(e.get("type", ""))
		if not kinds.has(t):
			kinds.append(t)
	lines += ", ".join(kinds) + "\n\n" + ("Say its name" if listen == "hands_free" else "Hold V, say its name")
	_page_right.text = lines


## Old name (one spell page, no page count): kept for older callers.
func write_page(spell: Dictionary, count: int) -> void:
	show_page(spell, count, count)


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
	set_layer(_weapon_node, FP_LAYER)
	_apply_enchant_look()
	_body_weapon()


func set_enchant(en: Dictionary) -> void:
	weapon.enchant = en
	_apply_enchant_look()
	_body_weapon()


func _apply_enchant_look() -> void:
	var en = weapon.get("enchant")
	if en is Dictionary:
		_weapon_light.light_color = Color(en.colors[0])
		_weapon_light.light_energy = 1.2
	else:
		_weapon_light.light_energy = 0.0


## The weapon tip: of the first-person weapon in the own view, else of the body's weapon (so a spell
## seen from outside leaves the staff).
func tip_pos() -> Vector3:
	if body and not fp_view() and alive:
		return body.tip_pos()
	return _weapon_node.global_transform * Vector3(0, Weapons.tip_len(weapon.type), 0) if _weapon_node else eye()


## Where spells leave: the book hand in the own view, the body's staff tip when seen from outside.
func hand_pos() -> Vector3:
	if body and not fp_view() and alive:
		return body.tip_pos()
	return _l_pivot.global_position + Vector3(0, 0.1, 0) if _l_pivot else eye()


## Where the player looks. Built from yaw and pitch, so camera kicks and shake never move the aim.
func forward() -> Vector3:
	return Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD


# ---------------------------------------------------------------- cast feel
## A strong spell starts to charge (spells.gd releases it after dur).
func charge_begin(_dur: float, color: Color) -> void:
	_charging = true
	charge_k = 0.0
	_charge_color = color
	_body_charging = true
	if body and body.cast_glow:
		body.cast_glow.light_color = color


func charge_cancel() -> void:
	_charging = false
	charge_k = 0.0
	_body_charging = false


## The spell leaves the hand: both hands thrust forward and spring back, the view kicks up.
## power 0..1 (small bolt .. huge spell).
func cast_release(power: float) -> void:
	_charging = false
	charge_k = 0.0
	# the body: a charged cast is let go by the rig itself (its wind-up ends), a quick one plays the cast
	if body:
		if _body_charging:
			_body_charging = false
			body.windup = 0.0
		else:
			body.play_cast()
	var p := 0.5 + power
	_lp_v += Vector3(0.25, 0.2, -1.4) * p
	_lr_v += Vector3(-2.2, 0.9, 0.0) * p
	_rp_v += Vector3(-0.1, 0.08, -0.6) * p
	_rr_v += Vector3(-1.2, 0.0, 0.5) * p
	_kick_v += Vector3(0.25 + power * 0.6, randf_range(-0.12, 0.12) * p, randf_range(-0.15, 0.15) * p)
	fov_kick = maxf(fov_kick, 1.0 + power * 4.0)
	Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.03 + power * 0.2)


## A blast near the player: the view is pushed away from it and the field of view punches.
func blast_kick(from: Vector3, power: float) -> void:
	var away := camera.global_position - from
	if away.length_squared() < 0.01:
		away = Vector3.UP
	var local := camera.global_transform.basis.inverse() * away.normalized()
	var p := minf(power, 2.5)
	_kick_v += Vector3(p * (0.4 + maxf(0.0, local.y) * 0.6), -local.x * p * 0.5, -local.x * p * 1.0)
	fov_kick = maxf(fov_kick, p * 5.0)
	Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + p * 0.35)
	_rp_v += Vector3(local.x, 0.4, local.z) * p * 0.6
	_lp_v += Vector3(local.x, 0.4, local.z) * p * 0.6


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
	_body_charging = false
	if body:
		body.dead_t = -1.0
		body.windup = 0.0
		body.position = Vector3.ZERO
		body.rotation = Vector3.ZERO


# ---------------------------------------------------------------- combat
func attack() -> void:
	if not alive or not can_act() or attack_cd > 0.0 or swing_t >= 0.0:
		return
	var d: Dictionary = Weapons.DATA[weapon.type]
	var speed := 1.0 + buff("speed") * 0.5
	attack_cd = float(d.cooldown) / speed
	# a morph's horns (charge while sprinting) or tentacles (grab) can take the blow's place; claws are faster
	var m := Game.I.spells.kinds.morph_of(self)
	if m:
		if m.try_attack(_sprinting):
			attack_cd = maxf(attack_cd, 0.5)
			return
		if m.has("claws"):
			attack_cd *= 0.6
	swing_t = 0.0
	_struck = false
	if body:
		body.play_swing()
	Game.I.audio.play("bow_draw" if d.kind == "bow" else "swing", eye(), 0.7)


func _strike() -> void:
	# the swing lands: follow-through in the arm and a small turn of the view
	var d: Dictionary = Weapons.DATA[weapon.type]
	match d.style:
		"thrust":
			_rp_v += Vector3(0, 0, -1.2)
			_kick_v += Vector3(-0.3, 0, 0)
		"chop":
			_rp_v += Vector3(0, -0.9, -0.3)
			_kick_v += Vector3(-0.9, 0, 0.2)
		"bow":
			_kick_v += Vector3(0.5, 0, 0)
		_:
			_rp_v += Vector3(-0.9, -0.2, 0)
			_kick_v += Vector3(-0.2, 0.5, -0.5)
	Weapons.strike(self, weapon)
	Game.I.spells.kinds.on_strike(self)
	Game.I.mp.send_strike(weapon)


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
	_sprinting = sprint
	var accel := 60.0
	var m := Game.I.spells.kinds.morph_of(self)
	if m:
		accel = m.player_move(dt, input_dir, jump, accel)
	integrate(dt, wish, accel)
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
	_tick_body(dt)


func _view(dt: float) -> void:
	rotation.y = yaw
	if not alive:
		return
	camera.position.y = height * 0.92 * size_scale
	var hs := Vector2(velocity.x, velocity.z).length()
	if is_on_floor():
		bob += dt * hs * 1.4
	var bob_amt := minf(1.0, hs / 6.0)
	# springs: stiff and a little bouncy (overshoot, then settle)
	var sdt := minf(dt, 0.05)
	_kick_v += (-_kick * 140.0 - _kick_v * 13.0) * sdt
	_kick += _kick_v * sdt
	_kick = _kick.clamp(Vector3(-0.12, -0.08, -0.08), Vector3(0.12, 0.08, 0.08))
	var ch := ease(charge_k, 1.6)
	var rp_t := Vector3(0.04, 0.02, 0.025) * ch
	var rr_t := Vector3(0.18, -0.08, 0.14) * ch
	var lp_t := Vector3(0.1, 0.07, 0.03) * ch
	var lr_t := Vector3(0.45, 0.35, 0.0) * ch
	_rp_v += ((rp_t - _rp) * 170.0 - _rp_v * 15.0) * sdt
	_rp += _rp_v * sdt
	_rr_v += ((rr_t - _rr) * 170.0 - _rr_v * 15.0) * sdt
	_rr += _rr_v * sdt
	_lp_v += ((lp_t - _lp) * 150.0 - _lp_v * 13.0) * sdt
	_lp += _lp_v * sdt
	_lr_v += ((lr_t - _lr) * 150.0 - _lr_v * 13.0) * sdt
	_lr += _lr_v * sdt
	# smooth shake: layered sines instead of per-frame noise (no jitter), stronger as it grows
	var shake: float = Game.I.vfx.shake
	_shake_t += dt
	var sh := shake * shake * 0.5 + shake * 0.15 + ch * 0.06
	var t := _shake_t
	var sp := (sin(t * 37.0) * 0.6 + sin(t * 23.0 + 1.3) * 0.4) * sh * 0.02
	var sy := (sin(t * 29.0 + 0.7) * 0.6 + sin(t * 41.0 + 2.1) * 0.4) * sh * 0.02
	var sr := sin(t * 19.0 + 0.4) * sh * 0.025
	camera.rotation = Vector3(pitch + _kick.x + sp, _kick.y + sy, _kick.z + sr)
	camera.h_offset = sin(bob) * 0.03 * bob_amt + sy * 0.6
	camera.v_offset = absf(cos(bob)) * 0.04 * bob_amt + sp * 0.6
	recoil = maxf(0.0, recoil - dt * 4.0)
	book_flash = maxf(0.0, book_flash - dt)
	book_read = maxf(0.0, book_read - dt)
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
	camera.fov = lerpf(camera.fov, base_fov + (6.0 if sprinting else 0.0) + fov_kick - ch * 4.0, minf(1.0, dt * (8.0 if fov_kick < 0.5 else 20.0)))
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
			# wind-up: slow start, quick finish
			var k := ease(swing_t / maxf(wu, 0.01), 1.8)
			p = p.lerp(a_p, k)
			r = r.lerp(a_r, k)
		else:
			# strike overshoots a little (ease-out-back), then returns smoothly
			var k2 := clampf((swing_t - wu) / 0.12, 0.0, 1.0)
			var k3 := clampf((swing_t - wu - 0.12) / 0.18, 0.0, 1.0)
			var kb := 1.0 + 2.2 * pow(k2 - 1.0, 3.0) + 1.2 * pow(k2 - 1.0, 2.0)
			var kr := k3 * k3 * (3.0 - 2.0 * k3)
			p = a_p.lerp(b_p, kb).lerp(p, kr)
			r = a_r.lerp(b_r, kb).lerp(r, kr)
	# casting: the weapon hand pushes forward, the book opens toward the target
	var ca := ease(cast_anim, 0.6)
	p += Vector3(-0.06, 0.06, -0.2) * ca
	r += Vector3(-0.5, 0.1, 0.15) * ca
	_r_pivot.position = p - Vector3(0, 0, -recoil * 0.05) + _rp
	_r_pivot.rotation = r + _rr
	# left hand: the spellbook
	var lp := Vector3(-0.27, -0.31, -0.44) + Vector3(-sin(bob) * 0.01, absf(cos(bob)) * 0.012, 0) * bob_amt
	if book_flash > 0.0:
		lp += Vector3(0.03, 0.03, -0.04) * book_flash
	lp += Vector3(0.08, 0.05, -0.12) * ca
	var lr := Vector3(0.1 - 0.3 * ca, -0.35 + 0.25 * ca, 0.25)
	# a page was turned: the book comes up so its page can be read, then goes back down
	read_k = lerpf(read_k, 1.0 if book_read > 0.0 and ca < 0.2 else 0.0, 1.0 - exp(-get_physics_process_delta_time() * 9.0))
	if read_k > 0.001:
		lp = lp.lerp(READ_POS, read_k)
		lr = lr.lerp(READ_ROT, read_k)
	_l_pivot.position = lp + _lp
	_l_pivot.rotation = lr + _lr
	CastAnim.apply_fp(self)   # CASTFX hook: the spell's own cast animation on the arms
	if _charging:
		_book_light.light_color = _charge_color
		_book_light.light_energy = 0.25 + ch * 0.9 + sin(Time.get_ticks_msec() * 0.03) * 0.12 * ch
		_book_light.omni_range = 1.2 + ch * 1.5
	elif weave_color.a > 0.0:
		# soft and only half tinted: a strong coloured light washes the white pages out and tints them
		_book_light.light_color = weave_color.lerp(Color(1.0, 0.9, 0.75), 0.5)
		_book_light.light_energy = 0.18 + sin(Time.get_ticks_msec() * 0.012) * 0.06
		if randf() < 0.12:
			Game.I.vfx.puff(_l_pivot.global_position + Vector3(randf() - 0.5, randf(), randf() - 0.5) * 0.15, weave_color, 0.06, 0.5, Vector3(0, 0.3, 0))
	else:
		_book_light.light_energy = book_flash * 2.0
		_book_light.omni_range = 1.2
	var en = weapon.get("enchant")
	if en is Dictionary and randf() < 0.3:
		Game.I.vfx.puff(tip_pos() + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.1, Color(en.colors[0 if randf() < 0.6 else 1]), 0.05, 0.4, Vector3(0, 0.2, 0))


func knockback(dir: Vector3, force: float) -> void:
	if alive and force != 0.0 and body:
		body.push(dir, absf(force) / (0.6 if statuses.has("shrink") else 1.0))
	super.knockback(dir, force)


func _on_hurt(_dealt: float, source: Actor) -> void:
	if body:
		var dir := Vector3.ZERO
		if source and is_instance_valid(source):
			dir = global_position - source.global_position
		body.hit(dir)
	Game.I.ui.hurt_flash()
	Game.I.audio.play("hurt", center(), 0.5)
	Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.2)
	recoil = 1.0


func _on_death(source: Actor) -> void:
	if practice_immortal:
		alive = true
		hp = max_hp
		return
	Game.I.on_player_death(source)
