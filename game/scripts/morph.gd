class_name Morph
extends RefCounted
## A body transformation from a morph spell (spell-schema.js "morph"): up to 3 parts grow on the caster
## for a while, each with an ability.
##   wings          hold jump in the air to climb (costs mana), let go to glide; ranged foes prefer flyers
##   scorpion_tail  stings the nearest foe in reach every 1.2 s (poison)
##   claws          faster blows that rake and bleed
##   horns          attack while sprinting: a charge that knocks foes away
##   spider_legs    walk up walls and steep slopes
##   tentacles      attack: grab the aimed foe and pull it in
##   extra_arms     every spell is cast a second time at half strength
## The parts are real models (MorphParts) on the character's bones; everybody sees them. The local
## player's parts sit on its third-person body (Player.body: every camera but its own draws them, and
## their shadow shows in first person), plus first-person parts in the own view (wing edges, the
## striking tail, claws on the fists).
## Network: the spell plays on every computer, so every computer grows the same parts. Flight and
## climbing are the owner's movement. Charge and grab go to the host (MP.send_ability), which applies
## them; the tail and the claws hit on the host (Actor ignores damage elsewhere).

const FEATHERED := ["fire", "holy", "wind", "nature", "ice", "arcane", "lightning", "water"]
const GLOWY := ["fire", "holy", "lightning", "arcane", "chaos", "void"]
const FLY_DRAIN := 7.0           # mana per second while climbing
const FLY_CAP := 40.0            # m above the ground
const STING_EVERY := 1.2
const STING_RANGE := 5.5
const CHARGE_TIME := 0.45
const GRAB_RANGE := 15.0

var kinds: SpellKinds
var actor: Actor
var e: Dictionary
var ctx: Dictionary
var parts: Array = []
var t := 0.0
var dur := 20.0
var flying := false
var climbing := false
var local := false
var rig: Node3D               # the body the parts sit on (the actor's rig, Player.body for the local player)
var shadow_body: Rig          # old: always null now (the local player has a real body)
var root: Node3D              # third-person parts
var fp: Node3D                # first-person parts (local player)
var c1 := Color.WHITE
var c2 := Color.WHITE
var c3 := Color.WHITE
var mat: Material
var mat_feather: Material
var mat_chitin: Material
var mat_horn: Material
var mat_skin: Material
var style := "arcane"
var wings: Array = []         # MorphParts.Wing (everybody sees them, the player too when they come into view)
var fp_wings: Array = []      # old: none now (the real wings show in first person when they swing into view)
var wing_open := 0.0          # 0 folded at rest .. 1 spread for flight
var wing_beat := 0.0          # flap amplitude (0 = glide)
var flap := 0.0
var _reach := 0.0
var tail: MorphParts.Chain
var fp_tail: MorphParts.Chain # old: none now (the real tail strikes over the player's head)
var sting_drop: Node3D
var sting_t := 1.0
var strike := -1.0            # time since a sting started (-1 = none)
var strike_target: Actor
var strike_hit := false
var claws: Array = []
var fp_claws: Array = []      # {mi, side, k, hand}: placed in view space every frame (_tick_fp_claws)
var horns: Node3D
var legs: Array = []          # {femur, tibia, hip, foot, plant, lift, from, side, k}
var tents: Array = []         # MorphParts.Tentacle
var grab := {}                # {t, target, point, tent}
var arms: Array = []          # {upper, fore, hand, side}
var fp_arms: Array = []
var arm_cast := 0.0
var charge_t := 0.0
var charge_dir := Vector3.FORWARD
var charge_hit: Array = []
var ability_cd := {}
var ending := -1.0
var _skel: Skeleton3D
var _attach: Array = []       # bone attachments made for claws and horns
var _bones := {}
var _layers: Node3D
var _floor_angle := -1.0
var _last_pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _sound_t := 0.0


func setup(k: SpellKinds, a: Actor, eff: Dictionary, c: Dictionary) -> void:
	kinds = k
	actor = a
	e = eff
	ctx = c
	for p in eff.get("parts", ["wings"]):
		if p is String and p in Rules_parts() and not parts.has(p):
			parts.append(p)
	if parts.is_empty():
		parts = ["wings"]
	dur = clampf(float(eff.get("duration", 20.0)), 5.0, 60.0)
	local = a == Game.I.player
	style = SpellFx.style_of(eff, c.spell)
	var lk := SpellFx.look_of(c.spell, eff)
	var pal: Array = lk.pal
	c1 = SpellKinds._col(eff, pal[0] if pal.size() > 0 and pal[0] is Color else Color.WHITE)
	c2 = pal[1] if pal.size() > 1 and pal[1] is Color else c1.lightened(0.3)
	c3 = lk.accent
	var mk: String = eff.get("material", "solid")
	var glow := 0.8 if style in GLOWY else 0.0
	var flick := 1.0 if style in ["fire", "chaos"] else 0.0
	var smat := SpellFx.surface_mat(lk, "sphere", true) if mk == "core" else null
	mat_feather = smat if smat else MorphParts.material(mk, "feather" if style in FEATHERED else "membrane", c3, glow, flick)
	mat_chitin = smat if smat else MorphParts.material(mk, "chitin", c3, glow * 0.5, flick)
	mat_horn = smat if smat else MorphParts.material(mk, "horn", c3, glow * 0.4, flick)
	mat_skin = smat if smat else MorphParts.material(mk, "skin", c3, glow * 0.5, flick)
	mat = mat_chitin
	_last_pos = a.global_position
	_build()
	# growing: a flash and a swirl of the spell's colors
	var vfx: Vfx = Game.I.vfx
	vfx.burst(a.center(), 50, c1, c2, 4.0, 0.35, 0.7, Vector3.ZERO, 1.0, {spread = 1.0})
	vfx.shockwave(a.center(), c1, 2.5, 0.4, 0.06)
	kinds.sp.fx.runes(a.global_position, 1.5, c1, c2, 1.0, true, Vector3.UP, 7.0, 3.0)
	Game.I.audio.sfx("crunch", a.center(), 0.7, 0.8)
	Game.I.audio.sfx("flesh", a.center(), 0.6, 0.7)
	if not lk.layers.is_empty():
		_layers = VfxLayers.attach("linger", lk.layers, a, lk.pal, lk.seed, {duration = dur, scale = 0.6, dir = Vector3.UP})
	if has("spider_legs") and a is CharacterBody3D:
		_floor_angle = a.floor_max_angle
		a.floor_max_angle = deg_to_rad(80.0)


static func Rules_parts() -> Array:
	return ["wings", "scorpion_tail", "claws", "horns", "spider_legs", "tentacles", "extra_arms"]


func has(part: String) -> bool:
	return parts.has(part)


# ---------------------------------------------------------------- building
func _build() -> void:
	if local:
		var pl: Player = actor
		rig = pl.body if pl.body else pl
		fp = Node3D.new()
		pl.fp_root().add_child(fp)
	else:
		var r = actor.get("rig")
		rig = r if r is Node3D else actor
	var sk = rig.get("skeleton") if rig is Rig else null
	_skel = sk if sk is Skeleton3D else null
	root = Node3D.new()
	root.name = "MorphParts"
	rig.add_child(root)
	root.top_level = true
	for p in parts:
		match p:
			"wings": _build_wings()
			"scorpion_tail": _build_tail()
			"claws": _build_claws()
			"horns": _build_horns()
			"spider_legs": _build_legs()
			"tentacles": _build_tentacles()
			"extra_arms": _build_arms()
	if local:
		for gi in fp.find_children("*", "GeometryInstance3D", true, false):
			(gi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# the parts on the body: drawn by every camera but the player's own; the first-person ones only there
		(actor as Player).refresh_layers()
	root.scale = Vector3.ONE * 0.05


func _wing_style() -> String:
	return "feather" if style in FEATHERED else "membrane"


func _build_wings() -> void:
	var heat := 1.0 if style == "fire" else (0.45 if style in GLOWY else 0.0)
	var wc1 := c1
	var wc2 := c2
	if style == "fire":
		# a phoenix: crimson at the root, orange, gold toward burning tips
		wc1 = c1.lerp(Color(0.7, 0.1, 0.04), 0.45)
		wc2 = c2.lerp(Color(1.0, 0.85, 0.45), 0.25)
	for s in [1.0, -1.0]:
		var w := MorphParts.Wing.new(s, _wing_style(), wc1, wc2, c3, mat_feather, 1.15)
		w.set_heat(heat)
		root.add_child(w.node)
		wings.append(w)
		# the wings are drawn in the player's own view too (they come into it as they beat)
		w.node.set_meta("own_layer", true)


## The scorpion tail: six chitin segments (longer and thicker toward the end, like a real one), then the
## telson. TAIL_IDLE / TAIL_STRIKE: each joint's bend in degrees (the first from straight up).
const TAIL_LENS := [0.27, 0.27, 0.28, 0.3, 0.31, 0.33]
const TAIL_RAD := [0.105, 0.098, 0.092, 0.088, 0.086, 0.085, 0.08]
const TAIL_IDLE := [98.0, -24.0, -30.0, -33.0, -34.0, -32.0, -36.0]
const TAIL_COCK := [104.0, -28.0, -36.0, -39.0, -40.0, -38.0, -50.0]
const TAIL_STRIKE := [18.0, -10.0, -12.0, -12.0, -12.0, -10.0, -18.0]


func _tail_chain(scale: float) -> MorphParts.Chain:
	var lens: Array = TAIL_LENS.map(func(x: float) -> float: return x * scale)
	var rad: Array = TAIL_RAD.map(func(x: float) -> float: return x * scale)
	# dark glossy carapace, the underside and the joints in the element's color
	var shell := c1.darkened(0.82).lerp(Color(0.05, 0.04, 0.035), 0.5)
	var tint_c := c1.lerp(c2, 0.3)
	var ch := MorphParts.Chain.new(lens, rad, mat_chitin, shell, tint_c, "scorpion")
	var last: Node3D = ch.joints[ch.joints.size() - 1]
	var end := Node3D.new()
	end.position = Vector3(0, float(lens[lens.size() - 1]) * 0.97, 0)
	last.add_child(end)
	var telson := MorphParts.stinger(scale, shell, tint_c, c3.lerp(c2, 0.3), mat_chitin, mat_horn)
	end.add_child(telson)
	ch.joints.append(end)
	ch.lengths.append(float((telson.get_meta("tip") as Vector3).length()))
	sting_drop = telson.get_meta("drop")
	return ch


func _build_tail() -> void:
	tail = _tail_chain(1.15)
	root.add_child(tail.root)
	# seen by the player too: it arches over the head and strikes past it into the view
	tail.root.set_meta("own_layer", true)
	if style in GLOWY or style == "poison":
		var l := OmniLight3D.new()
		l.light_color = c3.lerp(c2, 0.3)
		l.light_energy = 0.6
		l.omni_range = 1.6
		l.shadow_enabled = false
		sting_drop.add_child(l)


func _bone_attach(bone: String) -> BoneAttachment3D:
	if _skel == null or _skel.find_bone(bone) < 0:
		return null
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone
	_skel.add_child(ba)
	_attach.append(ba)
	return ba


## A holder under a bone attachment, so a part placed in the body frame (+X right, +Y up, +Z back,
## metres, at the bone's rest position + off) follows the bone as it animates.
func _bone_holder(bone: String, off: Vector3) -> Node3D:
	var ba := _bone_attach(bone)
	if ba == null:
		return null
	var bi := _skel.find_bone(bone)
	var rest := _skel.get_bone_global_rest(bi)
	var s := _skel.global_transform.basis.get_scale().x / maxf(0.001, rig.global_transform.basis.get_scale().x)
	s = s if s > 0.0001 else 1.0
	# skeleton space: the model faces +Z, so the body frame is turned half a circle
	var b := Basis(Vector3.UP, PI)
	var desired := Transform3D(b.scaled(Vector3.ONE / s), rest.origin + b * off / s)
	var h := Node3D.new()
	h.transform = rest.affine_inverse() * desired
	ba.add_child(h)
	return h


## Claws: dark keratin at the root, pale and sharp at the point, a little flat like blades.
func _claw_mesh(l: float, r: float, bend: float) -> ArrayMesh:
	var pts: Array = []
	var rad: Array = []
	var n := 12
	for i in n:
		var t := float(i) / (n - 1)
		var a := t * bend
		pts.append(Vector3(0, sin(a) / maxf(bend, 0.01) * l, -(1.0 - cos(a)) / maxf(bend, 0.01) * l))
		rad.append(r * pow(1.0 - t, 0.7) + 0.0015)
	var root_c := Color(0.1, 0.08, 0.07).lerp(c1.darkened(0.6), 0.25)
	var tip_c := Color(0.86, 0.8, 0.68).lerp(c3, 0.15)
	return MorphParts.tube(pts, rad, 10, root_c, tip_c, true, 0.55)


func _build_claws() -> void:
	for side in [1.0, -1.0]:
		var h := _bone_holder("hand_r" if side > 0.0 else "hand_l", Vector3.ZERO)
		if h == null:
			continue
		# in the rest pose (T-pose, palms down) the fingers point out to the side: claws follow them
		for k in 3:
			var mi := MeshInstance3D.new()
			mi.mesh = _claw_mesh(0.34, 0.036, 1.15)     # ART: larger, so they read at play distance
			mi.material_override = mat_horn
			# body frame: right hand fingers along +X
			var y := Basis(Vector3(0, 0, 1), -PI / 2.0 * side)          # mesh +Y -> out along the fingers
			mi.transform = Transform3D(y, Vector3(side * 0.12, 0.015, (k - 1) * 0.034))
			h.add_child(mi)
			claws.append(mi)
	if fp:
		var pl: Player = actor
		for side in [1.0, -1.0]:
			var hand: Node3D = pl.fp_hand(side > 0.0)
			for k in 3:
				var mi := MeshInstance3D.new()
				mi.mesh = _claw_mesh(0.2, 0.021, 1.2)
				mi.material_override = mat_horn
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				hand.add_child(mi)
				claws.append(mi)
				fp_claws.append({mi = mi, side = side, k = k, hand = hand})


## First-person claws: out of the knuckles of each fist, forward, outward and a little up, curving down
## like a cat's, so they show beside the staff and the book.
func _tick_fp_claws(grow: float) -> void:
	var pl: Player = actor
	var cb := pl.camera.global_basis.orthonormalized()
	for e2 in fp_claws:
		var mi: MeshInstance3D = e2.mi
		var hand: Node3D = e2.hand
		if not is_instance_valid(mi) or not is_instance_valid(hand):
			continue
		var side: float = e2.side
		var k: int = e2.k
		var dir := (cb * Vector3(0.95 * side, 0.65 - k * 0.14, -0.7)).normalized()
		var up := cb.y
		var z := (up - dir * up.dot(dir)).normalized()
		var b := Basis(dir.cross(z), dir, z).scaled_local(Vector3.ONE * maxf(grow, 0.01))
		var o: Vector3 = hand.global_position + cb * Vector3(0.05 * side, 0.05 - k * 0.022, -0.02)
		mi.global_transform = Transform3D(b, o)


func _build_horns() -> void:
	var h := _bone_holder("Head", Vector3(0, 0.16, 0.0))     # ART: at the temples (the bone starts at the neck), under a hat's brim
	if h == null:
		h = Node3D.new()
		root.add_child(h)
	horns = h
	for side in [1.0, -1.0]:
		var mi := MeshInstance3D.new()
		# dark at the root, ivory toward the point, a breath of the element's color
		mi.mesh = MorphParts.horn(side, 2.9, 0.8, 0.09, Color(0.16, 0.12, 0.1).lerp(c1.darkened(0.5), 0.2),
			Color(0.88, 0.82, 0.7).lerp(c3, 0.12))
		mi.material_override = mat_horn
		h.add_child(mi)


## A spider leg segment: a chitin plate like the tail's for the thigh, a long tapering shin with a
## hooked tip. Dark shell, the element's color on the joints and the underside.
func _leg_mesh(l: float, r0: float, r1: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var shell := c1.darkened(0.82).lerp(Color(0.05, 0.04, 0.035), 0.5)
	var tint_c := c1.lerp(c2, 0.3)
	if r1 > 0.02:
		mi.mesh = MorphParts.tail_segment(l, r0, r1, shell, tint_c, 0.0)
	else:
		var pts: Array = []
		var rad: Array = []
		for i in 9:
			var t := i / 8.0
			pts.append(Vector3(0, t * l, -sin(t * PI) * 0.05 * l - t * t * t * 0.06 * l))
			rad.append(lerpf(r0, r1, pow(t, 0.8)) * (1.0 + 0.25 * maxf(0.0, sin(t * PI * 5.0)) * (1.0 - t)))
		mi.mesh = MorphParts.tube(pts, rad, 10, shell, shell.lerp(tint_c, 0.5), true, 0.85)
	mi.material_override = mat_chitin
	root.add_child(mi)
	return mi


func _build_legs() -> void:
	var i := 0
	for side in [1.0, -1.0]:
		for k in 2:
			var leg := {femur = _leg_mesh(0.95, 0.055, 0.04), tibia = _leg_mesh(1.2, 0.04, 0.008), side = side, k = k,
				plant = Vector3.INF, from = Vector3.ZERO, lift = 1.0, phase = 0.5 * float((k + (1 if side > 0.0 else 0)) % 2),
				hip = Vector3(side * 0.14, -0.05, 0.1 + k * 0.08), knee = Vector3.ZERO}
			var joint := MeshInstance3D.new()
			# the knee: a dark knuckle of chitin (a short fat tube, so it carries the palette)
			var shell := c1.darkened(0.82).lerp(Color(0.05, 0.04, 0.035), 0.5)
			joint.mesh = MorphParts.tube([Vector3(0, -0.06, 0), Vector3(0, -0.02, 0), Vector3(0, 0.03, 0), Vector3(0, 0.06, 0)],
				[0.035, 0.062, 0.06, 0.03], 10, shell, shell.lerp(c1, 0.35), true)
			joint.material_override = mat_chitin
			root.add_child(joint)
			leg.joint = joint
			legs.append(leg)
			i += 1


func _build_tentacles() -> void:
	for i in 4:
		var tn := MorphParts.Tentacle.new(c1, c2.lerp(c3, 0.3), 0.075, mat_skin)
		root.add_child(tn.node)
		tents.append(tn)


func _arm_parts(parent: Node3D, scale: float) -> Dictionary:
	var upper := MeshInstance3D.new()
	upper.mesh = MorphParts.tube([Vector3.ZERO, Vector3(0, 0.16, 0), Vector3(0, 0.32, 0)], [0.05 * scale, 0.055 * scale, 0.04 * scale], 9, c1, c1.lerp(c2, 0.3))
	upper.material_override = mat_skin
	parent.add_child(upper)
	var fore := MeshInstance3D.new()
	fore.mesh = MorphParts.tube([Vector3.ZERO, Vector3(0, 0.15, 0), Vector3(0, 0.3, 0)], [0.04 * scale, 0.042 * scale, 0.03 * scale], 9, c1.lerp(c2, 0.3), c2)
	fore.material_override = mat_skin
	parent.add_child(fore)
	var hand := Node3D.new()
	parent.add_child(hand)
	var palm := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.045 * scale
	sm.height = 0.07 * scale
	sm.radial_segments = 10
	sm.rings = 5
	palm.mesh = sm
	palm.material_override = mat_skin
	hand.add_child(palm)
	for f in 4:
		var fi := MeshInstance3D.new()
		fi.mesh = MorphParts.claw(0.09 * scale, 0.012 * scale, 0.9, c2, c3)
		fi.material_override = mat_horn
		fi.position = Vector3((f - 1.5) * 0.02 * scale, 0.03 * scale, 0)
		fi.rotation.x = -0.2
		hand.add_child(fi)
	return {upper = upper, fore = fore, hand = hand}


func _build_arms() -> void:
	for side in [1.0, -1.0]:
		var a := _arm_parts(root, 1.0)
		a.side = side
		arms.append(a)
		if fp:
			var f := _arm_parts(fp, 0.8)
			f.side = side
			fp_arms.append(f)


# ---------------------------------------------------------------- per frame
func _bone_pos(bone: String, def: Vector3) -> Vector3:
	if _skel == null:
		return actor.global_position + def
	var bi: int = _bones.get(bone, -2)
	if bi == -2:
		bi = _skel.find_bone(bone)
		_bones[bone] = bi
	if bi < 0:
		return actor.global_position + def
	return _skel.global_transform * _skel.get_bone_global_pose(bi).origin


func body_basis() -> Basis:
	return Basis(Vector3.UP, actor.yaw)


## False when the morph is over (then it has cleaned up).
func tick(dt: float) -> bool:
	if not is_instance_valid(actor) or not is_instance_valid(root):
		finish(true)
		return false
	t += dt
	var dead := not actor.alive
	if ending < 0.0 and (t >= dur or dead):
		ending = 0.0
		_shed()
	if ending >= 0.0:
		ending += dt
		if ending > 0.5:
			finish(true)
			return false
	var grow := minf(1.0, t / 0.6)
	grow = 1.0 - pow(1.0 - grow, 3.0)
	if ending >= 0.0:
		grow = maxf(0.0, 1.0 - ending / 0.5)
	var v := (actor.global_position - _last_pos) / maxf(dt, 0.001)
	_last_pos = actor.global_position
	if v.length() > 60.0:
		v = Vector3.ZERO
	_vel = _vel.lerp(v if not local else actor.velocity, minf(1.0, dt * 8.0))
	var B := body_basis()
	var sc := grow * actor.size_scale
	root.global_transform = Transform3D(B.scaled(Vector3.ONE * maxf(sc, 0.01)), actor.global_position)
	if horns:
		horns.scale = Vector3.ONE * maxf(grow, 0.01)
	for c in claws:
		if is_instance_valid(c):
			c.scale = Vector3.ONE * maxf(grow, 0.01)
	if not fp_claws.is_empty():
		_tick_fp_claws(grow)
	var inv := root.global_transform.affine_inverse()
	if not wings.is_empty():
		_tick_wings(dt, inv)
	if tail:
		_tick_tail(dt, inv)
	if not legs.is_empty():
		_tick_legs(dt, B, sc)
	if not tents.is_empty():
		_tick_tentacles(dt, inv)
	if not arms.is_empty():
		_tick_arms(dt, inv)
	if charge_t > 0.0:
		_tick_charge(dt)
	for k in ability_cd.keys():
		ability_cd[k] -= dt
	if fp:
		fp.visible = actor.alive
		_fp_layers()
	return true


var _fp_seen := -1


## The player's own view shows the real wings and tail (they beat and strike into it), except when
## looking down, where their roots would hang in the air without the body (hidden from that camera).
func _fp_layers() -> void:
	var pl: Player = actor
	var see := 1 if pl.pitch > -0.55 else 0
	if see == _fp_seen:
		return
	_fp_seen = see
	var mask := 1 if see == 1 else Player.BODY_LAYER
	var nodes: Array = []
	for w in wings:
		nodes.append((w as MorphParts.Wing).node)
	if tail:
		nodes.append(tail.root)
	for n in nodes:
		for vi in (n as Node).find_children("*", "VisualInstance3D", true, false):
			(vi as VisualInstance3D).layers = mask


# ---- wings
func air_height() -> float:
	var p := actor.global_position
	return p.y - kinds.sp.ground_at(p.x, p.z, p.y + 0.5)


func _tick_wings(dt: float, inv: Transform3D) -> void:
	var on_floor := false
	if local:
		on_floor = (actor as CharacterBody3D).is_on_floor()
	else:
		on_floor = air_height() < 0.5 and absf(_vel.y) < 1.5
	var up := _vel.y > 0.6 or (local and climbing)
	var hs := Vector2(_vel.x, _vel.z).length()
	var open_t := 0.0
	var beat_t := 0.0
	var rate := 0.0
	if on_floor:
		flying = false
		# folded up and back; running lifts them a little
		open_t = clampf((hs - 3.0) * 0.03, 0.0, 0.15)
		rate = 0.5
	elif up:
		flying = true
		open_t = 1.0
		beat_t = 1.0
		rate = 2.3
	else:
		# gliding: spread, a slow lazy beat now and then
		flying = true
		open_t = 1.0
		beat_t = 0.18
		rate = 0.7
	wing_open = move_toward(wing_open, open_t, dt * (3.2 if open_t > wing_open else 1.8))
	wing_beat = lerpf(wing_beat, beat_t, minf(1.0, dt * 5.0))
	var prev := flap
	flap += dt * TAU * rate
	if up and fmod(prev, TAU) < PI * 0.5 and fmod(flap, TAU) >= PI * 0.5 and _sound_t <= 0.0:
		_sound_t = 0.3
		Game.I.audio.sfx("whoosh", actor.center(), 0.45, 0.6)
	_sound_t -= dt
	var back := _bone_pos("spine_03", Vector3(0, 1.4, 0))
	var bl := inv * back
	# in the player's own view the downstroke sweeps further forward: the wing tips flash into the
	# lower corners with each beat (other cameras see the normal stroke)
	_reach = move_toward(_reach, 1.0 if local and flying and (actor as Player).fp_view() else 0.0, dt * 3.0)
	var reach := _reach
	for w in wings:
		var ww: MorphParts.Wing = w
		ww.node.position = bl + Vector3(0.1 * ww.side, 0.04, 0.12)
		ww.pose_flight(wing_open, wing_beat, flap, t, reach)
	if style == "fire" and randf() < 0.5 and not wings.is_empty():
		# burning feathers shed embers
		var ww: MorphParts.Wing = wings[randi() % 2]
		if not ww.tips.is_empty():
			var p: Vector3 = ww.node.global_transform * (ww.tips[randi() % ww.tips.size()] as Vector3)
			Game.I.vfx.flame(p, Vector3(randf() - 0.5, 1.2, randf() - 0.5), c1.lerp(c3, randf()), randf_range(0.12, 0.24), 0.45, 1.2, 0.3)
	elif randf() < 0.15 and not wings.is_empty():
		var ww: MorphParts.Wing = wings[randi() % 2]
		if not ww.tips.is_empty():
			var p: Vector3 = ww.node.global_transform * (ww.tips[randi() % ww.tips.size()] as Vector3)
			Game.I.vfx.glow(p, Vector3(0, -0.3, 0), c3, 0.05, 0.7, 0.6)


## Player movement with wings or spider legs. Called by Player.tick before it moves. Returns the
## steering acceleration to use.
func player_move(dt: float, input_dir: Vector2, jump: bool, accel: float) -> float:
	var p: Player = actor
	climbing = false
	if ending >= 0.0 or not p.alive or not p.can_act():
		return accel
	if charge_t > 0.1:
		p.velocity.x = charge_dir.x * 19.0
		p.velocity.z = charge_dir.z * 19.0
		return 0.0
	if has("spider_legs") and p.is_on_wall() and input_dir.y < -0.1:
		# walk up walls: hold forward against them
		p.velocity.y = maxf(p.velocity.y, 5.5)
		climbing = true
	if has("wings") and not p.is_on_floor():
		var gnd := air_height()
		if jump and p.mana > 1.0 and gnd < FLY_CAP:
			p.velocity.y = move_toward(p.velocity.y, 7.0, 34.0 * dt) + Actor.GRAVITY * dt
			p.mana = maxf(0.0, p.mana - FLY_DRAIN * dt)
			climbing = true
		else:
			# glide: most of gravity is held up by the wings, the fall is slow
			p.velocity.y += Actor.GRAVITY * dt * 0.8
			p.velocity.y = maxf(p.velocity.y, -3.2)
		if gnd > FLY_CAP:
			p.velocity.y = minf(p.velocity.y, 0.0)
		flying = true
		return accel * 2.5
	return accel


# ---- scorpion tail
## k: 0 rest .. 1 struck out; cock: 0..1 the curl tightens before the strike; each joint lags a little
## behind the one before (a whip), and the rest pose sways and breathes.
func _tail_pose(ch: MorphParts.Chain, st: float, aim_yaw: float, aim_pitch: float) -> void:
	var hs := Vector2(_vel.x, _vel.z).length()
	var n := ch.joints.size()
	for i in n:
		var k := 0.0
		var cock := 0.0
		if st >= 0.0:
			var ti := st - i * 0.012
			cock = clampf(ti / 0.05, 0.0, 1.0) * (1.0 - clampf((ti - 0.05) / 0.04, 0.0, 1.0))
			k = clampf((ti - 0.05) / 0.08, 0.0, 1.0) if ti < 0.24 else maxf(0.0, 1.0 - (ti - 0.24) / 0.35)
			k = k * k * (3.0 - 2.0 * k)
		var idle_a := lerpf(float(TAIL_IDLE[i]), float(TAIL_COCK[i]), cock)
		var a := deg_to_rad(lerpf(idle_a, float(TAIL_STRIKE[i]), k))
		var rest := 1.0 - k
		# a slow wave runs up the tail; walking adds a bob
		var wave := sin(t * 1.9 - i * 0.55) * (0.035 + 0.012 * i) * rest
		var bob := sin(t * 9.0 - i * 0.7) * 0.02 * clampf(hs / 5.0, 0.0, 1.0) * rest
		var lat := sin(t * 1.3 - i * 0.6) * 0.045 * rest
		var j: Node3D = ch.joints[i]
		if i == 0:
			j.transform.basis = Basis(Vector3.UP, aim_yaw * k + lat * 2.0) * Basis(Vector3.RIGHT, a + aim_pitch * k + wave)
		else:
			j.transform.basis = Basis(Vector3.FORWARD, lat) * Basis(Vector3.RIGHT, a + wave + bob)


func _tick_tail(dt: float, inv: Transform3D) -> void:
	var pel := _bone_pos("pelvis", Vector3(0, 1.0, 0))
	tail.root.position = inv * pel + Vector3(0, 0.04, 0.17)
	sting_t -= dt
	var aim_yaw := 0.0
	var aim_pitch := 0.0
	if strike >= 0.0:
		strike += dt
		if is_instance_valid(strike_target):
			var to: Vector3 = body_basis().inverse() * (strike_target.center() - actor.center())
			aim_yaw = clampf(atan2(-to.x, -to.z), -1.2, 1.2)
			aim_pitch = clampf(-atan2(to.y, Vector2(to.x, to.z).length()) * 0.6, -0.5, 0.6)
		if strike >= 0.15 and not strike_hit:
			strike_hit = true
			_sting_hit()
		if strike > 0.55:
			strike = -1.0
	elif sting_t <= 0.0 and actor.alive and ending < 0.0:
		sting_t = 0.25
		var tg := _sting_target()
		if tg:
			strike = 0.0
			strike_hit = false
			strike_target = tg
			sting_t = STING_EVERY
			Game.I.audio.sfx("whoosh", actor.center() + Vector3(0, 1, 0), 0.5, 1.6)
	_tail_pose(tail, strike, aim_yaw, aim_pitch)
	if is_instance_valid(sting_drop):
		# the venom drop pulses, swells before a sting and now and then drips
		var pulse := 1.0 + 0.15 * sin(t * 6.0) + (0.6 if strike >= 0.0 and strike < 0.2 else 0.0)
		sting_drop.scale = Vector3.ONE * pulse
		if randf() < dt * 1.2:
			Game.I.vfx.glow(sting_drop.global_position, Vector3(0, -1.2, 0), c3.lerp(c2, 0.3), 0.03, 0.6, 0.9)


func _sting_target() -> Actor:
	var c := actor.center()
	var best: Actor = null
	var bd := STING_RANGE
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == actor.team:
			continue
		var d: float = a.center().distance_to(c)
		if d < bd and kinds.sp.line_of_sight(c + Vector3(0, 0.8, 0), a.center()):
			bd = d
			best = a
	return best


func _sting_hit() -> void:
	var a := strike_target
	if not is_instance_valid(a) or not a.alive:
		return
	var tip := tail.tip() if tail else actor.center()
	if is_instance_valid(sting_drop):
		tip = sting_drop.global_position
	var p := a.center()
	kinds.sp.fx.bolt(tip, p, c3, 0.04, 0.15, false)
	Game.I.vfx.burst(p, 16, c3, c1, 4.0, 0.25, 0.4)
	Game.I.audio.sfx("flesh", p, 0.7)
	Game.I.audio.sfx("blade", p, 0.4, 1.4)
	a.take_damage(8.0, actor, c3)
	a.apply_status({type = "poison", duration = 2.5, strength = 0.6}, actor)
	kinds.stats.stings = int(kinds.stats.get("stings", 0)) + 1


# ---- spider legs
func _tick_legs(dt: float, B: Basis, sc: float) -> void:
	var pos := actor.global_position
	var back := _bone_pos("spine_02", Vector3(0, 1.2, 0))
	var moving := Vector2(_vel.x, _vel.z).length()
	var on_floor := air_height() < 0.4
	var fwd_v := Vector3(_vel.x, 0, _vel.z) * 0.18
	for leg in legs:
		var side: float = leg.side
		var hip: Vector3 = back + B * ((leg.hip as Vector3) * sc)
		var rest := pos + B * Vector3(side * 1.15, 0, -0.55 + leg.k * 1.0) * sc + fwd_v
		rest.y = kinds.sp.ground_at(rest.x, rest.z, pos.y + 1.2)
		var want := rest
		if not on_floor or climbing:
			# in the air the legs curl up; on a wall they reach forward onto it
			want = hip + B * Vector3(side * 0.75, -0.55, -0.3 + leg.k * 0.5) * sc
			if climbing:
				want = hip + B * Vector3(side * 0.7, 0.2 - leg.k * 0.6, -0.8) * sc
			leg.plant = want
			leg.lift = 1.0
		if leg.plant == Vector3.INF:
			leg.plant = want
		if on_floor and not climbing:
			if leg.lift >= 1.0 and (leg.plant as Vector3).distance_to(want) > 0.45 * sc + moving * 0.04:
				# the other leg of the pair must be down first
				var ok := true
				for o in legs:
					if o != leg and o.side != side and o.k == leg.k and o.lift < 1.0:
						ok = false
				if ok:
					leg.from = leg.plant
					leg.lift = 0.0
					leg.to = want
			if leg.lift < 1.0:
				leg.lift = minf(1.0, leg.lift + dt / 0.16)
				var a: Vector3 = (leg.from as Vector3).lerp(leg.to, leg.lift)
				a.y += sin(leg.lift * PI) * 0.35 * sc
				leg.plant = a
				if leg.lift >= 1.0 and randf() < 0.6:
					Game.I.audio.sfx("step", leg.plant, 0.15, 1.6)
		var foot: Vector3 = leg.plant
		var pole := hip + B * Vector3(side * 0.6, 1.1, 0.0) * sc
		var knee := MorphParts.knee(hip, foot, 0.95 * sc, 1.2 * sc, pole)
		MorphParts.span(leg.femur, hip, knee, 0.95)
		MorphParts.span(leg.tibia, knee, foot, 1.2)
		leg.femur.global_transform.basis = leg.femur.global_transform.basis.scaled(Vector3(sc, 1, sc)) if sc < 0.999 else leg.femur.global_transform.basis
		(leg.joint as Node3D).global_position = knee


# ---- tentacles
func _tick_tentacles(dt: float, inv: Transform3D) -> void:
	var pel := inv * _bone_pos("pelvis", Vector3(0, 1.0, 0))
	var n := MorphParts.Tentacle.RINGS
	for i in tents.size():
		var tn: MorphParts.Tentacle = tents[i]
		var side := -1.0 if i % 2 == 0 else 1.0
		var upper := i >= 2
		var base := pel + Vector3(side * 0.12, 0.08 + (0.22 if upper else 0.0), 0.14)
		var dir := Vector3(side * 0.6, -0.15 if not upper else 0.35, 0.8).normalized()
		var p := base
		var pts: Array = [p]
		var seg := 1.7 / (n - 1)
		var ph := float(i) * 1.7
		for k in range(1, n):
			var f := float(k) / (n - 1)
			var bend := 0.22 * sin(t * 1.8 + f * 4.0 + ph) + 0.08
			var twist := 0.18 * cos(t * 1.3 + f * 3.0 + ph)
			dir = dir.rotated(Vector3(0, 1, 0), bend * side * 0.6).rotated(Vector3(1, 0, 0), twist - 0.04 * (1.0 if upper else -1.0))
			p = p + dir * seg
			pts.append(p)
		if not grab.is_empty() and grab.tent == i:
			# this one reaches out to the grabbed foe
			var gt: float = grab.t
			var reach := minf(1.0, gt / 0.18) if gt < 0.5 else maxf(0.0, 1.0 - (gt - 0.5) / 0.3)
			var target_l: Vector3 = inv * (grab.point as Vector3)
			for k in range(1, n):
				var f := float(k) / (n - 1)
				var line := base.lerp(target_l, f) + Vector3(0, sin(f * PI) * 0.4, 0)
				pts[k] = (pts[k] as Vector3).lerp(line, reach)
		tn.draw(pts)
	if not grab.is_empty():
		grab.t += dt
		if is_instance_valid(grab.target):
			grab.point = (grab.target as Actor).center()
		if grab.t > 0.8:
			grab = {}


# ---- extra arms
func _tick_arms(dt: float, inv: Transform3D) -> void:
	arm_cast = maxf(0.0, arm_cast - dt * 2.0)
	var back := inv * _bone_pos("spine_02", Vector3(0, 1.25, 0))
	var B := root.global_transform
	for a in arms:
		var side: float = a.side
		var sh := back + Vector3(side * 0.26, -0.02, 0.06)
		var sway := Vector3(sin(t * 1.4 + side) * 0.04, sin(t * 1.9) * 0.03, 0)
		var hand := sh + Vector3(side * 0.22, -0.18, -0.3) + sway
		hand = hand.lerp(sh + Vector3(side * 0.12, 0.12, -0.62), ease(arm_cast, 0.5))
		var elbow := MorphParts.knee(sh, hand, 0.32, 0.3, sh + Vector3(side * 0.5, -0.3, 0.3))
		MorphParts.span(a.upper, B * sh, B * elbow, 0.32)
		MorphParts.span(a.fore, B * elbow, B * hand, 0.3)
		(a.hand as Node3D).global_transform = Transform3D(MorphParts._basis_y((B * hand) - (B * elbow)), B * hand)
	for a in fp_arms:
		var side: float = a.side
		var sh := Vector3(side * 0.5, -0.75, 0.15)
		var hand := Vector3(side * 0.42, -0.5, -0.4).lerp(Vector3(side * 0.22, -0.28, -0.62), ease(arm_cast, 0.5))
		var elbow := MorphParts.knee(sh, hand, 0.26, 0.24, sh + Vector3(side * 0.4, -0.2, 0))
		_span_local(a.upper, sh, elbow, 0.32 * 0.8)
		_span_local(a.fore, elbow, hand, 0.3 * 0.8)
		(a.hand as Node3D).transform = Transform3D(MorphParts._basis_y(hand - elbow), hand)


static func _span_local(node: Node3D, a: Vector3, b: Vector3, length: float) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-4:
		return
	node.transform = Transform3D(MorphParts._basis_y(d).scaled(Vector3(1, l / length, 1)), a)


## After a cast of the actor: the extra arms cast it again at half strength.
func after_cast(spell: Dictionary, aim: Dictionary) -> void:
	if not has("extra_arms") or ending >= 0.0 or spell.get("_echo", false):
		return
	var echo := kinds._echo_spell(spell, 0.5)
	if echo.is_empty():
		return
	kinds.sp.timers.append({t = 0.3, fn = func() -> void:
		if not is_instance_valid(actor) or not actor.alive:
			return
		arm_cast = 1.0
		var from: Vector3 = actor.center() + body_basis() * Vector3(0.35, 0.3, -0.5)
		if not arms.is_empty() and is_instance_valid(arms[0].hand):
			from = (arms[0].hand as Node3D).global_position
		var a2: Dictionary = actor.get_aim()
		var point: Vector3 = a2.point
		var ctx2 := {caster = actor, spell = echo, team = actor.team, depth = 1, root = false, pos = from,
			dir = (point - from).normalized() if point.distance_to(from) > 2.0 else a2.dir, point = point, target = a2.get("target"), hit_actor = null}
		Game.I.vfx.burst(from, 14, c1, c2, 3.0, 0.25, 0.3)
		kinds.sp.run_list(echo.effects, ctx2)
		kinds.stats.arm_echoes = int(kinds.stats.get("arm_echoes", 0)) + 1})


# ---------------------------------------------------------------- abilities
## The attack key of the local player: a horn charge when sprinting, a tentacle grab at an aimed foe.
## True when an ability used the attack (no weapon swing then).
func try_attack(sprinting: bool) -> bool:
	if ending >= 0.0 or not actor.alive or not actor.can_act():
		return false
	var aim: Dictionary = actor.get_aim()
	if has("horns") and sprinting and float(ability_cd.get("charge", 0.0)) <= 0.0:
		run_ability("charge", aim)
		Game.I.mp.send_ability("charge", aim.origin, aim.dir, aim.point)
		return true
	if has("tentacles") and float(ability_cd.get("grab", 0.0)) <= 0.0:
		var tg := _grab_target(aim)
		if tg:
			var a2 := aim.duplicate()
			a2.point = tg.center()
			run_ability("grab", a2)
			Game.I.mp.send_ability("grab", aim.origin, aim.dir, tg.center())
			return true
	return false


func ability_ready(kind: String) -> bool:
	return float(ability_cd.get(kind, 0.0)) <= 0.15


func can(kind: String) -> bool:
	return (kind == "charge" and has("horns")) or (kind == "grab" and has("tentacles"))


func _grab_target(aim: Dictionary) -> Actor:
	var best: Actor = null
	var bd := 0.96
	var o: Vector3 = actor.eye()
	var d: Vector3 = aim.get("fwd", aim.dir)
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == actor.team:
			continue
		var to: Vector3 = a.center() - o
		if to.length() > GRAB_RANGE:
			continue
		var dot := to.normalized().dot(d)
		if dot > bd and kinds.sp.line_of_sight(o, a.center()):
			bd = dot
			best = a
	return best


## Runs an ability (on every computer; the damage and the pushes only count on the host).
func run_ability(kind: String, aim: Dictionary) -> void:
	match kind:
		"charge":
			ability_cd.charge = 1.6
			charge_t = CHARGE_TIME
			charge_hit.clear()
			var d: Vector3 = aim.get("fwd", aim.dir)
			d.y = 0.0
			charge_dir = d.normalized() if d.length_squared() > 0.01 else actor.forward()
			if local:
				actor.velocity = charge_dir * 19.0 + Vector3(0, 2.5, 0)
				(actor as Player).fov_kick = 10.0
			Game.I.audio.sfx("whoosh", actor.center(), 0.8, 0.7)
			Game.I.audio.play("horn", actor.center(), 0.35)
			kinds.stats.charges = int(kinds.stats.get("charges", 0)) + 1
		"grab":
			ability_cd.grab = 1.2
			var tg: Actor = null
			var bd := 3.0
			for a in Game.I.actors:
				if is_instance_valid(a) and a.alive and a.team != actor.team and a.center().distance_to(aim.point) < bd:
					bd = a.center().distance_to(aim.point)
					tg = a
			grab = {t = 0.0, target = tg, point = aim.point, tent = 0}
			Game.I.audio.sfx("splash", actor.center(), 0.5, 1.4)
			Game.I.audio.sfx("whoosh", actor.center(), 0.5, 1.2)
			if local:
				_fp_grab(aim.point)
			if tg:
				var tgt: Actor = tg
				kinds.sp.timers.append({t = 0.18, fn = func() -> void:
					if not is_instance_valid(tgt) or not tgt.alive or not is_instance_valid(actor):
						return
					var pull: Vector3 = actor.global_position - tgt.global_position
					var dist := pull.length()
					pull.y = 0.0
					tgt.take_damage(6.0, actor, c1)
					tgt.apply_status({type = "slow", duration = 1.5, strength = 0.5}, actor)
					tgt.knockback(pull.normalized(), clampf(dist * 1.6, 8.0, 24.0))
					Game.I.vfx.burst(tgt.center(), 14, c1, c2, 3.0, 0.3, 0.4)
					Game.I.audio.sfx("flesh", tgt.center(), 0.6)
					kinds.stats.grabs = int(kinds.stats.get("grabs", 0)) + 1})


## The tentacle of the local player's grab as seen in its own view (the body's tentacle reaches too).
func _fp_grab(point: Vector3) -> void:
	var tn := MorphParts.Tentacle.new(c1, c2.lerp(c3, 0.3), 0.06, mat_skin)
	tn.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tn.node.layers = Player.FP_LAYER
	kinds.add_child(tn.node)
	var pl: Player = actor
	var life := {t = 0.0}
	var step := func(dt: float) -> bool:
		life.t += dt
		if not is_instance_valid(pl) or life.t > 0.75:
			tn.node.queue_free()
			return false
		var from: Vector3 = pl.camera.global_transform * Vector3(0.25, -0.45, -0.2)
		var to: Vector3 = point
		if not grab.is_empty() and is_instance_valid(grab.target):
			to = (grab.target as Actor).center()
		var reach := minf(1.0, life.t / 0.18) if life.t < 0.45 else maxf(0.0, 1.0 - (life.t - 0.45) / 0.3)
		var pts: Array = []
		var n := MorphParts.Tentacle.RINGS
		for k in n:
			var f := float(k) / (n - 1) * reach
			pts.append(from.lerp(to, f) + Vector3(0, sin(f * PI) * 0.5, 0) + Vector3(sin(f * 9.0 + life.t * 20.0), 0, cos(f * 7.0)) * 0.06 * (1.0 - f))
		tn.draw(pts)
		return true
	kinds.fp_tasks.append(step)


func _tick_charge(dt: float) -> void:
	charge_t -= dt
	if randf() < 0.7:
		Game.I.vfx.smoke(actor.global_position + Vector3(randf() - 0.5, 0.1, randf() - 0.5), -charge_dir * 2.0 + Vector3(0, 0.5, 0), Color(0.55, 0.5, 0.45), 0.8, 0.7, 0.35)
	Game.I.vfx.glow(actor.eye() + charge_dir * 0.4, -charge_dir * 3.0, c1, 0.12, 0.2, 0.5)
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == actor.team or charge_hit.has(a):
			continue
		if a.center().distance_to(actor.center() + charge_dir * 0.6) < 1.7 + a.radius:
			charge_hit.append(a)
			a.take_damage(16.0, actor, c1)
			a.knockback((charge_dir + Vector3(0, 0.3, 0)).normalized(), 24.0)
			a.apply_status({type = "stun", duration = 0.6, strength = 0.5}, actor)
			Game.I.vfx.burst(a.center(), 24, c1, Color.WHITE, 6.0, 0.4, 0.4, charge_dir, 0.6)
			Game.I.audio.sfx("hit_armor", a.center(), 0.9)
			Game.I.vfx.shake = minf(2.0, Game.I.vfx.shake + 0.3)
			kinds.stats.charge_hits = int(kinds.stats.get("charge_hits", 0)) + 1


## A melee blow: claws rake whoever is in front (extra damage and bleeding).
func on_strike() -> void:
	if not has("claws") or ending >= 0.0:
		return
	var fwd := actor.forward()
	fwd.y = 0.0
	fwd = fwd.normalized()
	var c := actor.center()
	for k in 3:
		var right := fwd.cross(Vector3.UP)
		var a := c + fwd * 1.0 + right * (0.5 - k * 0.5) * 0.4 + Vector3(0, 0.4, 0)
		var b := c + fwd * 1.3 - right * (0.5 - k * 0.5) * 0.4 + Vector3(0, -0.4, 0) + right * 0.6
		kinds.sp.fx.bolt(a, b, c3, 0.03, 0.12, false)
	for a in Game.I.actors:
		if not is_instance_valid(a) or not a.alive or a.team == actor.team:
			continue
		var to: Vector3 = a.center() - c
		to.y = 0.0
		if to.length() - a.radius > 2.6 or (to.length() > 0.5 and to.normalized().dot(fwd) < 0.35):
			continue
		a.take_damage(9.0, actor, Color("c0102a"))
		kinds.bleed(a, actor, 3.0, 6.0)
		Game.I.vfx.burst(a.center(), 12, Color(0.7, 0.05, 0.08), c3, 4.0, 0.3, 0.4, fwd, 0.6)
		Game.I.audio.sfx("flesh", a.center(), 0.6)
		kinds.stats.claw_hits = int(kinds.stats.get("claw_hits", 0)) + 1


# ---------------------------------------------------------------- end
func _shed() -> void:
	var vfx: Vfx = Game.I.vfx
	if is_instance_valid(actor):
		vfx.burst(actor.center(), 40, c1, c2, 3.0, 0.3, 0.8, Vector3.UP, 1.0, {spread = 1.2})
		vfx.smoke(actor.center(), Vector3(0, 0.8, 0), c1.darkened(0.5), 1.4, 1.0, 0.35)
		Game.I.audio.sfx("whisper", actor.center(), 0.5)


func finish(_instant: bool) -> void:
	if _layers != null:
		VfxLayers.stop(_layers)
		_layers = null
	if is_instance_valid(root):
		root.queue_free()
	if is_instance_valid(fp):
		fp.queue_free()
	for c in claws:
		if is_instance_valid(c):
			c.queue_free()
	claws.clear()
	if is_instance_valid(horns):
		horns.queue_free()
	horns = null
	for ba in _attach:
		if is_instance_valid(ba):
			ba.queue_free()
	_attach.clear()
	if is_instance_valid(actor) and _floor_angle >= 0.0 and actor is CharacterBody3D:
		(actor as CharacterBody3D).floor_max_angle = _floor_angle
	flying = false
	climbing = false
