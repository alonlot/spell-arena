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
## player has no body, so it gets a shadow-only body with the parts (they show in its shadow) and
## first-person parts at the edges of the view (wing tips, the striking tail, claws on the fists).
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
const WING_REST := [1.45, 0.2, 2.2, -0.3, 0.8]   # elev, sweep, elbow, wrist, twist (see MorphParts.Wing.pose)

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
var rig: Node3D               # the body the parts sit on (the actor's rig, or the shadow body of the local player)
var shadow_body: Rig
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
var wings: Array = []         # MorphParts.Wing (third person)
var fp_wings: Array = []
var wing_pose := [1.3, 0.0, 1.7, 0.9, 0.9]   # elev, sweep, elbow, wrist, twist
var flap := 0.0
var tail: MorphParts.Chain
var fp_tail: MorphParts.Chain
var sting_t := 1.0
var strike := -1.0            # time since a sting started (-1 = none)
var strike_target: Actor
var strike_hit := false
var claws: Array = []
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
		# the local player has no body: a shadow-only one carries the parts (seen in the shadow)
		var robes: Array = RemotePlayer.ROBES
		var row: Array = robes[absi(Game.I.mp.my_id()) % robes.size()]
		shadow_body = Rig.make("wizard", Color(row[0]), Color(row[1]), "staff")
		actor.add_child(shadow_body)
		rig = shadow_body
		var pl: Player = actor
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
		for mi in shadow_body.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		for gi in root.find_children("*", "GeometryInstance3D", true, false):
			(gi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		for gi in fp.find_children("*", "GeometryInstance3D", true, false):
			(gi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.scale = Vector3.ONE * 0.05


func _wing_style() -> String:
	return "feather" if style in FEATHERED else "membrane"


func _build_wings() -> void:
	for s in [1.0, -1.0]:
		var w := MorphParts.Wing.new(s, _wing_style(), c1, c2, c3, mat_feather, 1.15)
		root.add_child(w.node)
		wings.append(w)
		if fp:
			var fw := MorphParts.Wing.new(s, _wing_style(), c1, c2, c3, mat_feather, 0.8)
			fp.add_child(fw.node)
			fp_wings.append(fw)


const TAIL_LENS := [0.26, 0.25, 0.23, 0.22, 0.21, 0.2, 0.18, 0.17, 0.16, 0.14]
const TAIL_RAD := [0.1, 0.095, 0.09, 0.085, 0.08, 0.075, 0.07, 0.065, 0.06, 0.055, 0.05]
const TAIL_IDLE := [105.0, -18.0, -20.0, -22.0, -24.0, -26.0, -26.0, -24.0, -22.0, -20.0]
const TAIL_STRIKE := [0.0, -16.0, -16.0, -16.0, -16.0, -14.0, -12.0, -10.0, -8.0, -6.0]


func _tail_chain(scale: float) -> MorphParts.Chain:
	var lens: Array = TAIL_LENS.map(func(x: float) -> float: return x * scale)
	var rad: Array = TAIL_RAD.map(func(x: float) -> float: return x * scale)
	var ch := MorphParts.Chain.new(lens, rad, mat_chitin, c1.darkened(0.15), c2, "plate")
	# the stinger: a bulb and a curved spike
	var last: Node3D = ch.joints[ch.joints.size() - 1]
	var end := Node3D.new()
	end.position = Vector3(0, float(lens[lens.size() - 1]), 0)
	last.add_child(end)
	var bulb := MeshInstance3D.new()
	var bpts := [Vector3(0, -0.02, 0), Vector3(0, 0.06, 0), Vector3(0, 0.14, 0), Vector3(0, 0.2, 0)]
	bulb.mesh = MorphParts.tube(bpts.map(func(v: Vector3) -> Vector3: return v * scale), [0.05 * scale, 0.1 * scale, 0.09 * scale, 0.03 * scale], 10, c2, c1)
	bulb.material_override = mat_chitin
	end.add_child(bulb)
	var spike := MeshInstance3D.new()
	spike.mesh = MorphParts.claw(0.3 * scale, 0.035 * scale, 1.4, c3.lerp(c2, 0.3), c3)
	spike.material_override = mat_horn
	spike.position = Vector3(0, 0.18 * scale, 0)
	spike.rotation.x = -0.3
	end.add_child(spike)
	return ch


func _build_tail() -> void:
	tail = _tail_chain(1.0)
	root.add_child(tail.root)
	if fp:
		fp_tail = _tail_chain(0.55)
		fp.add_child(fp_tail.root)
		fp_tail.root.visible = false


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


func _build_claws() -> void:
	for side in [1.0, -1.0]:
		var h := _bone_holder("hand_r" if side > 0.0 else "hand_l", Vector3.ZERO)
		if h == null:
			continue
		# in the rest pose (T-pose, palms down) the fingers point out to the side: claws follow them
		for k in 3:
			var mi := MeshInstance3D.new()
			mi.mesh = MorphParts.claw(0.26, 0.022, 0.9, c1.lerp(Color(0.9, 0.88, 0.8), 0.5), c3)
			mi.material_override = mat_horn
			# body frame: right hand fingers along +X
			var y := Basis(Vector3(0, 0, 1), -PI / 2.0 * side)          # mesh +Y -> out along the fingers
			mi.transform = Transform3D(y, Vector3(side * 0.12, 0.015, (k - 1) * 0.028))
			h.add_child(mi)
			claws.append(mi)
	if fp:
		var pl: Player = actor
		for side in [1.0, -1.0]:
			var hand: Node3D = pl.fp_hand(side > 0.0)
			for k in 3:
				var mi := MeshInstance3D.new()
				mi.mesh = MorphParts.claw(0.17, 0.012, 0.8, c1.lerp(Color(0.9, 0.88, 0.8), 0.5), c3)
				mi.material_override = mat_horn
				# out of the knuckles, forward and a little up, like blades past the fist
				var fwd := Vector3(0.12 * side, 0.3, -1.0).normalized()
				var b := MorphParts._basis_y(fwd)
				mi.transform = Transform3D(b, Vector3(0.045 * side, 0.03 - k * 0.02, -0.025))
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				hand.add_child(mi)
				claws.append(mi)


func _build_horns() -> void:
	var h := _bone_holder("Head", Vector3(0, 0.12, -0.04))
	if h == null:
		h = Node3D.new()
		root.add_child(h)
	horns = h
	for side in [1.0, -1.0]:
		var mi := MeshInstance3D.new()
		mi.mesh = MorphParts.horn(side, 2.6, 0.55, 0.06, c1.lerp(Color(0.85, 0.8, 0.7), 0.4), c3)
		mi.material_override = mat_horn
		h.add_child(mi)


func _leg_mesh(l: float, r0: float, r1: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = MorphParts.tube([Vector3.ZERO, Vector3(0, l * 0.15, 0), Vector3(0, l * 0.6, 0), Vector3(0, l, 0)], [r0, r0 * 1.15, (r0 + r1) * 0.55, r1], 8,
		c1.darkened(0.2), c2.lerp(c1, 0.5))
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
			var sm := SphereMesh.new()
			sm.radius = 0.06
			sm.height = 0.12
			sm.radial_segments = 8
			sm.rings = 4
			joint.mesh = sm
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
	if shadow_body:
		var pl: Player = actor
		shadow_body.rotation.y = 0.0
		shadow_body.animate(dt, Vector2(actor.velocity.x, actor.velocity.z).length(), actor.alive, pl.is_on_floor())
	if horns:
		horns.scale = Vector3.ONE * maxf(grow, 0.01)
	for c in claws:
		if is_instance_valid(c):
			c.scale = Vector3.ONE * maxf(grow, 0.01)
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
	return true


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
	var target: Array
	if on_floor:
		flying = false
		var hs := Vector2(_vel.x, _vel.z).length()
		var b := sin(t * 1.6) * 0.04
		# held half open, feathers hanging: the wings read from behind and frame the first-person view
		target = [float(WING_REST[0]) + b, WING_REST[1], float(WING_REST[2]) + hs * 0.02, WING_REST[3], WING_REST[4]]
	elif up:
		flying = true
		flap += dt * TAU * 2.3
		var s := sin(flap)
		target = [0.3 + 0.75 * s, 0.12 + 0.12 * cos(flap), 0.2 + 0.45 * maxf(0.0, -cos(flap)) , 0.25 + 0.25 * maxf(0.0, -cos(flap)), 0.0]
		if wing_pose[0] > target[0] + 0.5:
			target[0] = wing_pose[0] - 0.01
		if cos(flap) > 0.97 and _sound_t <= 0.0:
			_sound_t = 0.3
			Game.I.audio.sfx("whoosh", actor.center(), 0.45, 0.6)
	else:
		flying = true
		target = [0.1 + sin(t * 2.7) * 0.04, 0.1, 0.12, 0.3, 0.0]
	_sound_t -= dt
	var k := minf(1.0, dt * (14.0 if up else 6.0))
	for i in 5:
		wing_pose[i] = lerpf(wing_pose[i], target[i], k)
	var back := _bone_pos("spine_03", Vector3(0, 1.4, 0))
	var bl := inv * back
	for w in wings:
		var ww: MorphParts.Wing = w
		ww.node.position = bl + Vector3(0.1 * ww.side, 0.02, 0.12)
		ww.pose(wing_pose[0], wing_pose[1], wing_pose[2], wing_pose[3], t, wing_pose[4])
	if style == "fire" and randf() < 0.5 and not wings.is_empty():
		# burning feathers shed embers
		var ww: MorphParts.Wing = wings[randi() % 2]
		if not ww.tips.is_empty():
			var p: Vector3 = ww.node.global_transform * (ww.tips[randi() % ww.tips.size()] as Vector3)
			Game.I.vfx.flame(p, Vector3(randf() - 0.5, 1.2, randf() - 0.5), c1.lerp(c3, randf()), randf_range(0.15, 0.3), 0.45, 1.2, 0.3)
	elif randf() < 0.15 and not wings.is_empty():
		var ww: MorphParts.Wing = wings[randi() % 2]
		if not ww.tips.is_empty():
			var p: Vector3 = ww.node.global_transform * (ww.tips[randi() % ww.tips.size()] as Vector3)
			Game.I.vfx.glow(p, Vector3(0, -0.3, 0), c3, 0.05, 0.7, 0.6)
	if fp:
		# first person: the wings sit beside and behind the view; the hand feathers sweep in at the edges
		for w in fp_wings:
			var fw: MorphParts.Wing = w
			# turned forward above the shoulders: the arm stays out of view, the outer feathers arch in at the upper edges
			fw.node.transform = Transform3D(Basis(Vector3.UP, fw.side * 1.6), Vector3(0.35 * fw.side, 0.2, -0.1))
			fw.pose(wing_pose[0] - 0.4, wing_pose[1], wing_pose[2], wing_pose[3], t, wing_pose[4])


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
func _tail_pose(ch: MorphParts.Chain, k: float, aim_yaw: float, aim_pitch: float) -> void:
	for i in ch.joints.size():
		var a := deg_to_rad(lerpf(float(TAIL_IDLE[i]), float(TAIL_STRIKE[i]), k))
		var j: Node3D = ch.joints[i]
		if i == 0:
			j.transform.basis = Basis(Vector3.UP, aim_yaw * k) * Basis(Vector3.RIGHT, a + aim_pitch * k)
		else:
			j.transform.basis = Basis(Vector3.RIGHT, a + sin(t * 2.0 + i * 0.7) * 0.03 * (1.0 - k))


func _tick_tail(dt: float, inv: Transform3D) -> void:
	var pel := _bone_pos("pelvis", Vector3(0, 1.0, 0))
	tail.root.position = inv * pel + Vector3(0, 0.02, 0.16)
	sting_t -= dt
	var k := 0.0
	var aim_yaw := 0.0
	var aim_pitch := 0.0
	if strike >= 0.0:
		strike += dt
		k = minf(1.0, strike / 0.13) if strike < 0.2 else maxf(0.0, 1.0 - (strike - 0.2) / 0.35)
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
	_tail_pose(tail, k, aim_yaw, aim_pitch)
	if fp_tail:
		fp_tail.root.visible = strike >= 0.0
		if strike >= 0.0:
			fp_tail.root.transform = Transform3D(Basis(Vector3.UP, aim_yaw * 0.5), Vector3(0.3, -0.5, 0.3))   # from behind the right shoulder into the view
			_tail_pose(fp_tail, k, 0.0, 0.0)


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


## The visible tentacle of the local player's grab (its own body is only a shadow).
func _fp_grab(point: Vector3) -> void:
	var tn := MorphParts.Tentacle.new(c1, c2.lerp(c3, 0.3), 0.06, mat_skin)
	tn.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	if is_instance_valid(shadow_body):
		shadow_body.queue_free()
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
