class_name SpellStore
extends RefCounted
## The spellbook on disk (user://spellbook.json) and spell share codes.
##
## File: {"version": 1, "spells": [spell, ...] (page order, oldest first), "enchants": {key: enchantment}}.
## Every spell read from the file, from a share code or from another player goes through the same
## cleaning as a forged spell from another computer (spell_rules.gd normalize_spell, then MP._sanitize),
## so a hand-edited or broken file cannot make a spell stronger than the forge would.
## At most MAX_SPELLS pages: when a new one comes, the oldest page that is not pinned leaves.
##
## Share code: "SPELL1-" + base64 of the spell's JSON (deflate-packed). Import checks the size,
## the JSON and the spell itself.
##
## Tests and screenshots do not touch the player's file: storage is off when the game runs a test
## (--autotest, --mptest, --shot, --trailer, a tools/*.gd script ...). "--book <path>" turns it on
## with that file (tests use a file of their own).

const Rules := preload("res://scripts/spell_rules.gd")

const VERSION := 1
const DEFAULT_PATH := "user://spellbook.json"
const MAX_SPELLS := 60
const MAX_ENCHANTS := 40
const MAX_FILE := 4 * 1024 * 1024
const MAX_SPELL_JSON := 24000      # same cap as a spell sent over the network (MP.MAX_SPELL_JSON)
const CODE_PREFIX := "SPELL1-"
const MAX_CODE := 24000
## Keys that belong to this computer's book, not to the spell (never in a share code).
const LOCAL_KEYS := ["createdAt", "pinned", "from"]
const TEST_ARGS := ["autotest", "dbg", "mptest", "shot", "trailer", "demo", "say", "pcm", "page"]

static var path_override := ""


## The file in use, or "" when storage is off (tests, screenshots).
static func path() -> String:
	if path_override != "":
		return path_override
	var a := OS.get_cmdline_user_args()
	var i := a.find("--book")
	if i >= 0 and i + 1 < a.size():
		return a[i + 1]
	for k in TEST_ARGS:
		if a.has("--" + k):
			return ""
	var all := OS.get_cmdline_args()
	if all.has("-s") or all.has("--script"):
		return ""
	return DEFAULT_PATH


static func enabled() -> bool:
	return path() != ""


## A spell from anywhere outside the forge, cleaned like a forged one. {} when it is not a spell.
## Keeps the local fields (createdAt, pinned, from) when keep_local is true.
static func clean_spell(raw, keep_local := true) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	if JSON.stringify(raw).length() > MAX_SPELL_JSON:
		return {}
	var out := Rules.normalize_spell(raw)
	if SpellSounds.valid_id(raw.get("soundId", "")):
		out.soundId = raw.soundId
	out = MP._sanitize(out)
	if out.is_empty():
		return {}
	if keep_local:
		var t = raw.get("createdAt")
		if (t is float or t is int) and is_finite(float(t)) and float(t) > 0.0:
			out.createdAt = float(t)
		if raw.get("pinned") == true:
			out.pinned = true
		if raw.get("from") is String and String(raw.from).strip_edges() != "":
			out.from = String(raw.from).strip_edges().left(40)
	return out


## The book key of a spell: its first words, else its name (same as Game.normalize_incantation).
static func key_of(spell: Dictionary) -> String:
	var k := Game.normalize_incantation(String(spell.get("incantation", "")))
	if k == "":
		k = Game.normalize_incantation(String(spell.get("name", "")))
	return k


## Reads the book. {existed, spells (page order), enchants, dropped, error}.
static func load_book() -> Dictionary:
	var res := {existed = false, spells = [], enchants = {}, dropped = 0, error = ""}
	var p := path()
	if p == "" or not FileAccess.file_exists(p):
		return res
	res.existed = true
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		res.error = "cannot open %s" % p
		return res
	if f.get_length() > MAX_FILE:
		res.error = "the spellbook file is too big"
		return res
	var j := JSON.new()
	var d = j.data if j.parse(f.get_as_text()) == OK else null
	if not (d is Dictionary):
		res.error = "the spellbook file is broken (%s)" % (j.get_error_message() if d == null else "not a book")
		return res
	if int(d.get("version", 0)) > VERSION:
		res.error = "the spellbook file is from a newer game (version %s)" % d.get("version")
	var list = d.get("spells", [])
	if not (list is Array):
		list = []
	var t_last := 0.0
	var names := {}
	for raw in list:
		var sp := clean_spell(raw)
		if sp.is_empty() or names.has(String(sp.name)):
			res.dropped += 1
			continue
		names[String(sp.name)] = true
		# page order is the file's order: keep the times rising
		var t: float = float(sp.get("createdAt", 0.0))
		if t <= t_last:
			t = t_last + 1.0
		sp.createdAt = t
		t_last = t
		res.spells.append(sp)
	if res.spells.size() > MAX_SPELLS:
		res.dropped += res.spells.size() - MAX_SPELLS
		res.spells = res.spells.slice(res.spells.size() - MAX_SPELLS)
	var en = d.get("enchants", {})
	if en is Dictionary:
		for k in en:
			if res.enchants.size() >= MAX_ENCHANTS:
				break
			if en[k] is Dictionary and JSON.stringify(en[k]).length() <= MAX_SPELL_JSON:
				res.enchants[String(k).left(240)] = Rules.normalize_enchant(en[k])
	return res


## Writes the book (pages in order). Returns "" or an error.
static func save_book(pages: Array, enchants: Dictionary) -> String:
	var p := path()
	if p == "":
		return ""
	var list: Array = []
	for sp in pages:
		list.append(sp)
	var d := {version = VERSION, saved = Time.get_datetime_string_from_system(true), spells = list, enchants = enchants}
	var tmp := p + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return "cannot write %s (%s)" % [p, error_string(FileAccess.get_open_error())]
	f.store_string(JSON.stringify(d, " "))
	f.close()
	# replace the old file only once the new one is whole
	var dir := DirAccess.open(p.get_base_dir())
	if dir == null:
		return "cannot open the folder of %s" % p
	if dir.file_exists(p.get_file()):
		dir.remove(p.get_file())
	var err := dir.rename(tmp.get_file(), p.get_file())
	return "" if err == OK else "cannot save %s (%s)" % [p, error_string(err)]


## Which pages leave when the book holds more than max_n: the oldest unpinned ones.
## pages: page order. Returns the indexes to remove (rising).
static func overflow(pages: Array, max_n := MAX_SPELLS) -> Array:
	var out: Array = []
	var extra := pages.size() - max_n
	for i in pages.size():
		if extra <= 0:
			break
		if not pages[i].get("pinned", false):
			out.append(i)
			extra -= 1
	return out


# ---------------------------------------------------------------- share codes
## A short text that holds one spell (no local fields).
static func export_code(spell: Dictionary) -> String:
	var sp := spell.duplicate(true)
	for k in LOCAL_KEYS:
		sp.erase(k)
	sp.erase("soundUrls")
	var raw := JSON.stringify(sp).to_utf8_buffer()
	var packed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
	return CODE_PREFIX + Marshalls.raw_to_base64(packed)


## The spell in a share code, cleaned: {spell} or {error}.
static func import_code(code: String) -> Dictionary:
	var c := code.strip_edges().replace("\n", "").replace("\r", "").replace(" ", "").replace("\t", "")
	if c == "":
		return {error = "The code is empty."}
	if c.length() > MAX_CODE:
		return {error = "The code is too long."}
	if not c.begins_with(CODE_PREFIX):
		return {error = "That is not a spell code (it should start with %s)." % CODE_PREFIX}
	var b64 := c.substr(CODE_PREFIX.length())
	var ok_chars := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/="
	for ch in b64:
		if not ok_chars.contains(ch):
			return {error = "The code has a wrong letter in it."}
	if b64.length() < 8 or b64.length() % 4 != 0:
		return {error = "The code is cut short. Copy all of it."}
	var packed := Marshalls.base64_to_raw(b64)
	# a zlib stream starts with 0x78 and a header check (a multiple of 31)
	if packed.size() < 6 or packed[0] != 0x78 or (packed[0] * 256 + packed[1]) % 31 != 0:
		return {error = "The code cannot be read."}
	var raw := packed.decompress_dynamic(MAX_SPELL_JSON, FileAccess.COMPRESSION_DEFLATE)
	if raw.is_empty():
		return {error = "The code cannot be read (damaged or too big)."}
	var j := JSON.new()
	var d = j.data if j.parse(raw.get_string_from_utf8()) == OK else null
	if not (d is Dictionary):
		return {error = "The code does not hold a spell."}
	if not (d.get("name") is String) or String(d.name).strip_edges() == "":
		return {error = "The spell in the code has no name."}
	var effects = d.get("effects")
	if not (effects is Array) or effects.is_empty():
		return {error = "The spell in the code does nothing."}
	var known := false
	for e in effects:
		if e is Dictionary and String(e.get("type", "")) in Rules.EFFECT_TYPES:
			known = true
	if not known:
		return {error = "The spell in the code does nothing this game knows."}
	var sp := clean_spell(d, false)
	if sp.is_empty():
		return {error = "The spell in the code is not valid."}
	return {spell = sp}
