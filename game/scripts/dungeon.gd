class_name Dungeon
extends Node
## Dungeons: three entrances in the vale (the Crypt under the castle, the Spider Caves in the
## mountainside, the Sunken Ruins by the lake) lead into dungeons generated from a seed
## (dungeon_gen.gd) and built as real geometry (dungeon_kit.gd) high above the vale, out of
## sight (y > ZONE_Y), so physics, spells, enemies and the network work as they do outside.
##
## Flow: press E at an entrance (in the Dungeons mode; Battle keeps them sealed). In a network
## game the whole party must stand at the entrance; the host picks the seed and everybody
## builds the same dungeon. Rooms wake when a player walks in: magic barriers close the doors
## and monsters rise from coffins, drop from webs or climb out of the water until the room is
## clear. Traps (spike plates, swinging blades, fire jets, falling rocks) have tells and hurt
## monsters too. Chests and the boss drop weapons with a random enchantment and flasks
## (F drinks health, G mana). The boss fights in three phases in its arena; then a portal
## opens back to the vale and the next visit is harder. Death: co-op players rise again in
## the entrance hall; alone, the game over screen offers a retry.
##
## The host owns rooms, monsters, traps damage and loot; it tells the others with the RPCs at
## the bottom (they run on the "Dungeon" node under Game on every computer).

const ZONE_Y := 150.0
const ENTER_R := 3.6
const PARTY_R := 16.0
const DEFS := {
	"crypt": {name = "The Crypt of Greywatch", title = "The Crypt", short = "the Crypt", theme = "crypt", y = 200.0, boss = "bone_lord", boss_name = "the Bone Lord",
		mobs = ["skeleton", "skeleton", "skeleton_archer", "ghoul", "skeleton", "wraith", "skeleton_archer", "ghoul"], elite = ["wraith", "ghoul"], adds = ["skeleton", "skeleton_archer"],
		color = Color(0.45, 1.0, 0.6)},
	"caves": {name = "The Spider Caves", title = "Spider Caves", short = "the Spider Caves", theme = "caves", y = 250.0, boss = "spider_queen", boss_name = "the Spider Queen",
		mobs = ["spiderling", "spiderling", "giant_spider", "bat", "spiderling", "slime", "giant_spider", "bat"], elite = ["giant_spider"], adds = ["spiderling", "spiderling"],
		color = Color(0.75, 0.45, 1.0)},
	"ruins": {name = "The Sunken Ruins", title = "Sunken Ruins", short = "the Sunken Ruins", theme = "ruins", y = 300.0, boss = "stone_colossus", boss_name = "the Stone Colossus",
		mobs = ["slime", "slime", "wraith", "golem", "spirit", "treant", "wraith", "golem"], elite = ["golem", "treant"], adds = ["slime", "wraith"],
		color = Color(0.35, 0.95, 1.0)},   # SPELLS3 hook: wisp spirits haunt the ruins
}
const ORDER := ["crypt", "caves", "ruins"]
## A small premade list of enchantments for loot (same shape as a forged enchantment).
const ENCHANTS := [
	{name = "Emberbite", colors = ["#ff7a2a", "#ffd080"], bonusDamage = 4, swingMana = 0, onSwing = [], passive = null,
		onHit = [{type = "explosion", color = "#ff7a2a", at = "aim", radius = 1.6, damage = 6, knockback = 3, status = {type = "burn", duration = 2.0, strength = 0.4}}]},
	{name = "Frostfang", colors = ["#8fdcff", "#ffffff"], bonusDamage = 3, swingMana = 0, onSwing = [], passive = null,
		onHit = [{type = "explosion", color = "#8fdcff", at = "aim", radius = 1.4, damage = 4, knockback = 2, status = {type = "slow", duration = 2.0, strength = 0.6}}]},
	{name = "Stormcaller", colors = ["#9ab8ff", "#ffffff"], bonusDamage = 2, swingMana = 0, onSwing = [], passive = null,
		onHit = [{type = "chain", color = "#9ab8ff", jumps = 2, range = 7, damage = 6, status = {type = "stun", duration = 0.3, strength = 0.4}}]},
	{name = "Venomkiss", colors = ["#5fe04a", "#d8ff90"], bonusDamage = 2, swingMana = 0, onSwing = [], passive = null,
		onHit = [{type = "zone", color = "#5fe04a", at = "aim", radius = 2.0, duration = 3.0, dps = 4, heal = 0, pull = 0, lift = 0, status = {type = "poison", duration = 2.0, strength = 0.4}}]},
	{name = "Gravebane", colors = ["#ffe9a0", "#ffffff"], bonusDamage = 8, swingMana = 0, onSwing = [], passive = null,
		onHit = [{type = "explosion", color = "#ffe9a0", at = "aim", radius = 1.5, damage = 5, knockback = 4, status = null}]},
	{name = "Vampiric Edge", colors = ["#c01830", "#ff8090"], bonusDamage = 3, swingMana = 0, onSwing = [], passive = {stat = "lifesteal", amount = 0.25},
		onHit = [{type = "explosion", color = "#c01830", at = "aim", radius = 1.0, damage = 3, knockback = 1, status = null}]},
	{name = "Windstep", colors = ["#c8f0ff", "#ffffff"], bonusDamage = 2, swingMana = 0, onSwing = [], passive = {stat = "speed", amount = 0.25},
		onHit = [{type = "explosion", color = "#c8f0ff", at = "aim", radius = 1.6, damage = 3, knockback = 9, status = null}]},
]
const WEAPON_TYPES := ["sword", "axe", "hammer", "spear", "dagger", "bow"]

var game: Game
var active := ""                 # the built dungeon ("" = none)
var gen: DungeonGen
var kit: DungeonKit
var root: Node3D
var seed_v := 0
var level := {"crypt": 1, "caves": 1, "ruins": 1}
var cur_level := 1
var rooms_state: Array = []      # "idle" | "active" | "cleared"
var mobs := {}                   # host: room id -> Array[Enemy]
var waves := {}                  # host: room id -> waves left to spawn [[kind...], ...]
var boss: Enemy
var boss_phase := 0
var boss_max := 1.0
var boss_hp := 0.0               # what the HUD shows (clients get it from the puppet)
var boss_name := ""
var cleared := false
var opened := {}                 # chest id -> true
var visited := {}                # room id -> true (minimap)
var stats := {}
var flasks := {"hp": 1, "mana": 1}
var inside := false
var cur_room := -1
var cur_cor := -1
var last_id := ""
var t_now := 0.0
var _env: Environment
var _we: WorldEnvironment
var _valley_env: Environment
var _fade: ColorRect
var _fade_t := 0.0
var _fade_dir := 0.0
var _pending_tp := Vector3.INF
var _pending_yaw := 0.0
var _trap_hit := {}              # "trap:actor id" -> time of the last hit
var _rocks := {}                 # trap id -> {t, phase}
var _flask_nodes: Array = []
var _vis_t := 0.0
var _drip_t := 0.0
var _amb_t := 0.0
var _enter_req_t := 0.0
var _creatures_ok := -1
var _spawned := 0
var _party_msg_t := 0.0
var _wipe_t := 0.0
var _shot_done := false


func _init() -> void:
	name = "Dungeon"


func setup(g: Game) -> void:
	game = g
	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_fade)


func world() -> World:
	return game.main.get("world") as World


func def() -> Dictionary:
	return DEFS.get(active, DEFS.crypt)


static func in_zone(p: Vector3) -> bool:
	return p.y > ZONE_Y


func quality() -> int:
	var a = game.main.get("args")
	return int((a as Dictionary).get("quality", "2")) if a is Dictionary else 2


func entrances() -> Dictionary:
	return game.structures.get("dungeon_entrances") if game.structures.get("dungeon_entrances") is Dictionary else {}


# ================================================================ entrances and E
## The prompt line for E (or "").
func prompt() -> String:
	if game.state != "playing":
		return ""
	var p := game.player.global_position
	if not in_zone(p):
		var id := _near_entrance(p)
		if id == "":
			return ""
		if game.mode != "dungeon":
			return "[color=#c0b0a0]%s is sealed. Choose [b]Dungeons[/b] in the menu to explore it.[/color]" % DEFS[id].name
		return "[b]E[/b]  Enter %s  [color=#c0b0a0](level %d)[/color]" % [DEFS[id].name, level[id]]
	if active == "":
		return ""
	if _near_exit(p):
		return "[b]E[/b]  Climb back to the vale"
	if _near_portal(p):
		return "[b]E[/b]  Step through the portal"
	var ch := _near_chest(p)
	if ch >= 0:
		return "[b]E[/b]  Open the chest"
	var lw := _near_loose(p)
	if lw >= 0:
		return "[b]E[/b]  Push the loose stones"
	return ""


## E pressed: true if the dungeon used it.
func interact() -> bool:
	var p := game.player.global_position
	if not in_zone(p):
		var id := _near_entrance(p)
		if id == "":
			return false
		if game.mode != "dungeon":
			game.ui.feed("The way into %s is sealed with old wards. Play [b]Dungeons[/b] to break them." % DEFS[id].short)
			game.audio.play("fizzle", game.player.center())
			return true
		request_enter(id)
		return true
	if active == "":
		return false
	if _near_exit(p) or _near_portal(p):
		leave_local(_near_portal(p))
		return true
	var ch := _near_chest(p)
	if ch >= 0:
		if game.mp.puppet():
			d_req_chest.rpc_id(1, ch)
		else:
			_open_chest(ch)
		return true
	var lw := _near_loose(p)
	if lw >= 0:
		if game.mp.puppet():
			d_req_loose.rpc_id(1, lw)
		else:
			_all(&"d_loose", [lw])
		return true
	return false


func _near_entrance(p: Vector3) -> String:
	var es := entrances()
	for id in es:
		var e: Dictionary = es[id]
		if (e.pos as Vector3).distance_to(p) < ENTER_R:
			return id
	return ""


func _near_exit(p: Vector3) -> bool:
	if gen == null:
		return false
	var c: Dictionary = gen.cors[gen.rooms[gen.start_room].exit.cor]
	return gen.cor_point(c, c.len - 1.0).distance_to(p) < 3.0


func _near_portal(p: Vector3) -> bool:
	if gen == null or not cleared or kit.parts.portal == null:
		return false
	return (kit.parts.portal as Node3D).global_position.distance_to(p) < 3.0


func _near_chest(p: Vector3) -> int:
	if kit == null:
		return -1
	for id in kit.parts.chests:
		if opened.has(id):
			continue
		var ch: Dictionary = kit.parts.chests[id]
		if not (ch.node as Node3D).is_visible_in_tree():
			continue
		if (ch.pos as Vector3).distance_to(p) < 2.4 and _chest_unlocked(id):
			return id
	return -1


func _chest_unlocked(id: int) -> bool:
	var r: Dictionary = gen.rooms[id]
	return r.kind in ["treasure", "secret", "start"] or rooms_state[id] == "cleared"


func _near_loose(p: Vector3) -> int:
	if kit == null:
		return -1
	for cid in kit.parts.loose:
		var n: Node3D = kit.parts.loose[cid]
		if is_instance_valid(n) and n.global_position.distance_to(p) < 3.0:
			return cid
	return -1


# ================================================================ entering
func request_enter(id: String) -> void:
	if not game.mp.active:
		enter(id)
		return
	if game.mp.is_host:
		_host_enter(1, id)
	else:
		d_req_enter.rpc_id(1, id)


## Host: someone asks to go in. The whole party must stand at the entrance for a new dungeon;
## if the party is already inside this one, the asker simply joins them.
func _host_enter(pid: int, id: String) -> void:
	if active != "" and active != id:
		_tell(pid, "The party is in %s. Finish it first." % DEFS[active].short)
		return
	if active == id:
		d_go_in.rpc_id(pid, _start_pos(pid)) if pid != 1 else d_go_in(_start_pos(1))
		return
	var e: Dictionary = entrances()[id]
	var here := 0
	var total := 0
	for a in _players():
		if not a.alive:
			continue
		total += 1
		if (a.global_position as Vector3).distance_to(e.pos) < PARTY_R:
			here += 1
	if here < total:
		game.mp.feed_all("✦ The party must gather at the entrance of %s ([b]%d of %d[/b] wizards here)." % [DEFS[id].short, here, total])
		return
	var s := randi() % 1000000 + 1
	_all(&"d_open", [id, s, int(level[id])])


func _tell(pid: int, msg: String) -> void:
	if pid == 1:
		game.ui.feed(msg)
	else:
		game.mp.feed.rpc_id(pid, msg)


## Single player (and the network RPC): build and walk in.
func enter(id: String) -> void:
	d_open(id, randi() % 1000000 + 1, int(level[id]))


func _build(id: String, s: int, lvl: int) -> void:
	close()
	active = id
	last_id = id
	seed_v = s
	cur_level = lvl
	var d: Dictionary = DEFS[id]
	var t0 := Time.get_ticks_msec()
	gen = DungeonGen.make(d.theme, s, Vector3(0, d.y, 0))
	kit = DungeonKit.new()
	root = kit.build(gen, game.main, quality())
	kit.boss_extras(gen.rooms[gen.boss_room])
	if game.nav:
		# pathfinding mesh, baked on a worker thread (host only); monsters walk around room traps
		var avoid: Array = []
		for t in gen.traps:
			if int(t.room) >= 0:
				avoid.append({p = t.p, r = float(t.w) * 0.5})
		game.nav.bake_dungeon(root, avoid)
	rooms_state.clear()
	for r in gen.rooms:
		rooms_state.append("cleared" if r.kind in ["start", "treasure", "secret"] else "idle")
	mobs.clear()
	waves.clear()
	opened.clear()
	visited.clear()
	_rocks.clear()
	_trap_hit.clear()
	boss = null
	boss_phase = 0
	boss_hp = 0.0
	cleared = false
	stats = {t0 = Time.get_ticks_msec(), kills = 0, chests = 0, loot = [], deaths = 0}
	BossLedger.begin_run()   # BOSS: the Archivist answers the spells of this run
	_make_env(d.theme)
	print("dungeon: built %s seed %d level %d: %d rooms, %d corridors, %d traps in %d ms" % [id, s, lvl,
		gen.rooms.size(), gen.cors.size(), gen.traps.size(), Time.get_ticks_msec() - t0])


## Free the dungeon (its monsters too) and go back to the valley look.
func close() -> void:
	if root and is_instance_valid(root):
		root.queue_free()
	root = null
	gen = null
	kit = null
	if game.nav:
		game.nav.clear_dungeon()
	if active != "" and not game.mp.puppet():
		for rid in mobs:
			for e in mobs[rid]:
				if is_instance_valid(e) and e.alive:
					e.remove_me = true
	active = ""
	mobs.clear()
	boss = null
	for f in _flask_nodes:
		if is_instance_valid(f.node):
			f.node.queue_free()
	_flask_nodes.clear()
	_set_inside(false)


func _start_pos(pid: int) -> Vector3:
	var r: Dictionary = gen.rooms[gen.start_room]
	var n: Vector3 = r.exit.n
	var side := Vector3(-n.z, 0, n.x)
	var k := (pid % 5) - 2
	return r.c + n * (minf(r.ext.x, r.ext.y) * 0.4) + side * k * 1.2 + Vector3(0, 0.1, 0)


func _start_yaw() -> float:
	var n: Vector3 = -(gen.rooms[gen.start_room].exit.n as Vector3)
	return atan2(-n.x, -n.z)


## Fade to black, move the local player, fade in.
func teleport(pos: Vector3, yaw: float) -> void:
	_pending_tp = pos
	_pending_yaw = yaw
	_fade_dir = 1.0
	_fade_t = 0.0


func leave_local(portal: bool) -> void:
	var es := entrances()
	var e: Dictionary = es.get(active, {})
	if e.is_empty():
		return
	if portal and not stats.get("rewarded", false):
		stats.rewarded = true
	game.audio.sfx("blink" if portal else "step_stone", game.player.center())
	teleport((e.out as Vector3) + Vector3(0, 0.15, 0), e.yaw)
	if game.mp.puppet():
		d_left.rpc_id(1)


## Everybody in the valley again: the host closes the dungeon after a moment.
func _check_empty(dt: float) -> void:
	if active == "" or game.mp.puppet():
		return
	var any := false
	for a in _players():
		if in_zone(a.global_position):
			any = true
	if any or _pending_tp != Vector3.INF:
		_wipe_t = 0.0
		return
	_wipe_t += dt
	if _wipe_t > 2.0:
		_wipe_t = 0.0
		_all(&"d_close", [])


# ================================================================ per frame
func _process(dt: float) -> void:
	if game == null:
		return
	t_now += dt
	if not _shot_done and game.state == "playing":
		_shot_setup()
	_fade_tick(dt)
	var p := game.player.global_position
	_set_inside(in_zone(p) and active != "" and game.state != "menu" and game.state != "lobby")
	if active == "" or gen == null:
		return
	_where(p)
	_vis_t -= dt
	if _vis_t <= 0.0:
		_vis_t = 0.15
		_visibility()
	_traps_tick(dt)
	_ambient_fx(dt)
	_flasks_tick(dt)
	_hud()
	if game.state == "playing" or game.state == "dead" or (game.mp.active and game.state == "paused"):
		if not game.mp.puppet():
			_rooms_tick(dt)
			_boss_tick(dt)
			_check_empty(dt)


func _fade_tick(dt: float) -> void:
	if _fade_dir > 0.0:
		_fade_t += dt / 0.35
		if _fade_t >= 1.0:
			_fade_t = 1.0
			_fade_dir = -1.0
			if _pending_tp != Vector3.INF:
				var pl := game.player
				pl.global_position = _pending_tp
				pl.velocity = Vector3.ZERO
				pl.yaw = _pending_yaw
				pl.pitch = 0.0
				_pending_tp = Vector3.INF
				_set_inside(in_zone(pl.global_position) and active != "")
				_visibility()
				if inside:
					game.ui.toast("✦ [b]%s[/b] ✦" % def().name)
					_enter_music_sting()
	elif _fade_dir < 0.0:
		_fade_t -= dt / 0.7
		if _fade_t <= 0.0:
			_fade_t = 0.0
			_fade_dir = 0.0
	_fade.color.a = clampf(_fade_t, 0.0, 1.0)


func _enter_music_sting() -> void:
	game.audio.play("page", game.player.center(), 0.3)


func _where(p: Vector3) -> void:
	cur_room = gen.room_at(p)
	cur_cor = -1
	if cur_room < 0:
		var best := 2.5
		for c in gen.cors:
			var d := _cor_dist(c, p)
			if d < best:
				best = d
				cur_cor = c.id
	if cur_room >= 0:
		visited[cur_room] = true


func _cor_dist(c: Dictionary, p: Vector3) -> float:
	var a: Vector3 = c.p0
	var b: Vector3 = (c.p0 as Vector3) + (c.dir as Vector3) * float(c.len)
	var q := Geometry2D.get_closest_point_to_segment(Vector2(p.x, p.z), Vector2(a.x, a.z), Vector2(b.x, b.z))
	var d := q.distance_to(Vector2(p.x, p.z)) - float(c.w) * 0.5
	var y := gen.cor_point(c, Vector2(a.x, a.z).distance_to(q)).y
	if p.y < y - 1.0 or p.y > y + DungeonGen.DOOR_TOP + 1.0:
		return INF
	return maxf(d, 0.0)


## Only the rooms around the party are drawn (and lit).
func _visibility() -> void:
	if kit == null:
		return
	var show_rooms := {}
	var show_cors := {}
	if inside:
		var base_rooms: Array = []
		if cur_room >= 0:
			base_rooms.append(cur_room)
		if cur_cor >= 0:
			var c: Dictionary = gen.cors[cur_cor]
			base_rooms.append(c.a)
			if c.b >= 0:
				base_rooms.append(c.b)
			show_cors[cur_cor] = true
		if base_rooms.is_empty():
			# between places: show the nearest room
			var best := INF
			var bid := 0
			for r in gen.rooms:
				var d: float = (r.c as Vector3).distance_to(game.player.global_position)
				if d < best:
					best = d
					bid = r.id
			base_rooms.append(bid)
		for rid in base_rooms:
			show_rooms[rid] = true
			for dr in gen.rooms[rid].doors:
				show_cors[dr.cor] = true
				if dr.to >= 0 and not (dr.secret and kit.parts.loose.has(dr.cor)):
					show_rooms[dr.to] = true
	for i in kit.parts.rooms.size():
		(kit.parts.rooms[i] as Node3D).visible = show_rooms.has(i)
	for i in kit.parts.cors.size():
		(kit.parts.cors[i] as Node3D).visible = show_cors.has(i)
	# a few lights near the camera may cast shadows (quality 2)
	if quality() >= 2:
		var cam := game.player.global_position
		var lights: Array = []
		for l in kit.parts.lights:
			if is_instance_valid(l) and (l as Light3D).is_visible_in_tree():
				(l as Light3D).shadow_enabled = false
				if not l.has_meta("fill"):
					lights.append(l)
		lights.sort_custom(func(a, b): return (a as Node3D).global_position.distance_squared_to(cam) < (b as Node3D).global_position.distance_squared_to(cam))
		for i in mini(2, lights.size()):
			(lights[i] as Light3D).shadow_enabled = true
	# others in a different place than me are hidden (players and monsters)
	var me := inside
	for a in game.actors:
		if a == game.player or not is_instance_valid(a):
			continue
		(a as Node3D).visible = in_zone(a.global_position) == me


func _set_inside(on: bool) -> void:
	if on == inside:
		return
	inside = on
	var w := world()
	if w == null:
		return
	if _we == null:
		for n in w.find_children("*", "WorldEnvironment", true, false):
			_we = n
		_valley_env = _we.environment if _we else null
	if _we:
		_we.environment = _env if on and _env else _valley_env
	w.visible = not on
	game.structures.visible = not on
	game.foliage.visible = not on
	if game.audio.has_method("set_dungeon"):
		game.audio.call("set_dungeon", def().theme if on else "")


func _make_env(theme: String) -> void:
	var q := quality()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.0, 0.0, 0.0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var amb := {"crypt": Color(0.42, 0.5, 0.48), "caves": Color(0.42, 0.38, 0.55), "ruins": Color(0.36, 0.52, 0.52)}[theme] as Color
	e.ambient_light_color = amb
	e.ambient_light_energy = 0.16
	e.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	e.tonemap_mode = Environment.TONE_MAPPER_ACES
	e.tonemap_exposure = 1.4
	e.tonemap_white = 6.0
	e.glow_enabled = true
	e.glow_normalized = true
	e.glow_intensity = 0.8
	e.glow_strength = 1.0
	e.glow_bloom = 0.05
	e.glow_hdr_threshold = 0.9
	e.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	for i in 7:
		e.set_glow_level(i, 1.0 if i in [1, 2, 3, 4, 5] else 0.0)
	e.ssao_enabled = q >= 1
	e.ssao_radius = 1.2
	e.ssao_intensity = 2.2
	e.ssao_power = 1.5
	e.ssil_enabled = q >= 2
	e.ssil_radius = 4.0
	e.ssil_intensity = 1.2
	e.ssr_enabled = q >= 2
	e.ssr_max_steps = 48
	e.ssr_fade_in = 0.15
	e.ssr_fade_out = 2.0
	e.ssr_depth_tolerance = 0.3
	e.fog_enabled = true
	e.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	e.fog_light_color = amb * 0.06
	e.fog_density = 0.022
	e.fog_sky_affect = 0.0
	e.volumetric_fog_enabled = q >= 2
	e.volumetric_fog_density = 0.018 if theme != "caves" else 0.024
	e.volumetric_fog_albedo = Color(0.72, 0.76, 0.8)
	e.volumetric_fog_emission = amb * 0.004
	e.volumetric_fog_anisotropy = 0.45
	e.volumetric_fog_length = 48.0
	e.volumetric_fog_detail_spread = 2.0
	e.volumetric_fog_ambient_inject = 0.15
	e.volumetric_fog_temporal_reprojection_enabled = true
	e.adjustment_enabled = true
	e.adjustment_saturation = {"crypt": 0.82, "caves": 0.95, "ruins": 0.92}[theme]
	e.adjustment_contrast = 1.08
	_env = e


# ================================================================ rooms and monsters (host)
func _players() -> Array:
	var out: Array = [game.player]
	for rp in game.mp.peers.values():
		if is_instance_valid(rp):
			out.append(rp)
	return out


func _creatures() -> bool:
	if _creatures_ok < 0:
		_creatures_ok = 0
		var sc: Script = load("res://scripts/enemy.gd")
		for pr in sc.get_script_property_list():
			if pr.name == "creature":
				_creatures_ok = 1
	return _creatures_ok == 1


func _party_size() -> int:
	return maxi(1, _players().size())


func _rooms_tick(dt: float) -> void:
	var pl := _players()
	for r in gen.rooms:
		var st: String = rooms_state[r.id]
		if st == "idle" and r.kind in ["combat", "elite", "ambush", "boss"]:
			for a in pl:
				if a.alive and gen.room_at(a.global_position) == r.id:
					# well inside, not on the threshold
					var far := true
					for dr in r.doors:
						if Vector2(dr.p.x - a.global_position.x, dr.p.z - a.global_position.z).length() < 2.6:
							far = false
					if far:
						_activate(r)
						break
		elif st == "active":
			var list: Array = mobs.get(r.id, [])
			var alive_n := 0
			for e in list:
				if is_instance_valid(e) and e.alive:
					alive_n += 1
			var wl: Array = waves.get(r.id, [])
			if alive_n <= 1 and not wl.is_empty():
				_spawn_wave(r, wl.pop_front())
			elif alive_n == 0 and wl.is_empty() and r.kind != "boss":
				_all(&"d_room", [r.id, "cleared"])
			# a party wipe or everyone left: the room goes back to sleep
			var anyone := false
			for a in pl:
				if a.alive and in_zone(a.global_position) and (gen.room_at(a.global_position, 3.0) == r.id or _cor_near_room(a.global_position, r.id)):
					anyone = true
			if not anyone:
				_wipe_room(r)


func _cor_near_room(p: Vector3, rid: int) -> bool:
	for dr in gen.rooms[rid].doors:
		if _cor_dist(gen.cors[dr.cor], p) < 0.5:
			return true
	return false


func _wipe_room(r: Dictionary) -> void:
	for e in mobs.get(r.id, []):
		if is_instance_valid(e) and e.alive:
			e.remove_me = true
	mobs.erase(r.id)
	waves.erase(r.id)
	if r.kind == "boss":
		boss = null
		boss_phase = 0
	_all(&"d_room", [r.id, "idle"])


func _activate(r: Dictionary) -> void:
	_all(&"d_room", [r.id, "active"])
	var d := def()
	var n_party := _party_size()
	var tier := clampi(cur_level - 1 + int(r.depth) / 3, 0, 4)
	var lvl := 1.0 + (cur_level - 1) * 0.35 + int(r.depth) * 0.08
	var kinds: Array = []
	if r.kind == "boss":
		var bk: String = d.boss
		if active == "crypt" and cur_level % 2 == 0:
			bk = "lich"
		bk = ArchivistAI.dungeon_boss(active, cur_level, bk)   # BOSS: the Archivist (and -- --boss <kind>)
		_spawn_boss(r, bk, tier, lvl)
		waves[r.id] = []
		return
	var base := 3 + int(r.depth) / 2 + (1 if r.kind == "ambush" else 0)
	var count := mini(12, roundi(base * (1.0 + 0.55 * (n_party - 1))))
	var pool: Array = d.mobs
	for i in count:
		kinds.append(pool[(i * 3 + int(r.chain)) % pool.size()])
	if r.kind == "elite":
		kinds[0] = "elite:" + String(d.elite[int(r.chain) % d.elite.size()])
		if n_party > 2:
			kinds[1] = "elite:" + String(d.elite[(int(r.chain) + 1) % d.elite.size()])
	var w1 := kinds.slice(0, ceili(count * 0.6)) if count > 4 else kinds
	var w2 := kinds.slice(w1.size()) if count > 4 else []
	waves[r.id] = [w2] if not w2.is_empty() else []
	mobs[r.id] = []
	_spawn_wave(r, w1, tier, lvl)
	game.mp.feed_all("☠ [b]The %s wakes![/b]" % _room_word(r))


func _room_word(r: Dictionary) -> String:
	match r.kind:
		"elite": return "elite guard"
		"ambush": return "dead" if active == "crypt" else ("nest" if active == "caves" else "deep")
	return "chamber" if active != "caves" else "cave"


func _spawn_wave(r: Dictionary, kinds: Array, tier := -1, lvl := -1.0) -> void:
	if tier < 0:
		tier = clampi(cur_level - 1 + int(r.depth) / 3, 0, 4)
	if lvl < 0.0:
		lvl = 1.0 + (cur_level - 1) * 0.35 + int(r.depth) * 0.08
	var spots: Array = []
	# ambush sources first (coffins, webs, water), then free spots
	for a in r.ambush:
		spots.append(a)
	var sp: Array = r.spawns.duplicate()
	for k in sp.size():
		spots.append({pos = sp[(k + _spawned) % sp.size()], src = "floor", yaw = 0.0})
	for i in kinds.size():
		var kind: String = kinds[i]
		var elite := kind.begins_with("elite:")
		if elite:
			kind = kind.substr(6)
		var s: Dictionary = spots[(i + _spawned) % spots.size()]
		var pos: Vector3 = s.pos + Vector3(randf_range(-0.5, 0.5), 0.1, randf_range(-0.5, 0.5))
		if s.src == "ceiling" or s.src == "web":
			pos.y = float(r.c.y) + minf(float(r.H) - 1.2, 5.5)
		_all(&"d_rise", [r.id, s.pos, String(s.src)])
		var e := _spawn(kind, pos, tier, lvl, elite, false, r)
		mobs[r.id].append(e)
		_spawned += 1


func _spawn(kind: String, pos: Vector3, tier: int, lvl: float, elite: bool, is_boss: bool, r: Dictionary) -> Enemy:
	var opts := {pos = pos, tier = tier, creature = kind, team = 1, level = lvl, elite = elite, boss = is_boss,
		home = r.c, leash = maxf(r.ext.x, r.ext.y) + 5.0, droom = r.id}
	if not _creatures():
		# without the creature models a knight stands in for every monster
		opts.knight = true
		opts.erase("creature")
		if is_boss:
			opts.erase("knight")
			opts.kit = ["meteor", "frostShards", "voidOrb", "stoneWall"]
			opts.name = String(def().boss_name).capitalize()
	var e := game.spawn_bot(opts)
	if not _creatures():
		var f := (1.0 + 0.35 * (_party_size() - 1)) * (1.0 + 0.25 * (cur_level - 1)) * (1.6 if elite else 1.0) * (3.0 if is_boss else 1.0)
		e.max_hp *= f
		e.hp = e.max_hp
	e.set_meta("droom", r.id)
	return e


func _spawn_boss(r: Dictionary, kind: String, tier: int, lvl: float) -> void:
	var back := -(r.doors[0].n as Vector3)
	var pos: Vector3 = r.c + back * (float(r.ext.x) - 4.0) + Vector3(0, 0.8, 0)
	boss = _spawn(kind, pos, mini(4, tier + 1), lvl + 0.5, false, true, r)
	mobs[r.id] = [boss]
	boss_phase = 1
	boss_max = boss.max_hp
	boss_name = boss.display_name if boss.display_name != "" else String(def().boss_name)
	_all(&"d_boss", [boss.net_id, boss_name, 1])
	game.mp.feed_all("☠ [b][color=#ff9a40]%s awakens![/color][/b]" % boss_name.capitalize())


func _boss_tick(_dt: float) -> void:
	if boss == null or not is_instance_valid(boss):
		return
	var r: Dictionary = gen.rooms[gen.boss_room]
	if not boss.alive:
		if not cleared:
			_finish()
		return
	var f := boss.hp / maxf(1.0, boss.max_hp)
	var want := 1 if f > 0.66 else (2 if f > 0.33 else 3)
	if want > boss_phase:
		boss_phase = want
		_all(&"d_boss", [boss.net_id, boss_name, want])
		# adds join the fight at each new phase
		var d := def()
		var n := 2 + _party_size() + (1 if want == 3 else 0)
		var kinds: Array = []
		for i in n:
			kinds.append(d.adds[i % d.adds.size()])
		_spawn_wave(r, kinds)
		if want == 3:
			game.vfx.shake = minf(1.0, game.vfx.shake + 0.6)


func _finish() -> void:
	cleared = true
	level[active] = int(level[active]) + 1
	var secs := (Time.get_ticks_msec() - int(stats.t0)) / 1000
	_all(&"d_cleared", [active, secs, int(stats.kills), int(level[active])])
	_all(&"d_room", [gen.boss_room, "cleared"])
	_open_chest(gen.boss_room, true)


func on_enemy_death(e: Enemy) -> void:
	if active == "" or not in_zone(e.global_position):
		return
	stats.kills = int(stats.get("kills", 0)) + 1


# ================================================================ traps
func _trap_time() -> float:
	return game.mp.host_time() if game.mp.active else t_now


func _traps_tick(dt: float) -> void:
	var tt := _trap_time()
	var host := not game.mp.puppet()
	for t in gen.traps:
		var d: Dictionary = kit.parts.traps.get(t.id, {})
		if d.is_empty():
			continue
		var node: Node3D = d.node
		if not node.is_visible_in_tree() and not host:
			continue
		var ph := fposmod(tt + float(t.phase), float(t.period)) / float(t.period)
		match t.kind:
			"spikes": _spikes(t, d, ph, host)
			"blade": _blade(t, d, tt, host)
			"fire": _firejet(t, d, ph, host)
			"vent":
				var on: bool = boss_phase >= 3 and rooms_state[t.room] == "active"
				_vent(t, d, ph if on else 0.0, host and on)
			"rocks": _rockfall(t, d, dt, host)


func _hurt_in(t: Dictionary, center: Vector3, half: Vector3, basis: Basis, dmg: float, push: Vector3, status := {}, cd := 0.9) -> void:
	for a in game.actors:
		if not is_instance_valid(a) or not a.alive:
			continue
		var lp: Vector3 = basis.inverse() * (a.global_position - center)
		if absf(lp.x) < half.x + a.radius and absf(lp.z) < half.z + a.radius and lp.y > -half.y - 1.8 and lp.y < half.y:
			var key := "%d:%d" % [t.id, a.get_instance_id()]
			if t_now - float(_trap_hit.get(key, -99.0)) < cd:
				continue
			_trap_hit[key] = t_now
			if a is Player and (a as Player).practice_immortal and a.hp - dmg < 1.0:
				a.hp = maxf(1.0, a.hp)
			a.take_damage(dmg, null, Color("ff7050"))
			if push != Vector3.ZERO:
				a.knockback(push.normalized(), push.length())
			if not status.is_empty():
				a.apply_status(status, null)


func _spikes(t: Dictionary, d: Dictionary, ph: float, host: bool) -> void:
	var sp: Node3D = d.spikes
	# 0 .. 0.55 down, 0.55 .. 0.75 peek (the tell: click and dust), 0.75 .. 0.92 up, then down
	var y := -0.55
	if ph > 0.55 and ph < 0.75:
		y = -0.42 + sin(ph * 90.0) * 0.02
	elif ph >= 0.75 and ph < 0.92:
		y = lerpf(-0.42, 0.0, clampf((ph - 0.75) / 0.03, 0.0, 1.0))
	elif ph >= 0.92:
		y = lerpf(0.0, -0.55, clampf((ph - 0.92) / 0.08, 0.0, 1.0))
	var was: float = d.get("was", 0.0)
	d.was = ph
	sp.position.y = y
	var node: Node3D = d.node
	if node.is_visible_in_tree():
		if was < 0.55 and ph >= 0.55:
			game.audio.sfx("metal", node.global_position, 0.35, 1.6)
			game.vfx.burst(node.global_position + Vector3(0, 0.1, 0), 10, Color("8a7a66"), Color("5a5048"), 1.0, 0.8, 0.8, Vector3.UP, 1.0, {additive = false, spread = 2.0})
		if was < 0.75 and ph >= 0.75:
			game.audio.sfx("spikes", node.global_position, 0.85)
	if host and ph >= 0.76 and ph < 0.9:
		_hurt_in(t, node.global_position + Vector3(0, 0.5, 0), Vector3(float(t.w) * 0.5 - 0.1, 0.6, 1.2), node.global_basis, 22.0 + cur_level * 3.0, Vector3(0, 6.0, 0))


func _blade(t: Dictionary, d: Dictionary, tt: float, host: bool) -> void:
	var piv: Node3D = d.pivot
	var w := TAU / float(t.period)
	var ang := 0.48 * sin(tt * w + float(t.phase))
	piv.rotation.z = ang
	var node: Node3D = d.node
	var near_bottom := absf(ang) < 0.18
	var was: bool = d.get("was", false)
	d.was = near_bottom
	if near_bottom and not was and node.is_visible_in_tree():
		game.audio.sfx("pendulum", node.global_position + Vector3(0, 1.0, 0), 0.75)
	if host and absf(ang) < 0.32:
		var blade_pos := node.global_position + node.global_basis * Vector3(sin(ang) * 3.3, DungeonGen.DOOR_TOP - 0.15 - cos(ang) * 3.3, 0)
		var vel := node.global_basis * Vector3(cos(tt * w + float(t.phase)) * 8.0, 2.0, 0)
		_hurt_in(t, blade_pos + Vector3(0, 0.6, 0), Vector3(0.9, 0.9, 0.35), node.global_basis, 26.0 + cur_level * 3.0, vel, {}, 0.8)


func _firejet(t: Dictionary, d: Dictionary, ph: float, host: bool) -> void:
	var node: Node3D = d.node
	var l: OmniLight3D = d.light
	# 0 .. 0.5 quiet, 0.5 .. 0.68 sputter (tell), 0.68 .. 0.95 roaring jets
	var vis := node.is_visible_in_tree()
	var was: float = d.get("was", 0.0)
	d.was = ph
	if ph > 0.5 and ph < 0.68:
		l.light_energy = 0.4 + randf() * 0.5
		if vis and randf() < 0.5:
			for noz in d.nozzles:
				var np: Vector3 = (noz as Node3D).global_position
				game.vfx.glow(np, (noz as Node3D).global_basis.z * 2.0 + Vector3(randf() - 0.5, randf(), randf() - 0.5), Color(1.0, 0.6, 0.2), 0.12, 0.3)
		if was <= 0.5 and vis:
			game.audio.sfx("fire_cast", node.global_position, 0.35, 0.6)
	elif ph >= 0.68 and ph < 0.95:
		l.light_energy = 3.5 + randf() * 1.2
		if vis:
			for noz in d.nozzles:
				var np2: Vector3 = (noz as Node3D).global_position
				var dirv: Vector3 = (noz as Node3D).global_basis.z
				for k in 3:
					game.vfx.flame(np2 + dirv * 0.2, dirv * randf_range(7.0, 10.0) + Vector3(randf() - 0.5, randf() * 0.6, randf() - 0.5), Color(1.0, 0.5, 0.15), randf_range(0.35, 0.6), 0.28)
			if was < 0.68:
				game.audio.sfx("firejet", node.global_position, 0.9)
		if host:
			_hurt_in(t, node.global_position + Vector3(0, 1.0, 0), Vector3(DungeonGen.DOOR_W * 0.5, 0.6, 0.5), node.global_basis, 14.0 + cur_level * 2.0,
				Vector3.ZERO, {type = "burn", duration = 2.0, strength = 0.4}, 0.5)
	else:
		l.light_energy = 0.0


func _vent(t: Dictionary, d: Dictionary, ph: float, host: bool) -> void:
	var node: Node3D = d.node
	var l: OmniLight3D = d.light
	var vis := node.is_visible_in_tree()
	if ph > 0.45 and ph < 0.62:
		l.light_energy = 0.6
		if vis and randf() < 0.6:
			game.vfx.glow(node.global_position + Vector3(randf() - 0.5, 0.1, randf() - 0.5), Vector3(0, 2.5, 0), Color(1.0, 0.5, 0.2), 0.15, 0.4)
	elif ph >= 0.62 and ph < 0.85:
		l.light_energy = 4.0
		if vis:
			for k in 4:
				game.vfx.flame(node.global_position + Vector3(randf() - 0.5, 0.2, randf() - 0.5) * 0.8, Vector3(randf() - 0.5, randf_range(7.0, 10.0), randf() - 0.5), Color(1.0, 0.45, 0.12), randf_range(0.5, 0.8), 0.35)
		if host:
			_hurt_in(t, node.global_position + Vector3(0, 1.5, 0), Vector3(0.9, 1.5, 0.9), Basis(), 12.0 + cur_level * 2.0, Vector3(0, 5.0, 0), {type = "burn", duration = 2.0, strength = 0.4}, 0.5)
	else:
		l.light_energy = 0.0


func _rockfall(t: Dictionary, d: Dictionary, dt: float, host: bool) -> void:
	var st: Dictionary = _rocks.get(t.id, {})
	var node: Node3D = d.node
	if host and st.is_empty():
		var trig := false
		if t.arena:
			trig = boss_phase >= 2 and rooms_state[t.room] == "active" and fposmod(_trap_time() + float(t.phase), float(t.period)) < dt * 1.5
		else:
			for a in _players():
				if a.alive and (a.global_position as Vector3).distance_to(node.global_position) < 3.2 and absf(a.global_position.y - node.global_position.y) < 2.0:
					trig = true
		if trig:
			_all(&"d_rocks", [t.id])
	if st.is_empty():
		return
	st.t = float(st.t) + dt
	var tel := 1.3
	var sh: MeshInstance3D = d.shadow
	var sm := sh.material_override as StandardMaterial3D
	if st.t < tel:
		# tell: rumble, dust trickling down and a shadow growing on the floor
		sm.albedo_color.a = 0.7 * st.t / tel
		sh.scale = Vector3.ONE * lerpf(0.3, 1.0, st.t / tel)
		if node.is_visible_in_tree() and randf() < 0.6:
			game.vfx.smoke(node.global_position + Vector3(randf_range(-1.0, 1.0), float(d.top) - 0.2, randf_range(-1.0, 1.0)), Vector3(0, -2.5, 0), Color("8a7d6c"), 0.4, 1.2, 0.5)
	else:
		var f: float = (float(st.t) - tel) / 0.45
		for i in (d.rocks as Array).size():
			var rm: MeshInstance3D = d.rocks[i]
			rm.visible = f < 2.5
			var off := Vector3(cos(i * 2.1) * 1.0, 0, sin(i * 2.1) * 1.0) * (0.3 + 0.15 * i)
			var yy: float = lerpf(float(d.top), 0.15, clampf(f - i * 0.08, 0.0, 1.0))
			rm.position = off + Vector3(0, yy, 0)
			rm.rotation = Vector3(i, f * 3.0 + i, 0)
		if not st.get("hit", false) and f >= 1.0:
			st.hit = true
			if node.is_visible_in_tree():
				game.vfx.burst(node.global_position + Vector3(0, 0.3, 0), 30, Color("8a7d6c"), Color("5a5048"), 4.0, 1.0, 1.0, Vector3.UP, 1.0, {additive = false, spread = 2.0})
				game.audio.sfx("rockfall", node.global_position, 1.0)
				game.audio.sfx("debris", node.global_position, 0.7, 0.8)
				if game.player.global_position.distance_to(node.global_position) < 10.0:
					game.vfx.shake = minf(1.0, game.vfx.shake + 0.35)
			if host:
				_hurt_in(t, node.global_position + Vector3(0, 1.0, 0), Vector3(2.4, 1.2, 2.4), Basis(), 30.0 + cur_level * 4.0, Vector3(0, 3.0, 0), {type = "stun", duration = 0.6, strength = 0.5}, 2.0)
		sm.albedo_color.a = maxf(0.0, 0.7 - (st.t - tel) * 0.8)
		if st.t > tel + 6.0:
			for rm in d.rocks:
				(rm as Node3D).visible = false
			_rocks.erase(t.id)
			return
	_rocks[t.id] = st


# ================================================================ chests, loot and flasks
func _open_chest(id: int, boss_chest := false) -> void:
	if opened.has(id) and not boss_chest:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v * 13 + id * 7 + cur_level
	var r: Dictionary = gen.rooms[id]
	var rich: bool = r.chest.get("rich", false)
	var loot: Array = []
	var weapon_chance := 1.0 if rich else 0.55
	if rng.randf() < weapon_chance:
		loot.append({kind = "weapon", type = WEAPON_TYPES[rng.randi() % WEAPON_TYPES.size()], ench = rng.randi() % ENCHANTS.size()})
	var nf := rng.randi_range(1, 2) + (1 if rich else 0)
	for i in nf:
		loot.append({kind = "flask", what = "hp" if rng.randf() < 0.6 else "mana"})
	if boss_chest:
		loot.append({kind = "weapon", type = WEAPON_TYPES[rng.randi() % WEAPON_TYPES.size()], ench = rng.randi() % ENCHANTS.size()})
	_all(&"d_chest", [id, loot])


func _spawn_loot(id: int, loot: Array) -> void:
	var ch: Dictionary = kit.parts.chests.get(id, {})
	if ch.is_empty():
		return
	var node: Node3D = ch.node
	var fwd := node.global_basis.z
	var side := node.global_basis.x
	var base: Vector3 = (ch.pos as Vector3) + fwd * 1.3
	for i in loot.size():
		var it: Dictionary = loot[i]
		var p: Vector3 = base + side * (i - (loot.size() - 1) * 0.5) * 0.9
		if it.kind == "weapon":
			var en: Dictionary = (ENCHANTS[int(it.ench) % ENCHANTS.size()] as Dictionary).duplicate(true)
			game._add_pickup({type = it.type, enchant = en}, p)
			stats.loot.append("%s · %s" % [Weapons.DATA[it.type].name, en.name])
		else:
			_add_flask(String(it.what), p)
			stats.loot.append("Flask of %s" % ("health" if it.what == "hp" else "mana"))


func _add_flask(what: String, p: Vector3) -> void:
	var n := Node3D.new()
	n.position = p
	root.add_child(n)
	var col := Color(0.9, 0.15, 0.12) if what == "hp" else Color(0.2, 0.4, 1.0)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.8, 0.9, 0.9, 0.35)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.05
	glass.metallic_specular = 0.9
	var liquid := StandardMaterial3D.new()
	liquid.albedo_color = col
	liquid.emission_enabled = true
	liquid.emission = col
	liquid.emission_energy_multiplier = 1.6
	var holder := Node3D.new()
	n.add_child(holder)
	var body := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.16
	sm.height = 0.3
	body.mesh = sm
	body.material_override = glass
	body.position.y = 0.16
	holder.add_child(body)
	var liq := MeshInstance3D.new()
	var sm2 := SphereMesh.new()
	sm2.radius = 0.13
	sm2.height = 0.22
	liq.mesh = sm2
	liq.material_override = liquid
	liq.position.y = 0.14
	holder.add_child(liq)
	var neck := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.045
	cm.bottom_radius = 0.06
	cm.height = 0.14
	neck.mesh = cm
	neck.material_override = glass
	neck.position.y = 0.36
	holder.add_child(neck)
	var cork := MeshInstance3D.new()
	var cm2 := CylinderMesh.new()
	cm2.top_radius = 0.05
	cm2.bottom_radius = 0.045
	cm2.height = 0.06
	cork.mesh = cm2
	cork.material_override = DungeonKit.mat("crypt", "wood")
	cork.position.y = 0.45
	holder.add_child(cork)
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = 0.7
	l.omni_range = 2.2
	l.position.y = 0.4
	n.add_child(l)
	_flask_nodes.append({node = n, what = what, holder = holder, t = randf() * 5.0})


func _flasks_tick(dt: float) -> void:
	var pp := game.player.global_position
	for f in _flask_nodes.duplicate():
		var n: Node3D = f.node
		if not is_instance_valid(n):
			_flask_nodes.erase(f)
			continue
		f.t = float(f.t) + dt
		(f.holder as Node3D).position.y = 0.25 + sin(float(f.t) * 2.2) * 0.07
		(f.holder as Node3D).rotation.y = float(f.t) * 1.2
		if game.player.alive and n.global_position.distance_to(pp) < 1.4:
			flasks[f.what] = int(flasks[f.what]) + 1
			game.audio.play("pickup", n.global_position)
			game.ui.toast("✦ A flask of [b]%s[/b]   ([b]%s[/b] to drink)" % ["health" if f.what == "hp" else "mana", "F" if f.what == "hp" else "G"])
			n.queue_free()
			_flask_nodes.erase(f)


func drink(what: String) -> void:
	var p := game.player
	if not p.alive or int(flasks.get(what, 0)) <= 0:
		game.ui.ptt("bad", "No flask of %s left" % ("health" if what == "hp" else "mana"))
		return
	if what == "hp" and p.hp >= p.max_hp - 1.0:
		game.ui.ptt("bad", "You are already in full health")
		return
	flasks[what] = int(flasks[what]) - 1
	if what == "mana":
		p.mana = minf(p.max_mana, p.mana + 60.0)
	if game.mp.puppet():
		d_drink.rpc_id(1, what)
	elif what == "hp":
		p.heal(50.0)
	game.audio.sfx("heal", p.center(), 0.6)
	var c := Color(1.0, 0.3, 0.25) if what == "hp" else Color(0.35, 0.55, 1.0)
	for i in 14:
		game.vfx.glow(p.global_position + Vector3(randf_range(-0.5, 0.5), randf_range(0.2, 1.6), randf_range(-0.5, 0.5)), Vector3(0, 1.5, 0), c, 0.15, 0.7)


# ================================================================ ambience
func _ambient_fx(dt: float) -> void:
	if not inside:
		return
	_drip_t -= dt
	if _drip_t <= 0.0:
		_drip_t = randf_range(0.25, 0.7)
		var p := game.player.global_position
		var r: Dictionary = gen.rooms[cur_room] if cur_room >= 0 else {}
		if not r.is_empty():
			# a drop from the ceiling somewhere near
			var q := p + Vector3(randf_range(-7, 7), 0, randf_range(-7, 7))
			if Geometry2D.is_point_in_polygon(Vector2(q.x, q.z), r.poly):
				var top: float = float(r.c.y) + float(r.H) - 0.3
				game.vfx.drop(Vector3(q.x, top, q.z), Vector3(0, -1.0, 0), Color(0.75, 0.85, 0.9), 0.05, (top - float(r.c.y)) / 9.0 + 0.3, 14.0, 0.7)
		for dp in kit.parts.drips:
			if randf() < 0.3 and (dp.pos as Vector3).distance_to(p) < 20.0:
				game.vfx.drop(dp.pos, Vector3.ZERO, Color(0.7, 0.85, 0.9), 0.05, 0.9, 14.0, 0.8)
	# dust motes drifting in the torch light
	_amb_t -= dt
	if _amb_t <= 0.0:
		_amb_t = 0.12
		var p2 := game.player.global_position + Vector3(randf_range(-6, 6), randf_range(0.5, 3.5), randf_range(-6, 6))
		game.vfx.glow(p2, Vector3(randf_range(-0.1, 0.1), randf_range(-0.05, 0.08), randf_range(-0.1, 0.1)), Color(0.55, 0.5, 0.42) * 0.35, 0.035, 3.0, 0.2)


# ================================================================ HUD and map
func _hud() -> void:
	if not game.ui.has_method("dungeon_hud"):
		return
	if not inside:
		game.ui.call("dungeon_hud", {})
		return
	var fights := 0
	var done := 0
	for r in gen.rooms:
		if r.kind in ["combat", "elite", "ambush", "boss"]:
			fights += 1
			if rooms_state[r.id] == "cleared":
				done += 1
	var obj := ""
	var st: String = rooms_state[cur_room] if cur_room >= 0 else ""
	if cleared:
		obj = "The way home is open: step through the portal"
	elif st == "active":
		obj = "Defeat %s" % boss_name if cur_room == gen.boss_room else "Clear the room to break the seal"
	else:
		obj = "Find the way deeper"
	var bhp := -1.0
	if boss and is_instance_valid(boss) and boss.alive:
		bhp = boss.hp / maxf(1.0, boss.max_hp)
	elif boss_hp > 0.0 and not cleared:
		bhp = boss_hp
	game.ui.call("dungeon_hud", {name = def().title, rooms = "%d/%d cleared" % [done, fights], level = cur_level,
		obj = obj, boss = bhp, boss_name = boss_name, phase = boss_phase, hp = int(flasks.hp), mana = int(flasks.mana)})


## Map data for ui.gd: rooms, corridors, where I am.
func map_data() -> Dictionary:
	if gen == null:
		return {}
	var rs: Array = []
	for r in gen.rooms:
		rs.append({poly = r.poly, seen = visited.has(r.id), state = rooms_state[r.id], kind = r.kind})
	var cs: Array = []
	for c in gen.cors:
		cs.append([Vector2(c.p0.x, c.p0.z), Vector2(c.p0.x, c.p0.z) + Vector2(c.dir.x, c.dir.z) * float(c.len), int(c.a), int(c.b)])
	return {rooms = rs, cors = cs, origin = gen.origin, size = DungeonGen.S * DungeonGen.N}


# ================================================================ death, respawn, helpers for game.gd
## Where a player who died in the dungeon comes back (network games), or INF.
func spawn_pos(pid: int) -> Vector3:
	if active == "" or gen == null:
		return Vector3.INF
	var a: Node3D = game.player if pid == 1 else game.mp.peers.get(pid)
	if a and in_zone(a.global_position):
		return _start_pos(pid)
	return Vector3.INF


## A stuck dungeon monster steps out of the dark somewhere in its room.
func relocate(bot: Enemy) -> bool:
	if gen == null or not in_zone(bot.global_position):
		return false
	var rid := int(bot.get_meta("droom", -1))
	if rid < 0 or rid >= gen.rooms.size():
		rid = gen.room_at(bot.global_position, 4.0)
	if rid < 0:
		return true
	var r: Dictionary = gen.rooms[rid]
	var sp: Array = r.spawns
	if sp.is_empty():
		return true
	var p: Vector3 = sp[randi() % sp.size()]
	bot.global_position = p + Vector3(0, 0.2, 0)
	bot.velocity = Vector3.ZERO
	game.vfx.burst(bot.center(), 30, Color("403848"), Color("201820"), 3.0, 1.4, 0.8, Vector3.ZERO, 1.0, {additive = false})
	return true


func death_text(by: String) -> String:
	if last_id == "" or gen == null:
		return "Slain by [b]%s[/b]" % by
	var done := 0
	for st in rooms_state:
		if st == "cleared":
			done += 1
	return "Slain by [b]%s[/b] in %s\nLevel %d · %d chambers cleared · %d foes defeated\n[i]Try again to descend once more.[/i]" % [
		by, DEFS[last_id].short, cur_level, done, int(stats.get("kills", 0))]


func retry() -> bool:
	if last_id == "":
		return false
	var id := last_id
	game.start("dungeon")
	enter(id)
	return true


func reset_session() -> void:
	close()
	flasks = {"hp": 1, "mana": 1}


# ================================================================ network
## Run on every computer of the game (the host included) or just here when offline.
func _all(method: StringName, args: Array) -> void:
	callv(method, args)
	if game.mp.active and game.mp.is_host:
		for id in game.mp.info:
			if id != 1:
				callv(&"rpc_id", [id, method] + args)


func _from_host() -> bool:
	return not game.mp.active or multiplayer.get_remote_sender_id() in [0, 1] or game.mp.is_host


@rpc("any_peer", "call_remote", "reliable")
func d_req_enter(id: String) -> void:
	if not game.mp.is_host or not DEFS.has(id) or game.mode != "dungeon":
		return
	_host_enter(multiplayer.get_remote_sender_id(), id)


@rpc("authority", "call_remote", "reliable")
func d_open(id: String, s: int, lvl: int) -> void:
	if not DEFS.has(id):
		return
	_build(id, s, lvl)
	if game.mp.active and not game.mp.is_host:
		level[id] = lvl
	game.ui.feed("✦ You descend into [b]%s[/b]. Level %d." % [DEFS[id].short, lvl])
	teleport(_start_pos(game.mp.my_id()), _start_yaw())


@rpc("authority", "call_remote", "reliable")
func d_go_in(pos: Vector3) -> void:
	if gen == null:
		return
	teleport(pos, _start_yaw())


@rpc("authority", "call_remote", "reliable")
func d_close() -> void:
	if active != "":
		print("dungeon: closed %s" % active)
	close()


@rpc("any_peer", "call_remote", "reliable")
func d_left() -> void:
	pass


@rpc("authority", "call_remote", "reliable")
func d_room(rid: int, st: String) -> void:
	if gen == null or rid < 0 or rid >= gen.rooms.size():
		return
	var old: String = rooms_state[rid]
	rooms_state[rid] = st
	var bars: Array = kit.parts.barriers.get(rid, [])
	for b in bars:
		var on := st == "active"
		(b.node as Node3D).visible = on
		(b.body as StaticBody3D).collision_layer = 1 if on else 0
		(b.light as OmniLight3D).light_energy = 1.5 if on else 0.0
	if st == "active" and old != "active":
		if not bars.is_empty():
			game.audio.sfx("wall_energy", (bars[0].node as Node3D).global_position, 0.9)
		if rid == gen.boss_room:
			game.music.sting("wave_start")
	elif st == "cleared" and old == "active":
		game.ui.toast("✦ The seal breaks. The chamber is clear.")
		game.audio.sfx("enchant", game.player.center(), 0.7)
		if not bars.is_empty():
			game.audio.sfx("shatter", (bars[0].node as Node3D).global_position, 0.5)
		var ch: Dictionary = kit.parts.chests.get(rid, {})
		if not ch.is_empty():
			(ch.light as OmniLight3D).light_energy = 1.2
	print("dungeon: room %d %s -> %s" % [rid, old, st])


@rpc("authority", "call_remote", "reliable")
func d_rise(rid: int, pos: Vector3, src: String) -> void:
	if kit == null:
		return
	match src:
		"coffin":
			var lid: Node3D = kit.parts.lids.get(DungeonKit._key(rid, pos))
			if lid and is_instance_valid(lid) and lid.get_meta("open", false) == false:
				lid.set_meta("open", true)
				var tw := lid.create_tween()
				tw.tween_property(lid, "position", lid.position + lid.global_basis.z * 0.7 + Vector3(0, -0.3, 0), 0.5).set_trans(Tween.TRANS_QUAD)
				tw.parallel().tween_property(lid, "rotation:z", 0.5, 0.5)
				game.audio.sfx("stone_grind", pos, 0.8)
			game.vfx.burst(pos + Vector3(0, 0.7, 0), 24, Color("8a8070"), Color("4a4440"), 2.5, 1.0, 1.2, Vector3.UP, 0.7, {additive = false, spread = 1.4})
		"web", "ceiling":
			game.vfx.burst(pos + Vector3(0, 4.0, 0), 20, Color("d8d8d0"), Color("a0a098"), 2.0, 0.4, 1.4, Vector3.DOWN, 0.6, {additive = false, spread = 1.0})
		"water":
			game.vfx.burst(pos + Vector3(0, 0.4, 0), 28, Color("a8d8e0"), Color("ffffff"), 4.0, 0.4, 0.8, Vector3.UP, 0.5, {gravity = 9.0})
			game.audio.sfx("splash", pos, 0.8)
		"rubble":
			game.vfx.burst(pos + Vector3(0, 0.4, 0), 22, Color("8a8070"), Color("5a5048"), 3.0, 0.8, 1.0, Vector3.UP, 0.8, {additive = false, spread = 1.2})
			game.audio.sfx("debris", pos, 0.6)


@rpc("authority", "call_remote", "reliable")
func d_rocks(tid: int) -> void:
	if gen == null:
		return
	_rocks[tid] = {t = 0.0}
	var d: Dictionary = kit.parts.traps.get(tid, {})
	if not d.is_empty() and (d.node as Node3D).is_visible_in_tree():
		game.audio.sfx("wall_stone", (d.node as Node3D).global_position + Vector3(0, 3, 0), 0.8, 0.6)


@rpc("any_peer", "call_remote", "reliable")
func d_req_chest(id: int) -> void:
	if not game.mp.is_host or kit == null or not kit.parts.chests.has(id) or opened.has(id):
		return
	var rp: Node3D = game.mp.peers.get(multiplayer.get_remote_sender_id())
	if rp == null or (kit.parts.chests[id].pos as Vector3).distance_to(rp.global_position) > 4.0 or not _chest_unlocked(id):
		return
	_open_chest(id)


@rpc("authority", "call_remote", "reliable")
func d_chest(id: int, loot: Array) -> void:
	if kit == null or opened.has(id):
		return
	opened[id] = true
	stats.chests = int(stats.get("chests", 0)) + 1
	var ch: Dictionary = kit.parts.chests.get(id, {})
	if ch.is_empty():
		return
	(ch.node as Node3D).visible = true
	var lid: Node3D = ch.lid
	var tw := lid.create_tween()
	tw.tween_property(lid, "rotation:x", -1.9, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	(ch.light as OmniLight3D).light_energy = 2.5
	var p: Vector3 = ch.pos
	game.vfx.burst(p + Vector3(0, 0.8, 0), 40, Color(1.0, 0.85, 0.4), Color.WHITE, 3.0, 0.4, 1.0, Vector3.UP, 0.6)
	game.audio.sfx("chest", p, 0.9)
	game.audio.sfx("enchant", p, 0.5, 1.0, 0.4)
	_spawn_loot(id, loot)
	print("dungeon: chest %d opened, %d items" % [id, loot.size()])


@rpc("any_peer", "call_remote", "reliable")
func d_req_loose(cid: int) -> void:
	if game.mp.is_host and kit and kit.parts.loose.has(cid):
		_all(&"d_loose", [cid])


@rpc("authority", "call_remote", "reliable")
func d_loose(cid: int) -> void:
	if kit == null or not kit.parts.loose.has(cid):
		return
	var n: Node3D = kit.parts.loose[cid]
	kit.parts.loose.erase(cid)
	if is_instance_valid(n):
		game.vfx.burst(n.global_position + Vector3(0, 2.0, 0), 50, Color("8a8070"), Color("5a5048"), 4.0, 1.0, 1.4, Vector3.UP, 1.0, {additive = false, spread = 2.5})
		game.audio.sfx("wall_stone", n.global_position, 1.0, 0.8)
		game.audio.sfx("debris", n.global_position, 0.8)
		n.queue_free()
	game.ui.toast("✦ A hidden chamber!")
	print("dungeon: secret wall %d opened" % cid)


@rpc("authority", "call_remote", "reliable")
func d_boss(nid: int, nm: String, ph: int) -> void:
	boss_name = nm
	boss_phase = ph
	if game.mp.puppet():
		boss = game.mp.enemies.get(nid)
	if ph == 2:
		game.ui.toast("✦ [color=#ff9a40]%s rages! The ceiling begins to fall![/color]" % nm.capitalize())
	elif ph == 3:
		game.ui.toast("✦ [color=#ff5030]%s calls on the deep! Fire rises from the vents![/color]" % nm.capitalize())
		game.audio.sfx("horn", game.player.center(), 0.6)


@rpc("authority", "call_remote", "reliable")
func d_cleared(id: String, secs: int, kills: int, new_level: int) -> void:
	cleared = true
	level[id] = new_level
	if kit and kit.parts.portal:
		var pn: Node3D = kit.parts.portal
		pn.visible = true
		game.audio.loop_on(pn, "beam_portal", -4.0, 28.0)
		game.vfx.burst(pn.global_position + Vector3(0, 2, 0), 60, DEFS[id].color, Color.WHITE, 5.0, 0.6, 1.2)
	game.music.sting("wave_clear")
	var lines := "[font_size=34][color=#f0d890]✦ %s is cleared ✦[/color][/font_size]\n\n" % DEFS[id].name
	lines += "Time  [b]%d:%02d[/b]     Foes slain  [b]%d[/b]     Chests  [b]%d[/b]\n" % [secs / 60, secs % 60, kills, int(stats.get("chests", 0))]
	lines += "%s falls. The next descent will be harder: [b]level %d[/b].\n\n" % [(boss_name if boss_name != "" else String(DEFS[id].boss_name)).capitalize(), new_level]   # BOSS: the boss that was there
	if not stats.get("loot", []).is_empty():
		lines += "[color=#d0c0a0]Found:[/color] " + ", ".join(PackedStringArray(stats.loot)) + "\n"
	lines += "\n[i]The boss chest has opened. A portal back to the vale shimmers at the end of the hall.[/i]"
	if game.ui.has_method("dungeon_reward"):
		game.ui.call("dungeon_reward", lines)
	print("DUNGEON CLEARED %s in %d s, %d kills, next level %d" % [id, secs, kills, new_level])


@rpc("any_peer", "call_remote", "reliable")
func d_drink(what: String) -> void:
	if not game.mp.is_host:
		return
	var rp: RemotePlayer = game.mp.peers.get(multiplayer.get_remote_sender_id())
	if rp == null or not game.mp._allow(rp.peer_id, "lobby"):
		return
	if what == "hp":
		rp.heal(50.0)
	elif what == "mana":
		rp.mana = minf(rp.max_mana, rp.mana + 60.0)


## A client that joins (or starts) a Dungeons match asks what is going on.
@rpc("any_peer", "call_remote", "reliable")
func d_sync_req() -> void:
	if not game.mp.is_host or active == "":
		return
	var id := multiplayer.get_remote_sender_id()
	d_open_quiet.rpc_id(id, active, seed_v, cur_level, rooms_state, opened.keys())


@rpc("authority", "call_remote", "reliable")
func d_open_quiet(id: String, s: int, lvl: int, states: Array, open_list: Array) -> void:
	_build(id, s, lvl)
	for i in mini(states.size(), rooms_state.size()):
		if states[i] != rooms_state[i]:
			d_room(i, states[i])
	for c in open_list:
		opened[int(c)] = true
		var ch: Dictionary = kit.parts.chests.get(int(c), {})
		if not ch.is_empty():
			(ch.lid as Node3D).rotation.x = -1.9


# ================================================================ screenshots
## Screenshot setup from the command line (tools/shot.sh ... --start dungeon --dungeon crypt
## --dseed 7 --dview room:3 | boss | start | kind:combat | cor:2 [--dlight 1] [--dmobs 1]):
## builds the dungeon at once and stands the player in the doorway of the chosen room.
func _shot_setup() -> void:
	_shot_done = true
	var a = game.main.get("args")
	if not (a is Dictionary) or not (a as Dictionary).has("dungeon"):
		return
	var args: Dictionary = a
	var id: String = args.dungeon
	if not DEFS.has(id):
		return
	_build(id, int(args.get("dseed", "7")), int(args.get("dlevel", "1")))
	var view: String = args.get("dview", "start")
	var r: Dictionary = gen.rooms[gen.start_room]
	if view == "boss":
		r = gen.rooms[gen.boss_room]
	elif view.begins_with("room:"):
		r = gen.rooms[clampi(int(view.substr(5)), 0, gen.rooms.size() - 1)]
	elif view.begins_with("kind:"):
		for rr in gen.rooms:
			if rr.kind == view.substr(5):
				r = rr
				break
	var pos: Vector3
	var f: Vector3
	if view.begins_with("cor:"):
		var c: Dictionary = gen.cors[clampi(int(view.substr(4)), 0, gen.cors.size() - 1)]
		pos = gen.cor_point(c, 1.2)
		f = c.dir
	else:
		# the doorway we come in by (the one towards the start), looking in
		var dr: Dictionary = r.doors[0]
		for d2 in r.doors:
			if d2.to == r.parent:
				dr = d2
		if r.id == gen.start_room:
			dr = {p = r.exit.p, n = r.exit.n}
		var n: Vector3 = dr.n
		pos = (dr.p as Vector3) - n * float(args.get("dback", "1.6"))
		f = -n
	game.player.global_position = pos + Vector3(0, 0.05, 0)
	game.player.velocity = Vector3.ZERO
	game.player.yaw = atan2(-f.x, -f.z) + deg_to_rad(float(args.get("dyaw", "0")))
	game.player.pitch = deg_to_rad(float(args.get("dpitch", "6")))
	cur_room = r.id
	visited[r.id] = true
	_set_inside(true)
	_visibility()
	if args.has("dlight"):
		var sp := {name = "Lumen", flavor = "", incantation = "lumen", element = "holy", colors = ["#dfe8ff", "#ffffff"],
			vfx = {intensity = 1, trail = "auto", sky = "none", sfx = "auto"}, manaCost = 5, cooldown = 0.5, power = 1,
			effects = [{type = "light", kind = "orb", at = "aim", color = "#dfe8ff", radius = 16.0, energy = 3.0, duration = 60.0, delay = 0}]}
		game.player.cooldowns.clear()
		game.cast_spell(sp)
	if args.has("dmobs") and r.kind != "start":
		_activate(r)
	print("dungeon shot: %s seed %s, room %d (%s, %s, light %s) at %s" % [id, args.get("dseed", "7"), r.id, r.kind, r.shape, r.light, pos.snapped(Vector3.ONE * 0.1)])
