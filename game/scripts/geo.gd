extends RefCounted
## Mesh builder for the buildings. Writes straight into per-material arrays (no temporary
## meshes), with UVs in meters laid along each face, tangents, and a vertex color that the
## building shader reads:
##   r = ambient occlusion (1 = open), g = ground grime (1 at the ground), b = per-piece random,
##   a = how much moss and streaks the piece may get.
## Front faces are clockwise in Godot; every triangle is oriented from the normal it should have.

var surf := {}                 # material name -> {v, n, t, uv, c, i}
var ground := 0.0              # world height of the ground under the current piece
var grime_h := 1.8             # grime fades out over this height
var piece := 0.5               # random per piece (COLOR.b)
var weather := 1.0             # COLOR.a
var ao := 1.0                  # extra darkening for the current piece
var uv_off := Vector2.ZERO
var rng := RandomNumberGenerator.new()


func _init(seed_v := 7) -> void:
	rng.seed = seed_v


func _s(mat: String) -> Dictionary:
	if not surf.has(mat):
		surf[mat] = {
			v = PackedVector3Array(), n = PackedVector3Array(), t = PackedFloat32Array(),
			uv = PackedVector2Array(), c = PackedColorArray(), i = PackedInt32Array(),
		}
	return surf[mat]


func new_piece() -> void:
	piece = rng.randf()
	uv_off = Vector2(rng.randf() * 7.0, rng.randf() * 7.0)


func _col(p: Vector3, occl: float) -> Color:
	var g := 1.0 - clampf((p.y - ground) / grime_h, 0.0, 1.0)
	return Color(occl * ao, g * g, piece, weather)


## One flat polygon (convex, 3 or 4 points) with world points, a wanted normal and a tangent.
## UVs are the points projected on the tangent and on cross(tangent, normal), in meters.
func poly(mat: String, pts: Array, nrm: Vector3, tan: Vector3, occl := 1.0, uvs: Array = []) -> void:
	var s := _s(mat)
	var vd := tan.cross(nrm)
	var base: int = s.v.size()
	for k in pts.size():
		var p: Vector3 = pts[k]
		s.v.append(p)
		s.n.append(nrm)
		s.t.append_array([tan.x, tan.y, tan.z, 1.0])
		if uvs.is_empty():
			s.uv.append(Vector2(p.dot(tan), p.dot(vd)) + uv_off)
		else:
			s.uv.append(uvs[k])
		s.c.append(_col(p, occl))
	var a: Vector3 = pts[0]
	var b: Vector3 = pts[1]
	var c: Vector3 = pts[2]
	var flip := (b - a).cross(c - a).dot(nrm) > 0.0
	for k in range(1, pts.size() - 1):
		if flip:
			s.i.append_array([base, base + k + 1, base + k])
		else:
			s.i.append_array([base, base + k, base + k + 1])


static func tangent_for(n: Vector3, hint := Vector3.RIGHT) -> Vector3:
	if absf(n.y) < 0.85:
		return Vector3.UP.cross(n).normalized()
	var t := hint - n * hint.dot(n)
	if t.length() < 0.01:
		t = Vector3.FORWARD - n * Vector3.FORWARD.dot(n)
	return t.normalized()


## Box centered at xf.origin, axes from xf.basis (no scale), size in meters, edges chamfered by bev.
func box(mat: String, xf: Transform3D, size: Vector3, bev := 0.04, skip_bottom := true) -> void:
	new_piece()
	var e := size * 0.5
	var b := minf(bev, minf(e.x, minf(e.y, e.z)) * 0.45)
	var bs := xf.basis
	var o := xf.origin
	var lx := bs.x.normalized()
	var low := -(e.y - b) + 1e-5
	# local point to world; with skip_bottom the bottom edges are not chamfered (sides reach down)
	var W := func(l: Vector3) -> Vector3:
		if skip_bottom and l.y < low:
			l.y = -e.y
		return o + bs * l
	# point on face (axis a, sign s) at the corner with signs of the two other axes
	var fp := func(a: int, sa: float, s1: float, s2: float) -> Vector3:
		var l := Vector3.ZERO
		var b1 := (a + 1) % 3
		var b2 := (a + 2) % 3
		l[a] = sa * e[a]
		l[b1] = s1 * (e[b1] - b)
		l[b2] = s2 * (e[b2] - b)
		return W.call(l)
	for a in 3:
		for sa: float in [-1.0, 1.0]:
			if skip_bottom and a == 1 and sa < 0.0:
				continue
			var ln := Vector3.ZERO
			ln[a] = sa
			var n := (bs * ln).normalized()
			var pts := [fp.call(a, sa, -1.0, -1.0), fp.call(a, sa, 1.0, -1.0), fp.call(a, sa, 1.0, 1.0), fp.call(a, sa, -1.0, 1.0)]
			var occl := 0.55 if n.y < -0.5 else 1.0
			poly(mat, pts, n, tangent_for(n, lx), occl)
	if b <= 0.001:
		return
	# chamfer strips along the 12 edges
	for c in 3:
		var a1 := (c + 1) % 3
		var a2 := (c + 2) % 3
		for s1: float in [-1.0, 1.0]:
			for s2: float in [-1.0, 1.0]:
				if skip_bottom and ((a1 == 1 and s1 < 0.0) or (a2 == 1 and s2 < 0.0)):
					continue
				var pts := []
				for sc: float in [-1.0, 1.0]:
					# corner of face a1 next to a2, and of face a2 next to a1, at c = sc
					var p1 := Vector3.ZERO
					p1[a1] = s1 * e[a1]
					p1[a2] = s2 * (e[a2] - b)
					p1[c] = sc * (e[c] - b)
					var p2 := Vector3.ZERO
					p2[a1] = s1 * (e[a1] - b)
					p2[a2] = s2 * e[a2]
					p2[c] = sc * (e[c] - b)
					pts.append(W.call(p1))
					pts.append(W.call(p2))
				var ln := Vector3.ZERO
				ln[a1] = s1
				ln[a2] = s2
				var n := (bs * ln).normalized()
				poly(mat, [pts[0], pts[1], pts[3], pts[2]], n, tangent_for(n, lx), 0.9)
	# corner triangles
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			if skip_bottom and sy < 0.0:
				continue
			for sz: float in [-1.0, 1.0]:
				var px := o + bs * Vector3(sx * e.x, sy * (e.y - b), sz * (e.z - b))
				var py := o + bs * Vector3(sx * (e.x - b), sy * e.y, sz * (e.z - b))
				var pz := o + bs * Vector3(sx * (e.x - b), sy * (e.y - b), sz * e.z)
				var n := (bs * Vector3(sx, sy, sz)).normalized()
				poly(mat, [px, py, pz], n, tangent_for(n, lx), 0.85)


## Box from a bottom-center point, yaw only. Convenience for walls and beams.
func boxb(mat: String, pos: Vector3, size: Vector3, yaw := 0.0, bev := 0.04, rx := 0.0, rz := 0.0) -> void:
	var bs := Basis.from_euler(Vector3(rx, yaw, rz), EULER_ORDER_YXZ)
	box(mat, Transform3D(bs, pos + bs * Vector3(0, size.y * 0.5, 0)), size, bev)


## Surface of revolution around the local Y axis. prof = [Vector2(r, y), ...] from bottom to top.
## Each profile segment gets its own ring of vertices (hard edges between segments).
## a0/a1: arc in radians (full circle by default). u along the arc uses the ring radius at u_r.
func lathe(mat: String, xf: Transform3D, prof: Array, seg := 24, a0 := 0.0, a1 := TAU, u_r := -1.0, flip := false) -> void:
	new_piece()
	var s := _s(mat)
	var vacc := 0.0
	for k in prof.size() - 1:
		var p0: Vector2 = prof[k]
		var p1: Vector2 = prof[k + 1]
		var dl := p1 - p0
		var seglen := dl.length()
		if seglen < 1e-5:
			continue
		# outward normal of the profile segment in (r, y)
		var pn := Vector2(dl.y, -dl.x).normalized()
		if flip:
			pn = -pn
		var base: int = s.v.size()
		var ur := u_r if u_r > 0.0 else maxf(maxf(p0.x, p1.x), 0.3)
		for j in seg + 1:
			var a := lerpf(a0, a1, float(j) / seg)
			var ca := cos(a)
			var sa := sin(a)
			var nl := Vector3(ca * pn.x, pn.y, sa * pn.x)
			var n := (xf.basis * nl).normalized()
			var tl := Vector3(-sa, 0.0, ca)
			var tw := (xf.basis * tl).normalized()
			if flip:
				tw = -tw
			for q in 2:
				var pp: Vector2 = p0 if q == 0 else p1
				var w := xf * Vector3(ca * pp.x, pp.y, sa * pp.x)
				s.v.append(w)
				s.n.append(n)
				s.t.append_array([tw.x, tw.y, tw.z, -1.0])
				s.uv.append(Vector2(a * ur * (-1.0 if flip else 1.0), -(vacc + seglen * q)) + uv_off)
				s.c.append(_col(w, 1.0))
		vacc += seglen
		for j in seg:
			var i0 := base + j * 2
			var i1 := i0 + 2
			# quad (i0, i0+1, i1+1, i1), oriented by the normal
			var pa: Vector3 = s.v[i0]
			var pb: Vector3 = s.v[i0 + 1]
			var pc: Vector3 = s.v[i1 + 1]
			var nn: Vector3 = s.n[i0]
			var cr := (pb - pa).cross(pc - pa)
			if cr.length() < 1e-8:
				pc = s.v[i1]
				cr = (pb - pa).cross(pc - pa)
			if cr.dot(nn) > 0.0:
				s.i.append_array([i0, i1 + 1, i0 + 1, i0, i1, i1 + 1])
			else:
				s.i.append_array([i0, i0 + 1, i1 + 1, i0, i1 + 1, i1])


## Flat disc (cap) at local height y, facing up (or down).
func disc(mat: String, xf: Transform3D, r: float, y: float, seg := 24, up := true) -> void:
	var c := xf * Vector3(0, y, 0)
	var n := (xf.basis * (Vector3.UP if up else Vector3.DOWN)).normalized()
	for j in seg:
		var a0 := float(j) / seg * TAU
		var a1 := float(j + 1) / seg * TAU
		var p0 := xf * Vector3(cos(a0) * r, y, sin(a0) * r)
		var p1 := xf * Vector3(cos(a1) * r, y, sin(a1) * r)
		poly(mat, [c, p0, p1], n, tangent_for(n, xf.basis.x.normalized()))


## A slab whose top face is the quad (a, b, c, d) (counter order around), extruded down by th
## along -n. Used for roof planes with real thickness. tan: direction of the eave for UVs.
func slab(mat: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, th: float, tan: Vector3, edge_mat := "") -> void:
	new_piece()
	var n := (b - a).cross(d - a).normalized()
	if n.y < 0.0:
		n = -n
	var off := -n * th
	poly(mat, [a, b, c, d], n, tan.normalized())
	poly(mat, [a + off, b + off, c + off, d + off], -n, tan.normalized(), 0.5)
	var em := edge_mat if edge_mat != "" else mat
	var q := [a, b, c, d]
	for k in 4:
		var p0: Vector3 = q[k]
		var p1: Vector3 = q[(k + 1) % 4]
		var en := (p1 - p0).cross(n).normalized()
		var ctr := (a + b + c + d) * 0.25
		if en.dot((p0 + p1) * 0.5 - ctr) < 0.0:
			en = -en
		poly(em, [p0, p1, p1 + off, p0 + off], en, (p1 - p0).normalized(), 0.8)


## Triangle slab (for hip ends and gables).
func tri_slab(mat: String, a: Vector3, b: Vector3, c: Vector3, th: float, tan: Vector3) -> void:
	new_piece()
	var n := (b - a).cross(c - a).normalized()
	if n.y < 0.0:
		n = -n
	var off := -n * th
	poly(mat, [a, b, c], n, tan.normalized())
	poly(mat, [a + off, b + off, c + off], -n, tan.normalized(), 0.5)
	var q := [a, b, c]
	var ctr := (a + b + c) / 3.0
	for k in 3:
		var p0: Vector3 = q[k]
		var p1: Vector3 = q[(k + 1) % 3]
		var en := (p1 - p0).cross(n).normalized()
		if en.dot((p0 + p1) * 0.5 - ctr) < 0.0:
			en = -en
		poly(mat, [p0, p1, p1 + off, p0 + off], en, (p1 - p0).normalized(), 0.8)


## Builds one MeshInstance3D per material under parent. mats: Callable(name) -> Material.
func commit(parent: Node3D, mats: Callable, vis_range := 0.0, shadows := true) -> void:
	for mat_name in surf:
		var s: Dictionary = surf[mat_name]
		if s.i.is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = s.v
		arr[Mesh.ARRAY_NORMAL] = s.n
		arr[Mesh.ARRAY_TANGENT] = s.t
		arr[Mesh.ARRAY_TEX_UV] = s.uv
		arr[Mesh.ARRAY_COLOR] = s.c
		arr[Mesh.ARRAY_INDEX] = s.i
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mats.call(mat_name)
		mi.name = mat_name
		if vis_range > 0.0:
			mi.visibility_range_end = vis_range
			mi.visibility_range_end_margin = vis_range * 0.1
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if not shadows:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mi)
	surf.clear()
