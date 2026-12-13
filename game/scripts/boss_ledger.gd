class_name BossLedger
extends Node
## What the wizards cast, for the Archivist boss: he "has read their books". Counts each spell per wizard
## (peer id; 1 in a single player game) during this dungeon run and during the whole session, with the
## time of its last cast. The local player's casts come from Game.ux_event "cast"; the host notes the
## joined players' casts too (mp.gd _trade_cast calls note()). Only the host's ledger is used.
##
## top(n, skip) -> the n spells to answer, most cast first: [{name, meaning, element, effects (a short
## summary), by (peer id), spell}]; falls back to the whole session, then to the local spellbook.

static var _inst: BossLedger

var run := {}          # spell name -> {spell, n, last, by}
var session := {}
var fight := {}        # since the boss fight started (later phases answer what was cast against him)


static func ledger() -> BossLedger:
	if _inst and is_instance_valid(_inst):
		return _inst
	if Game.I == null or not Game.I.is_inside_tree():
		return null
	_inst = BossLedger.new()
	_inst.name = "BossLedger"
	Game.I.add_child.call_deferred(_inst)
	Game.I.ux_event.connect(_inst._on_ux)
	return _inst


## A dungeon run starts: forget the last run (the session keeps counting).
static func begin_run() -> void:
	var l := ledger()
	if l:
		l.run.clear()
		l.fight.clear()


static func begin_fight() -> void:
	var l := ledger()
	if l:
		l.fight.clear()


static func note(pid: int, spell: Dictionary) -> void:
	var l := ledger()
	if l == null or not (spell is Dictionary) or String(spell.get("name", "")) == "":
		return
	for book in [l.run, l.session, l.fight]:
		var nm := String(spell.name)
		var r: Dictionary = book.get(nm, {n = 0, by = pid})
		r.n = int(r.n) + 1
		r.last = Time.get_ticks_msec()
		r.spell = spell
		r.by = pid
		book[nm] = r


func _on_ux(kind: String, data: Dictionary) -> void:
	if kind == "cast" and data.get("spell") is Dictionary:
		note(Game.I.mp.my_id() if Game.I and Game.I.mp else 1, data.spell)


## Up to n spells to answer, most cast first (ties: the latest). Spells in skip go last.
static func top(n := 3, skip: Array = []) -> Array:
	var l := ledger()
	var src: Dictionary = {}
	if l:
		for book in [l.fight, l.run, l.session]:
			if book.size() > 0:
				src = book
				break
	var rows: Array = []
	for nm in src:
		rows.append(src[nm])
	if rows.is_empty() and Game.I:
		# nobody cast anything yet: he reads the local spellbook
		var t := 0
		for k in Game.I.book:
			var sp = Game.I.book[k]
			if sp is Dictionary:
				rows.append({spell = sp, n = 0, last = t, by = 1})
				t += 1
		for sp in Game.I.slots:
			if sp is Dictionary and not rows.any(func(r) -> bool: return String(r.spell.get("name", "")) == String(sp.get("name", ""))):
				rows.append({spell = sp, n = 0, last = -1, by = 1})
	rows.sort_custom(func(a, b) -> bool:
		var sa := 1 if skip.has(String(a.spell.get("name", ""))) else 0
		var sb := 1 if skip.has(String(b.spell.get("name", ""))) else 0
		if sa != sb:
			return sa < sb
		if int(a.n) != int(b.n):
			return int(a.n) > int(b.n)
		return int(a.get("last", 0)) > int(b.get("last", 0)))
	var out: Array = []
	for r in rows.slice(0, n):
		out.append(ask_of(r.spell, int(r.get("by", 1))))
	if out.is_empty():
		out.append({name = "Magic Missile", meaning = "a plain bolt", element = "arcane", effects = "projectile", by = 1, spell = {}})
	return out


## The request entry for one spell: {name, meaning, element, effects (summary), by, spell}.
static func ask_of(sp: Dictionary, by := 1) -> Dictionary:
	return {name = String(sp.get("name", "?")).left(40), meaning = String(sp.get("meaning", "")).left(40),
		element = String(sp.get("element", "arcane")), effects = summary(sp), by = by, spell = sp}


## "projectile x3 (fire, 14 dmg, burn), explosion r3.5" - what the forge needs to know about a spell.
static func summary(sp: Dictionary) -> String:
	var parts: Array = []
	for e in sp.get("effects", []):
		if not (e is Dictionary) or parts.size() >= 3:
			continue
		var s := String(e.get("type", "?"))
		if int(e.get("count", 1)) > 1:
			s += " x%d" % int(e.count)
		var bits: Array = []
		if e.has("damage"):
			bits.append("%d dmg" % int(e.damage))
		if e.has("dps"):
			bits.append("%d dps" % int(e.dps))
		if e.has("radius"):
			bits.append("r%.1f" % float(e.radius))
		if e.get("status") is Dictionary:
			bits.append(String(e.status.get("type", "")))
		if e.has("amount"):
			bits.append("%d" % int(e.amount))
		if String(e.get("at", "")) == "self":
			bits.append("on self")
		if not bits.is_empty():
			s += " (" + ", ".join(PackedStringArray(bits)) + ")"
		parts.append(s)
	return ", ".join(PackedStringArray(parts)).left(160)
