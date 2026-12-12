extends SceneTree
## Unit tests of the custom-look systems:
## - the shared surface-formula cases (scripts/vfx-surface-cases.json) through SpellShader, compiling every
##   valid one in each variant, and hostile formulas;
## - VfxLayers / SpellShapes with garbage input (must clamp, never crash);
## - SpellSounds pack/unpack with garbage blobs, and a real round trip with --mp3 <file>.
## Run: godot --headless --path . --script tools/look_unit_test.gd [-- --mp3 some.mp3]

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
	bad += await _layers_and_shapes()
	bad += await _sounds()
	print("SURFACE TEST: %d valid, %d invalid cases, %d materials, %d failures" % [data.valid.size(), data.invalid.size(), compiled, bad])
	print("renderer check active: ", SpellShader._can_check)
	quit(1 if bad else 0)


func _layers_and_shapes() -> int:
	var bad := 0
	var world := Node3D.new()
	root.add_child(world)
	VfxLayers.parent_node = world
	var garbage := [
		{"kind": "spark", "count": 1e9, "rate": -5, "size": "big", "colors": [1, 2, {}], "light": {"energy": 1e9, "range": "far"}, "motion": 5},
		{"kind": "flame", "phase": "impact", "life": -1, "speed": 1e12, "radius": [1], "gravity": "down", "spin": null, "fade": {}},
		{"kind": "rune; DROP", "phase": "impact"}, "not a layer", 42, null,
	]
	for i in 100:
		garbage.append({"kind": "mote", "phase": "impact", "count": 200, "rate": 300, "life": 4})
	var s := VfxLayers.attach("impact", garbage, Vector3.ZERO, ["#zzzzzz", 5], 7)
	if s == null:
		bad += 1
		print("FAIL layers: nothing spawned")
	else:
		var n := 0
		for c in s.get_children():
			if c is GPUParticles3D:
				n += 1
				if c.amount > VfxLayers.MAX_PER_LAYER:
					bad += 1
					print("FAIL layers: amount not clamped")
		if n > VfxLayers.MAX_LAYERS:
			bad += 1
			print("FAIL layers: more than 8 layers")
	if VfxLayers.attach("impact", "x", Vector3.ZERO, [], 0) != null or VfxLayers.attach("impact", [], null, [], 0) != null:
		bad += 1
		print("FAIL layers: garbage list spawned something")
	var form := [
		{"prim": "skull", "pos": "x", "rot": [1e9, "a"], "scale": [-1, 1e9, null], "color": 7, "material": "lava", "spin": "fast"},
		{"prim": "wing", "spin": [1e9, -1e9, 0], "pulse": 99},
		{"prim": "../../etc/passwd"}, {}, [], "eye",
	]
	for p in SpellShapes.PRIMS:
		form.append({"prim": p})
	var body := SpellShapes.build(form, [], null, 3)
	if body == null or body.get_child_count() > SpellShapes.MAX_PARTS:
		bad += 1
		print("FAIL shapes: garbage form not handled")
	else:
		world.add_child(body)
	if SpellShapes.build("nope", [], null) != null or SpellShapes.build([{"prim": "laser"}], [], null) != null:
		bad += 1
		print("FAIL shapes: invalid form built")
	for p in SpellShapes.PRIMS:
		if SpellShapes.build([{"prim": p}], [Color.RED], null) == null:
			bad += 1
			print("FAIL shapes: ", p)
	await process_frame
	await process_frame
	VfxLayers.clear_all()
	print("layers+shapes: ok" if bad == 0 else "layers+shapes: %d failures" % bad)
	return bad


func _sounds() -> int:
	var bad := 0
	var ss := SpellSounds.ensure(root)
	for blob in [PackedByteArray(), "SPS1".to_ascii_buffer(), "XXXX0000000000".to_ascii_buffer()]:
		if not ss.unpack_bytes("0123456789ab", blob).is_empty():
			bad += 1
	var evil := "SPS1".to_ascii_buffer()
	var head := PackedByteArray([0, 0, 0, 0, 0])
	head.encode_u32(1, 0xFFFFFFF0)
	evil.append_array(head)
	evil.append_array(PackedByteArray([1, 2, 3]))
	if not ss.unpack_bytes("0123456789ab", evil).is_empty():
		bad += 1
	if not ss.unpack_bytes("../../evil", "SPS1".to_ascii_buffer()).is_empty() or SpellSounds.valid_id("../x/abcdefg"):
		bad += 1
	var rnd := PackedByteArray()
	rnd.resize(5000)
	for i in rnd.size():
		rnd[i] = randi() % 256
	var junk := "SPS1".to_ascii_buffer()
	var h2 := PackedByteArray([0, 0, 0, 0, 0])
	h2.encode_u32(1, rnd.size())
	junk.append_array(h2)
	junk.append_array(rnd)
	if not ss.unpack_bytes("0123456789ab", junk).is_empty():
		bad += 1
		print("FAIL sounds: random bytes accepted as mp3")
	var a := OS.get_cmdline_user_args()
	var i := a.find("--mp3")
	if i >= 0 and i + 1 < a.size():
		var bytes := FileAccess.get_file_as_bytes(a[i + 1])
		if not ss._store("aaaaaaaaaaaa", "impact", bytes, false):
			bad += 1
			print("FAIL sounds: real mp3 rejected")
		var packed := ss.pack_bytes("aaaaaaaaaaaa")
		var got := ss.unpack_bytes("bbbbbbbbbbbb", packed)
		if got != ["impact"] or not ss._streams.has("bbbbbbbbbbbb_impact"):
			bad += 1
			print("FAIL sounds: round trip ", got)
		else:
			print("sounds: round trip ok, %d bytes, %.2f s" % [packed.size(), ss._streams["bbbbbbbbbbbb_impact"].get_length()])
	var j := a.find("--server")
	if j >= 0 and j + 2 < a.size():
		ss.base = a[j + 1]
		var sid: String = a[j + 2]
		for k in SpellSounds.KINDS:
			DirAccess.remove_absolute(SpellSounds.CACHE.path_join("%s_%s.mp3" % [sid, k]))
		await ss.fetch(sid)
		var have: Array = []
		for k in SpellSounds.KINDS:
			if ss._streams.has(sid + "_" + k):
				have.append(k)
		print("sounds: fetched from server: ", have)
		if have.size() != 3 or not FileAccess.file_exists(SpellSounds.CACHE.path_join(sid + "_cast.mp3")):
			bad += 1
			print("FAIL sounds: fetch")
		if not ss.play(sid, "cast", Vector3.ZERO) or ss.flight_loop(sid, Node3D.new()) == null:
			bad += 1
			print("FAIL sounds: play")
	print("sounds: ok" if bad == 0 else "sounds: %d failures" % bad)
	return bad
