class_name Tutorial
extends Node
## A short guided practice in the castle yard (about 3 to 5 minutes): open the book, forge a first
## spell, turn the pages, cast by name and by key, hit three training dummies, make a second spell
## of another kind, cast it. One short instruction at a time; each step waits until the real action
## happened (Game.ux_event and a few checks per frame). Without a microphone it teaches typed spells.
## Skip at any time: Esc, then "Skip tutorial" in the pause menu.
## When the spell forge cannot be reached, the book gives a ready spell so the lesson goes on.

const STEPS := ["walk", "book_open", "book_close", "forge", "turn", "say", "key", "dummies", "second", "cast2", "done"]
## Spell kinds that count as "another kind" for the second spell.
const OTHER_KINDS := ["shield", "barrier", "summon", "wall", "heal", "support", "illusion", "morph", "blink", "buff", "light"]
const FALLBACK_FIRST := "emberBolt"
const FALLBACK_SECOND := "ward"

var g: Game
var step := -1
var step_t := 0.0
var first: Dictionary = {}
var second: Dictionary = {}
var mic := false
var forging := false
var _start_pos := Vector3.ZERO
var _saw_creator := false
var _hit := {}            # dummy instance id -> true
var _dummy_hp := {}       # dummy instance id -> hp at the step start
var _note := ""           # an extra line under the instruction (a hint after a wrong try)
var _done_t := 0.0
var log_lines: Array = [] # what happened (tests)


func begin(game: Game) -> void:
	g = game
	mic = g.voice.available()
	g.ux_event.connect(_on_event)
	_go(0)


func end() -> void:
	if g and g.ux_event.is_connected(_on_event):
		g.ux_event.disconnect(_on_event)


func step_name() -> String:
	return STEPS[step] if step >= 0 and step < STEPS.size() else ""


func _go(i: int) -> void:
	step = i
	step_t = 0.0
	_note = ""
	var s := step_name()
	log_lines.append("step %d %s" % [i + 1, s])
	print("tutorial: step %d %s" % [i + 1, s])
	match s:
		"walk":
			_start_pos = g.player.global_position
		"forge":
			if g.page != 0:
				g.show_page(0)
		"turn":
			_saw_creator = false   # the book turns to the new page by itself first
		"dummies":
			_hit.clear()
			_dummy_hp.clear()
			for a in g.actors:
				if a is Enemy and a.dummy:
					_dummy_hp[a.get_instance_id()] = a.hp
		"second":
			pass
	g.audio.play("page", g.player.center(), 0.5)
	g.narrate("tut_" + s)   # the old wizard says the step in his words; the panel keeps the exact keys
	_show()


func _next() -> void:
	if step + 1 >= STEPS.size():
		g.stop_tutorial(true)
		return
	_go(step + 1)


## The instruction for this step (simple English, no symbols the font cannot draw).
func text() -> String:
	var name1 := String(first.get("name", "your spell"))
	var mean1 := String(first.get("meaning", ""))
	var name2 := String(second.get("name", "your new spell"))
	match step_name():
		"walk":
			return "Welcome to the castle yard! Walk with [b]W A S D[/b] and look around with the mouse."
		"book_open":
			return "The book in your left hand is your spellbook. Press [b]Tab[/b] to open it big."
		"book_close":
			return "Here you will find every spell you make. Press [b]Tab[/b] again to close the book."
		"forge":
			if forging:
				return "The forge is writing your spell into the book. This takes a few seconds.\nYou can still walk and fight while you wait."
			if mic:
				return "Your book is open at the [b]Spell Creator[/b] page. Make your first spell:\nhold [b]V[/b], say [i]\"a ball of fire\"[/i], then let go of [b]V[/b].\nOr press [b]Enter[/b], write [i]a ball of fire[/i] and press [b]Enter[/b] again."
			return "Your book is open at the [b]Spell Creator[/b] page. Make your first spell:\npress [b]Enter[/b], type [i]a ball of fire[/i] and press [b]Enter[/b] again."
		"turn":
			return "[b]%s[/b] is now a page in your book. Turn the pages with the [b]mouse wheel[/b] (or the [b][lb][/b] and [b]][/b] keys):\ngo back to the Spell Creator page, then on to [b]%s[/b] again." % [name1, name1]
		"say":
			var call := "[i]\"%s\"[/i]%s" % [name1, (" (or its meaning, [i]\"%s\"[/i])" % mean1) if mean1 != "" else ""]
			if mic and g.listen_mode == "hands_free":
				return "Cast it with your voice: on its page, just say its name, %s." % call
			if mic:
				return "Cast it with your voice: hold [b]V[/b] and say its name, %s." % call
			return "Cast it by name: press [b]Enter[/b], type its name, %s, and press [b]Enter[/b]." % call
		"key":
			return "You can also cast the open page with a key: press [b]Q[/b] or the [b]right mouse button[/b]."
		"dummies":
			return "Three straw training dummies stand in the yard. Hit three of them with your spells (or your staff, left mouse button).   [b]%d / 3[/b]" % _hit.size()
		"second":
			if forging:
				return "The forge is writing your new spell. You can keep moving."
			var how := "hold [b]V[/b] and say (or press [b]Enter[/b] and write)" if mic else "press [b]Enter[/b] and type"
			return "Now make a spell of another kind. Turn back to the Spell Creator page, then %s\n[i]\"a shield of ice around me\"[/i] or [i]\"summon two wolves to fight for me\"[/i]." % how
		"cast2":
			return "Cast [b]%s[/b]: say its name, type it, or press [b]Q[/b]." % name2
		"done":
			return "Well done, wizard! Your spells are saved in your book for the next time.\nPractice here as long as you like. [b]Esc[/b] opens the menu."
	return ""


func _show() -> void:
	var body := text()
	if _note != "":
		body += "\n[color=#ffc080]%s[/color]" % _note
	g.ui.tutorial_panel("Tutorial   %d / %d" % [step + 1, STEPS.size()], body)


func _process(dt: float) -> void:
	if g == null or g.tutorial != self:
		return
	step_t += dt
	if g.state == "playing":
		# a lesson, not a fight: the yard keeps the mana full
		g.player.mana = g.player.max_mana
	match step_name():
		"walk":
			var d := g.player.global_position - _start_pos
			d.y = 0.0
			if d.length() > 3.0 or step_t > 25.0:
				_next()
		"dummies":
			var before := _hit.size()
			for a in g.actors:
				if a is Enemy and a.dummy and is_instance_valid(a):
					var id: int = a.get_instance_id()
					var hp0: float = _dummy_hp.get(id, a.max_hp)
					if a.hp < hp0 - 0.5 or not a.alive:
						_hit[id] = true
			if _hit.size() != before:
				_show()
			if _hit.size() >= 3:
				_next()
		"done":
			_done_t += dt
			if _done_t > 12.0:
				g.stop_tutorial(true)


func _on_event(kind: String, data: Dictionary) -> void:
	var s := step_name()
	match kind:
		"book":
			if s == "book_open" and data.open:
				_next()
			elif s == "book_close" and not data.open:
				_next()
		"forging":
			if s == "forge" or s == "second":
				forging = true
				if s == "forge":
					g.narrate("tut_forging")
				_show()
		"forged":
			forging = false
			_forged(data.spell)
		"forge_failed":
			forging = false
			if s == "forge" or s == "second":
				var sp: Dictionary = g.presets[FALLBACK_FIRST if s == "forge" else FALLBACK_SECOND].duplicate(true)
				if g.pages_index(sp) < 0:
					sp = g.add_spell(sp)
					g.assign_slot(sp)
				else:
					sp = g.pages[g.pages_index(sp)]
				g.show_page(g.pages_index(sp) + 1, false)
				_forged(sp)
				_note = "The spell forge did not answer, so your book gives you a ready spell."
				_show()
		"page":
			if s == "turn":
				if data.page == 0 and step_t > 0.6:
					_saw_creator = true
				elif _saw_creator and g.page_spell().get("name", "") == first.get("name", "?"):
					_next()
		"cast":
			var sp: Dictionary = data.spell
			var via: String = data.via
			if s == "forge" and via in ["typed", "voice", "words"]:
				# the words named a spell already in the book: that is the first spell then
				first = sp
				log_lines.append("first spell (from the book): %s" % sp.name)
				_go(STEPS.find("turn"))
			elif s == "say" and via in ["typed", "voice", "words"]:
				_next()
			elif s == "say" and via == "key":
				_note = "That was the key. Use the spell's name this time."
				_show()
			elif s == "key" and via == "key":
				_next()
			elif s == "cast2" and via != "forge" and sp.get("name", "") == second.get("name", "?"):
				_next()


func _forged(sp: Dictionary) -> void:
	var s := step_name()
	if s == "forge":
		first = sp
		log_lines.append("first spell: %s" % sp.get("name", ""))
		# the book turns to the new page by itself; this step asks to turn away and back
		_next()
	elif s == "second":
		if _kinds(sp).any(func(k): return k in OTHER_KINDS and not k in _kinds(first)):
			second = sp
			log_lines.append("second spell: %s %s" % [sp.get("name", ""), _kinds(sp)])
			_next()
		else:
			_note = "[b]%s[/b] is the same kind of spell as before. Ask for a shield or for helpers." % sp.get("name", "")
			_show()
	else:
		_show()


static func _kinds(sp: Dictionary) -> Array:
	var out: Array = []
	for e in sp.get("effects", []):
		if e is Dictionary and not String(e.get("type", "")) in out:
			out.append(String(e.get("type", "")))
	return out
