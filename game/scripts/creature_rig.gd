class_name CreatureRig
extends Rig
## Bodies of the creatures that are not built on the humanoid skeleton, animated procedurally:
##   spider  rigid chitin parts; eight legs solved by two-bone IK every frame, feet planted in the world
##           and moved in an alternating tetrapod gait (tools/blender/make_beasts.py: spider.glb)
##   wolf    a skinned dire wolf; its bones are posed every frame: trot and gallop cycles, head look, bite,
##           howl, leap, death roll (wolf.glb)
##   bat     a skinned bat with membrane wings that flap, glide and fold (bat.glb)
##   slime   a jelly blob (refracting shader) that squashes, stretches and wobbles on a spring
##   spirit  a floating wisp (SPELLS3): a bright core in a glowing shell, a flame-like tail, motes circling it;
##           spirit_colors(c1, c2) paints it in a spell's element
## Owners drive it like a Rig: animate(dt, speed, active, on_floor), play_clip(clip, full, length) with the
## clips bite, web, spit, roar, howl, leap_start, leap_land, squash, land (others play as a generic
## lunge), force_base ("leap_air" = in a leap), hit(), push(), dead_t, look_at_point, tip_pos() (the mouth).

const BODIES := ["spider", "wolf", "bat", "slime", "spirit"]
const MODEL := "res://assets/models/chars/%s.glb"

## {kind, elite, boss} from the spawn options: picks colors and variants.
var spec := {}
var _clip := ""
var _clip_t := 0.0
var _clip_len := 0.0
var _phase := 0.0
var _recoil := Vector3.ZERO
var _recoil_v := Vector3.ZERO
var _speed := 0.0
var _floor := true
var _mouth: Node3D
var _body: Node3D
var _up_vel := 0.0
# spider
var _legs: Array = []
var _ceph: Node3D
var _abd: Node3D
var _gait_group := 0
# skinned beasts
var _bi := {}
var _rest := {}
var _ax := {}
var _yaw_look := 0.0
var _pitch_look := 0.0
var _gallop := 0.0
# slime
var _blob: MeshInstance3D
var _blob_mat: ShaderMaterial
var _sq := 0.0
var _sq_v := 0.0
var _lean := Vector2.ZERO


static func make_body(body: String, tint_c: Color, trim_c: Color) -> CreatureRig:
	var r := CreatureRig.new()
	r.kind = body
	r.tint = tint_c
	r.trim = trim_c
	return r


func _build() -> void:
	if _built:
		return
	_built = true
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_mat.albedo_color = Color(1, 1, 1, 0)
	model = Node3D.new()
	model.rotation.y = PI          # the models face +Z; the game faces -Z
	add_child(model)
	match kind:
		"spider":
			_build_spider()
		"wolf", "bat":
			_build_skinned()
		"slime":
			_build_slime()
		"spirit":
			_build_spirit()
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		if kind == "spirit":
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		elif kind != "slime" or mi != _blob:
			(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_meshes.append(mi)


func _sk() -> String:
	return String(spec.get("kind", kind))


# ---------------------------------------------------------------- spider
## Leg layout (body space, front +Z): hip on the carapace rim and the angle of its resting foot.
const SPIDER_HIPS := [[0.14, 0.38, 0.55], [0.21, 0.27, 1.15], [0.23, 0.14, 1.95], [0.18, 0.0, 2.55]]
const FEMUR := 0.8
const TIBIA := 0.85
const TARSUS := 0.6
const BODY_Y := 0.62


func _build_spider() -> void:
	var src: Node3D = (load(MODEL % "spider") as PackedScene).instantiate()
	var meshes := {}
	for mi in src.find_children("*", "MeshInstance3D", true, false):
		meshes[String(mi.name)] = (mi as MeshInstance3D).mesh
	src.free()
	_body = Node3D.new()
	_body.position.y = BODY_Y
	model.add_child(_body)
	_ceph = _mesh_node(meshes.get("ceph"), _body)
	_ceph.position = Vector3(0, 0.05, 0.17)
	_abd = _mesh_node(meshes.get("abd"), _body)
	_abd.position = Vector3(0, 0.2, -0.6)
	_abd.rotation.x = -0.12
	_mouth = Node3D.new()
	_mouth.position = Vector3(0, -0.14, 0.5)
	_ceph.add_child(_mouth)
	for i in 4:
		for s in [1.0, -1.0]:
			var h: Array = SPIDER_HIPS[i]
			var leg := {hip = Vector3(h[0] * s, 0.0, h[1]), side = s, idx = i, segs = [],
				ang = float(h[2]), foot = Vector3.ZERO, from = Vector3.ZERO, to = Vector3.ZERO, t = 1.0, pose_w = 0.0,
				group = (i + (0 if s > 0.0 else 1)) % 2, planted = false}
			var a: float = leg.ang
			leg.rest = Vector3(sin(a) * s * 1.3 + h[0] * s, 0.0, cos(a) * 1.3 + h[1])
			for nm in ["femur", "tibia", "tarsus"]:
				leg.segs.append(_mesh_node(meshes.get(nm), _body))
			_legs.append(leg)
	var over := {}
	match _sk():
		"spider_queen":
			over["c_chitin"] = CharMats.pbr("leather", 0.12, Color(0.1, 0.07, 0.09), 0.3)
			over["c_chitin_band"] = CharMats.pbr("leather", 0.12, Color(0.42, 0.1, 0.32), 0.35)
			over["c_abd"] = CharMats.abdomen(Color(0.08, 0.06, 0.08), Color(0.75, 1.0, 0.35), 1.6)
			over["c_spider_eye"] = CharMats.plain(Color(0.05, 0.1, 0.02), 0.05, 0.0, Color(0.6, 1.0, 0.2), 3.0)
		"spiderling":
			over["c_chitin"] = CharMats.pbr("leather", 0.12, Color(0.38, 0.28, 0.2), 0.4)
			over["c_abd"] = CharMats.abdomen(Color(0.3, 0.22, 0.15), Color(0.85, 0.7, 0.4), 0.0)
	if spec.get("elite", false) and _sk() != "spider_queen":
		over["c_abd"] = CharMats.abdomen(Color(0.08, 0.06, 0.05), Color(0.9, 0.12, 0.05), 0.6)
		over["c_spider_eye"] = CharMats.plain(Color(0.1, 0.0, 0.0), 0.05, 0.0, Color(1.0, 0.1, 0.05), 2.5)
	CharMats.apply(model, over)


func _mesh_node(mesh: Mesh, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	parent.add_child(mi)
	return mi


## A segment mesh (built along +Y) from a to b in body space; ref keeps its roll steady.
static func _seg(mi: Node3D, a: Vector3, b: Vector3, ref: Vector3) -> void:
	var y := b - a
	var l := y.length()
	if l < 1e-4:
		return
	y /= l
	var x := y.cross(ref)
	if x.length_squared() < 1e-6:
		x = y.cross(Vector3.FORWARD)
	x = x.normalized()
	var z := x.cross(y)
	mi.transform = Transform3D(Basis(x, y, z), a)


## Knee of a two-bone chain h -> k -> a (lengths l1, l2) bending toward pole.
static func _knee(h: Vector3, a: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d := a - h
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.005)
	var dir := d.normalized()
	var along := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hh := sqrt(maxf(0.0, l1 * l1 - along * along))
	var perp := pole - dir * pole.dot(dir)
	if perp.length_squared() < 1e-6:
		perp = Vector3.UP
	return h + dir * along + perp.normalized() * hh


func _animate_spider(dt: float, st: Dictionary) -> void:
	var dead := dead_t >= 0.0
	var frozen := st.has("freeze")
	var sc := global_transform.basis.get_scale().x
	var air := not _floor or force_base == "leap_air"
	var k := 0.0
	if _clip != "" and _clip_len > 0.0:
		k = clampf(_clip_t / _clip_len, 0.0, 1.0)
	# body: crouch, lunge, rear up, bob with the gait
	var by := BODY_Y
	var bz := 0.0
	var pitch := 0.0
	var front_up := 0.0
	var abd_tilt := -0.12
	match _clip:
		"bite":
			bz = 0.28 * sin(k * PI)
			pitch = 0.18 * sin(k * PI)
			by -= 0.08 * sin(k * PI)
			front_up = 0.6 * sin(k * PI)
		"leap_start", "leap_land", "land":
			by -= 0.25 * sin(k * PI)
		"web":
			abd_tilt = -0.12 - 0.5 * sin(k * PI)
			pitch = 0.15 * sin(k * PI)
		"spit":
			pitch = -0.35 * sin(k * PI)
			front_up = 0.4 * sin(k * PI)
		"roar", "howl":
			pitch = -0.6 * sin(minf(1.0, k * 1.6) * PI * 0.5) * (1.0 - smoothstep(0.75, 1.0, k))
			front_up = 1.0 * sin(minf(1.0, k * 1.6) * PI * 0.5) * (1.0 - smoothstep(0.75, 1.0, k))
			by += 0.12 * front_up
		"":
			pass
		_:
			bz = 0.18 * sin(k * PI)
			front_up = 0.3 * sin(k * PI)
	if windup > 0.0 and _clip == "":
		by -= 0.05
	var gait := sin(_phase * TAU * 2.0)
	by += gait * 0.025 * clampf(_speed / 3.0, 0.0, 1.0) + sin(anim * 1.7) * 0.01
	if dead:
		var dk := clampf(dead_t / 0.6, 0.0, 1.0)
		by = lerpf(BODY_Y, 0.22, dk)
		_body.rotation = Vector3(0, 0, lerpf(0.0, PI, dk * dk))
		by += 0.25 * dk * dk
		if dead_t > 3.0:
			by -= minf(1.0, (dead_t - 3.0) * 0.3)
	elif not frozen:
		_body.rotation = _body.rotation.lerp(Vector3(pitch + _recoil.x, _recoil.y * 0.3, _recoil.z), minf(1.0, dt * 12.0))
	_body.position = Vector3(0, by, bz) + Vector3(_recoil.y * 0.1, 0, -_recoil.x * 0.2) if not dead else Vector3(0, by, 0)
	_abd.rotation.x = lerpf(_abd.rotation.x, abd_tilt + sin(anim * 1.3) * 0.03, minf(1.0, dt * 8.0))
	if frozen:
		return
	# feet: planted in the world; a leg steps when its foot lags too far behind its rest spot
	var mg := model.global_transform
	var vel := Vector3(_vel.x, 0, _vel.z)
	var stepping := [false, false]
	for leg in _legs:
		if leg.t < 1.0:
			stepping[leg.group] = true
	var step_d := 0.42 * sc
	var step_t := clampf(0.22 - _speed * 0.012 / maxf(sc, 0.3), 0.09, 0.22)
	var bt := _body.transform
	var bti := bt.affine_inverse()
	for leg in _legs:
		var rest_w: Vector3 = mg * (leg.rest as Vector3) + vel * 0.12
		if not leg.planted or (leg.foot as Vector3).distance_to(rest_w) > 4.0 * sc:
			leg.foot = rest_w
			leg.planted = true
			leg.t = 1.0
		if leg.t < 1.0:
			leg.t = minf(1.0, leg.t + dt / step_t)
			var f: Vector3 = (leg.from as Vector3).lerp(leg.to, leg.t)
			f.y += sin(leg.t * PI) * 0.28 * sc
			leg.foot = f
		elif not dead and not air and (leg.foot as Vector3).distance_to(rest_w) > step_d and not stepping[1 - int(leg.group)]:
			leg.from = leg.foot
			var to := rest_w + vel * step_t * 0.5
			to.y = _ground_y(to, sc)
			leg.to = to
			leg.t = 0.0
			stepping[leg.group] = true
			if sc > 0.9 and randf() < 0.25:
				Game.I.audio.sfx("spider_skitter", to, 0.12 * sc, randf_range(0.9, 1.3))
		# pose targets (body space): raised front legs, tucked legs in the air, curled when dead
		var hip: Vector3 = leg.hip
		var out := Vector3(hip.x, 0, hip.z).normalized()
		var want_pose := 0.0
		var pose := Vector3.ZERO
		if dead:
			want_pose = 1.0
			pose = hip + out * 0.35 + Vector3(0, -0.5, 0) - Vector3(0, 0, hip.z * 0.5)
		elif air:
			want_pose = 1.0
			var ra: Vector3 = leg.rest
			pose = Vector3(ra.x * 0.8, -0.35, ra.z * 0.8 + (0.35 if leg.idx < 2 else -0.1))
		elif front_up > 0.05 and leg.idx < 2:
			want_pose = front_up if leg.idx == 0 else front_up * 0.7
			pose = hip + out * 0.75 + Vector3(0, 0.75 - leg.idx * 0.25, 0.55 - leg.idx * 0.2)
		leg.pose_w = move_toward(leg.pose_w, want_pose, dt * 6.0)
		var foot_b: Vector3 = bti * (model.global_transform.affine_inverse() * (leg.foot as Vector3))
		if leg.pose_w > 0.0:
			foot_b = foot_b.lerp(pose, leg.pose_w)
			if leg.pose_w > 0.6:
				leg.planted = false
		# IK in body space: ankle above and inside the foot, the knee high
		var h2 := hip
		var o2 := Vector3(foot_b.x - h2.x, 0, foot_b.z - h2.z).normalized()
		var ankle := foot_b + (Vector3.UP * 0.93 - o2 * 0.37).normalized() * TARSUS
		var knee := _knee(h2, ankle, FEMUR, TIBIA, Vector3.UP + o2 * 0.3)
		var t2 := knee + (ankle - knee).normalized() * TIBIA
		var segs: Array = leg.segs
		_seg(segs[0], h2, knee, o2)
		_seg(segs[1], knee, t2, o2)
		_seg(segs[2], t2, t2 + (foot_b - t2).normalized() * TARSUS, o2)


func _ground_y(p: Vector3, sc: float) -> float:
	var base := global_position.y
	if sc < 0.8 or not is_inside_tree():
		return base
	var h := Game.I.spells.ray(Vector3(p.x, base + 1.2 * sc, p.z), Vector3(p.x, base - 1.2 * sc, p.z))
	return h.position.y if not h.is_empty() else base


# ---------------------------------------------------------------- skinned beasts (wolf, bat)
func _build_skinned() -> void:
	var src: Node3D = (load(MODEL % kind) as PackedScene).instantiate()
	model.add_child(src)
	skeleton = src.get_node_or_null(SK)
	if skeleton == null:
		skeleton = src.find_children("*", "Skeleton3D", true, false)[0]
	for i in skeleton.get_bone_count():
		var nm := skeleton.get_bone_name(i)
		_bi[nm] = i
		_rest[i] = skeleton.get_bone_rest(i).basis.get_rotation_quaternion()
		var gb := skeleton.get_bone_global_rest(i).basis.orthonormalized()
		_ax[i] = [(gb.inverse() * Vector3.RIGHT).normalized(), (gb.inverse() * Vector3.UP).normalized(),
			(gb.inverse() * Vector3.BACK).normalized()]
	_mouth = Node3D.new()
	var ba := BoneAttachment3D.new()
	ba.bone_name = "head"
	skeleton.add_child(ba)
	ba.add_child(_mouth)
	_mouth.position = Vector3(0, 0.3 if kind == "wolf" else 0.1, 0)
	var over := {}
	var k := _sk()
	if kind == "wolf":
		if spec.get("elite", false):
			over["c_wolf_fur"] = CharMats.fur(Color(0.07, 0.065, 0.065), Color(0.2, 0.18, 0.17), false)
			over["c_wolf_tuft"] = CharMats.fur(Color(0.07, 0.065, 0.065), Color(0.2, 0.18, 0.17), true)
			over["c_wolf_eye"] = CharMats.plain(Color(1.0, 0.15, 0.05), 0.15, 0.0, Color(1.0, 0.1, 0.03), 3.0)
		elif spec.get("boss", false):
			over["c_wolf_fur"] = CharMats.fur(Color(0.7, 0.72, 0.75), Color(0.92, 0.93, 0.95), false)
			over["c_wolf_tuft"] = CharMats.fur(Color(0.7, 0.72, 0.75), Color(0.92, 0.93, 0.95), true)
			over["c_wolf_eye"] = CharMats.plain(Color(0.5, 0.85, 1.0), 0.15, 0.0, Color(0.5, 0.85, 1.0), 3.0)
	elif k == "bat" and spec.get("elite", false):
		over["c_bat_eye"] = CharMats.plain(Color(1.0, 0.3, 0.05), 0.05, 0.0, Color(1.0, 0.3, 0.05), 3.0)
	CharMats.apply(model, over)


## Pose a bone: rotations (radians) about the model's side (x), up (y) and forward (z) axes.
func _pose(bone: String, x: float, y := 0.0, z := 0.0) -> void:
	var i: int = _bi.get(bone, -1)
	if i < 0:
		return
	var ax: Array = _ax[i]
	var q: Quaternion = _rest[i]
	if x != 0.0:
		q = q * Quaternion(ax[0], x)
	if y != 0.0:
		q = q * Quaternion(ax[1], y)
	if z != 0.0:
		q = q * Quaternion(ax[2], z)
	skeleton.set_bone_pose_rotation(i, q)


func _clip_k() -> float:
	return clampf(_clip_t / maxf(_clip_len, 0.01), 0.0, 1.0) if _clip != "" else 0.0


func _animate_wolf(dt: float, st: Dictionary) -> void:
	if st.has("freeze"):
		return
	var dead := dead_t >= 0.0
	var sp := _speed
	var air := not _floor or force_base == "leap_air"
	_gallop = move_toward(_gallop, 1.0 if sp > 6.0 else 0.0, dt * 3.0)
	var stride := lerpf(1.5, 2.6, _gallop)
	_phase = fmod(_phase + dt * sp / stride, 1.0)
	var amp := clampf(sp / 3.0, 0.0, 1.0) * lerpf(0.5, 0.75, _gallop)
	var p := _phase * TAU
	# trot: diagonal pairs; gallop: hind pair then front pair
	var off_t := {fl = 0.0, br = 0.0, fr = PI, bl = PI}
	var off_g := {bl = 0.0, br = 0.35, fl = 2.6, fr = 2.95}
	var spine := sin(p * (1.0 if _gallop > 0.5 else 2.0)) * 0.12 * _gallop
	var k := _clip_k()
	var head_x := 0.0
	var neck_x := 0.0
	var jaw := 0.04 + 0.03 * sin(anim * 2.0)
	var sit := 0.0
	var lunge := 0.0
	match _clip:
		"bite":
			var open := sin(minf(1.0, k / 0.55) * PI * 0.5) * (1.0 - smoothstep(0.55, 0.7, k))
			jaw = 0.65 * open
			neck_x = 0.25 * sin(k * PI)
			head_x = -0.15 * open
			lunge = 0.25 * sin(k * PI)
		"howl", "roar":
			var up := smoothstep(0.0, 0.25, k) * (1.0 - smoothstep(0.85, 1.0, k))
			sit = up
			neck_x = -0.75 * up
			head_x = -0.55 * up
			jaw = 0.45 * up * (0.8 + 0.2 * sin(anim * 9.0))
		"leap_start", "leap_land", "land":
			sit = -0.35 * sin(k * PI)
		"":
			pass
		_:
			lunge = 0.15 * sin(k * PI)
			jaw = 0.3 * sin(k * PI)
	if windup > 0.0 and _clip == "":
		neck_x = 0.25
		jaw = 0.25
	# look at the target (head yaw, a little pitch)
	var ly := 0.0
	var lp := 0.0
	if look_at_point != Vector3.INF and not dead:
		var lpnt := global_transform.affine_inverse() * look_at_point
		ly = clampf(atan2(-lpnt.x, -lpnt.z), -0.8, 0.8)
		lp = clampf(atan2(lpnt.y - 1.0, Vector2(lpnt.x, lpnt.z).length()), -0.4, 0.3)
	_yaw_look = lerpf(_yaw_look, ly, minf(1.0, dt * 5.0))
	_pitch_look = lerpf(_pitch_look, lp, minf(1.0, dt * 5.0))
	for side in ["l", "r"]:
		var s := 1.0 if side == "l" else -1.0
		for fb in ["f", "b"]:
			var key: String = fb + side
			var ph: float = p + lerpf(float(off_t[key]), float(off_g[key]), _gallop)
			var u := amp * sin(ph)                         # + = swung back
			var lift := maxf(0.0, -cos(ph)) * clampf(sp / 2.0, 0.0, 1.0)
			if air:
				u = -0.9 if fb == "f" else 0.9
				lift = 0.3
			if dead:
				var dk := clampf(dead_t / 0.8, 0.0, 1.0)
				u = lerpf(u, (-0.4 if fb == "f" else 0.5) + 0.15 * s, dk)
				lift = lerpf(lift, 0.4, dk)
			if fb == "f":
				_pose("f_upper_" + side, u - 0.1 * sit)
				_pose("f_lower_" + side, lift * 1.1)
				_pose("f_paw_" + side, lift * 0.9 - 0.1)
			else:
				var crouch := maxf(0.0, sit)
				_pose("b_thigh_" + side, u - 1.0 * crouch + minf(0.0, sit) * 0.4)
				_pose("b_shin_" + side, -lift * 0.7 + 1.3 * crouch - minf(0.0, sit) * 0.6)
				_pose("b_meta_" + side, lift * 0.9 - 0.6 * crouch + minf(0.0, sit) * 0.3)
				_pose("b_paw_" + side, -lift * 0.4 + 0.3 * crouch)
	var breathe := sin(anim * (2.0 if sp < 1.0 else 5.0)) * 0.02
	_pose("hips", spine + 0.45 * maxf(0.0, sit) + _recoil.x * 0.3, 0.0, _recoil.z * 0.3)
	_pose("chest", -spine * 0.7 - 0.25 * maxf(0.0, sit) + breathe, -_yaw_look * 0.15)
	_pose("neck", neck_x - _pitch_look * 0.5 + (0.15 if sp > 6.0 else 0.0), _yaw_look * 0.4)
	_pose("head", head_x - _pitch_look * 0.5, _yaw_look * 0.45)
	_pose("jaw", jaw)
	var wag := sin(anim * (3.0 if sp < 1.0 else 6.0)) * (0.25 if sp < 1.0 else 0.12)
	var tail_up := -0.25 if _clip in ["howl", "roar", "bite"] else (0.15 if sp > 6.0 else 0.0)
	_pose("tail1", tail_up + spine, wag * 0.6)
	_pose("tail2", 0.1 + spine * 0.5, wag)
	_pose("tail3", 0.1, wag * 1.3)
	# whole body: lunge, gallop bounce, roll over when dead
	var bob := absf(sin(p * 2.0)) * 0.04 * clampf(sp / 4.0, 0.0, 1.0)
	if dead:
		var dk2 := clampf(dead_t / 0.6, 0.0, 1.0)
		model.rotation = Vector3(0, PI, fall_sign * PI * 0.5 * dk2 * dk2)
		model.position = Vector3(0, 0.38 * dk2 - (minf(1.2, (dead_t - 3.0) * 0.4) if dead_t > 3.0 else 0.0), 0)
	else:
		model.rotation = Vector3(-_recoil.x * 0.2, PI, _recoil.z * 0.15)
		model.position = Vector3(0, bob - 0.08 * maxf(0.0, sit), -lunge)


func _animate_bat(dt: float, st: Dictionary) -> void:
	if st.has("freeze"):
		return
	var dead := dead_t >= 0.0
	var dive := _up_vel < -1.5 or _clip == "bite"
	var freq := 3.6 if _speed < 5.0 else 2.6
	if dead:
		freq = 0.0
	_phase = fmod(_phase + dt * freq, 1.0)
	var p := _phase * TAU
	# a quick downstroke and a folding upstroke
	var f := sin(p) * 0.8 + sin(p * 2.0) * 0.12
	var fold := maxf(0.0, cos(p)) * 0.6
	if dive:
		f = lerpf(f, 0.35, 0.6)
		fold = 0.9
	if dead:
		var dk := clampf(dead_t / 0.5, 0.0, 1.0)
		f = 0.6 * dk
		fold = 1.2 * dk
	for side in ["l", "r"]:
		var s := 1.0 if side == "l" else -1.0
		_pose("wing1_" + side, 0.0, fold * 0.6 * s, f * s)
		_pose("wing2_" + side, 0.0, -fold * 1.4 * s, (sin(p - 0.6) * 0.35 - fold * 0.2) * s)
		_pose("wing3_" + side, 0.0, fold * 1.2 * s, sin(p - 1.1) * 0.3 * s)
		_pose("leg_" + side, 0.4 + 0.2 * sin(p))
	var k := _clip_k()
	var bite := sin(k * PI) if _clip == "bite" else 0.0
	var ly := 0.0
	if look_at_point != Vector3.INF and not dead:
		var lpnt := global_transform.affine_inverse() * look_at_point
		ly = clampf(atan2(-lpnt.x, -lpnt.z), -0.7, 0.7)
	_yaw_look = lerpf(_yaw_look, ly, minf(1.0, dt * 5.0))
	_pose("head", 0.3 * bite, _yaw_look * 0.6)
	_pose("body", -0.25 * bite + clampf(-_up_vel * 0.08, -0.4, 0.5))
	var hov := 0.0 if dead else -sin(p) * 0.045
	if dead:
		var dk2 := clampf(dead_t / 0.5, 0.0, 1.0)
		model.rotation = Vector3(0, PI, PI * dk2)
		model.position = Vector3(0, 0.08, 0)
	else:
		model.rotation = Vector3(0, PI, _recoil.z * 0.3)
		model.position = Vector3(0, 0.3 + hov, -0.25 * bite)


# ---------------------------------------------------------------- slime
const SLIME_SHADER := """shader_type spatial;
render_mode blend_mix, cull_back, depth_draw_always, specular_schlick_ggx;
uniform vec3 body_col : source_color = vec3(0.3, 0.75, 0.25);
uniform vec3 glow_col : source_color = vec3(0.7, 1.0, 0.4);
uniform float wobble = 0.03;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
varying vec3 lp;
void vertex() {
	vec3 v = VERTEX;
	float t = TIME * 2.3;
	v += NORMAL * (sin(v.y * 9.0 + t) * sin(v.x * 7.0 - t * 0.7) * sin(v.z * 8.0 + t * 1.3)) * wobble;
	v.y = max(v.y, -0.44 + (length(v.xz) - 0.5) * 0.1);
	VERTEX = v;
	lp = v;
}
void fragment() {
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.2);
	vec2 off = NORMAL.xy * 0.035;
	vec3 bg = textureLod(screen_tex, SCREEN_UV - off, 2.0).rgb;
	float depth = smoothstep(-0.5, 0.3, lp.y);
	vec3 inner = mix(bg * body_col * 1.6, body_col * 0.35, 0.35 + 0.3 * depth);
	ALBEDO = body_col * (0.25 + 0.55 * fres);
	EMISSION = inner * (1.0 - fres * 0.6) + glow_col * fres * 0.35;
	ROUGHNESS = 0.06;
	SPECULAR = 0.75;
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.05;
}
"""


func _build_slime() -> void:
	_body = Node3D.new()
	model.add_child(_body)
	_blob = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.55
	sm.height = 1.0
	sm.radial_segments = 32
	sm.rings = 20
	_blob.mesh = sm
	_blob.position.y = 0.5
	_blob_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SLIME_SHADER
	_blob_mat.shader = sh
	_blob_mat.set_shader_parameter("body_col", tint)
	_blob_mat.set_shader_parameter("glow_col", trim)
	_blob.material_override = _blob_mat
	_blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_body.add_child(_blob)
	# things it is digesting: dark lumps, a bone, a lost dagger
	var lump := CharMats.plain(tint.darkened(0.6), 0.6, 0.0, trim, 0.4)
	for i in 3:
		var mi := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = randf_range(0.06, 0.1)
		s.height = s.radius * 2.0
		s.radial_segments = 10
		s.rings = 6
		mi.mesh = s
		mi.material_override = lump
		mi.position = Vector3(randf_range(-0.2, 0.2), randf_range(0.25, 0.55), randf_range(-0.2, 0.2))
		_body.add_child(mi)
	var bone := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.035
	cm.height = 0.42
	bone.mesh = cm
	bone.material_override = CharMats.get_mat("c_bone")
	bone.position = Vector3(0.08, 0.38, 0.05)
	bone.rotation = Vector3(0.9, 0.4, 1.2)
	_body.add_child(bone)
	if randf() < 0.6:
		var dg := Weapons.model("dagger")
		dg.position = Vector3(-0.12, 0.3, -0.05)
		dg.rotation = Vector3(0.5, 1.0, 1.9)
		dg.scale *= 0.9
		_body.add_child(dg)
	_mouth = Node3D.new()
	_mouth.position = Vector3(0, 0.6, 0.3)
	_body.add_child(_mouth)


func _animate_slime(dt: float, st: Dictionary) -> void:
	if st.has("freeze"):
		return
	var k := _clip_k()
	var want := 0.06 * sin(anim * 2.4)
	match _clip:
		"squash":
			want = 0.38 * sin(minf(1.0, k * 1.2) * PI * 0.5)
		"land":
			pass
	if not _floor:
		want = clampf(-_up_vel * 0.05, -0.3, 0.2)
	if windup > 0.0 and _clip == "":
		want = 0.3
	# a spring makes it overshoot and jiggle
	_sq_v += ((want - _sq) * 120.0 - _sq_v * 9.0) * dt
	_sq += _sq_v * dt
	if dead_t >= 0.0:
		_sq = lerpf(_sq, 0.8, minf(1.0, dt * 10.0))
	var sy := 1.0 - _sq
	var sxz := 1.0 / sqrt(maxf(0.2, sy))
	_body.scale = Vector3(sxz, sy, sxz)
	var lv := global_transform.basis.inverse() * Vector3(_vel.x, 0, _vel.z)
	_lean = _lean.lerp(Vector2(lv.x, lv.z) * 0.04, minf(1.0, dt * 6.0))
	_body.rotation = Vector3(_lean.y + _recoil.x * 0.4, 0, -_lean.x + _recoil.z * 0.4)


## A landing splat (the owner calls play_clip("land")): kick the spring.
func _splat(force: float) -> void:
	_sq_v += force


# ---------------------------------------------------------------- spirit (SPELLS3)
var _sp_core: MeshInstance3D
var _sp_shell: MeshInstance3D
var _sp_tail: MeshInstance3D
var _sp_motes: Array = []
var _sp_mats: Array = []      # [core, shell, tail, mote]


func _build_spirit() -> void:
	_body = Node3D.new()
	_body.position.y = 0.5
	model.add_child(_body)
	var c1 := Color("b45cff") if tint == Color.WHITE else tint
	var c2 := Color("ff9cf5") if trim == Color.WHITE else trim
	var core_m := StandardMaterial3D.new()
	core_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var shell_m := Vfx.fresnel_mat(c1, 2.4)
	var tail_m := Vfx.fresnel_mat(c1, 1.6)
	var mote_m := StandardMaterial3D.new()
	mote_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_sp_mats = [core_m, shell_m, tail_m, mote_m]
	_sp_core = _sphere(0.17, core_m, _body)
	_sp_shell = _sphere(0.34, shell_m, _body)
	_sp_shell.scale = Vector3(1.0, 1.12, 1.0)
	# the tail trails below and behind, like a candle flame upside down
	_sp_tail = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.26
	cm.bottom_radius = 0.0
	cm.height = 0.75
	cm.radial_segments = 12
	cm.rings = 3
	_sp_tail.mesh = cm
	_sp_tail.material_override = tail_m
	_sp_tail.position = Vector3(0, -0.36, -0.06)
	_body.add_child(_sp_tail)
	# two dark eyes on the glowing shell (the model faces +Z)
	var eye_m := StandardMaterial3D.new()
	eye_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	eye_m.albedo_color = Color(0.03, 0.02, 0.05)
	for sx in [-1.0, 1.0]:
		var ey := _sphere(0.045, eye_m, _body)
		ey.position = Vector3(0.1 * sx, 0.06, 0.3)
		ey.scale = Vector3(1.0, 1.5, 0.6)
	for i in 3:
		var m := _sphere(0.05, mote_m, _body)
		_sp_motes.append(m)
	_mouth = Node3D.new()
	_mouth.position = Vector3(0, 0.0, 0.38)
	_body.add_child(_mouth)
	spirit_colors(c1, c2)


func _sphere(r: float, mat: Material, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 16
	sm.rings = 8
	mi.mesh = sm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


## Paints the wisp: c1 the shell and the tail, c2 the hot core and the motes.
func spirit_colors(c1: Color, c2: Color) -> void:
	if _sp_mats.is_empty():
		tint = c1
		trim = c2
		return
	(_sp_mats[0] as StandardMaterial3D).albedo_color = c2.lerp(Color.WHITE, 0.45) * 2.6
	(_sp_mats[1] as ShaderMaterial).set_shader_parameter("color", c1)
	(_sp_mats[2] as ShaderMaterial).set_shader_parameter("color", c1.lerp(c2, 0.3))
	(_sp_mats[3] as StandardMaterial3D).albedo_color = c2.lerp(Color.WHITE, 0.3) * 2.2


func _animate_spirit(dt: float, _st: Dictionary) -> void:
	var dead := dead_t >= 0.0
	var k := _clip_k()
	var lunge := 0.0
	if _clip != "" and not dead:
		lunge = sin(minf(1.0, k) * PI)
	if windup > 0.0 and _clip == "":
		lunge = -0.3
	_body.position.y = 0.5 + sin(anim * 2.3) * 0.07
	var pulse := 1.0 + sin(anim * 7.0) * 0.07 + lunge * 0.25
	var fade := clampf(1.0 - dead_t / 0.6, 0.0, 1.0) if dead else 1.0
	_sp_core.scale = Vector3.ONE * pulse * fade
	_sp_shell.scale = Vector3(1.0, 1.12, 1.0) * (1.0 + lunge * 0.12) * fade
	# the tail sways and streams back from the way it floats
	var lv := global_transform.basis.inverse() * Vector3(_vel.x, 0, _vel.z) if is_inside_tree() else Vector3.ZERO
	_lean = _lean.lerp(Vector2(lv.x, lv.z) * 0.09, minf(1.0, dt * 5.0))
	_sp_tail.rotation = Vector3(-_lean.y - 0.15 + sin(anim * 3.1) * 0.12, 0, _lean.x + sin(anim * 2.7) * 0.15)
	_sp_tail.scale = Vector3(1.0, 1.0 + sin(anim * 5.0) * 0.08 + minf(0.5, Vector2(_vel.x, _vel.z).length() * 0.06), 1.0) * fade
	_body.rotation = Vector3(_recoil.x * 0.6 - lunge * 0.3, 0, _recoil.z * 0.6)
	for i in _sp_motes.size():
		var a := anim * (2.2 + i * 0.4) + TAU * i / 3.0
		(_sp_motes[i] as Node3D).position = Vector3(cos(a) * 0.48, sin(a * 1.3) * 0.18, sin(a) * 0.48)
		(_sp_motes[i] as Node3D).scale = Vector3.ONE * fade


# ---------------------------------------------------------------- Rig interface
func set_weapon(_w: String, _enchant := Color(0, 0, 0, 0)) -> void:
	pass


func tip_pos() -> Vector3:
	if _mouth and _mouth.is_inside_tree():
		return _mouth.global_position
	return global_position + Vector3(0, 0.5, 0)


func play_clip(clip: String, _full := false, length := -1.0) -> void:
	_clip = clip
	_clip_t = 0.0
	_clip_len = length if length > 0.0 else 0.6
	if kind == "slime" and clip == "land":
		_splat(-9.0)


func stop_clip() -> void:
	_clip = ""


func play_cast() -> void:
	play_clip("spit", false, 0.5)


func hit(dir: Vector3, color := Color.WHITE) -> void:
	_flash_t = 0.12
	_flash_mat.albedo_color = Color(color.r, color.g, color.b, 0.0).lerp(Color(1, 1, 1, 0), 0.4)
	var d := dir
	d.y = 0.0
	if d.length_squared() < 1e-4:
		d = global_transform.basis.z
	var l := (global_transform.basis.inverse() * d.normalized()).normalized()
	_recoil_v += Vector3(-l.z, randf_range(-1.0, 1.0), l.x) * 6.0
	if kind == "slime":
		_splat(6.0)


func push(dir: Vector3, force: float) -> void:
	_push_force = force
	_push_at = anim
	_push_dir = dir
	var l := global_transform.basis.inverse() * Vector3(dir.x, 0, dir.z)
	if l.length() > 0.01:
		l = l.normalized()
		_recoil_v += Vector3(-l.z, 0, l.x) * minf(force, 20.0) * 0.6
	if kind == "slime":
		_splat(minf(force, 20.0))


func is_down() -> bool:
	return false


func animate(dt: float, speed: float, _active: bool, on_floor: bool) -> void:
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
	_up_vel = _vel.y
	_speed = speed / maxf(0.1, loco_scale)
	_floor = on_floor
	var st := _gather_statuses()
	if dead_t >= 0.0:
		dead_t += dt
	elif kind == "spider" or kind == "slime":
		_phase = fmod(_phase + dt * _speed / 1.6, 1.0)
	if _clip != "":
		_clip_t += dt
		if _clip_t > _clip_len:
			_clip = ""
	# recoil spring
	_recoil_v += (-_recoil * 90.0 - _recoil_v * 10.0) * dt
	_recoil += _recoil_v * dt
	_recoil = _recoil.limit_length(0.5)
	match kind:
		"spider":
			_animate_spider(dt, st)
		"wolf":
			_animate_wolf(dt, st)
		"bat":
			_animate_bat(dt, st)
		"slime":
			_animate_slime(dt, st)
		"spirit":
			_animate_spirit(dt, st)
	_update_overlay()
	swing = maxf(0.0, swing - dt / 0.35)
	if dead_t < 0.0 and _dead_mode != "":
		_dead_mode = ""
