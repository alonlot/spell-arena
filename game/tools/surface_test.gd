extends SceneTree
## Runs the shared surface-formula cases (scripts/vfx-surface-cases.json) through SpellShader and
## compiles every valid one in each variant. Run: godot --headless --path . --script tools/surface_test.gd
## (under xvfb-run without --headless it also checks real shader compilation).

func _initialize() -> void:
	await process_frame
	var path := ProjectSettings.globalize_path("res://").path_join("../scripts/vfx-surface-cases.json")
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var bad := 0
	for c in data.valid:
		var e := SpellShader.validate(c[1], c[0])
		if e != "":
			bad += 1
			print("FAIL valid rejected: ", c, " -> ", e)
	for c in data.invalid:
		if SpellShader.validate(c[1], c[0]) == "":
			bad += 1
			print("FAIL invalid accepted: ", c)
	var compiled := 0
	for c in data.valid:
		var surf := {}
		surf[c[0]] = c[1]
		for v in ["sphere", "billboard", "beam", "disc", "wall", "sphere_lit"]:
			var m := SpellShader.material_for(surf, [Color.RED, Color.BLUE], v)
			if m == null:
				bad += 1
				print("FAIL no material: ", c, " ", v)
			else:
				compiled += 1
	# hostile: must not crash, must return null
	for s in ["c1; }", "x".repeat(400), "(".repeat(300), "sin(".repeat(100)]:
		if SpellShader.material_for({color = s}, [], "sphere") != null:
			bad += 1
			print("FAIL hostile accepted")
	# the compile check must catch a broken shader
	var broken := Shader.new()
	broken.code = "shader_type spatial;\nuniform float u = 1.0;\nvoid fragment() { ALBEDO = vec3(u) + undefined_thing; }\n"
	if SpellShader._can_check and SpellShader._compiled_ok(broken):
		bad += 1
		print("FAIL compile check did not catch a broken shader")
	print("SURFACE TEST: %d valid, %d invalid cases, %d materials, %d failures" % [data.valid.size(), data.invalid.size(), compiled, bad])
	print("renderer check active: ", SpellShader._can_check)
	quit(1 if bad else 0)
