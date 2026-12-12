class_name RigMod
extends SkeletonModifier3D
## Procedural layers on top of the blended clips (runs after the AnimationTree each frame):
## - strafing: the hips turn toward the move direction, the spine turns back to the target;
## - head look toward a point; flinch away from a hit; fists closed on held weapons;
## - cloth: the skirt bones (robe, tabard) clear the legs and trail with motion, the cape bones too.
## Skeleton space: +Y up, the model faces +Z.

var hip_yaw := 0.0
var look_point := Vector3.INF     # skeleton space
var look_w := 0.0
var flinch_axis := Vector3.RIGHT  # skeleton space
var flinch := 0.0                 # radians
var vel := Vector3.ZERO           # skeleton-space velocity (m/s), for cloth
var fists := {}                   # bone index -> Quaternion (closed hand), applied every frame
var cloth := true
var _b := {}
var _skirt: Array = []
var _cape: Array = []
var _ready_ok := false
var _face_fwd := Vector3.BACK


func setup(sk: Skeleton3D) -> void:
	for n in ["pelvis", "spine_01", "spine_02", "spine_03", "neck_01", "Head", "thigh_l", "thigh_r", "calf_l", "calf_r",
			"foot_l", "foot_r", "cape_1", "cape_2"]:
		_b[n] = sk.find_bone(n)
	if _b.pelvis < 0 or _b.Head < 0:
		return
	var head_rest := sk.get_bone_global_rest(_b.Head)
	_face_fwd = (head_rest.basis.inverse() * Vector3.BACK).normalized()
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
	if absf(hip_yaw) > 0.01:
		_turn(sk, _b.pelvis, hip_yaw)
		for n in ["spine_01", "spine_02", "spine_03"]:
			_turn(sk, _b[n], -hip_yaw / 3.0)
	if flinch > 0.001:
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
