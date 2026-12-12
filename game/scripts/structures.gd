class_name Structures
extends Node3D
## Castle, village, bridge, watchtower, shrine, windmill, dock, camp and farms.
## Primitives are merged per material and per site; colliders are added as simple shapes.

const FIELDS := [
	{x = 28.0, z = 4.0, w = 12.0, d = 8.0},
	{x = 66.0, z = -6.0, w = 10.0, d = 9.0},
]
const M := "res://assets/models/%s.glb"

var rng := RandomNumberGenerator.new()
var pickup_spots: Array = []     # {type, pos}
var dummy_spots: Array = []      # Vector3
var flames: Array = []           # Vector3
var map_shapes: Array = []       # {kind, x, z, hx, hz, yaw, r, color}
var animated: Array = []         # Callable(t)
var spawn_points := {}
var _batches := {}               # material name -> SurfaceTool
var _site: Node3D
var _body: StaticBody3D
var time := 0.0


static func blocked(x: float, z: float, margin := 0.0) -> bool:
	var c := TD.CASTLE
	if TD.rect_dist(x, z, c.x, c.z, c.hw + 6.0 + margin, c.hd + 8.0 + margin) < 1.0:
		return true
	if Vector2(x - TD.VILLAGE.x, z - TD.VILLAGE.z).length() < TD.VILLAGE.r + 2.0 + margin:
		return true
	if Vector2(x - TD.RUINS.x, z - TD.RUINS.z).length() < 12.0 + margin:
		return true
	if Vector2(x, z).distance_to(TD.SHRINE) < 8.5 + margin:
		return true
	if Vector2(x, z).distance_to(TD.WINDMILL) < 7.0 + margin:
		return true
	if Vector2(x - 14.0, z - 70.0).length() < 7.0 + margin:
		return true
	if absf(x - TD.BRIDGE_X) < 5.0 + margin and absf(z - TD.bridge_z()) < 14.0:
		return true
	for f in FIELDS:
		if TD.rect_dist(x, z, f.x, f.z, f.w / 2.0 + 2.0, f.d / 2.0 + 2.0) < 0.5:
			return true
	return false


func build() -> void:
	rng.seed = 1337
	_begin("Castle"); _castle(); _end()
	_begin("Village"); _village(); _end()
	_begin("Bridge"); _bridge(); _end()
	_begin("Ruins"); _ruins(); _end()
	_begin("Shrine"); _shrine(); _end()
	_begin("Windmill"); _windmill(); _end()
	_begin("Dock"); _dock(); _end()
	_begin("Camp"); _camp(); _end()
	_begin("Farm"); _farm(); _end()
	for f in flames:
		add_child(Fx.torch(f))
	var c := TD.CASTLE
	spawn_points = {
		"castle": Vector3(c.x, c.ground, c.z + 12.0),
		"village": Vector3(TD.VILLAGE.x - 4.0, 0, TD.VILLAGE.z + 6.0),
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
func _begin(name: String) -> void:
	_site = Node3D.new()
	_site.name = name
	add_child(_site)
	_body = StaticBody3D.new()
	_body.name = "Colliders"
	_site.add_child(_body)
	_batches = {}


func _end() -> void:
	for mat_name in _batches:
		var st: SurfaceTool = _batches[mat_name]
		st.generate_tangents()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = Mats.get_mat(mat_name)
		mi.name = mat_name
		_site.add_child(mi)
	_batches = {}


func _add(mesh: Mesh, mat: String, xf: Transform3D) -> void:
	if not _batches.has(mat):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_batches[mat] = st
	(_batches[mat] as SurfaceTool).append_from(mesh, 0, xf)


func _xf(x: float, y: float, z: float, ry := 0.0, rx := 0.0, rz := 0.0) -> Transform3D:
	var b := Basis.from_euler(Vector3(rx, ry, rz), EULER_ORDER_YXZ)
	return Transform3D(b, Vector3(x, y, z))


## Box with its bottom at y. o: ry, rx, rz, collide, y0, y1, map (color)
func box(w: float, h: float, d: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	var bm := BoxMesh.new()
	bm.size = Vector3(w, h, d)
	var ry: float = o.get("ry", 0.0)
	_add(bm, mat, _xf(x, y + h / 2.0, z, ry, o.get("rx", 0.0), o.get("rz", 0.0)))
	if o.get("collide", false):
		var y0: float = o.get("y0", y)
		var y1: float = o.get("y1", y + h)
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(w, y1 - y0, d)
		cs.shape = sh
		cs.transform = _xf(x, (y0 + y1) / 2.0, z, ry, o.get("rx", 0.0), o.get("rz", 0.0))
		_body.add_child(cs)
	if o.has("map"):
		map_shapes.append({kind = "box", x = x, z = z, hx = w / 2.0, hz = d / 2.0, yaw = ry, color = o.map})


func cyl(rt: float, rb: float, h: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = rt
	cm.bottom_radius = rb
	cm.height = h
	cm.radial_segments = o.get("seg", 16)
	cm.rings = 1
	cm.cap_top = rt > 0.0
	_add(cm, mat, _xf(x, y + h / 2.0, z, o.get("ry", 0.0), o.get("rx", 0.0), o.get("rz", 0.0)))
	if o.get("collide", false):
		var y0: float = o.get("y0", y)
		var y1: float = o.get("y1", y + h)
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = maxf(rt, rb)
		sh.height = y1 - y0
		cs.shape = sh
		cs.position = Vector3(x, (y0 + y1) / 2.0, z)
		_body.add_child(cs)
	if o.has("map"):
		map_shapes.append({kind = "cyl", x = x, z = z, r = maxf(rt, rb), color = o.map})


func cone(r: float, h: float, x: float, y: float, z: float, mat: String, o := {}) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = 0.0
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = o.get("seg", 16)
	cm.rings = 2
	cm.cap_top = false
	_add(cm, mat, _xf(x, y + h / 2.0, z, o.get("ry", 0.0)))


## Gable roof: prism with the ridge along local Z.
func prism(w: float, h: float, d: float, x: float, y: float, z: float, mat: String, ry := 0.0) -> void:
	var pm := PrismMesh.new()
	pm.size = Vector3(w, h, d)
	_add(pm, mat, _xf(x, y + h / 2.0, z, ry))


func local(cx: float, cz: float, yaw: float, lx: float, lz: float) -> Vector2:
	var c := cos(yaw)
	var s := sin(yaw)
	return Vector2(cx + c * lx + s * lz, cz - s * lx + c * lz)


func prop(file: String, pos: Vector3, ry := 0.0, s := 1.0, collide_r := 0.0, collide_h := 1.0) -> Node3D:
	var n := Mats.model(M % file)
	n.position = pos
	n.rotation.y = ry
	n.scale = Vector3.ONE * s
	_site.add_child(n)
	if collide_r > 0.0:
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = collide_r
		sh.height = collide_h
		cs.shape = sh
		cs.position = pos + Vector3(0, collide_h / 2.0, 0)
		_body.add_child(cs)
	return n


func R(a: float, b: float) -> float:
	return rng.randf_range(a, b)


# ---------------------------------------------------------------- castle
func _castle() -> void:
	var cx: float = TD.CASTLE.x
	var cz: float = TD.CASTLE.z
	var hw: float = TD.CASTLE.hw
	var hd: float = TD.CASTLE.hd
	var G: float = TD.CASTLE.ground
	var wall_h := 7.5
	var th := 2.6

	var wall := func(x1: float, z1: float, x2: float, z2: float) -> void:
		var dx := x2 - x1
		var dz := z2 - z1
		var len := sqrt(dx * dx + dz * dz)
		var yaw := atan2(-dz, dx)
		var mx := (x1 + x2) / 2.0
		var mz := (z1 + z2) / 2.0
		box(len, wall_h + 3.0, th, mx, G - 3.0, mz, "stone", {ry = yaw, collide = true, map = Color("9a958c")})
		box(len, 1.4, th + 0.5, mx, G - 0.4, mz, "stone_dark", {ry = yaw})
		box(len, 0.35, th + 0.3, mx, G + wall_h - 1.2, mz, "stone_block", {ry = yaw})
		var lzx := sin(yaw)
		var lzz := cos(yaw)
		var out := 1.0 if (mx - cx) * lzx + (mz - cz) * lzz > 0.0 else -1.0
		var n := floori(len / 2.1)
		for i in n:
			var t := -len / 2.0 + (i + 0.5) * (len / n)
			var px := mx + cos(yaw) * t + lzx * out * (th / 2.0 - 0.3)
			var pz := mz - sin(yaw) * t + lzz * out * (th / 2.0 - 0.3)
			box(1.15, 1.25, 0.6, px, G + wall_h, pz, "stone_block", {ry = yaw, collide = true})
			if i % 2 == 0:
				box(0.18, 1.2, 0.1, mx + cos(yaw) * t + lzx * out * (th / 2.0 + 0.01), G + 3.5, mz - sin(yaw) * t + lzz * out * (th / 2.0 + 0.01), "visor_dark", {ry = yaw})

	var tower := func(x: float, z: float, r: float, h: float, roof: bool, roof_mat: String) -> void:
		cyl(r, r, h + 3.0, x, G - 3.0, z, "stone", {collide = true, seg = 24, map = Color("8f8a82")})
		cyl(r + 0.35, r + 0.45, 1.6, x, G - 0.5, z, "stone_dark", {seg = 24})
		cyl(r + 0.3, r + 0.3, 0.5, x, G + h - 0.5, z, "stone_block", {seg = 24})
		var n := 12
		for i in n:
			var a := float(i) / n * TAU
			box(1.0, 1.2, 0.6, x + cos(a) * (r - 0.1), G + h, z + sin(a) * (r - 0.1), "stone_block", {ry = -a + PI / 2.0})
			if i % 3 == 0:
				box(0.18, 1.3, 0.12, x + cos(a) * (r + 0.02), G + h * 0.55, z + sin(a) * (r + 0.02), "visor_dark", {ry = -a + PI / 2.0})
		if roof:
			cone(r + 0.9, r * 2.4, x, G + h + 0.2, z, roof_mat, {seg = 24})
			cyl(0.06, 0.06, 2.2, x, G + h + r * 2.4, z, "iron", {seg = 6})
			add_child(Fx.banner(Vector3(x + 0.05, G + h + r * 2.4 + 1.0, z), 1.4, 0.8, "banner"))

	wall.call(cx - hw, cz - hd, cx + hw, cz - hd)
	wall.call(cx + hw, cz - hd, cx + hw, cz + hd)
	wall.call(cx - hw, cz + hd, cx - hw, cz - hd)
	wall.call(cx - hw, cz + hd, cx - 5.5, cz + hd)
	wall.call(cx + 5.5, cz + hd, cx + hw, cz + hd)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			tower.call(cx + sx * hw, cz + sz * hd, 4.2, 14.0, true, "slate_roof" if sz < 0.0 else "red_roof")
	tower.call(cx - hw, cz, 3.2, 11.5, false, "")
	tower.call(cx + hw, cz, 3.2, 11.5, false, "")
	tower.call(cx, cz - hd, 3.4, 12.0, true, "slate_roof")
	# gatehouse
	for sx: float in [-1.0, 1.0]:
		tower.call(cx + sx * 5.6, cz + hd + 0.6, 3.1, 12.0, true, "red_roof")
	box(9.0, wall_h + 1.8 - 4.8, th + 1.2, cx, G + 4.8, cz + hd, "stone", {collide = true, y0 = G + 4.8})
	box(9.4, 0.5, th + 1.5, cx, G + wall_h + 1.6, cz + hd, "stone_block")
	box(5.2, 0.6, th + 1.0, cx, G + 4.4, cz + hd, "stone_block")
	for i in range(-3, 4):
		box(0.14, 1.3, 0.14, cx + i * 0.7, G + 3.5, cz + hd + 0.5, "iron")
	box(5.0, 0.14, 0.14, cx, G + 4.1, cz + hd + 0.5, "iron")
	box(5.0, 0.14, 0.14, cx, G + 3.7, cz + hd + 0.5, "iron")
	for sx: float in [-1.0, 1.0]:
		box(0.25, 0.9, 0.25, cx + sx * 3.1, G + 3.2, cz + hd + th / 2.0 + 0.6, "timber")
		flames.append(Vector3(cx + sx * 3.1, G + 4.3, cz + hd + th / 2.0 + 0.6))
		add_child(Fx.banner(Vector3(cx + sx * 5.6, G + 10.0, cz + hd + 3.75), 1.4, 4.5, "banner", true))
	# courtyard
	box(hw * 2.0 - 3.0, 0.2, hd * 2.0 - 3.0, cx, G - 0.15, cz, "cobble")
	# stairs up to the wall-walk on both sides
	for sx: float in [-1.0, 1.0]:
		var x := cx + sx * (hw - th / 2.0 - 1.15)
		for i in 18:
			var top := G + 0.43 * (i + 1)
			var z := cz + hd - 4.0 - i * 0.9
			box(2.2, top - G + 0.5, 0.9, x, G - 0.5, z, "stone_dark", {collide = true})
	# keep
	var kx := cx
	var kz := cz - 7.0
	var kw := 15.0
	var kd := 13.0
	var kh := 15.0
	box(kw, kh + 1.0, kd, kx, G - 1.0, kz, "stone_block", {collide = true, map = Color("7a756e")})
	box(kw + 0.8, 1.4, kd + 0.8, kx, G - 0.4, kz, "stone_dark")
	box(kw + 0.5, 0.5, kd + 0.5, kx, G + kh - 0.3, kz, "stone")
	# hipped roof: a 4-sided cone
	cone(kw * 0.78, 8.0, kx, G + kh + 0.2, kz, "slate_roof", {seg = 4, ry = PI / 4.0})
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var tx: float = kx + sx * kw / 2.0
			var tz: float = kz + sz * kd / 2.0
			cyl(1.9, 1.9, kh + 5.0, tx, G - 1.0, tz, "stone", {collide = true, seg = 20})
			cone(2.5, 5.0, tx, G + kh + 4.0, tz, "red_roof", {seg = 20})
			cyl(0.05, 0.05, 1.6, tx, G + kh + 8.6, tz, "iron", {seg = 6})
	for row in 3:
		for i in range(-2, 3):
			if row == 0 and absi(i) < 1:
				continue
			for side: float in [-1.0, 1.0]:
				box(0.7, 1.3, 0.1, kx + i * 2.6, G + 4.0 + row * 3.6, kz + side * (kd / 2.0 + 0.02), "window")
				box(0.9, 0.15, 0.25, kx + i * 2.6, G + 3.9 + row * 3.6, kz + side * (kd / 2.0 + 0.08), "stone_block")
	# keep door: a real door model
	prop("large_castle_door", Vector3(kx, G, kz + kd / 2.0 + 0.05), 0.0, 1.1)
	box(3.8, 0.6, 0.6, kx, G + 3.3, kz + kd / 2.0 + 0.2, "stone_dark")
	for sx: float in [-1.0, 1.0]:
		add_child(Fx.banner(Vector3(kx + sx * 4.2, G + 11.5, kz + kd / 2.0 + 0.12), 1.6, 6.0, "banner", true))
		flames.append(Vector3(kx + sx * 2.0, G + 2.8, kz + kd / 2.0 + 0.5))
		box(0.2, 0.6, 0.3, kx + sx * 2.0, G + 2.2, kz + kd / 2.0 + 0.2, "iron")
	for i in 3:
		box(5.0 - i * 0.6, 0.3, 1.0, kx, G + i * 0.3 - 0.1, kz + kd / 2.0 + 1.5 - i * 0.4, "stone_dark", {collide = true})
	# armory lean-to with weapon racks
	var ax := cx + hw - th / 2.0 - 3.2
	var az := cz + 6.0
	for dz: float in [-5.0, 5.0]:
		box(0.35, 3.4, 0.35, ax - 2.2, G, az + dz, "timber", {collide = true})
	box(5.2, 0.25, 11.5, ax - 0.4, G + 3.6, az, "red_roof", {rz = -0.28})
	for dz: float in [-3.5, 0.0, 3.5]:
		box(0.15, 1.6, 2.0, ax + 0.4, G, az + dz, "timber")
		box(0.4, 0.15, 2.2, ax + 0.2, G + 1.5, az + dz, "timber")
	prop("kite_shield", Vector3(ax + 0.55, G + 1.2, az - 1.5), -PI / 2.0)
	prop("kite_shield", Vector3(ax + 0.55, G + 1.2, az + 1.8), -PI / 2.0)
	pickup_spots.append({type = "sword", pos = Vector3(ax - 1.2, G, az - 2.0)})
	pickup_spots.append({type = "hammer", pos = Vector3(ax - 1.2, G, az + 2.0)})
	# training yard
	var tx2 := cx - 13.0
	var tz2 := cz + 9.0
	for p in [[tx2, tz2], [tx2 + 4.0, tz2 + 3.0], [tx2 - 3.0, tz2 + 5.0], [tx2 + 1.0, tz2 - 3.0]]:
		dummy_spots.append(Vector3(p[0], G, p[1]))
	for i in 3:
		var x := cx - 20.0 + i * 4.0
		var z := cz - 3.0
		box(0.15, 1.6, 0.15, x, G, z + 0.3, "timber")
		cyl(0.9, 0.9, 0.25, x, G + 1.4, z, "hay", {rx = PI / 2.0, seg = 20})
		cyl(0.45, 0.45, 0.27, x, G + 1.4, z, "banner", {rx = PI / 2.0, seg = 20})
	for i in 6:
		box(0.15, 1.1, 0.15, tx2 - 7.0 + i * 2.6, G, tz2 + 9.0, "timber")
		if i < 5:
			box(2.6, 0.12, 0.1, tx2 - 5.7 + i * 2.6, G + 0.85, tz2 + 9.0, "timber")
	# well
	_well(cx + 9.0, G, cz + 14.0, "red_roof")
	_props(cx + 15.0, cz + 15.0, 6)
	_props(cx - 17.0, cz - 12.0, 5)
	_props(cx + 17.0, cz - 13.0, 4)


func _well(x: float, g: float, z: float, roof: String) -> void:
	cyl(1.3, 1.35, 1.0, x, g, z, "stone_dark", {collide = true, seg = 20})
	cyl(1.05, 1.05, 0.05, x, g + 0.85, z, "water_well", {seg = 20})
	for s: float in [-1.0, 1.0]:
		box(0.18, 2.4, 0.18, x + s * 1.1, g + 1.0, z, "timber")
	box(2.4, 0.12, 0.12, x, g + 3.0, z, "timber")
	cone(1.8, 1.1, x, g + 3.3, z, roof, {seg = 4, ry = PI / 4.0})


func _props(x0: float, z0: float, n: int) -> void:
	for i in n:
		var x := x0 + R(-3.0, 3.0)
		var z := z0 + R(-2.5, 2.5)
		var g := TD.height_at(x, z)
		var kind := rng.randf()
		if kind < 0.35:
			var s := R(0.8, 1.1)
			var ry := R(0.0, PI)
			box(s, s, s, x, g, z, "planks", {ry = ry, collide = true})
		elif kind < 0.8:
			prop("barrel_01", Vector3(x, g, z), R(0.0, TAU), R(1.1, 1.3), 0.35, 1.0)
		else:
			box(1.6, 0.9, 1.0, x, g, z, "hay", {ry = R(0.0, PI), collide = true})


# ---------------------------------------------------------------- village
func _house(x: float, z: float, w: float, d: float, h: float, yaw: float, roof: String, o := {}) -> float:
	var g := minf(minf(TD.height_at(x - w / 2.0, z - d / 2.0), TD.height_at(x + w / 2.0, z + d / 2.0)),
		minf(TD.height_at(x + w / 2.0, z - d / 2.0), TD.height_at(x - w / 2.0, z + d / 2.0)))
	box(w + 0.4, 1.5, d + 0.4, x, g - 0.8, z, "stone_dark", {ry = yaw})
	box(w, h, d, x, g, z, o.get("wall", "plaster"), {ry = yaw, collide = true, map = Color("c8b89a")})
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var p := local(x, z, yaw, sx * (w / 2.0), sz * (d / 2.0))
			box(0.3, h, 0.3, p.x, g, p.y, "timber", {ry = yaw})
	for sz: float in [-1.0, 1.0]:
		var p := local(x, z, yaw, 0.0, sz * (d / 2.0 + 0.03))
		box(w, 0.25, 0.1, p.x, g + h * 0.5, p.y, "timber", {ry = yaw})
		box(w, 0.25, 0.1, p.x, g + h - 0.25, p.y, "timber", {ry = yaw})
		for sx: float in [-0.25, 0.25]:
			var q := local(x, z, yaw, sx * w, sz * (d / 2.0 + 0.03))
			box(0.22, h * 0.5, 0.1, q.x, g + h * 0.5, q.y, "timber", {ry = yaw})
			# diagonal braces
			box(0.16, h * 0.62, 0.08, q.x + cos(yaw) * sx * 0.9, g + h * 0.5, q.y - sin(yaw) * sx * 0.9, "timber", {ry = yaw, rz = 0.75 * signf(sx)})
	for sx: float in [-1.0, 1.0]:
		var p := local(x, z, yaw, sx * (w / 2.0 + 0.03), 0.0)
		box(0.1, 0.25, d, p.x, g + h * 0.5, p.y, "timber", {ry = yaw})
	# roof with overhang plus gable ends
	prism(w + 1.2, h * 0.75, d + 1.4, x, g + h, z, roof, yaw + PI / 2.0)
	var ch := local(x, z, yaw, w * 0.3, -d * 0.15)
	box(0.8, h * 0.75 + 1.2, 0.8, ch.x, g + h, ch.y, "stone_dark", {ry = yaw})
	var door_x: float = o.get("door_x", 0.0)
	var dp := local(x, z, yaw, door_x, d / 2.0 + 0.05)
	box(1.2, 2.1, 0.12, dp.x, g, dp.y, "planks", {ry = yaw})
	box(1.5, 0.2, 0.2, dp.x, g + 2.1, dp.y, "timber", {ry = yaw})
	for sx: float in [-0.32, 0.32]:
		if absf(sx * w - door_x) < 1.0:
			continue
		var wp := local(x, z, yaw, sx * w, d / 2.0 + 0.06)
		box(0.75, 0.75, 0.08, wp.x, g + 1.2, wp.y, "window", {ry = yaw})
		box(0.95, 0.12, 0.2, wp.x, g + 1.12, wp.y, "timber", {ry = yaw})
	for sz: float in [-1.0, 1.0]:
		var wp := local(x, z, yaw, sz * (w / 2.0 + 0.06), 0.0)
		box(0.08, 0.7, 0.7, wp.x, g + h * 0.62, wp.y, "window", {ry = yaw})
	# a lantern by the door
	var lp := local(x, z, yaw, door_x + 1.0, d / 2.0 + 0.25)
	prop("lantern_01", Vector3(lp.x, g + 2.0, lp.y), yaw, 1.6)
	add_child(Fx.lamp(Vector3(lp.x, g + 2.25, lp.y)))
	return g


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
			_house(x, z, R(5.5, 7.5), R(4.5, 5.5), R(3.2, 4.2), yaw, roofs[i])
			continue
		# blacksmith with an open forge
		_house(x, z, 6.0, 5.0, 3.6, yaw, "slate_roof", {wall = "stone_block", door_x = -1.5})
		var f := local(x, z, yaw, 1.6, 4.2)
		var g := TD.height_at(f.x, f.y)
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				var p := local(f.x, f.y, yaw, sx * 1.8, sz * 1.4)
				box(0.25, 2.8, 0.25, p.x, g, p.y, "timber", {ry = yaw, collide = true})
		prism(4.4, 1.2, 3.6, f.x, g + 2.8, f.y, "slate_roof", yaw)
		var o := local(f.x, f.y, yaw, -0.8, -0.4)
		box(1.4, 1.0, 1.2, o.x, g, o.y, "stone_dark", {ry = yaw, collide = true})
		box(1.0, 0.1, 0.8, o.x, g + 1.0, o.y, "fire", {ry = yaw})
		flames.append(Vector3(o.x, g + 1.1, o.y))
		var nv := local(f.x, f.y, yaw, 1.0, 0.3)
		box(0.9, 0.5, 0.35, nv.x, g + 0.6, nv.y, "iron", {ry = yaw})
		box(0.4, 0.6, 0.3, nv.x, g, nv.y, "timber", {ry = yaw, collide = true})
		var pp := local(f.x, f.y, yaw, 0.6, 2.8)
		pickup_spots.append({type = "axe", pos = Vector3(pp.x, TD.height_at(pp.x, pp.y), pp.y)})
	var g0 := TD.height_at(vx, vz)
	_well(vx, g0, vz, "thatch")
	var cloths := [["banner", "plaster"], ["banner_blue", "plaster"], ["banner", "banner_blue"]]
	var stalls := [[-6.0, 3.0, 0.4], [5.0, 5.0, -0.5], [0.0, -7.0, 0.1]]
	for i in stalls.size():
		var x: float = vx + stalls[i][0]
		var z: float = vz + stalls[i][1]
		var yaw: float = stalls[i][2]
		var gg := TD.height_at(x, z)
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				var p := local(x, z, yaw, sx * 1.4, sz * 0.9)
				box(0.14, 2.3, 0.14, p.x, gg, p.y, "timber", {ry = yaw})
		for k in 4:
			var p := local(x, z, yaw, -1.05 + k * 0.7, 0.0)
			box(0.7, 0.06, 2.3, p.x, gg + 2.3, p.y, cloths[i][k % 2], {ry = yaw, rx = 0.15})
		prop("woodentable_01", Vector3(x, gg, z), yaw, 1.2, 1.0, 0.9)
		for k in 3:
			var p := local(x, z, yaw, -0.6 + k * 0.6, 0.0)
			prop("barrel_01", Vector3(p.x, gg + 0.66, p.y), R(0.0, TAU), 0.45)
	prop("painted_wooden_bench", Vector3(vx + 3.0, g0, vz + 2.5), 0.6, 1.0)
	prop("painted_wooden_bench", Vector3(vx - 2.5, g0, vz - 3.0), 2.4, 1.0)
	_props(vx - 8.0, vz - 4.0, 5)
	_props(vx + 8.0, vz + 6.0, 4)
	# cart
	var cx := vx + 9.0
	var cz := vz - 3.0
	var cg := TD.height_at(cx, cz)
	box(2.6, 0.5, 1.5, cx, cg + 0.6, cz, "planks", {collide = true, ry = 0.3, y0 = cg})
	for s: float in [-1.0, 1.0]:
		var wp := local(cx, cz, 0.3, s * 0.8, 0.85)
		cyl(0.55, 0.55, 0.12, wp.x, cg + 0.55, wp.y, "timber", {rx = PI / 2.0, ry = 0.3, seg = 14})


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
	# stepping stones on the ford toward the watchtower
	for i in 9:
		var fx := 57.5 + R(-0.5, 0.5)
		var fz := TD.river_z(57.5) - 7.0 + i * 1.7
		if TD.height_at(fx, fz) > TD.WATER_Y + 0.2:
			continue
		cyl(0.7, 0.85, 3.0, fx, -3.2, fz, "stone_dark", {seg = 10, collide = true, y1 = TD.WATER_Y + 0.45})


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
	cone(3.2, 3.6, x, g + 9.0, z, "thatch", {seg = 8})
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
	var x := 14.0
	var z := 70.0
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
	for i in 4:
		box(1.2, 0.2, 0.25, x, g + 0.05, z, "timber", {ry = float(i) / 4.0 * PI})
	for i in 8:
		var a := float(i) / 8.0 * TAU
		box(0.4, 0.3, 0.4, x + cos(a) * 0.9, g, z + sin(a) * 0.9, "stone_dark", {ry = a})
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
