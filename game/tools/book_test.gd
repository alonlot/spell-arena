extends SceneTree
## The spellbook's pages and spoken spell names, in the real game (no microphone: the words go
## straight to Game.heard_words / on_spoken, as the speech-to-text would give them).
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/book_test.gd -- --start practice --quality 1

var main: Node
var f := 0
var fails := 0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(_dt: float) -> bool:
	f += 1
	var g: Game = Game.I
	if g == null or g.state != "playing" or f < 60:
		return false
	if f == 60:
		_run(g)
		print("BOOK TEST DONE fails=%d" % fails)
		quit(1 if fails else 0)
	return false


func _ready_mana(g: Game) -> void:
	g.player.mana = g.player.max_mana
	g.player.cooldowns.clear()


func _run(g: Game) -> void:
	# a book of five spells (presets stand in for forged ones)
	g.book.clear()
	var t := 1000.0
	for k in ["emberBolt", "sunLance", "stormCrown", "phoenixWings", "falseSelf"]:
		var sp: Dictionary = g.presets[k].duplicate(true)
		sp.createdAt = t
		t += 1000.0
		g.book[SpellMatch.key(sp.incantation)] = sp
	g.rebuild_pages()
	g.show_page(0, false)
	_check(g.pages.size() == 5 and g.pages[0].name == "Telum Ignis" and g.pages[4].name == "Imago Fallax", "pages in order: %s" % [g.pages.map(func(s): return s.name)])
	_check(g.page_spell().is_empty(), "page 1 is the Spell Creator")
	g.listen_mode = "hands_free"
	g.voice._ok = true   # pretend a microphone is there
	if g.voice._mic == null:
		g.voice._mic = AudioStreamPlayer.new()
		g.voice.add_child(g.voice._mic)
		g.voice._rec = AudioEffectRecord.new()
		g.voice._cap = AudioEffectCapture.new()
	_check(not g._want_listen(), "the Creator page does not listen")
	g.flip(1)
	_check(g.page == 1 and g.page_spell().name == "Telum Ignis", "the wheel turns to page 2: %s" % g.page_spell().get("name"))
	_check(g._want_listen(), "a spell page listens (hands-free)")
	g.flip(-2)
	_check(g.page == 5, "turning back from page 1 goes to the last page (%d)" % g.page)
	g.flip(1)
	_check(g.page == 0, "and on to the Creator again")

	# say the open page's name, misheard
	g.show_page(3, false)
	_ready_mana(g)
	var mana0 := g.player.mana
	var sp := g.heard_words("Corona tempest artist")
	_check(sp.get("name") == "Corona Tempestatis" and g.player.mana < mana0, "open page, misheard name casts: %s" % sp.get("name"))
	# another page's name, said clearly: casts and turns the book to it
	_ready_mana(g)
	sp = g.heard_words("Lancea Solis")
	_check(sp.get("name") == "Lancea Solis" and g.page == 2, "another page's name casts and turns the book (page %d)" % (g.page + 1))
	# its English meaning
	_ready_mana(g)
	sp = g.heard_words("wings of the phoenix")
	_check(sp.get("name") == "Alae Phoenicis", "the English meaning casts: %s" % sp.get("name"))
	# talk that is not a spell
	_ready_mana(g)
	mana0 = g.player.mana
	for words in ["hello there how are you", "watch out behind you", "okay let's go", "what", "nice shot"]:
		sp = g.heard_words(words)
		_check(sp.is_empty(), "\"%s\" casts nothing" % words)
	_check(is_equal_approx(g.player.mana, mana0), "no mana spent on talk")

	# hold mode: spell pages do not listen; V-speech still casts a name
	g.set_listen_mode("hold")
	_check(not g._want_listen(), "hold mode: no hands-free listening")
	g.show_page(1, false)
	_ready_mana(g)
	g.on_spoken("tell them ignis")
	_check(g.player.cooldowns.has("Telum Ignis"), "hold mode: V and a misheard name casts it")
	g.set_listen_mode("hands_free")
	# V on a spell page (hands-free) turns to the Creator page
	g.show_page(2, false)
	g.ptt_down()
	_check(g.page == 0, "V on a spell page turns to the Spell Creator")
	g.ptt_held = false
	g.voice._ok = false
	# number keys turn to that slot's spell
	g.slots[0] = g.pages[3]
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_1
	ev.pressed = true
	g._unhandled_input(ev)
	_check(g.page == 4, "key 1 turns to the slot's spell (page %d)" % (g.page + 1))
	# Q casts the open page
	_ready_mana(g)
	g.cast_current()
	_check(g.player.cooldowns.has(g.pages[3].name), "Q casts the open page's spell")
	# the hand book shows the page
	_check(g.player._page_title.text == g.pages[3].name, "the hand book shows \"%s\"" % g.player._page_title.text)
	_check(g.player._page_left.text.contains("Wings of the Phoenix"), "and its meaning")
	g.show_page(0, false)
	_check(g.player._page_title.text == "Spell Creator", "page 1 reads Spell Creator")
