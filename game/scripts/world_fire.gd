extends Node3D
## Fire in the world (the rules are in world_react.gd): trees, bushes, small plants and patches of
## grass catch fire, burn for a while, spread slowly to their neighbours, hurt whoever stands in the
## flames, and leave charred trunks and scorched ground. Water, ice and rain put them out (steam).
##
## Limits: at most MAX_BURNING things burn at once, and one fire (one ignition by a spell, with all it
## spreads to) burns at most FIRE_BUDGET things over MAX_GEN steps, so a forest never burns down at once.
## Burning things use GPU particles (flames, smoke, embers) and ask SpellLights for a flickering light;
## the four nearest to the listener get a crackling loop.
##
## Ids: a plant is its index in Foliage.plants; a patch of grass is GRASS_BASE + a 3 m cell number.
## The host decides what burns and goes out; world_react.gd sends that to the others, who run the same
## burn timers themselves.

const MAX_BURNING := 36
const FIRE_BUDGET := 22
const MAX_GEN := 5
const MAX_SCORCH := 80
const MAX_PER_HIT := 6
const GRASS_CELL := 3.0
const GRASS_BASE := 100000
const DUR := {"tree": 16.0, "bush": 7.0, "small": 3.5, "grass": 5.0}
const SPREAD_R := {"tree": 6.5, "bush": 4.5, "small": 3.0, "grass": 3.8}
const SPREAD_N := {"tree": 3, "bush": 2, "small": 1, "grass": 2}
const DPS := {"tree": 9.0, "bush": 6.0, "small": 4.0, "grass": 5.0}
const SCORCH_AT := 0.38       # a tree turns to its scorched look at this part of its burn
const SMOLDER := 25.0         # s a charred tree glows before it goes cold
const FIRE_COL := Color(1.0, 0.5, 0.16)
const LOOPS := 4

var react                     # world_react.gd
var foliage: Foliage
var burning := {}             # id -> fire record (see _start)
var done := {}                # id -> true: burnt (a charred tree, a gone bush, a scorched patch)
var charred := {}             # plant id -> {node, t}
var scorch: Array = []        # [{node, pos, size, t}]
var hidden: Array = []        # plant ids hidden from their MultiMesh (put back by clear)
var _meshes := {}             # model -> {scorched: Mesh, charred: Mesh}
var _grass_has := {}          # grass cell id -> clumps in it
var _kinds := {}              # particle kind -> {flame, smoke, ember: [process material, mesh]}
var _mats := {}
var _loops: Array = []        # AudioStreamPlayer3D
var _loop_t := 0.0
var _spread_t := 0.0
var _tick_t := 0.0


func _ready() -> void:
	for i in LOOPS:
		var p := AudioStreamPlayer3D.new()
		p.bus = "SFX"
		p.unit_size = 7.0
		p.max_distance = 80.0
		p.volume_db = -3.0
		p.attenuation_filter_cutoff_hz = 6000.0
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(p)
		_loops.append({player = p, id = -1})


# ---------------------------------------------------------------- queries
func count() -> int:
	return burning.size()


func is_burning(id: int) -> bool:
	return burning.has(id)


## {kind, pos, r, h} of a plant or a grass patch ({} if there is none).
func info(id: int) -> Dictionary:
	if id >= GRASS_BASE:
		var k := id - GRASS_BASE
		var cx := k / 1000 - 500
		var cz := k % 1000 - 500
		var x := (cx + 0.5) * GRASS_CELL
		var z := (cz + 0.5) * GRASS_CELL
		return {kind = "grass", pos = Vector3(x, TD.height_at(x, z), z), r = 1.9, h = 0.6}
	if foliage == null or id < 0 or id >= foliage.plants.size():
		return {}
	var p: Dictionary = foliage.plants[id]
	return {kind = p.kind, pos = p.pos, r = p.r, h = p.h, model = p.model}


func grass_id(p: Vector3) -> int:
	var cx := floori(p.x / GRASS_CELL)
	var cz := floori(p.z / GRASS_CELL)
	if absi(cx) > 400 or absi(cz) > 400:
		return -1
	return GRASS_BASE + (cx + 500) * 1000 + (cz + 500)


## A patch of grass at p that can burn (enough clumps, not burnt yet), or -1.
func grass_at(p: Vector3) -> int:
	if foliage == null or p.y > 60.0 or not TD.in_play(p.x, p.z):
		return -1
	var id := grass_id(p)
	if id < 0 or done.has(id):
		return -1
	if not _grass_has.has(id):
		var c: Dictionary = info(id)
		_grass_has[id] = foliage.grass_near(c.pos, 1.8)
	return id if int(_grass_has[id]) >= 3 else -1


## Things that could catch fire within R of p: plants (trunk or crown in reach) and grass patches.
func burnables_near(p: Vector3, R: float) -> Array:
	var out: Array = []
	if foliage == null or p.y > 60.0:
		return out
	for i in foliage.plants_near(p, R + 5.0):
		if done.has(i) or burning.has(i):
			continue
		var pl: Dictionary = foliage.plants[i]
		var d := Vector2(pl.pos.x - p.x, pl.pos.z - p.z).length()
		var reach: float = R + (pl.r * 0.8 if pl.kind == "tree" and p.y > pl.pos.y + 1.0 else 0.6)
		if d <= reach and p.y < pl.pos.y + pl.h + 1.0:
			out.append(i)
	var n := ceili(R / GRASS_CELL)
	for dx in range(-n, n + 1):
		for dz in range(-n, n + 1):
			var q := Vector3(p.x + dx * GRASS_CELL, p.y, p.z + dz * GRASS_CELL)
			if Vector2(q.x - p.x, q.z - p.z).length() > R + 0.8:
				continue
			var gid := grass_at(q)
			if gid >= 0 and not burning.has(gid) and not out.has(gid) and absf(TD.height_at(q.x, q.z) - p.y) < 4.0:
				out.append(gid)
	return out


# ---------------------------------------------------------------- burning
## Sets things near p on fire (host). Returns how many caught.
func ignite_area(p: Vector3, R: float, gen := 0, budget := {}) -> int:
	var list := burnables_near(p, R)
	# the big things first (a hit at a tree sets the tree alight, not only the grass at its foot)
	var rank := {"tree": 0, "bush": 1, "grass": 2, "small": 3}
	var score := {}
	for id in list:
		var inf := info(id)
		score[id] = float(rank[inf.kind]) * 100.0 + Vector2(inf.pos.x - p.x, inf.pos.z - p.z).length() + randf()
	list.sort_custom(func(a: int, b: int) -> bool: return score[a] < score[b])
	var n := 0
	if budget.is_empty():
		budget = {left = FIRE_BUDGET}
	for id in list:
		if n >= MAX_PER_HIT:
			break
		if ignite(id, gen, budget):
			n += 1
	return n


## One thing catches fire. t0: seconds it has burnt already (a late joiner). False if it cannot.
func ignite(id: int, gen := 0, budget := {}, t0 := 0.0, net := true) -> bool:
	if burning.has(id) or done.has(id) or burning.size() >= MAX_BURNING:
		return false
	var inf := info(id)
	if inf.is_empty():
		return false
	if budget.is_empty():
		budget = {left = FIRE_BUDGET}
	if int(budget.left) <= 0:
		return false
	budget.left = int(budget.left) - 1
	_start(id, inf, gen, budget, t0)
	if net:
		react.emit(["ig", id, t0])
	react.stats.ignited = int(react.stats.get("ignited", 0)) + 1
	return true


func _start(id: int, inf: Dictionary, gen: int, budget: Dictionary, t0: float) -> void:
	var kind: String = inf.kind
	var pos: Vector3 = inf.pos
	inf["t0"] = t0
	var node := _fire_node(kind, inf)
	add_child(node)
	node.global_position = pos
	var lh: float = inf.h * (0.55 if kind == "tree" else 0.5)
	var light: Dictionary = react.sp.lights.request(null, pos + Vector3(0, maxf(0.5, lh), 0), FIRE_COL,
		0.0, {"tree": 14.0, "bush": 7.0, "small": 4.0, "grass": 6.0}[kind], "fire", 0.0, 0.55 if kind == "tree" else 0.35, false)
	burning[id] = {id = id, kind = kind, pos = pos, r = inf.r, h = inf.h, model = inf.get("model", ""), t = t0,
		dur = float(DUR[kind]) * randf_range(0.9, 1.1), gen = gen, spread = int(SPREAD_N[kind]), budget = budget,
		node = node, light = light, stage = 0, tick = randf() * 0.5, sp_t = randf()}
	if t0 < 0.5:
		Game.I.audio.sfx("imp_fire", pos + Vector3(0, 0.5, 0), 0.5 if kind != "tree" else 0.8, randf_range(0.8, 1.0))
		Game.I.vfx.burst(pos + Vector3(0, minf(inf.h * 0.4, 3.0), 0), 10, Color(1.0, 0.6, 0.2), Color(1.0, 0.85, 0.4), 3.0, 0.5, 0.5,
			Vector3.UP, 0.8)


## Puts out fires within R of p (host decides; net = tell the others). Returns how many went out.
func douse(p: Vector3, R: float, net := true) -> int:
	var n := 0
	for id in burning.keys():
		var b: Dictionary = burning[id]
		if Vector2(b.pos.x - p.x, b.pos.z - p.z).length() > R + float(b.r) * 0.6 or absf(b.pos.y - p.y) > 12.0:
			continue
		put_out(id, net)
		n += 1
	return n


func put_out(id: int, net := true) -> void:
	if not burning.has(id):
		return
	var b: Dictionary = burning[id]
	burning.erase(id)
	_stop_fire(b)
	var k: float = b.t / b.dur
	# a tree that has lost its leaves stays a charred trunk; anything else that burnt half or more is gone
	if (b.kind == "tree" and b.stage >= 1) or (b.kind != "tree" and k > 0.5):
		_finish(b, true)
	Game.I.audio.sfx("fizzle", b.pos + Vector3(0, 1.0, 0), 0.9)
	_steam(b.pos + Vector3(0, minf(b.h * 0.5, 4.0), 0), maxf(1.0, b.r))
	react.stats.doused = int(react.stats.get("doused", 0)) + 1
	if net:
		react.emit(["ex", id])


func _steam(p: Vector3, r: float) -> void:
	var vfx: Vfx = Game.I.vfx
	for i in int(6 + r * 3.0):
		var o := Vector3(randf_range(-r, r), randf_range(0.0, r), randf_range(-r, r)) * 0.6
		vfx.smoke(p + o, Vector3(randf_range(-0.4, 0.4), randf_range(1.5, 3.0), randf_range(-0.4, 0.4)), Color(0.92, 0.94, 0.96),
			randf_range(1.2, 2.2), randf_range(1.6, 2.6), 0.5)


func _stop_fire(b: Dictionary) -> void:
	react.sp.lights.release(b.light)
	var node: Node3D = b.node
	if is_instance_valid(node):
		for c in node.get_children():
			if c is GPUParticles3D:
				(c as GPUParticles3D).emitting = false
		get_tree().create_timer(4.0, false).timeout.connect(func() -> void:
			if is_instance_valid(node):
				node.queue_free())
	if b.has("scorched") and is_instance_valid(b.scorched):
		(b.scorched as Node).queue_free()
	for l in _loops:
		if l.id == b.id:
			l.player.stop()
			l.id = -1


## Burnt: a charred tree, a gone bush or plant, a scorched patch.
func _finish(b: Dictionary, quiet := false, marks := true) -> void:
	var id: int = b.id
	done[id] = true
	var pos: Vector3 = b.pos
	match b.kind:
		"tree":
			_hide_plant(id)
			var mi := MeshInstance3D.new()
			mi.mesh = _tree_mesh(b.model).charred
			mi.material_override = _mat("smolder")
			add_child(mi)
			var pl: Dictionary = foliage.plants[id]
			mi.global_transform = pl.xf
			charred[id] = {node = mi, t = 0.0}
			if marks:
				add_scorch(pos, maxf(3.5, b.r * 1.3), false)
			foliage.grass_near(pos, 2.2, true)
			if not quiet:
				Game.I.audio.sfx("wood", pos + Vector3(0, 2.0, 0), 0.7, 0.8)
				Game.I.vfx.debris("ember", pos + Vector3(0, b.h * 0.5, 0), 10, 3.0, 0.15, 2.5, Vector3.UP, 1.0)
		"bush":
			_hide_plant(id)
			if marks:
				add_scorch(pos, maxf(2.2, b.r * 1.6), false)
			foliage.grass_near(pos, 1.4, true)
		"small":
			_hide_plant(id)
			if marks:
				add_scorch(pos, 1.6, false)
		"grass":
			foliage.grass_near(pos, 2.3, true)
			if marks:
				add_scorch(pos, 5.0, false)
	react.stats.burnt = int(react.stats.get("burnt", 0)) + 1


func _hide_plant(id: int) -> void:
	if id >= GRASS_BASE or hidden.has(id):
		return
	foliage.set_plant_visible(id, false)
	hidden.append(id)


## A burnt patch on the ground (an ash decal that glows for a while). net = false: no event (the
## others make the same patch from the burn they run themselves).
func add_scorch(p: Vector3, size: float, net := false) -> void:
	if scorch.size() >= MAX_SCORCH:
		var old: Dictionary = scorch.pop_front()
		if is_instance_valid(old.node):
			old.node.queue_free()
	var d := Decal.new()
	d.size = Vector3(size, 3.0, size)
	d.texture_albedo = _ash_tex()[0]
	d.texture_emission = _ash_tex()[1]
	d.emission_energy = 3.0
	d.upper_fade = 0.5
	d.lower_fade = 0.5
	d.normal_fade = 0.4
	d.cull_mask = 1
	add_child(d)
	d.global_position = p + Vector3(0, 0.3, 0)
	d.rotation.y = randf() * TAU
	scorch.append({node = d, pos = p, size = size, t = 0.0})
	if net:
		react.emit(["sc", p, size])


# ---------------------------------------------------------------- per frame
func tick(dt: float, host: bool) -> void:
	_tick_t -= dt
	var dmg_tick := _tick_t <= 0.0
	if dmg_tick:
		_tick_t = 0.5
	var wind: Vector3 = react.wind_vec
	for id in burning.keys():
		var b: Dictionary = burning[id]
		b.t += dt
		var t: float = b.t
		var dur: float = b.dur
		var k := smoothstep(0.0, 1.5, t) * (1.0 - smoothstep(dur - 2.5, dur, t))
		var node: Node3D = b.node
		for c in node.get_children():
			if c is GPUParticles3D:
				var gp := c as GPUParticles3D
				gp.amount_ratio = clampf(k * (1.0 if gp.name != "Smoke" else 0.6 + 0.4 * k), 0.05, 1.0)
		var flick := 0.85 + 0.15 * sin(t * 13.0 + b.sp_t * 10.0) * sin(t * 7.3)
		b.light.energy = {"tree": 4.5, "bush": 2.4, "small": 1.2, "grass": 2.0}[b.kind] * k * flick
		if b.kind == "tree" and b.stage == 0 and t >= dur * SCORCH_AT:
			b.stage = 1
			_scorch_tree(b)
		elif b.kind != "tree" and b.stage == 0 and t >= dur * 0.6:
			b.stage = 1
			if b.kind != "grass":
				_hide_plant(id)
		if host and dmg_tick and t > 0.8 and k > 0.3:
			_burn_actors(b)
		if t >= dur:
			burning.erase(id)
			_stop_fire(b)
			_finish(b)
	if host:
		_spread_t -= dt
		if _spread_t <= 0.0:
			_spread_t = 1.0
			_spread(wind)
	for id in charred.keys():
		var c: Dictionary = charred[id]
		if c.t < SMOLDER:
			c.t += dt
			if c.t >= SMOLDER and is_instance_valid(c.node):
				c.node.material_override = _mat("charred")
			elif randf() < dt * 1.2:
				var pl: Dictionary = foliage.plants[id]
				Game.I.vfx.smoke(pl.pos + Vector3(randf_range(-0.4, 0.4), pl.h * randf_range(0.2, 0.5), randf_range(-0.4, 0.4)),
					Vector3(0, 1.2, 0) + wind * 0.3, Color(0.2, 0.19, 0.18), 1.4, 3.0, 0.3)
	for s in scorch:
		if s.t < 12.0:
			s.t += dt
			if is_instance_valid(s.node):
				(s.node as Decal).emission_energy = 3.0 * (1.0 - s.t / 12.0)
	_loop_t -= dt
	if _loop_t <= 0.0:
		_loop_t = 0.5
		_assign_loops()


## Fire hurts whoever stands in it (every team: it is the world's fire now) and sets them burning.
func _burn_actors(b: Dictionary) -> void:
	var R: float = {"tree": maxf(1.6, b.r * 0.55), "bush": 1.4, "small": 0.9, "grass": 1.9}[b.kind]
	var top: float = b.pos.y + maxf(1.5, b.h)
	for a in Game.I.actors:
		if not a.alive or a.invuln > 0.0:
			continue
		var ap: Vector3 = a.global_position
		if Vector2(ap.x - b.pos.x, ap.z - b.pos.z).length() > R + a.radius or ap.y < b.pos.y - 1.5 or ap.y > top:
			continue
		if react.is_wet(a):
			react.steam_actor(a)
			continue
		Actor.hint_element = "fire"
		a.take_damage(float(DPS[b.kind]) * 0.5, null, FIRE_COL)
		a.apply_status({type = "burn", duration = 2.0, strength = 0.4}, null)


## Each burning thing may set one neighbour alight now and then (downwind first when the wind blows).
func _spread(wind: Vector3) -> void:
	if burning.size() >= MAX_BURNING:
		return
	for id in burning.keys():
		var b: Dictionary = burning[id]
		var k: float = b.t / b.dur
		if b.spread <= 0 or b.gen >= MAX_GEN or k < 0.15 or k > 0.85 or int(b.budget.left) <= 0:
			continue
		if randf() > 0.4:
			continue
		var cand := burnables_near(b.pos, SPREAD_R[b.kind])
		if cand.is_empty():
			b.spread = 0
			continue
		var best := -1
		var best_s := -INF
		for c in cand:
			var inf := info(c)
			var to: Vector3 = inf.pos - b.pos
			var s := randf() + (to.normalized().dot(wind.normalized()) * 1.5 if wind.length() > 0.5 else 0.0)
			if s > best_s:
				best_s = s
				best = c
		if best >= 0 and ignite(best, b.gen + 1, b.budget):
			b.spread -= 1
		if burning.size() >= MAX_BURNING:
			return


## Wind on a fire: it jumps downwind to up to n neighbours, past its normal reach. Returns how many.
func fan(p: Vector3, R: float, dir: Vector3, n := 2) -> int:
	var got := 0
	var d := Vector3(dir.x, 0, dir.z).normalized() if Vector2(dir.x, dir.z).length() > 0.05 else Vector3.ZERO
	for id in burning.keys():
		var b: Dictionary = burning[id]
		if Vector2(b.pos.x - p.x, b.pos.z - p.z).length() > R + float(b.r):
			continue
		var at: Vector3 = b.pos + d * 5.0
		var cand := burnables_near(at, 6.0)
		cand.shuffle()
		var budget: Dictionary = b.budget
		budget.left = maxi(int(budget.left), 4)
		for c in cand:
			if got >= n * 3:
				break
			if ignite(c, b.gen, budget):
				got += 1
				if got % n == 0:
					break
	return got


func _assign_loops() -> void:
	var lp: Vector3 = Game.I.audio.call("_listener")
	var ids: Array = burning.keys()
	ids.sort_custom(func(a: int, b: int) -> bool:
		return (burning[a].pos as Vector3).distance_squared_to(lp) < (burning[b].pos as Vector3).distance_squared_to(lp))
	ids = ids.slice(0, LOOPS)
	for l in _loops:
		if l.id >= 0 and not ids.has(l.id):
			l.player.stop()
			l.id = -1
	for id in ids:
		var has := false
		for l in _loops:
			if l.id == id:
				has = true
		if has or (burning[id].pos as Vector3).distance_to(lp) > 80.0:
			continue
		for l in _loops:
			if l.id < 0:
				var st: AudioStream = Game.I.audio.call("_pick", "fire_loop")
				if st == null:
					break
				if st is AudioStreamOggVorbis:
					(st as AudioStreamOggVorbis).loop = true
				var p: AudioStreamPlayer3D = l.player
				p.stream = st
				p.global_position = burning[id].pos + Vector3(0, 1.0, 0)
				p.volume_db = {"tree": -1.0, "bush": -6.0, "small": -10.0, "grass": -5.0}[burning[id].kind]
				p.pitch_scale = randf_range(0.85, 1.05)
				p.play(randf() * 2.0)
				l.id = id
				break


# ---------------------------------------------------------------- trees
func _scorch_tree(b: Dictionary) -> void:
	var id: int = b.id
	_hide_plant(id)
	var mi := MeshInstance3D.new()
	mi.mesh = _tree_mesh(b.model).scorched
	add_child(mi)
	mi.global_transform = foliage.plants[id].xf
	b.scorched = mi
	Game.I.vfx.debris("leaf", b.pos + Vector3(0, b.h * 0.6, 0), 8, 2.0, 0.25, 3.0, Vector3.UP, 1.0, Color(0.3, 0.15, 0.05))


## The scorched (singed dark leaves) and charred (bare black trunk) copies of a tree model.
func _tree_mesh(model: String) -> Dictionary:
	if _meshes.has(model):
		return _meshes[model]
	var src: ArrayMesh = Mats.mesh_of("res://assets/models/%s.glb" % model)
	var scorched := ArrayMesh.new()
	var bare := ArrayMesh.new()
	for s in src.get_surface_count():
		var arr := src.surface_get_arrays(s)
		var nm := src.surface_get_name(s)
		var leafy := nm in ["leaves", "needles"]
		scorched.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var sm := src.surface_get_material(s)
		var m: ShaderMaterial = (sm as ShaderMaterial).duplicate() if sm is ShaderMaterial else null
		if m:
			if leafy:
				m.set_shader_parameter("tint", Color(0.36, 0.17, 0.06))
				m.set_shader_parameter("alpha_cut", 0.62)
			else:
				m.set_shader_parameter("tint", Color(0.22, 0.18, 0.15))
		scorched.surface_set_material(scorched.get_surface_count() - 1, m)
		if not leafy:
			bare.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_meshes[model] = {scorched = scorched, charred = bare}
	return _meshes[model]


func _mat(name: String) -> Material:
	if _mats.has(name):
		return _mats[name]
	var m := StandardMaterial3D.new()
	match name:
		"smolder", "charred":
			m.albedo_texture = Mats.tex("bark_brown_02", "diff")
			m.albedo_color = Color(0.1, 0.09, 0.085)
			m.roughness = 1.0
			m.uv1_triplanar = true    # the bare-bark meshes have no usable UVs for the ember cracks
			m.uv1_scale = Vector3(0.7, 0.7, 0.7)
			var n := Mats.tex("bark_brown_02", "nor_gl")
			if n:
				m.normal_enabled = true
				m.normal_texture = n
			if name == "smolder":
				m.emission_enabled = true
				m.emission_texture = _ember_tex()
				# multiply: the default (add) lit the whole trunk orange, not just the seams
				m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				m.emission = Color(1.0, 0.35, 0.06)
				m.emission_energy_multiplier = 1.3
	_mats[name] = m
	return m


# ---------------------------------------------------------------- particles
## Flames, smoke and embers sized for a kind of plant.
func _fire_node(kind: String, inf: Dictionary) -> Node3D:
	var root := Node3D.new()
	var parts := _kind_parts(kind)
	var h: float = inf.h
	var r: float = inf.r
	for part in ["Flames", "Smoke", "Embers"] + (["Trunk"] if kind == "tree" else []):
		var pr: Array = parts[part]
		var gp := GPUParticles3D.new()
		gp.name = part
		gp.process_material = pr[0]
		gp.draw_pass_1 = pr[1]
		gp.amount = pr[2]
		gp.lifetime = pr[3]
		gp.randomness = 0.4
		gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gp.visibility_aabb = AABB(Vector3(-8, -2, -8), Vector3(16, 30, 16))
		gp.amount_ratio = 0.05
		gp.local_coords = false
		if float(inf.get("t0", 0.0)) > 0.3:
			gp.preprocess = minf(float(inf.t0), pr[3] * 1.5)   # a fire seen late (a late joiner) is already full
		match kind:
			"tree":
				# crowns of the models are about 0.35 to 0.95 of the height
				var cy := h * (0.62 if part != "Trunk" else 0.2)
				gp.position.y = cy if part != "Smoke" else h * 0.85
				if part != "Trunk":
					gp.scale = Vector3(r / 3.0, h / 11.0, r / 3.0)
			"bush":
				gp.position.y = maxf(0.4, h * 0.45)
			"small":
				gp.position.y = 0.25
			"grass":
				gp.position.y = 0.15
		root.add_child(gp)
	return root


func _kind_parts(kind: String) -> Dictionary:
	if _kinds.has(kind):
		return _kinds[kind]
	# [emission half extents, flame size, flame count, smoke size, smoke count, ember count]
	var spec: Dictionary = {
		"tree": {ext = Vector3(2.6, 2.6, 2.6), fs = 1.9, fn = 46, ss = 3.6, sn = 22, en = 40},
		"bush": {ext = Vector3(0.8, 0.5, 0.8), fs = 1.0, fn = 26, ss = 1.8, sn = 9, en = 14},
		"small": {ext = Vector3(0.35, 0.15, 0.35), fs = 0.55, fn = 10, ss = 1.0, sn = 4, en = 5},
		"grass": {ext = Vector3(1.6, 0.1, 1.6), fs = 0.75, fn = 30, ss = 1.6, sn = 8, en = 12},
	}[kind]
	var out := {}
	# flames
	var fp := ParticleProcessMaterial.new()
	fp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fp.emission_box_extents = spec.ext
	fp.direction = Vector3.UP
	fp.spread = 15.0
	fp.initial_velocity_min = 0.8
	fp.initial_velocity_max = 2.2
	fp.gravity = Vector3(0, 2.0, 0)
	fp.damping_min = 0.5
	fp.damping_max = 1.0
	fp.scale_min = 0.7
	fp.scale_max = 1.3
	if kind == "grass":
		fp.scale_min = 0.4    # a ragged front of small and tall tongues, not a row of candles
		fp.scale_max = 1.6
	fp.angle_min = -20.0
	fp.angle_max = 20.0
	fp.scale_curve = _curve_tex([Vector2(0, 0.5), Vector2(0.25, 1.0), Vector2(1, 0.15)])
	# additive quads pile up: keep each one dim and orange, or a burning crown turns into a white blob
	fp.color_ramp = _grad_tex([[0.0, Color(1.0, 0.7, 0.32, 0.75)], [0.3, Color(1.0, 0.42, 0.1, 0.6)], [0.7, Color(0.65, 0.14, 0.03, 0.35)],
		[1.0, Color(0.2, 0.05, 0.02, 0.0)]])
	out.Flames = [fp, _quad(spec.fs, "flame", 1.6), spec.fn, 0.9]
	# a few big slow flames licking up the trunk of a tree
	if kind == "tree":
		var tp: ParticleProcessMaterial = fp.duplicate()
		tp.emission_box_extents = Vector3(0.35, 1.6, 0.35)
		out.Trunk = [tp, _quad(1.2, "flame", 1.8), 18, 0.8]
	# smoke
	var sp := ParticleProcessMaterial.new()
	sp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	sp.emission_box_extents = spec.ext * Vector3(0.7, 0.3, 0.7)
	sp.direction = Vector3.UP
	sp.spread = 20.0
	sp.initial_velocity_min = 1.2
	sp.initial_velocity_max = 2.4
	sp.gravity = Vector3(0.4, 0.6, 0.2)
	sp.damping_min = 0.3
	sp.damping_max = 0.6
	sp.scale_min = 0.7
	sp.scale_max = 1.2
	sp.angle_min = -180.0
	sp.angle_max = 180.0
	sp.angular_velocity_min = -15.0
	sp.angular_velocity_max = 15.0
	sp.scale_curve = _curve_tex([Vector2(0, 0.35), Vector2(1, 1.6)])
	sp.color_ramp = _grad_tex([[0.0, Color(0.16, 0.14, 0.13, 0.0)], [0.12, Color(0.16, 0.14, 0.13, 0.55)], [0.6, Color(0.3, 0.29, 0.28, 0.35)],
		[1.0, Color(0.45, 0.45, 0.45, 0.0)]])
	out.Smoke = [sp, _quad(spec.ss, "smoke", 1.0), spec.sn, 5.0 if kind == "tree" else 3.5]
	# embers
	var ep := ParticleProcessMaterial.new()
	ep.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ep.emission_box_extents = spec.ext
	ep.direction = Vector3.UP
	ep.spread = 35.0
	ep.initial_velocity_min = 1.5
	ep.initial_velocity_max = 4.0
	ep.gravity = Vector3(0, 0.8, 0)
	ep.turbulence_enabled = true
	ep.turbulence_noise_strength = 2.0
	ep.turbulence_noise_scale = 3.0
	ep.scale_min = 0.5
	ep.scale_max = 1.0
	ep.color_ramp = _grad_tex([[0.0, Color(1.0, 0.8, 0.4, 1.0)], [0.7, Color(1.0, 0.35, 0.05, 1.0)], [1.0, Color(0.6, 0.1, 0.0, 0.0)]])
	out.Embers = [ep, _quad(0.09, "ember", 1.0), spec.en, 2.4]
	_kinds[kind] = out
	return out


func _quad(size: float, tex: String, aspect: float) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(size, size * aspect)
	q.material = _part_mat(tex)
	return q


func _part_mat(tex: String) -> StandardMaterial3D:
	var key := "p_" + tex
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.shadow_to_opacity = false
	match tex:
		"flame":
			m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_texture = _flame_tex()
			m.albedo_color = Color(1.25, 1.0, 0.8)
		"ember":
			m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_texture = Fx.soft_dot()
			m.albedo_color = Color(3.0, 2.2, 1.4)
		"smoke":
			m.albedo_texture = _smoke_tex()
			m.proximity_fade_enabled = true
			m.proximity_fade_distance = 1.0
	m.disable_receive_shadows = true
	_mats[key] = m
	return m


func _curve_tex(pts: Array) -> CurveTexture:
	var c := Curve.new()
	for p in pts:
		c.add_point(p)
	var t := CurveTexture.new()
	t.curve = c
	return t


func _grad_tex(pts: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([])
	g.colors = PackedColorArray([])
	for p in pts:
		g.add_point(p[0], p[1])
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


# ---------------------------------------------------------------- textures (made in code, no third-party art)
static var _tex := {}


static func _noise(seed_v: int, freq: float) -> FastNoiseLite:
	var nz := FastNoiseLite.new()
	nz.seed = seed_v
	nz.frequency = freq
	nz.fractal_octaves = 3
	return nz


## A tongue of flame: bright narrow core, ragged edges, tip fading up. White (the ramp colors it).
static func _flame_tex() -> ImageTexture:
	if _tex.has("flame"):
		return _tex.flame
	var W := 64
	var H := 96
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	var nz := _noise(11, 0.09)
	for y in H:
		for x in W:
			var u := (x + 0.5) / W * 2.0 - 1.0
			var v := 1.0 - (y + 0.5) / H          # 0 at the bottom, 1 at the top
			var width := 0.75 * pow(1.0 - v, 0.7) * smoothstep(0.0, 0.18, v) + 0.05
			var n := nz.get_noise_2d(x * 1.0, y * 1.6) * 0.5 + 0.5
			var d := absf(u + (n - 0.5) * 0.5 * v) / maxf(0.05, width)
			var a := smoothstep(1.0, 0.35, d + (n - 0.5) * 0.5) * smoothstep(1.0, 0.75, v)
			var core := smoothstep(0.6, 0.0, d) * (1.0 - v)
			var c := 0.55 + 0.45 * core
			img.set_pixel(x, y, Color(c, c, c, clampf(a, 0.0, 1.0)))
	img.generate_mipmaps()
	_tex.flame = ImageTexture.create_from_image(img)
	return _tex.flame


static func _smoke_tex() -> ImageTexture:
	if _tex.has("smoke"):
		return _tex.smoke
	var S := 64
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var nz := _noise(5, 0.07)
	for y in S:
		for x in S:
			var u := (x + 0.5) / S * 2.0 - 1.0
			var v := (y + 0.5) / S * 2.0 - 1.0
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var a := smoothstep(1.0, 0.2, sqrt(u * u + v * v) + (n - 0.5) * 0.7)
			var c := 0.8 + 0.2 * n
			img.set_pixel(x, y, Color(c, c, c, a * 0.9))
	img.generate_mipmaps()
	_tex.smoke = ImageTexture.create_from_image(img)
	return _tex.smoke


## Glowing cracks for smoldering bark (emission).
static func _ember_tex() -> ImageTexture:
	if _tex.has("ember"):
		return _tex.ember
	var S := 128
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var nz := _noise(23, 0.05)
	for y in S:
		for x in S:
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var e := smoothstep(0.66, 0.78, n)    # a few glowing seams; most of the bark stays black
			img.set_pixel(x, y, Color(e, e * 0.6, e * 0.3, 1.0))
	img.generate_mipmaps()
	_tex.ember = ImageTexture.create_from_image(img)
	return _tex.ember


## Ash: a dark, ragged burnt patch with grey flecks; its emission holds a few dying embers.
static func _ash_tex() -> Array:
	if _tex.has("ash"):
		return _tex.ash
	var S := 128
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var emi := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var nz := _noise(31, 0.045)
	var fine := _noise(77, 0.3)
	for y in S:
		for x in S:
			var u := (x + 0.5) / S * 2.0 - 1.0
			var v := (y + 0.5) / S * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var f := fine.get_noise_2d(x, y) * 0.5 + 0.5
			var k := smoothstep(1.0, 0.55, r + (n - 0.5) * 0.7)
			var g := 0.05 + 0.06 * n + smoothstep(0.7, 0.85, f) * 0.18
			img.set_pixel(x, y, Color(g, g * 0.95, g * 0.9, k * (0.8 + 0.15 * n)))
			var e := smoothstep(0.72, 0.85, f) * smoothstep(0.75, 0.3, r) * smoothstep(0.4, 0.7, n)
			emi.set_pixel(x, y, Color(1.0, 0.35, 0.05, 1.0) * e)
	img.generate_mipmaps()
	emi.generate_mipmaps()
	_tex.ash = [ImageTexture.create_from_image(img), ImageTexture.create_from_image(emi)]
	return _tex.ash


# ---------------------------------------------------------------- network and reset
func pack() -> Dictionary:
	var b: Array = []
	for id in burning:
		b.append([id, float(burning[id].t)])
	var s: Array = []
	for x in scorch:
		s.append([x.pos, x.size])
	return {b = b, d = done.keys(), s = s}


## A late joiner: what has burnt, what burns now and the scorched patches (no sounds).
func unpack(st: Dictionary) -> void:
	for id in st.get("d", []):
		var inf := info(int(id))
		if inf.is_empty() or done.has(int(id)):
			continue
		var b := {id = int(id), kind = inf.kind, pos = inf.pos, r = inf.r, h = inf.h, model = inf.get("model", "")}
		_finish(b, true, false)
	for x in st.get("b", []):
		if x is Array and x.size() >= 2:
			ignite(int(x[0]), MAX_GEN, {}, float(x[1]), false)
	for x in st.get("s", []):
		if x is Array and x.size() >= 2 and x[0] is Vector3:
			add_scorch(x[0], clampf(float(x[1]), 0.5, 12.0), false)


func clear() -> void:
	for id in burning.keys():
		var b: Dictionary = burning[id]
		react.sp.lights.release(b.light)
		if is_instance_valid(b.node):
			b.node.queue_free()
		if b.has("scorched") and is_instance_valid(b.scorched):
			b.scorched.queue_free()
	burning.clear()
	for id in charred:
		if is_instance_valid(charred[id].node):
			charred[id].node.queue_free()
	charred.clear()
	for s in scorch:
		if is_instance_valid(s.node):
			s.node.queue_free()
	scorch.clear()
	if foliage:
		foliage.restore_plants(hidden)
		foliage.restore_grass()
	hidden.clear()
	done.clear()
	_grass_has.clear()
	for l in _loops:
		l.player.stop()
		l.id = -1
