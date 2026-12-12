extends SceneTree
## Screenshots of the UX parts in one run (practice yard): the forge wait in the book with the tutorial
## panel, the bind flash, a spell page offer with the spell line open, the big book with its page
## tools, and the menu with the first-start tutorial offer.
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       -s tools/ux_shot.gd -- --out /tmp/shots/ux --start practice --quality 1
## Writes <out>_forge.png, _bind.png, _offer.png, _book.png, _menu.png. The forge is faked.

var main: Node
var prefix := "/tmp/ux"
var f := 0
var started := false
var g: Game
var _release := false


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		prefix = a[i + 1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _process(_dt: float) -> bool:
	f += 1
	g = Game.I
	if g == null or g.state != "playing" or f < 40 or started:
		return false
	started = true
	_run()
	return false


func _wait(s: float) -> void:
	await create_timer(s).timeout


func _shot(nm: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		print("no image (headless?) for ", nm)
		return
	var path := "%s_%s.png" % [prefix, nm]
	img.save_png(path)
	print("saved ", path)


func _hold_forge(words: String) -> Dictionary:
	while not _release:
		await create_timer(0.1).timeout
	var sp: Dictionary = g.presets.emberBolt.duplicate(true)
	sp.name = "Pila Flammae"
	sp.meaning = "Ball of Flame"
	sp.incantation = words
	return {spell = sp, source = "claude", ms = 4200}


func _run() -> void:
	for k in ["sunLance", "stormCrown"]:
		g.add_spell(g.presets[k].duplicate(true))
	g.voice._ok = false
	g.forge_hook = _hold_forge
	g.player.yaw = deg_to_rad(200.0)
	g.player.pitch = -0.05
	g.start_tutorial()
	g.tutorial._go(Tutorial.STEPS.find("forge"))
	await _wait(0.5)
	g.on_spoken("a ball of fire that burns everything", "typed")
	await _wait(3.6)
	await _shot("forge")
	_release = true
	await _wait(0.3)
	await _shot("bind")
	if OS.get_cmdline_user_args().has("--glow"):
		quit(0)   # --glow: only the forge and bind shots
		return
	await _wait(1.2)
	g.stop_tutorial(false)
	g.trade.set_process(false)   # no network game here: keep the offer on screen
	g.trade._got_offer(7, "Aldric", JSON.stringify(g.presets.holyDome), false)
	g.show_page(1, false)
	await _wait(0.6)
	g.open_typebox()
	g.ui.type_edit.text = "corona temp"
	await _wait(0.4)
	await _shot("offer")
	if OS.get_cmdline_user_args().has("--short"):
		quit(0)   # --short: only the forge, bind and offer shots
		return
	g.close_typebox("")
	g.trade.incoming.clear()
	g.trade._refresh()
	g.toggle_book()
	await _wait(0.3)
	g.ui.book_list.select(0)
	g.ui._book_select(0)
	for b in g.ui.book_tools.get_children():
		if b is Button and b.text == "Share code":
			b.pressed.emit()
	await _wait(0.3)
	await _shot("book")
	g.toggle_book()
	g.to_menu()
	g.ui.offer_tutorial()
	await _wait(0.8)
	await _shot("menu")
	quit(0)
