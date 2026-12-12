extends SceneTree
## Headless check of scripts/music.gd and the files in assets/music/.
##   cd game && godot --headless --path . --script tools/music_test.gd
## Prints "MUSIC TEST OK" or "MUSIC TEST FAILED (n)".

var fails := 0


class FakeGame:
	extends Node
	var state := "menu"
	var mode := "menu"
	var wave := 0
	var actors: Array = []
	var player: Node3D = null
	var mp = null


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("FAIL: ", what)


## Waits `seconds` of real time (the music fades run on frame delta).
func step(_m: Music, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < end:
		await process_frame


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Engine.max_fps = 60
	# every track loads and has a sane length
	var total := 0.0
	for s in Music.TRACKS:
		for n in Music.TRACKS[s]:
			var st: AudioStream = load(Music.DIR + n + ".ogg")
			check(st != null, "load " + n)
			if st:
				total += st.get_length()
				print("  %-32s %6.1fs loop=%s" % [n, st.get_length(), st.get("loop")])
				check(st.get_length() > 20.0, "length " + n)
	for k in Music.STINGS:
		var st: AudioStream = load(Music.DIR + Music.STINGS[k] + ".ogg")
		check(st != null and st.get_length() > 2.0 and st.get_length() < 15.0, "sting " + k)
		if st:
			print("  %-32s %6.1fs" % [Music.STINGS[k], st.get_length()])
	print("music total %.1f min" % (total / 60.0))

	var m := Music.new()
	root.add_child(m)
	await process_frame
	check(AudioServer.get_bus_index("Music") >= 0, "Music bus")
	check(AudioServer.get_bus_index("MusicBed") >= 0, "MusicBed bus")
	check(AudioServer.get_bus_send(AudioServer.get_bus_index("Music")) == "Master", "Music -> Master")
	for s in ["menu", "explore", "battle", "boss"]:
		var seen := {}
		for i in 6:
			m.play_state(s)
			await step(m, 0.3)
			check(m.now_playing() in Music.TRACKS[s], "%s plays a %s track (%s)" % [s, s, m.now_playing()])
			seen[m.now_playing()] = true
			m.play_state("silent")
			await step(m, 0.1)
		print("  %s picked: %s" % [s, ", ".join(seen.keys())])
	# no immediate repeats when a state has more than one track
	m.play_state("battle")
	var prev := m.now_playing()
	for i in 5:
		m._next_track()
		check(m.now_playing() != prev, "no repeat in battle")
		prev = m.now_playing()
		await step(m, 0.2)
	# a track ending crossfades into the next
	m._play_t = m._play_len - Music.XFADE + 0.01
	await step(m, 0.1)
	check(m.now_playing() != prev, "end of track moves on")
	m.set_intensity(0.0)
	await step(m, 2.0)
	check(m._lpf.cutoff_hz < 2000.0, "intensity 0 closes the low-pass (%.0f Hz)" % m._lpf.cutoff_hz)
	m.set_intensity(1.0)
	await step(m, 2.0)
	check(m._lpf.cutoff_hz > 19000.0, "intensity 1 opens the low-pass")
	m.duck(0.8, 0.5)
	await step(m, 0.3)
	check(m._duck > 0.7, "duck dips")
	await step(m, 2.5)
	check(m._duck < 0.05, "duck recovers")
	for k in ["wave_start", "wave_clear", "defeat"]:
		m.sting(k)
		await step(m, 0.2)
		check(m._sting.playing or DisplayServer.get_name() == "headless", "sting " + k)
		check(m._duck > 0.3, "sting ducks music " + k)
	m.sting("nope")
	m.set_volume(0.5)
	check(absf(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Music")) - linear_to_db(0.5)) < 0.01, "volume")
	m.set_volume(0.0)
	check(AudioServer.is_bus_mute(AudioServer.get_bus_index("Music")), "volume 0 mutes")
	m.set_volume(0.8)
	m.play_state("silent")
	await step(m, 3.0)
	check(m._layers.is_empty(), "silent frees players (%d left)" % m._layers.size())

	# follow() mode with a stand-in game
	var g := FakeGame.new()
	root.add_child(g)
	m.follow(g)
	await step(m, 0.2)
	check(m.state == "menu", "follow: menu")
	g.state = "playing"
	g.mode = "battle"
	await step(m, 0.2)
	check(m.state == "explore", "follow: before the first wave")
	var e := Enemy.new()
	g.wave = 1
	g.actors = [e]
	await step(m, 0.2)
	check(m.state == "battle", "follow: wave -> battle (%s)" % m.state)
	e.boss = true
	await step(m, 0.2)
	check(m.state == "boss", "follow: archmage -> boss")
	g.actors = []
	await step(m, 0.5)
	check(m.state == "boss", "follow: holds during the clear sting")
	await step(m, 3.0)
	check(m.state == "explore", "follow: cleared -> explore")
	g.state = "dead"
	await step(m, 0.2)
	check(m.state == "silent", "follow: death -> silent")
	g.state = "menu"
	g.mode = "menu"
	await step(m, 0.2)
	check(m.state == "menu", "follow: back to menu")
	g.state = "playing"
	g.mode = "practice"
	await step(m, 0.2)
	check(m.state == "explore", "follow: practice -> explore")
	e.free()

	m.queue_free()
	g.queue_free()
	await step(null, 0.5)   # let the audio server release stopped playbacks
	print("MUSIC TEST OK" if fails == 0 else "MUSIC TEST FAILED (%d)" % fails)
	quit(1 if fails else 0)
