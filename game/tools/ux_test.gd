extends SceneTree
## UX test, in the real game, headless: the tutorial with fake inputs (typed spells without a
## microphone, then the voice path with a pretend microphone, a forge failure and Skip), typed forge
## and typed cast (also "/" in the chat line), the forge wait in the book, the saved spellbook
## (save -> restart -> load gives the same pages, pins, tearing out a page, a broken or too strong
## file), and share codes (round trip, bad codes refused).
## The spell forge is faked (Game.forge_hook): presets stand in for forged spells, after a delay.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/ux_test.gd -- --start practice --quality 1 --book user://ux_test_book.json

const BOOK := "user://ux_test_book.json"

var main: Node
var f := 0
var fails := 0
var started := false
var g: Game


func _initialize() -> void:
	# a fresh book for this test (never the player's own file)
	if FileAccess.file_exists(BOOK):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BOOK))
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(_dt: float) -> bool:
	f += 1
	g = Game.I
	if g == null or g.state != "playing" or f < 60 or started:
		return false
	started = true
	_run()
	return false


func _wait(s: float) -> void:
	await create_timer(s).timeout


## Stand-in for the spell forge: a preset after a delay ("fail" in the words: no answer).
var forged_words: Array = []

func _fake_forge(words: String) -> Dictionary:
	forged_words.append(words)
	await create_timer(1.6).timeout
	if words.contains("fail"):
		return {error = "cannot reach the spell server at http://127.0.0.1:5173"}
	var k := "emberBolt"
	if words.contains("shield"):
		k = "ward"
	elif words.contains("wolves") or words.contains("summon"):
		k = "boneCall"
	elif words.contains("frost"):
		k = "frostShards"
	var sp: Dictionary = g.presets[k].duplicate(true)
	sp.incantation = words
	return {spell = sp, source = "claude", ms = 1600}


func _key(code: Key, unhandled := true) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.physical_keycode = code
		ev.pressed = pressed
		if unhandled:
			g._unhandled_input(ev)
		else:
			g._input(ev)


func _type(text: String) -> void:
	g.open_typebox()
	_check(g.typing and g.ui.type_panel.visible, "Enter opens the spell line (\"%s\")" % g.ui.type_title.text.left(40))
	g.close_typebox(text)


func _step() -> String:
	return g.tutorial.step_name() if g.tutorial else "(none)"


func _until(what: String, cond: Callable, limit := 6.0) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await _wait(0.1)
		t += 0.1
	_check(false, "timed out waiting for: " + what)
	return false


func _run() -> void:
	g.forge_hook = _fake_forge
	_check(g.store_on and SpellStore.path() == BOOK, "storage is on with the test book (%s)" % SpellStore.path())
	g.voice._ok = false   # no microphone
	g.book.clear()
	g.rebuild_pages()
	g.show_page(0, false)
	await _tutorial_typed()
	await _tutorial_voice()
	await _forge_fail()
	await _typed_outside()
	await _heard_fix()
	await _save_load()
	_codes()
	_bad_file()
	print("UX TEST DONE fails=%d" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- tutorial, no microphone
func _tutorial_typed() -> void:
	print("-- tutorial (no microphone: typed spells)")
	g.start_tutorial()
	_check(g.tutorial != null and _step() == "walk", "the tutorial starts in the castle yard: %s, mode %s" % [_step(), g.mode])
	_check(g.ui.tut_panel.visible and g.ui.tut_text.text.contains("W A S D"), "one short instruction: \"%s\"" % g.ui.tut_text.text.left(60))
	g.player.global_position += Vector3(4.5, 0, 0)
	await _until("walk", func(): return _step() == "book_open")
	_key(KEY_TAB, false)
	_check(g.book_open and _step() == "book_close", "Tab opens the book -> %s" % _step())
	_key(KEY_TAB, false)
	_check(not g.book_open and _step() == "forge", "Tab closes it -> %s" % _step())
	_check(g.page == 0 and g.ui.tut_text.text.contains("Enter"), "no microphone: the forge step teaches typing")
	_type("a ball of fire")
	await _wait(1.25)
	_check(g.forge_fx.busy() and g.player._page_left.text.contains("a ball of fire"), "the book writes the words while the forge works: \"%s\"" % g.player._page_left.text.strip_edges().replace("\n", " ").left(50))
	_check(g.player._page_right.text.length() > 3, "ink runes write themselves on the right page: \"%s\"" % g.player._page_right.text.left(24))
	_check(g.ui.tut_text.text.contains("forge is writing"), "the tutorial says the forge is writing")
	var x0 := g.player.global_position
	g.player.tick(0.1, Vector2(0, -1), false, false)
	_check(g.player.global_position.distance_to(x0) > 0.01, "the player can still move while the forge works")
	await _until("forged", func(): return _step() == "turn")
	_check(g.pages.size() == 1 and g.tutorial.first.get("name") == "Telum Ignis", "the first spell is a page: %s" % g.tutorial.first.get("name"))
	await _until("bind and turn", func(): return g.page == 1)
	_check(g.page_spell().get("name") == "Telum Ignis", "the book turned to the new page")
	await _wait(0.8)
	g.flip(-1)
	await _wait(0.2)
	g.flip(1)
	await _until("turn", func(): return _step() == "say")
	_check(g.ui.tut_text.text.contains("Telum Ignis") and g.ui.tut_text.text.contains("type"), "say step names the spell and teaches typing")
	g.player.cooldowns.clear()
	_type("telum ignis")
	await _until("typed cast", func(): return _step() == "key")
	g.player.cooldowns.clear()
	_key(KEY_Q)
	await _until("key cast", func(): return _step() == "dummies")
	var hit := 0
	for a in g.actors:
		if a is Enemy and a.dummy and hit < 3:
			a.take_damage(12.0, g.player)
			hit += 1
			await _wait(0.15)
	_check(hit == 3, "three dummies in the yard")
	await _until("dummies", func(): return _step() == "second")
	g.flip(-1)
	_type("a fireball again but frost")
	await _until("forged same kind", func(): return g.ui.tut_text.text.contains("same kind"))
	_check(_step() == "second", "a second spell of the same kind does not count")
	_type("a shield of ice around me")
	await _until("second", func(): return _step() == "cast2", 8.0)
	_check(g.tutorial.second.get("name") == "Scutum Lucis", "the second spell is a shield: %s" % g.tutorial.second.get("name"))
	await _until("turn to it", func(): return g.page_spell().get("name") == "Scutum Lucis")
	g.player.cooldowns.clear()
	_key(KEY_Q)
	await _until("done", func(): return _step() == "done")
	_check(g.ui.tut_text.text.contains("Well done"), "the tutorial ends: \"%s\"" % g.ui.tut_text.text.left(40))
	for l in g.tutorial.log_lines:
		print("   ", l)
	g.stop_tutorial(true)
	_check(g.tutorial == null and not g.ui.tut_panel.visible, "the panel goes away")


# ---------------------------------------------------------------- tutorial, voice, forge failure, skip
func _tutorial_voice() -> void:
	print("-- tutorial (pretend microphone: voice), a failed forge, skip")
	g.voice._ok = true
	g.voice.set_process(false)   # no real capture behind the pretend microphone
	if g.voice._mic == null:
		g.voice._mic = AudioStreamPlayer.new()
		g.voice.add_child(g.voice._mic)
		g.voice._rec = AudioEffectRecord.new()
		g.voice._cap = AudioEffectCapture.new()
	g.listen_mode = "hands_free"
	var n0 := g.pages.size()
	g.start_tutorial()
	g.tutorial._go(Tutorial.STEPS.find("forge"))
	_check(g.ui.tut_text.text.contains("hold [b]V[/b]"), "with a microphone the forge step says: hold V")
	g.on_spoken("this will fail", "voice")   # as push-to-talk hands it over
	await _until("fallback", func(): return _step() == "turn")
	_check(g.tutorial.first.get("name") == "Telum Ignis" and g.ui.tut_text.text.contains("did not answer"), "forge down: the book gives a ready spell and says so")
	_check(g.pages.size() == n0, "no second copy of a page with the same name (%d pages)" % g.pages.size())
	g.tutorial._go(Tutorial.STEPS.find("say"))
	_check(g.ui.tut_text.text.contains("just say its name"), "hands-free: \"just say its name\"")
	g.show_page(g.pages_index(g.tutorial.first) + 1, false)
	g.player.cooldowns.clear()
	var sp := g.heard_words("tell um ignis")
	_check(sp.get("name") == "Telum Ignis" and _step() == "key", "a misheard name on its page casts it -> %s" % _step())
	# Skip from the pause menu
	g.pause()
	_check(g.ui.pause_skip_btn.visible, "the pause menu has Skip tutorial")
	g.ui.pause_skip_btn.pressed.emit()
	_check(g.tutorial == null and g.state == "playing", "Skip ends the tutorial and goes back to the game")
	g.voice._ok = false
	g.voice.set_process(true)


func _forge_fail() -> void:
	print("-- the forge fails")
	g.show_page(0, false)
	g.on_spoken("a spell that will fail", "typed")
	await _until("fade", func(): return g.forge_fx._state == "fade", 4.0)
	await _wait(0.3)
	_check(g.player._page_left.text.contains("ink fades") and g.player._page_left.text.contains("cannot be reached"), "the ink fades with a clear message: \"%s\"" % g.player._page_left.text.strip_edges().replace("\n", " "))
	_check(g.ui.ptt_label.text.contains("unravels"), "and the HUD says so")
	await _until("restored", func(): return not g.forge_fx.busy(), 5.0)
	_check(g.player._page_title.text == "Spell Creator" and g.player._page_left.text.contains("Hold V"), "the Creator page comes back")


func _typed_outside() -> void:
	print("-- typed spells outside the tutorial")
	var n0 := g.pages.size()
	g.show_page(0, false)
	_type("summon two wolves to fight for me")
	await _until("typed forge", func(): return g.pages.size() == n0 + 1, 5.0)
	_check(g.pages[-1].name == "Ossa Surgite", "a typed spell is forged and written as the last page: %s" % g.pages[-1].name)
	await _wait(0.6)
	g.show_page(1, false)
	g.player.cooldowns.clear()
	g.player.mana = g.player.max_mana
	g.close_chat("/scutum lucis")
	_check(g.player.cooldowns.has("Scutum Lucis"), "a chat line starting with / casts by name")
	g.player.cooldowns.clear()
	g.open_typebox()
	_check(g.ui.type_title.text.begins_with("Type a spell's name"), "on a spell page the line says it casts by name")
	g.close_typebox("")
	g.show_page(0, false)
	g.open_typebox()
	_check(g.ui.type_title.text.begins_with("Write a new spell"), "on the Creator page it says: write a new spell")
	g.close_typebox("")


# ---------------------------------------------------------------- wrong words from speech-to-text
## The Spell Creator page tells how to write a spell; after a spoken forge, Enter opens the spell line
## with the heard words to correct; only once, and only for a short time.
func _heard_fix() -> void:
	print("-- heard words to correct")
	g.show_page(0, false)
	_check(g.player._page_left.text.contains("press Enter"), "the Spell Creator page says a spell can be written: \"%s\"" % g.player._page_left.text.strip_edges().replace("\n", " ").left(70))
	g.on_spoken("a ball of fryer", "voice")
	_check(g.ui.ptt_label.text.contains("Wrong words"), "the weave line offers to write the words")
	await _until("spoken forge", func(): return g.weaving == 0, 5.0)
	await _wait(0.6)
	g.open_typebox()
	_check(g.ui.type_edit.text == "a ball of fryer" and g.ui.type_title.text.begins_with("The words I heard"),
		"Enter after a spoken forge opens the line with the heard words: \"%s\"" % g.ui.type_edit.text)
	_check(g.ui.type_edit.get_selected_text() == "a ball of fryer", "the heard words are selected: typing replaces them")
	g.close_typebox("a ball of frost")
	await _wait(0.2)
	await _until("corrected forge", func(): return g.weaving == 0, 5.0)
	_check(forged_words.size() >= 2 and forged_words[-1] == "a ball of frost" and forged_words[-2] == "a ball of fryer",
		"the corrected words go to the forge: %s" % str(forged_words.slice(-2)))
	await _wait(0.6)
	g.open_typebox()
	_check(g.ui.type_edit.text == "", "the heard words are offered only once")
	g.close_typebox("")
	g.last_heard = "old words"
	g.last_heard_ms = Time.get_ticks_msec() - 31000
	g.open_typebox()
	_check(g.ui.type_edit.text == "", "old heard words are not offered")
	g.close_typebox("")
	g.show_page(0, false)


# ---------------------------------------------------------------- the saved book
func _snapshot() -> Array:
	var out: Array = []
	for sp in g.pages:
		var c: Dictionary = sp.duplicate(true)
		c.erase("createdAt")
		out.append(JSON.stringify(c, "", true))
	return out


func _save_load() -> void:
	print("-- save, restart, load")
	_check(FileAccess.file_exists(BOOK), "the book was saved to %s" % BOOK)
	var d = JSON.parse_string(FileAccess.get_file_as_string(BOOK))
	_check(d is Dictionary and int(d.get("version", 0)) == SpellStore.VERSION and (d.spells as Array).size() == g.pages.size(), "the file has a version and every page")
	g.toggle_pin(0)
	var before := _snapshot()
	var names := g.pages.map(func(s): return s.name)
	# restart: an empty book, then load as at the start of the game
	g.book.clear()
	g.enchants.clear()
	g.rebuild_pages()
	await g.load_book()
	var after := _snapshot()
	_check(g.pages.map(func(s): return s.name) == names, "same pages in the same order after a restart: %s" % [names])
	var same := before.size() == after.size()
	for i in mini(before.size(), after.size()):
		if before[i] != after[i]:
			same = false
			print("   differs: ", before[i].left(200), "\n         vs ", after[i].left(200))
	_check(same, "every page is the same spell (all fields)")
	_check(g.pages[0].get("pinned", false), "the pin was kept")
	# tear out a page
	var gone: String = g.pages[1].name
	_check(g.delete_page(1), "tear out page 2 (%s)" % gone)
	var res := SpellStore.load_book()
	_check(res.spells.size() == names.size() - 1 and not res.spells.any(func(s): return s.name == gone), "and it is gone from the file")
	# a full book: the oldest pages that are not pinned leave first
	var fake: Array = []
	for i in 63:
		fake.append({name = "p%d" % i, pinned = i == 0 or i == 2})
	var out := SpellStore.overflow(fake, 60)
	_check(out == [1, 3, 4], "a full book drops the oldest unpinned pages: %s" % [out])


func _codes() -> void:
	print("-- share codes")
	var code := g.export_code(0)
	_check(code.begins_with(SpellStore.CODE_PREFIX) and code.length() < 4000, "a share code (%d letters): %s..." % [code.length(), code.left(40)])
	var res := SpellStore.import_code(code)
	var a: Dictionary = g.pages[0].duplicate(true)
	for k in SpellStore.LOCAL_KEYS:
		a.erase(k)
	_check(res.has("spell") and JSON.stringify(res.spell, "", true) == JSON.stringify(a, "", true), "the code gives back the same spell")
	_check(not res.get("spell", {}).has("pinned") and not res.get("spell", {}).has("createdAt"), "without this book's own fields")
	_check(g.import_code(code).contains("already"), "a spell already in the book is not added twice")
	var n0 := g.pages.size()
	var fresh: Dictionary = g.presets.meteor.duplicate(true)
	_check(g.import_code(SpellStore.export_code(fresh)) == "" and g.pages.size() == n0 + 1 and g.pages[-1].name == fresh.name, "a friend's code adds the spell as the last page")
	var bad := {
		"empty": "",
		"words": "hello there",
		"wrong letters": SpellStore.CODE_PREFIX + "!!!!****",
		"cut short": code.left(code.length() - 7),
		"not packed": SpellStore.CODE_PREFIX + Marshalls.utf8_to_base64("{\"name\":\"x\"}"),
		"not json": SpellStore.CODE_PREFIX + Marshalls.raw_to_base64("this is no spell at all".to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)),
		"no effects": SpellStore.CODE_PREFIX + Marshalls.raw_to_base64("{\"name\":\"Empty\",\"effects\":[]}".to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)),
		"unknown effect": SpellStore.CODE_PREFIX + Marshalls.raw_to_base64("{\"name\":\"Odd\",\"effects\":[{\"type\":\"nuke\"}]}".to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)),
		"too long": SpellStore.CODE_PREFIX + "A".repeat(SpellStore.MAX_CODE + 10),
		"zip bomb": SpellStore.CODE_PREFIX + Marshalls.raw_to_base64(("{\"name\":\"" + "a".repeat(400000) + "\"}").to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)),
	}
	for k in bad:
		var r := SpellStore.import_code(bad[k])
		_check(r.has("error") and not r.has("spell"), "bad code refused (%s): %s" % [k, r.get("error", "ACCEPTED")])
	# a too strong spell in a code comes out clamped, like a forged one
	var cheat := {"name": "Cheat Nova", "element": "fire", "manaCost": 1, "cooldown": 0,
		"effects": [{"type": "explosion", "at": "aim", "radius": 60, "damage": 9999}]}
	var c2 := SpellStore.import_code(SpellStore.export_code(cheat))
	var ex: Dictionary = c2.get("spell", {}).get("effects", [{}])[0]
	_check(c2.has("spell") and float(ex.get("damage", 9999)) <= 80.0 and float(ex.get("radius", 60)) <= 14.0 and float(c2.spell.manaCost) >= 20.0,
		"a too strong spell is clamped: damage %s radius %s mana %s" % [ex.get("damage"), ex.get("radius"), c2.get("spell", {}).get("manaCost")])


func _bad_file() -> void:
	print("-- a broken or too strong book file")
	var keep := FileAccess.get_file_as_string(BOOK)
	var f2 := FileAccess.open(BOOK, FileAccess.WRITE)
	f2.store_string(JSON.stringify({"version": 1, "spells": [
		{"name": "Cheat Nova", "element": "fire", "effects": [{"type": "projectile", "count": 500, "damage": 1000, "speed": 999}]},
		"not a spell", 42, {"name": "Cheat Nova", "effects": [{"type": "explosion"}]},
		{"name": "Good", "element": "ice", "effects": [{"type": "projectile", "damage": 10}]}]}))
	f2.close()
	var res := SpellStore.load_book()
	_check(res.spells.size() == 2 and int(res.dropped) == 3, "broken entries and a second page with the same name are dropped (%d kept, %d dropped)" % [res.spells.size(), res.dropped])
	var pr: Dictionary = res.spells[0].effects[0] if not res.spells.is_empty() else {}
	_check(int(pr.get("count", 500)) <= 24 and float(pr.get("damage", 1000)) <= 60.0 and float(pr.get("speed", 999)) <= 90.0,
		"a too strong page from the file is clamped (count %s damage %s speed %s)" % [pr.get("count"), pr.get("damage"), pr.get("speed")])
	var f3 := FileAccess.open(BOOK, FileAccess.WRITE)
	f3.store_string("{ this is not json")
	f3.close()
	res = SpellStore.load_book()
	_check(res.spells.is_empty() and res.error != "", "a file that is not JSON gives an error, not a crash: %s" % res.error)
	var f4 := FileAccess.open(BOOK, FileAccess.WRITE)
	f4.store_string(keep)
	f4.close()
