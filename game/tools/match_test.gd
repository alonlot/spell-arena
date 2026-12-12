extends SceneTree
## Spoken name matching: godot --headless --path . -s tools/match_test.gd
## Pages are the presets. Each case: what speech-to-text wrote, the page that must cast (or "" for none),
## and the page the book is open on.

func _init() -> void:
	var f := FileAccess.open("res://data/presets.json", FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	var pages: Array = []
	for k in d.presets:
		var sp: Dictionary = d.presets[k].duplicate()
		sp.incantation = String(sp.get("incantation", k))
		pages.append(sp)
	var names := pages.map(func(s): return s.name)
	var idx := func(n: String) -> int: return names.find(n)
	var cases := [
		# [heard, expected name or "", open page name or ""]
		["Telum Ignis", "Telum Ignis", ""],
		["tell them ignis", "Telum Ignis", ""],
		["Tellum ignace.", "Telum Ignis", "Telum Ignis"],
		["fire dart", "Telum Ignis", ""],
		["Corona tempest artist", "Corona Tempestatis", ""],
		["Corona Tempestatus!", "Corona Tempestatis", ""],
		["crown of the storm", "Corona Tempestatis", ""],
		["Casus Stella", "Casus Stellae", ""],
		["cases Stella", "Casus Stellae", "Casus Stellae"],
		["Saxum volans", "Saxum Volans", ""],
		["Sachs um Volans", "Saxum Volans", ""],
		["Alae Phoenicis", "Alae Phoenicis", ""],
		["Ali phoenicus", "Alae Phoenicis", ""],
		["Ollie Phoenix", "Alae Phoenicis", "Alae Phoenicis"],
		["wings of the phoenix", "Alae Phoenicis", ""],
		["Tholus sanctus", "Tholus Sanctus", ""],
		["Tolus Sanctus", "Tholus Sanctus", ""],
		["holy dome", "Tholus Sanctus", ""],
		["Imago Fallax", "Imago Fallax", ""],
		["Imago fall ax", "Imago Fallax", ""],
		["cast Lancea Solis now", "Lancea Solis", ""],
		["Lanchea Soles", "Lancea Solis", ""],
		["Orbis vacui", "Orbis Vacui", ""],
		["Orbis vaccui", "Orbis Vacui", ""],
		["Ossa surgite", "Ossa Surgite", ""],
		["Osa sir get A", "Ossa Surgite", "Ossa Surgite"],
		["meteor", "Casus Stellae", ""],
		# must not cast
		["", "", ""],
		["uh", "", ""],
		["hello there how are you", "", ""],
		["I need to go to the store", "", ""],
		["Thank you.", "", ""],
		["what is this", "", "Telum Ignis"],
		["you", "", "Telum Ignis"],
		["okay let's go", "", ""],
		["watch out behind you", "", ""],
		["Bulla", "", ""],
		["hello there how are you", "", "Scutum Lucis"],
		["watch out behind you", "", "Saltus Arcanus"],
		["I need to go to the store", "", "Murus Lapideus"],
		["okay let's go", "", "Saxum Volans"],
		["where are you", "", "Scutum Lucis"],
		["zap them", "Ictus Fulminis", ""],
		["what", "", "Ictus Fulminis"],
		["nice shot", "", "Ictus Fulminis"],
		["Lux", "", "Scutum Lucis"],
		["blink", "Saltus Arcanus", ""],
		["I think", "", "Saltus Arcanus"],
	]
	var fails := 0
	for c in cases:
		var open: int = idx.call(c[2]) if c[2] != "" else -1
		var r := SpellMatch.best(c[0], pages, open)
		var got: String = pages[r.index].name if r.index >= 0 else ""
		var ok: bool = got == c[1]
		if not ok:
			fails += 1
		print("%s  %-28s -> %-20s (want %-20s) score %.2f%s" % ["ok  " if ok else "FAIL", '"%s"' % c[0], got if got != "" else "-",
			c[1] if c[1] != "" else "-", r.score, ("  near " + pages[r.near].name) if r.has("near") and r.near >= 0 else ""])
	print("MATCH TEST DONE fails=%d of %d" % [fails, cases.size()])
	quit(1 if fails else 0)
