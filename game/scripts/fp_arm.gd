class_name FPArm
extends Node3D
## One first-person arm (tools/blender/make_fp_arms.py): a skinned leather glove with real fingers, the cuff
## and the robe's bell sleeve. Each frame the owner gives the hand's place (a pivot transform in the parent's
## space, the grip or the book); the arm reaches it from a fixed shoulder with a two-bone IK (the elbow hangs
## down and out, and leans toward a straight wrist). The fingers blend between named poses on springs (each
## finger a little slower than the one before it, so a hand closes in a wave), the sleeve's hem swings.
## Cheap: one skinned mesh, about 20 bone poses a frame, no allocations per frame.
##
## Design space (the arm's skeleton space): +Y up, the arm points along -Z, palm down; the right thumb is -X.

const FINGERS := ["index", "middle", "ring", "pinky"]
## Finger poses: per finger [flex 1, flex 2, flex 3, spread] (radians, + curls toward the palm / fans out);
## thumb [cmc flex, cmc abduct, cmc roll, mcp flex, ip flex].
const POSES := {
	"relax": {index = [0.22, 0.32, 0.18, 0.02], middle = [0.3, 0.4, 0.22, 0.0], ring = [0.36, 0.46, 0.24, 0.02], pinky = [0.44, 0.52, 0.28, 0.06],
		thumb = [0.1, 0.15, 0.1, 0.15, 0.2]},
	"fist": {index = [1.45, 1.75, 0.85, 0.0], middle = [1.5, 1.8, 0.85, 0.0], ring = [1.55, 1.8, 0.85, 0.0], pinky = [1.6, 1.75, 0.85, 0.0],
		thumb = [0.75, -0.1, 0.65, 0.55, 0.55]},
	"open": {index = [0.04, 0.06, 0.04, 0.06], middle = [0.03, 0.05, 0.03, 0.0], ring = [0.05, 0.06, 0.04, 0.06], pinky = [0.08, 0.08, 0.05, 0.12],
		thumb = [-0.05, 0.4, 0.0, 0.05, 0.05]},
	"spread": {index = [-0.12, 0.0, 0.0, 0.24], middle = [-0.14, 0.0, 0.0, 0.05], ring = [-0.12, 0.0, 0.0, 0.22], pinky = [-0.08, 0.0, 0.0, 0.42],
		thumb = [-0.25, 0.75, -0.1, -0.1, 0.0]},
	"point": {index = [0.02, 0.04, 0.02, 0.04], middle = [1.4, 1.7, 0.8, 0.0], ring = [1.5, 1.75, 0.8, 0.0], pinky = [1.55, 1.7, 0.8, 0.0],
		thumb = [0.7, -0.05, 0.55, 0.45, 0.35]},
	"claw": {index = [0.55, 1.05, 0.95, 0.12], middle = [0.5, 1.05, 0.95, 0.02], ring = [0.55, 1.05, 0.95, 0.12], pinky = [0.65, 1.0, 0.9, 0.22],
		thumb = [0.25, 0.45, 0.3, 0.45, 0.6]},
	"cup": {index = [0.35, 0.45, 0.25, 0.05], middle = [0.32, 0.45, 0.25, 0.0], ring = [0.36, 0.48, 0.25, 0.05], pinky = [0.42, 0.5, 0.25, 0.1],
		thumb = [0.2, 0.35, 0.3, 0.25, 0.25]},
	# the left hand on the book's left edge: fingers curled under the cover, thumb flat on the page
	# (the player fits the thumb onto the page: see Player._fit_book)
	"book": {index = [0.14, 0.12, 0.06, 0.12], middle = [0.1, 0.1, 0.05, 0.02], ring = [0.06, 0.08, 0.05, 0.1], pinky = [0.04, 0.08, 0.05, 0.2],
		thumb = [0.6, 0.3, 0.5, 0.4, 0.3]},
	"book_lift": {index = [0.16, 0.12, 0.06, 0.12], middle = [0.12, 0.1, 0.05, 0.02], ring = [0.14, 0.12, 0.06, 0.1], pinky = [0.2, 0.16, 0.08, 0.2],
		thumb = [0.4, 0.5, 0.5, 0.2, 0.2]},
}
## Spring stiffness per finger (the index leads, the little finger trails).
const STIFF := {index = 520.0, middle = 440.0, ring = 380.0, pinky = 320.0, thumb = 470.0}

var side := 1.0               # 1 right, -1 left
var sfx := "r"
var model: Node3D
var skel: Skeleton3D
var mesh: MeshInstance3D
## Shoulder in the parent's space (camera space): the arm reaches from here.
var shoulder := Vector3(0.2, -0.24, 0.1)
## How far the elbow hangs out to the side (+ outward) and down.
var pole := Vector3(0.7, -1.0, 0.2)
## Where the hand bone sits in the pivot's frame (set by the owner: the grip, or the book hold).
var hand_in_pivot := Transform3D.IDENTITY
var tremble := 0.0            # 0..1: fingers shake (charging)
var gravity := Vector3.DOWN   # in the parent's space, for the sleeve
var _to_sk := Transform3D.IDENTITY
var _b := {}                  # bone name (no suffix) -> index
var _rest := {}               # index -> local rest Transform3D
var _grest := {}              # index -> global rest Transform3D
var _ax := {}                 # index -> [flex axis (local), spread axis (local)]
var _thumb_ax := []           # thumb_01 local axes [flex, abduct, roll]
var _len := Vector2.ZERO      # upper arm, forearm
var cur := {}                 # finger -> PackedFloat32Array
var _vel := {}
var target := {}
var _t := 0.0
var _sleeve_tip := Vector3.ZERO
var _sleeve_v := Vector3.ZERO
var _sleeve_ok := false
var _hrest_inv := Basis.IDENTITY
var _lower_y0 := Vector3.FORWARD
var _upper_y0 := Vector3.FORWARD
static var _grip_cache := {}


func setup(right: bool, robe: Material, trim: Material) -> void:
	side = 1.0 if right else -1.0
	sfx = "r" if right else "l"
	var sc: PackedScene = load("res://assets/models/fp/fp_arm_%s.glb" % sfx)
	model = sc.instantiate()
	add_child(model)
	skel = model.find_children("*", "Skeleton3D", true, false)[0]
	mesh = model.find_children("*", "MeshInstance3D", true, false)[0]
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the glove keeps its leather even in deep shade (it fills a quarter of the screen)
	var mats := {
		"c_glove": _glove_mat(Color(0.62, 0.45, 0.33)),
		"c_glove_dark": _glove_mat(Color(0.36, 0.25, 0.18)),
		"c_seam": CharMats.plain(Color(0.12, 0.08, 0.05), 0.75),
		"c_brass": CharMats.get_mat("c_brass"),
		"c_robe": robe, "c_robe_trim": trim}
	CharMats.apply(model, mats)
	_to_sk = (global_transform.affine_inverse() * skel.global_transform).affine_inverse() if is_inside_tree() else Transform3D.IDENTITY
	for i in skel.get_bone_count():
		var nm := String(skel.get_bone_name(i))
		_b[nm.trim_suffix("_" + sfx)] = i
		_rest[i] = skel.get_bone_rest(i)
		_grest[i] = skel.get_bone_global_rest(i)
	_hrest_inv = (_grest[_b.hand] as Transform3D).basis.inverse()
	var up_o: Vector3 = (_grest[_b.upperarm] as Transform3D).origin
	var lo_o: Vector3 = (_grest[_b.lowerarm] as Transform3D).origin
	var ha_o: Vector3 = (_grest[_b.hand] as Transform3D).origin
	_len = Vector2(up_o.distance_to(lo_o), lo_o.distance_to(ha_o))
	_upper_y0 = (lo_o - up_o).normalized()
	_lower_y0 = (ha_o - lo_o).normalized()
	# finger axes from the rest geometry: flex turns a bone toward the palm, spread fans it away from the middle
	var palm := Vector3.DOWN
	var mid_x: float = (_grest[_b.middle_01] as Transform3D).origin.x
	for f in FINGERS:
		var p0: Vector3 = (_grest[_b[f + "_01"]] as Transform3D).origin
		var p3: Vector3 = (_grest[_b[f + "_03"]] as Transform3D).origin
		var d := (p3 - p0).normalized()
		var fx := p0.x - mid_x
		var sdir := Vector3(signf(fx) if absf(fx) > 0.004 else -side * 0.4, 0, 0)
		for k in 3:
			var idx: int = _b["%s_0%d" % [f, k + 1]]
			var bi := (_grest[idx] as Transform3D).basis.inverse()
			_ax[idx] = [(bi * d.cross(palm)).normalized(), (bi * d.cross(sdir)).normalized() if sdir != Vector3.ZERO else Vector3.ZERO]
	# thumb: flex toward its pad, abduct away from the palm, roll about itself
	var t0: Vector3 = (_grest[_b.thumb_01] as Transform3D).origin
	var t3: Vector3 = (_grest[_b.thumb_03] as Transform3D).origin
	var td := (t3 - t0).normalized()
	var nail := Vector3(-0.62 * side, 0.72, -0.3).normalized()
	nail = (nail - td * nail.dot(td)).normalized()
	for k in 3:
		var idx2: int = _b["thumb_0%d" % (k + 1)]
		var bi2 := (_grest[idx2] as Transform3D).basis.inverse()
		_ax[idx2] = [(bi2 * td.cross(-nail)).normalized(), Vector3.ZERO]
		if k == 0:
			# abduct: lifts the thumb off the palm (toward the back of the hand), roll: about its length
			var abd := td.cross(Vector3.UP).normalized() * side
			_thumb_ax = [(bi2 * td.cross(-nail)).normalized(), (bi2 * abd).normalized(), (bi2 * td).normalized()]
	for f in FINGERS + ["thumb"]:
		var p: Array = POSES.relax[f]
		cur[f] = PackedFloat32Array(p)
		_vel[f] = PackedFloat32Array()
		_vel[f].resize(p.size())
		target[f] = PackedFloat32Array(p)
	if _b.has("sleeve"):
		_sleeve_ok = true


static func _glove_mat(tint: Color) -> Material:
	var m: Material = CharMats.pbr("leather", 0.12, tint, 0.55)
	return m


# ---------------------------------------------------------------- poses
## Aim the fingers at a named pose (or a pose dictionary).
func set_pose(p) -> void:
	var d: Dictionary = POSES.get(p, POSES.relax) if p is String else p
	for f in d:
		var src: Array = d[f]
		var t: PackedFloat32Array = target[f]
		for k in src.size():
			t[k] = src[k]


## Aim at a blend of two poses (t 0 = a, 1 = b).
func set_pose_mix(a, b, t: float) -> void:
	var da: Dictionary = POSES.get(a, POSES.relax) if a is String else a
	var db: Dictionary = POSES.get(b, POSES.relax) if b is String else b
	for f in da:
		var pa: Array = da[f]
		var pb: Array = db.get(f, pa)
		var tt: PackedFloat32Array = target[f]
		for k in pa.size():
			tt[k] = lerpf(float(pa[k]), float(pb[k]), t)


## Snap the fingers to their targets (no spring), e.g. after a teleport or at the start.
func snap() -> void:
	for f in target:
		cur[f] = (target[f] as PackedFloat32Array).duplicate()
		(_vel[f] as PackedFloat32Array).fill(0.0)


## The grip around a handle of radius r (finger flexes fitted so each bone just touches it): a pose dictionary.
## The handle runs through c along g (design space of this arm).
func fit_grip(c: Vector3, g: Vector3, r: float) -> Dictionary:
	var key := "%s|%.4f|%s|%s" % [sfx, r, c, g]
	if _grip_cache.has(key):
		return _grip_cache[key]
	var out := {}
	var gn := g.normalized()
	for f in FINGERS:
		var pts: Array[Vector3] = []
		for k in 3:
			pts.append((_grest[_b["%s_0%d" % [f, k + 1]]] as Transform3D).origin)
		var tip_dir := (pts[2] - pts[1]).normalized()
		pts.append(pts[2] + tip_dir * _tip_len(f))
		var d := (pts[3] - pts[0]).normalized()
		var axis := d.cross(Vector3.DOWN).normalized()
		var rad := [0.0101, 0.0094, 0.0087]
		if f == "pinky":
			rad = [0.0088, 0.0082, 0.0076]
		var flex := [0.0, 0.0, 0.0]
		var maxa := [1.2, 1.95, 1.3]
		for j in 3:
			var a := 0.0
			while a < maxa[j]:
				var a2 := a + 0.015
				var q := _rot_chain(pts, axis, j, a2)
				var hit := false
				for s in range(j, 3):
					if _seg_line_dist(q[s], q[s + 1], c, gn) <= r + rad[s] + 0.0006:
						hit = true
						break
				if hit:
					break
				a = a2
			flex[j] = a
			pts = _rot_chain(pts, axis, j, a)
		out[f] = [flex[0], flex[1], flex[2], 0.0]
	# the thumb over the fingers: its pad on the back of the index's middle bone, clear of the handle
	var ip := _finger_fk("index", out.index)
	var mid: Vector3 = (ip[1] + ip[2]) * 0.5
	var v := mid - c
	var radial := (v - gn * v.dot(gn)).normalized()
	var tgt := mid + radial * 0.012 + gn * 0.006
	out["thumb"] = fit_thumb(tgt, func(pts: Array) -> float:
		var pen := 0.0
		for q in pts:
			var w: Vector3 = q - c
			pen += maxf(0.0, r + 0.0105 - (w - gn * w.dot(gn)).length())
			for k in 3:
				pen += maxf(0.0, 0.017 - _seg_point_dist(ip[k], ip[k + 1], q))
		return pen)
	_grip_cache[key] = out
	return out


## Fingertip chain (design space, rest hand) for flexes [f1, f2, f3, spread]: the four joint points.
func _finger_fk(f: String, flex: Array) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for k in 3:
		pts.append((_grest[_b["%s_0%d" % [f, k + 1]]] as Transform3D).origin)
	pts.append(pts[2] + (pts[2] - pts[1]).normalized() * _tip_len(f))
	var axis := (pts[3] - pts[0]).normalized().cross(Vector3.DOWN).normalized()
	for j in 3:
		pts = _rot_chain(pts, axis, j, float(flex[j]))
	return pts


static func _seg_point_dist(a: Vector3, b: Vector3, p: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
	return (a + ab * t).distance_to(p)


## The thumb's joint points (design space) for thumb params [cmc flex, abduct, roll, mcp, ip]: base, mcp, ip, tip.
func thumb_fk(t: Array) -> Array[Vector3]:
	var t0: Vector3 = (_grest[_b.thumb_01] as Transform3D).origin
	var t1: Vector3 = (_grest[_b.thumb_02] as Transform3D).origin
	var t2: Vector3 = (_grest[_b.thumb_03] as Transform3D).origin
	var td := (t2 - t0).normalized()
	var t3 := t2 + td * 0.028
	var nail := Vector3(-0.62 * side, 0.72, -0.3).normalized()
	nail = (nail - td * nail.dot(td)).normalized()
	var fx := td.cross(-nail).normalized()
	var abd := (td.cross(Vector3.UP) * side).normalized()
	var r1 := Basis(td, float(t[2]) * side) * Basis(abd, float(t[1])) * Basis(fx, float(t[0]))
	var r2 := r1 * Basis(fx, float(t[3]))
	var r3 := r2 * Basis(fx, float(t[4]))
	var p1 := t0 + r1 * (t1 - t0)
	var p2 := p1 + r2 * (t2 - t1)
	var p3 := p2 + r3 * (t3 - t2)
	return [t0, p1, p2, p3]


## Thumb params that put the thumb's tip at target (design space), keeping penalty(points) low
## (points sampled along the thumb). A coarse search, done once per hold.
func fit_thumb(target: Vector3, penalty: Callable) -> Array:
	var score := func(prm: Array) -> float:
		var pts := thumb_fk(prm)
		var samp: Array = []
		for k in 3:
			for i in 3:
				samp.append(pts[k].lerp(pts[k + 1], (i + 1) / 3.0))
		var lim := 0.0
		for k in 5:
			lim += maxf(0.0, absf(float(prm[k])) - 1.5)
		return pts[3].distance_to(target) + float(penalty.call(samp)) * 4.0 + lim
	# coarse grid, then coordinate descent
	var best := [0.2, 0.2, 0.2, 0.2, 0.2]
	var best_s := 1e9
	var fl := -0.5
	while fl <= 1.5:
		var ab := -0.9
		while ab <= 1.1:
			for ro in [-0.5, 0.0, 0.5, 1.0]:
				var mc := 0.0
				while mc <= 1.3:
					for ipk in [0.3, 0.9]:
						var prm := [fl, ab, ro, mc, mc * ipk + 0.1]
						var sc: float = score.call(prm)
						if sc < best_s:
							best_s = sc
							best = prm
					mc += 0.25
			ab += 0.25
		fl += 0.25
	for step in [0.1, 0.05, 0.02]:
		for _pass in 3:
			for k in 5:
				for sg in [-1.0, 1.0]:
					var prm2: Array = best.duplicate()
					prm2[k] = float(prm2[k]) + step * sg
					var sc2: float = score.call(prm2)
					if sc2 < best_s:
						best_s = sc2
						best = prm2
	return best


func _tip_len(f: String) -> float:
	match f:
		"index": return 0.021
		"middle": return 0.022
		"ring": return 0.021
	return 0.019


static func _rot_chain(pts: Array[Vector3], axis: Vector3, j: int, a: float) -> Array[Vector3]:
	var out: Array[Vector3] = pts.duplicate()
	if absf(a) < 1e-6:
		return out
	var b := Basis(axis, a)
	for k in range(j + 1, pts.size()):
		out[k] = pts[j] + b * (pts[k] - pts[j])
	return out


static func _seg_line_dist(a: Vector3, b: Vector3, c: Vector3, g: Vector3) -> float:
	# distance from segment ab to the infinite line through c along g (sampled; short segments)
	var best := 1e9
	for i in 7:
		var p := a.lerp(b, i / 6.0)
		var v := p - c
		best = minf(best, (v - g * v.dot(g)).length())
	return best


# ---------------------------------------------------------------- per frame
## Place the arm: pivot is the hand's frame in the parent's space (camera space).
func update(pivot: Transform3D, dt: float) -> void:
	if skel == null:
		return
	_t += dt
	_fingers(dt)
	var hand_g := _to_sk * pivot * hand_in_pivot
	var sh := _to_sk * shoulder
	var w := hand_g.origin
	var l1 := _len.x
	var l2 := _len.y
	var to := w - sh
	var dist := to.length()
	if dist > l1 + l2 - 0.003:
		# out of reach: the shoulder follows (it is off screen)
		sh = w - to.normalized() * (l1 + l2 - 0.003)
		to = w - sh
		dist = to.length()
	elif dist < absf(l1 - l2) + 0.02:
		sh = w - to.normalized() * (absf(l1 - l2) + 0.02)
		to = w - sh
		dist = to.length()
	var dn := to / maxf(dist, 1e-5)
	# the elbow: on the circle around the shoulder-to-wrist line, toward a blend of "down and out" and
	# the place a straight wrist would put it
	var hand_rot := hand_g.basis * _hrest_inv
	var straight := w + hand_rot * (-_lower_y0) * l2
	var pv := (_to_sk.basis * pole).normalized() * 0.6 + (straight - sh).normalized() * 0.4
	var perp := pv - dn * pv.dot(dn)
	if perp.length_squared() < 1e-6:
		perp = Vector3.DOWN - dn * dn.y
	perp = perp.normalized()
	var a := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(0.0, l1 * l1 - a * a))
	var e := sh + dn * a + perp * h
	# bases: the forearm takes the hand's twist, the upper arm the forearm's
	var xh := hand_rot * Vector3.RIGHT
	var ly := (w - e).normalized()
	var lx := xh - ly * xh.dot(ly)
	if lx.length_squared() < 1e-6:
		lx = perp.cross(ly)
	lx = lx.normalized()
	var uy := (e - sh).normalized()
	var ux := lx - uy * lx.dot(uy)
	if ux.length_squared() < 1e-6:
		ux = perp.cross(uy)
	ux = ux.normalized()
	var ib := _basis_from(Vector3.RIGHT, _upper_y0).inverse()
	var up_g := Transform3D(_basis_from(ux, uy) * ib * (_grest[_b.upperarm] as Transform3D).basis, sh)
	var ib2 := _basis_from(Vector3.RIGHT, _lower_y0).inverse()
	var lo_g := Transform3D(_basis_from(lx, ly) * ib2 * (_grest[_b.lowerarm] as Transform3D).basis, e)
	_set_global_local(_b.upperarm, Transform3D.IDENTITY, up_g)
	_set_global_local(_b.lowerarm, up_g, lo_g)
	_set_global_local(_b.hand, lo_g, hand_g)
	if _sleeve_ok:
		_sleeve(lo_g, dt)
	_apply_fingers()


static func _basis_from(x: Vector3, y: Vector3) -> Basis:
	return Basis(x, y, x.cross(y))


func _set_global_local(idx: int, parent_g: Transform3D, g: Transform3D) -> void:
	var l := parent_g.affine_inverse() * g
	skel.set_bone_pose_position(idx, l.origin)
	skel.set_bone_pose_rotation(idx, l.basis.get_rotation_quaternion())


## The hem of the sleeve lags behind the arm's motion and hangs toward the ground.
func _sleeve(lo_g: Transform3D, dt: float) -> void:
	var idx: int = _b.sleeve
	var rest: Transform3D = _rest[idx]
	var g0 := lo_g * rest                      # the sleeve bone at rest under the moving forearm
	var tip0 := g0 * Vector3(0, 0.12, 0)
	var grav := (_to_sk.basis * gravity).normalized()
	var want := tip0 + grav * 0.03
	if _sleeve_tip == Vector3.ZERO:
		_sleeve_tip = want
	var steps := int(ceil(dt / 0.01))
	var hh := dt / maxf(1.0, float(steps))
	for _i in steps:
		_sleeve_v += (want - _sleeve_tip) * 260.0 * hh
		_sleeve_v *= maxf(0.0, 1.0 - 11.0 * hh)
		_sleeve_tip += _sleeve_v * hh
	var cur_d := (tip0 - g0.origin).normalized()
	var to := (_sleeve_tip - g0.origin).normalized()
	var ang := cur_d.angle_to(to)
	var rot := Basis.IDENTITY
	if ang > 1e-4:
		var ax := cur_d.cross(to)
		if ax.length_squared() > 1e-10:
			rot = Basis(ax.normalized(), minf(ang, 0.45))
	var g := Transform3D(rot * g0.basis, g0.origin)
	_set_global_local(idx, lo_g, g)


func _fingers(dt: float) -> void:
	var steps := int(ceil(dt / 0.008))
	var hh := dt / maxf(1.0, float(steps))
	for f in cur:
		var c: PackedFloat32Array = cur[f]
		var v: PackedFloat32Array = _vel[f]
		var t: PackedFloat32Array = target[f]
		var k: float = STIFF[f]
		var damp := 2.0 * sqrt(k) * 0.82
		for _i in steps:
			for j in c.size():
				var tj := t[j]
				if tremble > 0.0:
					tj += sin(_t * (37.0 + j * 7.0) + f.length() * 1.7) * 0.05 * tremble
				v[j] += ((tj - c[j]) * k - v[j] * damp) * hh
				c[j] += v[j] * hh


func _apply_fingers() -> void:
	for f in FINGERS:
		var c: PackedFloat32Array = cur[f]
		for k in 3:
			var idx: int = _b["%s_0%d" % [f, k + 1]]
			var ax: Array = _ax[idx]
			var q := Quaternion(ax[0], c[k])
			if k == 0 and ax[1] != Vector3.ZERO and absf(c[3]) > 1e-4:
				q = Quaternion(ax[1], c[3]) * q
			skel.set_bone_pose_rotation(idx, (_rest[idx] as Transform3D).basis.get_rotation_quaternion() * q)
	var t: PackedFloat32Array = cur.thumb
	var i1: int = _b.thumb_01
	var q1 := Quaternion(_thumb_ax[2], t[2] * side) * Quaternion(_thumb_ax[1], t[1]) * Quaternion(_thumb_ax[0], t[0])
	skel.set_bone_pose_rotation(i1, (_rest[i1] as Transform3D).basis.get_rotation_quaternion() * q1)
	for k in [1, 2]:
		var idx2: int = _b["thumb_0%d" % (k + 1)]
		skel.set_bone_pose_rotation(idx2, (_rest[idx2] as Transform3D).basis.get_rotation_quaternion() * Quaternion(_ax[idx2][0], t[k + 2]))


## World position of a point in the hand bone's design frame (e.g. the palm centre).
func hand_point(p: Vector3) -> Vector3:
	if skel == null:
		return global_position
	var hg := skel.global_transform * skel.get_bone_global_pose(_b.hand)
	var rest: Transform3D = _grest[_b.hand]
	return hg * (rest.affine_inverse() * p)


## Rest (design-space) transform of the hand bone.
func hand_rest() -> Transform3D:
	return _grest[_b.hand]


## Bones (tests): every pose finite and not huge.
func pose_ok() -> bool:
	for i in skel.get_bone_count():
		var t := skel.get_bone_global_pose(i)
		if not t.origin.is_finite() or t.origin.length() > 5.0 or not t.basis.x.is_finite():
			return false
	return true
