class_name Rig
extends Node3D
## A skinned character (knight, wizard, hooded wizard, archmage) on one shared humanoid skeleton,
## animated by blended clips (AnimationTree: a base state machine for locomotion and whole-body states,
## an upper-body action layer for casts, swings and hit reactions) and procedural layers (RigMod).
## A training dummy is a static model that wobbles. Built by tools/blender/make_skinned_chars.py and
## make_char_anims.py.
##
## Owners drive it with the legacy fields and animate(): windup > 0 = charging (cast or raised weapon),
## swing set to 1 = a blow lands, dead_t >= 0 = dead, dead_t = -1 again = alive. Statuses (freeze,
## burn, stun, levitate) are read from the parent Actor. New calls: play_cast(), play_swing(),
## push(dir, force), set_status(t, on), set_weapon(name, enchant_color), is_down(), aim_hold(seconds).
## While casting, the upper body and the weapon arm aim at look_at_point (RigMod); casts and blows wind up
## and follow through (lean and twist springs), hits jolt the body, and a body at rest breathes.
## Feet stay on the ground (foot IK on slopes and steps, hips drop), the clips play at the speed that
## keeps the planted feet still, the body banks into turns and leans with starts and stops, the feet step
## when the body turns on the spot, a hard blow staggers (owners may set hit_power before hit()), and a
## dead body settles onto the slope it fell on.

const SK := "Armature/Skeleton3D"
const ANIMS := "res://assets/models/chars/char_anims.glb"
const MODELS := "res://assets/models/chars/%s.glb"
const LOOPS := ["idle", "idle_sword", "idle_shield", "walk", "jog", "sprint", "jump_loop", "cast_idle", "stun", "levitate", "panic", "crouch_idle"]
## Long weapons held upright in the fist; the rest are held like a sword.
const POLES := ["staff", "spear", "bow"]
const FULL := ["sword_a", "sword_b", "sword_c", "stagger", "shield_bash", "throw", "punch", "slam", "roar", "zombie_scratch",
	"hook", "jab", "leap_start", "leap_land"]
const ACTS := ["cast_enter", "cast_idle", "cast_shoot", "throw", "sword_a", "sword_b", "sword_c", "hit_chest", "hit_head", "stagger", "shield_bash", "block", "punch",
	"slam", "roar", "zombie_scratch", "hook", "jab", "bow_aim", "bow_shoot", "leap_start", "leap_land"]
const BASES := ["loco", "fall", "land", "stun", "levitate", "panic", "knockdown", "get_up", "death", "death_fly",
	"sword_a", "sword_b", "sword_c", "stagger", "shield_bash", "throw", "punch", "slam", "roar", "zombie_scratch", "hook", "jab",
	"leap_start", "leap_air", "leap_land", "hover"]
## Creature bodies on the humanoid skeleton (tools/blender/make_creatures.py) and how they move:
## loco = [[clip, natural speed m/s], ...] for the blend space; guard = shield arm held up; left = weapon in
## the left hand; heavy = big pushes do not knock it down; legacy = cast and swing from windup/swing (wizards).
const PROFILES := {
	"skeleton": {loco = [["idle_sword", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]], guard = true},
	"skeleton_archer": {loco = [["idle", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]], left = true},
	"bone_lord": {loco = [["idle_sword", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]], heavy = true},
	"lich": {loco = [["hover", 0.0], ["hover", 1.6], ["hover", 4.0], ["hover", 6.6]], legacy = true, heavy = true},
	"wraith": {loco = [["hover", 0.0], ["hover", 1.6], ["hover", 4.0], ["hover", 6.6]], float = true},
	"ghoul": {loco = [["zombie_idle", 0.0], ["zombie_walk", 1.3], ["prowl", 4.6], ["prowl", 7.0]]},
	"golem": {loco = [["idle", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]], heavy = true},
	"treant": {loco = [["zombie_idle", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]], heavy = true},
}
const UPPER := ["spine_01", "spine_02", "spine_03", "neck_01", "Head", "clavicle_l", "clavicle_r", "upperarm_l", "upperarm_r",
	"lowerarm_l", "lowerarm_r", "hand_l", "hand_r"]
const FINGERS := ["index", "middle", "ring", "pinky", "thumb"]
## Action clips during which the upper body aims at look_at_point.
const AIM_ACTS := ["cast_enter", "cast_idle", "cast_shoot", "throw", "bow_aim", "bow_shoot"]
const KNOCKDOWN_FORCE := 13.0
const FLY_FORCE := 9.0
## Natural speed of each locomotion clip (m/s) for the blend space.
const LOCO := [["idle", 0.0], ["walk", 1.6], ["jog", 4.0], ["sprint", 6.6]]
## How fast the planted foot moves in each clip (m/s, measured on the ball of the foot), and the move
## speed at which the clip plays alone. Speeds in between blend and scale time so the feet keep pace.
const NAT := {"walk": 0.94, "jog": 6.0, "sprint": 8.3}
const ANCHOR := {"walk": 1.3, "jog": 6.3, "sprint": 9.0}
## Base states in which the feet do not look for the ground.
const NO_FEET := ["fall", "knockdown", "get_up", "levitate", "death", "death_fly", "leap_air", "hover", "leap_start", "leap_land"]

static var _lib: AnimationLibrary
static var _roots := {}
static var _fist_q := {}

# ---- fields other scripts read or write (kept from the rigid rig)
var parts := {}
var kind := "knight"
var weapon: Node3D
var weapon_name := ""
var anim := randf() * 10.0
var swing := 0.0
var windup := 0.0
var cast_glow: OmniLight3D
var dead_t := -1.0
var pelvis_y := 0.0
var hit_t := 0.0
var hit_local := Vector3.BACK
var fall_sign := -1.0
var combo := 0
# ---- new
var look_at_point := Vector3.INF    ## world point the head turns toward (INF = none)
var tint := Color.WHITE
var trim := Color.WHITE
var model: Node3D
var skeleton: Skeleton3D
var tree: AnimationTree
var mod: RigMod
var shield: Node3D
var _guard_w := 0.85
var _built := false
var _variant := ""
var _grip_r: BoneAttachment3D
var _grip_l: BoneAttachment3D
var _base_pb: AnimationNodeStateMachinePlayback
var _act_pb: AnimationNodeStateMachinePlayback
var _flash_t := 0.0
var _flash_mat: StandardMaterial3D
var _meshes: Array = []
var _last_pos := Vector3.ZERO
var _has_last := false
var _vel := Vector3.ZERO
var _prev_swing := 0.0
var _prev_windup := 0.0
var _charging := false
var _act := ""
var _act_t := 0.0
var _act_len := 0.0
var _act_full := false
var _act_w := 0.0
var _base := "loco"
var _air_t := 0.0
var _land_t := 0.0
var _kd_t := 0.0
var _push_force := 0.0
var _push_at := -10.0
var _push_dir := Vector3.ZERO
var _dead_mode := ""
var _fly_v := Vector3.ZERO
var _statuses := {}
var _had := {}
var _ice_mat: ShaderMaterial
var _burn_mat: ShaderMaterial
var _overlay: Material
var _hip_yaw := 0.0
var _loco_pos := 0.0
var _wobble := Vector2.ZERO
var _wobble_v := Vector2.ZERO
var _pivot: Node3D
var _enchant := Color(0, 0, 0, 0)
var _enchant_light: OmniLight3D
## Creature bodies: the profile above (empty for knights and wizards), a full-body state the owner holds
## (leap_air, get_up, ...; "" = none), the scale the stride speeds are divided by.
var profile := {}
var force_base := ""
var loco_scale := 1.0
var _grip_lh: BoneAttachment3D
## Model variant to load instead of the kind's own ("wizard_hood" ...; "" = by kind). Set before adding.
var variant := ""
# springs of the upper body: lean (forward +), twist (right shoulder forward +), flinch from hits
var _sp_lean := 0.0
var _sp_lean_v := 0.0
var _sp_twist := 0.0
var _sp_twist_v := 0.0
var _sp_flinch := 0.0
var _sp_flinch_v := 0.0
var _aim_t := 0.0
var hit_power := 0.5          ## how hard the next hit() is (0..1); owners may set it before calling hit()
var _feet_w := 0.0
var _yaw_prev := INF
var _yaw_rate := 0.0
var _turn_lag := 0.0
var _feet_yaw := 0.0
var _step_t := -1.0
var _step_sign := 1.0
var _bank := 0.0
var _bank_v := 0.0
var _pitch := 0.0
var _pitch_v := 0.0
var _prev_hv := Vector3.ZERO
var _dead_up := Vector3.UP
var _belt_book: Node3D        # wizards: a book hanging from the belt that swings as they move
var _bb_ang := Vector2.ZERO   # swing (x: forward/back, y: sideways), radians
var _bb_vel := Vector2.ZERO
var _bb_prev_p := Vector3.INF
var _bb_prev_v := Vector3.ZERO
var _bb_acc := Vector3.ZERO


static func make(kind_name: String, tint_c: Color, trim_c: Color, weapon_name_s: String) -> Rig:
	var r := Rig.new()
	r.kind = kind_name
	r.tint = tint_c
	r.trim = trim_c
	r.weapon_name = weapon_name_s
	return r


func _ready() -> void:
	_build()


func _build() -> void:
	if _built:
		return
	_built = true
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_mat.albedo_color = Color(1, 1, 1, 0)
	_variant = kind
	if kind == "wizard" and get_parent() is RemotePlayer:
		_variant = "wizard_hood"
	if variant != "":
		_variant = variant
	if kind == "dummy":
		_build_dummy()
		return
	var over := {}
	profile = PROFILES.get(kind, {})
	if not profile.is_empty():
		over = CharMats.creature_overrides(kind, tint, trim)
	elif kind == "knight":
		over["c_tabard"] = CharMats.tinted("c_tabard", tint)
		over["c_cape"] = CharMats.tinted("c_cape", tint.darkened(0.25))
		over["c_plume"] = CharMats.tinted("c_plume", tint.lightened(0.1))
		over["c_trim"] = CharMats.tinted("c_trim", trim.lerp(Color(0.85, 0.75, 0.5), 0.3))
	else:
		var robe := tint
		over["c_robe"] = CharMats.tinted("c_robe", robe)
		over["c_hat"] = CharMats.tinted("c_hat", robe.darkened(0.1))
		over["c_robe_trim"] = CharMats.tinted("c_robe_trim", trim.lerp(Color(0.85, 0.7, 0.4), 0.45))
		# eyes: a dark iris with a glint of the wizard's color, not a lamp
		over["c_eye"] = CharMats.plain(trim.darkened(0.45), 0.12, 0.0, trim, 0.9)
		over["c_gem"] = CharMats.plain(trim, 0.1, 0.0, trim, 3.0)
	var scene: PackedScene = load(MODELS % _variant)
	model = scene.instantiate()
	model.rotation.y = PI          # the models face +Z; the game faces -Z
	add_child(model)
	CharMats.apply(model, over)
	skeleton = model.get_node(SK)
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_meshes.append(mi)
	_setup_tree()
	mod = RigMod.new()
	skeleton.add_child(mod)
	mod.setup(skeleton)
	_grip_r = _attach("hand_r", _grip_transform(true))
	_grip_l = _attach("lowerarm_l", _shield_transform())
	if profile.get("left", false):
		_grip_lh = _attach("hand_l", _grip_transform(false))
	if kind == "knight" or profile.get("guard", false):
		var sh := Mats.model("res://assets/models/kite_shield.glb")
		sh.scale = Vector3.ONE * 0.75
		if kind != "knight":
			CharMats.rust(sh)
		_grip_l.get_child(0).add_child(sh)
		shield = sh
		_add_meshes(sh)
	set_weapon(weapon_name, _enchant)
	if kind == "wizard":
		_build_belt_book()
	if kind != "knight" and (profile.is_empty() or profile.get("legacy", false)):
		cast_glow = OmniLight3D.new()
		cast_glow.light_color = trim
		cast_glow.light_energy = 0.4
		cast_glow.omni_range = 3.0
		cast_glow.shadow_enabled = false
		add_child(cast_glow)


func _add_meshes(n: Node) -> void:
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_meshes.append(mi)
	if n is MeshInstance3D:
		_meshes.append(n)


func _attach(bone: String, offset: Transform3D) -> BoneAttachment3D:
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone
	skeleton.add_child(ba)
	var holder := Node3D.new()
	holder.transform = offset
	ba.add_child(holder)
	return ba


## Where a weapon sits in the right hand: the grip centre in the closed fist. In the T-pose (palm down)
## the long axis is the model's forward direction turned by a (towards the back of the hand) and b
## (towards the wrist), in degrees. The angles were fitted so the library clips hold a sword in a guard
## and a staff upright.
func _grip_transform(right: bool, a := 0.0, b := 30.0) -> Transform3D:
	var bi := skeleton.find_bone("hand_r" if right else "hand_l")
	var hand := skeleton.get_bone_global_rest(bi)
	var s := -1.0 if right else 1.0
	var origin := hand.origin + Vector3(s * 0.075, -0.025, 0.0)
	var ar := deg_to_rad(a)
	var br := deg_to_rad(b)
	var y := Vector3(-s * sin(br), sin(ar) * cos(br), cos(ar) * cos(br)).normalized()
	var x := (Vector3(s, 0, 0) - y * y.dot(Vector3(s, 0, 0))).normalized()
	var z := x.cross(y)
	var g := Transform3D(Basis(x, y, z), origin)
	return hand.affine_inverse() * g


## The kite shield on the outside of the left forearm: in the T-pose (palm down) its face looks up
## (back of the arm) and its top points forward (thumb side), so a raised forearm holds it upright.
func _shield_transform() -> Transform3D:
	var bi := skeleton.find_bone("lowerarm_l")
	var fa := skeleton.get_bone_global_rest(bi)
	var origin := fa.origin + Vector3(0.14, 0.075, -0.1)
	var g := Transform3D(Basis(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)), origin)
	return fa.affine_inverse() * g


# ---------------------------------------------------------------- animation tree
static func _library() -> AnimationLibrary:
	if _lib:
		return _lib
	var sc: PackedScene = load(ANIMS)
	var n := sc.instantiate()
	var ap: AnimationPlayer = n.find_children("*", "AnimationPlayer", true, false)[0]
	_lib = ap.get_animation_library("")
	for a in LOOPS:
		if _lib.has_animation(a):
			_lib.get_animation(a).loop_mode = Animation.LOOP_LINEAR
	# a closed fist, taken from the sword idle
	var idle: Animation = _lib.get_animation("idle_sword")
	for i in idle.get_track_count():
		if idle.track_get_type(i) != Animation.TYPE_ROTATION_3D:
			continue
		var bone := String(idle.track_get_path(i).get_concatenated_subnames())
		for f in FINGERS:
			if bone.begins_with(f):
				_fist_q[bone] = idle.rotation_track_interpolate(i, 0.0)
	n.free()
	return _lib


static func _anim_node(clip: String, backward := false) -> AnimationNodeAnimation:
	var a := AnimationNodeAnimation.new()
	a.animation = clip
	if backward:
		a.play_mode = AnimationNodeAnimation.PLAY_MODE_BACKWARD
	if NAT.has(clip):
		# gait clips share one cycle (they all start at the left foot's contact), so a blend of two
		# keeps the feet in step; the loco time scale is then cycles per second
		a.use_custom_timeline = true
		a.timeline_length = 1.0
		a.stretch_time_scale = true
		a.loop_mode = Animation.LOOP_LINEAR
	return a


## Metres moved per playback second at time scale 1: a stretched gait clip covers its stride in one
## second, any other clip moves at its blend position's speed.
static func _speed_unit(clip: String, pos: float) -> float:
	if not NAT.has(clip):
		return pos
	var lib := _library()
	var l := lib.get_animation(clip).length if lib.has_animation(clip) else 1.0
	return float(NAT[clip]) * l


static func _tree_root(idle: String, loco_set: Array = [], guard_on := false) -> AnimationNodeBlendTree:
	var key := idle if loco_set.is_empty() else idle + "|" + str(loco_set) + str(guard_on)
	if _roots.has(key):
		return _roots[key]
	if loco_set.is_empty():
		loco_set = []
		for e in LOCO:
			loco_set.append([idle if e[0] == "idle" else e[0], e[1]])
		guard_on = idle == "idle_sword"
	var root := AnimationNodeBlendTree.new()
	# base: locomotion and whole-body states
	var base := AnimationNodeStateMachine.new()
	var loco := AnimationNodeBlendTree.new()
	var bs := AnimationNodeBlendSpace1D.new()
	bs.min_space = -7.0
	bs.max_space = 8.0
	bs.sync = true
	for k in loco_set.size():
		var e: Array = loco_set[k]
		var clip: String = e[0]
		bs.add_blend_point(_anim_node(clip), e[1])
		if e[1] > 0.0 and k < loco_set.size() - 1:
			bs.add_blend_point(_anim_node(clip, true), -e[1])
	loco.add_node("bs", bs)
	var lts := AnimationNodeTimeScale.new()
	loco.add_node("ts", lts)
	loco.connect_node("ts", 0, "bs")
	loco.connect_node("output", 0, "ts")
	base.add_node("loco", loco)
	var clips := {fall = "jump_loop", land = "jump_land", stun = "stun", levitate = "levitate", panic = "panic",
		knockdown = "knockback", get_up = "get_up", death = "death", death_fly = "knockback"}
	var lib := _library()
	for s in BASES:
		if s == "loco":
			continue
		var clip2: String = clips.get(s, s)
		if not lib.has_animation(clip2):
			clip2 = "idle"
		var nd := _anim_node(clip2)
		if s == "get_up":
			var gt := AnimationNodeBlendTree.new()
			gt.add_node("a", nd)
			var ts2 := AnimationNodeTimeScale.new()
			gt.add_node("ts", ts2)
			gt.connect_node("ts", 0, "a")
			gt.connect_node("output", 0, "ts")
			base.add_node(s, gt)
		else:
			base.add_node(s, nd)
	_connect_all(base, BASES, 0.22)
	base.add_transition("Start", "loco", AnimationNodeStateMachineTransition.new())
	# action layer (upper body)
	var act := AnimationNodeStateMachine.new()
	for s in ACTS:
		act.add_node(s, _anim_node(s if lib.has_animation(s) else "cast_idle"))
	_connect_all(act, ACTS, 0.15)
	var t := AnimationNodeStateMachineTransition.new()
	t.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END
	t.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	t.xfade_time = 0.1
	act.remove_transition("cast_enter", "cast_idle")
	act.add_transition("cast_enter", "cast_idle", t)
	act.add_transition("Start", "cast_idle", AnimationNodeStateMachineTransition.new())
	var upper := AnimationNodeBlend2.new()
	upper.filter_enabled = true
	for b in UPPER:
		upper.set_filter_path(NodePath(SK + ":" + b), true)
	for side in ["l", "r"]:
		for f in FINGERS:
			for k in [1, 2, 3]:
				upper.set_filter_path(NodePath("%s:%s_0%d_%s" % [SK, f, k, side]), true)
	var ts := AnimationNodeTimeScale.new()
	root.add_node("base", base)
	root.add_node("act", act)
	root.add_node("upper", upper)
	root.add_node("ts", ts)
	root.connect_node("upper", 0, "base")
	root.connect_node("upper", 1, "act")
	if guard_on:
		# shield bearers keep the shield arm in a guard over everything else
		var guard := AnimationNodeBlend2.new()
		guard.filter_enabled = true
		for b in ["clavicle_l", "upperarm_l", "lowerarm_l", "hand_l"]:
			guard.set_filter_path(NodePath(SK + ":" + b), true)
		root.add_node("guard_pose", _anim_node("idle_shield"))
		root.add_node("guard", guard)
		root.connect_node("guard", 0, "upper")
		root.connect_node("guard", 1, "guard_pose")
		root.connect_node("ts", 0, "guard")
	else:
		root.connect_node("ts", 0, "upper")
	root.connect_node("output", 0, "ts")
	_roots[key] = root
	return root


static func _connect_all(sm: AnimationNodeStateMachine, names: Array, xfade: float) -> void:
	for a in names:
		for b in names:
			if a == b:
				continue
			var t := AnimationNodeStateMachineTransition.new()
			t.xfade_time = xfade
			t.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED
			sm.add_transition(a, b, t)


func _setup_tree() -> void:
	tree = AnimationTree.new()
	tree.add_animation_library("", _library())
	if profile.is_empty():
		tree.tree_root = _tree_root("idle_sword" if kind == "knight" else "idle")
	else:
		tree.tree_root = _tree_root(String(profile.loco[0][0]), profile.loco, profile.get("guard", false))
	tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	model.add_child(tree)
	tree.active = true
	_base_pb = tree.get("parameters/base/playback")
	_act_pb = tree.get("parameters/act/playback")
	tree.set("parameters/upper/blend_amount", 0.0)
	if _has_guard():
		tree.set("parameters/guard/blend_amount", 1.0)
	tree.set("parameters/ts/scale", 1.0)
	_base_pb.start("loco")
	_act_pb.start("cast_idle")


# ---------------------------------------------------------------- weapons
## Put a weapon (Weapons.DATA key or model name, "" for none) in the right hand. enchant_color with
## alpha > 0 makes it glow.
func set_weapon(weapon_name_s: String, enchant_color := Color(0, 0, 0, 0)) -> void:
	weapon_name = weapon_name_s
	_enchant = enchant_color
	if not _built:
		return
	if kind == "dummy":
		return
	if weapon and is_instance_valid(weapon):
		for mi in weapon.find_children("*", "MeshInstance3D", true, false):
			_meshes.erase(mi)
		weapon.queue_free()
		weapon = null
	_enchant_light = null
	if weapon_name_s == "":
		mod.fists.clear()
		mod.weapon_axis = Vector3.ZERO
		return
	weapon = Weapons.model(weapon_name_s)
	var right := _grip_lh == null
	var holder: Node3D = (_grip_r if right else _grip_lh).get_child(0)
	if weapon_name_s in POLES:
		holder.transform = _grip_transform(right, 30.0, 50.0)
		if weapon_name_s == "staff":
			weapon.position.y = 0.1       # hold the staff a little below its middle
	else:
		holder.transform = _grip_transform(true)
	holder.add_child(weapon)
	_add_meshes(weapon)
	# the weapon's long axis in the hand bone's space, so a cast can tilt it toward the target
	mod.weapon_axis = (holder.transform.basis * weapon.transform.basis * Vector3.UP).normalized() if right else Vector3.ZERO
	mod.weapon_tilt = 0.55 if weapon_name_s == "staff" else 0.25
	_set_fist("r", right)
	_set_fist("l", kind == "knight" or profile.get("guard", false) or not right)
	if enchant_color.a > 0.0:
		_enchant_light = OmniLight3D.new()
		_enchant_light.light_color = enchant_color
		_enchant_light.light_energy = 1.2
		_enchant_light.omni_range = 2.2
		_enchant_light.position = Vector3(0, Weapons.tip_len(weapon_name_s) * 0.6, 0)
		weapon.add_child(_enchant_light)
		var glow := StandardMaterial3D.new()
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		glow.albedo_color = Color(enchant_color.r, enchant_color.g, enchant_color.b) * 0.35
		for mi in weapon.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_overlay = glow


func _set_fist(side: String, on: bool) -> void:
	for bone in _fist_q:
		if not String(bone).ends_with("_" + side):
			continue
		var idx := skeleton.find_bone(bone)
		if idx < 0:
			continue
		if on:
			mod.fists[idx] = _fist_q[bone]
		else:
			mod.fists.erase(idx)


func tip_pos() -> Vector3:
	if weapon and is_instance_valid(weapon) and weapon.is_inside_tree():
		var l := Weapons.tip_len(weapon_name) if Weapons.DATA.has(weapon_name) else 0.8
		return weapon.global_transform * Vector3(0, l, 0)
	return global_position + global_transform.basis.y * 1.4


# ---------------------------------------------------------------- events
## A hit from world direction dir (the way the blow travels). color tints the flash.
func hit(dir: Vector3, color := Color.WHITE) -> void:
	var d := dir
	d.y = 0.0
	if d.length_squared() < 1e-4:
		d = -global_transform.basis.z
	hit_local = (global_transform.basis.inverse() * d.normalized()).normalized()
	hit_t = 1.0
	var pw := clampf(hit_power, 0.0, 1.0)
	hit_power = 0.5
	_sp_flinch_v += 4.0 + 8.0 * pw + randf() * 1.5
	# a blow from the side turns the shoulders with it, one from the front rocks the chest back
	_sp_twist_v += hit_local.x * (2.0 + 5.0 * pw)
	_sp_lean_v += hit_local.z * (1.0 + 3.0 * pw)
	_flash_t = 0.12
	_flash_mat.albedo_color = Color(color.r, color.g, color.b, 0.0).lerp(Color(1, 1, 1, 0), 0.4)
	if kind == "dummy":
		_wobble_v += Vector2(hit_local.z, -hit_local.x) * 3.5
		return
	if dead_t < 0.0 and _built and _kd_t <= 0.0 and not _charging:
		if pw > 0.7 and _act != "stagger" and absf(_loco_pos) < 2.0:
			_play_act("stagger", true, 0.85)       # a hard blow: the whole body staggers
		elif pw > 0.2 and _act_w < 0.5:
			_play_act("hit_head" if randf() < 0.35 else "hit_chest", false, 0.3 + 0.15 * pw)


## A push of the given force (from Actor.knockback): big ones knock the character down.
func push(dir: Vector3, force: float) -> void:
	_push_force = force
	_push_at = anim
	_push_dir = dir
	if kind == "dummy":
		var l := global_transform.basis.inverse() * dir
		_wobble_v += Vector2(l.z, -l.x).normalized() * minf(force, 20.0) * 0.4
		return
	if force >= KNOCKDOWN_FORCE * (3.0 if profile.get("heavy", false) else 1.0) and dead_t < 0.0 and _kd_t <= 0.0:
		_kd_t = 2.4
		var l2 := global_transform.basis.inverse() * Vector3(dir.x, 0, dir.z)
		if l2.length() > 0.1:
			_hip_yaw = 0.0
		_stop_act()


## Start a cast (for joined players' wizards, whose owner sends no wind-up).
func play_cast() -> void:
	_play_act("cast_shoot", false, 0.5)
	_release_kick()
	if cast_glow:
		cast_glow.light_energy = 4.0


## Keep the upper body aimed at look_at_point for a while (a beam held on a target).
func aim_hold(seconds: float) -> void:
	_aim_t = maxf(_aim_t, seconds)


## The spell leaves: the chest snaps forward past rest and springs back, the staff side comes through.
func _release_kick() -> void:
	_sp_lean_v += 4.2
	_sp_twist_v += 3.2
	_aim_t = maxf(_aim_t, 0.6)


## A weapon blow (same as setting swing to 1).
func play_swing() -> void:
	swing = 1.0


func set_status(t: String, on: bool) -> void:
	if on:
		_statuses[t] = true
	else:
		_statuses.erase(t)


## True while knocked down or getting up (the owner should not act).
func is_down() -> bool:
	return _kd_t > 0.0


func _play_act(clip: String, full: bool, length := -1.0) -> void:
	if not _built or kind == "dummy":
		return
	var cur := _act_pb.get_current_node()
	if _act_w > 0.3 and cur != clip and _act_pb.is_playing():
		_act_pb.travel(clip)
	else:
		_act_pb.start(clip, true)
	_act = clip
	_act_t = 0.0
	var a: Animation = _lib.get_animation(clip) if _lib.has_animation(clip) else null
	_act_len = length if length > 0.0 else (a.length if a else 0.5)
	_act_full = full


func _has_guard() -> bool:
	return kind == "knight" or profile.get("guard", false)


## Creatures: play an action clip (upper body, or the whole body when standing still if full).
func play_clip(clip: String, full := false, length := -1.0) -> void:
	_play_act(clip, full, length)


## Creatures: stop the action layer (an aimed bow put down).
func stop_clip() -> void:
	_stop_act()


func _stop_act() -> void:
	_act = ""
	_charging = false


# ---------------------------------------------------------------- per frame
## speed = horizontal speed (m/s); active = can act; on_floor = standing on ground.
func animate(dt: float, speed: float, active: bool, on_floor: bool) -> void:
	if not _built:
		_build()
	anim += dt
	_tick_flash(dt)
	var gp := global_position
	var v := Vector3.ZERO
	if _has_last and dt > 0.0:
		v = (gp - _last_pos) / dt
		if v.length() > 40.0:
			v = Vector3.ZERO
	_last_pos = gp
	_has_last = true
	_vel = _vel.lerp(v, minf(1.0, dt * 10.0))
	if kind == "dummy":
		_animate_dummy(dt)
		return
	var st := _gather_statuses()
	if dead_t >= 0.0:
		_animate_dead(dt, st)
		_finish(dt)
		return
	if _dead_mode != "":
		_revive()
	var frozen := st.has("freeze")
	tree.set("parameters/ts/scale", 0.0 if frozen else 1.0)
	# reactions to status changes
	if st.has("stun") and not _had.has("stun") and _kd_t <= 0.0:
		_play_act("stagger", true, 0.9)
	if (st.has("stun") or frozen) and _charging:
		_charging = false
		_act = ""
	_had = st
	# knockdown timer
	if _kd_t > 0.0 and not frozen:
		_kd_t -= dt
	# air
	if on_floor:
		if _air_t > 0.5:
			_land_t = 0.28
		_air_t = 0.0
	else:
		_air_t += dt
	_land_t = maxf(0.0, _land_t - dt)
	# swings and casts from the legacy fields
	if not frozen and (profile.is_empty() or profile.get("legacy", false)):
		_drive_actions(dt, speed, active)
	# choose the base state
	var want := "loco"
	if force_base != "" and _kd_t <= 0.0 and not st.has("stun"):
		want = force_base
	elif _kd_t > 1.55:
		want = "knockdown"
	elif _kd_t > 0.0:
		want = "get_up"
	elif st.has("stun"):
		want = "stun" if _act != "stagger" else "stagger"
	elif st.has("levitate") and not on_floor:
		want = "levitate"
	elif st.has("burn") and speed > 1.0:
		want = "panic"
	elif _air_t > 0.3:
		want = "fall"
	elif _land_t > 0.0:
		want = "land"
	elif _act != "" and _act_full and FULL.has(_act) and speed < 1.2:
		want = _act
	if not frozen:
		_travel_base(want)
	if want == "get_up":
		tree.set("parameters/base/get_up/ts/scale", 1.35)
	# locomotion blend: signed speed along the legs, hips turned toward the move direction
	var fwd := -global_transform.basis.z
	var right := global_transform.basis.x
	var hv := Vector3(_vel.x, 0, _vel.z)
	var sp := speed / loco_scale
	hv /= loco_scale
	var lf := hv.dot(fwd)
	var ls := hv.dot(right)
	var yaw_t := 0.0
	var signed_sp := sp
	if sp > 0.4 and hv.length() > 0.3:
		var ang := atan2(ls, lf)       # 0 = forward, +pi/2 = right
		if absf(ang) <= 1.75:
			yaw_t = clampf(ang, -1.25, 1.25)
		else:
			signed_sp = -sp
			var back := ang - signf(ang) * PI
			yaw_t = clampf(back, -1.1, 1.1)
	if want != "loco":
		yaw_t = 0.0
	_hip_yaw = lerpf(_hip_yaw, yaw_t, minf(1.0, dt * 8.0))
	_loco_pos = lerpf(_loco_pos, signed_sp, minf(1.0, dt * 10.0))
	if not frozen:
		var lm := _loco_map(_loco_pos)
		tree.set("parameters/base/loco/bs/blend_position", clampf(lm.x, -6.0, 7.5))
		tree.set("parameters/base/loco/ts/scale", lm.y * (0.6 if st.has("slow") else 1.0))
	# action layer weight
	var act_on := _act != "" and _act_t < _act_len
	if not act_on and _act != "" and not _charging:
		_act = ""
	if want == "knockdown" or want == "get_up" or want == "stun" or want == "levitate":
		act_on = act_on and _act == "stagger"
	_act_w = move_toward(_act_w, 1.0 if act_on else 0.0, dt * (7.0 if act_on else 4.0))
	if not frozen:
		tree.set("parameters/upper/blend_amount", _act_w)
		if _has_guard():
			var gw := 0.0 if want in ["knockdown", "get_up", "stun", "stagger", "levitate", "panic"] else 0.85
			_guard_w = move_toward(_guard_w, gw, dt * 3.0)
			tree.set("parameters/guard/blend_amount", _guard_w)
	_act_t += dt
	# procedural layers
	_ground_feet(dt, want, on_floor)
	_turn_steps(dt, want)
	_body_lean(dt, want, on_floor)
	mod.hip_yaw = -_hip_yaw + _turn_lag
	if hit_t > 0.0:
		hit_t = maxf(0.0, hit_t - dt * 4.0)
	var hl := Vector3(-hit_local.x, 0, -hit_local.z)    # model space (the model is turned by PI)
	mod.flinch_axis = Vector3.UP.cross(hl).normalized() if hl.length() > 0.1 else Vector3.RIGHT
	if not frozen:
		_tick_springs(dt, want)
	mod.flinch = _sp_flinch
	mod.lean = _sp_lean
	mod.twist = _sp_twist
	# aim the upper body and the weapon arm while casting (and a moment after), and through a held beam
	_aim_t = maxf(0.0, _aim_t - dt)
	var owner_actor := get_parent() as Actor
	if owner_actor and owner_actor.channeling > 0.0:
		_aim_t = maxf(_aim_t, 0.2)
	var casting := _charging or (AIM_ACTS.has(_act) and _act_t < _act_len) or _aim_t > 0.0
	var aim_ok := casting and look_at_point != Vector3.INF and _kd_t <= 0.0 and want in ["loco", "fall", "land", "levitate"]
	if not frozen:
		mod.aim_w = move_toward(mod.aim_w, 1.0 if aim_ok else 0.0, dt * (6.0 if aim_ok else 2.5))
		mod.arm_w = 0.0 if _grip_lh != null else (0.85 if weapon_name in ["staff", ""] else 0.55)
		var rest := want == "loco" and absf(_loco_pos) < 0.4 and _act_w < 0.2 and not _charging
		mod.idle_w = move_toward(mod.idle_w, 1.0 if rest else 0.0, dt * 2.0)
	else:
		mod.idle_w = 0.0
	var look_ok := look_at_point != Vector3.INF and want == "loco" and not frozen
	mod.look_w = move_toward(mod.look_w, 0.8 if look_ok else 0.0, dt * 3.0)
	if look_at_point != Vector3.INF:
		mod.look_point = skeleton.global_transform.affine_inverse() * look_at_point
		mod.aim_point = mod.look_point
	mod.cloth = not frozen
	if cast_glow:
		var tip := tip_pos()
		cast_glow.global_position = tip
		cast_glow.light_energy = lerpf(cast_glow.light_energy, (2.5 + sin(anim * 25.0)) if _charging else 0.4, minf(1.0, dt * 6.0))
	_finish(dt)
	_swing_belt_book(dt)
	if swing > 0.9 and _prev_swing < 0.5 and dead_t < 0.0:
		# a blow lands: the body follows the weapon through
		_sp_twist_v += 6.0
		_sp_lean_v += 2.4
	_prev_swing = swing
	_prev_windup = windup
	swing = maxf(0.0, swing - dt / 0.35)


func _finish(dt: float) -> void:
	var sk_inv := skeleton.global_basis.inverse()
	mod.vel = (sk_inv * _vel) * skeleton.global_basis.get_scale().x
	_update_overlay()
	tree.advance(dt)


func _travel_base(want: String) -> void:
	if want == _base and _base_pb.is_playing():
		return
	if not _base_pb.is_playing():
		_base_pb.start(want)
	elif FULL.has(want) and _base == want:
		pass
	else:
		_base_pb.travel(want)
	_base = want


func _drive_actions(_dt: float, speed: float, active: bool) -> void:
	var melee := kind == "knight" or (weapon_name != "" and weapon_name != "staff" and weapon_name != "bow")
	# wind-up starts
	if windup > 0.0 and _prev_windup <= 0.0 and active:
		if kind == "knight":
			var clip := "sword_a" if combo == 0 else "sword_b"
			if randf() < 0.2:
				clip = "sword_c"
			_play_act(clip, true, 0.95)
		else:
			_charging = true
			_play_act("cast_enter", false, 999.0)
	# release of a cast: the wind-up ran out
	if _charging and windup <= 0.0:
		_charging = false
		if active:
			_play_act("cast_shoot" if randf() < 0.75 else "throw", false, 0.55)
			_release_kick()
			if cast_glow:
				cast_glow.light_energy = 6.0
		else:
			_act = ""
	# a blow without a visible wind-up (joined players, puppets)
	if swing > 0.9 and _prev_swing < 0.5:
		var started := (_act.begins_with("sword") and _act_t < 0.8)
		if not started:
			if weapon_name == "bow":
				_play_act("cast_shoot", false, 0.5)
			elif melee or weapon_name == "staff":
				combo = 1 - combo
				_play_act("sword_a" if combo == 0 else "sword_b", speed < 1.2, 0.75)


## Upper-body springs. Targets: a wind-up leans back and turns the staff side away (anticipation);
## a knight's raised blade turns the shoulders back before the blow. Kicks come from releases, blows, hits.
func _tick_springs(dt: float, want: String) -> void:
	var lean_t := 0.0
	var twist_t := 0.0
	if _charging:
		lean_t = -0.08
		twist_t = -0.2
	elif kind == "knight" and _act.begins_with("sword") and _act_t < 0.3 and windup > 0.0:
		twist_t = -0.22
		lean_t = -0.04
	if want != "loco":
		lean_t = 0.0
		twist_t = 0.0
	var steps := int(ceil(dt / 0.012))
	var h := dt / maxf(1.0, float(steps))
	for _i in steps:
		_sp_lean_v += ((lean_t - _sp_lean) * 140.0) * h
		_sp_lean_v *= maxf(0.0, 1.0 - 11.0 * h)
		_sp_lean += _sp_lean_v * h
		_sp_twist_v += ((twist_t - _sp_twist) * 120.0) * h
		_sp_twist_v *= maxf(0.0, 1.0 - 10.0 * h)
		_sp_twist += _sp_twist_v * h
		_sp_flinch_v += (-_sp_flinch * 260.0) * h
		_sp_flinch_v *= maxf(0.0, 1.0 - 13.0 * h)
		_sp_flinch += _sp_flinch_v * h
	_sp_lean = clampf(_sp_lean, -0.4, 0.45)
	_sp_twist = clampf(_sp_twist, -0.5, 0.6)
	_sp_flinch = clampf(_sp_flinch, -0.25, 0.6)


func _gather_statuses() -> Dictionary:
	var out := _statuses.duplicate()
	var p := get_parent()
	if p is Actor:
		for k in (p as Actor).statuses:
			out[k] = true
	return out


# ---------------------------------------------------------------- belt book (wizards)
## A small spellbook on a strap at the left hip: cover, page block, clasp.
func _build_belt_book() -> void:
	var bi := skeleton.find_bone("pelvis")
	if bi < 0:
		return
	var pel := skeleton.get_bone_global_rest(bi)
	var ba := BoneAttachment3D.new()
	ba.bone_name = "pelvis"
	skeleton.add_child(ba)
	var hook := Node3D.new()
	# skeleton space: the model faces +Z, its left is +X; the belt sits a little below the pelvis bone
	hook.transform = pel.affine_inverse() * Transform3D(Basis(), Vector3(0.2, pel.origin.y - 0.03, 0.02))
	ba.add_child(hook)
	_belt_book = Node3D.new()
	hook.add_child(_belt_book)
	var leather := CharMats.pbr("leather", 0.25, tint.darkened(0.55).lerp(Color(0.32, 0.2, 0.12), 0.6), 0.6)
	var paper := CharMats.plain(Color(0.86, 0.8, 0.66), 0.9)
	var brass := CharMats.plain(Color(0.72, 0.55, 0.28), 0.35, 0.9)
	# the strap from the belt, then the book hanging below it (spine toward the front)
	_bb_box(Vector3(0.012, 0.07, 0.025), Vector3(0, -0.035, 0), leather)
	_bb_box(Vector3(0.045, 0.2, 0.15), Vector3(0, -0.17, 0), leather)
	_bb_box(Vector3(0.036, 0.19, 0.14), Vector3(0, -0.17, -0.006), paper)
	_bb_box(Vector3(0.05, 0.03, 0.02), Vector3(0, -0.12, -0.075), brass)
	_add_meshes(_belt_book)


func _bb_box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_belt_book.add_child(mi)


## The book swings like a pendulum from its strap: it lags behind starts and stops, sways with the
## steps and turns, and cannot swing into the leg.
func _swing_belt_book(dt: float) -> void:
	if _belt_book == null or dt <= 0.0:
		return
	var hook := _belt_book.get_parent() as Node3D
	var p := hook.global_position
	if _bb_prev_p == Vector3.INF:
		_bb_prev_p = p
	var v := (p - _bb_prev_p) / dt
	_bb_prev_p = p
	if v.length() > 30.0:
		v = _bb_prev_v
	_bb_acc = _bb_acc.lerp((v - _bb_prev_v) / dt, minf(1.0, dt * 20.0))
	_bb_prev_v = v
	if dead_t >= 0.0:
		_bb_ang = Vector2.ZERO
		_bb_vel = Vector2.ZERO
		_belt_book.transform = Transform3D()
		return
	# the model's frame (it faces +Z, left is +X), upright
	var yb := (model.global_basis.orthonormalized() if model else global_basis.orthonormalized())
	var a := yb.inverse() * _bb_acc.limit_length(35.0)
	var L := 0.17
	var steps := int(ceil(dt / 0.01))
	var h := dt / maxf(1.0, float(steps))
	for _i in steps:
		var th := _bb_ang.x
		var ph := _bb_ang.y
		# about +X: + swings the bottom toward -Z (back); about +Z: + swings it toward +X (outward)
		var acc_x := (-9.8 * sin(th) - a.y * sin(th) + a.z * cos(th)) / L
		var acc_z := (-9.8 * sin(ph) - a.y * sin(ph) - a.x * cos(ph)) / L
		_bb_vel += Vector2(acc_x, acc_z) * h
		_bb_vel *= maxf(0.0, 1.0 - 5.0 * h)
		_bb_ang += _bb_vel * h
		# the leg is inside (+X side is the hip): the book cannot swing in past hanging straight
		if _bb_ang.y < -0.04:
			_bb_ang.y = -0.04
			_bb_vel.y = absf(_bb_vel.y) * 0.3
		_bb_ang.x = clampf(_bb_ang.x, -0.9, 0.9)
		_bb_ang.y = minf(_bb_ang.y, 0.9)
	var want := Basis(Vector3(1, 0, 0), _bb_ang.x) * Basis(Vector3(0, 0, 1), _bb_ang.y)
	_belt_book.global_transform = Transform3D((yb * want).scaled(hook.global_basis.get_scale()), p)


# ---------------------------------------------------------------- feet, turns, lean
## Blend position and time scale for a signed move speed: the planted feet keep pace with the ground.
func _loco_map(v: float) -> Vector2:
	var pts: Array = LOCO if profile.is_empty() else profile.loco
	var av := absf(v)
	var sg := -1.0 if v < 0.0 else 1.0
	var p0 := float(pts[0][1])
	var a0 := 0.0
	var u0 := 0.0
	for k in range(1, pts.size()):
		var clip := String(pts[k][0])
		var pos := float(pts[k][1])
		var u := _speed_unit(clip, pos)
		var anc := float(ANCHOR.get(clip, pos))
		if av <= anc:
			var t := clampf((av - a0) / maxf(anc - a0, 1e-3), 0.0, 1.0)
			var ue := lerpf(u0, u, t)
			var ts := av / ue if ue > 0.05 else 1.0
			if u0 <= 0.0:
				ts = maxf(ts, 1.0 - t)      # from standing: the idle keeps breathing
			return Vector2(sg * lerpf(p0, pos, t), clampf(ts, 0.4, 2.2))
		p0 = pos
		a0 = anc
		u0 = u
	return Vector2(sg * p0, clampf(av / maxf(u0, 0.05), 0.4, 2.2))


## Cast a ray under each foot (near the camera only) and hand the ground to RigMod.
func _ground_feet(dt: float, want: String, on_floor: bool) -> void:
	var ok: bool = on_floor and position.y > -0.05 and not NO_FEET.has(want) and not profile.get("float", false) \
		and (profile.is_empty() or String(profile.loco[0][0]) != "hover")
	if ok and is_inside_tree():
		var cam := get_viewport().get_camera_3d()
		if cam and cam.global_position.distance_squared_to(global_position) > 45.0 * 45.0:
			ok = false
	_feet_w = move_toward(_feet_w, 1.0 if ok else 0.0, dt * (4.0 if ok else 7.0))
	mod.feet_w = _feet_w
	if _feet_w <= 0.0 or not is_inside_tree():
		mod.ground_ok = [false, false]
		return
	var sk_xf := skeleton.global_transform
	var inv := sk_xf.affine_inverse()
	var s := sk_xf.basis.get_scale().y
	var space := get_world_3d().direct_space_state
	for i in 2:
		var wp: Vector3 = sk_xf * (mod.foot_mid[i] as Vector3)
		var q := PhysicsRayQueryParameters3D.create(wp + Vector3.UP * 0.75 * s, wp + Vector3.DOWN * 0.8 * s, 1)
		var h := space.intersect_ray(q)
		if h.is_empty():
			mod.ground_ok[i] = false
			continue
		var hp: Vector3 = inv * (h.position as Vector3)
		var n: Vector3 = (inv.basis * (h.normal as Vector3)).normalized()
		if absf(hp.y) > 0.5 or n.y < 0.5:
			mod.ground_ok[i] = false      # a wall, a ledge or a hole: keep the clip
			continue
		mod.ground[i] = hp.y
		mod.ground_n[i] = n
		mod.ground_ok[i] = true


## Turning on the spot: the feet stay where they stand while the upper body turns, then step around.
func _turn_steps(dt: float, want: String) -> void:
	var f := global_transform.basis.z
	var yaw_now := atan2(f.x, f.z)
	if _yaw_prev == INF:
		_yaw_prev = yaw_now
		_feet_yaw = yaw_now
	var dy := wrapf(yaw_now - _yaw_prev, -PI, PI)
	_yaw_prev = yaw_now
	_yaw_rate = lerpf(_yaw_rate, clampf(dy / maxf(dt, 1e-3), -12.0, 12.0), minf(1.0, dt * 8.0))
	var standing := want == "loco" and absf(_loco_pos) < 0.5 and _feet_w > 0.5 and _act_w < 0.6
	var lift_l := 0.0
	var lift_r := 0.0
	if not standing:
		_turn_lag = lerpf(_turn_lag, 0.0, minf(1.0, dt * 8.0))
		_feet_yaw = yaw_now + _turn_lag
		_step_t = -1.0
	else:
		_turn_lag = wrapf(_feet_yaw - yaw_now, -PI, PI)
		if absf(_turn_lag) > 1.15:
			_turn_lag = signf(_turn_lag) * 1.15
			_feet_yaw = yaw_now + _turn_lag
		if _step_t < 0.0 and absf(_turn_lag) > 0.6:
			_step_t = 0.0
			_step_sign = -signf(_turn_lag)     # +1 = turning left
		if _step_t >= 0.0:
			_step_t += dt
			var ph := _step_t / 0.42
			_feet_yaw = lerp_angle(_feet_yaw, yaw_now, minf(1.0, dt * 9.0))
			_turn_lag = wrapf(_feet_yaw - yaw_now, -PI, PI)
			# the foot on the turning side steps first, then the other
			var first := sin(clampf(ph * 2.0, 0.0, 1.0) * PI) * 0.07
			var second := sin(clampf(ph * 2.0 - 1.0, 0.0, 1.0) * PI) * 0.06
			lift_l = first if _step_sign > 0.0 else second
			lift_r = second if _step_sign > 0.0 else first
			if ph >= 1.0:
				_step_t = -1.0
	mod.lift = [lift_l, lift_r]


## The body banks into turns and leans with starts and stops (the whole model, about the feet).
func _body_lean(dt: float, want: String, on_floor: bool) -> void:
	var hv := Vector3(_vel.x, 0, _vel.z)
	var acc := (hv - _prev_hv) / maxf(dt, 1e-3)
	_prev_hv = hv
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 1e-6 else Vector3.FORWARD
	var bank_t := 0.0
	var pitch_t := 0.0
	if want == "loco" and on_floor:
		bank_t = clampf(_yaw_rate * hv.length() * 0.02, -0.18, 0.18)
		pitch_t = clampf(acc.dot(fwd) * 0.006, -0.1, 0.1)
	var steps := int(ceil(dt / 0.012))
	var h := dt / maxf(1.0, float(steps))
	for _i in steps:
		_bank_v += ((bank_t - _bank) * 70.0 - _bank_v * 14.0) * h
		_bank += _bank_v * h
		_pitch_v += ((pitch_t - _pitch) * 90.0 - _pitch_v * 15.0) * h
		_pitch += _pitch_v * h
	# knocked down on a slope: the body lies along it, and comes upright again as it gets up
	var lie_t := _ground_up() if want == "knockdown" else Vector3.UP
	_dead_up = _dead_up.slerp(lie_t, minf(1.0, dt * (3.0 if want == "knockdown" else 2.0))).normalized()
	var lie := Basis(Quaternion(Vector3.UP, _dead_up)) if _dead_up.dot(Vector3.UP) < 0.9999 else Basis()
	model.transform.basis = lie * Basis(Vector3(0, 0, 1), _bank) * Basis(Vector3(1, 0, 0), -_pitch) * Basis(Vector3.UP, PI)


## The ground's up direction under the body, in the rig's space (UP when there is none).
func _ground_up() -> Vector3:
	if not is_inside_tree():
		return Vector3.UP
	var gp := global_position
	var h := get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(gp + Vector3.UP * 1.0, gp + Vector3.DOWN * 1.5, 1))
	if h.is_empty() or (h.normal as Vector3).y < 0.6:
		return Vector3.UP
	return (global_basis.inverse() * (h.normal as Vector3)).normalized()


## A dead body settles onto the slope under it (the clip ends lying on flat ground).
func _settle_dead(dt: float) -> void:
	if not is_inside_tree() or dead_t < 0.35:
		return
	var up := _ground_up()
	_dead_up = _dead_up.slerp(up, minf(1.0, dt * 2.5)).normalized()
	_bank = 0.0
	_pitch = 0.0
	model.transform.basis = Basis(Quaternion(Vector3.UP, _dead_up)) * Basis(Vector3.UP, PI)


# ---------------------------------------------------------------- death
func _animate_dead(dt: float, st: Dictionary) -> void:
	if _dead_mode == "":
		var fly := _push_force >= FLY_FORCE and anim - _push_at < 0.6
		_dead_mode = "fly" if fly else "fall"
		_charging = false
		_act = ""
		_kd_t = 0.0
		tree.set("parameters/ts/scale", 1.0)
		_base_pb.travel("death_fly" if fly else "death")
		_base = "death_fly" if fly else "death"
		fall_sign = -1.0
		if fly:
			# thrown back along the push (parent space), the body turned so it lands on its back
			var l := Vector3(_push_dir.x, 0, _push_dir.z)
			if l.length() < 0.1:
				l = global_transform.basis.z
			l = l.normalized()
			_fly_v = l * clampf(_push_force * 0.35, 3.0, 9.0) + Vector3(0, 3.5, 0)
			rotation.y = atan2(l.x, l.z)
	dead_t += dt
	_act_w = move_toward(_act_w, 0.0, dt * 5.0)
	tree.set("parameters/upper/blend_amount", _act_w)
	if _has_guard():
		_guard_w = move_toward(_guard_w, 0.0, dt * 5.0)
		tree.set("parameters/guard/blend_amount", _guard_w)
	mod.hip_yaw = 0.0
	mod.look_w = 0.0
	mod.flinch = 0.0
	mod.aim_w = 0.0
	mod.idle_w = 0.0
	mod.lean = 0.0
	mod.twist = 0.0
	_sp_lean = 0.0
	_sp_twist = 0.0
	_sp_flinch = 0.0
	_sp_lean_v = 0.0
	_sp_twist_v = 0.0
	_sp_flinch_v = 0.0
	if st.has("freeze") and dead_t < 0.05:
		tree.set("parameters/ts/scale", 0.0)
	if _dead_mode == "fly" and dead_t < 1.0:
		_fly_v.y -= 18.0 * dt
		position += _fly_v * dt
		if position.y < 0.0:
			position.y = 0.0
			_fly_v = _fly_v * 0.3
			_fly_v.y = 0.0
	if dead_t > 3.0:
		position.y = -minf(2.5, (dead_t - 3.0) * 0.6)
	_settle_dead(dt)


func _revive() -> void:
	_dead_mode = ""
	_dead_up = Vector3.UP
	_bank = 0.0
	_pitch = 0.0
	model.transform.basis = Basis(Vector3.UP, PI)
	_kd_t = 0.0
	_act = ""
	_charging = false
	_base_pb.start("loco")
	_base = "loco"
	tree.set("parameters/ts/scale", 1.0)
	position = Vector3(0, position.y if position.y > 0.0 else 0.0, 0)


# ---------------------------------------------------------------- looks: flash, ice, burn
func _tick_flash(dt: float) -> void:
	if _flash_t <= 0.0:
		return
	_flash_t -= dt
	_flash_mat.albedo_color.a = clampf(_flash_t / 0.12, 0.0, 1.0) * 0.7


func _update_overlay() -> void:
	var want: Material = null
	var st := _gather_statuses() if kind != "dummy" else {}
	if _flash_t > 0.0:
		want = _flash_mat
	elif st.has("freeze"):
		want = _ice()
	elif st.has("burn") and dead_t < 0.0:
		want = _burn()
	if want == _overlay:
		return
	_overlay = want
	for mi in _meshes:
		if is_instance_valid(mi):
			(mi as GeometryInstance3D).material_overlay = want


func _ice() -> ShaderMaterial:
	if _ice_mat:
		return _ice_mat
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode blend_mix, cull_back, depth_draw_always;
uniform sampler2D noise_tex : hint_default_white, repeat_enable;
void vertex() { VERTEX += NORMAL * 0.018; }
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float n = texture(noise_tex, wp.xy * 0.7 + wp.zx * 0.4).r;
	ALBEDO = mix(vec3(0.55, 0.78, 0.95), vec3(0.92, 0.98, 1.0), f * 0.8 + n * 0.25);
	ROUGHNESS = 0.06 + n * 0.25;
	SPECULAR = 0.9;
	EMISSION = vec3(0.12, 0.3, 0.45) * (f + 0.2);
	NORMAL = normalize(NORMAL + vec3(n - 0.5) * 0.6);
	ALPHA = 0.62 + 0.35 * f;
}
"""
	_ice_mat = ShaderMaterial.new()
	_ice_mat.shader = sh
	var nt := NoiseTexture2D.new()
	nt.seamless = true
	var fn := FastNoiseLite.new()
	fn.frequency = 0.05
	nt.noise = fn
	_ice_mat.set_shader_parameter("noise_tex", nt)
	return _ice_mat


func _burn() -> ShaderMaterial:
	if _burn_mat:
		return _burn_mat
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never;
void vertex() { VERTEX += NORMAL * 0.006; }
void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float n = sin(wp.y * 14.0 - TIME * 9.0 + sin(wp.x * 21.0 + TIME * 3.0) * 2.0 + sin(wp.z * 17.0) * 2.0) * 0.5 + 0.5;
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.5);
	ALBEDO = vec3(1.0, 0.42, 0.08) * (0.15 + 0.7 * n * n * n) * (0.5 + f);
}
"""
	_burn_mat = ShaderMaterial.new()
	_burn_mat.shader = sh
	return _burn_mat


# ---------------------------------------------------------------- training dummy
func _build_dummy() -> void:
	_pivot = Node3D.new()
	add_child(_pivot)
	var scene: PackedScene = load(MODELS % "dummy")
	model = scene.instantiate()
	model.rotation.y = PI
	_pivot.add_child(model)
	CharMats.apply(model)
	_add_meshes(model)


func _animate_dummy(dt: float) -> void:
	if dead_t >= 0.0:
		dead_t += dt
		# the post snaps and the dummy topples, then sinks
		var k := clampf(dead_t / 0.7, 0.0, 1.0)
		_pivot.rotation.x = -PI / 2.0 * k * k
		if dead_t > 2.0:
			position.y = -minf(2.5, (dead_t - 2.0) * 0.6)
		_update_overlay()
		return
	if _dead_mode == "" and position.y < 0.0:
		position.y = 0.0
	_wobble_v += -_wobble * 60.0 * dt
	_wobble_v *= maxf(0.0, 1.0 - 4.0 * dt)
	_wobble += _wobble_v * dt
	_wobble = _wobble.limit_length(0.5)
	_pivot.rotation = Vector3(_wobble.x, 0, _wobble.y)
	_pivot.rotation.x = _wobble.x
	_update_overlay()
