extends SceneTree
## Subtitles over the network: the words one wizard speaks for a spell (push to talk, through
## Game.on_spoken) reach the other computer and show there as "Name: words". Both ways.
## Two processes, host first:
##   godot --headless --path . -s res://tools/words_mptest.gd -- --host coop --port 7899 --name Hosta --wrole host
##   godot --headless --path . -s res://tools/words_mptest.gd -- --join 127.0.0.1 --port 7899 --name Guesto --wrole client
## Each prints "WORDS <role> PASS" or "WORDS <role> FAIL: ...".

var main: Node
var role := ""
var t := 0.0
var gt := -1.0
var sent := false
var done := false


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--wrole") + 1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _finish(ok: bool, why := "") -> void:
	if done:
		return
	done = true
	print("WORDS %s %s" % [role, "PASS" if ok else "FAIL: " + why])
	quit(0 if ok else 1)


func _heard(who: String, words: String) -> bool:
	if Subtitles.I == null:
		return false
	for h in Subtitles.I.history:
		if h[0] == who and h[1] == words:
			return true
	return false


func _process(dt: float) -> bool:
	t += dt
	var g: Game = Game.I
	if g == null or done:
		return false
	var mp: MP = g.mp
	if t > 80.0:
		_finish(false, "timeout (phase %s, subtitles %s)" % [mp.phase, str(Subtitles.I.history if Subtitles.I else [])])
		return false
	if mp.phase == "lobby":
		if role == "client" and t > 1.0 and not mp.info.get(mp.my_id(), {}).get("ready", false):
			mp.set_ready(true)
		if role == "host" and mp.info.size() >= 2 and mp.all_ready():
			mp.start_match(false)
		return false
	if mp.phase != "game":
		return false
	if gt < 0.0:
		gt = 0.0
	gt += dt
	if gt > 3.0 and not sent:
		sent = true
		# the spoken words go through the game's own path (the forge is faked: it fails at once)
		g.forge_hook = func(_w): return {"error": "test forge"}
		g.on_spoken("lux %s verba" % role, "voice")
		g.on_spoken("typed words stay private", "typed")
	var other := "client" if role == "host" else "host"
	var other_name := "Guesto" if role == "host" else "Hosta"
	if gt > 6.0:
		if _heard(other_name, "lux %s verba" % other):
			if _heard(other_name, "typed words stay private"):
				_finish(false, "typed words were shown as speech")
			elif gt > 8.0:
				_finish(true)
		elif gt > 20.0:
			_finish(false, "did not hear %s (heard %s)" % [other_name, str(Subtitles.I.history)])
	return false
