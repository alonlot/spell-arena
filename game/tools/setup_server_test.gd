extends SceneTree
## Setup screen and the spell server, in the real game, headless: the server that "Check hosting"
## starts must stay when "Start the spell server with the game" is checked (it was stopped 3 s later,
## so "Test my voice" then found no server), and must stop again when the box is not checked.
## It never presses Done, so the player's settings file is not written.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/setup_server_test.gd -- --start practice --quality 1

const LocalServerS := preload("res://scripts/local_server.gd")

var main: Node
var f := 0
var fails := 0
var started := false


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _process(_dt: float) -> bool:
	f += 1
	var g := Game.I
	if g == null or g.state != "playing" or f < 60 or started:
		return false
	started = true
	_run()
	return false


func _wait(s: float) -> void:
	await create_timer(s).timeout


## What "Check hosting" does with the server, without the Claude self-test (it needs a login).
func _check_hosting(ls: Node) -> void:
	ls.hold = true
	await ls.start()
	ls.hold = false


func _run() -> void:
	var g := Game.I
	var ls = LocalServerS.ensure(g)
	if ls.running():
		print("FAIL a spell server already answers at %s: stop it first" % g.net.base)
		quit(1)
		return
	var scr = load("res://scripts/setup_screen.gd").new()
	scr.name = "SetupScreen"
	g.ui.add_child(scr)
	await _wait(0.5)

	# 1. the box is not checked: the server of the check stops again a few seconds later
	scr.auto_box.button_pressed = false
	await _check_hosting(ls)
	_check(ls.state == "running", "check hosting starts the server (state %s: %s)" % [ls.state, ls.message])
	await _wait(5.0)
	_check(ls.state == "off" and ls.pid == 0, "box not checked: the server stops after the check (state %s)" % ls.state)

	# 2. the box checked (the check checks it when Claude Code works): the server stays
	await _check_hosting(ls)
	scr.auto_box.button_pressed = true
	_check(ls.for_solo, "checking the box keeps the server for solo play")
	await _wait(5.0)
	_check(ls.state == "running" and ls.pid > 0 and OS.is_process_running(ls.pid),
		"box checked: the server still runs 5 s after the check (state %s)" % ls.state)
	# the server may be busy for a few seconds while it loads the speech model: ask a few times
	var r := {}
	for i in 10:
		r = await g.net.get_json("/api/health", 3.0)
		if r.get("ok", false):
			break
	_check(bool(r.get("ok", false)), "the server answers /api/health (%s)" % str(r).left(160))

	# 3. unchecking it lets the server go again
	scr.auto_box.button_pressed = false
	_check(not ls.for_solo, "unchecking the box ends solo play")
	await _wait(5.0)
	_check(ls.state == "off", "box unchecked: the server stops (state %s)" % ls.state)

	# 4. checking it with no server starts one
	scr.auto_box.button_pressed = true
	await _wait(0.2)
	_check(ls.state in ["starting", "running"], "checking the box starts the server (state %s)" % ls.state)
	var t := 0.0
	while not ls.running() and t < 25.0:
		await _wait(0.5)
		t += 0.5
	_check(ls.running(), "the server started by the box runs")
	ls.for_solo = false
	ls.stop()

	print("SETUP_SERVER_TEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
