extends SceneTree
## Real speech through the hands-free path, in two steps (speech-to-text runs in Node between them):
##   1. godot --headless --path . -s tools/speech_test.gd -- --dir D --step vad
##      reads D/manifest.json ([{file, text, want}], 16 kHz s16 mono files), pads each with room noise,
##      runs it through Vad and writes the phrases it finds as D/cut_*.pcm (and D/vad.json).
##   2. node game/tools/speech_heard.mjs D [--hints]   (from the repository folder) writes D/heard.json
##   3. godot ... -- --dir D --step match   matches the heard words against the presets.

func _args() -> Dictionary:
	var d := {}
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			d[a[i].substr(2)] = a[i + 1]
	return d


func _init() -> void:
	var a := _args()
	var dir: String = a.get("dir", ".")
	var man: Array = JSON.parse_string(FileAccess.get_file_as_string(dir + "/manifest.json"))
	if a.get("step", "vad") == "vad":
		_vad(dir, man, float(a.get("noise", "0.004")))
	else:
		_match(dir, man)
	quit()


func _vad(dir: String, man: Array, noise: float) -> void:
	seed(3)
	var out := {}
	var found := 0
	for m in man:
		var pcm := FileAccess.get_file_as_bytes(dir + "/" + m.file)
		var frames := PackedVector2Array()
		var pad := int(16000 * 1.2)
		for i in pad:
			var v := randf_range(-noise, noise)
			frames.append(Vector2(v, v))
		for i in pcm.size() / 2:
			var v := pcm.decode_s16(i * 2) / 32768.0 * 0.6 + randf_range(-noise, noise)
			frames.append(Vector2(v, v))
		for i in pad:
			var v := randf_range(-noise, noise)
			frames.append(Vector2(v, v))
		var vad := Vad.new()
		var cuts: Array = []
		var i := 0
		while i < frames.size():
			for ph in vad.feed(frames.slice(i, i + 267), 16000.0):
				var fn := "cut_%s_%d.pcm" % [String(m.file).get_basename(), cuts.size()]
				var f := FileAccess.open(dir + "/" + fn, FileAccess.WRITE)
				f.store_buffer(ph)
				f.close()
				cuts.append(fn)
			i += 267
		out[m.file] = cuts
		found += 1 if cuts.size() == 1 else 0
		if cuts.size() != 1:
			print("VAD %s \"%s\": %d phrases" % [m.file, m.text, cuts.size()])
	var f := FileAccess.open(dir + "/vad.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	print("SPEECH VAD one phrase each: %d of %d" % [found, man.size()])


func _match(dir: String, man: Array) -> void:
	var vad: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir + "/vad.json"))
	var heard: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir + "/heard.json"))
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/presets.json"))
	var pages: Array = []
	for k in d.presets:
		var sp: Dictionary = d.presets[k].duplicate()
		sp.incantation = String(sp.get("incantation", k))
		pages.append(sp)
	var names := pages.map(func(s): return s.name)
	var right_open := 0
	var right_any := 0
	var false_casts := 0
	var named := 0
	var talk := 0
	for m in man:
		var text := ""
		for c in vad.get(m.file, []):
			text += " " + String(heard.get(c, ""))
		text = text.strip_edges()
		var want: String = m.want
		var open := names.find(want) if want != "" else names.find("Scutum Lucis")
		var r_open := SpellMatch.best(text, pages, open)
		var r_any := SpellMatch.best(text, pages, -1)
		var g_open: String = pages[r_open.index].name if r_open.index >= 0 else ""
		var g_any: String = pages[r_any.index].name if r_any.index >= 0 else ""
		if want != "":
			named += 1
			right_open += 1 if g_open == want else 0
			right_any += 1 if g_any == want else 0
		else:
			talk += 1
			false_casts += (1 if g_open != "" else 0) + (1 if g_any != "" else 0)
		var mark := "ok  " if (g_open == want and (want == "" or g_any == want or g_any == "")) else ("open" if g_open == want else "MISS")
		print("%s %-8s %-30s heard %-34s open-> %-18s other-> %-18s %.2f" % [mark, m.voice, '"%s"' % m.text, '"%s"' % text,
			g_open if g_open != "" else "-", g_any if g_any != "" else "-", r_open.score])
	print("SPEECH MATCH names: right on their own page %d/%d, from any page %d/%d; talk: %d false casts in %d tries" % [
		right_open, named, right_any, named, false_casts, talk * 2])
