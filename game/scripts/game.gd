class_name Game
extends Node
## Game flow: menus, input, waves, practice dummies, weapon pickups, spell slots,
## the spellbook and the calls to the spell forge (claude -p on the local server).

static var I: Game

const SLOT_COUNT := 6
const TIME_CHOICES := ["day", "dusk", "night", "cycle"]
const CYCLE_MINUTES := 24.0   # "cycle": one day takes 24 real minutes
const ENCHANT_RE := "^(please\\s+)?(enchant|imbue|infuse|bless|curse|empower|enchantment)\\b|\\benchant(ment)?\\b"

var main: Node3D
var structures: Structures
var foliage: Foliage
var player: Player
var actors: Array = []
var spells: Spells
var vfx: Vfx
var ui: UI
var audio: GameAudio
var music: Music
var net: Net
var voice: Voice
var mp: MP
var dungeon: Dungeon
## Pathfinding for the AI (navigation meshes of the valley and the dungeon).
var nav: Nav
var presets := {}
var kits: Array = []
var defensive_names: Array = []
var element_colors := {}
var enchant_cost := 30.0

var paused := false
var state := "menu"     # menu | lobby | playing | paused | dead
var mode := "menu"      # battle | practice | pvp
var slots: Array = []
var slot_used: Array = []
var selected := 0
var book := {}           # key -> spell
var enchants := {}       # key -> enchantment
var new_keys := {}
var wave := 0
var kills := 0
var intermission := 0.0
var weaving := 0
var ptt_held := false
# The spellbook in the left hand: page 0 is the Spell Creator (hold V and speak a new spell),
# every other page is one spell, oldest first. On a spell page the book listens: say a spell's
# Latin name (or its English meaning) and it is cast. No key needed ("hands_free"), or hold V ("hold").
var page := 0
var pages: Array = []
var listen_mode := "hands_free"
var _hearing := 0
const SETTINGS := "user://settings.cfg"
var mouse_held := false
var typing := false
var last_heard := ""       # spoken words that went to the forge last: Enter soon after offers them to correct
var last_heard_ms := 0
const HEARD_FIX_MS := 30000
var book_open := false
var map_open := false
var sens := 1.0
var time := 0.0
var time_choice := "day"   # day | dusk | night | cycle (menu and lobby; the host's choice in a network game)
var respawns: Array = []
var pickups: Array = []
var menu_cam: Camera3D
var _enchant_re := RegEx.new()
var _dead_t := 0.0
var _death_source := ""
# ---- UX: saved spellbook, forge wait in the book, tutorial, spell trading (see the "UX" section)
## Things the tutorial (and tests) watch: "book" {open}, "page" {page}, "forging" {words},
## "forged" {spell}, "forge_failed" {why}, "cast" {spell, via: key | voice | words}.
signal ux_event(kind: String, data: Dictionary)
var store_on := false           # the book is saved to SpellStore.path()
var forge_fx: BookForge         # the forge wait shown in the hand-held book
var trade: SpellTrade           # spell pages between players (child of mp, same path everywhere)
var tutorial: Tutorial = null
## Tests: replaces the call to the spell forge. Callable(words) -> Dictionary like /api/spell's answer.
var forge_hook := Callable()
var _cast_via := ""
var settings: GameSettings      # SETTINGS hook: settings menu, gamepad, subtitles (scripts/settings.gd)
var narrator: Narrator          # the old wizard's voice (scripts/narrator.gd)
var ctf: Ctf                    # CTF hook: capture the flag (scripts/ctf.gd; child of mp, same path everywhere)


func _init() -> void:
	I = self


func setup(main_node: Node3D, st: Structures, fo: Foliage) -> void:
	main = main_node
	structures = st
	foliage = fo
	_enchant_re.compile("(?i)" + ENCHANT_RE)
	_load_presets()
	time_choice = _time_choice_now()
	vfx = Vfx.new()
	main.add_child(vfx)
	spells = Spells.new()
	main.add_child(spells)
	audio = GameAudio.new()
	add_child(audio)
	music = Music.new()
	add_child(music)
	music.follow(self)
	net = Net.new()
	add_child(net)
	# generated per-spell sounds (fetched from the spell server, see server/spell_sounds.js)
	SpellSounds.ensure(self)
	SpellSounds.I.base = net.base
	voice = Voice.new()
	add_child(voice)
	voice.heard.connect(_on_heard)
	_load_settings()
	mp = MP.new()
	mp.name = "MP"
	add_child(mp)
	trade = SpellTrade.new()
	trade.name = "Trade"
	mp.add_child(trade)
	ctf = Ctf.new()   # CTF hook
	ctf.name = "Ctf"
	mp.add_child(ctf)
	dungeon = Dungeon.new()
	add_child(dungeon)
	dungeon.setup(self)
	nav = Nav.new()
	nav.name = "Nav"
	add_child(nav)
	nav.build_valley(main)
	player = Player.new()
	player.name = "Player"
	main.add_child(player)
	player.global_position = structures.spawn_points.castle
	actors = [player]
	ui = UI.new()
	add_child(ui)
	menu_cam = Camera3D.new()
	menu_cam.fov = 60.0
	menu_cam.far = 900.0
	main.add_child(menu_cam)
	slots.resize(SLOT_COUNT)
	slot_used.resize(SLOT_COUNT)
	slot_used.fill(0)
	_setup_input()
	forge_fx = BookForge.new()
	forge_fx.setup(player, player._book)
	narrator = Narrator.new()
	narrator.name = "Narrator"
	add_child(narrator)
	settings = GameSettings.make(self)   # SETTINGS hook
	to_menu()
	load_book()
	_offer_tutorial.call_deferred()


func _load_presets() -> void:
	var f := FileAccess.open("res://data/presets.json", FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	presets = d.presets
	kits = d.kits
	defensive_names = d.defensive
	element_colors = d.elementColors
	enchant_cost = float(d.enchantCost)


## The menu choice that matches the world's sky now (it can come from --time / --cycle).
func _time_choice_now() -> String:
	var w = main.get("world") if main else null
	if w == null:
		return "day"
	if bool(w.get("_cycle")):
		return "cycle"
	var best := "day"
	var bd := 99.0
	for k in ["day", "dusk", "night"]:
		var d := absf(fposmod(float(w.PRESETS[k]) - float(w.time_of_day) + 12.0, 24.0) - 12.0)
		if d < bd:
			bd = d
			best = k
	return best


## Menu and lobby "Time": a fixed time of day (the cycle stops) or the day/night cycle.
## In a network game only the host decides; everybody else follows its sky.
func set_time_choice(c: String) -> void:
	if not c in TIME_CHOICES or (mp and mp.active and not mp.is_host):
		return
	time_choice = c
	var w = main.get("world") if main else null
	if w:
		if c == "cycle":
			w.set_cycle(true, CYCLE_MINUTES)
		else:
			w.set_cycle(false)
			w.set_time_preset(c, false)
	if mp and mp.active and mp.is_host:
		mp.call("_send_sky", 0, false)


func _setup_input() -> void:
	var keys := {
		fwd = [KEY_W, KEY_UP], back = [KEY_S, KEY_DOWN], left = [KEY_A, KEY_LEFT], right = [KEY_D, KEY_RIGHT],
		jump = [KEY_SPACE], sprint = [KEY_SHIFT], ptt = [KEY_V], take = [KEY_E], cast = [KEY_Q],
		offer = [KEY_O], answer_yes = [KEY_Y], answer_no = [KEY_N],
		book = [KEY_TAB, KEY_B], map = [KEY_M], type = [KEY_ENTER, KEY_KP_ENTER], pause = [KEY_ESCAPE],
		chat = [KEY_T], scores = [KEY_QUOTELEFT], flask_hp = [KEY_F], flask_mana = [KEY_G],
		page_prev = [KEY_BRACKETLEFT, KEY_PAGEUP], page_next = [KEY_BRACKETRIGHT, KEY_PAGEDOWN],
	}
	for action in keys:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for k in keys[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)


# ---------------------------------------------------------------- spellbook
## The spellbook: from user://spellbook.json (SpellStore) when there is one. The first time (no
## file yet) the spells the local spell server remembers are taken over and saved to the file.
func load_book() -> void:
	store_on = SpellStore.enabled()
	# tests and screenshots run without him (they can ask for him with --narrator)
	narrator.enabled = store_on or main.get("args").has("narrator")
	var local := {existed = false}
	if store_on:
		local = SpellStore.load_book()
	if local.existed:
		for sp in local.spells:
			book[SpellStore.key_of(sp)] = sp
		for k in local.enchants:
			enchants[k] = local.enchants[k]
		_book_loaded(book.values())
		if local.error != "" or int(local.dropped) > 0:
			ui.feed("[color=#ffc080]Spellbook: %s%s[/color]" % [local.error, (" %d pages could not be read." % local.dropped) if int(local.dropped) > 0 else ""])
	var st := await net.get_json("/api/status")
	var b := {}
	if not local.existed:
		b = await net.get_json("/api/spellbook")
	if b.has("error") or st.has("error"):
		ui.set_status(net.offline_status() + (("\n%d spells in your spellbook." % book.size()) if local.existed else ""))   # SHIP hook: online/local server message (net.gd)
		return
	if not local.existed:
		var list: Array = []
		for k in b.get("spells", {}):
			var sp := SpellStore.clean_spell(b.spells[k]) if store_on else (b.spells[k] as Dictionary)
			if not sp.is_empty():
				book[k] = sp
				list.append(sp)
		for k in b.get("enchantments", {}):
			enchants[k] = b.enchantments[k]
		_book_loaded(list)
		if store_on:
			save_book()
	# SHIP hook: the server says which forge it uses
	ui.set_status("Spell forge: [code]%s[/code]\n%d spells and %d enchantments in your spellbook.%s" % [
		st.get("forge", "claude -p --model %s" % st.get("model", "?")), book.size(), enchants.size(),
		"" if voice.available() else "\n[color=#ffc080]No microphone found. Press Enter to type spells.[/color]"])


## Fills the slots with the newest spells and opens the book at the last page.
func _book_loaded(list: Array) -> void:
	list.sort_custom(func(a, c): return float(a.get("createdAt", 0)) < float(c.get("createdAt", 0)))
	var recent := list.slice(maxi(0, list.size() - SLOT_COUNT))
	for i in recent.size():
		slots[i] = recent[i]
		# compile its custom look now and fetch its sounds (no stutter at the first cast)
		SpellLook.warm(recent[i], main)
	rebuild_pages()
	show_page(pages.size() if not pages.is_empty() else 0, false)


static func normalize_incantation(text: String) -> String:
	var re := RegEx.new()
	re.compile("[^\\p{L}\\p{N}\\s']")
	var s := re.sub(text.to_lower(), " ", true)
	var ws := RegEx.new()
	ws.compile("\\s+")
	return ws.sub(s, " ", true).strip_edges().left(240)


# ---------------------------------------------------------------- flow
func start(m: String) -> void:
	if tutorial and not _tutorial_starting:
		stop_tutorial(false)
	mode = m
	if m == "dungeon":
		narrate("ev_dungeon")
	ctf.end()   # CTF hook
	dungeon.reset_session()
	_clear_bots()
	spells.clear()
	ui.clear_numbers()
	player.reset(structures.spawn_points.castle if m == "practice" else structures.spawn_points.village)
	player.team = 0
	player.set_weapon({type = "staff", enchant = null})
	player.practice_immortal = m == "practice"
	player.camera.rotation.z = 0.0
	player.camera.current = true
	wave = 0
	kills = 0
	intermission = 6.0 if m == "battle" else 0.0
	respawns.clear()
	_reset_pickups()
	if m == "pvp" and not mp.puppet():
		player.global_position = spawn_point(20.0, 60.0)
	if m == "practice" and not mp.puppet():
		for p in structures.dummy_spots:
			_spawn_dummy(p)
	if m == "ctf":
		ctf.begin()   # CTF hook: flags, the castles' spawns, the bot offline
	book_open = false
	map_open = false
	ui.show_screen("hud")
	ui.ptt_idle()
	state = "playing"
	paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if m == "dungeon" and mp.puppet():
		dungeon.d_sync_req.rpc_id(1)
	ui.feed({"battle": "Knights and wizards march on Castle Greywatch. Speak your first spell!",
		"dungeon": "Three dungeons wait in the vale: the Crypt under the castle, the Spider Caves in the eastern cliffs and the Sunken Ruins by the lake ([b]M[/b] map).",
		"pvp": "The arena is open. Every wizard for themselves!",
		"ctf": "Capture the flag: take the enemy flag from their castle and bring it to your stand."}.get(m, "Practice in the castle yard. Weapons wait in the armory ([b]E[/b] to take)."))


func pause() -> void:
	if state != "playing":
		return
	state = "paused"
	paused = not mp.active
	ptt_up()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	ui.show_screen("pause")


func resume() -> void:
	state = "playing"
	paused = false
	ui.show_screen("hud")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func to_menu() -> void:
	if tutorial:
		stop_tutorial(false)
	ctf.end()   # CTF hook
	mp.leave()
	dungeon.reset_session()
	if typing:
		typing = false
		ui.typebox(false)
		ui.chatbox(false)
	state = "menu"
	mode = "menu"
	paused = false
	_clear_bots()
	spells.clear()
	ui.clear_numbers()
	for p in pickups:
		p.queue_free()
	pickups.clear()
	book_open = false
	map_open = false
	menu_cam.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	ui.show_screen("menu")


## Network games: the lobby before a match (the world turns slowly behind it).
func show_lobby() -> void:
	ctf.end()   # CTF hook
	dungeon.reset_session()
	state = "lobby"
	mode = "menu"
	paused = false
	typing = false
	ui.typebox(false)
	ui.chatbox(false)
	_clear_bots()
	spells.clear()
	ui.clear_numbers()
	for p in pickups:
		p.queue_free()
	pickups.clear()
	book_open = false
	map_open = false
	menu_cam.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	ui.show_screen("lobby")


func _clear_bots() -> void:
	for a in actors:
		if a != player:
			a.queue_free()
	actors = [player]


func spawn_bot(opts: Dictionary) -> Enemy:
	var b := Enemy.new()
	main.add_child(b)
	b.global_position = opts.pos
	b.setup(opts)
	actors.append(b)
	mp.register_enemy(b)
	if not opts.get("rise_in", false):
		vfx.burst(b.center(), 50, b.orb_color, Color.WHITE, 5.0, 0.9, 0.7)
		vfx.ring(b.global_position + Vector3(0, 0.1, 0), b.orb_color, 2.5, 0.6)
	return b


func spawn_point(min_d := 26.0, max_d := 46.0, need_los := false) -> Vector3:
	var p0 := player.global_position
	var space := main.get_world_3d().direct_space_state
	for i in 60:
		var a := randf() * TAU
		var r := randf_range(min_d, max_d)
		var x := p0.x + cos(a) * r
		var z := p0.z + sin(a) * r
		if absf(x) > TD.PLAY_HALF - 8.0 or absf(z) > TD.PLAY_HALF - 8.0:
			continue
		var h := TD.height_at(x, z)
		if h < TD.WATER_Y + 0.3 or TD.slope_at(x, z) > 0.18 or absf(h - p0.y) > 10.0:
			continue
		if Structures.blocked(x, z):
			continue
		var y := spells.ground_at(x, z, h + 30.0)
		if y > h + 1.0:
			continue   # on a roof or a wall
		# keep away from trees and buildings
		var q := PhysicsShapeQueryParameters3D.new()
		var sh := SphereShape3D.new()
		sh.radius = 1.2
		q.shape = sh
		q.transform = Transform3D(Basis(), Vector3(x, y + 1.4, z))
		q.collision_mask = 1
		if not space.intersect_shape(q, 1).is_empty():
			continue
		if need_los and not spells.line_of_sight(Vector3(x, y + 1.6, z), player.center()):
			continue
		return Vector3(x, y, z)
	var gz := TD.CASTLE.z + TD.CASTLE.hd + 20.0
	return Vector3(TD.CASTLE.x + randf_range(-4, 4), TD.height_at(TD.CASTLE.x, gz) + 0.2, gz)


func relocate(bot: Enemy) -> void:
	if dungeon.relocate(bot):
		return
	var p := spawn_point(8.0 if bot.knight else 14.0, 16.0 if bot.knight else 26.0, true)
	vfx.burst(bot.center(), 30, Color("d8d0c0"), Color("807870"), 3.0, 1.4, 0.8, Vector3.ZERO, 1.0, {additive = false})
	bot.global_position = p
	bot.velocity = Vector3.ZERO
	vfx.burst(bot.center(), 30, Color("d8d0c0"), Color("807870"), 3.0, 1.4, 0.8, Vector3.ZERO, 1.0, {additive = false})


func next_wave() -> void:
	wave += 1
	var w := wave
	var boss := w % 5 == 0
	var tier := mini(2, (w - 1) / 2)
	var total := 2 + w / 5 if boss else mini(9, 1 + ceili(w * 0.8))
	var knights := w / 5 if boss else maxi(1, roundi(total * 0.45))
	if boss:
		var kit: Array = []
		for _i in 2:
			for k in kits[2][randi() % 4]:
				if not kit.has(k):
					kit.append(k)
		spawn_bot({pos = spawn_point(), tier = 2 + w / 10, kit = kit, boss = true})
		ui.feed("[color=#ff9a40][b]An Archmage marches on the castle![/b][/color]")
	for i in total - (1 if boss else 0):
		if i < knights:
			spawn_bot({pos = spawn_point(), tier = tier, knight = true})
		else:
			var set: Array = kits[tier]
			spawn_bot({pos = spawn_point(), tier = tier, kit = set[randi() % set.size()]})
	ui.feed("[b]Wave %d[/b]" % w)


func _spawn_dummy(pos: Vector3) -> void:
	var p := pos
	p.y = spells.ground_at(p.x, p.z, p.y + 1.0)
	var d := spawn_bot({pos = p, dummy = true})
	d.home = p
	d.yaw = randf() * TAU


func on_enemy_death(bot: Enemy) -> void:
	if bot.dummy:
		respawns.append({t = 2.5, pos = bot.home})
		return
	if bot.team == player.team:
		return   # a summoned creature of ours
	kills += 1
	dungeon.on_enemy_death(bot)
	ui.feed("☠ [b]%s[/b] was defeated" % bot.display_name)


func on_player_death(source: Actor) -> void:
	if mp.active:
		mp.on_local_death(source)
	on_player_death_named(source.display_name if source and "display_name" in source else "mysterious forces")


func on_player_death_named(by: String) -> void:
	state = "dead"
	narrate("ev_death")
	ptt_up()
	_dead_t = 1.8
	_death_source = by
	if mp.active:
		ui.feed("You fall. You rise again in %d seconds." % int(MP.RESPAWN))


## Network games: back on your feet after a death.
func respawn_local(pos: Vector3) -> void:
	print("net: respawn at ", pos.snapped(Vector3.ONE * 0.1))
	var team := player.team
	player.reset(pos)
	player.team = team
	player.camera.rotation.z = 0.0
	player.camera.position.y = player.height * 0.92
	state = "playing"
	if not book_open and not map_open and not typing:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	ui.show_screen("hud")


# ---------------------------------------------------------------- weapons
func _reset_pickups() -> void:
	for p in pickups:
		p.queue_free()
	pickups.clear()
	for s in structures.pickup_spots:
		_add_pickup({type = s.type, enchant = null}, s.pos)


func _add_pickup(w: Dictionary, pos: Vector3) -> void:
	var p := Weapons.Pickup.new()
	main.add_child(p)
	p.setup(w, pos)
	pickups.append(p)


func nearest_pickup() -> Weapons.Pickup:
	var best: Weapons.Pickup = null
	var bd := 2.8
	var pp := player.global_position
	for p in pickups:
		var d := Vector2(p.position.x - pp.x, p.position.z - pp.z).length()
		if d < bd and absf(p.position.y - pp.y) < 2.5:
			bd = d
			best = p
	return best


func take_pickup() -> void:
	var p := nearest_pickup()
	if not p or not player.alive:
		return
	var old := player.weapon
	player.set_weapon(p.weapon)
	pickups.erase(p)
	p.queue_free()
	var drop := player.global_position
	drop.y = spells.ground_at(drop.x, drop.z, drop.y + 0.5)
	_add_pickup(old, drop)
	audio.play("pickup", player.center())
	var d: Dictionary = Weapons.DATA[p.weapon.type]
	ui.feed("You take the [b]%s[/b]%s. Say [i]\"enchant my %s with ...\"[/i]" % [d.name,
		(" (%s)" % p.weapon.enchant.name) if p.weapon.get("enchant") else "", p.weapon.type])


# ---------------------------------------------------------------- enchanting
func apply_enchant(en: Dictionary, source: String) -> bool:
	if player.mana < enchant_cost:
		ui.ptt("bad", "Enchanting needs %d mana" % enchant_cost)
		audio.play("fizzle", player.hand_pos())
		return false
	player.mana -= enchant_cost
	player.set_enchant(en)
	var tip := player.tip_pos()
	vfx.burst(tip, 24, Color(en.colors[0]), Color(en.colors[1]), 1.5, 0.12, 0.7)
	vfx.flash(tip, Color(en.colors[0]), 5.0, 4.0, 0.4)
	audio.play("enchant", tip)
	ui.ptt("ok", "✦ [b]%s[/b] is now [b]%s[/b]" % [Weapons.DATA[player.weapon.type].name, en.name])
	if source != "":
		ui.card(en, source, 0.0, true)
	return true


func forge_enchant(words: String, key: String) -> void:
	if enchants.has(key):
		apply_enchant(enchants[key], "")
		return
	_weave_begin("✧ The runesmith hears \"%s\" ..." % words, Color("ffb040"))
	var data := await net.post_json("/api/enchant", {incantation = words})
	if data.has("spell") and data.spell is Dictionary:
		var en: Dictionary = data.spell
		enchants[key] = en
		new_keys["enchant:" + key] = true
		save_book()
		ui.toast("✦ Enchantment written into your spellbook: [b]%s[/b]" % en.name)
		audio.play("page", player.center())
		if data.get("source") == "fallback":
			ui.feed("[color=#ffc080]Claude unavailable: %s[/color]" % String(data.get("error", "")).left(120))
		if state == "playing" or state == "paused":
			apply_enchant(en, data.get("source", "claude"))
	else:
		ui.ptt("bad", "The runes crack: %s" % data.get("error", "no answer"))
		audio.play("fizzle", player.hand_pos())
	_weave_end()


# ---------------------------------------------------------------- spellbook pages
func rebuild_pages() -> void:
	pages = book.values()
	pages.sort_custom(func(a, c): return float(a.get("createdAt", 0)) < float(c.get("createdAt", 0)))
	page = clampi(page, 0, pages.size())


func pages_index(spell: Dictionary) -> int:
	for i in pages.size():
		if pages[i].name == spell.name:
			return i
	return -1


## The spell on the open page, or {} on the Spell Creator page.
func page_spell() -> Dictionary:
	return pages[page - 1] if page > 0 and page <= pages.size() else {}


func show_page(i: int, sound := true) -> void:
	var n := pages.size()
	i = clampi(i, 0, n)
	if sound and i != page:
		audio.play("page", player.center(), 0.6)
		player.book_flash = maxf(player.book_flash, 0.25)
	page = i
	var sp := page_spell()
	player.show_page(sp, page, n, listen_mode)
	ux_event.emit("page", {page = page})
	if not ptt_held and weaving == 0 and ui:
		ui.ptt_idle()
	if not sp.is_empty():
		SpellLook.warm(sp, main)
		var k := slots.find(sp)
		if k >= 0:
			selected = k


func flip(d: int) -> void:
	var n := pages.size() + 1
	show_page(posmod(page + d, n))


func set_listen_mode(m: String) -> void:
	listen_mode = m if m in ["hands_free", "hold"] else "hands_free"
	show_page(page, false)
	_save_settings()


func _load_settings() -> void:
	var c := ConfigFile.new()
	if c.load(GameSettings.path()) == OK:
		listen_mode = String(c.get_value("voice", "listen", "hands_free"))


func _save_settings() -> void:
	var c := ConfigFile.new()
	c.load(GameSettings.path())
	c.set_value("voice", "listen", listen_mode)
	if GameSettings.path() != "":   # tests and screenshots never write the player's file
		c.save(GameSettings.path())


## Hands-free listening runs only on a spell page, in play, with nothing else taking the words.
func _want_listen() -> bool:
	return listen_mode == "hands_free" and page > 0 and state == "playing" and not typing \
		and not book_open and not ptt_held and player.alive and voice.available()


## Speech-to-text for the open page. A spell page sends the book's names (open page first, then
## the newest), so Whisper writes Latin names as those names. The Creator page sends none: new
## words must not be pulled toward old spells.
func transcribe_path() -> String:
	if page <= 0 or pages.is_empty():
		return "/api/transcribe"
	var names: PackedStringArray = [String(pages[page - 1].name)]
	for i in range(pages.size() - 1, -1, -1):
		var n := String(pages[i].name)
		if not names.has(n):
			names.append(n)
	return "/api/transcribe?hints=" + "|".join(names.slice(0, 60)).uri_encode()


## A phrase heard on a spell page (hands-free): find the spell and cast it. Nothing is forged here.
func _on_heard(pcm: PackedByteArray) -> void:
	if not _want_listen() or _hearing >= 2:
		return
	_hearing += 1
	var res := await net.post_bytes(transcribe_path(), pcm)
	_hearing -= 1
	var text := String(res.get("text", "")).strip_edges()
	if text == "" or state != "playing":
		return
	heard_words(text)


## The words heard on a spell page: cast the spell they name. Returns the spell cast, or {}.
func heard_words(text: String) -> Dictionary:
	var m := SpellMatch.best(text, pages, page - 1)
	if m.index < 0:
		var hint := ""
		if m.get("near", -1) >= 0 and m.score > 0.55:
			hint = " · did you mean [b]%s[/b]?" % pages[m.near].name
		ui.ptt("live", "[color=#b8a890]» \"%s\"%s[/color]" % [text, hint])
		ui.ptt_idle_later(2.5)
		return {}
	var sp: Dictionary = pages[m.index]
	mp.send_words(text)   # SETTINGS hook: subtitles for the others
	show_page(m.index + 1, m.index + 1 != page)
	ui.ptt("ok", "» \"%s\" → ✦ [b]%s[/b]" % [text, sp.name])
	ui.ptt_idle_later(2.5)
	_cast_via = "voice"
	cast_spell(sp, slots.find(sp))
	return sp


# ---------------------------------------------------------------- spells
## Q or the right mouse button: the spell on the open page, or the selected slot on the Creator page.
func cast_current() -> void:
	var sp := page_spell()
	_cast_via = "key"
	if not sp.is_empty():
		cast_spell(sp, slots.find(sp))
	else:
		cast_slot(selected)


func cast_slot(i: int) -> void:
	var s = slots[i]
	if s == null:
		ui.ptt("bad", "Empty slot. Hold [b]V[/b] and speak a spell to fill it.")
		return
	cast_spell(s, i)


func cast_spell(spell: Dictionary, slot_index := -1) -> bool:
	var p := player
	if not p.alive:
		return false
	if not p.can_act():
		ui.ptt("bad", "You cannot cast while stunned or frozen!")
		return false
	var via := _cast_via
	_cast_via = ""
	var cd: float = p.cooldowns.get(spell.name, 0.0)
	if cd > 0.0:
		ui.ptt("bad", "[b]%s[/b] is recharging (%.1fs)" % [spell.name, cd])
		return false
	if Ctf.has_blink(spell) and ctf.no_blink(p):
		return false   # CTF hook: a flag carrier's blink fizzles (no mana spent)
	if p.mana < float(spell.manaCost):
		ui.ptt("bad", "Not enough mana for [b]%s[/b] (%d)" % [spell.name, spell.manaCost])
		audio.play("fizzle", p.hand_pos())
		return false
	p.mana -= float(spell.manaCost)
	p.cooldowns[spell.name] = float(spell.cooldown)
	if slot_index >= 0:
		slot_used[slot_index] = Time.get_ticks_msec()
	p.book_flash = 0.8
	spells.cast(p, spell)
	ux_event.emit("cast", {spell = spell, via = via})
	if float(spell.get("power", 0)) >= 200.0:
		narrate("ev_huge")
	return true


func assign_slot(spell: Dictionary) -> int:
	var i := -1
	for k in SLOT_COUNT:
		if slots[k] != null and slots[k].name == spell.name:
			i = k
			break
	if i < 0:
		i = slots.find(null)
	if i < 0:
		i = 0
		for k in range(1, SLOT_COUNT):
			if slot_used[k] < slot_used[i]:
				i = k
	slots[i] = spell
	slot_used[i] = Time.get_ticks_msec()
	selected = i
	return i


## Words from push-to-talk (via "voice") or the typed spell line (via "typed"): cast the spell they
## name, or forge a new one.
func on_spoken(text: String, via := "words") -> void:
	var words := text.strip_edges()
	var key := normalize_incantation(words)
	if key == "":
		ui.ptt("bad", "No words heard. Hold [b]V[/b] while you speak.")
		audio.play("fizzle", player.hand_pos())
		return
	if via == "voice":
		mp.send_words(words)   # SETTINGS hook: subtitles for the others
	if _enchant_re.search(words):
		await forge_enchant(words, key)
		return
	# a spell's name, its meaning or its first words: cast it (the open page is heard leniently)
	var m := SpellMatch.best(words, pages, page - 1)
	if m.index < 0 and book.has(key):
		m = {index = pages.find(book[key])}
	if m.index >= 0:
		var sp: Dictionary = pages[m.index]
		SpellLook.warm(sp, main)
		show_page(m.index + 1)
		ui.ptt("ok", "✦ [b]%s[/b]" % sp.name)
		_cast_via = via
		cast_spell(sp, slots.find(sp))
		ui.ptt_idle_later(2.5)
		return
	if page != 0:
		show_page(0)   # a new spell is written on the Spell Creator page
	# the wait takes the colour of the element guessed from the words (the motes use the same guess)
	var wc := ElementGuess.color_of(ElementGuess.guess(words))
	if via == "voice":
		last_heard = words   # spoken words that forge: Enter in the next moments offers them to correct
		last_heard_ms = Time.get_ticks_msec()
	_weave_begin("✧ Weaving \"%s\" ...%s" % [words, "\n[i]Wrong words? Press [b]Enter[/b] to write them.[/i]" if via == "voice" else ""], wc)
	var job := forge_fx.begin(words, wc)
	ux_event.emit("forging", {words = words})
	var t0 := Time.get_ticks_msec()
	var data: Dictionary
	if forge_hook.is_valid():
		data = await forge_hook.call(words)
	else:
		data = await net.post_json("/api/spell", {incantation = words})
	if data.has("spell") and data.spell is Dictionary:
		var spell := add_spell(data.spell, key)
		if spell.is_empty():
			spell = add_spell(presets.emberBolt.duplicate(true), key)   # never: the forge's spells are valid
		forge_fx.bind(job, spell)
		if _asked_too_many(words, spell):
			narrate("ev_thousand")
		var i := assign_slot(spell)
		ux_event.emit("forged", {spell = spell})
		# the page binds (a flash in the book), then the book turns to it
		await get_tree().create_timer(0.45).timeout
		if state == "menu" or state == "lobby" or pages_index(spell) < 0:
			_weave_end()
			return
		show_page(pages_index(spell) + 1, false)
		audio.play("page", player.center())
		ui.toast("✦ Written into your spellbook: [b]%s[/b]%s · page %d" % [spell.name,
			(" [i](%s)[/i]" % spell.meaning) if String(spell.get("meaning", "")) != "" else "", page + 1])
		ui.card(spell, data.get("source", "claude"), float(data.get("ms", Time.get_ticks_msec() - t0)), false)
		audio.play("forged", player.center())
		if data.get("source") == "fallback":
			ui.feed("[color=#ffc080]Claude unavailable: %s[/color]" % String(data.get("error", "")).left(120))
		ui.ptt("ok", "✦ [b]%s[/b] → slot %d" % [spell.name, i + 1])
		if state == "playing":
			_cast_via = "forge"
			cast_spell(spell, i)
	else:
		var why := String(data.get("error", "no answer"))
		forge_fx.fail(job, _short_why(why))
		narrate("ev_forge_fail")
		ui.ptt("bad", "The weave unravels: %s" % why)
		audio.play("fizzle", player.hand_pos())
		ux_event.emit("forge_failed", {why = why})
	_weave_end()


## A forge error in a few plain words, for the page of the book.
static func _short_why(why: String) -> String:
	if why.contains("reach"):
		return "The spell forge cannot be reached."
	if why.contains("timeout") or why.contains("time"):
		return "The forge took too long."
	return why.left(80)


func _weave_begin(msg: String, c: Color) -> void:
	weaving += 1
	ui.ptt("weaving", msg)
	ui.weaving(c)
	player.weave_color = c
	audio.hum(true)


func _weave_end() -> void:
	weaving -= 1
	if weaving == 0:
		ui.weaving(Color(0, 0, 0, 0))
		player.weave_color = Color(0, 0, 0, 0)
		audio.hum(false)
	ui.ptt_idle_later(3.0)


# ---------------------------------------------------------------- push to talk
func ptt_down() -> void:
	if ptt_held or state != "playing":
		return
	if not voice.available():
		ui.ptt("bad", "No microphone found. Press [b]Enter[/b] to type a spell.")
		return
	if page > 0 and listen_mode == "hands_free":
		show_page(0)   # V always forges: it turns to the Spell Creator page
	ptt_held = true
	audio.play("blip_on", player.center(), 0.5)
	ui.ptt("live", "[i]listening ...[/i]")
	voice.start()


func ptt_up() -> void:
	if not ptt_held:
		return
	ptt_held = false
	audio.play("blip_off", player.center(), 0.5)
	ui.ptt("weaving", "[i]hearing your words ...[/i]")
	var pcm := voice.stop()
	if pcm.size() < 3200:
		ui.ptt("bad", "Too short. Hold [b]V[/b] while you speak.")
		return
	var res := await net.post_bytes(transcribe_path(), pcm)
	var text := String(res.get("text", "")).strip_edges()
	if text == "":
		ui.ptt("bad", "I did not hear words%s\nPress [b]Enter[/b] to write the spell instead." % ((": " + String(res.error)) if res.has("error") else "."))
		ui.ptt_idle_later(3.0)
		return
	ui.ptt("live", "» %s" % text)
	on_spoken(text, "voice")


## Enter: the spell line (typed spells, for players without a microphone or in a noisy room).
## It works like speaking with V: the name or meaning of a spell in the book casts it (same fuzzy
## match as the voice), other words forge a new spell. In a network game T opens the chat instead;
## a chat line that starts with "/" goes to the spell line too.
func open_typebox() -> void:
	typing = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# speech-to-text heard wrong words a moment ago: the line opens with them, to fix and send again
	var fix := last_heard if last_heard != "" and Time.get_ticks_msec() - last_heard_ms < HEARD_FIX_MS else ""
	last_heard = ""
	ui.typebox(true, page > 0, fix)


func close_typebox(text: String) -> void:
	typing = false
	ui.typebox(false)
	if state == "playing":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if text.strip_edges() != "":
		on_spoken(text, "typed")


## Network games: T opens a chat line (Enter sends, Esc closes).
func open_chat() -> void:
	typing = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	ui.chatbox(true)


func close_chat(text: String) -> void:
	typing = false
	ui.chatbox(false)
	if state == "playing":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var t := text.strip_edges()
	if t.begins_with("/") and t.length() > 1:
		on_spoken(t.substr(1), "typed")   # "/a ball of fire": a typed spell, not a chat line
	elif t != "":
		mp.say(text)


func toggle_book() -> void:
	if state != "playing" and not book_open:
		return
	map_open = false
	book_open = not book_open
	audio.play("page", player.center())
	ux_event.emit("book", {open = book_open})
	if book_open:
		ui.show_screen("book")
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		ui.show_screen("hud")
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func toggle_map() -> void:
	if book_open or (state != "playing" and not map_open):
		return
	map_open = not map_open
	ui.show_screen("map" if map_open else "hud")


# ---------------------------------------------------------------- input
## Menu keys come first, so a focused list or button in the book cannot eat Tab or Esc.
func _input(ev: InputEvent) -> void:
	if typing or not (ev is InputEventKey or ev is InputEventJoypadButton or ev is InputEventAction):   # SETTINGS hook: gamepad too
		return
	var handled := true
	if ev.is_action_pressed("pause"):
		if map_open:
			toggle_map()
		elif book_open:
			toggle_book()
		elif state == "playing":
			pause()
		elif state == "paused":
			resume()
		else:
			handled = false
	elif ev.is_action_pressed("book") and not ev.is_echo() and (state == "playing" or book_open):
		toggle_book()
	elif ev.is_action_pressed("map") and not ev.is_echo() and (state == "playing" or map_open):
		toggle_map()
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


func _unhandled_input(ev: InputEvent) -> void:
	if typing:
		return
	if ev is InputEventMouseMotion and state == "playing" and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.look(ev.relative.x, ev.relative.y * GameSettings.mouse_y, sens)   # SETTINGS hook: invert Y
		return
	if state == "lobby" and ev.is_action_pressed("type"):
		ui.lobby_focus_chat()
		return
	if state != "playing":
		if ev.is_action_released("ptt"):
			ptt_up()
		return
	if book_open:
		return
	if ev is InputEventMouseButton:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if ev.pressed:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		match ev.button_index:
			MOUSE_BUTTON_LEFT:
				mouse_held = ev.pressed
				if ev.pressed:
					player.attack()
			MOUSE_BUTTON_RIGHT:
				if ev.pressed:
					cast_current()
			MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2:
				if ev.pressed:
					ptt_down()
				else:
					ptt_up()
			MOUSE_BUTTON_WHEEL_DOWN:
				if ev.pressed:
					flip(1)
			MOUSE_BUTTON_WHEEL_UP:
				if ev.pressed:
					flip(-1)
		return
	if ev.is_action_pressed("ptt") and not ev.is_echo():
		ptt_down()
	elif ev.is_action_released("ptt"):
		ptt_up()
	elif ev.is_action_pressed("take") and not ev.is_echo():
		if nearest_pickup() or not dungeon.interact():
			take_pickup()
	elif ev.is_action_pressed("flask_hp") and not ev.is_echo() and mode == "dungeon":
		dungeon.drink("hp")
	elif ev.is_action_pressed("flask_mana") and not ev.is_echo() and mode == "dungeon":
		dungeon.drink("mana")
	elif ev.is_action_pressed("cast") and not ev.is_echo():
		cast_current()
	elif ev.is_action_pressed("page_next"):
		flip(1)
	elif ev.is_action_pressed("page_prev"):
		flip(-1)
	elif ev.is_action_pressed("type"):
		open_typebox()
	elif ev.is_action_pressed("chat") and not ev.is_echo() and mp.active:
		open_chat()
	elif ev.is_action_pressed("offer") and not ev.is_echo() and mp.active:
		trade.offer_open_page()
	elif ev.is_action_pressed("answer_yes") and not ev.is_echo() and trade.has_offer():
		trade.answer(true)
	elif ev.is_action_pressed("answer_no") and not ev.is_echo() and trade.has_offer():
		trade.answer(false)
	elif ev is InputEventKey and ev.pressed and not ev.echo:
		var n: int = ev.physical_keycode - KEY_1
		if n >= 0 and n < SLOT_COUNT:
			selected = n
			if slots[n] != null and pages_index(slots[n]) >= 0:
				show_page(pages_index(slots[n]) + 1)   # the book turns to that spell


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and state == "playing" and not typing:
		mouse_held = false
		ptt_up()
		pause()


# ---------------------------------------------------------------- loop
func _physics_process(dt: float) -> void:
	time += dt
	if state == "menu" or state == "lobby":
		_menu_camera()
		return
	# a network game goes on while one player looks at the pause menu
	if state != "playing" and state != "dead" and not (state == "paused" and mp.active):
		return
	var ctl := state == "playing" and not typing and not book_open
	voice.listen(_want_listen())
	var mv := Vector2.ZERO
	if ctl:
		mv = Input.get_vector("left", "right", "fwd", "back")
	player.tick(dt, mv, ctl and Input.is_action_pressed("sprint"), ctl and Input.is_action_pressed("jump"))
	for a in actors.duplicate():
		if a is Enemy:
			a.tick(dt)
	mp.tick(dt)
	for a in actors.duplicate():
		if a is Enemy and a.remove_me:
			mp.enemy_removed(a)
			actors.erase(a)
			a.queue_free()
	if mouse_held and ctl and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.attack()
	var near := nearest_pickup() if state == "playing" else null
	if near:
		ui.prompt("[b]E[/b]  Take %s%s" % [Weapons.DATA[near.weapon.type].name,
			(" · " + near.weapon.enchant.name) if near.weapon.get("enchant") else ""])
	else:
		ui.prompt(dungeon.prompt())
	if mode == "battle" and not mp.puppet() and (state == "playing" or mp.active):
		var enemies := actors.filter(func(a): return a is Enemy and a.team != player.team).size()
		if intermission > 0.0:
			intermission -= dt
			if intermission <= 0.0:
				next_wave()
		elif enemies == 0:
			intermission = 5.0
			if wave > 0:
				mp.feed_all("✦ [b]Wave %d cleared![/b] You recover." % wave)
				player.heal(35.0)
				player.mana = player.max_mana
				for rp in mp.peers.values():
					rp.heal(35.0)
					rp.mana = rp.max_mana
	if mode == "ctf":
		ctf.tick(dt)   # CTF hook: the rules, the bot, respawns offline
	if mode == "practice" and not mp.puppet():
		for r in respawns.duplicate():
			r.t -= dt
			if r.t <= 0.0:
				respawns.erase(r)
				_spawn_dummy(r.pos)
	if state == "dead":
		_dead_t -= dt
		player.camera.rotation.z = lerpf(player.camera.rotation.z, 0.5, dt * 2.0)
		player.camera.position.y = lerpf(player.camera.position.y, 0.4, dt * 2.0)
		if _dead_t <= 0.0 and _dead_t > -1.0 and not mp.active and mode != "ctf":   # CTF hook: ctf.gd brings you back
			_dead_t = -5.0
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			if mode == "dungeon":
				ui.game_over(dungeon.death_text(_death_source))
			else:
				ui.game_over("Slain by [b]%s[/b]\nWave %d · %d foes defeated\n%d spells in your spellbook" % [_death_source, wave, kills, book.size()])


## Game over: "Try again" (a dungeon run starts that dungeon again).
func retry() -> void:
	if mode == "dungeon" and dungeon.retry():
		return
	start(mode)


func _menu_camera() -> void:
	var t := time * 0.04 + 0.6
	var cx: float = TD.CASTLE.x
	var cz: float = TD.CASTLE.z
	menu_cam.look_at_from_position(Vector3(cx + sin(t) * 75.0, 34.0 + sin(t * 2.0) * 3.0, cz + cos(t) * 75.0),
		Vector3(cx, TD.CASTLE.ground + 6.0, cz), Vector3.UP)


# ================================================================ UX: the saved spellbook
## Writes a spell into the book as a new last page (forged, traded, from a share code).
## The spell is cleaned like one read from the book file (so a page is the same before and after a
## restart). One page per spell name: an older page with the same name is replaced. Saves the book.
## Returns the page (the clean spell), or {} when it is not a valid spell.
func add_spell(raw: Dictionary, key := "", from := "") -> Dictionary:
	var spell := SpellStore.clean_spell(raw, false)
	if spell.is_empty():
		return {}
	if key == "":
		key = SpellStore.key_of(spell)
	if key == "":
		key = "page %d" % Time.get_ticks_msec()
	for k in book.keys():
		if k != key and String(book[k].get("name", "")) == String(spell.get("name", "")):
			_remove_key(k)
	var last := 0.0
	for sp in book.values():
		last = maxf(last, float(sp.get("createdAt", 0.0)))
	spell.createdAt = maxf(Time.get_unix_time_from_system() * 1000.0, last + 1.0)
	if from != "":
		spell.from = from.left(40)
	book[key] = spell
	new_keys["spell:" + key] = true
	SpellLook.warm(spell, main)
	rebuild_pages()
	var gone := SpellStore.overflow(pages)
	if not gone.is_empty():
		var names: PackedStringArray = []
		for i in range(gone.size() - 1, -1, -1):
			var old: Dictionary = pages[gone[i]]
			names.append(String(old.name))
			_remove_key(_key_of_page(old))
		rebuild_pages()
		ui.feed("[color=#ffc080]Your book is full (%d pages). The oldest page left it: %s. Pin a page in the book (Tab) to keep it.[/color]" % [
			SpellStore.MAX_SPELLS, ", ".join(names)])
	save_book()
	return spell


## Saves the book (pages in order and enchantments) when storage is on.
func save_book() -> void:
	if not store_on:
		return
	var err := SpellStore.save_book(pages, enchants)
	if err != "":
		ui.feed("[color=#ff9080]The spellbook was not saved: %s[/color]" % err)


func _key_of_page(sp: Dictionary) -> String:
	for k in book:
		if book[k] == sp:
			return k
	for k in book:
		if String(book[k].get("name", "")) == String(sp.get("name", "")):
			return k
	return ""


func _remove_key(k: String) -> void:
	if not book.has(k):
		return
	var sp: Dictionary = book[k]
	book.erase(k)
	new_keys.erase("spell:" + k)
	for i in SLOT_COUNT:
		if slots[i] != null and String(slots[i].name) == String(sp.name):
			slots[i] = null


## Tears page i (0 = the first spell, not the Creator page) out of the book. The UI asks first.
func delete_page(i: int) -> bool:
	if i < 0 or i >= pages.size():
		return false
	var sp: Dictionary = pages[i]
	_remove_key(_key_of_page(sp))
	rebuild_pages()
	show_page(mini(page, pages.size()), false)
	save_book()
	ui.toast("[b]%s[/b] was torn out of your spellbook" % sp.name)
	return true


## Pinned pages never leave a full book by themselves.
func toggle_pin(i: int) -> bool:
	if i < 0 or i >= pages.size():
		return false
	var sp: Dictionary = pages[i]
	if sp.get("pinned", false):
		sp.erase("pinned")
	else:
		sp.pinned = true
	save_book()
	return sp.get("pinned", false)


func export_code(i: int) -> String:
	if i < 0 or i >= pages.size():
		return ""
	return SpellStore.export_code(pages[i])


## A share code from a friend: "" when the spell was added, else why not.
func import_code(code: String) -> String:
	var res := SpellStore.import_code(code)
	if res.has("error"):
		return res.error
	var sp: Dictionary = res.spell
	for p in pages:
		if String(p.name) == String(sp.name):
			return "[b]%s[/b] is already in your book." % sp.name
	add_spell(sp, "", "a share code")
	ui.toast("✦ Written into your spellbook: [b]%s[/b] (from a share code)" % sp.name)
	audio.play("page", player.center())
	return ""


# ================================================================ UX: the tutorial
var _tutorial_starting := false
const TUTORIAL_KEY := "tutorial"


## Main menu "Tutorial": the castle yard with a guided first spell.
func start_tutorial() -> void:
	if mp.active:
		mp.leave()
	_tutorial_starting = true
	start("practice")
	_tutorial_starting = false
	if tutorial:
		tutorial.queue_free()
	tutorial = Tutorial.new()
	tutorial.name = "Tutorial"
	add_child(tutorial)
	tutorial.begin(self)
	_set_setting(TUTORIAL_KEY, "offered", true)


## done: the player finished it (not skipped).
func stop_tutorial(done: bool) -> void:
	if tutorial == null:
		return
	if not done and narrator:
		narrator.hush()
	var t := tutorial
	tutorial = null
	t.end()
	t.queue_free()
	if done:
		_set_setting(TUTORIAL_KEY, "done", true)
	ui.tutorial_panel("", "")


## The first time the game starts (with a screen, not in a test), the menu offers the tutorial.
func _offer_tutorial() -> void:
	if not store_on or DisplayServer.get_name() == "headless" or state != "menu":
		return
	var c := ConfigFile.new()
	c.load(GameSettings.path())
	if c.get_value(TUTORIAL_KEY, "offered", false):
		return
	_set_setting(TUTORIAL_KEY, "offered", true)
	ui.offer_tutorial()


func _set_setting(section: String, key: String, value) -> void:
	if SpellStore.path() != SpellStore.DEFAULT_PATH:
		return   # tests and screenshots leave the player's settings alone
	var c := ConfigFile.new()
	c.load(GameSettings.path())
	c.set_value(section, key, value)
	if GameSettings.path() != "":   # tests and screenshots never write the player's file
		c.save(GameSettings.path())


# ================================================================ the narrator
## The old wizard says a recorded line (scripts/narrator.gd), if he is on and has it. Local only.
func narrate(id: String, force := false) -> void:
	if narrator:
		narrator.say(id, force)


## The words asked for more of something than any spell may have (a thousand swords, a hundred
## wolves ...) and the forge gave the most it can: the narrator has a word about that.
static func _asked_too_many(words: String, spell: Dictionary) -> bool:
	var w := words.to_lower()
	var big := false
	for k in ["thousand", "hundred", "million", "infinite", "endless", "countless", "1000", "100 "]:
		if w.contains(k):
			big = true
	var re := RegEx.create_from_string("\\b(\\d+)\\b")
	for m in re.search_all(w):
		if int(m.get_string(1)) > 24:
			big = true
	if not big:
		return false
	for e in spell.get("effects", []):
		if e is Dictionary and int(e.get("count", 0)) >= 24:
			return true
	return false
