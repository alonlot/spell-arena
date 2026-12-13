class_name RigMod
extends SkeletonModifier3D
## Procedural layers on top of the blended clips (runs after the AnimationTree each frame):
## - strafing: the hips turn toward the move direction, the spine turns back to the target;
## - head look toward a point; flinch away from a hit; fists closed on held weapons;
## - cloth: the skirt bones (robe, tabard) clear the legs and trail with motion, the cape bones too;
## - aim: while casting, the spine turns and bends toward a point and the weapon arm points at it,
##   the weapon tilting toward it (a staff's tip leads the spell);
## - lean and twist of the upper body (springs driven by Rig: wind-up, release, blows, hits);
## - idle: breathing and a slow shift of weight from hip to hip;
## - feet on the ground: each foot moves to the ground under it (Rig casts the rays), the hips drop so
##   the lower foot reaches, the legs bend by two-bone IK (knees keep their bend direction) and a planted
##   foot tilts to the ground; turn steps lift the feet.
## Skeleton space: +Y up, the model faces +Z, its left is +X.

var hip_yaw := 0.0
var look_point := Vector3.INF     # skeleton space
var look_w := 0.0
var flinch_axis := Vector3.RIGHT  # skeleton space
var flinch := 0.0                 # radians
var vel := Vector3.ZERO           # skeleton-space velocity (m/s), for cloth
var fists := {}                   # bone index -> Quaternion (closed hand), applied every frame
var cloth := true
var aim_point := Vector3.INF      # skeleton space
var aim_w := 0.0                  # 0..1: the spine and the weapon arm turn toward aim_point
var arm_w := 0.0                  # 0..1: how far the weapon arm points (on top of aim_w)
var weapon_axis := Vector3.ZERO   # the held weapon's long axis in hand_r's bone space (ZERO = none)
var weapon_tilt := 0.5            # how far that axis turns from straight up toward the aim
var lean := 0.0                   # radians, + = the upper body leans forward
var twist := 0.0                  # radians around up, + = the right shoulder comes forward
var idle_w := 0.0                 # 0..1 breathing and weight shift
var feet_w := 0.0                 # 0..1 feet on the ground (foot IK)
var ground := [0.0, 0.0]          # ground height under each foot [l, r], skeleton space, relative to the root
var ground_n := [Vector3.UP, Vector3.UP]   # ground normal under each foot, skeleton space
var ground_ok := [false, false]
var lift := [0.0, 0.0]            # extra lift of each foot (turn steps), skeleton units
var foot_mid := [Vector3.ZERO, Vector3.ZERO]  # out: the animated middle of each foot (where Rig casts)
var hip_drop := 0.0               # out: how far the hips dropped (for tests)
var _g_s := [0.0, 0.0]
var _drop := 0.0
var _feet_ok := false
var _ankle_h := 0.1
var _ball_h := 0.015
var _t := randf() * 10.0
var _b := {}
var _skirt: Array = []
var _cape: Array = []
var _ready_ok := false
var _face_fwd := Vector3.BACK
var _chest_fwd := Vector3.BACK


func setup(sk: Skeleton3D) -> void:
	for n in ["pelvis", "spine_01", "spine_02", "spine_03", "neck_01", "Head", "thigh_l", "thigh_r", "calf_l", "calf_r",
			"foot_l", "foot_r", "ball_l", "ball_r", "cape_1", "cape_2", "upperarm_r", "lowerarm_r", "hand_r", "clavicle_l", "clavicle_r"]:
		_b[n] = sk.find_bone(n)
	if _b.pelvis < 0 or _b.Head < 0:
		return
	_feet_ok = _b.thigh_l >= 0 and _b.calf_l >= 0 and _b.foot_l >= 0 and _b.ball_l >= 0 \
		and _b.thigh_r >= 0 and _b.calf_r >= 0 and _b.foot_r >= 0 and _b.ball_r >= 0
	if _feet_ok:
		_ankle_h = sk.get_bone_global_rest(_b.foot_l).origin.y
		_ball_h = sk.get_bone_global_rest(_b.ball_l).origin.y
		for i in 2:
			var s := "lr"[i]
			foot_mid[i] = (sk.get_bone_global_rest(_b["foot_" + s]).origin + sk.get_bone_global_rest(_b["ball_" + s]).origin) * 0.5
	var head_rest := sk.get_bone_global_rest(_b.Head)
	_face_fwd = (head_rest.basis.inverse() * Vector3.BACK).normalized()
	if _b.spine_03 >= 0:
		_chest_fwd = (sk.get_bone_global_rest(_b.spine_03).basis.inverse() * Vector3.BACK).normalized()
	var pel_rest := sk.get_bone_global_rest(_b.pelvis)
	var down_p := (pel_rest.basis.inverse() * Vector3.DOWN).normalized()
	var i := 0
	while true:
		var idx := sk.find_bone("skirt_%d" % i)
		if idx < 0:
			break
		_skirt.append(_panel(sk, idx, down_p))
		i += 1
	if _b.cape_1 >= 0 and _b.spine_03 >= 0:
		var s3 := sk.get_bone_global_rest(_b.spine_03)
		_cape.append(_panel(sk, _b.cape_1, (s3.basis.inverse() * Vector3.DOWN).normalized()))
		if _b.cape_2 >= 0:
			var c1 := sk.get_bone_global_rest(_b.cape_1)
			_cape.append(_panel(sk, _b.cape_2, (c1.basis.inverse() * Vector3.DOWN).normalized()))
	_ready_ok = true


## A cloth bone hanging from its parent: outward direction d, swing axis, rest angle from "down".
func _panel(sk: Skeleton3D, idx: int, down: Vector3) -> Dictionary:
	var rest := sk.get_bone_rest(idx)
	var b0 := rest.basis.y.normalized()
	var d := b0 - down * b0.dot(down)
	if d.length() < 1e-3:
		d = Vector3.BACK
	d = d.normalized()
	var axis := down.cross(d).normalized()
	var a0 := atan2(b0.dot(d), b0.dot(down))
	return {idx = idx, rest = rest, down = down, d = d, axis = axis, a0 = a0, a = a0, av = 0.0}


func _process_modification_with_delta(delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or not _ready_ok:
		return
	var dt := clampf(delta, 0.0, 0.1)
	for idx in fists:
		sk.set_bone_pose_rotation(idx, fists[idx])
	_t += dt
	if absf(hip_yaw) > 0.01:
		_turn(sk, _b.pelvis, hip_yaw)
		for n in ["spine_01", "spine_02", "spine_03"]:
			_turn(sk, _b[n], -hip_yaw / 3.0)
	if idle_w > 0.01:
		_idle(sk)
	if _feet_ok:
		_feet(sk, dt)
	if absf(lean) > 0.002 or absf(twist) > 0.002:
		_lean_twist(sk)
	if aim_w > 0.01 and aim_point != Vector3.INF:
		_aim(sk)
	if absf(flinch) > 0.001:
		_rot_global(sk, _b.spine_02, flinch_axis, flinch * 0.45)
		_rot_global(sk, _b.spine_03, flinch_axis, flinch * 0.35)
		_rot_global(sk, _b.Head, flinch_axis, flinch * 0.4)
	if look_w > 0.01 and look_point != Vector3.INF:
		_look(sk)
	if cloth:
		_cloth(sk, dt)


func _turn(sk: Skeleton3D, idx: int, a: float) -> void:
	_rot_global(sk, idx, Vector3.UP, a)


func _rot_global(sk: Skeleton3D, idx: int, axis: Vector3, a: float) -> void:
	if idx < 0:
		return
	var gp := sk.get_bone_global_pose(idx)
	sk.set_bone_global_pose(idx, Transform3D(Basis(axis.normalized(), a) * gp.basis, gp.origin))


func _look(sk: Skeleton3D) -> void:
	var hp := sk.get_bone_global_pose(_b.Head)
	var fwd := (hp.basis * _face_fwd).normalized()
	var to := look_point - hp.origin
	if to.length() < 0.3:
		return
	to = to.normalized()
	var ang := fwd.angle_to(to)
	if ang < 0.01:
		return
	var axis := fwd.cross(to)
	if axis.length() < 1e-4:
		return
	ang = minf(ang, 1.1) * look_w
	axis = axis.normalized()
	_rot_global(sk, _b.neck_01, axis, ang * 0.4)
	_rot_global(sk, _b.Head, axis, ang * 0.6)


## The chest's forward direction on the ground plane (skeleton space).
func _chest_flat(sk: Skeleton3D) -> Vector3:
	var f := sk.get_bone_global_pose(_b.spine_03).basis * _chest_fwd
	f.y = 0.0
	return f.normalized() if f.length_squared() > 1e-6 else Vector3.BACK


## Breathing (the chest rises and the shoulders lift a little) and a slow sway of the hips.
func _idle(sk: Skeleton3D) -> void:
	var br := sin(_t * TAU / 3.7)
	var sw := sin(_t * TAU / 7.3)
	var fwd := _chest_flat(sk)
	var right := Vector3.UP.cross(fwd).normalized()       # axis: + leans forward
	_rot_global(sk, _b.spine_02, right, -0.012 * br * idle_w)
	_rot_global(sk, _b.spine_03, right, -0.02 * br * idle_w)
	_rot_global(sk, _b.Head, right, 0.025 * br * idle_w)
	# the shoulders rise as the chest fills
	if _b.clavicle_l >= 0 and _b.clavicle_r >= 0:
		_rot_global(sk, _b.clavicle_l, fwd, -0.03 * br * idle_w)
		_rot_global(sk, _b.clavicle_r, fwd, 0.03 * br * idle_w)
	# weight from one hip to the other: the pelvis rolls, the spine rolls back so the head stays level
	_rot_global(sk, _b.pelvis, fwd, 0.022 * sw * idle_w)
	_rot_global(sk, _b.spine_01, fwd, -0.014 * sw * idle_w)
	_rot_global(sk, _b.spine_03, fwd, -0.01 * sw * idle_w)


## Feet on the ground: see the header. Ground heights come from Rig (one frame old, which is fine).
func _feet(sk: Skeleton3D, dt: float) -> void:
	var anim_pos := []
	for i in 2:
		var s := "lr"[i]
		var a := sk.get_bone_global_pose(_b["foot_" + s]).origin
		var bl := sk.get_bone_global_pose(_b["ball_" + s]).origin
		foot_mid[i] = (a + bl) * 0.5
		anim_pos.append([a, bl])
		var gt: float = ground[i] if ground_ok[i] else 0.0
		_g_s[i] = lerpf(_g_s[i], gt, minf(1.0, dt * 14.0))
	var w := feet_w
	if w < 0.01 and absf(_drop) < 0.002:
		_drop = 0.0
		hip_drop = 0.0
		return
	# the hips drop so that the lower foot can reach its ground (and rise a little for a higher one)
	var want := clampf(minf(_g_s[0], _g_s[1]), -0.42, 0.06) * w
	_drop = lerpf(_drop, want, minf(1.0, dt * 10.0))
	hip_drop = _drop
	var pg := sk.get_bone_global_pose(_b.pelvis)
	pg.origin.y += _drop
	sk.set_bone_global_pose(_b.pelvis, pg)
	if w < 0.01:
		return
	for i in 2:
		var s := "lr"[i]
		var a0: Vector3 = anim_pos[i][0]
		var b0: Vector3 = anim_pos[i][1]
		var n: Vector3 = ground_n[i] if ground_ok[i] else Vector3.UP
		if n.y < 0.5:
			n = Vector3.UP
		# how high the clip lifts this foot above flat ground (0 = planted)
		var up_k := maxf(0.0, minf(a0.y - _ankle_h, b0.y - _ball_h))
		var plant := 1.0 - smoothstep(0.02, 0.1, up_k)
		# the ground plane under the middle of the foot, at the ankle
		var mid := (a0 + b0) * 0.5
		var dxz := Vector3(a0.x - mid.x, 0, a0.z - mid.z)
		var plane: float = _g_s[i] - (n.x * dxz.x + n.z * dxz.z) / n.y
		var target := a0 + Vector3(0, (plane + float(lift[i])) * w, 0)
		var fg := sk.get_bone_global_pose(_b["foot_" + s])
		var foot_basis := fg.basis
		_leg_ik(sk, _b["thigh_" + s], _b["calf_" + s], _b["foot_" + s], target)
		# the foot keeps its clip rotation, tilted to the ground when planted
		var tilt := Basis()
		var ang := Vector3.UP.angle_to(n)
		if ang > 0.01:
			tilt = Basis(Vector3.UP.cross(n).normalized(), minf(ang, 0.5) * plant * w)
		var nf := sk.get_bone_global_pose(_b["foot_" + s])
		sk.set_bone_global_pose(_b["foot_" + s], Transform3D(tilt * foot_basis, nf.origin))


## Two-bone IK: turn the thigh and the calf so the ankle reaches target; the knee keeps its bend plane.
func _leg_ik(sk: Skeleton3D, thigh: int, calf: int, foot: int, target: Vector3) -> void:
	var h := sk.get_bone_global_pose(thigh).origin
	var k := sk.get_bone_global_pose(calf).origin
	var a := sk.get_bone_global_pose(foot).origin
	var l1 := h.distance_to(k)
	var l2 := k.distance_to(a)
	var ht := target - h
	var d := ht.length()
	if d < 1e-4 or l1 < 1e-4 or l2 < 1e-4:
		return
	var u := ht / d
	d = clampf(d, absf(l1 - l2) + 1e-3, l1 + l2 - 1e-3)
	# the knee's bend direction: away from the hip-ankle line, or forward
	var ha := a - h
	var pole := (k - h) - ha * ((k - h).dot(ha) / maxf(ha.length_squared(), 1e-6))
	if pole.length_squared() < 1e-6:
		pole = Vector3.BACK
	pole = (pole - u * pole.dot(u))
	if pole.length_squared() < 1e-8:
		return
	pole = pole.normalized()
	var ca := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var k2 := h + (u * ca + pole * sqrt(1.0 - ca * ca)) * l1
	var a2 := h + u * d
	_aim_bone(sk, thigh, k - h, k2 - h)
	var kk := sk.get_bone_global_pose(calf).origin
	var aa := sk.get_bone_global_pose(foot).origin
	_aim_bone(sk, calf, aa - kk, a2 - kk)


## Turn a bone (globally, about its own origin) so direction from becomes direction to.
func _aim_bone(sk: Skeleton3D, idx: int, from: Vector3, to: Vector3) -> void:
	if from.length_squared() < 1e-8 or to.length_squared() < 1e-8:
		return
	var f := from.normalized()
	var t := to.normalized()
	var ax := f.cross(t)
	var ang := f.angle_to(t)
	if ang < 1e-4 or ax.length_squared() < 1e-12:
		return
	_rot_global(sk, idx, ax.normalized(), ang)


func _lean_twist(sk: Skeleton3D) -> void:
	var fwd := _chest_flat(sk)
	var right := Vector3.UP.cross(fwd).normalized()
	for e in [["spine_01", 0.25], ["spine_02", 0.35], ["spine_03", 0.4]]:
		var share: float = e[1]
		_rot_global(sk, _b[e[0]], right, lean * share)
		_rot_global(sk, _b[e[0]], Vector3.UP, -twist * share)


## The chest turns and bends toward aim_point; the weapon arm points at it and the weapon tilts.
func _aim(sk: Skeleton3D) -> void:
	var s3 := sk.get_bone_global_pose(_b.spine_03)
	var fwd := _chest_flat(sk)
	var to := aim_point - s3.origin
	var flat := Vector3(to.x, 0, to.z)
	if flat.length() < 0.3:
		return
	var fd := flat.normalized()
	var yaw := clampf(atan2(fwd.cross(fd).y, fwd.dot(fd)), -1.2, 1.2) * aim_w
	var pitch := clampf(atan2(to.y, flat.length()), -0.8, 0.8) * aim_w * 0.55
	var right := Vector3.UP.cross(fd).normalized()
	for e in [["spine_01", 0.2], ["spine_02", 0.35], ["spine_03", 0.45]]:
		var share: float = e[1]
		_rot_global(sk, _b[e[0]], Vector3.UP, yaw * share)
		_rot_global(sk, _b[e[0]], right, -pitch * share)
	if arm_w < 0.01 or _b.upperarm_r < 0 or _b.hand_r < 0:
		return
	# the arm: turn the upper arm so the shoulder-to-hand line points along the aim
	var w := arm_w * aim_w
	var sh := sk.get_bone_global_pose(_b.upperarm_r).origin
	var hp := sk.get_bone_global_pose(_b.hand_r).origin
	var cur := hp - sh
	var want := aim_point - sh
	if cur.length() > 0.05 and want.length() > 0.3:
		var ax := cur.cross(want)
		if ax.length() > 1e-5:
			_rot_global(sk, _b.upperarm_r, ax.normalized(), minf(cur.angle_to(want), 1.6) * w)
	if weapon_axis == Vector3.ZERO:
		return
	# the weapon: its long axis turns from straight up toward the aim
	var hg := sk.get_bone_global_pose(_b.hand_r)
	var wa := (hg.basis * weapon_axis).normalized()
	var to2 := (aim_point - hg.origin).normalized()
	var target := Vector3.UP.lerp(to2, weapon_tilt).normalized()
	var ax2 := wa.cross(target)
	if ax2.length() > 1e-5:
		# (the arm swinging forward can tip the staff far back, so allow a large turn)
		_rot_global(sk, _b.hand_r, ax2.normalized(), minf(wa.angle_to(target), 2.6) * minf(1.0, w * 1.1))


func _point(sk: Skeleton3D, inv: Transform3D, bone: String) -> Vector3:
	return inv * sk.get_bone_global_pose(_b[bone]).origin


func _cloth(sk: Skeleton3D, dt: float) -> void:
	if not _skirt.is_empty() and _b.pelvis >= 0:
		var pg := sk.get_bone_global_pose(_b.pelvis)
		var inv := pg.affine_inverse()
		var pts := []
		for s in ["l", "r"]:
			var hip := _point(sk, inv, "thigh_" + s)
			var knee := _point(sk, inv, "calf_" + s)
			var ankle := _point(sk, inv, "foot_" + s)
			pts.append([hip.lerp(knee, 0.5), 0.085])
			pts.append([knee, 0.075])
			pts.append([knee.lerp(ankle, 0.5), 0.065])
			pts.append([ankle, 0.06])
		var v := inv.basis * vel
		for p in _skirt:
			_swing(sk, p, pts, v, dt, 0.11, 0.04)
	if not _cape.is_empty() and _b.spine_03 >= 0:
		var sg := sk.get_bone_global_pose(_b.spine_03)
		var inv2 := sg.affine_inverse()
		var pts2 := [[_point(sk, inv2, "pelvis"), 0.17]]
		for s in ["l", "r"]:
			pts2.append([_point(sk, inv2, "thigh_" + s).lerp(_point(sk, inv2, "calf_" + s), 0.5), 0.1])
			pts2.append([_point(sk, inv2, "calf_" + s), 0.09])
		var v2 := inv2.basis * vel
		_swing(sk, _cape[0], pts2, v2, dt, 0.3, 0.08)
		if _cape.size() > 1:
			var cg := sk.get_bone_global_pose(_b.cape_1)
			var inv3 := cg.affine_inverse()
			var pts3 := []
			for s in ["l", "r"]:
				pts3.append([_point(sk, inv3, "calf_" + s), 0.09])
				pts3.append([_point(sk, inv3, "foot_" + s), 0.08])
			_swing(sk, _cape[1], pts3, inv3.basis * vel, dt, 0.3, 0.05)


## Swing a cloth bone outward so it clears the given points [pos, radius] (in its parent's space),
## trail it behind the motion, and spring toward that angle.
func _swing(sk: Skeleton3D, p: Dictionary, pts: Array, v: Vector3, dt: float, half_w: float, trail: float) -> void:
	var rest: Transform3D = p.rest
	var down: Vector3 = p.down
	var d: Vector3 = p.d
	var axis: Vector3 = p.axis
	var a0: float = p.a0
	var target := a0
	for e in pts:
		var q: Vector3 = e[0] - rest.origin
		var along := q.dot(down)
		if along < 0.04:
			continue
		var lat := absf(q.dot(axis))
		var w := clampf(1.0 - (lat - half_w) / 0.1, 0.0, 1.0)
		if w <= 0.0:
			continue
		var ap := atan2(q.dot(d) + float(e[1]), along)
		if ap > a0:
			target = maxf(target, lerpf(a0, ap, w))
	target += clampf(-v.dot(d) * trail, -0.15, 0.7)
	var a: float = p.a
	var av: float = p.av
	# stiff spring toward the target, faster when it must clear a leg (sub-stepped for low frame rates)
	var steps := int(ceil(dt / 0.012))
	var h := dt / maxf(1.0, float(steps))
	for _i in steps:
		var k := 260.0 if target > a else 90.0
		av += (target - a) * k * h
		av *= maxf(0.0, 1.0 - 14.0 * h)
		a += av * h
	if a < target - 0.35:
		a = target - 0.35
	p.a = a
	p.av = av
	var b := Basis(axis, a - a0) * rest.basis
	sk.set_bone_pose_rotation(p.idx, b.get_rotation_quaternion())
