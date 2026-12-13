class_name Structures
extends Node3D
## Castle, village, bridge, watchtower, shrine, windmill, dock, camp and farms.
## Built in code with scripts/geo.gd: chamfered stones and beams, real roof slabs with
## thickness, corbels, merlons, framed windows. Geometry is merged per material and per site;
## props are MultiMeshes per site; colliders are simple shapes.

const Geo := preload("res://scripts/geo.gd")
const FIELDS := [
	{x = 28.0, z = 4.0, w = 12.0, d = 8.0},
	{x = 66.0, z = -6.0, w = 10.0, d = 9.0},
]
## Dungeon entrances (dungeon.gd): the crypt chapel under the castle, the cave mouth in the
## eastern cliffs, the sunken gate at the lake. [x, z, radius kept clear of trees]
const DUNGEON_SITES := [[-43.0, -56.0, 10.0], [96.0, -98.0, 8.5], [88.0, -96.5, 9.5], [-66.0, 79.0, 11.0]]
const M := "res://assets/models/%s.glb"
## Old material names -> building materials (Mats.building).
const BMAT := {
	"stone": "b_wall", "stone_dark": "b_ashlar_dark", "stone_block": "b_ashlar", "rock": "b_rock",
	"plaster": "b_plaster", "timber": "b_timber", "planks": "b_planks", "thatch": "b_thatch",
	"slate_roof": "b_slate", "red_roof": "b_tiles", "cobble": "b_cobble", "hay": "b_hay",
	"iron": "b_iron", "visor_dark": "b_dark", "window": "b_glass",
	"banner": "b_cloth_red", "banner_blue": "b_cloth_blue",
}

var rng := RandomNumberGenerator.new()
var pickup_spots: Array = []     # {type, pos}
var dummy_spots: Array = []      # Vector3
var flames: Array = []           # Vector3
var hero_flames: Array = []      # flames whose light may cast shadows at night
var map_shapes: Array = []       # {kind, x, z, hx, hz, yaw, r, color}
var animated: Array = []         # Callable(t)
var spawn_points := {}
var dungeon_entrances := {}      # id -> {pos (stand here, E), out (back in the vale), yaw, name}
var flag_stands: Array = []      # CTF: the top of each castle's flag stand (0 = Greywatch, 1 = Emberhold)
var geo: Geo
var _props := {}                 # model file -> Array[Transform3D] (current site)
var _site: Node3D
var _body: StaticBody3D
var _site_range := 0.0
var time := 0.0
var _banner := "banner_blue"     # CTF: the castle being built flies its team's color (Fx.banner names)


static func blocked(x: float, z: float, margin := 0.0) -> bool:
	var c := TD.CASTLE
	if TD.rect_dist(x, z, c.x, c.z, c.hw + 6.0 + margin, c.hd + 8.0 + margin) < 1.0:
		return true
	if TD.castle_dist(TD.CASTLE2, x, z, 6.0 + margin) < 1.0:   # CTF: the second castle
		return true
	if Vector2(x - TD.VILLAGE.x, z - TD.VILLAGE.z).length() < TD.VILLAGE.r + 2.0 + margin:
		return true
	if Vector2(x - TD.RUINS.x, z - TD.RUINS.z).length() < 12.0 + margin:
		return true
	if Vector2(x, z).distance_to(TD.SHRINE) < 8.5 + margin:
		return true
	if Vector2(x, z).distance_to(TD.WINDMILL) < 7.0 + margin:
		return true
	if Vector2(x, z).distance_to(TD.CAMP) < 7.0 + margin:
		return true
	if absf(x - TD.BRIDGE_X) < 5.0 + margin and absf(z - TD.bridge_z()) < 14.0:
		return true
	for f in FIELDS:
		if TD.rect_dist(x, z, f.x, f.z, f.w / 2.0 + 2.0, f.d / 2.0 + 2.0) < 0.5:
			return true
	for ds in DUNGEON_SITES:
		if Vector2(x - ds[0], z - ds[1]).length() < float(ds[2]) + margin:
			return true
	return false


func build() -> void:
	rng.seed = 1337
	_begin("Castle"); _castle(TD.CASTLE, "banner_blue"); _end()
	_begin("Village", 220.0); _village(); _end()
	_begin("Bridge"); _bridge(); _end()
	_begin("Ruins"); _ruins(); _end()
	_begin("Shrine", 200.0); _shrine(); _end()
	_begin("Windmill"); _windmill(); _end()
	_begin("Dock", 160.0); _dock(); _end()
	_begin("Camp", 160.0); _camp(); _end()
	_begin("Farm", 200.0); _farm(); _end()
	_dungeon_entrances()
	# CTF: the second castle comes last with its own seed, so everything above is built as before
	rng.seed = 7331
	_begin("Castle2"); _castle(TD.CASTLE2, "banner"); _end()
	for f in flames:
		add_child(Fx.torch(f, 2.2, hero_flames.has(f)))
	var c := TD.CASTLE
	spawn_points = {
		"castle": Vector3(c.x, c.ground, c.z + 12.0),
		"village": Vector3(TD.VILLAGE.x - 4.0, 0, TD.VILLAGE.z + 6.0),
		"castle2": TD.castle_xf(TD.CASTLE2) * Vector3(c.x, c.ground, c.z + 12.0),
	}
	for k in spawn_points:
		var p: Vector3 = spawn_points[k]
		p.y = TD.height_at(p.x, p.z)
		spawn_points[k] = p


func _process(dt: float) -> void:
	time += dt
	for a in animated:
		a.call(time)


# ---------------------------------------------------------------- batching
func _begin(name: String, vis_range := 0.0) -> void:
	_site = Node3D.new()
	_site.name = name
	add_child(_site)
	_body = StaticBody3D.new()
	_body.name = "Colliders"
	_site.add_child(_body)
	geo = Geo.new(rng.randi())
	_props = {}
	_site_range = vis_range


func _end() -> void:
	geo.commit(_site, Mats.building, _site_range)
	for file in _props:
		var xfs: Array = _props[file]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = Mats.merged_mesh(M % file)
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = "props_" + file
		mmi.visibility_range_end = 140.0
		mmi.visibility_range_end_margin = 14.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_site.add_child(mmi)
	_props = {}


func _m(mat: String) -> String:
	return BMAT.get(mat, mat)


func _xf(x: float, y: float, z: float, ry := 0.0, rx := 0.0, rz := 0.0) -> Transform3D:
	var b := Basis.from_euler(Vector3(rx, ry, rz), EULER_ORDER_YXZ)
	return Transform3D(b, Vector3(x, y, z))


func _collide_box(xf: Transform3D, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	cs.transform = xf
	_body.add_child(cs)


func _collide_cyl(pos: Vector3, r: float, h: float) -> void:
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r
	sh.height = h
	cs.shape = sh
	cs.position = pos + Vector3(0, h / 2.0, 0)
	_body.add_child(cs)


func _bev(w: float, h: float, d: float) -> float:
	return clampf(minf(w, minf(h, d)) * 0.12, 0.012, 0.07)


## Box with its bottom at y. o: ry, rx, rz, collide, y0, y1, map (color), bev, g (ground)
func box(w: float, h: float, d: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	var ry: float = o.get("ry", 0.0)
	var rx: float = o.get("rx", 0.0)
	var rz: float = o.get("rz", 0.0)
	var xf := _xf(x, y + h / 2.0, z, ry, rx, rz)
	geo.ground = o.get("g", TD.height_at(x, z))
	geo.box(_m(mat), xf, Vector3(w, h, d), o.get("bev", _bev(w, h, d)))
	if o.get("collide", false):
		var y0: float = o.get("y0", y)
		var y1: float = o.get("y1", y + h)
		_collide_box(_xf(x, (y0 + y1) / 2.0, z, ry, rx, rz), Vector3(w, y1 - y0, d))
	if o.has("map"):
		map_shapes.append({kind = "box", x = x, z = z, hx = w / 2.0, hz = d / 2.0, yaw = ry, color = o.map})


func cyl(rt: float, rb: float, h: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	var xf := _xf(x, y + h / 2.0, z, o.get("ry", 0.0), o.get("rx", 0.0), o.get("rz", 0.0))
	var seg: int = o.get("seg", 16)
	geo.ground = o.get("g", TD.height_at(x, z))
	geo.lathe(_m(mat), xf, [Vector2(rb, -h / 2.0), Vector2(rt, h / 2.0)], seg)
	if rt > 0.0:
		geo.disc(_m(mat), xf, rt, h / 2.0, seg, true)
	if o.get("cap_bottom", false):
		geo.disc(_m(mat), xf, rb, -h / 2.0, seg, false)
	if o.get("collide", false):
		var y0: float = o.get("y0", y)
		var y1: float = o.get("y1", y + h)
		_collide_cyl(Vector3(x, y0, z), maxf(rt, rb), y1 - y0)
	if o.has("map"):
		map_shapes.append({kind = "cyl", x = x, z = z, r = maxf(rt, rb), color = o.map})


func cone(r: float, h: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	geo.ground = -100.0
	geo.lathe(_m(mat), _xf(x, y, z, o.get("ry", 0.0)), [Vector2(r, 0.0), Vector2(0.0, h)], o.get("seg", 16))


## Local frame: origin, yaw. Local x runs along, local z points out.
func frame(x: float, y: float, z: float, yaw: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw), Vector3(x, y, z))


## Box in a frame: lp = local bottom center, rot = local euler (x, y, z) around the box center.
func fbox(fr: Transform3D, lp: Vector3, size: Vector3, mat: String, o := {}) -> void:
	var rot: Vector3 = o.get("rot", Vector3.ZERO)
	var rb := Basis.from_euler(rot, EULER_ORDER_YXZ)
	var xf := fr * Transform3D(rb, lp + Vector3(0, size.y * 0.5, 0))
	geo.ground = o.get("g", TD.height_at(xf.origin.x, xf.origin.z))
	geo.box(_m(mat), xf, size, o.get("bev", _bev(size.x, size.y, size.z)))
	if o.get("collide", false):
		_collide_box(xf, size)


## A sloped face from a bottom edge to a top edge (both along local x), extruded inward by th.
func fslope(fr: Transform3D, x0: float, x1: float, yb: float, zb: float, yt: float, zt: float, th: float, mat: String) -> void:
	geo.ground = fr.origin.y + yb
	var a := fr * Vector3(x0, yb, zb)
	var b := fr * Vector3(x1, yb, zb)
	var c := fr * Vector3(x1, yt, zt)
	var d := fr * Vector3(x0, yt, zt)
	geo.slab(_m(mat), a, b, c, d, th, fr.basis.x)


## Arrow slit on a face at local (lx, ly = center, lz = face plane), framed by dressed stones.
## Nothing can be cut into the walls, so the frame stands proud of the face and the dark slot
## sits between its stones.
func slit(fr: Transform3D, lx: float, ly: float, lz: float, h := 1.1) -> void:
	fbox(fr, Vector3(lx, ly - h / 2.0, lz + 0.02), Vector3(0.14, h, 0.05), "b_dark", {bev = 0.0})
	for s: float in [-1.0, 1.0]:
		fbox(fr, Vector3(lx + s * 0.18, ly - h / 2.0 - 0.08, lz + 0.06), Vector3(0.22, h + 0.16, 0.14), "b_ashlar")
	fbox(fr, Vector3(lx, ly + h / 2.0 + 0.02, lz + 0.07), Vector3(0.62, 0.2, 0.16), "b_ashlar")
	fbox(fr, Vector3(lx, ly - h / 2.0 - 0.2, lz + 0.08), Vector3(0.58, 0.16, 0.18), "b_ashlar")


## Framed window on a face (lz = face plane). style: "stone" (keep) or "timber" (houses).
func window(fr: Transform3D, lx: float, ly: float, lz: float, w: float, h: float, style := "stone", shutters := false) -> void:
	var fm := "b_ashlar" if style == "stone" else "b_timber"
	var fw := 0.22 if style == "stone" else 0.14
	var dp := 0.26 if style == "stone" else 0.16
	# the pane sits on the face, the frame stands out around it and shades it
	fbox(fr, Vector3(lx, ly, lz + 0.015), Vector3(w, h, 0.03), "b_glass", {bev = 0.0})
	for s: float in [-1.0, 1.0]:
		fbox(fr, Vector3(lx + s * (w / 2.0 + fw / 2.0 - 0.02), ly - 0.02, lz + dp / 2.0), Vector3(fw, h + 0.04, dp), fm)
	fbox(fr, Vector3(lx, ly + h - 0.02, lz + dp / 2.0), Vector3(w + fw * 2.0, fw, dp + 0.02), fm)
	fbox(fr, Vector3(lx, ly - fw * 0.8, lz + dp / 2.0 + 0.04), Vector3(w + fw * 2.0 + 0.12, fw * 0.8, dp + 0.08), fm)
	if style == "stone":
		# hood mould over the window
		fbox(fr, Vector3(lx, ly + h + fw - 0.02, lz + dp / 2.0 + 0.03), Vector3(w + fw * 2.0 + 0.24, 0.12, dp + 0.06), "b_ashlar")
		if w > 0.8:
			fbox(fr, Vector3(lx, ly, lz + 0.06), Vector3(0.1, h, 0.1), "b_ashlar")
	else:
		# muntins
		fbox(fr, Vector3(lx, ly, lz + 0.04), Vector3(0.05, h, 0.04), "b_timber", {bev = 0.0})
		fbox(fr, Vector3(lx, ly + h * 0.5 - 0.025, lz + 0.04), Vector3(w, 0.05, 0.04), "b_timber", {bev = 0.0})
	if shutters:
		for s: float in [-1.0, 1.0]:
			var open := 1.95 + rng.randf_range(-0.25, 0.2)
			var hx := lx + s * (w / 2.0 + fw)
			var sw := w / 2.0 + 0.04
			var ang := s * open
			var c := Vector3(hx, ly, lz + dp + 0.03) + Basis(Vector3.UP, ang) * Vector3(s * sw / 2.0, 0, 0)
			fbox(fr, c, Vector3(sw, h + 0.06, 0.05), "b_planks", {rot = Vector3(0, ang, 0), bev = 0.012})


## Plank door with iron bands in a frame, standing on the face at lz.
func door(fr: Transform3D, lx: float, ly: float, lz: float, w: float, h: float, frame_mat := "b_timber") -> void:
	fbox(fr, Vector3(lx, ly, lz + 0.03), Vector3(w, h, 0.06), "b_planks", {bev = 0.01})
	for k in 2:
		fbox(fr, Vector3(lx, ly + h * (0.22 + k * 0.5), lz + 0.075), Vector3(w * 0.92, 0.07, 0.03), "b_iron", {bev = 0.0})
	fbox(fr, Vector3(lx + w * 0.32, ly + h * 0.48, lz + 0.1), Vector3(0.06, 0.06, 0.08), "b_iron", {bev = 0.0})
	for s: float in [-1.0, 1.0]:
		fbox(fr, Vector3(lx + s * (w / 2.0 + 0.08), ly, lz + 0.1), Vector3(0.18, h + 0.1, 0.2), frame_mat)
	fbox(fr, Vector3(lx, ly + h, lz + 0.11), Vector3(w + 0.5, 0.22, 0.22), frame_mat)
	fbox(fr, Vector3(lx, ly - 0.12, lz + 0.25), Vector3(w + 0.4, 0.14, 0.5), "b_ashlar_dark")


## Gable roof in a frame. Ridge along local x at height y_eave + rise; eaves at z = +-span/2.
## over_g: overhang past the gable ends. Returns the ridge height.
func gable_roof(fr: Transform3D, length: float, span: float, y_eave: float, rise: float, over_s: float, over_g: float,
		th: float, mat: String, gable_mat := "", ridge_mat := "b_timber") -> float:
	var half := span / 2.0
	var slope := rise / half
	var L := length / 2.0 + over_g
	var ze := half + over_s
	var ye := y_eave - over_s * slope
	var yr := y_eave + rise
	geo.ground = -100.0
	for s: float in [-1.0, 1.0]:
		var a := fr * Vector3(-L, ye + th, s * ze)
		var b := fr * Vector3(L, ye + th, s * ze)
		var c := fr * Vector3(L, yr + th, 0.0)
		var d := fr * Vector3(-L, yr + th, 0.0)
		geo.slab(_m(mat), a, b, c, d, th, fr.basis.x, "b_timber" if mat != "b_thatch" else "")
	# ridge cap
	fbox(fr, Vector3(0, yr + th - 0.12, 0), Vector3(L * 2.0 + 0.1, 0.2, 0.2), ridge_mat, {rot = Vector3(PI / 4.0, 0, 0)})
	if gable_mat != "":
		for s: float in [-1.0, 1.0]:
			var gx := s * length / 2.0
			var p0 := fr * Vector3(gx, y_eave, -half)
			var p1 := fr * Vector3(gx, y_eave, half)
			var p2 := fr * Vector3(gx, yr, 0.0)
			var n := (fr.basis.x * s).normalized()
			geo.ground = -100.0
			geo.new_piece()
			geo.poly(_m(gable_mat), [p0, p1, p2], n, Geo.tangent_for(n))
			# barge boards along the roof edge
			var ang := atan(slope)
			var sl := sqrt(ze * ze + (yr - ye) * (yr - ye))
			for zs: float in [-1.0, 1.0]:
				var mid := Vector3(s * (L - 0.04), (ye + yr) / 2.0 + th * 0.3, zs * ze / 2.0)
				fbox(fr, mid - Vector3(0, 0.14, 0), Vector3(0.07, 0.28, sl), "b_timber", {rot = Vector3(zs * ang, 0, 0), bev = 0.015})
	return yr + th


## Hipped roof over a W x D rectangle (local x, z), eave at y_eave, rising by rise.
func hip_roof(fr: Transform3D, W: float, D: float, y_eave: float, rise: float, th: float, mat: String) -> void:
	var hx := W / 2.0
	var hz := D / 2.0
	var r := minf(hx, hz)
	var rx := hx - r
	var rz := hz - r
	var top := y_eave + rise
	var c := [fr * Vector3(-hx, y_eave + th, -hz), fr * Vector3(hx, y_eave + th, -hz), fr * Vector3(hx, y_eave + th, hz), fr * Vector3(-hx, y_eave + th, hz)]
	var r0 := fr * Vector3(-rx, top + th, -rz)
	var r1 := fr * Vector3(rx, top + th, rz)
	geo.ground = -100.0
	if hx >= hz:
		geo.slab(_m(mat), c[0], c[1], fr * Vector3(rx, top + th, 0), fr * Vector3(-rx, top + th, 0), th, fr.basis.x)
		geo.slab(_m(mat), c[3], c[2], fr * Vector3(rx, top + th, 0), fr * Vector3(-rx, top + th, 0), th, fr.basis.x)
		geo.tri_slab(_m(mat), c[0], c[3], fr * Vector3(-rx, top + th, 0), th, fr.basis.z)
		geo.tri_slab(_m(mat), c[1], c[2], fr * Vector3(rx, top + th, 0), th, fr.basis.z)
		fbox(fr, Vector3(0, top + th - 0.12, 0), Vector3(rx * 2.0 + 0.3, 0.2, 0.2), "b_ashlar_dark", {rot = Vector3(PI / 4.0, 0, 0)})
	else:
		geo.slab(_m(mat), c[0], c[3], fr * Vector3(0, top + th, rz), fr * Vector3(0, top + th, -rz), th, fr.basis.z)
		geo.slab(_m(mat), c[1], c[2], fr * Vector3(0, top + th, rz), fr * Vector3(0, top + th, -rz), th, fr.basis.z)
		geo.tri_slab(_m(mat), c[0], c[1], fr * Vector3(0, top + th, -rz), th, fr.basis.x)
		geo.tri_slab(_m(mat), c[3], c[2], fr * Vector3(0, top + th, rz), th, fr.basis.x)
	r0 = r0
	r1 = r1


## Conical roof with a thick eave, a slight bell-cast flare and a finial.
func cone_roof(x: float, y: float, z: float, r: float, h: float, mat: String, seg := 28) -> float:
	var xf := Transform3D(Basis(), Vector3(x, y, z))
	geo.ground = -100.0
	var prof := [Vector2(r * 0.72, -0.05), Vector2(r, -0.12), Vector2(r, 0.1), Vector2(r * 0.86, h * 0.14), Vector2(r * 0.45, h * 0.55), Vector2(0.0, h)]
	geo.lathe(_m(mat), xf, prof.slice(1), seg, 0.0, TAU, r)
	# underside of the eave
	geo.lathe("b_timber", xf, [Vector2(r * 0.6, 0.05), Vector2(r, -0.12)], seg, 0.0, TAU, -1.0)
	# finial
	cyl(0.05, 0.07, 1.6, x, y + h - 0.2, z, "iron", {seg = 6, g = -100.0})
	geo.lathe("b_iron", Transform3D(Basis(), Vector3(x, y + h + 0.6, z)), [Vector2(0.0, -0.14), Vector2(0.12, -0.07), Vector2(0.14, 0.0), Vector2(0.12, 0.07), Vector2(0.0, 0.14)], 8)
	return y + h


# ---------------------------------------------------------------- props
## Batched prop (one MultiMesh per model and site).
func prop(file: String, pos: Vector3, ry := 0.0, s := 1.0, collide_r := 0.0, collide_h := 1.0) -> void:
	if not _props.has(file):
		_props[file] = []
	_props[file].append(Transform3D(Basis(Vector3.UP, ry).scaled(Vector3.ONE * s), pos))
	if collide_r > 0.0:
		_collide_cyl(pos, collide_r, collide_h)


## Single prop node (for models with several materials from the library, or moving parts).
func prop_node(file: String, pos: Vector3, ry := 0.0, s := 1.0) -> Node3D:
	var n := Mats.model(M % file)
	n.position = pos
	n.rotation.y = ry
	n.scale = Vector3.ONE * s
	_site.add_child(n)
	return n


func local(cx: float, cz: float, yaw: float, lx: float, lz: float) -> Vector2:
	var c := cos(yaw)
	var s := sin(yaw)
	return Vector2(cx + c * lx + s * lz, cz - s * lx + c * lz)


func R(a: float, b: float) -> float:
	return rng.randf_range(a, b)


## Crates, barrels, sacks and hay in a loose group around (x0, z0).
func _clutter(x0: float, z0: float, n: int, spread := 3.0) -> void:
	for i in n:
		var x := x0 + R(-spread, spread)
		var z := z0 + R(-spread * 0.8, spread * 0.8)
		var g := TD.height_at(x, z)
		var kind := rng.randf()
		if kind < 0.3:
			var f := "wooden_crate_01" if rng.randf() < 0.5 else "wooden_crate_02"
			var s := R(1.0, 1.25)
			prop(f, Vector3(x, g, z), R(0.0, TAU), s, 0.45 * s, 0.8 * s)
			if rng.randf() < 0.5:
				prop("wooden_crate_02" if f == "wooden_crate_01" else "wooden_crate_01", Vector3(x + R(-0.1, 0.1), g + 0.62 * s, z + R(-0.1, 0.1)), R(0.0, TAU), s * 0.9)
		elif kind < 0.62:
			var f := "wine_barrel_01"
			var s := R(0.95, 1.12)
			prop(f, Vector3(x, g, z), R(0.0, TAU), s, 0.38, 1.0)
		elif kind < 0.75:
			prop("wooden_bucket_01" if rng.randf() < 0.5 else "wicker_basket_01", Vector3(x, g, z), R(0.0, TAU), R(1.0, 1.3))
		else:
			_hay_bale(x, g, z, R(0.0, PI))


func _hay_bale(x: float, g: float, z: float, yaw: float) -> void:
	box(1.4, 0.75, 0.85, x, g - 0.02, z, "hay", {ry = yaw, collide = true, bev = 0.12})
	for s: float in [-0.35, 0.35]:
		var p := local(x, z, yaw, s, 0.0)
		box(0.04, 0.77, 0.87, p.x, g - 0.02, p.y, "b_beam", {ry = yaw, bev = 0.0})


func _woodpile(x: float, g: float, z: float, yaw: float, n := 9) -> void:
	var fr := frame(x, g, z, yaw)
	var row := 0
	var k := 0
	var per := 4
	while k < n:
		for i in per:
			if k >= n:
				break
			var lx := (i - (per - 1) * 0.5) * 0.34 + row * 0.0
			var c := fr * Vector3(lx, 0.16 + row * 0.29, 0)
			geo.ground = g
			var r := R(0.13, 0.17)
			var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, PI / 2.0), c)
			geo.lathe("b_timber", xf, [Vector2(r, -0.6), Vector2(r, 0.6)], 8)
			geo.disc("b_planks", xf, r, 0.6, 8, true)
			geo.disc("b_planks", xf, r, -0.6, 8, false)
			k += 1
		row += 1
		per -= 1
		if per <= 0:
			break
	_collide_box(Transform3D(Basis(Vector3.UP, yaw), Vector3(x, g + 0.5, z)), Vector3(1.4, 1.0, 1.2))


## Cart with spoked wheels, side boards and shafts. Optional load of hay or barrels.
func _cart(x: float, z: float, yaw: float, load := "hay") -> void:
	var g := TD.height_at(x, z)
	var fr := frame(x, g, z, yaw)
	fbox(fr, Vector3(0, 0.72, 0), Vector3(2.6, 0.1, 1.4), "planks", {collide = true})
	for s: float in [-1.0, 1.0]:
		fbox(fr, Vector3(0, 0.8, s * 0.68), Vector3(2.6, 0.38, 0.06), "planks")
		fbox(fr, Vector3(s * 1.28, 0.8, 0), Vector3(0.06, 0.38, 1.36), "planks")
		fbox(fr, Vector3(1.3 + 0.9, 0.5, s * 0.45), Vector3(2.2, 0.08, 0.08), "timber", {rot = Vector3(0, 0, -0.18)})
	fbox(fr, Vector3(0, 0.55, 0), Vector3(0.1, 0.1, 1.9), "timber")
	for s: float in [-1.0, 1.0]:
		var wc := fr * Vector3(0, 0.6, s * 0.92)
		var wb := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, PI / 2.0)
		geo.ground = g
		geo.lathe("b_timber", Transform3D(wb, wc), [Vector2(0.52, -0.05), Vector2(0.6, -0.05), Vector2(0.6, 0.05), Vector2(0.52, 0.05)], 20)
		geo.lathe("b_timber", Transform3D(wb, wc), [Vector2(0.52, 0.05), Vector2(0.52, -0.05)], 20, 0.0, TAU, -1.0)
		geo.lathe("b_timber", Transform3D(wb, wc), [Vector2(0.0, -0.09), Vector2(0.11, -0.09), Vector2(0.11, 0.09), Vector2(0.0, 0.09)], 10)
		for k in 8:
			var a := float(k) / 8.0 * TAU
			var sp := Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.FORWARD, a), wc)
			geo.box("b_timber", sp * Transform3D(Basis(), Vector3(0, 0.31, 0)), Vector3(0.05, 0.44, 0.04), 0.0)
	if load == "hay":
		fbox(fr, Vector3(0, 0.78, 0), Vector3(2.3, 0.7, 1.2), "hay", {bev = 0.2})
	elif load == "barrels":
		for k in 3:
			prop("wine_barrel_01", fr * Vector3(-0.8 + k * 0.8, 0.77, 0), R(0.0, TAU), 0.85)


## Weapon rack: A-frame with spears and swords leaning on it.
func _weapon_rack(fr: Transform3D, lx: float, lz: float) -> void:
	for s: float in [-1.0, 1.0]:
		fbox(fr, Vector3(lx + s * 0.9, 0, lz), Vector3(0.1, 1.5, 0.1), "timber")
		fbox(fr, Vector3(lx + s * 0.9, 0, lz - 0.25), Vector3(0.08, 1.4, 0.08), "timber", {rot = Vector3(-0.35, 0, 0)})
	fbox(fr, Vector3(lx, 1.3, lz), Vector3(2.0, 0.1, 0.12), "timber")
	fbox(fr, Vector3(lx, 0.25, lz - 0.2), Vector3(2.0, 0.08, 0.3), "timber")
	for k in 5:
		var px := lx - 0.7 + k * 0.35
		var p := fr * Vector3(px, 0.0, lz + 0.18)
		var n := prop_node("spear" if k % 2 == 0 else "sword", p, fr.basis.get_euler().y, 1.0)
		n.rotation = Vector3(-0.22, fr.basis.get_euler().y, 0)


# ---------------------------------------------------------------- castle
## A castle (TD.CASTLE or TD.CASTLE2): built in CASTLE's own place, then its site node is moved and
## turned there (TD.castle_xf), with what the builder records (flames, map shapes, pickups). team:
## the Fx.banner name every banner of it flies. Only the first castle has training dummies.
func _castle(c: Dictionary, team: String) -> void:
	var xf := TD.castle_xf(c)
	_site.transform = xf
	_banner = team
	var n_fl := flames.size()
	var n_hf := hero_flames.size()
	var n_ms := map_shapes.size()
	var n_pk := pickup_spots.size()
	var n_dm := dummy_spots.size()
	_castle_layout()
	_flag_stand(TD.CASTLE.x, TD.CASTLE.z + 7.0, TD.CASTLE.ground)
	var top: Vector3 = flag_stands.pop_back()
	flag_stands.append(xf * top)
	var turn := float(c.get("yaw", 0.0))
	for i in range(n_fl, flames.size()):
		flames[i] = xf * (flames[i] as Vector3)
	for i in range(n_hf, hero_flames.size()):
		hero_flames[i] = xf * (hero_flames[i] as Vector3)
	for i in range(n_ms, map_shapes.size()):
		var s: Dictionary = map_shapes[i]
		var p := xf * Vector3(s.x, 0.0, s.z)
		s.x = p.x
		s.z = p.z
		if s.has("yaw"):
			s.yaw = float(s.yaw) + turn
	for i in range(n_pk, pickup_spots.size()):
		pickup_spots[i].pos = xf * (pickup_spots[i].pos as Vector3)
	if c != TD.CASTLE:
		dummy_spots.resize(n_dm)
	_banner = "banner_blue"


## CTF: the stone stand of the castle's flag in the yard before the keep (an empty plinth in the other
## modes; ctf_flag.gd puts the flag, its ring and its light on it). Records its top in flag_stands.
func _flag_stand(x: float, z: float, G: float) -> void:
	var b := Transform3D(Basis(), Vector3(x, G, z))
	geo.ground = G
	geo.new_piece()
	geo.lathe("b_ashlar_dark", b, [Vector2(1.3, -0.1), Vector2(1.3, 0.2), Vector2(1.18, 0.24)], 8, PI / 8.0, PI / 8.0 + TAU)
	geo.disc("b_ashlar_dark", Transform3D(Basis(Vector3.UP, -PI / 8.0), b.origin), 1.18, 0.24, 8)
	geo.lathe("b_ashlar", b, [Vector2(0.98, 0.24), Vector2(0.98, 0.44), Vector2(0.9, 0.47)], 8, PI / 8.0, PI / 8.0 + TAU)
	geo.disc("b_ashlar", Transform3D(Basis(Vector3.UP, -PI / 8.0), b.origin), 0.9, 0.47, 8)
	geo.lathe("b_wall", b, [Vector2(0.5, 0.47), Vector2(0.44, 0.62), Vector2(0.36, 0.68), Vector2(0.33, 1.12)], 8, PI / 8.0, PI / 8.0 + TAU)
	geo.lathe("b_ashlar", b, [Vector2(0.33, 1.12), Vector2(0.46, 1.16), Vector2(0.5, 1.26), Vector2(0.5, 1.34)], 8, PI / 8.0, PI / 8.0 + TAU)
	geo.disc("b_ashlar", Transform3D(Basis(Vector3.UP, -PI / 8.0), b.origin), 0.5, 1.34, 8)
	geo.lathe("b_iron", b, [Vector2(0.09, 1.34), Vector2(0.09, 1.52), Vector2(0.06, 1.54)], 8)
	_collide_cyl(Vector3(x, G - 0.1, z), 0.55, 1.45)
	map_shapes.append({kind = "cyl", x = x, z = z, r = 1.3, color = Color("6d685f")})
	flag_stands.append(Vector3(x, G + 1.34, z))


func _castle_layout() -> void:
	var cx: float = TD.CASTLE.x
	var cz: float = TD.CASTLE.z
	var hw: float = TD.CASTLE.hw
	var hd: float = TD.CASTLE.hd
	var G: float = TD.CASTLE.ground
	var wall_h := 7.5
	var th := 2.6

	# curtain walls: battered plinth, buttresses, arrow slits, corbelled parapet with merlons
	var wall := func(x1: float, z1: float, x2: float, z2: float, cut0: float, cut1: float) -> void:
		var dx := x2 - x1
		var dz := z2 - z1
		var len := sqrt(dx * dx + dz * dz)
		var yaw := atan2(-dz, dx)
		var mx := (x1 + x2) / 2.0
		var mz := (z1 + z2) / 2.0
		var lzx := sin(yaw)
		var lzz := cos(yaw)
		if (mx - cx) * lzx + (mz - cz) * lzz < 0.0:
			yaw += PI
		var fr := frame(mx, G, mz, yaw)
		var o := th / 2.0
		box(len, wall_h + 3.0, th, mx, G - 3.0, mz, "b_wall", {ry = yaw, collide = true, map = Color("9a958c"), bev = 0.0})
		# usable length between the towers
		var a0 := -len / 2.0 + cut0
		var a1 := len / 2.0 - cut1
		var ul := a1 - a0
		var uc := (a0 + a1) / 2.0
		# plinth: sloped skirt outside, plain base inside
		fslope(fr, a0, a1, -0.6, o + 0.85, 1.9, o + 0.02, 0.9, "b_ashlar_dark")
		fbox(fr, Vector3(uc, 1.75, o + 0.03), Vector3(ul, 0.28, 0.3), "b_ashlar")
		fbox(fr, Vector3(uc, -0.6, -o - 0.2), Vector3(ul, 1.1, 0.5), "b_ashlar_dark")
		# corbels and the parapet that overhangs the outer face
		var nc := maxi(2, floori(ul / 1.25))
		for i in nc:
			var t := a0 + (i + 0.5) * (ul / nc)
			fbox(fr, Vector3(t, wall_h - 1.45, o + 0.12), Vector3(0.5, 0.32, 0.26), "b_ashlar")
			fbox(fr, Vector3(t, wall_h - 1.13, o + 0.2), Vector3(0.5, 0.33, 0.42), "b_ashlar")
		fbox(fr, Vector3(uc, wall_h - 0.8, o + 0.12), Vector3(ul, 1.8, 0.66), "b_wall", {collide = true})
		fbox(fr, Vector3(uc, wall_h - 0.86, o + 0.43), Vector3(ul, 0.16, 0.12), "b_ashlar")
		fbox(fr, Vector3(uc, wall_h + 0.95, o + 0.12), Vector3(ul, 0.14, 0.74), "b_ashlar")
		# merlons with caps, some worn down, every other one with an arrow slit
		var nm := maxi(2, floori(ul / 2.05))
		for i in nm:
			var t := a0 + (i + 0.5) * (ul / nm)
			var mh := 1.15 if rng.randf() > 0.12 else R(0.75, 1.0)
			var tilt := Vector3(0, R(-0.02, 0.02), R(-0.015, 0.015))
			fbox(fr, Vector3(t, wall_h + 1.05, o + 0.12), Vector3(1.12, mh, 0.62), "b_wall", {rot = tilt, collide = true, bev = 0.05})
			fbox(fr, Vector3(t, wall_h + 1.05 + mh, o + 0.12), Vector3(1.24, 0.13, 0.74), "b_ashlar", {rot = tilt})
			if i % 2 == 1 and mh > 1.0:
				fbox(fr, Vector3(t, wall_h + 1.3, o + 0.43), Vector3(0.1, 0.62, 0.05), "b_dark", {bev = 0.0})
		# wall-walk paving and a low curb on the yard side
		fbox(fr, Vector3(uc, wall_h - 0.02, -0.15), Vector3(ul, 0.08, th - 0.5), "b_ashlar_dark", {bev = 0.02})
		fbox(fr, Vector3(uc, wall_h, -o + 0.15), Vector3(ul, 0.3, 0.3), "b_ashlar")
		# buttresses outside
		var nb := floori(ul / 9.0)
		for i in nb:
			var t := a0 + (i + 0.5) * (ul / nb) + R(-0.4, 0.4)
			fbox(fr, Vector3(t, -0.6, o + 0.6), Vector3(1.6, 3.6, 1.2), "b_wall", {collide = true})
			fslope(fr, t - 0.8, t + 0.8, 3.0, o + 1.2, 3.8, o + 0.4, 0.6, "b_ashlar")
			fbox(fr, Vector3(t, 2.9, o + 0.35), Vector3(1.2, 2.4, 0.7), "b_wall")
			fslope(fr, t - 0.6, t + 0.6, 5.3, o + 0.7, 5.8, o + 0.02, 0.5, "b_ashlar")
		# arrow slits between the buttresses, on the outer face and toward the yard
		var ns := maxi(1, floori(ul / 6.0))
		for i in ns:
			var t := a0 + (i + 0.5) * (ul / ns) + (ul / ns) * 0.25
			slit(fr, t, 4.2, o + 0.02)
			if i % 2 == 0:
				var back := frame(mx, G, mz, yaw + PI)
				slit(back, -t, 3.6, o + 0.02, 0.8)
		# a few banners hanging over the parapet
		if len > 30.0:
			for s: float in [-0.25, 0.25]:
				var bp := fr * Vector3(uc + ul * s, wall_h + 0.5, o + 0.52)
				var b := Fx.banner(bp, 1.3, 4.2, _banner, true)
				b.rotation.y = yaw
				_site.add_child(b)

	var tr_c := 4.2
	var tr_m := 3.2
	wall.call(cx - hw, cz - hd, cx + hw, cz - hd, tr_c, tr_c)
	wall.call(cx + hw, cz - hd, cx + hw, cz + hd, tr_c, tr_c)
	wall.call(cx - hw, cz + hd, cx - hw, cz - hd, tr_c, tr_c)
	wall.call(cx - hw, cz + hd, cx - 5.5, cz + hd, tr_c, 2.6)
	wall.call(cx + 5.5, cz + hd, cx + hw, cz + hd, 2.6, tr_c)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_tower(cx + sx * hw, cz + sz * hd, tr_c, 14.0, "hoard", "slate_roof" if sz < 0.0 else "red_roof")
	_tower(cx - hw, cz, tr_m, 11.5, "open", "")
	_tower(cx + hw, cz, tr_m, 11.5, "open", "")
	_tower(cx, cz - hd, 3.4, 12.0, "roof", "slate_roof")
	_gatehouse(cx, cz + hd, G, wall_h, th)
	# courtyard paving
	box(hw * 2.0 - 3.0, 0.2, hd * 2.0 - 3.0, cx, G - 0.15, cz, "cobble", {bev = 0.0})
	_stairs(cx, cz, hw, hd, G, th)
	_keep(cx, cz - 7.0, G)
	_armory(cx + hw - th / 2.0 - 3.2, cz + 6.0, G)
	_training(cx, cz, G)
	_scaffold(cx - hw + th / 2.0, cz - 12.0, G)
	_well(cx + 9.0, G, cz + 14.0, "red_roof")
	_clutter(cx + 15.0, cz + 15.0, 7)
	_clutter(cx - 17.0, cz - 12.0, 5)
	_clutter(cx + 17.0, cz - 13.0, 5)
	_woodpile(cx + 19.5, G, cz - 6.0, PI / 2.0, 9)
	_cart(cx + 12.0, cz + 8.0, 0.4, "barrels")
	# braziers by the keep stairs and a camp fire for the guards
	prop("stone_fire_pit", Vector3(cx - 8.0, G, cz + 13.0), 0.3, 1.0, 0.8, 0.5)
	flames.append(Vector3(cx - 8.0, G + 0.35, cz + 13.0))
	for k in 3:
		var a := 0.6 + k * 2.0
		prop("wooden_stool_01", Vector3(cx - 8.0 + cos(a) * 1.9, G, cz + 13.0 + sin(a) * 1.9), a, 1.0)


## Round tower. kind: "hoard" (timber gallery + tall cone), "roof" (cone on a corbelled parapet),
## "open" (crenellated platform).
func _tower(x: float, z: float, r: float, h: float, kind: String, roof_mat: String) -> void:
	var G: float = TD.CASTLE.ground
	var base := Transform3D(Basis(), Vector3(x, G, z))
	geo.ground = G
	var seg := 32
	geo.lathe("b_ashlar_dark", base, [Vector2(r + 0.95, -3.0), Vector2(r + 0.95, 0.0), Vector2(r + 0.08, 2.6)], seg)
	geo.lathe("b_ashlar", base, [Vector2(r + 0.08, 2.6), Vector2(r + 0.24, 2.62), Vector2(r + 0.24, 2.9), Vector2(r, 3.0)], seg)
	geo.lathe("b_wall", base, [Vector2(r, 2.95), Vector2(r, h - 1.55)], seg, 0.0, TAU, r)
	geo.lathe("b_ashlar", base, [Vector2(r - 0.01, h * 0.55), Vector2(r + 0.14, h * 0.55 + 0.04), Vector2(r + 0.14, h * 0.55 + 0.26), Vector2(r - 0.01, h * 0.55 + 0.32)], seg)
	_collide_cyl(Vector3(x, G - 3.0, z), r, h + 3.0)
	map_shapes.append({kind = "cyl", x = x, z = z, r = r, color = Color("8f8a82")})
	# arrow slits on two levels, offset per level
	var ph := rng.randf() * TAU
	for lvl in 2:
		for k in 4:
			var a := ph + k * TAU / 4.0 + lvl * TAU / 8.0
			var fr := frame(x + cos(a) * r, G, z + sin(a) * r, atan2(cos(a), sin(a)))
			slit(fr, 0.0, h * (0.32 + lvl * 0.34), 0.03, 1.0)
	# corbel ring
	var nc := int(round(TAU * r / 1.05))
	for k in nc:
		var a := float(k) / nc * TAU
		var fr := frame(x + cos(a) * r, G, z + sin(a) * r, atan2(cos(a), sin(a)))
		fbox(fr, Vector3(0, h - 1.55, 0.1), Vector3(0.42, 0.3, 0.3), "b_ashlar")
		fbox(fr, Vector3(0, h - 1.25, 0.2), Vector3(0.42, 0.32, 0.46), "b_ashlar")
	geo.ground = G
	# parapet ring overhanging on the corbels, platform on top
	var ro := r + 0.48
	geo.lathe("b_wall", base, [Vector2(r - 0.1, h - 0.93), Vector2(ro, h - 0.93), Vector2(ro, h + 0.55)], seg, 0.0, TAU, ro)
	geo.lathe("b_ashlar", base, [Vector2(ro - 0.02, h - 0.95), Vector2(ro + 0.06, h - 0.93), Vector2(ro + 0.06, h - 0.78), Vector2(ro - 0.02, h - 0.76)], seg)
	geo.lathe("b_wall", base, [Vector2(r - 0.15, h + 0.55), Vector2(r - 0.15, h)], seg, 0.0, TAU, r)
	geo.disc("b_ashlar_dark", base, r - 0.1, h + 0.02, seg)
	if kind == "hoard":
		# timber hoarding: beams out of the wall, plank gallery with posts, then the cone
		var hr := ro + 0.55
		var y0 := h + 0.55
		var nb := int(round(TAU * hr / 1.3))
		for k in nb:
			var a := float(k) / nb * TAU
			var fr := frame(x + cos(a) * r, G, z + sin(a) * r, atan2(cos(a), sin(a)))
			fbox(fr, Vector3(0, y0 - 0.25, 0.6), Vector3(0.22, 0.22, 1.5), "b_timber")
			fbox(fr, Vector3(0, y0 - 1.25, 0.55), Vector3(0.14, 0.14, 1.35), "b_timber", {rot = Vector3(-0.72, 0, 0)})
			fbox(fr, Vector3(0, y0 - 0.05, ro + 0.55 - r), Vector3(0.18, 2.0, 0.18), "b_timber")
			if k % 2 == 0:
				var wa := a + PI / nb
				var wf := frame(x + cos(wa) * (hr + 0.02), G, z + sin(wa) * (hr + 0.02), atan2(cos(wa), sin(wa)))
				fbox(wf, Vector3(0, y0 + 0.75, -0.02), Vector3(0.5, 0.45, 0.06), "b_dark", {bev = 0.0})
		geo.ground = -100.0
		geo.lathe("b_planks", base, [Vector2(hr, y0 - 0.15), Vector2(hr, y0 + 1.95)], seg, 0.0, TAU, hr)
		geo.lathe("b_planks", base, [Vector2(r, y0 - 0.15), Vector2(hr, y0 - 0.15)], seg, 0.0, TAU, hr)
		geo.lathe("b_timber", base, [Vector2(hr + 0.03, y0 + 1.75), Vector2(hr + 0.03, y0 + 1.95)], seg)
		var top := cone_roof(x, G + y0 + 1.95, z, hr + 0.75, (hr + 0.75) * 2.3, _m(roof_mat))
		_site.add_child(Fx.banner(Vector3(x + 0.05, top + 1.25, z), 1.4, 0.8, _banner, false))
	elif kind == "roof":
		var top := cone_roof(x, G + h + 0.55, z, ro + 0.55, (ro + 0.55) * 2.2, _m(roof_mat))
		_site.add_child(Fx.banner(Vector3(x + 0.05, top + 1.25, z), 1.4, 0.8, _banner, false))
	else:
		var nm := int(round(TAU * ro / 1.9))
		for k in nm:
			var a := (float(k) + 0.5) / nm * TAU
			var fr := frame(x + cos(a) * (ro - 0.3), G, z + sin(a) * (ro - 0.3), atan2(cos(a), sin(a)))
			var mh := 1.1 if rng.randf() > 0.15 else 0.8
			fbox(fr, Vector3(0, h + 0.55, 0), Vector3(1.0, mh, 0.6), "b_wall", {collide = true, bev = 0.05})
			fbox(fr, Vector3(0, h + 0.55 + mh, 0), Vector3(1.12, 0.12, 0.72), "b_ashlar")
		cyl(0.06, 0.06, 4.0, x, G + h, z, "iron", {seg = 6, g = -100.0})
		_site.add_child(Fx.banner(Vector3(x + 0.05, G + h + 4.0, z), 1.6, 1.0, _banner, false))


func _gatehouse(cx: float, z: float, G: float, wall_h: float, th: float) -> void:
	var depth := th + 1.2
	var zf := z + depth / 2.0
	var zb := z - depth / 2.0
	var fr := frame(cx, G, z, 0.0)
	var half := 2.5
	var spring := 2.7
	var top := wall_h + 1.8
	for sx: float in [-1.0, 1.0]:
		_tower(cx + sx * 5.6, z + 0.6, 3.1, 12.0, "roof", "red_roof")
	# block over the passage, side walls of the passage
	box(9.0, top - 5.2, depth, cx, G + 5.2, z, "b_wall", {collide = true, y0 = G + 4.8, bev = 0.0})
	for sx: float in [-1.0, 1.0]:
		fbox(fr, Vector3(sx * 3.5, -0.5, 0), Vector3(2.0, 5.75, depth), "b_wall", {collide = true, bev = 0.0})
	# arch: spandrel faces, intrados, voussoirs
	var seg := 14
	geo.ground = G
	for side: float in [-1.0, 1.0]:
		var zz := zf if side > 0.0 else zb
		var n := Vector3(0, 0, side)
		for k in seg:
			var a0 := PI * float(k) / seg
			var a1 := PI * float(k + 1) / seg
			var p0 := Vector3(cx + cos(a0) * half, G + spring + sin(a0) * half, zz)
			var p1 := Vector3(cx + cos(a1) * half, G + spring + sin(a1) * half, zz)
			geo.new_piece()
			geo.poly("b_wall", [p0, p1, Vector3(p1.x, G + 5.25, zz), Vector3(p0.x, G + 5.25, zz)], n, Vector3(side, 0, 0))
		geo.poly("b_wall", [Vector3(cx - half, G - 0.1, zz), Vector3(cx - half, G + spring, zz), Vector3(cx - half - 0.01, G + spring, zz)], n, Vector3.RIGHT)
		var vf := frame(cx, G, zz, 0.0 if side > 0.0 else PI)
		var nv := 11
		for k in nv:
			var a := PI * (float(k) + 0.5) / nv
			var c := Vector3(cos(a) * (half + 0.32), spring + sin(a) * (half + 0.32), 0.0)
			if side < 0.0:
				c.x = -c.x
			var big := k == nv / 2
			fbox(vf, c - Vector3(0, 0.35 if big else 0.3, -0.02), Vector3(0.55 if big else 0.42, 0.75 if big else 0.62, 0.3), "b_ashlar", {rot = Vector3(0, 0, (a - PI / 2.0) * (1.0 if side > 0.0 else -1.0))})
		for sx: float in [-1.0, 1.0]:
			for k in 4:
				fbox(vf, Vector3(sx * (half + 0.3), k * 0.68, 0.02), Vector3(0.62 if k % 2 == 0 else 0.46, 0.66, 0.3), "b_ashlar")
	var ixf := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(cx, G + spring, z))
	geo.lathe("b_ashlar_dark", ixf, [Vector2(half, -depth / 2.0), Vector2(half, depth / 2.0)], seg, 0.0, PI, -1.0, true)
	# portcullis, half raised, in its groove
	var pz := z + 0.7
	for i in 11:
		var px := cx - 2.3 + i * 0.46
		var ay := sqrt(maxf(0.0, half * half - (px - cx) * (px - cx))) + spring
		box(0.09, ay - 3.3 + 0.2, 0.12, px, G + 3.3, pz, "iron", {bev = 0.0})
		cone(0.07, 0.25, px, G + 3.08, pz, "iron", {seg = 4})
		box(0.04, 0.25, 0.04, px, G + 3.08, pz, "iron", {bev = 0.0})
	for k in 3:
		var yy := 3.45 + k * 0.55
		var hw2 := sqrt(maxf(0.0, half * half - (yy - spring) * (yy - spring)))
		box(hw2 * 2.0 - 0.1, 0.1, 0.16, cx, G + yy, pz, "iron", {bev = 0.0})
	# open gate leaves against the passage walls on the yard side
	for sx: float in [-1.0, 1.0]:
		var df := frame(cx + sx * (half - 0.08), G, zb - 1.25, PI / 2.0 * sx)
		fbox(df, Vector3(0, 0, 0), Vector3(2.5, 4.0, 0.16), "planks", {bev = 0.02, collide = true})
		for k in 3:
			fbox(df, Vector3(0, 0.5 + k * 1.4, -0.1 * sx), Vector3(2.3, 0.12, 0.04), "iron", {bev = 0.0})
	# passage floor
	box(5.0, 0.2, depth + 2.0, cx, G - 0.15, z, "cobble", {bev = 0.0})
	# machicolation and battlements over the gate
	for k in 7:
		fbox(fr, Vector3(-3.6 + k * 1.2, top - 1.6, depth / 2.0 + 0.15), Vector3(0.45, 0.6, 0.3), "b_ashlar")
		fbox(fr, Vector3(-3.6 + k * 1.2, top - 1.0, depth / 2.0 + 0.25), Vector3(0.45, 0.35, 0.5), "b_ashlar")
	fbox(fr, Vector3(0, top - 0.65, depth / 2.0 + 0.2), Vector3(8.6, 1.6, 0.6), "b_wall", {collide = true})
	fbox(fr, Vector3(0, top + 0.95, depth / 2.0 + 0.2), Vector3(8.8, 0.14, 0.72), "b_ashlar")
	for k in 4:
		var mx := -3.1 + k * 2.07
		fbox(fr, Vector3(mx, top + 1.05, depth / 2.0 + 0.2), Vector3(1.1, 1.1, 0.6), "b_wall", {collide = true})
		fbox(fr, Vector3(mx, top + 2.15, depth / 2.0 + 0.2), Vector3(1.22, 0.12, 0.72), "b_ashlar")
	fbox(fr, Vector3(0, top - 0.02, 0), Vector3(8.6, 0.08, depth - 0.4), "b_ashlar_dark")
	# torches in iron brackets and the hanging banners
	for sx: float in [-1.0, 1.0]:
		var tx := cx + sx * 3.4
		box(0.08, 0.5, 0.36, tx, G + 3.0, zf + 0.15, "iron", {bev = 0.0})
		cyl(0.06, 0.04, 0.6, tx, G + 3.1, zf + 0.35, "timber", {seg = 6})
		flames.append(Vector3(tx, G + 3.85, zf + 0.35))
		hero_flames.append(flames[-1])
		_site.add_child(Fx.banner(Vector3(cx + sx * 5.6, G + 10.0, z + 3.75), 1.4, 4.5, _banner, true))
	_site.add_child(Fx.banner(Vector3(cx, G + top - 0.1, zf + 0.55), 1.8, 3.2, _banner, true))


func _stairs(cx: float, cz: float, hw: float, hd: float, G: float, th: float) -> void:
	for sx: float in [-1.0, 1.0]:
		var x := cx + sx * (hw - th / 2.0 - 1.15)
		for i in 18:
			var top := G + 0.43 * (i + 1)
			var z := cz + hd - 4.0 - i * 0.9
			box(2.2, top - G + 0.5, 0.9, x, G - 0.5, z, "b_ashlar_dark", {collide = true, bev = 0.03, g = G})


func _keep(kx: float, kz: float, G: float) -> void:
	var kw := 15.0
	var kd := 13.0
	var kh := 15.0
	box(kw, kh + 1.0, kd, kx, G - 1.0, kz, "b_wall", {collide = true, map = Color("7a756e"), bev = 0.0})
	var faces := [
		[frame(kx, G, kz + kd / 2.0, 0.0), kw], [frame(kx, G, kz - kd / 2.0, PI), kw],
		[frame(kx + kw / 2.0, G, kz, PI / 2.0), kd], [frame(kx - kw / 2.0, G, kz, -PI / 2.0), kd],
	]
	for f in faces:
		var fr: Transform3D = f[0]
		var len: float = f[1]
		fslope(fr, -len / 2.0, len / 2.0, -0.6, 0.7, 1.7, 0.02, 0.8, "b_ashlar_dark")
		fbox(fr, Vector3(0, 1.55, 0.03), Vector3(len, 0.26, 0.3), "b_ashlar")
		for yy: float in [3.25, 6.85, 10.45]:
			fbox(fr, Vector3(0, yy, 0.0), Vector3(len - 0.2, 0.22, 0.24), "b_ashlar")
		# corbel table and battlements
		var nc := floori((len - 3.0) / 1.2)
		for i in nc:
			var t := -len / 2.0 + 1.5 + (i + 0.5) * ((len - 3.0) / nc)
			fbox(fr, Vector3(t, kh - 1.3, 0.1), Vector3(0.45, 0.3, 0.26), "b_ashlar")
			fbox(fr, Vector3(t, kh - 1.0, 0.18), Vector3(0.45, 0.32, 0.4), "b_ashlar")
		fbox(fr, Vector3(0, kh - 0.68, 0.1), Vector3(len - 2.6, 1.7, 0.6), "b_wall")
		fbox(fr, Vector3(0, kh + 1.0, 0.1), Vector3(len - 2.6, 0.14, 0.72), "b_ashlar")
		var nm := floori((len - 3.6) / 2.0)
		for i in nm:
			var t := -len / 2.0 + 1.8 + (i + 0.5) * ((len - 3.6) / nm)
			fbox(fr, Vector3(t, kh + 1.1, 0.1), Vector3(1.05, 1.05, 0.6), "b_wall", {bev = 0.05})
			fbox(fr, Vector3(t, kh + 2.15, 0.1), Vector3(1.18, 0.12, 0.72), "b_ashlar")
	# windows: three floors, paired lights on the upper floors; none over the door
	for row in 3:
		for i in range(-2, 3):
			for fi in 2:
				var fr: Transform3D = faces[fi][0]
				var lx := i * 2.6 * (1.0 if fi == 0 else -1.0)
				if row == 0 and absi(i) < 1:
					continue
				var w := 0.65 if row == 0 else 1.0
				window(fr, lx, 4.0 + row * 3.6, 0.02, w, 1.4 if row < 2 else 1.6, "stone")
		for fi in [2, 3]:
			var fr: Transform3D = faces[fi][0]
			for i in [-1, 1]:
				window(fr, i * 2.8, 4.0 + row * 3.6, 0.02, 0.65, 1.4, "stone")
	# hipped slate roof inside the battlements, chimneys
	var rf := frame(kx, G, kz, 0.0)
	hip_roof(rf, kw - 1.2, kd - 1.2, kh + 0.35, 7.0, 0.3, "b_slate")
	for s: float in [-1.0, 1.0]:
		var cx2 := kx + s * 3.2
		box(1.1, 6.2, 0.9, cx2, G + kh + 2.6, kz - 1.0 * s, "b_ashlar")
		box(1.35, 0.25, 1.15, cx2, G + kh + 8.8, kz - 1.0 * s, "b_ashlar")
		box(0.7, 0.35, 0.55, cx2, G + kh + 9.05, kz - 1.0 * s, "b_dark", {bev = 0.0})
	# corner turrets on corbels with conical roofs
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var tx: float = kx + sx * kw / 2.0
			var tz: float = kz + sz * kd / 2.0
			var b := Transform3D(Basis(), Vector3(tx, G, tz))
			geo.ground = G
			geo.lathe("b_ashlar_dark", b, [Vector2(2.6, -1.0), Vector2(2.6, 0.2), Vector2(1.95, 1.9)], 24)
			geo.lathe("b_wall", b, [Vector2(1.9, 1.85), Vector2(1.9, kh + 1.0)], 24, 0.0, TAU, 1.9)
			_collide_cyl(Vector3(tx, G - 1.0, tz), 1.9, kh + 6.0)
			var nc := 12
			for k in nc:
				var a := float(k) / nc * TAU
				var cf := frame(tx + cos(a) * 1.9, G, tz + sin(a) * 1.9, atan2(cos(a), sin(a)))
				fbox(cf, Vector3(0, kh + 0.7, 0.08), Vector3(0.36, 0.3, 0.26), "b_ashlar")
				fbox(cf, Vector3(0, kh + 1.0, 0.15), Vector3(0.36, 0.3, 0.38), "b_ashlar")
			geo.lathe("b_wall", b, [Vector2(1.7, kh + 1.3), Vector2(2.3, kh + 1.3), Vector2(2.3, kh + 3.9)], 24, 0.0, TAU, 2.3)
			geo.lathe("b_ashlar", b, [Vector2(2.28, kh + 3.9), Vector2(2.38, kh + 3.92), Vector2(2.38, kh + 4.08), Vector2(2.28, kh + 4.1)], 24)
			for k in 3:
				var a := float(k) / 3.0 * TAU + (0.4 if sx > 0.0 else 1.2)
				var wf := frame(tx + cos(a) * 2.3, G, tz + sin(a) * 2.3, atan2(cos(a), sin(a)))
				slit(wf, 0.0, kh + 2.5, 0.02, 0.9)
			cone_roof(tx, G + kh + 4.0, tz, 2.75, 5.6, "b_tiles", 24)
	# entrance: door model framed by an arch of dressed stones, steps
	var dz := kz + kd / 2.0
	var df := frame(kx, G, dz, 0.0)
	var dn := prop_node("large_castle_door", Vector3(kx, G, dz + 0.05), 0.0, 1.1)
	var aabb := _aabb_of(dn)
	var dw := maxf(aabb.size.x, 2.0)
	var dh := maxf(aabb.size.y, 3.0)
	for sx: float in [-1.0, 1.0]:
		for k in 5:
			fbox(df, Vector3(sx * (dw / 2.0 + 0.22), k * dh / 5.0, 0.12), Vector3(0.5 if k % 2 == 0 else 0.38, dh / 5.0 - 0.02, 0.3), "b_ashlar")
	fbox(df, Vector3(0, dh, 0.12), Vector3(dw + 1.0, 0.5, 0.34), "b_ashlar")
	fbox(df, Vector3(0, dh + 0.5, 0.15), Vector3(dw + 1.3, 0.14, 0.42), "b_ashlar")
	for sx: float in [-1.0, 1.0]:
		_site.add_child(Fx.banner(Vector3(kx + sx * 4.2, G + 11.5, dz + 0.16), 1.6, 6.0, _banner, true))
		flames.append(Vector3(kx + sx * 2.3, G + 2.95, dz + 0.55))
		hero_flames.append(flames[-1])
		_site.add_child(Fx.window_light(Vector3(kx + sx * 5.2, G + 4.6, dz + 1.2), 0.9, 5.0))
		box(0.1, 0.5, 0.4, kx + sx * 2.3, G + 2.2, dz + 0.2, "iron", {bev = 0.0})
		cyl(0.06, 0.04, 0.55, kx + sx * 2.3, G + 2.3, dz + 0.45, "timber", {seg = 6})
	for i in 3:
		box(5.0 - i * 0.6, 0.3, 1.0, kx, G + i * 0.3 - 0.1, dz + 1.5 - i * 0.4, "b_ashlar_dark", {collide = true, g = G})


func _aabb_of(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var a: AABB = (mi as MeshInstance3D).get_aabb()
		if first:
			out = a
			first = false
		else:
			out = out.merge(a)
	return AABB(out.position * n.scale, out.size * n.scale)


func _armory(ax: float, az: float, G: float) -> void:
	var fr := frame(ax, G, az, 0.0)
	for dz: float in [-5.0, -1.7, 1.7, 5.0]:
		fbox(fr, Vector3(-2.2, 0, dz), Vector3(0.3, 3.3, 0.3), "timber", {collide = absf(dz) > 4.0})
		fbox(fr, Vector3(-1.5, 2.6, dz), Vector3(0.14, 0.14, 1.6), "timber", {rot = Vector3(0, PI / 2.0, 0.75)})
	fbox(fr, Vector3(-2.2, 3.2, 0), Vector3(0.3, 0.3, 10.6), "timber")
	# lean-to roof: tiles on rafters, against the wall
	var a := fr * Vector3(-2.75, 3.4, -5.6)
	var b := fr * Vector3(-2.75, 3.4, 5.6)
	var c := fr * Vector3(2.3, 4.85, 5.6)
	var d := fr * Vector3(2.3, 4.85, -5.6)
	geo.ground = -100.0
	geo.slab("b_tiles", a, b, c, d, 0.18, Vector3(0, 0, 1), "b_timber")
	for k in 8:
		var rz := -5.2 + k * 1.48
		fbox(fr, Vector3(-0.2, 3.7, rz), Vector3(5.2, 0.14, 0.12), "timber", {rot = Vector3(0, 0, 0.28)})
	for dz: float in [-3.5, 0.0, 3.5]:
		fbox(fr, Vector3(0.4, 0, dz), Vector3(0.15, 1.6, 2.0), "timber")
		fbox(fr, Vector3(0.2, 1.5, dz), Vector3(0.4, 0.15, 2.2), "timber")
	prop_node("kite_shield", Vector3(ax + 0.55, G + 1.2, az - 1.5), -PI / 2.0)
	prop_node("kite_shield", Vector3(ax + 0.55, G + 1.2, az + 1.8), -PI / 2.0)
	_weapon_rack(frame(ax, G, az, PI / 2.0), 3.6, -0.9)
	prop("wooden_crate_01", Vector3(ax - 0.6, G, az + 4.0), 0.3, 1.1, 0.45, 0.9)
	prop("wine_barrel_01", Vector3(ax - 0.4, G, az - 4.2), 0.0, 1.2, 0.38, 1.0)
	pickup_spots.append({type = "sword", pos = Vector3(ax - 1.2, G, az - 2.0)})
	pickup_spots.append({type = "hammer", pos = Vector3(ax - 1.2, G, az + 2.0)})


func _training(cx: float, cz: float, G: float) -> void:
	var tx2 := cx - 13.0
	var tz2 := cz + 9.0
	for p in [[tx2, tz2], [tx2 + 4.0, tz2 + 3.0], [tx2 - 3.0, tz2 + 5.0], [tx2 + 1.0, tz2 - 3.0]]:
		dummy_spots.append(Vector3(p[0], G, p[1]))
	# archery butts on easels
	for i in 3:
		var x := cx - 20.0 + i * 4.0
		var z := cz - 3.0
		var fr := frame(x, G, z, 0.0)
		for s: float in [-1.0, 1.0]:
			fbox(fr, Vector3(s * 0.55, 0, 0.15), Vector3(0.1, 2.2, 0.1), "timber", {rot = Vector3(0.12, 0, -s * 0.12)})
		fbox(fr, Vector3(0, 0, -0.55), Vector3(0.1, 2.0, 0.1), "timber", {rot = Vector3(-0.3, 0, 0)})
		var txf := Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(x, G + 1.45, z + 0.1))
		geo.ground = G
		geo.lathe("b_hay", txf, [Vector2(0.0, -0.14), Vector2(0.85, -0.14), Vector2(0.9, 0.0), Vector2(0.85, 0.14), Vector2(0.0, 0.14)], 24)
		for k in 3:
			var rr := 0.62 - k * 0.2
			geo.lathe("b_cloth_red" if k % 2 == 0 else "b_canvas", txf, [Vector2(rr - 0.18, -0.145 - k * 0.002), Vector2(rr, -0.145 - k * 0.002)], 24, 0.0, TAU, -1.0)
	# fence along the training ground
	for i in 6:
		box(0.16, 1.15, 0.16, tx2 - 7.0 + i * 2.6, G, tz2 + 9.0, "timber", {g = G})
		if i < 5:
			box(2.6, 0.1, 0.08, tx2 - 5.7 + i * 2.6, G + 0.85, tz2 + 9.0, "timber", {bev = 0.02})
			box(2.6, 0.1, 0.08, tx2 - 5.7 + i * 2.6, G + 0.42, tz2 + 9.0, "timber", {bev = 0.02})
	_hay_bale(tx2 - 6.0, G, tz2 + 7.5, 0.1)
	_hay_bale(tx2 - 4.4, G, tz2 + 7.7, -0.1)
	_weapon_rack(frame(tx2 + 6.0, G, tz2 + 8.0, PI), 0.0, 0.0)


## Wooden scaffold against the inner face of a wall (x0 = wall face), around z0.
func _scaffold(x0: float, z0: float, G: float) -> void:
	var fr := frame(x0, G, z0, PI / 2.0)    # local x along the wall, z into the yard
	for i in 4:
		var lx := -4.5 + i * 3.0
		for zz: float in [0.5, 1.9]:
			fbox(fr, Vector3(lx, 0, zz), Vector3(0.16, 7.4, 0.16), "timber", {bev = 0.02})
	for y: float in [2.4, 4.8]:
		fbox(fr, Vector3(0, y, 1.2), Vector3(9.6, 0.08, 1.7), "planks", {bev = 0.01})
		fbox(fr, Vector3(0, y + 1.0, 2.0), Vector3(9.4, 0.08, 0.08), "timber", {bev = 0.0})
		for i in 4:
			fbox(fr, Vector3(-4.5 + i * 3.0, y - 0.1, 1.2), Vector3(0.12, 0.12, 1.9), "timber", {bev = 0.0})
	for i in 3:
		var lx := -3.0 + i * 3.0
		fbox(fr, Vector3(lx, 0.2, 1.95), Vector3(0.08, 3.2, 0.08), "timber", {rot = Vector3(0, 0, 0.95 * (1 if i % 2 == 0 else -1)), bev = 0.0})
	prop("wooden_ladder", fr * Vector3(3.2, 0.0, 2.6), PI / 2.0 + 0.0, 1.0)
	# a pile of dressed stones and a mortar trough below
	for k in 6:
		box(R(0.5, 0.8), 0.35, R(0.35, 0.5), x0 + R(2.6, 4.0), G + (0.35 if k > 3 else 0.0), z0 + R(-2.0, 2.0), "b_ashlar", {ry = R(-0.3, 0.3)})
	box(1.4, 0.4, 0.8, x0 + 3.4, G, z0 + 3.5, "planks", {ry = 0.2})
	prop("wooden_bucket_01", Vector3(x0 + 2.6, G, z0 + 4.2), 0.0, 1.1)


func _well(x: float, g: float, z: float, roof: String) -> void:
	var b := Transform3D(Basis(), Vector3(x, g, z))
	geo.ground = g
	geo.lathe("b_wall", b, [Vector2(1.3, -0.3), Vector2(1.3, 0.85)], 20, 0.0, TAU, 1.3)
	geo.lathe("b_ashlar", b, [Vector2(1.35, 0.85), Vector2(1.38, 1.0), Vector2(0.98, 1.02)], 20)
	geo.lathe("b_wall", b, [Vector2(0.98, 1.0), Vector2(0.98, 0.3)], 20, 0.0, TAU, 1.0)
	geo.disc("water_well", b, 0.98, 0.35, 20)
	_collide_cyl(Vector3(x, g, z), 1.35, 1.0)
	for s: float in [-1.0, 1.0]:
		box(0.18, 2.4, 0.18, x + s * 1.1, g + 0.95, z, "timber")
	var axle := Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(x, g + 2.4, z))
	geo.lathe("b_timber", axle, [Vector2(0.1, -1.1), Vector2(0.1, 1.1)], 8)
	box(0.06, 0.06, 0.5, x + 1.25, g + 2.15, z, "iron", {bev = 0.0})
	prop("wooden_bucket_01", Vector3(x + 0.45, g + 1.02, z + 0.9), 0.4, 1.0)
	var fr := frame(x, g, z, 0.0)
	gable_roof(fr, 2.4, 2.4, 3.3, 1.1, 0.35, 0.3, 0.12, _m(roof))
	box(0.16, 1.0, 0.16, x, g + 3.3, z, "timber")
	box(2.5, 0.14, 0.14, x, g + 3.3, z, "timber")


# ---------------------------------------------------------------- village
## Timber-framed house: stone plinth, ground floor (stone or framed plaster), jettied upper floor,
## steep gable roof with thickness, chimney, framed windows with shutters, door with a canopy.
## Front (door side) is local +z. Returns the ground height.
func _house(x: float, z: float, w: float, d: float, h: float, yaw: float, roof: String, o := {}) -> float:
	var g := minf(minf(TD.height_at(x - w / 2.0, z - d / 2.0), TD.height_at(x + w / 2.0, z + d / 2.0)),
		minf(TD.height_at(x + w / 2.0, z - d / 2.0), TD.height_at(x - w / 2.0, z + d / 2.0)))
	var fr := frame(x, g, z, yaw)
	var stone_ground: bool = o.get("wall", "plaster") == "stone_block" or rng.randf() < 0.4
	var two: bool = o.get("floors", 2) == 2
	var h1 := 2.7
	var h2 := 2.35 if two else 0.0
	var jet := 0.45 if two else 0.0
	var wall_top := h1 + h2
	var infill := "b_plaster" if rng.randf() < 0.6 else "b_plaster_ochre"
	var gmat := "b_wall" if stone_ground else infill
	# plinth and ground floor
	fbox(fr, Vector3(0, -1.0, 0), Vector3(w + 0.3, 1.45, d + 0.3), "b_ashlar_dark", {g = g})
	fbox(fr, Vector3(0, 0.3, 0), Vector3(w, h1 - 0.3, d), gmat, {bev = 0.0, g = g})
	_collide_box(fr * Transform3D(Basis(), Vector3(0, wall_top / 2.0, 0)), Vector3(w, wall_top, d))
	map_shapes.append({kind = "box", x = x, z = z, hx = w / 2.0, hz = d / 2.0, yaw = yaw, color = Color("c8b89a")})
	if stone_ground:
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				for k in 4:
					var qx := sx * (w / 2.0 - 0.2) + (0.08 * sx if k % 2 == 0 else 0.0)
					fbox(fr, Vector3(qx, 0.3 + k * 0.6, sz * (d / 2.0 - 0.18)), Vector3(0.5 if k % 2 == 0 else 0.42, 0.58, 0.44), "b_ashlar")
	else:
		_frame_walls(fr, w, d, 0.3, h1 - 0.3, 0.0, false)
	# jettied upper floor: joist ends, sill beams, framed plaster
	if two:
		var nj := floori(w / 0.55)
		for i in nj:
			var jx := -w / 2.0 + (i + 0.5) * (w / nj)
			for sz: float in [-1.0, 1.0]:
				fbox(fr, Vector3(jx, h1 - 0.02, sz * (d / 2.0 + jet / 2.0 - 0.05)), Vector3(0.16, 0.18, jet + 0.2), "b_timber", {bev = 0.02})
		fbox(fr, Vector3(0, h1 + 0.14, 0), Vector3(w + 0.1, h2 - 0.14, d + jet * 2.0), infill, {bev = 0.0})
		_frame_walls(fr, w + 0.1, d + jet * 2.0, h1 + 0.14, h2 - 0.14, 0.0, true)
	# roof: ridge along local x
	var span := d + jet * 2.0
	var roof_m := _m(roof)
	var rth := 0.42 if roof_m == "b_thatch" else 0.2
	var over := 0.55 if roof_m == "b_thatch" else 0.4
	var rise := span * (0.62 if roof_m == "b_thatch" else 0.55)
	var ridge := gable_roof(fr, w + 0.1, span, wall_top, rise, over, 0.35, rth, roof_m, infill)
	# gable-end framing: a king post and two struts on each gable triangle
	for s: float in [-1.0, 1.0]:
		var gx := s * (w / 2.0 + 0.07)
		fbox(fr, Vector3(gx, wall_top - 0.1, 0), Vector3(0.12, 0.2, span), "b_timber", {bev = 0.02})
		fbox(fr, Vector3(gx, wall_top, 0), Vector3(0.12, rise - 0.15, 0.18), "b_timber", {bev = 0.02})
		for zs: float in [-1.0, 1.0]:
			fbox(fr, Vector3(gx, wall_top + rise * 0.18, zs * span * 0.22), Vector3(0.11, rise * 0.55, 0.14), "b_timber", {rot = Vector3(zs * 0.75, 0, 0), bev = 0.02})
		window(frame(x, g, z, yaw + s * PI / 2.0), 0.0, wall_top + rise * 0.2, w / 2.0 + 0.06, 0.45, 0.55, "timber")
	# chimney at one gable end, through the roof
	var cs := -1.0 if rng.randf() < 0.5 else 1.0
	var chx := cs * (w / 2.0 - 0.75)
	fbox(fr, Vector3(chx, -0.2, -span * 0.12), Vector3(0.9, ridge + 0.8, 0.8), "b_wall", {g = g})
	fbox(fr, Vector3(chx, ridge + 0.6, -span * 0.12), Vector3(1.08, 0.16, 0.98), "b_ashlar")
	fbox(fr, Vector3(chx, ridge + 0.76, -span * 0.12), Vector3(0.36, 0.38, 0.36), "b_ashlar_dark")
	# door, canopy, step, lantern
	var door_x: float = o.get("door_x", 0.0)
	door(fr, door_x, 0.15, d / 2.0 + 0.02, 1.1, 2.1, "b_timber")
	if rng.randf() < 0.65:
		var ca := fr * Vector3(door_x - 0.95, 2.55, d / 2.0)
		var cb := fr * Vector3(door_x + 0.95, 2.55, d / 2.0)
		var cc := fr * Vector3(door_x + 0.95, 2.2, d / 2.0 + 1.0)
		var cd := fr * Vector3(door_x - 0.95, 2.2, d / 2.0 + 1.0)
		geo.ground = -100.0
		geo.slab(roof_m if roof_m != "b_thatch" else "b_planks", ca, cb, cc, cd, 0.08, fr.basis.x, "b_timber")
		for s: float in [-1.0, 1.0]:
			fbox(fr, Vector3(door_x + s * 0.85, 1.75, d / 2.0 + 0.35), Vector3(0.09, 0.09, 0.85), "b_timber", {rot = Vector3(-0.7, 0, 0), bev = 0.0})
	# windows: ground floor beside the door, upper floor across the front, back and sides
	for sx: float in [-0.32, 0.32]:
		if absf(sx * w - door_x) < 1.1:
			continue
		window(fr, sx * w, 1.05, d / 2.0 + 0.02, 0.75, 0.85, "timber", true)
		if rng.randf() < 0.5:
			fbox(fr, Vector3(sx * w, 0.78, d / 2.0 + 0.2), Vector3(0.9, 0.2, 0.22), "b_planks")
	if two:
		var nw := 2 if w < 6.5 else 3
		for i in nw:
			var wx := (float(i) - (nw - 1) * 0.5) * (w / nw)
			window(fr, wx, h1 + 0.85, d / 2.0 + jet + 0.02, 0.7, 0.8, "timber", rng.randf() < 0.6)
		window(frame(x, g, z, yaw + PI), 0.0, h1 + 0.85, d / 2.0 + jet + 0.02, 0.7, 0.8, "timber", true)
	window(frame(x, g, z, yaw + PI), w * 0.22, 1.05, d / 2.0 + 0.02, 0.7, 0.8, "timber", true)
	var lp := local(x, z, yaw, door_x + 1.0, d / 2.0 + 0.3)
	prop_node("lantern_01", Vector3(lp.x, g + 2.0, lp.y), yaw, 1.6)
	fbox(fr, Vector3(door_x + 1.0, 2.38, d / 2.0 + 0.15), Vector3(0.05, 0.05, 0.32), "b_iron", {bev = 0.0})
	add_child(Fx.lamp(Vector3(lp.x, g + 2.25, lp.y)))
	var wl := local(x, z, yaw, -door_x * 0.3 - 0.8, d / 2.0 + 0.9)
	add_child(Fx.window_light(Vector3(wl.x, g + 1.4, wl.y), 0.8, 4.5))
	# lived-in details around the house
	var side := 1.0 if rng.randf() < 0.5 else -1.0
	var bp := local(x, z, yaw, side * (w / 2.0 + 0.8), R(-1.0, 1.0))
	if rng.randf() < 0.55:
		_woodpile(bp.x, TD.height_at(bp.x, bp.y), bp.y, yaw + PI / 2.0, 7)
	else:
		prop("wine_barrel_01", Vector3(bp.x, TD.height_at(bp.x, bp.y), bp.y), R(0.0, TAU), 1.2, 0.38, 1.0)
		var bp2 := local(x, z, yaw, side * (w / 2.0 + 0.7), R(1.2, 1.8))
		prop("wooden_bucket_01", Vector3(bp2.x, TD.height_at(bp2.x, bp2.y), bp2.y), R(0.0, TAU), 1.1)
	return g


## Timber framing on the four faces of a box (w x d) between y0 and y0 + hh.
## Posts at corners and about every 1.2 m, sill and head beams, a mid rail, braces in the end bays.
func _frame_walls(fr: Transform3D, w: float, d: float, y0: float, hh: float, _unused: float, upper: bool) -> void:
	var faces := [[0.0, w, d], [PI, w, d], [PI / 2.0, d, w], [-PI / 2.0, d, w]]
	for f in faces:
		var yaw: float = f[0]
		var len: float = f[1]
		var off: float = f[2] / 2.0
		var ff := fr * Transform3D(Basis(Vector3.UP, yaw), Vector3(0, 0, 0))
		var zf := off + 0.03
		fbox(ff, Vector3(0, y0, zf), Vector3(len + 0.08, 0.2, 0.14), "b_beam", {bev = 0.02})
		fbox(ff, Vector3(0, y0 + hh - 0.2, zf), Vector3(len + 0.08, 0.2, 0.14), "b_beam", {bev = 0.02})
		if upper:
			fbox(ff, Vector3(0, y0 + hh * 0.42, zf), Vector3(len, 0.14, 0.12), "b_beam", {bev = 0.02})
		var np := maxi(2, int(round(len / 1.25)))
		for i in np + 1:
			var px := -len / 2.0 + i * (len / np)
			fbox(ff, Vector3(clampf(px, -len / 2.0 + 0.08, len / 2.0 - 0.08), y0 + 0.2, zf), Vector3(0.17, hh - 0.4, 0.14), "b_beam", {bev = 0.02})
		var bay := len / np
		var ang := atan2(hh - 0.4, bay)
		var bl := sqrt(bay * bay + (hh - 0.4) * (hh - 0.4))
		for s: float in [-1.0, 1.0]:
			var cxl := s * (len / 2.0 - bay / 2.0)
			fbox(ff, Vector3(cxl, y0 + hh / 2.0 - 0.06, zf - 0.01), Vector3(bl - 0.1, 0.13, 0.12), "b_beam", {rot = Vector3(0, 0, s * ang), bev = 0.015})


func _stall(x: float, z: float, yaw: float, cloth: String) -> void:
	var gg := TD.height_at(x, z)
	var fr := frame(x, gg, z, yaw)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			fbox(fr, Vector3(sx * 1.4, 0, sz * 0.9), Vector3(0.14, 2.3 + (0.3 if sz < 0.0 else 0.0), 0.14), "timber")
	# striped awning sloping to the front
	for k in 6:
		var x0 := -1.6 + k * (3.2 / 6.0)
		var x1 := x0 + 3.2 / 6.0
		var a := fr * Vector3(x0, 2.62, -1.05)
		var b := fr * Vector3(x1, 2.62, -1.05)
		var c := fr * Vector3(x1, 2.22, 1.3)
		var d := fr * Vector3(x0, 2.22, 1.3)
		geo.ground = -100.0
		geo.slab(cloth if k % 2 == 0 else "b_canvas", a, b, c, d, 0.03, fr.basis.x)
		var va := fr * Vector3(x0, 2.22, 1.3)
		var vb := fr * Vector3(x1, 2.22, 1.3)
		geo.poly(cloth if k % 2 == 0 else "b_canvas", [va, vb, vb - Vector3(0, 0.3, 0), va - Vector3(0, 0.3, 0)], fr.basis.z, fr.basis.x)
	prop("woodentable_01", Vector3(x, gg, z), yaw, 1.2, 1.0, 0.9)
	for k in 3:
		var p := local(x, z, yaw, -0.6 + k * 0.6, 0.0)
		var f: String = ["wicker_basket_01", "wooden_bucket_01", "wicker_basket_01"][k]
		prop(f, Vector3(p.x, gg + 0.92, p.y), R(0.0, TAU), 0.75)
	var cp := local(x, z, yaw, 1.9, -0.6)
	prop("wooden_crate_02", Vector3(cp.x, gg, cp.y), yaw + 0.2, 1.0, 0.45, 0.8)
	var bp := local(x, z, yaw, -1.9, -0.4)
	prop("wine_barrel_01", Vector3(bp.x, gg, bp.y), R(0.0, TAU), 1.0, 0.4, 1.0)


func _village() -> void:
	var vx: float = TD.VILLAGE.x
	var vz: float = TD.VILLAGE.z
	var roofs := ["thatch", "red_roof", "thatch", "slate_roof", "red_roof", "thatch"]
	var angles := [15, 95, 135, 220, 262, 300]
	for i in angles.size():
		var a := deg_to_rad(angles[i])
		var r := 14.0 + R(-1.0, 1.5)
		var x := vx + cos(a) * r
		var z := vz + sin(a) * r
		var yaw := atan2(vx - x, vz - z)
		if angles[i] != 135:
			_house(x, z, R(5.5, 7.5), R(4.5, 5.5), R(3.2, 4.2), yaw, roofs[i], {floors = 2 if i % 3 != 2 else 1})
			continue
		# blacksmith with an open forge
		_house(x, z, 6.0, 5.0, 3.6, yaw, "slate_roof", {wall = "stone_block", door_x = -1.5, floors = 1})
		var f := local(x, z, yaw, 1.6, 4.2)
		var g := TD.height_at(f.x, f.y)
		var ff := frame(f.x, g, f.y, yaw)
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				fbox(ff, Vector3(sx * 1.8, 0, sz * 1.4), Vector3(0.25, 2.8, 0.25), "timber", {collide = true})
		for sz: float in [-1.0, 1.0]:
			fbox(ff, Vector3(0, 2.7, sz * 1.4), Vector3(3.9, 0.22, 0.22), "timber")
		gable_roof(ff, 3.9, 2.8, 2.9, 1.2, 0.35, 0.25, 0.16, "b_slate")
		var o := local(f.x, f.y, yaw, -0.8, -0.4)
		box(1.4, 1.0, 1.2, o.x, g, o.y, "b_wall", {ry = yaw, collide = true})
		box(1.5, 0.12, 1.3, o.x, g + 1.0, o.y, "b_ashlar", {ry = yaw})
		box(1.0, 0.04, 0.8, o.x, g + 1.08, o.y, "fire", {ry = yaw, bev = 0.0})
		# hood and flue
		box(1.2, 0.8, 1.0, o.x, g + 2.0, o.y, "b_wall", {ry = yaw})
		box(0.6, 1.8, 0.6, o.x, g + 2.8, o.y, "b_wall", {ry = yaw})
		flames.append(Vector3(o.x, g + 1.1, o.y))
		var nv := local(f.x, f.y, yaw, 1.0, 0.3)
		box(0.9, 0.22, 0.35, nv.x, g + 0.62, nv.y, "iron", {ry = yaw, bev = 0.03})
		box(0.4, 0.62, 0.3, nv.x, g, nv.y, "b_timber", {ry = yaw, collide = true})
		var qp := local(f.x, f.y, yaw, 1.6, -1.0)
		prop("wooden_bucket_01", Vector3(qp.x, g, qp.y), 0.0, 1.1)
		_woodpile(local(f.x, f.y, yaw, -1.2, 1.6).x, g, local(f.x, f.y, yaw, -1.2, 1.6).y, yaw, 6)
		var pp := local(f.x, f.y, yaw, 0.6, 2.8)
		pickup_spots.append({type = "axe", pos = Vector3(pp.x, TD.height_at(pp.x, pp.y), pp.y)})
	var g0 := TD.height_at(vx, vz)
	_well(vx, g0, vz, "thatch")
	var cloths := ["b_cloth_red", "b_cloth_blue", "b_cloth_red"]
	var stalls := [[-6.0, 3.0, 0.4], [5.0, 5.0, -0.5], [0.0, -7.0, 0.1]]
	for i in stalls.size():
		_stall(vx + stalls[i][0], vz + stalls[i][1], stalls[i][2], cloths[i])
	prop("painted_wooden_bench", Vector3(vx + 3.0, g0, vz + 2.5), 0.6, 1.0)
	prop("painted_wooden_bench", Vector3(vx - 2.5, g0, vz - 3.0), 2.4, 1.0)
	_clutter(vx - 8.0, vz - 4.0, 6)
	_clutter(vx + 8.0, vz + 6.0, 5)
	_cart(vx + 9.0, vz - 3.0, 0.3, "hay")
	# a signpost and a lamp post on the square
	var sp := Vector2(vx - 9.5, vz + 7.0)
	var sg := TD.height_at(sp.x, sp.y)
	box(0.16, 2.6, 0.16, sp.x, sg, sp.y, "timber")
	box(1.1, 0.25, 0.05, sp.x + 0.5, sg + 2.1, sp.y, "planks", {ry = 0.3})
	box(1.0, 0.25, 0.05, sp.x - 0.45, sg + 1.75, sp.y, "planks", {ry = -0.5})
	for k in 2:
		var lp := Vector2(vx + (4.0 if k == 0 else -5.0), vz + (-3.5 if k == 0 else 6.0))
		var lg := TD.height_at(lp.x, lp.y)
		box(0.16, 3.0, 0.16, lp.x, lg, lp.y, "timber")
		box(0.7, 0.1, 0.1, lp.x + 0.3, lg + 2.9, lp.y, "timber")
		prop_node("lantern_01", Vector3(lp.x + 0.55, lg + 2.35, lp.y), 0.0, 1.5)
		add_child(Fx.lamp(Vector3(lp.x + 0.55, lg + 2.55, lp.y)))


# ---------------------------------------------------------------- bridge
func _bridge() -> void:
	var x := TD.BRIDGE_X
	var z := TD.bridge_z()
	var top := 1.25
	var len := 22.0
	box(5.0, 0.8, len, x, top - 0.8, z, "stone_block", {collide = true, map = Color("a09888")})
	for s: float in [-1.0, 1.0]:
		box(0.5, 0.9, len, x + s * 2.3, top, z, "stone", {collide = true})
		for e: float in [-1.0, 1.0]:
			box(0.8, 1.5, 0.8, x + s * 2.3, top, z + e * (len / 2.0 - 0.4), "stone_dark", {collide = true})
	for dz: float in [-4.0, 4.0]:
		box(4.2, 3.8, 2.5, x, -3.4, z + dz, "stone_dark", {collide = true})
		# pointed cutwaters against the current
		for s2: float in [-1.0, 1.0]:
			box(1.8, 3.6, 1.8, x + s2 * 2.3, -3.4, z + dz, "stone_dark", {ry = PI / 4.0})
	for s2: float in [-1.0, 1.0]:
		box(0.6, 0.18, len, x + s2 * 2.3, top + 0.9, z, "b_ashlar")
	_bridge_arches(x, z, top - 0.8)
	# stepping stones on the ford toward the watchtower
	for i in 9:
		var fx := 57.5 + R(-0.5, 0.5)
		var fz := TD.river_z(57.5) - 7.0 + i * 1.7
		if TD.height_at(fx, fz) > TD.WATER_Y + 0.2:
			continue
		cyl(0.7, 0.85, 3.0, fx, -3.2, fz, "stone_dark", {seg = 10, collide = true, y1 = TD.WATER_Y + 0.45})


## Segmental arches under the deck: spandrel walls, a voussoir ring on each side, the soffit.
func _bridge_arches(x: float, z: float, deck_bottom: float) -> void:
	var spans := [[-8.125, 2.875], [0.0, 2.75], [8.125, 2.875]]
	var spring := -0.9
	var seg := 10
	geo.ground = TD.WATER_Y
	for sp in spans:
		var zc: float = z + sp[0]
		var half: float = sp[1]
		var f := deck_bottom - 0.25 - spring
		var rr := (half * half + f * f) / (2.0 * f)
		var cy := spring + f - rr
		var a0 := asin(half / rr)
		var pts: Array = []
		for k in seg + 1:
			var a := lerpf(-a0, a0, float(k) / seg)
			pts.append(Vector2(zc + sin(a) * rr, cy + cos(a) * rr))
		for sx: float in [-1.0, 1.0]:
			var fx := x + sx * 2.5
			var n := Vector3(sx, 0, 0)
			for k in seg:
				var p0: Vector2 = pts[k]
				var p1: Vector2 = pts[k + 1]
				geo.new_piece()
				geo.poly("b_wall", [Vector3(fx, p0.y, p0.x), Vector3(fx, p1.y, p1.x), Vector3(fx, deck_bottom + 0.4, p1.x), Vector3(fx, deck_bottom + 0.4, p0.x)], n, Vector3(0, 0, sx))
				var mid := (p0 + p1) * 0.5
				var ang := atan2(mid.x - zc, mid.y - cy)
				var vx := Transform3D(Basis(Vector3.RIGHT, -ang), Vector3(fx + sx * 0.06, mid.y + cos(ang) * 0.22, mid.x + sin(ang) * 0.22))
				geo.box("b_ashlar", vx, Vector3(0.3, 0.5, (p1 - p0).length() - 0.03), 0.03)
		for k in seg:
			var p0: Vector2 = pts[k]
			var p1: Vector2 = pts[k + 1]
			var mid := (p0 + p1) * 0.5
			var nn := Vector3(0, zc - mid.x, cy - mid.y).normalized()
			nn = Vector3(0, -absf(nn.y), nn.z)
			geo.poly("b_ashlar_dark", [Vector3(x - 2.5, p0.y, p0.x), Vector3(x + 2.5, p0.y, p0.x), Vector3(x + 2.5, p1.y, p1.x), Vector3(x - 2.5, p1.y, p1.x)], nn.normalized(), Vector3.RIGHT)


# ---------------------------------------------------------------- watchtower ruins
func _ruins() -> void:
	var x: float = TD.RUINS.x
	var z: float = TD.RUINS.z
	var g: float = TD.RUINS.top
	var n := 14
	var r := 4.4
	for i in n:
		if i == 3 or i == 9:
			continue
		var a := float(i) / n * TAU
		var h := R(7.0, 10.0) if i % 4 == 0 else R(1.5, 5.5)
		box(2.1, h + 1.0, 1.1, x + cos(a) * r, g - 1.0, z + sin(a) * r, "stone" if rng.randf() < 0.6 else "stone_dark", {ry = -a + PI / 2.0, collide = true, map = Color("8a857c")})
	for i in 10:
		var a := R(0.0, TAU)
		var d := R(5.5, 10.0)
		var rx := x + cos(a) * d
		var rz := z + sin(a) * d
		prop("boulder_01" if i % 2 else "namaqualand_boulder_02", Vector3(rx, TD.height_at(rx, rz) - 0.15, rz), R(0.0, TAU), R(0.5, 1.0))
	var fx := x + 9.0
	var fz := z - 4.0
	var fg := TD.height_at(fx, fz)
	cyl(1.6, 1.6, 5.0, fx, fg + 1.2 - 2.5, fz, "stone", {rz = PI / 2.0, ry = 0.6, seg = 14})
	box(5.0, 3.2, 3.2, fx, fg - 0.6, fz, "stone", {ry = 0.6, collide = true})
	cyl(0.08, 0.08, 5.0, x - 2.0, g, z - 1.0, "timber", {seg = 6})
	add_child(Fx.banner(Vector3(x - 1.95, g + 4.8, z - 1.0), 1.4, 2.2, "banner", false))
	box(1.4, 0.8, 1.4, x, g, z, "stone_block", {collide = true})
	pickup_spots.append({type = "bow", pos = Vector3(x, g + 0.8, z)})


# ---------------------------------------------------------------- standing stones
func _shrine() -> void:
	var x := TD.SHRINE.x
	var z := TD.SHRINE.y
	var g := TD.height_at(x, z)
	for i in 9:
		var a := float(i) / 9.0 * TAU
		var sx := x + cos(a) * 6.0
		var sz := z + sin(a) * 6.0
		var sg := TD.height_at(sx, sz)
		var h := R(3.2, 4.4)
		box(1.2, h + 1.0, 0.8, sx, sg - 1.0, sz, "rock", {ry = -a + PI / 2.0, rz = R(-0.06, 0.06), collide = true, map = Color("7a8070")})
		box(0.5, 0.7, 0.05, sx - cos(a) * 0.42, sg + 1.6, sz - sin(a) * 0.42, "rune", {ry = -a + PI / 2.0})
	box(2.0, 1.0, 1.4, x, g - 0.2, z, "rock", {collide = true})
	var l := OmniLight3D.new()
	l.light_color = Color(0.35, 0.95, 0.8)
	l.light_energy = 1.5
	l.omni_range = 10.0
	l.position = Vector3(x, g + 2.0, z)
	_site.add_child(l)
	pickup_spots.append({type = "spear", pos = Vector3(x, g + 0.8, z)})


# ---------------------------------------------------------------- windmill
func _windmill() -> void:
	var x := TD.WINDMILL.x
	var z := TD.WINDMILL.y
	var g := TD.height_at(x, z)
	cyl(2.4, 3.2, 10.0, x, g - 1.0, z, "plaster", {collide = true, seg = 8, map = Color("c8b89a")})
	cyl(3.4, 3.4, 1.3, x, g - 1.0, z, "stone_dark", {seg = 8})
	cone_roof(x, g + 8.9, z, 3.3, 3.9, "b_thatch", 16)
	var face := atan2(TD.VILLAGE.x - x, TD.VILLAGE.z - z)
	var d := local(x, z, face, 0.0, 3.05)
	box(1.2, 2.0, 0.15, d.x, g, d.y, "planks", {ry = face})
	# sails: a separate node that turns
	var hub := Node3D.new()
	var hp := local(x, z, face, 0.0, 3.2)
	hub.position = Vector3(hp.x, g + 8.0, hp.y)
	hub.rotation.y = face
	_site.add_child(hub)
	var rotor := Node3D.new()
	hub.add_child(rotor)
	var wood: Material = Mats.get_mat("timber")
	var cloth: Material = Mats.get_mat("sail")
	for i in 4:
		var arm := Node3D.new()
		arm.rotation.z = float(i) / 4.0 * TAU
		var beam := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.25, 7.5, 0.2)
		beam.mesh = bm
		beam.material_override = wood
		beam.position.y = 3.75
		var sail := MeshInstance3D.new()
		var sm := BoxMesh.new()
		sm.size = Vector3(1.6, 5.8, 0.03)
		sail.mesh = sm
		sail.material_override = cloth
		sail.position = Vector3(0.95, 4.3, 0.05)
		arm.add_child(beam)
		arm.add_child(sail)
		rotor.add_child(arm)
	animated.append(func(t: float) -> void: rotor.rotation.z = t * 0.6)


# ---------------------------------------------------------------- dock
func _dock() -> void:
	var lx: float = TD.LAKE.x
	var lz: float = TD.LAKE.z
	var dir := Vector2(-40.0 - lx, 46.0 - lz).normalized()
	var sx := lx
	var sz := lz
	var t := 5.0
	while t < 40.0:
		sx = lx + dir.x * t
		sz = lz + dir.y * t
		if TD.height_at(sx, sz) > TD.WATER_Y + 0.3:
			break
		t += 0.5
	var top := TD.height_at(sx, sz) + 0.3
	var yaw := atan2(dir.x, dir.y)
	var len := 10.0
	var cx := sx - dir.x * (len / 2.0 - 1.0)
	var cz := sz - dir.y * (len / 2.0 - 1.0)
	box(2.2, 0.2, len, cx, top - 0.2, cz, "planks", {ry = yaw, collide = true, y0 = top - 1.0, map = Color("8a6a4a")})
	for i in 5:
		var tt := -len / 2.0 + i * (len / 4.0)
		for s: float in [-1.0, 1.0]:
			var p := local(cx, cz, yaw, s * 1.0, tt)
			cyl(0.13, 0.13, 3.0, p.x, top - 3.0, p.y, "timber", {seg = 8})
	var e := Vector2(sx - dir.x * (len - 1.5), sz - dir.y * (len - 1.5))
	pickup_spots.append({type = "dagger", pos = Vector3(e.x, top, e.y)})
	var b := local(cx, cz, yaw, 2.4, 1.0)
	box(1.3, 0.5, 3.2, b.x, TD.WATER_Y - 0.2, b.y, "planks", {ry = yaw + 0.2})


# ---------------------------------------------------------------- camp
func _camp() -> void:
	var x := TD.CAMP.x
	var z := TD.CAMP.y
	var g := TD.height_at(x, z)
	for t in [[-3.0, -2.0, "banner"], [3.0, -2.5, "hay"], [0.0, 3.5, "banner_blue"]]:
		var tx: float = x + t[0]
		var tz: float = z + t[1]
		var tg := TD.height_at(tx, tz)
		cone(1.9, 2.4, tx, tg, tz, t[2], {seg = 4, ry = R(0.0, PI)})
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = 1.4
		sh.height = 2.1
		cs.shape = sh
		cs.position = Vector3(tx, tg + 0.55, tz)
		_body.add_child(cs)
	prop("stone_fire_pit", Vector3(x, g - 0.05, z), 0.0, 1.0)
	for i in 4:
		box(1.0, 0.14, 0.18, x, g + 0.08, z, "timber", {ry = float(i) / 4.0 * PI, bev = 0.02})
	for k in 3:
		var a := 0.9 + k * 2.1
		prop("wooden_stool_01", Vector3(x + cos(a) * 2.0, TD.height_at(x + cos(a) * 2.0, z + sin(a) * 2.0), z + sin(a) * 2.0), a, 1.0)
	_woodpile(x - 4.5, TD.height_at(x - 4.5, z + 1.0), z + 1.0, 0.4, 7)
	_clutter(x + 4.5, z + 1.5, 3, 1.2)
	flames.append(Vector3(x, g + 0.25, z))
	for p in [[2.0, 1.5], [-2.0, 1.2]]:
		prop("dead_tree_trunk", Vector3(x + p[0], TD.height_at(x + p[0], z + p[1]), z + p[1]), R(0.0, PI), 0.6)


# ---------------------------------------------------------------- farm
func _farm() -> void:
	for f in FIELDS:
		var cols := ["hay", "crop"]
		for i in floori(f.d / 1.1):
			var z: float = f.z - f.d / 2.0 + i * 1.1
			box(f.w, 0.45, 0.6, f.x, TD.height_at(f.x, z) - 0.15, z, cols[(i + (1 if f.x > 50.0 else 0)) % 2])
		for i in floori(f.w / 2.4) + 1:
			for s: float in [-1.0, 1.0]:
				var px: float = f.x - f.w / 2.0 + i * 2.4
				var pz: float = f.z + s * (f.d / 2.0 + 0.7)
				box(0.14, 1.1, 0.14, px, TD.height_at(px, pz), pz, "timber")
				if px + 2.4 <= f.x + f.w / 2.0 + 0.1:
					box(2.4, 0.1, 0.08, px + 1.2, TD.height_at(px, pz) + 0.8, pz, "timber")
		for k in 2:
			var hx: float = f.x + f.w / 2.0 + 2.0 + k * 2.0
			var hz: float = f.z + R(-2.0, 2.0)
			var hg := TD.height_at(hx, hz)
			cyl(0.9, 1.1, 1.4, hx, hg, hz, "hay", {collide = true, seg = 14})
			cone(1.1, 1.0, hx, hg + 1.4, hz, "hay", {seg = 14})


# ---------------------------------------------------------------- dungeon entrances
## Three ways down (dungeon.gd): a chapel on a terrace in the slope below the castle with a
## stair well to a dark door, a cave mouth in the eastern cliffs by the Thornwood, and a
## colonnade by Mirror Lake whose stairs lead to a gate half sunk in the water.
func _dungeon_entrances() -> void:
	_begin("CryptChapel", 260.0); _crypt_chapel(); _end()
	_begin("CaveMouth", 220.0); _cave_mouth(); _end()
	_begin("SunkenGate", 240.0); _sunken_gate(); _end()


func _h_range(x0: float, x1: float, z0: float, z1: float) -> Vector2:
	var lo := INF
	var hi := -INF
	var n := 8
	for i in n + 1:
		for k in n + 1:
			var h := TD.height_at(lerpf(x0, x1, float(i) / n), lerpf(z0, z1, float(k) / n))
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector2(lo, hi)


## A black opening: a rectangle with an optional round head (unshaded, so torch light never
## shows its surface). xf: bottom center, the opening faces local +z.
func _void_door(xf: Transform3D, w: float, h: float, round_head := true, alpha := 1.0) -> void:
	var pts := PackedVector2Array()
	var hw := w / 2.0
	pts.append(Vector2(-hw, 0.0))
	pts.append(Vector2(hw, 0.0))
	if round_head:
		var spring := h - hw
		for i in range(0, 17):
			var a := PI * float(i) / 16.0
			pts.append(Vector2(cos(a) * hw, spring + sin(a) * hw))
	else:
		pts.append(Vector2(hw, h))
		pts.append(Vector2(-hw, h))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var idx := Geometry2D.triangulate_polygon(pts)
	for i in range(0, idx.size(), 3):
		for k in [0, 2, 1]:
			var p: Vector2 = pts[idx[i + k]]
			st.set_normal(Vector3(0, 0, 1))
			st.add_vertex(Vector3(p.x, p.y, 0.0))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.0, 0.0, 0.0, alpha)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = xf
	_site.add_child(mi)


func _site_light(pos: Vector3, c: Color, e: float, r: float) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.light_color = c
	l.light_energy = e
	l.omni_range = r
	l.omni_attenuation = 1.3
	l.position = pos
	_site.add_child(l)
	return l


func _web(xf: Transform3D, size: float) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	mi.mesh = q
	mi.material_override = DungeonKit.mat("caves", "web")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = xf
	_site.add_child(mi)


## Ramp collider from a low point to a high point (both on the ramp's center line), width w.
func _ramp(lo: Vector3, hi: Vector3, w: float) -> void:
	var d := hi - lo
	var flat := Vector3(d.x, 0, d.z)
	var along := flat.normalized()
	var side := Vector3.UP.cross(along).normalized()
	var fwd := d.normalized()
	var up := fwd.cross(side).normalized()
	if up.y < 0.0:
		up = -up
		side = -side
	var bs := Basis(side, up, fwd)
	_collide_box(Transform3D(bs, (lo + hi) * 0.5 - up * 0.2), Vector3(w, 0.4, d.length()))


## Arch of voussoirs in a frame (local x across the opening, local z out of the face).
func _arch_stones(fr: Transform3D, spring: float, r_in: float, depth: float, n: int, mat: String, zoff := 0.0) -> void:
	var ring := 0.55
	for k in n:
		var f := PI * (k + 0.5) / n
		var rc := r_in + ring * 0.5
		var c := Vector3(cos(f) * rc, spring + sin(f) * rc, zoff)
		var big := k == n / 2
		var size := Vector3(PI * rc / n - 0.03, ring * (1.25 if big else 1.0), depth * (1.15 if big else 1.0))
		var rb := Basis(Vector3.BACK, f - PI / 2.0)
		var xf := fr * Transform3D(rb, c)
		geo.ground = fr.origin.y
		geo.box(_m(mat), xf, size, 0.03)


## Fill between a round arch head and the square top of an opening (both faces).
func _spandrels(fr: Transform3D, spring: float, r: float, top: float, mat: String, z: float) -> void:
	for sd: float in [-1.0, 1.0]:
		var corner := Vector3(sd * r, top, z)
		for i in 8:
			var a0 := (PI / 2.0) * (1.0 - float(i) / 8.0)
			var a1 := (PI / 2.0) * (1.0 - float(i + 1) / 8.0)
			var p0 := Vector3(sd * cos(a0) * r, spring + sin(a0) * r, z)
			var p1 := Vector3(sd * cos(a1) * r, spring + sin(a1) * r, z)
			for face: float in [1.0, -1.0]:
				var n := fr.basis * Vector3(0, 0, face)
				geo.new_piece()
				geo.ground = fr.origin.y
				geo.poly(_m(mat), [fr * corner, fr * p0, fr * p1], n, Geo.tangent_for(n))


# ---- the crypt chapel
func _crypt_chapel() -> void:
	var x0 := -49.0
	var x1 := -37.0
	var z0 := -60.5
	var z1 := -51.5
	var zc := -56.0
	var hr := _h_range(x0, x1, z0, z1)
	var F := hr.y + 0.3
	var base := hr.x - 0.8
	var wz0 := zc - 1.3          # the stair well
	var wz1 := zc + 1.3
	var wx0 := -48.4             # west face of the well: the dark door
	var wx1 := -40.0             # top of the stairs
	var lx := -46.6              # foot of the stairs
	var under := _h_range(wx0, lx, wz0, wz1).y
	var B := maxf(F - 2.8, under + 0.2)
	var dk := "b_ashlar_dark"
	var Hw := 4.8
	var th := 0.6
	# the terrace, cut into the slope, with the well open in it
	box(x1 - x0, F - base, wz0 - z0, (x0 + x1) / 2.0, base, (z0 + wz0) / 2.0, dk, {collide = true, g = base})
	box(x1 - x0, F - base, z1 - wz1, (x0 + x1) / 2.0, base, (wz1 + z1) / 2.0, dk, {collide = true, g = base})
	box(x1 - wx1, F - base, wz1 - wz0, (wx1 + x1) / 2.0, base, zc, dk, {collide = true, g = base})
	box(wx0 - x0, F - base, wz1 - wz0, (x0 + wx0) / 2.0, base, zc, dk, {collide = true, g = base})
	box(lx - wx0, B - base, wz1 - wz0, (wx0 + lx) / 2.0, base, zc, "b_cobble", {collide = true, g = base})
	map_shapes.append({kind = "box", x = (x0 + x1) / 2.0, z = zc, hx = (x1 - x0) / 2.0, hz = (z1 - z0) / 2.0, yaw = 0.0, color = Color("4a4048")})
	# a cornice round the terrace and paving on top
	for zz: float in [z0 - 0.08, z1 + 0.08]:
		box(x1 - x0 + 0.36, 0.24, 0.36, (x0 + x1) / 2.0, F - 0.3, zz, "b_ashlar", {g = F})
	box(0.36, 0.24, z1 - z0 + 0.36, x0 - 0.08, F - 0.3, zc, "b_ashlar", {g = F})
	for i in 10:
		for k in 2:
			var px := lerpf(x0 + 0.9, x1 - 0.6, (i + 0.5) / 10.0)
			for zz2: float in [lerpf(z0 + th, wz0 - 0.3, (k + 0.5) / 2.0), lerpf(wz1 + 0.3, z1 - th, (k + 0.5) / 2.0)]:
				box((x1 - x0 - 1.5) / 10.0 - 0.05, 0.08, 1.08, px, F - 0.06, zz2, "b_ashlar", {g = F, ry = R(-0.02, 0.02)})
	# stairs down the well; one invisible ramp under the step noses
	var drop := F - B
	var n := 12
	for i in n:
		var xa := lerpf(lx, wx1, float(i) / n)
		var xb := lerpf(lx, wx1, float(i + 1) / n)
		var top := B + drop * (i + 0.5) / n
		box(xb - xa + 0.05, top - base, wz1 - wz0, (xa + xb) / 2.0, base, zc, "b_ashlar", {g = base, bev = 0.035})
	_ramp(Vector3(lx, B, zc), Vector3(wx1, F, zc), wz1 - wz0)
	# balustrades round the well
	for zs: float in [wz0 - 0.17, wz1 + 0.17]:
		box(wx1 - wx0 - 0.4, 0.8, 0.3, (wx0 + wx1) / 2.0 - 0.2, F, zs, "b_ashlar", {collide = true, g = F})
		box(wx1 - wx0 - 0.3, 0.1, 0.42, (wx0 + wx1) / 2.0 - 0.15, F + 0.8, zs, "b_ashlar", {g = F})
		box(0.46, 1.15, 0.46, wx1 - 0.25, F, zs, "b_ashlar", {collide = true, g = F})
		cyl(0.0, 0.2, 0.35, wx1 - 0.25, F + 1.15, zs, "b_ashlar", {seg = 8})
	# walls
	box(x1 - x0, Hw, th, (x0 + x1) / 2.0, F, z0 + th / 2.0, "b_wall_dark", {collide = true, g = F})
	box(x1 - x0, Hw, th, (x0 + x1) / 2.0, F, z1 - th / 2.0, "b_wall_dark", {collide = true, g = F})
	box(th, Hw, z1 - z0 - 2.0 * th, x0 + th / 2.0, F, zc, "b_wall_dark", {collide = true, g = F})
	var dh := 3.6
	box(th, Hw, wz0 - z0 - th, x1 - th / 2.0, F, (z0 + th + wz0) / 2.0, "b_wall_dark", {collide = true, g = F})
	box(th, Hw, z1 - th - wz1, x1 - th / 2.0, F, (wz1 + z1 - th) / 2.0, "b_wall_dark", {collide = true, g = F})
	box(th, Hw - dh, wz1 - wz0, x1 - th / 2.0, F + dh, zc, "b_wall_dark", {collide = true, g = F})
	# the front: round arch over the door, jambs, a carved panel with a glowing glyph
	var fe := frame(x1, F, zc, PI / 2.0)
	var r := (wz1 - wz0) / 2.0
	_spandrels(fe, dh - r, r, dh + 0.01, "b_wall_dark", -0.3)
	_arch_stones(fe, dh - r, r, 0.42, 9, "b_ashlar", 0.12)
	for sd: float in [-1.0, 1.0]:
		for k in 4:
			var hk := (dh - r) / 4.0
			fbox(fe, Vector3(sd * (r + 0.26), hk * k, 0.12), Vector3(0.56 if k % 2 == 0 else 0.46, hk - 0.02, 0.42), "b_ashlar")
		# buttress pilasters at the corners of the front
		fbox(fe, Vector3(sd * 4.15, -(F - base), 0.25), Vector3(0.9, F - base + Hw - 0.4, 0.7), dk)
		fbox(fe, Vector3(sd * 4.15, Hw - 0.4, 0.1), Vector3(0.9, 0.7, 0.5), dk, {rot = Vector3(-0.5, 0, 0)})
	fbox(fe, Vector3(0, dh + 0.5, 0.05), Vector3(1.3, 0.8, 0.14), "b_ashlar")
	# carved roundel over the door with a faint glowing grave-cross sigil
	fbox(fe, Vector3(0, dh + 0.55, 0.12), Vector3(0.62, 0.62, 0.06), "b_wall_dark", {rot = Vector3(0, 0, PI / 4.0)})
	fbox(fe, Vector3(0, dh + 0.57, 0.16), Vector3(0.07, 0.5, 0.03), "rune", {bev = 0.0})
	fbox(fe, Vector3(0, dh + 0.88, 0.16), Vector3(0.3, 0.07, 0.03), "rune", {bev = 0.0})
	# door steps up from the slope
	var ht := TD.height_at(x1 + 1.8, zc)
	if F - ht > 0.08:
		for k in 3:
			var top2 := lerpf(ht, F, (k + 1) / 3.0)
			box(0.55, top2 - ht + 0.6, wz1 - wz0 + 1.0, x1 + 1.65 - k * 0.55, ht - 0.6, zc, "b_ashlar", {g = ht})
		_ramp(Vector3(x1 + 1.95, ht, zc), Vector3(x1, F, zc), wz1 - wz0 + 1.0)
	# buttresses down the terrace on the long sides, slit windows between them
	for bx: float in [-46.2, -42.6, -39.4]:
		for zz3: float in [z0 - 0.4, z1 + 0.4]:
			box(0.75, F + Hw - 0.9 - base, 0.8, bx, base, zz3, dk, {collide = true, g = base})
			box(0.75, 0.8, 0.62, bx, F + Hw - 1.0, zz3 + (0.08 if zz3 < zc else -0.08), dk, {g = F, rx = 0.55 if zz3 > zc else -0.55})
	for wx: float in [-44.4, -41.0]:
		slit(frame(wx, F, z0, PI), 0.0, 2.6, 0.0, 1.3)
		slit(frame(wx, F, z1, 0.0), 0.0, 2.6, 0.0, 1.3)
	# roof, a finial over the door
	gable_roof(frame((x0 + x1) / 2.0, F, zc, 0.0), x1 - x0, z1 - z0, Hw, 3.1, 0.45, 0.3, 0.22, "b_slate", "b_wall_dark")
	cyl(0.22, 0.3, 0.9, x1 - 0.25, F + Hw + 2.85, zc, "b_ashlar", {seg = 10})
	cone(0.34, 1.0, x1 - 0.25, F + Hw + 3.75, zc, "b_ashlar", {seg = 10})
	# inside: tombs either side of the well, candles, cobwebs
	for zz4: float in [(z0 + th + wz0 - 0.32) / 2.0, (wz1 + 0.32 + z1 - th) / 2.0]:
		for tx: float in [-46.0, -42.4]:
			box(2.1, 0.75, 1.0, tx, F, zz4, "b_ashlar", {collide = true, g = F})
			box(2.3, 0.18, 1.15, tx, F + 0.75, zz4, dk, {g = F})
			box(1.5, 0.22, 0.5, tx, F + 0.93, zz4, "b_ashlar", {g = F})
			cyl(0.035, 0.04, 0.22, tx + 1.0, F + 0.93, zz4 + 0.4, "b_plaster", {seg = 6})
			cone(0.025, 0.07, tx + 1.0, F + 1.16, zz4 + 0.4, "fire", {seg = 5})
	_site_light(Vector3(-44.2, F + 1.6, z0 + 1.6), Color(1.0, 0.62, 0.3), 0.8, 5.0)
	_site_light(Vector3(-44.2, F + 1.6, z1 - 1.6), Color(1.0, 0.62, 0.3), 0.8, 5.0)
	for cz: float in [z0 + th, z1 - th]:
		for cx: float in [x0 + th, x1 - th]:
			var into := Vector3((x0 + x1) / 2.0 - cx, 0, zc - cz).normalized()
			_web(Transform3D(Basis.looking_at(into, Vector3.UP), Vector3(cx, F + Hw - 0.5, cz) + into * 0.45), 1.3)
	# the dark door at the foot of the stairs
	var dw := 1.9
	var dhh := minf(2.6, drop - 0.25)
	var fd := frame(wx0, B, zc, PI / 2.0)
	_void_door(fd * Transform3D(Basis(), Vector3(0, 0, 0.02)), dw, dhh, true)
	for sd2: float in [-1.0, 1.0]:
		fbox(fd, Vector3(sd2 * (dw / 2.0 + 0.2), 0, 0.12), Vector3(0.4, dhh - dw / 2.0, 0.26), "b_ashlar")
		# the iron gate stands open against the wall of the well
		for k in 5:
			cyl(0.022, 0.022, dhh - 0.3, lx - 0.2 - k * 0.17, B + 0.05, zc + sd2 * 1.2, "b_iron", {seg = 5})
		box(0.85, 0.06, 0.05, lx - 0.55, B + 0.35, zc + sd2 * 1.2, "b_iron", {g = B})
		box(0.85, 0.06, 0.05, lx - 0.55, B + dhh - 0.5, zc + sd2 * 1.2, "b_iron", {g = B})
	_arch_stones(fd, dhh - dw / 2.0, dw / 2.0, 0.3, 7, "b_ashlar", 0.12)
	_site_light(Vector3(wx0 + 1.0, B + 1.4, zc), Color(0.35, 1.0, 0.55), 1.1, 5.0)
	# torches either side of the front door
	for sd3: float in [-1.0, 1.0]:
		var tp := Vector3(x1 + 0.4, F + 2.5, zc + sd3 * 2.1)
		box(0.08, 0.5, 0.08, tp.x - 0.15, tp.y - 0.55, tp.z, "b_iron", {g = F, rz = -0.5})
		flames.append(tp)
	flames.append(Vector3(-44.5, F + 2.6, z0 + th + 0.3))
	box(0.08, 0.5, 0.08, -44.5, F + 2.05, z0 + th + 0.12, "b_iron", {g = F, rx = 0.5})
	dungeon_entrances["crypt"] = {pos = Vector3(lx - 0.7, B, zc), out = Vector3(x1 + 3.0, TD.height_at(x1 + 3.0, zc), zc), yaw = -PI / 2.0,
		name = "The Crypt", door = Vector3(x1, F + 1.5, zc)}


# ---- the spider caves
func _cave_mouth() -> void:
	var cx := 96.2
	var cz := -98.0
	var yaw := -PI / 2.0                       # local z points west, out of the hill
	var fb := Basis(Vector3.UP, yaw)
	var W := func(lx: float, y: float, lz: float) -> Vector3: return Vector3(cx, 0, cz) + fb * Vector3(lx, 0, lz) + Vector3(0, y, 0)
	var gy := func(lx: float, lz: float) -> float:
		var p: Vector3 = W.call(lx, 0.0, lz)
		return TD.height_at(p.x, p.z)
	# the throat: a thick, rough half tube of rock running into the hill
	var rings: Array = []
	var outer: Array = []
	var zs: Array = [2.6, 1.6, 0.6, -0.4, -1.4, -2.4, -3.4]
	var m := 14
	for lz: float in zs:
		var fy: float = minf(gy.call(0.0, lz), gy.call(-2.0, lz)) - 0.4
		var ring: Array = []
		var oring: Array = []
		for j in m + 1:
			var a := PI * float(j) / m
			var nz := TD.fbm(a * 2.3 + 11.0, lz * 0.6 + 3.0, 3) - 0.5
			var lip := 1.0 + (0.18 if lz > 2.0 else 0.0)
			var rw := (3.3 + nz * 1.4) * lip
			var rh := (5.0 + nz * 1.6) * lip
			var lp := Vector2(cos(a) * rw, sin(a) * rh)
			ring.append(W.call(lp.x, fy + lp.y, lz))
			var no := TD.fbm(a * 3.1 + 40.0, lz * 0.8, 3) - 0.5
			oring.append(W.call(lp.x * (1.0 + 0.45 + no * 0.3), fy + lp.y * (1.0 + 0.3 + no * 0.3) + 0.3, lz + (0.5 if lz > 2.0 else 0.0)))
		rings.append(ring)
		outer.append(oring)
	var axis_y: float = gy.call(0.0, 0.0) + 1.8
	for k in zs.size() - 1:
		for j in m:
			var a: Vector3 = rings[k][j]
			var b: Vector3 = rings[k][j + 1]
			var c: Vector3 = rings[k + 1][j + 1]
			var d: Vector3 = rings[k + 1][j]
			var mid := (a + b + c + d) / 4.0
			var ctr: Vector3 = W.call(0.0, axis_y, zs[k] * 0.5 + zs[k + 1] * 0.5)
			var nrm := (b - a).cross(d - a).normalized()
			if nrm.dot(ctr - mid) < 0.0:
				nrm = -nrm
			geo.new_piece()
			geo.ground = axis_y - 1.8
			geo.poly("b_rock", [a, b, c, d], nrm, Geo.tangent_for(nrm), 0.55)
			var oa: Vector3 = outer[k][j]
			var ob: Vector3 = outer[k][j + 1]
			var oc: Vector3 = outer[k + 1][j + 1]
			var od: Vector3 = outer[k + 1][j]
			var omid := (oa + ob + oc + od) / 4.0
			var onrm := (ob - oa).cross(od - oa).normalized()
			if onrm.dot(omid - ctr) < 0.0:
				onrm = -onrm
			geo.new_piece()
			geo.poly("b_rock", [oa, ob, oc, od], onrm, Geo.tangent_for(onrm))
	# the lip joins inner and outer surface
	var out_n := fb * Vector3(0, 0, 1)
	for j in m:
		geo.new_piece()
		geo.poly("b_rock", [rings[0][j], outer[0][j], outer[0][j + 1], rings[0][j + 1]], out_n, Geo.tangent_for(out_n))
	for sd: float in [-1.0, 1.0]:
		var wp: Vector3 = W.call(sd * 3.6, gy.call(sd * 3.0, -0.4) + 2.5, -0.4)
		_collide_box(Transform3D(fb, wp), Vector3(1.2, 5.0, 6.6))
	map_shapes.append({kind = "box", x = cx - 0.5, z = cz, hx = 3.5, hz = 4.5, yaw = 0.0, color = Color("5a5058")})
	# darkness deeper in: layers of black, a cold purple glow and a curtain of web
	var back_y: float = gy.call(0.0, -3.0) - 0.4
	_void_door(Transform3D(fb, W.call(0.0, back_y, -3.1)), 8.0, 7.0, false)
	_void_door(Transform3D(fb, W.call(0.0, back_y, -2.2)), 8.0, 7.0, false, 0.55)
	_void_door(Transform3D(fb, W.call(0.0, back_y, -1.3)), 8.0, 7.0, false, 0.3)
	_site_light(W.call(0.0, gy.call(0.0, -1.0) + 1.4, -1.0), Color(0.65, 0.42, 1.0), 0.9, 6.0)
	for sd2: float in [-1.0, 1.0]:
		var wc: Vector3 = W.call(sd2 * 2.4, gy.call(sd2 * 2.4, 2.0) + 3.7, 2.0)
		_web(Transform3D(fb * Basis(Vector3.UP, sd2 * 0.7) * Basis(Vector3.BACK, sd2 * 0.785), wc), 2.6)
	# boulders heaped on and around the mouth
	var heap := [[-5.2, 0.0, 2.2, 1.9], [5.0, 0.0, 1.6, 2.2], [-4.4, 3.8, 0.0, 1.8], [4.6, 3.4, -0.6, 2.0],
		[0.0, 6.1, 0.4, 2.4], [-2.6, 6.3, -1.8, 1.8], [2.8, 6.0, -2.2, 1.9], [-6.4, 0.0, -1.0, 1.6], [6.6, 0.0, -0.8, 1.5]]
	for i in heap.size():
		var hp: Array = heap[i]
		var bp: Vector3 = W.call(hp[0], 0.0, hp[2])
		var by: float = (TD.height_at(bp.x, bp.z) + hp[1] - 0.4) if hp[1] > 0.0 else TD.height_at(bp.x, bp.z) - 0.35
		if hp[1] > 0.0:
			by = gy.call(0.0, 0.0) + hp[1] - 0.6
		prop("boulder_01" if i % 3 != 1 else "namaqualand_boulder_02", Vector3(bp.x, by, bp.z), R(0.0, TAU), hp[3])
		if hp[1] == 0.0:
			_collide_cyl(Vector3(bp.x, by, bp.z), 1.1 * hp[3], 2.0 * hp[3])
	# an abandoned camp by the mouth: crates, a barrel, torches on stakes, bones
	var cp: Vector3 = W.call(-4.6, 0.0, 5.0)
	prop("wooden_crate_01", Vector3(cp.x, TD.height_at(cp.x, cp.z), cp.z), 0.4, 1.0, 0.6, 1.0)
	var cp2: Vector3 = W.call(-5.4, 0.0, 6.2)
	prop("barrel_01", Vector3(cp2.x, TD.height_at(cp2.x, cp2.z), cp2.z), 1.3, 1.0, 0.45, 1.2)
	_web(Transform3D(Basis(Vector3.UP, 0.4) * Basis(Vector3.RIGHT, -0.9), Vector3(cp.x, TD.height_at(cp.x, cp.z) + 1.05, cp.z)), 1.4)
	for sd3: float in [-1.0, 1.0]:
		var sp: Vector3 = W.call(sd3 * 3.4, 0.0, 4.0)
		var sg := TD.height_at(sp.x, sp.z)
		cyl(0.045, 0.06, 1.9, sp.x, sg - 0.2, sp.z, "b_timber", {seg = 6, rz = sd3 * 0.08})
		box(0.18, 0.28, 0.18, sp.x, sg + 1.55, sp.z, "b_iron", {g = sg})
		flames.append(Vector3(sp.x, sg + 1.95, sp.z))
	for i in 7:
		var bp2: Vector3 = W.call(R(-2.2, 2.2), 0.0, R(-0.8, 3.2))
		var bg := TD.height_at(bp2.x, bp2.z)
		box(R(0.35, 0.5), 0.06, 0.07, bp2.x, bg + 0.01, bp2.z, "b_plaster", {ry = R(0.0, TAU), g = bg})
	var e_lz := -0.6
	var ep: Vector3 = W.call(0.0, 0.0, e_lz)
	var op: Vector3 = W.call(0.0, 0.0, 6.5)
	dungeon_entrances["caves"] = {pos = Vector3(ep.x, gy.call(0.0, e_lz), ep.z), out = Vector3(op.x, TD.height_at(op.x, op.z), op.z), yaw = PI / 2.0,
		name = "The Spider Caves", door = W.call(0.0, gy.call(0.0, 1.0) + 2.0, 1.0)}


# ---- the sunken ruins
func _sunken_gate() -> void:
	var xc := -66.0
	var zp0 := 78.5                 # north edge of the plaza
	var zp1 := 86.0
	var hx := 7.0
	var hr := _h_range(xc - hx, xc + hx, zp0, zp1)
	var T := hr.y + 0.35
	var base := hr.x - 0.8
	var dk := "b_ashlar_dark"
	box(hx * 2.0, T - base, zp1 - zp0, xc, base, (zp0 + zp1) / 2.0, dk, {collide = true, g = base})
	map_shapes.append({kind = "box", x = xc, z = (zp0 + zp1) / 2.0 - 2.0, hx = hx, hz = (zp1 - zp0) / 2.0 + 2.0, yaw = 0.0, color = Color("5a6460")})
	# broken flagstones
	for i in 7:
		for k in 4:
			if rng.randf() < 0.12:
				continue
			var fx := xc - hx + (i + 0.5) * (hx * 2.0 / 7.0)
			var fz := zp0 + (k + 0.5) * ((zp1 - zp0) / 4.0)
			box(hx * 2.0 / 7.0 - 0.07, 0.12, (zp1 - zp0) / 4.0 - 0.07, fx, T - 0.07, fz, "b_ashlar", {g = T, ry = R(-0.03, 0.03), rx = R(-0.015, 0.015), rz = R(-0.015, 0.015)})
	# the stairs go down north to the water
	var sw := 3.2
	var zb := 74.2
	var land := _h_range(xc - 2.8, xc + 2.8, 72.4, zb)
	var Bt := maxf(land.y + 0.15, TD.WATER_Y + 0.55)
	var sbase := minf(land.x, _h_range(xc - sw / 2.0, xc + sw / 2.0, zb, zp0).x) - 1.0
	box(5.6, Bt - sbase, zb - 72.4, xc, sbase, (72.4 + zb) / 2.0, "b_ashlar", {collide = true, g = sbase})
	var n := maxi(6, ceili((T - Bt) / 0.24))
	for i in n:
		var za := lerpf(zb, zp0, float(i) / n)
		var zb2 := lerpf(zb, zp0, float(i + 1) / n)
		var top := Bt + (T - Bt) * (i + 0.5) / n
		box(sw, top - sbase, zb2 - za + 0.05, xc, sbase, (za + zb2) / 2.0, "b_ashlar", {g = sbase, bev = 0.035})
	_ramp(Vector3(xc, Bt, zb), Vector3(xc, T, zp0), sw)
	for sd: float in [-1.0, 1.0]:
		for k in 4:
			var za2 := lerpf(zb - 0.3, zp0, float(k) / 4.0)
			var zb3 := lerpf(zb - 0.3, zp0, float(k + 1) / 4.0)
			var tp := lerpf(Bt, T, float(k + 1) / 4.0) + 0.6
			box(0.6, tp - sbase, zb3 - za2 + 0.02, xc + sd * (sw / 2.0 + 0.3), sbase, (za2 + zb3) / 2.0, dk, {collide = true, g = sbase})
	# colonnade: some columns stand, most are broken, one lies across the plaza
	var cols := [[-71.4, 79.4, 5.4], [-68.6, 79.4, 1.6], [-63.4, 79.4, 3.1], [-60.6, 79.4, 5.4],
		[-71.4, 85.2, 5.4], [-68.6, 85.2, 5.4], [-66.0, 85.2, 2.2], [-63.4, 85.2, 0.9], [-60.6, 85.2, 5.4]]
	for c in cols:
		var cxp: float = c[0]
		var czp: float = c[1]
		var ch: float = c[2]
		box(1.0, 0.4, 1.0, cxp, T, czp, "b_ashlar", {collide = true, g = T})
		cyl(0.34, 0.39, ch, cxp, T + 0.4, czp, "b_ashlar", {seg = 14, collide = true})
		if ch > 5.0:
			box(0.95, 0.32, 0.95, cxp, T + 0.4 + ch, czp, "b_ashlar", {g = T})
		else:
			box(0.55, 0.3, 0.45, cxp + 0.08, T + 0.25 + ch, czp, "b_ashlar", {g = T, rz = 0.35, ry = R(0.0, TAU)})
	for pair in [[-71.4, -68.6, 85.2], [-71.4, -71.4, 79.4]]:
		if pair[0] != pair[1]:
			box(absf(pair[1] - pair[0]) + 1.0, 0.6, 0.85, (pair[0] + pair[1]) / 2.0, T + 0.4 + 5.4 + 0.32, pair[2], "b_ashlar", {g = T})
	for i in 3:
		cyl(0.36, 0.36, 1.25, -63.0 + i * 1.32, T - 0.04, 82.6 + i * 0.12, "b_ashlar", {seg = 14, rz = PI / 2.0, ry = 0.08})
	_collide_box(Transform3D(Basis(Vector3.UP, -0.09), Vector3(-61.7, T + 0.36, 82.7)), Vector3(3.9, 0.72, 0.72))
	# braziers at the head of the stairs
	for sd2: float in [-1.0, 1.0]:
		var bx := xc + sd2 * 2.6
		box(0.6, 1.0, 0.6, bx, T, zp0 + 0.6, "b_ashlar", {collide = true, g = T})
		cyl(0.42, 0.22, 0.32, bx, T + 1.0, zp0 + 0.6, "b_iron", {seg = 12})
		flames.append(Vector3(bx, T + 1.42, zp0 + 0.6))
	# the gate: two piers and a round arch standing in the shallows, black beyond
	var zg := 72.1
	var gb := minf(TD.height_at(xc, zg), TD.WATER_Y) - 1.5
	var spring := Bt + 2.7
	var hw := 1.6
	for sd4: float in [-1.0, 1.0]:
		box(1.2, spring - gb, 1.3, xc + sd4 * (hw + 0.6), gb, zg, "b_ashlar", {collide = true, g = gb})
		box(1.4, 0.25, 1.45, xc + sd4 * (hw + 0.6), spring - 0.05, zg, "b_ashlar", {g = gb})
		# broken wall running off either side into the lake
		var wx := xc + sd4 * (hw + 2.6)
		box(2.8, spring + 1.4 - gb, 0.9, wx, gb, zg, dk, {collide = true, g = gb})
		box(1.6, 0.9, 0.9, wx + sd4 * 0.4, spring + 1.4, zg, dk, {g = gb, rz = sd4 * 0.08})
		# the flooded hall goes on under the water
		for k in 4:
			var hz := zg - 1.6 - k * 2.4
			var top2 := spring + 1.0 - k * 1.1
			var wgb := TD.height_at(xc + sd4 * (hw + 1.0), hz) - 1.0
			if top2 > TD.WATER_Y + 0.2:
				box(0.9, top2 - wgb, 2.2, xc + sd4 * (hw + 1.0), wgb, hz, dk, {g = wgb, ry = R(-0.04, 0.04)})
	var fg := frame(xc, 0.0, zg, 0.0)
	_arch_stones(fg, spring, hw, 1.2, 11, "b_ashlar", 0.0)
	box(hw * 2.0 + 2.4, 0.9, 1.0, xc, spring + hw + 0.45, zg, dk, {g = gb})
	# carved keystone plaque with a faint glowing trident sigil
	box(0.62, 0.62, 0.06, xc, spring + hw + 0.12, zg + 0.62, dk, {g = gb, rz = PI / 4.0})
	box(0.06, 0.46, 0.03, xc, spring + hw + 0.2, zg + 0.67, "rune", {g = gb, bev = 0.0})
	box(0.3, 0.06, 0.03, xc, spring + hw + 0.46, zg + 0.67, "rune", {g = gb, bev = 0.0})
	for sd5: float in [-1.0, 1.0]:
		box(0.05, 0.16, 0.03, xc + sd5 * 0.125, spring + hw + 0.5, zg + 0.67, "rune", {g = gb, bev = 0.0})
	_void_door(Transform3D(Basis(), Vector3(xc, TD.WATER_Y - 0.4, zg + 0.1)), hw * 2.0, spring + hw - (TD.WATER_Y - 0.4), true)
	_site_light(Vector3(xc, Bt + 1.6, zg + 1.2), Color(0.3, 0.9, 1.0), 1.2, 6.5)
	dungeon_entrances["ruins"] = {pos = Vector3(xc, Bt, 73.3), out = Vector3(xc, T, 83.6), yaw = PI, name = "The Sunken Ruins",
		door = Vector3(xc, spring, zg)}
