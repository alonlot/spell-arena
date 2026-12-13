class_name TD
## The map data: a medieval valley with a castle on a plateau, a village, a river, a lake,
## woods, an old watchtower on a hill and mountains around the edge.
## Same layout and height function as the web version (public/js/terrain.js).

const MAP_HALF := 130.0
const PLAY_HALF := 112.0
const CELL := 1.0
const WATER_Y := -0.8

const CASTLE := {x = 0.0, z = -55.0, hw = 26.0, hd = 22.0, ground = 7.0}
## CTF: the second castle across the vale, south of the river. The same castle as CASTLE (same
## builder, same hw x hd layout) turned a quarter, so its gate faces west toward the road from the
## bridge (the river is not in the middle of the vale: a gate toward the north would sit next to the
## bridge; this way both flags are about as far from the bridge). yaw: the castle's turn (CASTLE: 0).
## On the ground it covers 2 * ex by 2 * ez. Its ground blends over `blend` m outside `margin` (smaller
## than CASTLE's 6 + 24 m, so the bridge, the river banks and the watchtower hill keep their height).
const CASTLE2 := {x = 21.0, z = 66.0, hw = 26.0, hd = 22.0, ground = 3.5, yaw = -PI / 2.0,
	ex = 22.0, ez = 26.0, margin = 3.0, blend = 14.0}
## The hunters' camp (it stood where CASTLE2 is now).
const CAMP := Vector2(-22, 74)
const VILLAGE := {x = 46.0, z = -12.0, r = 20.0, ground = 1.2}
const RUINS := {x = 60.0, z = 64.0, r = 9.0, top = 10.0}
const LAKE := {x = -62.0, z = 56.0, r = 19.0}
const BRIDGE_X := -4.0
const SHRINE := Vector2(-72, -38)
const WINDMILL := Vector2(82, -32)
const FORESTS := [
	{x = -72.0, z = -30.0, r = 36.0, name = "Whispering Woods"},
	{x = 5.0, z = 80.0, r = 32.0, name = "Southfold Forest"},
	{x = 86.0, z = -78.0, r = 26.0, name = "Thornwood"},
	{x = -88.0, z = 18.0, r = 22.0, name = ""},
	{x = 92.0, z = 40.0, r = 18.0, name = ""},
]
const LABELS := [
	{x = 0.0, z = -59.0, name = "Castle Greywatch"},
	{x = 46.0, z = -8.0, name = "Millbrook"},
	{x = 60.0, z = 64.0, name = "Old Watchtower"},
	{x = -62.0, z = 56.0, name = "Mirror Lake"},
	{x = -72.0, z = -30.0, name = "Whispering Woods"},
	{x = -16.0, z = 86.0, name = "Southfold Forest"},
	{x = 21.0, z = 62.0, name = "Castle Emberhold"},
	{x = 86.0, z = -78.0, name = "Thornwood"},
]
const ROADS := [
	[Vector2(0, -31), Vector2(0, -18), Vector2(-3, -4), Vector2(-4, 6), Vector2(-4, 32), Vector2(-12, 44), Vector2(-40, 46)],
	[Vector2(0, -18), Vector2(20, -16), Vector2(36, -13), Vector2(46, -12)],
	[Vector2(46, -12), Vector2(55, 0), Vector2(57, 22), Vector2(59, 40), Vector2(60, 54)],
	[Vector2(46, -12), Vector2(66, -22), Vector2(80, -30)],
	[Vector2(-3, -4), Vector2(-30, -14), Vector2(-55, -28), Vector2(-70, -36)],
]

static var N: int = int(round(MAP_HALF * 2.0 / CELL))
static var heights := PackedFloat32Array()


static func river_z(x: float) -> float:
	return 18.0 + 10.0 * sin(x * 0.035) + 4.0 * sin(x * 0.09 + 1.0)


static func bridge_z() -> float:
	return river_z(BRIDGE_X)


# ---------------------------------------------------------------- noise
static func _imul(a: int, b: int) -> int:
	return (a * b) & 0xFFFFFFFF


static func hash2(x: int, z: int) -> float:
	var h := _imul(x & 0xFFFFFFFF, 374761393) ^ _imul(z & 0xFFFFFFFF, 668265263)
	h = _imul(h ^ (h >> 13), 1274126177)
	h ^= h >> 16
	return float(h & 0xFFFFFFFF) / 4294967296.0


static func vnoise(x: float, z: float) -> float:
	var xi := floori(x)
	var zi := floori(z)
	var xf := x - xi
	var zf := z - zi
	var u := xf * xf * (3.0 - 2.0 * xf)
	var v := zf * zf * (3.0 - 2.0 * zf)
	var a := hash2(xi, zi)
	var b := hash2(xi + 1, zi)
	var c := hash2(xi, zi + 1)
	var d := hash2(xi + 1, zi + 1)
	return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v


static func fbm(x: float, z: float, oct: int = 4) -> float:
	var s := 0.0
	var a := 0.5
	var f := 1.0
	var n := 0.0
	for i in oct:
		s += a * vnoise(x * f + i * 17.3, z * f - i * 9.1)
		n += a
		a *= 0.5
		f *= 2.03
	return s / n


static func rand2(x: float, z: float) -> float:
	return hash2(floori(x * 7.31) + 1000, floori(z * 5.17) - 1000)


static func smooth(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func rect_dist(x: float, z: float, cx: float, cz: float, hw: float, hd: float) -> float:
	var dx := maxf(0.0, absf(x - cx) - hw)
	var dz := maxf(0.0, absf(z - cz) - hd)
	return sqrt(dx * dx + dz * dz)


static func seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var v := b - a
	var t := clampf((p - a).dot(v) / v.dot(v), 0.0, 1.0)
	return p.distance_to(a + v * t)


static func road_dist(x: float, z: float) -> float:
	var d := INF
	var p := Vector2(x, z)
	for r in ROADS:
		for i in range(r.size() - 1):
			d = minf(d, seg_dist(p, r[i], r[i + 1]))
	return d


static func lake_dist(x: float, z: float) -> float:
	var dx: float = x - LAKE.x
	var dz: float = z - LAKE.z
	var a := atan2(dz, dx)
	return sqrt(dx * dx + dz * dz) / (LAKE.r * (1.0 + 0.14 * sin(a * 3.0 + 1.0) + 0.08 * sin(a * 5.0)))


static func forest_mask(x: float, z: float) -> float:
	var m := 0.0
	for f in FORESTS:
		m = maxf(m, 1.0 - smooth(f.r * 0.55, f.r, Vector2(x - f.x, z - f.z).length()))
	var n := fbm(x * 0.035 + 40.0, z * 0.035 + 9.0, 3)
	if n > 0.6:
		m = maxf(m, minf(1.0, (n - 0.6) * 4.0))
	return m


# ---------------------------------------------------------------- height
static func raw_height(x: float, z: float) -> float:
	var h := 1.2 + fbm(x * 0.016 + 3.1, z * 0.016 - 7.3) * 9.0 - 2.5 + (fbm(x * 0.07, z * 0.07, 2) - 0.5) * 1.4
	# small detail so the 1 m grid is not flat
	h += (fbm(x * 0.25 + 7.0, z * 0.25 - 3.0, 2) - 0.5) * 0.35
	var d := maxf(absf(x), absf(z))
	if d > 92.0:
		h += pow((d - 92.0) / 38.0, 1.6) * 52.0 * (0.6 + 0.6 * fbm(x * 0.04 + 11.0, z * 0.04, 3))
		h += (fbm(x * 0.12, z * 0.12 + 30.0, 3) - 0.5) * 6.0 * smooth(92.0, 110.0, d)
	h = lerpf(CASTLE.ground, h, smooth(0.0, 24.0, rect_dist(x, z, CASTLE.x, CASTLE.z, CASTLE.hw + 6.0, CASTLE.hd + 6.0)))
	# CTF: the second castle's ground (only near it: everywhere else the height is exactly as before)
	var c2d := rect_dist(x, z, CASTLE2.x, CASTLE2.z, CASTLE2.ex + CASTLE2.margin, CASTLE2.ez + CASTLE2.margin)
	if c2d < CASTLE2.blend:
		h = lerpf(CASTLE2.ground, h, smooth(0.0, CASTLE2.blend, c2d))
	h = lerpf(VILLAGE.ground, h, smooth(VILLAGE.r * 0.7, VILLAGE.r + 12.0, Vector2(x - VILLAGE.x, z - VILLAGE.z).length()))
	h = maxf(h, 4.5 * (1.0 - smooth(5.0, 18.0, Vector2(x - WINDMILL.x, z - WINDMILL.y).length())))
	var rd := Vector2(x - RUINS.x, z - RUINS.z).length()
	h = maxf(h, RUINS.top * (1.0 - smooth(RUINS.r, RUINS.r + 24.0, rd)))
	# the watchtower hill stays outside the second castle's walls
	if rect_dist(x, z, CASTLE2.x, CASTLE2.z, CASTLE2.ex - 1.0, CASTLE2.ez - 1.0) <= 0.0:
		h = minf(h, CASTLE2.ground)
	var road := road_dist(x, z)
	if road < 5.0 and d < 92.0:
		h = lerpf(h, h * 0.92 + 0.1, 1.0 - smooth(1.0, 5.0, road))
	var bz := bridge_z()
	for s in [-1.0, 1.0]:
		var bd := Vector2(x - BRIDGE_X, z - (bz + s * 10.0)).length()
		h = lerpf(1.0, h, smooth(2.5, 9.0, bd))
	var dr := absf(z - river_z(x))
	h = minf(h, lerpf(-2.6, h, smooth(3.0, 10.0, dr)))
	h = minf(h, lerpf(-3.4, h, smooth(0.72, 1.35, lake_dist(x, z))))
	return h


static func build() -> void:
	if heights.size() > 0:
		return
	var n1 := N + 1
	heights.resize(n1 * n1)
	for iz in n1:
		for ix in n1:
			heights[iz * n1 + ix] = raw_height(-MAP_HALF + ix * CELL, -MAP_HALF + iz * CELL)


static func grid_height(ix: int, iz: int) -> float:
	return heights[iz * (N + 1) + ix]


## Same triangulation as the rendered mesh: diagonal from (ix+1,iz) to (ix,iz+1).
static func height_at(x: float, z: float) -> float:
	var fx := clampf((x + MAP_HALF) / CELL, 0.0, N - 1e-4)
	var fz := clampf((z + MAP_HALF) / CELL, 0.0, N - 1e-4)
	var ix := floori(fx)
	var iz := floori(fz)
	var u := fx - ix
	var v := fz - iz
	var h00 := grid_height(ix, iz)
	var h10 := grid_height(ix + 1, iz)
	var h01 := grid_height(ix, iz + 1)
	var h11 := grid_height(ix + 1, iz + 1)
	if u + v <= 1.0:
		return h00 + (h10 - h00) * u + (h01 - h00) * v
	return h11 + (h01 - h11) * (1.0 - u) + (h10 - h11) * (1.0 - v)


static func normal_at(x: float, z: float) -> Vector3:
	var e := 0.6
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-dx / (2.0 * e), 1.0, -dz / (2.0 * e)).normalized()


static func slope_at(x: float, z: float) -> float:
	return 1.0 - normal_at(x, z).y


static func in_play(x: float, z: float) -> bool:
	return absf(x) < PLAY_HALF and absf(z) < PLAY_HALF


# ---------------------------------------------------------------- castles (CTF)
## Both castles: [CASTLE, CASTLE2] (index = CTF team: 0 blue, 1 red).
static func castles() -> Array:
	return [CASTLE, CASTLE2]


## A castle's half size on the ground (x, z): its layout (hw, hd) turned by its yaw.
static func castle_ext(c: Dictionary) -> Vector2:
	return Vector2(float(c.get("ex", c.hw)), float(c.get("ez", c.hd)))


## Distance from (x, z) to a castle's footprint grown by `grow` m (0 inside).
static func castle_dist(c: Dictionary, x: float, z: float, grow := 0.0) -> float:
	var e := castle_ext(c)
	return rect_dist(x, z, c.x, c.z, e.x + grow, e.y + grow)


## Is (x, z) inside one of the castles (grown by `grow` m)?
static func in_castle(x: float, z: float, grow := 0.0) -> bool:
	return castle_dist(CASTLE, x, z, grow) <= 0.0 or castle_dist(CASTLE2, x, z, grow) <= 0.0


## The castle's layout space -> the world. The castle builder (structures.gd) and the CTF spots are
## written once, in CASTLE's own place (x = 0, z = -55, gate toward +z); this moves and turns them
## to castle c (identity for CASTLE).
static func castle_xf(c: Dictionary) -> Transform3D:
	var to := Transform3D(Basis(Vector3.UP, float(c.get("yaw", 0.0))), Vector3(c.x, c.ground, c.z))
	return to * Transform3D(Basis(), -Vector3(CASTLE.x, CASTLE.ground, CASTLE.z))
