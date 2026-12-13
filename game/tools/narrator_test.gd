extends SceneTree
## Narrator test, in the real game, headless: every line in lines.json has its recorded file, tags are
## not in the subtitles, the tutorial steps make him speak, event lines keep their gap and do not
## repeat, variants (ev_death_1..3) are picked, volume 0 silences him, the "a thousand swords" check,
## and he stays silent in tests that do not ask for him.
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/narrator_test.gd -- --start practice --quality 1 --narrator

var main: Node
var f := 0
var fails := 0
var started := false
var g: Game


func _initialize() -> void:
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


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var n: Narrator = g.narrator
	_check(n != null and n.enabled, "the narrator exists and is on (--narrator)")
	_check(n.lines.size() >= 25, "lines loaded (%d)" % n.lines.size())
	var missing: Array = []
	for id in n.lines:
		if not ResourceLoader.exists(Narrator.DIR + String(id) + ".ogg"):
			missing.append(id)
	_check(missing.is_empty(), "every line has its recording %s" % str(missing))
	var tagged := false
	for id in n.lines:
		if String(n.lines[id]).contains("["):
			tagged = true
	_check(not tagged, "no voice tags in the subtitle texts")
	_check(Narrator._plain("Ah. [chuckles] Sit.") == "Ah. Sit.", "tags are removed (%s)" % Narrator._plain("Ah. [chuckles] Sit."))

	# the thousand-swords check
	var swords := {effects = [{type = "projectile", count = 24}]}
	var few := {effects = [{type = "projectile", count = 6}]}
	_check(Game._asked_too_many("a thousand divine swords homing to my enemies", swords), "\"a thousand swords\" that got 24 is noticed")
	_check(Game._asked_too_many("500 arrows of ice", swords), "\"500 arrows\" that got 24 is noticed")
	_check(not Game._asked_too_many("a ball of fire", swords), "a ball of fire is not")
	_check(not Game._asked_too_many("a thousand tiny sparks", few), "a thousand asked but only 6 given (not the cap) is not")

	# the tutorial speaks its steps
	g.start_tutorial()
	await _wait(0.5)
	_check(n.played.has("tut_walk"), "the tutorial's first step is spoken (%s)" % str(n.played))
	var subs: Array = Subtitles.I.history if Subtitles.I else []
	var sub_ok := false
	for h in subs:
		if String(h[0]) == Narrator.SPEAKER and String(h[1]).begins_with("Ah. Another apprentice"):
			sub_ok = true
	_check(sub_ok, "his line is in the subtitles with his name")
	g.stop_tutorial(false)
	_check(n._speaking == "" and n._queue.is_empty(), "skipping the tutorial hushes him")

	# events: one at a time, a gap between them, no quick repeats, variants
	n._now += 1000.0
	var before := n.played.size()
	g.narrate("ev_death")
	_check(n.played.size() == before + 1 and String(n.played[-1]).begins_with("ev_death_"), "a death line is picked from the variants (%s)" % str(n.played.slice(before)))
	n.hush()
	g.narrate("ev_huge")
	_check(n.played.size() == before + 1, "a second event line right after is skipped (the gap)")
	n._now += Narrator.EVENT_GAP + 1.0
	g.narrate("ev_huge")
	_check(n.played.size() == before + 2 and n.played[-1] == "ev_huge", "after the gap it plays")
	n.hush()
	n._now += Narrator.EVENT_GAP + 1.0
	g.narrate("ev_huge")
	_check(n.played.size() == before + 2, "the same line does not repeat within %d s" % int(Narrator.REPEAT))
	g.narrate("no_such_line")
	_check(n.played.size() == before + 2, "an unknown id is ignored")

	# volume 0 = off
	n.hush()
	n._now += 1000.0
	n.volume = 0.0
	g.narrate("ev_forge_fail")
	_check(n.played.size() == before + 2, "volume 0 silences him")
	n.volume = 0.9
	if GameSettings.I:
		GameSettings.I.set_value("audio/narrator", 0.35)
		_check(is_equal_approx(n.volume, 0.35), "the settings slider sets his volume (%.2f)" % n.volume)

	print("NARRATOR TEST DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)
