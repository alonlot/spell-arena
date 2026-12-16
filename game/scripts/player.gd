class_name Player
extends Actor
## First-person player: movement, weapon in the right hand, spellbook in the left hand.
## The arms are skinned meshes (FPArm: leather gloves with real fingers, the robe's bell sleeves) that reach
## from fixed shoulders to two pivots: _r_pivot is the weapon grip (the weapon runs along its +Y), _l_pivot
## the book hold (the book sits on it; the left hand holds the book's left edge, thumb on the page).
## Motion is layered: a rest pose per weapon, walk and sprint bob with the arms trailing the view, breathing,
## idle fidgets, jump and landing springs, keyed weapon swings (wind-up, a fast arc, a hit-stop on contact,
## follow-through, recovery; combos alternate sides), the spell's cast gesture (CastAnim.apply_fp: the book
## floats while the left hand gestures), hit jolts and a death fall. The fingers blend between hand poses.
## The camera gets spring kicks (cast recoil, blasts, hits) and smooth shake.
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
## Shoulders (camera space): the arms reach from here (just off screen).
const R_SHOULDER := Vector3(0.19, -0.27, 0.06)
const L_SHOULDER := Vector3(-0.19, -0.27, 0.06)
## The book on the left pivot (as before: open toward the camera).
const BOOK_POS := Vector3(0.0, 0.1, 0.0)
const BOOK_ROT := Vector3(PI / 2.0 - 0.55, 0.0, 0.0)
const BOOK_SCALE := 0.85
const L_REST_P := Vector3(-0.25, -0.295, -0.45)
const L_REST_R := Vector3(0.1, -0.35, 0.25)
## Handle radius of each weapon (m): the fingers are fitted around it.
const GRIP_R := {staff = 0.024, sword = 0.017, axe = 0.021, hammer = 0.023, spear = 0.02, dagger = 0.014, bow = 0.027}
## The right hand at rest per weapon: [grip position, weapon direction (Y), fist front (the punching face)].
const R_REST := {
	"staff": [Vector3(0.26, -0.29, -0.5), Vector3(-0.1, 1.0, -0.22), Vector3(-0.35, 0.1, -1.0)],
	"spear": [Vector3(0.27, -0.31, -0.5), Vector3(-0.1, 1.0, -0.25), Vector3(-0.35, 0.1, -1.0)],
	"sword": [Vector3(0.27, -0.3, -0.5), Vector3(-0.25, 0.8, -0.55), Vector3(-0.45, 0.45, -0.75)],
	"dagger": [Vector3(0.26, -0.29, -0.46), Vector3(-0.35, 0.65, -0.65), Vector3(-0.5, 0.5, -0.7)],
	"axe": [Vector3(0.28, -0.31, -0.48), Vector3(-0.2, 0.85, -0.35), Vector3(-0.3, 0.3, -0.9)],
	"hammer": [Vector3(0.28, -0.32, -0.48), Vector3(-0.2, 0.85, -0.35), Vector3(-0.3, 0.3, -0.9)],
	"bow": [Vector3(0.16, -0.24, -0.55), Vector3(0.06, 1.0, -0.08), Vector3(-0.05, 0.08, -1.0)],
}
## Swing keys per style and combo side: [wind-up end, impact, follow-through end], each [pos, weapon dir, fist front].
const SWINGS := {
	"slash": [
		[[Vector3(0.4, -0.1, -0.36), Vector3(0.35, 0.75, 0.55), Vector3(-0.55, 0.45, -0.7)],
		[Vector3(0.06, -0.27, -0.62), Vector3(-0.55, 0.1, -0.83), Vector3(-0.83, -0.15, 0.55)],
		[Vector3(-0.17, -0.42, -0.44), Vector3(-0.7, -0.4, 0.25), Vector3(-0.3, -0.45, 0.85)]],
		[[Vector3(0.02, -0.16, -0.4), Vector3(-0.55, 0.65, 0.45), Vector3(0.75, 0.35, -0.6)],
		[Vector3(0.32, -0.25, -0.6), Vector3(0.55, 0.12, -0.82), Vector3(0.8, -0.15, 0.55)],
		[Vector3(0.5, -0.38, -0.42), Vector3(0.75, -0.35, 0.2), Vector3(0.3, -0.5, 0.8)]]],
	"chop": [
		[[Vector3(0.3, 0.04, -0.27), Vector3(0.15, 0.5, 0.85), Vector3(0.0, 0.85, -0.5)],
		[Vector3(0.14, -0.32, -0.68), Vector3(-0.05, -0.2, -0.98), Vector3(0.0, -1.0, 0.2)],
		[Vector3(0.1, -0.5, -0.5), Vector3(0.0, -0.75, -0.65), Vector3(0.0, -0.65, 0.75)]],
		[[Vector3(0.03, 0.0, -0.3), Vector3(-0.35, 0.55, 0.75), Vector3(0.3, 0.8, -0.5)],
		[Vector3(0.24, -0.32, -0.66), Vector3(0.3, -0.2, -0.93), Vector3(0.2, -0.95, 0.1)],
		[Vector3(0.32, -0.5, -0.48), Vector3(0.3, -0.75, -0.6), Vector3(0.1, -0.6, 0.8)]]],
	"thrust": [
		[[Vector3(0.3, -0.24, -0.26), Vector3(-0.08, 0.12, -1.0), Vector3(-1.0, 0.0, 0.08)],
		[Vector3(0.18, -0.2, -0.88), Vector3(-0.06, 0.05, -1.0), Vector3(-1.0, 0.0, 0.06)],
		[Vector3(0.2, -0.22, -0.8), Vector3(-0.06, 0.03, -1.0), Vector3(-1.0, 0.0, 0.06)]],
		[[Vector3(0.31, -0.31, -0.27), Vector3(-0.05, 0.22, -1.0), Vector3(-1.0, 0.05, 0.05)],
		[Vector3(0.2, -0.3, -0.86), Vector3(-0.05, -0.06, -1.0), Vector3(-1.0, 0.05, 0.05)],
		[Vector3(0.21, -0.31, -0.78), Vector3(-0.05, -0.05, -1.0), Vector3(-1.0, 0.05, 0.05)]]],
	"bow": [
		[[Vector3(0.15, -0.21, -0.6), Vector3(0.12, 1.0, -0.06), Vector3(-0.08, 0.06, -1.0)],
		[Vector3(0.17, -0.2, -0.5), Vector3(0.0, 1.0, 0.05), Vector3(-0.05, -0.05, -1.0)],
		[Vector3(0.16, -0.22, -0.53), Vector3(0.04, 1.0, -0.04), Vector3(-0.05, 0.05, -1.0)]]],
}
## Seconds of the swing after the wind-up: impact, follow-through end, back at rest. Hit-stop on contact.
const SW_IMPACT := 0.07
const SW_FOLLOW := 0.2
const SW_END := 0.55
const HITSTOP := 0.05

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
# ---- the first-person rig (FPArm meshes, hand markers for fp_hand())
var _arm_r: FPArm
var _arm_l: FPArm
var _hand_r: Node3D
var _hand_l: Node3D
var _book_halves: Array[Node3D] = []
var _leaf: MeshInstance3D
var _leaf_mat: ShaderMaterial
var _palm_light: OmniLight3D
var _palm_glow: MeshInstance3D
var _palm_mat: StandardMaterial3D
var _grip_pose := {}
var _hold_l := Transform3D.IDENTITY   # the left hand bone in the book frame
var _book_pose := {}
var _book_lift := {}
# motion state
var _t := 0.0
var _prev_yaw := 0.0
var _prev_pitch := 0.0
var _sway := Vector3.ZERO      # yaw lag, pitch lag, roll
var _sway_v := Vector3.ZERO
var _vy := 0.0                 # arms' vertical spring (jump, landing)
var _vy_v := 0.0
var _dip := 0.0                # the view's landing dip (a knee bend)
var _dip_v := 0.0
var _run_k := 0.0              # 0 walk .. 1 sprint, smoothed
var _idle_t := 0.0             # seconds without input
var _fidget := ""
var _fidget_t := 0.0
var _fidget_n := 0
var _sw_t := -1.0              # the swing's own clock (the visual), -1 = none
var _sw_hold := 0.0            # hit-stop left
var _sw_hit := false
var _sw_combo := 0
var _sw_last := -10.0
var _sw_keys: Array = []
var _sw_from := Transform3D()
var _next_fidget := 7.0
var _last_idle := 0.0
var _book_open := 1.0
var _book_open_v := 0.0
var _turn := -1.0              # page turn 0..1 (-1 none)
var _turn_dir := 1.0           # 1 forward (right to left), -1 back
var _page_idx := -1
var _pending := {}             # unused (kept for older code): page texts now change at once
var _wall_k := 0.0             # 0..1 hands drawn in from a wall in front
var _hide_left := false         # while a leaf turns: the side it will land on stays hidden until it lands
var _thumb_lift := 0.0
var _death_t := -1.0
var _grab := false
var _l_base := Transform3D.IDENTITY   # left pivot before the cast gesture (CastAnim reads it)
## Set by CastAnim.apply_fp each frame: how free the book floats (0 in the hand .. 1 floating),
## the left hand's pose and its tremble.
var gesture_free := 0.0
var gesture_pose = "book"
var gesture_tremble := 0.0
var _book_free := 0.0
var _hover := Transform3D.IDENTITY
# CastAnim.apply_fp keeps its gesture here (so it can blend back out after the cast's curve has ended)
var _gest_w := 0.0
var _gest_xf := Transform3D.IDENTITY
var _gest_pose = "relax"
var _gest_trem := 0.0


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


## A telekinetic hold (SPELLS3 grab): the book floats and the left hand reaches out, clawed, holding on.
func grab_pose(on: bool) -> void:
	_grab = on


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
	if _arm_r:
		_arm_robes()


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
	_fp.name = "FP"
	camera.add_child(_fp)
	_r_pivot = Node3D.new()
	_l_pivot = Node3D.new()
	_fp.add_child(_r_pivot)
	_fp.add_child(_l_pivot)
	# hand markers (fp_hand): the grip of each hand; morph claws grow out of them
	_hand_r = Node3D.new()
	_hand_r.name = "HandR"
	_r_pivot.add_child(_hand_r)
	_hand_l = Node3D.new()
	_hand_l.name = "HandL"
	_l_pivot.add_child(_hand_l)
	_arm_r = FPArm.new()
	_arm_r.name = "ArmR"
	_fp.add_child(_arm_r)
	_arm_l = FPArm.new()
	_arm_l.name = "ArmL"
	_fp.add_child(_arm_l)
	var robes := _fp_robe_mats()
	_arm_r.setup(true, robes[0], robes[1])
	_arm_l.setup(false, robes[0], robes[1])
	_arm_r.shoulder = R_SHOULDER
	_arm_l.shoulder = L_SHOULDER
	_arm_r.pole = Vector3(0.75, -1.0, 0.15)
	_arm_l.pole = Vector3(-0.75, -1.0, 0.15)
	_build_book()
	_build_palm_glow()
	_hold_l = _book_hold()
	_arm_l.hand_in_pivot = Transform3D(Basis.from_euler(BOOK_ROT), BOOK_POS) * _hold_l
	_fit_book()
	_arm_l.set_pose(_book_pose)
	_arm_l.snap()
	set_weapon(weapon)
	_arm_r.snap()
	set_layer(_fp, FP_LAYER)
	_prev_yaw = yaw
	_prev_pitch = pitch


## The robe and trim materials of the sleeves: the player's own colors (as the body's robe).
func _robe_mats() -> Array:
	var look := _body_look()
	var robe: Color = look[0]
	var trim: Color = look[1]
	return [CharMats.tinted("c_robe", robe), CharMats.tinted("c_robe_trim", trim.lerp(Color(0.85, 0.7, 0.4), 0.45))]


## The first-person sleeves: the same robe, the trim a little darker (it is lit close to the eye).
func _fp_robe_mats() -> Array:
	var look := _body_look()
	var trim: Color = look[1]
	return [CharMats.tinted("c_robe", look[0]), CharMats.tinted("c_robe_trim", trim.lerp(Color(0.6, 0.48, 0.3), 0.55).darkened(0.2))]


func _arm_robes() -> void:
	var robes := _fp_robe_mats()
	for arm in [_arm_r, _arm_l]:
		var a: FPArm = arm
		CharMats.apply(a.model, {"c_robe": robes[0], "c_robe_trim": robes[1]})


## The left hand on the book (in the book's frame, unscaled): palm up under the left cover near its outer
## edge, fingers spread under it toward the spine, the thumb round the edge and flat on the left page.
func _book_hold() -> Transform3D:
	# design (the arm's own axes: fingers -Z, palm -Y, the left thumb +X) -> book (pages +Y, spine along Z,
	# the page's foot +Z): palm up, fingers toward the head of the book and in toward the spine
	return _book_design() * _arm_l.hand_rest()


## Design space of the left arm -> the book's frame (unscaled), for the hold.
func _book_design() -> Transform3D:
	var b := Basis(Vector3(-1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, 1))
	b = Basis(Vector3.UP, -0.3) * b
	b = Basis(Vector3(0, 0, 1), 0.12) * b        # along the left cover's slope
	var palm := Vector3(-0.113, -0.04, 0.062)   # palm centre under the left cover, toward its foot
	return Transform3D(b, palm - b * Vector3(0.0, -0.002, -0.045))


## The book hold's finger poses: fingers flat under the cover, the thumb round the edge onto the page
## (fitted), and the same with the thumb lifted (a page flick).
func _fit_book() -> void:
	var to_design := _book_design().affine_inverse()
	var from_design := _book_design()
	var pen := func(pts: Array) -> float:
		var p := 0.0
		for q0 in pts:
			var q: Vector3 = from_design * q0
			if q.x > -0.152:
				var top := 0.0089 + 0.12 * (q.x + 0.13) + 0.0085
				var bot := -0.0148 + 0.12 * (q.x + 0.1) - 0.0085
				if q.y < top and q.y > bot:
					p += minf(top - q.y, q.y - bot)
		return p
	var on_page := Vector3(-0.126, 0.0175, 0.066)
	var t1 := _arm_l.fit_thumb(to_design * on_page, pen)
	var t2 := _arm_l.fit_thumb(to_design * (on_page + Vector3(0.006, 0.035, -0.008)), pen)
	_book_pose = FPArm.POSES.book.duplicate(true)
	_book_pose.thumb = t1
	_book_lift = FPArm.POSES.book.duplicate(true)
	_book_lift.thumb = t2


## The right hand's grip frame for a handle of radius r: the handle runs diagonally across the palm.
func _grip_frame(r: float) -> Transform3D:
	var g := Vector3(-1.0, 0.0, -0.42).normalized()
	var c := Vector3(-0.006, -0.0175 - r, -0.064)
	var x := Vector3.UP
	var z := x.cross(g)
	return Transform3D(Basis(x, g, z), c)


## A capsule from a to b (morph parts and older callers).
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


func _basis_y(d: Vector3) -> Basis:
	var y := d.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	return Basis(x, y, x.cross(y))


func _build_book() -> void:
	var book := Node3D.new()
	book.name = "Book"
	_fp.add_child(book)
	_book = book
	book.transform = _l_pivot.transform * _book_xf()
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
		# each half hinges at the spine (the book can close)
		var half := Node3D.new()
		half.name = "HalfL" if s < 0.0 else "HalfR"
		book.add_child(half)
		_book_halves.append(half)
		var cover := MeshInstance3D.new()
		var cb := BoxMesh.new()
		cb.size = Vector3(0.17, 0.012, 0.24)
		cover.mesh = cb
		cover.material_override = leather
		cover.position = Vector3(s * 0.088, -0.01, 0)
		cover.rotation.z = -s * 0.12
		half.add_child(cover)
		var pages := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.16, 0.02, 0.225)
		pages.mesh = pb
		pages.material_override = paper
		pages.position = Vector3(s * 0.085, 0.006, 0)
		pages.rotation.z = -s * 0.12
		half.add_child(pages)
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
		half.add_child(lbl)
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
	_build_leaf(paper)
	_book_light = OmniLight3D.new()
	_book_light.light_energy = 0.0
	_book_light.omni_range = 1.2
	_book_light.position = Vector3(0, 0.15, 0)
	# it glows on the world around the wizard; 15 cm from the pages it blew them out to white and the ink
	# went pale with them (the glow on the pages comes from book_forge's ring instead)
	_book_light.light_cull_mask &= ~FP_LAYER
	book.add_child(_book_light)
	show_page({}, 0, 0)


func _book_xf() -> Transform3D:
	return Transform3D(Basis.from_euler(BOOK_ROT).scaled(Vector3.ONE * BOOK_SCALE), BOOK_POS)


## The turning page: a strip of paper hinged at the spine that bends as it turns (a vertex shader).
func _build_leaf(paper: Material) -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(0.158, 0.222)
	pm.subdivide_width = 22
	pm.subdivide_depth = 1
	pm.center_offset = Vector3(0.079, 0.0, 0.0)
	_leaf_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode cull_disabled;
uniform float turn = 0.0;      // 0 on the right page .. 1 on the left page
uniform float bend = 0.0;      // how far the free edge lags behind the spine
uniform vec4 paper : source_color = vec4(0.93, 0.88, 0.74, 1.0);
void vertex() {
	float w = 0.158;
	float u = clamp(VERTEX.x / w, 0.0, 1.0);
	float a = mix(-0.12, 3.14159265 + 0.12, turn);
	float b = bend;
	float th = a - b * u;
	vec2 p;
	if (abs(b) < 0.001) {
		p = vec2(cos(a), sin(a)) * w * u;
	} else {
		p = vec2(sin(a) - sin(a - b * u), cos(a - b * u) - cos(a)) * w / b;
	}
	VERTEX = vec3(p.x, p.y + 0.0004, VERTEX.z);
	NORMAL = vec3(-sin(th), cos(th), 0.0);
}
void fragment() {
	// a little darker toward the fold and on the back
	ALBEDO = paper.rgb * (FRONT_FACING ? 1.0 : 0.86) * (0.9 + 0.1 * smoothstep(0.0, 0.3, UV.x));
	ROUGHNESS = 0.9;
}
"""
	_leaf_mat.shader = sh
	_leaf = MeshInstance3D.new()
	_leaf.mesh = pm
	_leaf.material_override = _leaf_mat
	_leaf.position = Vector3(0.0, 0.0165, 0.0)
	_leaf.visible = false
	_leaf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_book.add_child(_leaf)


## A glow in the casting palm (charge and release).
func _build_palm_glow() -> void:
	_palm_light = OmniLight3D.new()
	_palm_light.light_energy = 0.0
	_palm_light.omni_range = 0.9
	_palm_light.shadow_enabled = false
	_fp.add_child(_palm_light)
	_palm_glow = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.09, 0.09)
	_palm_glow.mesh = qm
	_palm_mat = StandardMaterial3D.new()
	_palm_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_palm_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_palm_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_palm_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_palm_mat.no_depth_test = false
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.25, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	_palm_mat.albedo_texture = tex
	_palm_mat.albedo_color = Color(1, 1, 1, 0)
	_palm_glow.material_override = _palm_mat
	_palm_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_palm_glow.visible = false
	_fp.add_child(_palm_glow)


var READ_POS := Vector3(-0.16, -0.19, -0.36)
var READ_ROT := Vector3(0.62, 0.3, 0.0)


## A font drawn with thicker strokes (embolden 0..1 or more).
static func _bold_font(path: String, embolden: float) -> Font:
	var v := FontVariation.new()
	v.base_font = load(path)
	v.variation_embolden = embolden
	return v


## Writes the open page of the hand-held spellbook. index 0 is the Spell Creator page.
## A new page turns over: a leaf lifts from one side (the left thumb flicks it) and lands on the other.
func show_page(spell: Dictionary, index: int, total: int, listen := "hands_free") -> void:
	if _page_left == null:
		return
	book_read = 1.8
	var tx := {foot = "%d / %d" % [index + 1, total + 1]}
	if spell.is_empty():
		tx.title = "Spell Creator"
		tx.title_col = Color(0.42, 0.1, 0.06)
		tx.left = "\nHold V and speak\nwhat your spell does,\nor press Enter\nand write it.\n\nThe forge writes it\non a new page."
		tx.right = ("Turn the page\n(mouse wheel)\nto your spells.\n\n%s" % (
			"On a spell page,\njust say its name." if listen == "hands_free" else "On a spell page,\nhold V and say its name.")) \
			if total > 0 else "Your spells\nwill be written\non the next pages."
	else:
		var col := Color(String(spell.get("colors", ["#6a2a10"])[0]))
		tx.title = String(spell.get("name", ""))
		var tc := Color(col.r * 0.55, col.g * 0.55, col.b * 0.55).lerp(Color(0.25, 0.12, 0.05), 0.35)
		# a light element (holy gold, frost white) gave a pale title that vanished on a sunlit page:
		# keep the hue, cap the brightness near the dark red of the Spell Creator title
		var lum := tc.r * 0.299 + tc.g * 0.587 + tc.b * 0.114
		if lum > 0.17:
			tc = Color(tc.r * 0.17 / lum, tc.g * 0.17 / lum, tc.b * 0.17 / lum)
		tx.title_col = tc
		var meaning := String(spell.get("meaning", ""))
		if meaning == "":
			meaning = String(spell.get("incantation", "")).left(40)
		tx.left = "\n\n\n\"%s\"\n\n%s" % [meaning, String(spell.get("flavor", "")).left(110)]
		var lines := "%s\n\nMana %d\nCooldown %.1fs\nPower %d\n\n" % [String(spell.get("element", "")).capitalize(),
			spell.get("manaCost", 0), spell.get("cooldown", 0), spell.get("power", 0)]
		var kinds: PackedStringArray = []
		for e in spell.get("effects", []):
			var t := String(e.get("type", ""))
			if not kinds.has(t):
				kinds.append(t)
		lines += ", ".join(kinds) + "\n\n" + ("Say its name" if listen == "hands_free" else "Hold V, say its name")
		tx.right = lines
	var turned := _page_idx >= 0 and index != _page_idx and is_inside_tree()
	if turned:
		# forward: the right page lifts and lands on the left (the new right page shows under it at once,
		# the left one when the leaf lands); back: the other way round
		_turn_dir = 1.0 if index > _page_idx else -1.0
		_turn = 0.0
		_thumb_lift = 1.0
		# the texts change at once (other code reads them); the side under the landing leaf stays hidden
		_hide_left = _turn_dir > 0.0
		_page_fade(0.0)
		_apply_page(tx, true, true)
	else:
		_turn = -1.0
		_page_fade(1.0)
		_apply_page(tx, true, true)
	_page_idx = index


## Shows (1) or hides (0) the page texts on the side the turning leaf lands on.
func _page_fade(k: float) -> void:
	var hidden: Array = [_page_title, _page_left] if _hide_left else [_page_right, _page_foot]
	var shown: Array = [_page_right, _page_foot] if _hide_left else [_page_title, _page_left]
	for l in hidden:
		if l:
			(l as GeometryInstance3D).transparency = 1.0 - k
	for l in shown:
		if l:
			(l as GeometryInstance3D).transparency = 0.0


## Puts page texts on the left and/or right page.
func _apply_page(tx: Dictionary, left: bool, right: bool) -> void:
	if left:
		_page_title.text = tx.title
		_page_title.modulate = tx.title_col
		_page_left.text = tx.left
	if right:
		_page_right.text = tx.right
		_page_foot.text = tx.foot


## Old name (one spell page, no page count): kept for older callers.
func write_page(spell: Dictionary, count: int) -> void:
	show_page(spell, count, count)


func set_weapon(w: Dictionary) -> void:
	weapon = w
	if _weapon_node:
		_weapon_node.queue_free()
	_weapon_node = Weapons.model(w.type)
	_r_pivot.add_child(_weapon_node)
	match String(w.type):
		"bow":
			# its grip is 12 cm off the model's origin; the string toward the archer
			_weapon_node.transform = Transform3D(Basis(Vector3.UP, -PI / 2.0), Basis(Vector3.UP, -PI / 2.0) * Vector3(0.12, 0, 0))
		"staff", "spear":
			pass
		_:
			# blades and heads face the fist's front (the edge leads a cut, the head lands where the knuckles point)
			_weapon_node.rotation = Vector3(0, PI / 2.0, 0)
	_weapon_light = OmniLight3D.new()
	_weapon_light.omni_range = 1.5
	_weapon_light.light_energy = 0.0
	_weapon_light.position = Vector3(0, Weapons.tip_len(w.type), 0)
	_weapon_node.add_child(_weapon_light)
	for mi in _weapon_node.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_layer(_weapon_node, FP_LAYER)
	# the fingers close round this handle
	if _arm_r:
		var r: float = GRIP_R.get(String(w.type), 0.02)
		var gf := _grip_frame(r)
		_arm_r.hand_in_pivot = gf.affine_inverse() * _arm_r.hand_rest()
		_grip_pose = _arm_r.fit_grip(gf.origin, gf.basis.y, r)
		_arm_r.set_pose(_grip_pose)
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


## Where spells leave: the casting (left) hand in the own view (the book's centre while it holds the book,
## the open palm while it gestures), the body's staff tip when seen from outside.
func hand_pos() -> Vector3:
	if body and not fp_view() and alive:
		return body.tip_pos()
	if _l_pivot == null:
		return eye()
	if _arm_l and gesture_free > 0.05:
		return _l_pivot.global_position.lerp(_arm_l.hand_point(Vector3(0, -0.03, -0.06)), gesture_free)
	return _l_pivot.global_position + Vector3(0, 0.1, 0)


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
	_idle_t = 0.0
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
	_idle_t = 0.0
	# the body: a charged cast is let go by the rig itself (its wind-up ends), a quick one plays the cast
	if body:
		if _body_charging:
			_body_charging = false
			body.windup = 0.0
		else:
			body.play_cast()
	var p := 0.5 + power
	_lp_v += Vector3(0.2, 0.15, -1.0) * p
	_lr_v += Vector3(-1.6, 0.6, 0.0) * p
	_rp_v += Vector3(-0.1, 0.08, -0.5) * p
	_rr_v += Vector3(-1.0, 0.0, 0.4) * p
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
	_sw_t = -1.0
	yaw = 0.0
	pitch = 0.0
	_prev_yaw = 0.0
	_prev_pitch = 0.0
	_body_charging = false
	_death_t = -1.0
	_sway = Vector3.ZERO
	_sway_v = Vector3.ZERO
	if camera:
		camera.rotation.z = 0.0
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
	_idle_t = 0.0
	_fidget = ""
	# combos: a blow soon after the last one (or still in its recovery) comes from the other side
	_sw_combo = (1 - _sw_combo) if (_sw_t >= 0.0 or _t - _sw_last < 1.1) else 0
	var sets: Array = SWINGS.get(_style(), SWINGS.slash)
	_sw_keys = sets[mini(_sw_combo, sets.size() - 1)]
	# the new blow starts from wherever the hand is now (no pop out of a recovery)
	_sw_from = _r_pivot.transform if _sw_t >= 0.0 else Transform3D()
	_sw_t = 0.0
	_sw_hold = 0.0
	_sw_hit = false
	if body:
		body.play_swing()
	Game.I.audio.play("bow_draw" if d.kind == "bow" else "swing", eye(), 0.7)


func _style() -> String:
	var d: Dictionary = Weapons.DATA.get(weapon.type, Weapons.DATA.staff)
	return String(d.style)


func _strike() -> void:
	# the swing lands: the view turns with the blow; a hit holds the arc for a moment (hit-stop)
	var d: Dictionary = Weapons.DATA[weapon.type]
	var side := 1.0 if _sw_combo == 0 else -1.0
	match d.style:
		"thrust":
			_kick_v += Vector3(-0.3, 0, 0)
		"chop":
			_kick_v += Vector3(-0.9, 0.1 * side, 0.2 * side)
		"bow":
			_kick_v += Vector3(0.5, 0, 0)
		_:
			_kick_v += Vector3(-0.2, 0.5 * side, -0.5 * side)
	# the book hand pulls back against the blow (weight)
	_lp_v += Vector3(-0.25 * side, -0.1, 0.35)
	_lr_v += Vector3(0.3, -0.4 * side, 0.0)
	var before := recoil
	recoil = -1.0
	Weapons.strike(self, weapon)
	# Weapons.strike sets recoil when the blow hit someone
	_sw_hit = recoil > -0.5 and d.kind != "bow"
	recoil = maxf(recoil, before)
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
	if input_dir.length_squared() > 0.01 or jump:
		_idle_t = 0.0
	if alive:
		var basis := Basis(Vector3.UP, yaw)
		wish = basis * Vector3(input_dir.x, 0, input_dir.y)
		if wish.length() > 1.0:
			wish = wish.normalized()
		wish *= (SPRINT if sprint and input_dir.y < 0.0 else WALK) * speed_mul()
		if jump and is_on_floor() and can_act():
			velocity.y = JUMP * (1.0 + buff("jump") * 0.6)
			Game.I.audio.play("jump", global_position, 0.4)
			# take-off: the arms are left behind for a moment, then float up
			_vy_v -= 0.6
			_dip_v -= 0.3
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


## Critically damped-ish spring on a Vector3 (sub-stepped).
static func _spring3(x: Vector3, v: Vector3, target: Vector3, k: float, c: float, dt: float) -> Array:
	var steps := int(ceil(dt / 0.01))
	var h := dt / maxf(1.0, float(steps))
	for _i in steps:
		v += ((target - x) * k - v * c) * h
		x += v * h
	return [x, v]


## A frame from a position, the weapon's direction (Y) and the fist's front (-Z).
static func _frame(p: Vector3, y: Vector3, front: Vector3) -> Transform3D:
	var yy := y.normalized()
	var f := (front - yy * front.dot(yy)).normalized()
	var z := -f
	var x := yy.cross(z).normalized()
	return Transform3D(Basis(x, yy, x.cross(yy)), p)


static func _ease_seg(t: float, kind: int) -> float:
	match kind:
		1:
			return t * t * t                       # in: a strike accelerates
		2:
			return 1.0 - pow(1.0 - t, 3.0)         # out: follow-through slows down
	return t * t * (3.0 - 2.0 * t)


## Catmull-Rom through p0..p3 at t (p1 -> p2): arcs, not straight lines.
static func _cr(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


## The right hand's frame during a swing (rest at both ends).
func _swing_frame(rest: Transform3D, wu: float) -> Transform3D:
	var ks: Array = _sw_keys
	var frames: Array[Transform3D] = [rest if _sw_from == Transform3D() else _sw_from]
	for k in ks:
		frames.append(_frame(k[0], k[1], k[2]))
	frames.append(rest)
	var ts := [0.0, wu, wu + SW_IMPACT, wu + SW_FOLLOW, wu + SW_END]
	var eases := [0, 1, 2, 0]
	var t := _sw_t
	var i := 0
	while i < 3 and t > ts[i + 1]:
		i += 1
	var u := clampf((t - ts[i]) / maxf(0.001, ts[i + 1] - ts[i]), 0.0, 1.0)
	var e := _ease_seg(u, eases[i])
	var p0: Vector3 = frames[maxi(0, i - 1)].origin
	var p1: Vector3 = frames[i].origin
	var p2: Vector3 = frames[i + 1].origin
	var p3: Vector3 = frames[mini(4, i + 2)].origin
	var q1 := frames[i].basis.get_rotation_quaternion()
	var q2 := frames[i + 1].basis.get_rotation_quaternion()
	return Transform3D(Basis(q1.slerp(q2, e)), _cr(p0, p1, p2, p3, e))


func _view(dt: float) -> void:
	rotation.y = yaw
	_t += dt
	if not alive:
		_death_view(dt)
		return
	_death_t = -1.0
	camera.position.y = height * 0.92 * size_scale
	var hs := Vector2(velocity.x, velocity.z).length()
	var on_floor := is_on_floor()
	if on_floor:
		bob += dt * hs * 1.4
	var bob_amt := minf(1.0, hs / 6.0) * (1.0 if on_floor else 0.3)
	var sprinting := hs > WALK + 1.0
	_run_k = move_toward(_run_k, 1.0 if sprinting and on_floor else 0.0, dt * 4.0)
	var sdt := minf(dt, 0.05)
	# springs: stiff and a little bouncy (overshoot, then settle)
	_kick_v += (-_kick * 140.0 - _kick_v * 13.0) * sdt
	_kick += _kick_v * sdt
	_kick = _kick.clamp(Vector3(-0.12, -0.08, -0.08), Vector3(0.12, 0.08, 0.08))
	var ch := ease(charge_k, 1.6)
	var rp_t := Vector3(0.04, 0.02, 0.025) * ch
	var rr_t := Vector3(0.18, -0.08, 0.14) * ch
	var lp_t := Vector3(0.06, 0.03, 0.03) * ch
	var lr_t := Vector3(0.2, 0.15, 0.0) * ch
	var s1 := _spring3(_rp, _rp_v, rp_t, 170.0, 15.0, sdt)
	_rp = s1[0]
	_rp_v = s1[1]
	var s2 := _spring3(_rr, _rr_v, rr_t, 170.0, 15.0, sdt)
	_rr = s2[0]
	_rr_v = s2[1]
	var s3 := _spring3(_lp, _lp_v, lp_t, 150.0, 13.0, sdt)
	_lp = s3[0]
	_lp_v = s3[1]
	var s4 := _spring3(_lr, _lr_v, lr_t, 150.0, 13.0, sdt)
	_lr = s4[0]
	_lr_v = s4[1]
	# the arms trail the view: turning drags them the other way, then they catch up (with a little overshoot)
	var wy := wrapf(yaw - _prev_yaw, -PI, PI) / maxf(dt, 0.001)
	var wp := (pitch - _prev_pitch) / maxf(dt, 0.001)
	if absf(wy) + absf(wp) > 0.05:
		_idle_t = 0.0
	_prev_yaw = yaw
	_prev_pitch = pitch
	var sway_t := Vector3(clampf(wy * 0.022, -0.09, 0.09), clampf(wp * 0.018, -0.07, 0.07), clampf(wy * 0.03, -0.12, 0.12))
	var s5 := _spring3(_sway, _sway_v, sway_t, 110.0, 14.0, sdt)
	_sway = s5[0]
	_sway_v = s5[1]
	# jump and landing: the arms' vertical spring and the view's knee-bend dip
	if not on_floor:
		_air_vy = minf(_air_vy, velocity.y)
	elif not _was_floor:
		var impact := clampf(-_air_vy / 14.0, 0.0, 1.0)
		land_dip = impact * 0.18
		_dip_v -= 0.25 + impact * 1.6
		_vy_v -= 0.3 + impact * 1.2
		if impact > 0.75:
			_narrate_once("anim_hard_landing")
		if _air_vy < -6.0:
			Game.I.audio.sfx("step", global_position, 0.7, 0.8)
		_air_vy = 0.0
	_was_floor = on_floor
	var vy_t := 0.012 if not on_floor else 0.0
	_vy_v += ((vy_t - _vy) * 120.0 - _vy_v * 11.0) * sdt
	_vy += _vy_v * sdt
	_dip_v += (-_dip * 160.0 - _dip_v * 14.0) * sdt
	_dip += _dip_v * sdt
	_dip = clampf(_dip, -0.22, 0.08)
	land_dip = move_toward(land_dip, 0.0, dt * 0.6)
	camera.position.y += _dip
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
	if on_floor and hs > 1.0:
		_step_t -= dt * hs / 2.6
		if _step_t <= 0.0:
			_step_t = 1.0
			Game.I.audio.sfx("step", global_position, 0.25, randf_range(0.9, 1.1))
	camera.fov = lerpf(camera.fov, base_fov + (6.0 if sprinting else 0.0) + fov_kick - ch * 4.0, minf(1.0, dt * (8.0 if fov_kick < 0.5 else 20.0)))
	_idle_t += dt
	_tick_fidget(dt)
	# ---- the weapon hand: rest (per weapon), locomotion, sway, then the swing
	var wt := String(weapon.type)
	var rest_k: Array = R_REST.get(wt, R_REST.staff)
	var rest := _frame(rest_k[0], rest_k[1], rest_k[2])
	# walking: a figure-eight that lags the view's bob; sprinting pumps the arm and tips the weapon forward
	var ph := bob - 0.55
	var walk_off := Vector3(sin(ph) * 0.013, -absf(sin(ph)) * 0.016 + 0.008, 0.0) * bob_amt
	var run_off := Vector3(-0.02, -0.05 + sin(ph) * 0.012, 0.05 + cos(ph) * 0.045) * _run_k
	var breath := sin(_t * TAU / 3.8)
	var idle_off := Vector3(0.0, breath * 0.0035, breath * 0.002) * (1.0 - bob_amt)
	var sway_off := Vector3(_sway.x * 0.55, -_sway.y * 0.45, 0.0)
	var p_off := walk_off + run_off + idle_off + sway_off + Vector3(0, _vy, 0)
	var r_rot := Basis.from_euler(Vector3(-0.35 * _run_k + _sway.y * 0.6 + sin(ph) * 0.03 * bob_amt, _sway.x * 0.9, -_sway.z * 0.5))
	var r_xf := Transform3D(r_rot * rest.basis, rest.origin + p_off)
	if _fidget == "flex":
		var fk := sin(clampf(_fidget_t / 1.4, 0.0, 1.0) * PI)
		r_xf = Transform3D(Basis(Vector3(0, 0, 1), -0.12 * fk) * r_xf.basis, r_xf.origin + Vector3(0.01, 0.015, 0.0) * fk)
	if _sw_t >= 0.0:
		var d: Dictionary = Weapons.DATA[weapon.type]
		var wu := maxf(0.06, float(d.windup))
		if _sw_hold > 0.0:
			_sw_hold -= dt
		else:
			var was := _sw_t
			_sw_t += dt
			if _sw_hit and was < wu + SW_IMPACT and _sw_t >= wu + SW_IMPACT:
				_sw_t = wu + SW_IMPACT
				_sw_hold = HITSTOP
				_sw_hit = false
				_kick_v += Vector3(0.15, 0.0, 0.0)
		var sw := _swing_frame(Transform3D(rest.basis, rest.origin), wu)
		r_xf = Transform3D(sw.basis, sw.origin + p_off * 0.4)
		if _sw_t >= wu + SW_END:
			_sw_t = -1.0
			_sw_last = _t
			_sw_from = Transform3D()
	# casting: the weapon hand pushes forward
	var ca := ease(cast_anim, 0.6)
	r_xf.origin += Vector3(-0.04, 0.04, -0.12) * ca
	r_xf.basis = Basis.from_euler(Vector3(-0.3, 0.05, 0.1) * ca) * r_xf.basis
	r_xf.origin += _rp - Vector3(0, 0, -recoil * 0.05)
	r_xf.basis = Basis.from_euler(_rr) * r_xf.basis
	# a wall right in front: the hands draw in and the staff comes upright, so nothing sinks into it
	_wall_k = move_toward(_wall_k, _wall_near(), dt * 3.5)
	var wk := _wall_k * _wall_k * (3.0 - 2.0 * _wall_k)
	if wk > 0.001:
		r_xf.origin += Vector3(0.03, -0.06, 0.2) * wk
		r_xf.basis = Basis(Vector3.RIGHT, 0.35 * wk) * r_xf.basis
	_r_pivot.transform = r_xf
	# ---- the book hand
	var l_walk := Vector3(-sin(ph + 0.4) * 0.011, -absf(sin(ph + 0.4)) * 0.013 + 0.007, 0.0) * bob_amt
	var l_run := Vector3(0.05, -0.04 - sin(ph) * 0.01, 0.07 - cos(ph) * 0.035) * _run_k
	var lp := L_REST_P + l_walk + l_run + idle_off * 1.2 + sway_off * 1.25 + Vector3(0, _vy * 1.2, 0)
	if book_flash > 0.0:
		lp += Vector3(0.03, 0.03, -0.04) * book_flash
	lp += Vector3(0.06, 0.04, -0.08) * ca
	var lr := L_REST_R + Vector3(-0.2 * ca + 0.25 * _run_k + _sway.y * 0.8, _sway.x * 1.1, -_sway.z * 0.6)
	# a page was turned (or the book screen is open, or the idle glance): the book comes up to be read
	var reading := (book_read > 0.0 or _fidget == "glance" or (Game.I != null and Game.I.book_open)) and ca < 0.2 and _run_k < 0.5
	read_k = lerpf(read_k, 1.0 if reading else 0.0, 1.0 - exp(-dt * 9.0))
	if read_k > 0.001:
		var rp := READ_POS
		if _fidget == "glance" and book_read <= 0.0:
			rp = READ_POS.lerp(L_REST_P, 0.45)
		lp = lp.lerp(rp + l_walk * 0.5, read_k)
		lr = lr.lerp(READ_ROT, read_k)
	if wk > 0.001:
		lp += Vector3(0.05, -0.05, 0.19) * wk
		lr.x += 0.3 * wk
	_l_pivot.position = lp + _lp
	_l_pivot.rotation = lr + _lr
	_l_base = _l_pivot.transform
	gesture_free = 0.0
	gesture_pose = "book"
	gesture_tremble = 0.0
	CastAnim.apply_fp(self)   # CASTFX hook: the spell's own cast animation on the arms
	if _grab:
		_grab_gesture()
	_update_rig(dt, ch)
	if _charging:
		_book_light.light_color = _charge_color
		_book_light.light_energy = 0.25 + ch * 0.9 + sin(Time.get_ticks_msec() * 0.03) * 0.12 * ch
		_book_light.omni_range = 1.2 + ch * 1.5
	elif weave_color.a > 0.0:
		# soft and only half tinted: a strong coloured light washes the white pages out and tints them
		_book_light.light_color = weave_color.lerp(Color(1.0, 0.9, 0.75), 0.5)
		_book_light.light_energy = 0.18 + sin(Time.get_ticks_msec() * 0.012) * 0.06
		if randf() < 0.12:
			Game.I.vfx.puff(_book.global_position + Vector3(randf() - 0.5, randf(), randf() - 0.5) * 0.15, weave_color, 0.06, 0.5, Vector3(0, 0.3, 0))
	else:
		_book_light.light_energy = book_flash * 2.0
		_book_light.omni_range = 1.2
	var en = weapon.get("enchant")
	if en is Dictionary and randf() < 0.3:
		Game.I.vfx.puff(tip_pos() + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.1, Color(en.colors[0 if randf() < 0.6 else 1]), 0.05, 0.4, Vector3(0, 0.2, 0))


## Idle fidgets: after a while without input, a glance at the book or a flex of the staff hand's fingers.
func _tick_fidget(dt: float) -> void:
	if _idle_t < _last_idle:
		_next_fidget = 7.0          # input: the next fidget waits a while again
	_last_idle = _idle_t
	if _fidget != "":
		_fidget_t += dt
		var dur := 2.2 if _fidget == "glance" else 1.4
		if _fidget_t >= dur or _idle_t < _fidget_t - 0.05 or _sw_t >= 0.0 or _charging:
			_fidget = ""
		return
	if _idle_t > _next_fidget and _sw_t < 0.0 and not _charging and CastAnim.play_of(self) == null:
		_fidget = "glance" if _fidget_n % 2 == 0 else "flex"
		_fidget_n += 1
		_fidget_t = 0.0
		_next_fidget = _idle_t + randf_range(6.0, 10.0)
		if _fidget == "glance":
			_thumb_lift = 1.0
			if _fidget_n == 1:
				_narrate_once("anim_idle_glance")


## 0..1: how close a wall is in front of the hands (two short rays from the eye).
func _wall_near() -> float:
	if not is_inside_tree() or camera == null:
		return 0.0
	var space := get_world_3d().direct_space_state
	var o := camera.global_position
	var k := 0.0
	for d in [Vector3(0, -0.15, -1), Vector3(-0.4, -0.35, -0.85), Vector3(0.35, -0.3, -0.88)]:
		var dir := (camera.global_basis * (d as Vector3)).normalized()
		var h := space.intersect_ray(PhysicsRayQueryParameters3D.create(o, o + dir * 0.9, 1))
		if not h.is_empty():
			k = maxf(k, clampf((0.9 - o.distance_to(h.position)) / 0.55, 0.0, 1.0))
	return k


## The forge is writing in the book (it must stay open and readable).
func _forge_busy() -> bool:
	for c in _book.get_children():
		if c is BookForge and (c as BookForge).busy():
			return true
	return false


## NARRATOR hook: a line the narrator may say, once per session.
var _narrated := {}


func _narrate_once(line_id: String) -> void:
	if _narrated.has(line_id):
		return
	_narrated[line_id] = true
	if Game.I and Game.I.has_method("narrate"):
		Game.I.narrate(line_id)


func _grab_gesture() -> void:
	var p := Vector3(-0.14, -0.12, -0.6) + Vector3(sin(_t * 3.1), sin(_t * 4.3), 0) * 0.006
	gesture_free = 1.0
	gesture_pose = "claw"
	gesture_tremble = 0.5
	var hand := CastAnim.hand_frame(p, Vector3(0.1, 0.25, -1.0), Vector3(0.0, -0.3, -1.0), _arm_l.hand_rest())
	_l_pivot.transform = hand * _arm_l.hand_in_pivot.affine_inverse()


## Places the book (in the hand or floating), the arms and the fingers.
func _update_rig(dt: float, ch: float) -> void:
	# the book: on the left pivot, or floating near its rest while the hand gestures
	var want_free := gesture_free
	_book_free = move_toward(_book_free, want_free, dt * (6.0 if want_free > _book_free else 4.0))
	var held := _l_pivot.transform * _book_xf()
	if _book_free > 0.001:
		var base := _l_base * _book_xf()
		var bobv := Vector3(sin(_t * 2.3) * 0.004, sin(_t * 3.1) * 0.006 + 0.035, -0.02)
		var tilt := Basis(Vector3.RIGHT, -0.18 + sin(_t * 1.7) * 0.03)
		_hover = Transform3D(Basis(tilt.get_rotation_quaternion() * base.basis.orthonormalized().get_rotation_quaternion()).scaled(Vector3.ONE * BOOK_SCALE),
			base.origin + bobv)
		var k := _book_free * _book_free * (3.0 - 2.0 * _book_free)
		_book.transform = _xf_lerp(held, _hover, k)
	else:
		_book.transform = held
	# open or shut (dead: shut), the page turn
	var open_t := 1.0 if alive else 0.0
	if alive and _run_k > 0.0 and Game.I != null and Game.I.weaving == 0 and not Game.I.book_open and not _forge_busy():
		open_t = lerpf(1.0, 0.55, _run_k)     # sprinting: the thumb keeps the book half shut
	_book_open_v += ((open_t - _book_open) * 90.0 - _book_open_v * 13.0) * minf(dt, 0.05)
	_book_open = clampf(_book_open + _book_open_v * minf(dt, 0.05), 0.0, 1.05)
	var flat := read_k * 0.08
	_book_halves[0].rotation.z = -flat
	_book_halves[1].rotation.z = flat + (1.0 - minf(_book_open, 1.0)) * (PI - 0.26)
	if _turn >= 0.0:
		_turn += dt / 0.42
		var tt := clampf(_turn, 0.0, 1.0)
		var e := tt * tt * (3.0 - 2.0 * tt)
		var tv := e if _turn_dir > 0.0 else 1.0 - e
		_leaf.visible = true
		_leaf_mat.set_shader_parameter("turn", tv)
		_leaf_mat.set_shader_parameter("bend", 0.9 * sin(PI * e) * _turn_dir)
		_page_fade(clampf((tt - 0.6) / 0.25, 0.0, 1.0))
		if _turn >= 1.0:
			_turn = -1.0
			_leaf.visible = false
	_thumb_lift = maxf(0.0, _thumb_lift - dt / 0.35)
	# fingers: the weapon hand grips (a fidget loosens it), the book hand holds the book or gestures
	if _fidget == "flex":
		var fk := sin(clampf(_fidget_t / 1.4, 0.0, 1.0) * PI)
		_arm_r.set_pose_mix(_grip_pose, "open", fk * 0.55)
	else:
		_arm_r.set_pose(_grip_pose)
	if not alive:
		_arm_l.set_pose("open")
		_arm_r.set_pose_mix(_grip_pose, "open", 0.6)
	elif gesture_free > 0.01:
		# the fingers take the book's shape again before the hand reaches it (none pass through the cover)
		_arm_l.set_pose_mix(_book_pose, gesture_pose, smoothstep(0.3, 0.8, gesture_free))
	elif _thumb_lift > 0.0:
		_arm_l.set_pose_mix(_book_pose, _book_lift, sin(_thumb_lift * PI))
	else:
		_arm_l.set_pose(_book_pose)
	_arm_l.tremble = maxf(gesture_tremble, ch * 0.8 if _charging else 0.0)
	_arm_r.tremble = ch * 0.25 if _charging else 0.0
	var grav := camera.global_basis.inverse() * Vector3.DOWN
	_arm_r.gravity = grav
	_arm_l.gravity = grav
	_arm_r.update(_r_pivot.transform, dt)
	_arm_l.update(_l_pivot.transform, dt)
	# the palm glows while charging and at the release
	var glow := 0.0
	if _charging:
		glow = 0.25 + ch * 0.9
	glow = maxf(glow, gesture_free * cast_anim * 1.2)
	if glow > 0.02:
		var palm := _arm_l.hand_point(Vector3(0.0, -0.03, -0.055))
		_palm_light.global_position = palm
		_palm_light.light_color = _charge_color
		_palm_light.light_energy = glow * (1.6 + sin(_t * 31.0) * 0.25)
		_palm_glow.visible = true
		_palm_glow.global_position = palm
		_palm_mat.albedo_color = Color(_charge_color.r, _charge_color.g, _charge_color.b, clampf(glow, 0.0, 1.0) * 0.8)
		_palm_glow.scale = Vector3.ONE * (0.7 + glow * 0.6 + sin(_t * 23.0) * 0.06)
	else:
		_palm_light.light_energy = 0.0
		_palm_glow.visible = false


static func _xf_lerp(a: Transform3D, b: Transform3D, k: float) -> Transform3D:
	var sa := a.basis.get_scale()
	var sb := b.basis.get_scale()
	var q := a.basis.orthonormalized().get_rotation_quaternion().slerp(b.basis.orthonormalized().get_rotation_quaternion(), k)
	return Transform3D(Basis(q).scaled(sa.lerp(sb, k)), a.origin.lerp(b.origin, k))


## Dead: the view falls to the ground and rolls to one side (a bounce at the bottom), the arms drop away,
## the hands open and the book shuts.
func _death_view(dt: float) -> void:
	if _death_t < 0.0:
		_death_t = 0.0
	_death_t += dt
	var k := clampf(_death_t / 0.75, 0.0, 1.0)
	var fall := k * k                                   # gravity: slow, then fast
	var bounce := sin(clampf((_death_t - 0.75) / 0.3, 0.0, 1.0) * PI) * 0.05
	var top := height * 0.92 * size_scale
	camera.position.y = lerpf(top, 0.4, fall) + bounce
	camera.rotation = Vector3(lerpf(pitch, 0.25, fall), 0.0, lerpf(0.0, 0.5, fall))
	camera.h_offset = 0.0
	camera.v_offset = 0.0
	var drop := Vector3(0, -0.6 * fall, 0.1 * fall)
	_r_pivot.position += (drop * dt * 4.0)
	_l_pivot.position += (drop * dt * 4.0)
	gesture_free = 0.0
	_update_rig(dt, 0.0)


func knockback(dir: Vector3, force: float) -> void:
	if alive and force != 0.0 and body:
		body.push(dir, absf(force) / (0.6 if statuses.has("shrink") else 1.0))
	super.knockback(dir, force)


func _on_hurt(_dealt: float, source: Actor) -> void:
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = global_position - source.global_position
	if body:
		body.hit_power = clampf(_dealt / 35.0, 0.1, 1.0)
		body.hit(dir)
	# the arms and the view jolt away from the side the blow came from
	var local := Vector3(0, 0, 1)
	if dir.length_squared() > 0.01 and camera:
		local = (camera.global_basis.inverse() * dir.normalized())
	var k := clampf(0.4 + _dealt / 30.0, 0.4, 1.4)
	_rp_v += Vector3(local.x, 0.25, local.z * 0.5) * 0.9 * k
	_lp_v += Vector3(local.x, 0.25, local.z * 0.5) * 1.1 * k
	_rr_v += Vector3(0.6, -local.x * 0.8, local.x * 1.2) * k
	_lr_v += Vector3(0.5, -local.x * 0.9, local.x * 1.0) * k
	_kick_v += Vector3(0.2 + maxf(0.0, -local.z) * 0.3, -local.x * 0.45, -local.x * 0.9) * k
	_idle_t = 0.0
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
