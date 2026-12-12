class_name DungeonGen
extends RefCounted
## Seeded layout of one dungeon (pure data, no nodes). Host and clients run it with the same
## seed and get the same dungeon.
##
## Rooms sit on a coarse grid (N x N cells of S meters). A random walk lays the main path from
## the entrance hall to the boss arena; side rooms (a treasure room, sometimes a secret room
## behind a loose wall) hang off it. Each room takes the cross axis of its parent, so the doors
## of two linked rooms always face each other and the corridor between them is straight; it
## climbs or falls with stairs when the floors differ. Room shapes depend on the theme:
## halls, octagons, rotundas and crosses for the crypt and the ruins, noisy blobs for caves.
## Doors are cut into the flat edges that every shape has on its four axes.

const S := 40.0
const N := 5
const DOOR_W := 3.2
const SPRING := 2.6
const DOOR_TOP := 4.2          # SPRING + DOOR_W / 2: the crown of the arched doors and corridors
const RAMP_SLOPE := 0.55       # rise per meter of the corridor stairs (about 29 deg)
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var theme := "crypt"
var origin := Vector3.ZERO
var seed_v := 1
var rng := RandomNumberGenerator.new()
var noise := FastNoiseLite.new()
var rooms: Array = []          # see _room()
var cors: Array = []           # {id, a, b, dir: Vector3, p0, p1, len, ramp: [t0, t1], dy, secret, exit}
var traps: Array = []          # {id, kind, p, dir, side, room, cor, period, phase, arena}
var by_cell := {}              # Vector2i -> room id
var boss_room := -1
var start_room := -1


static func make(theme_name: String, seed_value: int, org: Vector3) -> DungeonGen:
	var g := DungeonGen.new()
	g.theme = theme_name
	g.origin = org
	g.seed_v = seed_value
	g.rng.seed = seed_value
	g.noise.seed = seed_value
	g.noise.frequency = 0.18
	g.noise.fractal_octaves = 2
	g._generate()
	return g


# ---------------------------------------------------------------- helpers
func R(a: float, b: float) -> float:
	return rng.randf_range(a, b)


func pick(a: Array):
	return a[rng.randi() % a.size()]


func cell_center(c: Vector2i) -> Vector2:
	return Vector2(origin.x + (c.x - (N - 1) / 2.0) * S, origin.z + (c.y - (N - 1) / 2.0) * S)


static func v2(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


func room_at(p: Vector3, margin := 0.0) -> int:
	for r in rooms:
		if p.y < r.c.y - 1.5 or p.y > r.c.y + r.H + 1.0:
			continue
		if Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), r.poly):
			return r.id
		if margin > 0.0 and absf(p.x - r.c.x) < r.ext.x + margin and absf(p.z - r.c.z) < r.ext.y + margin:
			if _poly_dist(r.poly, Vector2(p.x, p.z)) < margin:
				return r.id
	return -1


static func _poly_dist(poly: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best


# ---------------------------------------------------------------- layout
func _generate() -> void:
	var path := _walk()
	var main_len := path.size()
	# kinds along the main path
	var kinds := ["start"]
	var mids: Array = []
	for i in range(1, main_len - 1):
		mids.append("combat")
	if mids.size() >= 2:
		mids[rng.randi_range(1, mids.size() - 1)] = "elite"
	if mids.size() >= 3:
		var k := rng.randi_range(0, mids.size() - 1)
		while mids[k] != "combat":
			k = (k + 1) % mids.size()
		mids[k] = "ambush"
	kinds.append_array(mids)
	kinds.append("boss")
	var prev := -1
	for i in main_len:
		var r := _room(path[i], kinds[i], i, prev)
		prev = r.id
	start_room = 0
	boss_room = rooms.size() - 1
	# side rooms: a treasure room, sometimes a secret room behind a loose wall
	var side_kinds := ["treasure"]
	if rng.randf() < 0.75:
		side_kinds.append("secret")
	for sk in side_kinds:
		var cands: Array = []
		for i in range(1, main_len - 1):
			for d in DIRS:
				var c: Vector2i = rooms[i].cell + d
				if _free(c):
					cands.append([i, c])
		if cands.is_empty():
			break
		var ch: Array = pick(cands)
		_room(ch[1], sk, rooms[ch[0]].depth, ch[0])
	# where the corridors get traps (they stay level there)
	var trap_cors: Array = []
	for r in rooms:
		if r.parent >= 1 and r.kind != "boss" and r.kind != "secret":
			trap_cors.append(r.id)
	_shuffle(trap_cors)
	trap_cors = trap_cors.slice(0, 3)
	# floor heights: deeper on the way to the boss
	for r in rooms:
		if r.parent < 0:
			r.c.y = origin.y
			continue
		var par: Dictionary = rooms[r.parent]
		var dy: float = pick([-2.4, -1.2, -1.2, 0.0, 0.0, 1.2])
		if r.kind == "boss":
			dy = -2.4
		if trap_cors.has(r.id) or r.kind == "secret":
			dy = 0.0
		r.c.y = par.c.y + dy
	for r in rooms:
		_shape(r)
	for r in rooms:
		if r.parent >= 0:
			_link(rooms[r.parent], r)
	_exit_stairs(rooms[0])
	for r in rooms:
		_polygon(r)
		_contents(r)
	var kinds_left := ["spikes", "blade", "fire"]
	_shuffle(kinds_left)
	var ti := 0
	for rid in trap_cors:
		for c in cors:
			if c.b == rid:
				_corridor_trap(c, kinds_left[ti % kinds_left.size()])
				ti += 1
	_room_traps()


func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = a[i]
		a[i] = a[j]
		a[j] = t


func _free(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < N and c.y < N and not by_cell.has(c)


## The main path: a self-avoiding walk from the south edge, 6 or 7 rooms long.
func _walk() -> Array:
	var want := 6 + rng.randi_range(0, 1)
	for attempt in 200:
		var start := Vector2i(rng.randi_range(1, N - 2), N - 1)
		var path: Array = [start]
		var seen := {start: true}
		var ok := true
		while path.size() < want:
			var cur: Vector2i = path[-1]
			var opts: Array = []
			for d in DIRS:
				var c: Vector2i = cur + d
				if c.x < 0 or c.y < 0 or c.x >= N or c.y >= N or seen.has(c):
					continue
				# fewer turns back south; avoid cells with no way on
				var free_n := 0
				for d2 in DIRS:
					var c2: Vector2i = c + d2
					if c2.x >= 0 and c2.y >= 0 and c2.x < N and c2.y < N and not seen.has(c2):
						free_n += 1
				var w := 1.0 + free_n * 0.6 + (1.2 if d == Vector2i(0, -1) else 0.0) - (0.8 if d == Vector2i(0, 1) else 0.0)
				opts.append([c, maxf(0.1, w)])
			if opts.is_empty():
				ok = false
				break
			var tot := 0.0
			for o in opts:
				tot += o[1]
			var x := rng.randf() * tot
			var chosen: Vector2i = opts[0][0]
			for o in opts:
				x -= o[1]
				if x <= 0.0:
					chosen = o[0]
					break
			path.append(chosen)
			seen[chosen] = true
		if ok:
			return path
	return [Vector2i(2, 4), Vector2i(2, 3), Vector2i(2, 2), Vector2i(2, 1), Vector2i(2, 0), Vector2i(1, 0)]


func _room(cell: Vector2i, kind: String, depth: int, parent: int) -> Dictionary:
	var cc := cell_center(cell)
	var r := {
		id = rooms.size(), cell = cell, kind = kind, depth = depth, parent = parent,
		c = Vector3(cc.x, origin.y, cc.y), shape = "rect", ext = Vector2(8, 8), dh = Vector2(2, 2),
		H = 7.0, rise = 0.0, ceil = "flat", doors = [], poly = PackedVector2Array(), bnd = [],
		light = "torch", pillars = [], spawns = [], ambush = [], chest = {}, exit = {}, water = 0.0,
		props = [], hole = {}, portal = Vector3.ZERO, chain = rng.randi(),
	}
	rooms.append(r)
	by_cell[cell] = r.id
	return r


## Shape, size, height and center of a room. The center keeps the cross axis of the parent.
func _shape(r: Dictionary) -> void:
	var k: String = r.kind
	match theme:
		"caves":
			r.shape = "cave"
			var rr := R(9.0, 12.0)
			if k == "start":
				rr = 8.0
			elif k == "boss":
				rr = 14.5
			elif k == "treasure" or k == "secret":
				rr = R(6.5, 7.5)
			r.ext = Vector2(rr * R(0.9, 1.05), rr * R(0.9, 1.05)) if k != "boss" else Vector2(rr, rr)
			r.H = R(7.5, 12.0) if k != "boss" else 15.0
			if k == "treasure" or k == "secret":
				r.H = 6.5
			r.ceil = "cave"
			r.rise = r.H * 0.35
			r.light = pick(["crystal", "crystal", "dark", "fungus", "torch"])
		_:
			var shapes: Array = ["rect", "oct", "cross", "circle", "hall"] if theme == "crypt" else ["rect", "circle", "oct", "cross"]
			var sh: String = pick(shapes)
			if k == "start":
				sh = "rect"
			elif k == "boss":
				sh = "oct" if theme == "crypt" else "circle"
			elif k == "treasure" or k == "secret":
				sh = pick(["rect", "oct"])
			r.shape = sh
			match sh:
				"rect": r.ext = Vector2(R(8.0, 11.0), R(7.0, 10.0))
				"hall":
					r.shape = "rect"
					r.ext = Vector2(R(11.0, 12.0), R(6.5, 7.5)) if rng.randf() < 0.5 else Vector2(R(6.5, 7.5), R(11.0, 12.0))
				"oct":
					var e := R(9.0, 11.5)
					r.ext = Vector2(e, e)
				"circle":
					var e2 := R(10.0, 12.0)
					r.ext = Vector2(e2, e2)
				"cross": r.ext = Vector2(R(10.0, 12.0), R(10.0, 12.0))
			if k == "start":
				r.ext = Vector2(R(7.5, 8.5), R(6.5, 7.5))
			elif k == "boss":
				r.ext = Vector2(14.5, 14.5)
			elif k == "treasure" or k == "secret":
				r.ext = Vector2(R(5.5, 6.5), R(5.5, 6.5))
			r.H = R(6.0, 8.5)
			if k == "boss":
				r.H = 11.0
			elif k == "treasure" or k == "secret":
				r.H = 5.6
			r.ceil = "flat" if sh == "cross" else "dome"
			r.rise = {"rect": 1.8, "oct": 3.0, "circle": 4.0, "cross": 0.0, "hall": 1.6}.get(sh, 2.0)
			if k == "boss":
				r.rise = 4.5
			if theme == "crypt":
				r.light = pick(["torch", "torch", "brazier", "dark", "candles"])
			else:
				r.light = pick(["shaft", "torch", "crystal", "dark"])
				if rng.randf() < 0.55 and k != "start":
					r.water = R(0.35, 0.55)
	if k == "start":
		r.light = "torch" if theme != "caves" else "crystal"
	if k == "boss":
		r.light = "boss"
	# door ranges (half widths the door center may move along a flat edge)
	var e: Vector2 = r.ext
	match r.shape:
		"rect": r.dh = Vector2(e.y - DOOR_W / 2.0 - 1.4, e.x - DOOR_W / 2.0 - 1.4)
		"oct":
			var ch := minf(e.x, e.y) * 0.35
			r.dh = Vector2(e.y - ch - DOOR_W / 2.0 - 0.5, e.x - ch - DOOR_W / 2.0 - 0.5)
		"circle":
			var hw := e.x * tan(PI / 12.0) - DOOR_W / 2.0 - 0.4
			r.dh = Vector2(hw, hw)
		"cross":
			var a := minf(e.x, e.y) * 0.42
			r.dh = Vector2(a - DOOR_W / 2.0 - 0.6, a - DOOR_W / 2.0 - 0.6)
		"cave": r.dh = Vector2(e.y * 0.3, e.x * 0.3)
	r.dh = Vector2(maxf(0.0, r.dh.x), maxf(0.0, r.dh.y))
	# center: jitter along the link axis; the cross axis comes from the parent
	var cc := cell_center(r.cell)
	var jit := clampf(S / 2.0 - maxf(e.x, e.y) - 4.5, 0.0, 3.0)
	var cx := cc.x + R(-jit, jit)
	var cz := cc.y + R(-jit, jit)
	if r.parent >= 0:
		var par: Dictionary = rooms[r.parent]
		var d: Vector2i = r.cell - par.cell
		if d.x != 0:
			cz = par.c.z
		else:
			cx = par.c.x
	r.c = Vector3(cx, r.c.y, cz)


## Doors on both rooms and the straight corridor between them.
func _link(a: Dictionary, b: Dictionary) -> void:
	var d: Vector2i = b.cell - a.cell
	var along := Vector3(d.x, 0, d.y)
	var cross_x := d.x == 0          # the door coordinate runs along x when the link runs along z
	var ca: float = a.c.x if cross_x else a.c.z
	var ha: float = a.dh.y if cross_x else a.dh.x
	var hb: float = b.dh.y if cross_x else b.dh.x
	var h := minf(ha, hb)
	var at := ca + R(-h, h)
	var secret: bool = b.kind == "secret"
	var pa := _door_point(a, d, at)
	var pb := _door_point(b, -d, at)
	var c := {id = cors.size(), a = a.id, b = b.id, dir = along, p0 = pa, p1 = pb, len = v2(pb - pa).length(),
		dy = pb.y - pa.y, ramp = [], secret = secret, exit = false, w = DOOR_W, torches = []}
	if absf(c.dy) > 0.01:
		var rl := absf(c.dy) / RAMP_SLOPE
		var mid: float = c.len * R(0.4, 0.6)
		var t0 := clampf(mid - rl / 2.0, 1.2, c.len - rl - 1.2)
		c.ramp = [t0, t0 + rl]
	cors.append(c)
	a.doors.append({dir = d, at = at, to = b.id, cor = c.id, secret = secret, p = pa, n = along})
	b.doors.append({dir = -d, at = at, to = a.id, cor = c.id, secret = false, p = pb, n = -along})


func _door_point(r: Dictionary, d: Vector2i, at: float) -> Vector3:
	if d.x != 0:
		return Vector3(r.c.x + d.x * r.ext.x, r.c.y, at)
	return Vector3(at, r.c.y, r.c.z + d.y * r.ext.y)


## The entrance hall gets stairs up to the valley in a free wall (a door that leads out).
func _exit_stairs(r: Dictionary) -> void:
	var used := {}
	for dr in r.doors:
		used[dr.dir] = true
	var order := [Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1)]
	for d in order:
		if used.has(d):
			continue
		var cross_x: bool = d.x == 0
		var cc: float = r.c.x if cross_x else r.c.z
		var p := _door_point(r, d, cc)
		var along := Vector3(d.x, 0, d.y)
		var c := {id = cors.size(), a = r.id, b = -1, dir = along, p0 = p, p1 = p + along * 7.0 + Vector3(0, 3.6, 0),
			len = 7.0, dy = 3.6, ramp = [0.6, 0.6 + 3.6 / RAMP_SLOPE], secret = false, exit = true, w = DOOR_W, torches = []}
		cors.append(c)
		r.doors.append({dir = d, at = cc, to = -1, cor = c.id, secret = false, p = p, n = along})
		r.exit = {p = p, n = along, cor = c.id}
		return


# ---------------------------------------------------------------- polygons
## World polygon and the wall boundary: points with door gaps between jambs.
func _polygon(r: Dictionary) -> void:
	var e: Vector2 = r.ext
	var loc: Array = []
	match r.shape:
		"rect":
			loc = [Vector2(-e.x, -e.y), Vector2(e.x, -e.y), Vector2(e.x, e.y), Vector2(-e.x, e.y)]
		"oct":
			var ch := minf(e.x, e.y) * 0.35
			loc = [Vector2(-e.x + ch, -e.y), Vector2(e.x - ch, -e.y), Vector2(e.x, -e.y + ch), Vector2(e.x, e.y - ch),
				Vector2(e.x - ch, e.y), Vector2(-e.x + ch, e.y), Vector2(-e.x, e.y - ch), Vector2(-e.x, -e.y + ch)]
		"circle":
			var rv: float = e.x / cos(PI / 12.0)
			for k in 12:
				var a := -PI / 2.0 + PI / 12.0 + k * PI / 6.0
				loc.append(Vector2(cos(a), sin(a)) * rv)
		"cross":
			var a2 := minf(e.x, e.y) * 0.42
			loc = [Vector2(-a2, -e.y), Vector2(a2, -e.y), Vector2(a2, -a2), Vector2(e.x, -a2), Vector2(e.x, a2), Vector2(a2, a2),
				Vector2(a2, e.y), Vector2(-a2, e.y), Vector2(-a2, a2), Vector2(-e.x, a2), Vector2(-e.x, -a2), Vector2(-a2, -a2)]
		"cave":
			loc = _cave_poly(r)
	var poly := PackedVector2Array()
	for p in loc:
		poly.append(Vector2(r.c.x, r.c.z) + p)
	if Geometry2D.is_polygon_clockwise(poly):
		poly.reverse()
	r.poly = poly
	# boundary with jamb points; seg_door[i] = door index of the gap from point i to i+1 (or -1)
	var step := 1.7 if r.shape == "cave" else 3.2
	var pts: Array = []
	var gap: Array = []
	var amp: Array = []
	for i in poly.size():
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % poly.size()]
		var ln := a.distance_to(b)
		var cuts: Array = []     # [t, kind] kind 0 = plain, 1 = jamb start, 2 = jamb end
		var n := maxi(1, ceili(ln / step))
		for k in n:
			cuts.append([float(k) / n, 0, -1])
		var door_here: Array = []
		for di in r.doors.size():
			var dr: Dictionary = r.doors[di]
			var dp := Vector2(dr.p.x, dr.p.z)
			var ab := b - a
			var t := (dp - a).dot(ab) / maxf(ab.length_squared(), 1e-6)
			if t <= 0.0 or t >= 1.0:
				continue
			if (a + ab * t).distance_to(dp) > 0.05:
				continue
			door_here.append([t, di])
		for dh in door_here:
			var t0: float = dh[0] - (DOOR_W / 2.0) / ln
			var t1: float = dh[0] + (DOOR_W / 2.0) / ln
			cuts = cuts.filter(func(c): return c[0] < t0 - 0.35 / ln or c[0] > t1 + 0.35 / ln or c[0] == 0.0)
			cuts.append([t0, 1, dh[1]])
			cuts.append([t1, 2, dh[1]])
		cuts.sort_custom(func(x, y): return x[0] < y[0])
		for c in cuts:
			pts.append(a.lerp(b, c[0]))
			gap.append(c[2] if c[1] == 1 else -1)
	# displacement weight for caves: none near doors
	for i in pts.size():
		var w := 1.0
		for dr in r.doors:
			var d := (pts[i] as Vector2).distance_to(Vector2(dr.p.x, dr.p.z))
			w = minf(w, clampf((d - DOOR_W / 2.0 - 0.2) / 2.2, 0.0, 1.0))
		amp.append(w)
	r.bnd = [pts, gap, amp]


func _cave_poly(r: Dictionary) -> Array:
	var e: Vector2 = r.ext
	var flats: Array = []   # [angle0, angle1, p0, p1]
	for dr in r.doors:
		var d: Vector2i = dr.dir
		var off: float = (dr.at - r.c.z) if d.x != 0 else (dr.at - r.c.x)
		var hw := DOOR_W / 2.0 + 1.1
		var p0: Vector2
		var p1: Vector2
		if d.x != 0:
			p0 = Vector2(d.x * e.x, off - hw)
			p1 = Vector2(d.x * e.x, off + hw)
		else:
			p0 = Vector2(off - hw, d.y * e.y)
			p1 = Vector2(off + hw, d.y * e.y)
		var a0 := p0.angle()
		var a1 := p1.angle()
		flats.append([a0, a1, p0, p1])
	var out: Array = []
	var n := 22
	for k in n:
		var a := -PI + (k + 0.5) * TAU / n
		var skip := false
		for f in flats:
			var lo := minf(f[0], f[1])
			var hi := maxf(f[0], f[1])
			var span := hi - lo
			if span > PI:
				# wraps around -PI/PI
				if a <= lo + 0.12 or a >= hi - 0.12:
					skip = true
			elif a >= lo - 0.12 and a <= hi + 0.12:
				skip = true
		if skip:
			continue
		var nz := noise.get_noise_2d(cos(a) * 3.0 + r.id * 17.0, sin(a) * 3.0)
		var rad := 1.0 + nz * 0.35
		out.append(Vector2(cos(a) * e.x * rad, sin(a) * e.y * rad))
	for f in flats:
		out.append(f[2])
		out.append(f[3])
	out.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.angle() < y.angle())
	return out


# ---------------------------------------------------------------- contents
func _contents(r: Dictionary) -> void:
	var c: Vector3 = r.c
	var e: Vector2 = r.ext
	var pil: Array = []
	var k: String = r.kind
	match r.shape:
		"rect":
			if e.x >= 7.5 and e.y >= 6.5 and k != "start":
				var along_x: bool = e.x >= e.y
				var L: float = e.x if along_x else e.y
				var W: float = e.y if along_x else e.x
				var n := maxi(2, int((L * 2.0 - 5.0) / 4.6))
				for i in n:
					var t := -L + 2.5 + (i + 0.5) * (L * 2.0 - 5.0) / n
					for s in [-1.0, 1.0]:
						var off: float = s * W * 0.5
						pil.append(Vector3(c.x + (t if along_x else off), c.y, c.z + (off if along_x else t)))
		"oct", "circle":
			var n2 := 8
			var rr: float = e.x * (0.62 if k != "boss" else 0.68)
			for i in n2:
				var a := PI / 8.0 + i * TAU / n2
				pil.append(Vector3(c.x + cos(a) * rr, c.y, c.z + sin(a) * rr))
		"cross":
			var a2 := minf(e.x, e.y) * 0.42 * 0.82
			for sx in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					pil.append(Vector3(c.x + sx * a2, c.y, c.z + sz * a2))
		"cave":
			var n3 := rng.randi_range(1, 3) if k != "boss" else 5
			for i in n3:
				var a3 := R(0, TAU)
				var d := R(0.35, 0.6)
				pil.append(Vector3(c.x + cos(a3) * e.x * d, c.y, c.z + sin(a3) * e.y * d))
	# keep the way from each door to the middle open
	pil = pil.filter(func(p: Vector3) -> bool: return _clear_of_doors(r, p, 2.6))
	r.pillars = pil
	# spawn spots
	var tries := 0
	while r.spawns.size() < 14 and tries < 300:
		tries += 1
		var p := Vector3(c.x + R(-e.x, e.x) * 0.8, c.y, c.z + R(-e.y, e.y) * 0.8)
		if not _free_spot(r, p, 1.6):
			continue
		r.spawns.append(p)
	# ambush sources
	var src: String = {"crypt": "coffin", "caves": "web", "ruins": "water"}[theme]
	if k in ["combat", "elite", "ambush", "boss"]:
		var na := 4 if k == "ambush" else (2 if k != "boss" else 4)
		var tries2 := 0
		while r.ambush.size() < na and tries2 < 120:
			tries2 += 1
			var a4 := R(0, TAU)
			var p2 := Vector3(c.x + cos(a4) * e.x * R(0.55, 0.78), c.y, c.z + sin(a4) * e.y * R(0.55, 0.78))
			if not _free_spot(r, p2, 2.0, 2.8):
				continue
			var ok := true
			for q in r.ambush:
				if (q.pos as Vector3).distance_to(p2) < 3.5:
					ok = false
			if not ok:
				continue
			var s2: String = src
			if theme == "ruins" and r.water <= 0.0:
				s2 = "rubble"
			if theme == "caves" and rng.randf() < 0.4:
				s2 = "ceiling"
			r.ambush.append({pos = p2, src = s2, yaw = atan2(c.x - p2.x, c.z - p2.z)})
	# chest: treasure and secret rooms against the far wall; some fight rooms in a corner
	if k == "treasure" or k == "secret" or (k in ["combat", "elite"] and rng.randf() < 0.4):
		var back := -(r.doors[0].n as Vector3) if not r.doors.is_empty() else Vector3.FORWARD
		var p3: Vector3 = c + back * (minf(e.x, e.y) - 2.0)
		if k in ["combat", "elite"]:
			var side := Vector3(-back.z, 0, back.x) * R(-1.0, 1.0) * minf(e.x, e.y) * 0.5
			p3 = c + back * (minf(e.x, e.y) * 0.62) + side
		for _i in 20:
			if _free_spot(r, p3, 1.4):
				break
			p3 = p3.lerp(c, 0.15)
		r.chest = {pos = p3, yaw = atan2(c.x - p3.x, c.z - p3.z), rich = k != "combat" and k != "elite"}
	if k == "boss":
		var back2 := -(r.doors[0].n as Vector3)
		r.portal = c + back2 * (e.x - 3.5)
		r.chest = {pos = c + back2 * (e.x - 7.0) + Vector3(-back2.z, 0, back2.x) * 3.0, yaw = atan2(-back2.x, -back2.z), rich = true, boss = true}


func _clear_of_doors(r: Dictionary, p: Vector3, m: float) -> bool:
	var q := Vector2(p.x, p.z)
	var cc := Vector2(r.c.x, r.c.z)
	for dr in r.doors:
		var dp := Vector2(dr.p.x, dr.p.z)
		var cp := Geometry2D.get_closest_point_to_segment(q, dp, cc)
		if q.distance_to(cp) < m:
			return false
	return true


func _free_spot(r: Dictionary, p: Vector3, m: float, lane := 0.0) -> bool:
	var q := Vector2(p.x, p.z)
	if lane > 0.0 and not _clear_of_doors(r, p, lane):
		return false
	if not Geometry2D.is_point_in_polygon(q, r.poly) or _poly_dist(r.poly, q) < m:
		return false
	for pl in r.pillars:
		if Vector2(pl.x, pl.z).distance_to(q) < m + 0.8:
			return false
	for dr in r.doors:
		if Vector2(dr.p.x, dr.p.z).distance_to(q) < 3.2:
			return false
	if not r.chest.is_empty() and Vector2(r.chest.pos.x, r.chest.pos.z).distance_to(q) < m + 0.6:
		return false
	return true


# ---------------------------------------------------------------- traps
func _corridor_trap(c: Dictionary, kind: String) -> void:
	var t: float = c.len * 0.5
	var p: Vector3 = c.p0 + c.dir * t
	p.y = (c.p0 as Vector3).y
	traps.append({id = traps.size(), kind = kind, p = p, dir = c.dir, side = Vector3(-c.dir.z, 0, c.dir.x), room = -1, cor = c.id,
		period = {"spikes": 3.6, "blade": 2.6, "fire": 5.0}[kind], phase = R(0, 10), arena = false, w = c.w})
	c.trap = kind


func _room_traps() -> void:
	# falling rocks in some fight rooms, spike plates in crypt rooms
	for r in rooms:
		if r.kind in ["combat", "elite", "ambush"] and rng.randf() < (0.55 if theme != "crypt" else 0.35):
			var p: Vector3 = r.c + Vector3(R(-0.4, 0.4) * r.ext.x, 0, R(-0.4, 0.4) * r.ext.y)
			if _free_spot(r, p, 2.4):
				traps.append({id = traps.size(), kind = "rocks", p = p, dir = Vector3.FORWARD, side = Vector3.RIGHT, room = r.id, cor = -1,
					period = 9.0, phase = 0.0, arena = false, w = 2.6})
		elif theme == "crypt" and r.kind in ["combat", "elite"] and rng.randf() < 0.5:
			var p2: Vector3 = r.c + Vector3(R(-0.3, 0.3) * r.ext.x, 0, R(-0.3, 0.3) * r.ext.y)
			if _free_spot(r, p2, 2.0):
				traps.append({id = traps.size(), kind = "spikes", p = p2, dir = Vector3.FORWARD, side = Vector3.RIGHT, room = r.id, cor = -1,
					period = 4.2, phase = R(0, 10), arena = false, w = 3.0})
	# the boss arena: falling rocks and fire vents that wake in the later phases
	var b: Dictionary = rooms[boss_room]
	for i in 4:
		var a := PI / 4.0 + i * PI / 2.0
		var p3: Vector3 = b.c + Vector3(cos(a), 0, sin(a)) * b.ext.x * 0.42
		traps.append({id = traps.size(), kind = "rocks", p = p3, dir = Vector3.FORWARD, side = Vector3.RIGHT, room = b.id, cor = -1,
			period = 7.0, phase = i * 1.7, arena = true, w = 2.6})
	for i in 4:
		var a2 := i * PI / 2.0 + PI / 4.0
		var dirv := Vector3(cos(a2), 0, sin(a2))
		var p4: Vector3 = b.c + dirv * (b.ext.x * 0.86)
		traps.append({id = traps.size(), kind = "vent", p = p4, dir = -dirv, side = Vector3(-dirv.z, 0, dirv.x), room = b.id, cor = -1,
			period = 6.0, phase = i * 1.5, arena = true, w = 2.0})


## Points along the main path, entrance to boss (for the walk test).
func main_path_points() -> Array:
	var out: Array = []
	var cur := start_room
	var chain: Array = [cur]
	# follow parents back from the boss
	var r: int = boss_room
	var rev: Array = []
	while r >= 0:
		rev.append(r)
		r = rooms[r].parent
	rev.reverse()
	chain = rev
	for i in chain.size():
		var rm: Dictionary = rooms[chain[i]]
		out.append(rm.c + Vector3(0, 0, 0))
		if i + 1 < chain.size():
			for c in cors:
				if c.a == chain[i] and c.b == chain[i + 1]:
					out.append(c.p0 - (c.dir as Vector3) * 1.5)
					for k in 9:
						out.append(cor_point(c, c.len * (k + 1) / 10.0))
					out.append(c.p1 + (c.dir as Vector3) * 1.5)
	return out


## Floor point along a corridor at distance t from p0 (follows the stairs).
func cor_point(c: Dictionary, t: float) -> Vector3:
	var p: Vector3 = c.p0 + (c.dir as Vector3) * t
	var y0: float = (c.p0 as Vector3).y
	if c.ramp.is_empty():
		p.y = y0
	else:
		var f := clampf((t - float(c.ramp[0])) / maxf(0.01, float(c.ramp[1]) - float(c.ramp[0])), 0.0, 1.0)
		p.y = y0 + float(c.dy) * f
	return p
