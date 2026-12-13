class_name CastPose
extends SkeletonModifier3D
## The cast animation (CastAnim) on a skinned body: runs after the rig's RigMod each frame and adds the
## spell's gesture on top of the clips, the aim and the springs: the casting arm (upperarm_r) swings,
## the staff hand (hand_r) tips and spins the staff, the spine leans and twists.
## Skeleton space: +Y up, the model faces +Z, its left is +X (as in RigMod).

var caster_id := 0
var _b := {}
var _ok := false
var _chest_fwd := Vector3.BACK
## The last pose applied (tests read it): {arm, staff, body, u, w} or {}.
var last := {}
var last_fwd := Vector3.ZERO


func setup(sk: Skeleton3D) -> void:
	for n in ["spine_01", "spine_02", "spine_03", "upperarm_r", "lowerarm_r", "hand_r"]:
		_b[n] = sk.find_bone(n)
	_ok = _b.spine_03 >= 0 and _b.upperarm_r >= 0 and _b.hand_r >= 0
	if _ok:
		_chest_fwd = (sk.get_bone_global_rest(_b.spine_03).basis.inverse() * Vector3.BACK).normalized()


func _process_modification_with_delta(_delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or not _ok:
		return
	var p := CastAnim.play_of_id(caster_id)
	if p == null:
		last = {}
		return
	var s := p.pose()
	last = s
	var w: float = s.w
	var arm: Vector3 = s.arm * w
	var staff: Vector3 = s.staff * w
	var body: Vector2 = s.body * w
	var f := sk.get_bone_global_pose(_b.spine_03).basis * _chest_fwd
	f.y = 0.0
	var fwd := f.normalized() if f.length_squared() > 1e-6 else Vector3.BACK
	last_fwd = fwd
	var side := Vector3.UP.cross(fwd).normalized()   # the body's left; + angle about it tips up -> forward
	# the body: lean (+ forward) and twist (+ the casting shoulder forward), shared down the spine
	if absf(body.x) > 0.001 or absf(body.y) > 0.001:
		for e in [["spine_01", 0.25], ["spine_02", 0.35], ["spine_03", 0.4]]:
			var share: float = e[1]
			_rot(sk, _b[e[0]], side, body.x * share)
			_rot(sk, _b[e[0]], Vector3.UP, -body.y * share)
	# the arm swings at the shoulder: pitch raises it, yaw brings it across, roll turns it about itself
	if arm.length_squared() > 1e-6:
		_rot(sk, _b.upperarm_r, side, -arm.x)
		_rot(sk, _b.upperarm_r, Vector3.UP, arm.y)
		if absf(arm.z) > 0.001 and _b.lowerarm_r >= 0:
			var ua := sk.get_bone_global_pose(_b.upperarm_r).origin
			var la := sk.get_bone_global_pose(_b.lowerarm_r).origin
			if (la - ua).length() > 0.01:
				_rot(sk, _b.upperarm_r, (la - ua).normalized(), arm.z)
	# the staff in the fist: pitch tips the tip toward the target, yaw to the left (a twirl spins it), roll about the forearm
	# (the wrist keeps most of the staff's lean when the arm swings: raising the arm alone does not throw the tip back)
	var tip_p := staff.x + arm.x * 0.7
	if staff.length_squared() > 1e-6 or absf(tip_p) > 0.001:
		_rot(sk, _b.hand_r, side, tip_p)
		_rot(sk, _b.hand_r, fwd, -staff.y)
		if absf(staff.z) > 0.001 and _b.lowerarm_r >= 0:
			var lo := sk.get_bone_global_pose(_b.lowerarm_r).origin
			var hd := sk.get_bone_global_pose(_b.hand_r).origin
			if (hd - lo).length() > 0.01:
				_rot(sk, _b.hand_r, (hd - lo).normalized(), staff.z)


## Turns a bone about a skeleton-space axis, through its local rotation (so the bone stays where its
## parent puts it, and its children follow).
func _rot(sk: Skeleton3D, idx: int, axis: Vector3, a: float) -> void:
	if idx < 0 or absf(a) < 1e-5:
		return
	var par := sk.get_bone_parent(idx)
	var pb := sk.get_bone_global_pose(par).basis.orthonormalized() if par >= 0 else Basis.IDENTITY
	var la := (pb.inverse() * axis).normalized()
	if not la.is_finite() or la.length_squared() < 0.5:
		return
	sk.set_bone_pose_rotation(idx, (Quaternion(la, a) * sk.get_bone_pose_rotation(idx)).normalized())
