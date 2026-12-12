extends SceneTree
## Voice detection on made-up sound: godot --headless --path . -s tools/vad_test.gd

func _tone(sec: float, amp: float, rate := 48000.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in int(sec * rate):
		var t := i / rate
		# a voice-like sound: 180 Hz with syllables at 5 Hz, plus breath noise
		var env := 0.55 + 0.45 * sin(TAU * 5.0 * t)
		var v := amp * env * sin(TAU * 180.0 * t) + randf_range(-0.004, 0.004)
		out.append(Vector2(v, v))
	return out

func _noise(sec: float, amp: float, rate := 48000.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in int(sec * rate):
		var v := randf_range(-amp, amp)
		out.append(Vector2(v, v))
	return out

func _run(name: String, parts: Array, want: Array) -> bool:
	var vad := Vad.new()
	var got: Array = []
	for p in parts:
		var buf: PackedVector2Array = p
		var i := 0
		while i < buf.size():   # feed like the game does: one frame's worth at a time
			for ph in vad.feed(buf.slice(i, i + 800), 48000.0):
				got.append(snappedf(ph.size() / 2.0 / 16000.0, 0.01))
			i += 800
	var ok := got.size() == want.size()
	for k in mini(got.size(), want.size()):
		ok = ok and absf(got[k] - want[k]) < 0.25
	print("%s %-28s phrases %s (want about %s) floor %.4f" % ["ok  " if ok else "FAIL", name, got, want, vad.floor_rms])
	return ok

func _init() -> void:
	seed(7)
	var fails := 0
	# phrase = 0.36 s lead-in + speech + 0.56 s tail
	if not _run("two names in a quiet room", [_noise(1.0, 0.003), _tone(0.8, 0.12), _noise(1.2, 0.003), _tone(1.2, 0.08), _noise(1.0, 0.003)], [1.72, 2.12]): fails += 1
	if not _run("a click is not a word", [_noise(1.0, 0.003), _tone(0.05, 0.3), _noise(1.0, 0.003)], []): fails += 1
	if not _run("silence", [_noise(3.0, 0.002)], []): fails += 1
	if not _run("a loud fan, then a name", [_noise(6.0, 0.06), _tone(0.9, 0.25), _noise(1.5, 0.06)], [1.82]): fails += 1
	if not _run("a short pause inside a name", [_noise(1.0, 0.003), _tone(0.5, 0.1), _noise(0.25, 0.003), _tone(0.5, 0.1), _noise(1.0, 0.003)], [2.17]): fails += 1
	print("VAD TEST DONE fails=%d" % fails)
	quit(1 if fails else 0)
