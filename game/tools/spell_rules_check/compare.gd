extends SceneTree
## Runs spell_rules.gd on the inputs that gen.mjs wrote (folder from SPELL_RULES_DIR).
func _init() -> void:
	var dir := OS.get_environment("SPELL_RULES_DIR")
	var R = load("res://scripts/spell_rules.gd")
	var ins = JSON.parse_string(FileAccess.get_file_as_string(dir + "/in.json"))
	var out := []
	for x in ins:
		out.append(R.normalize_enchant(x.s) if x.kind == "enchant" else R.normalize_spell(x.s))
	var f := FileAccess.open(dir + "/gd.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	quit()
