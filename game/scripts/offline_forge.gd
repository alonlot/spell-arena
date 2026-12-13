extends RefCounted
## OfflineForge (net.gd preloads it): the spell forge when the spell server cannot be reached: a spell from keywords in the words.
## A GDScript port of server/fallback.js, cleaned by the same rules as every spell (spell_rules.gd).
## Intentionally simple: the real magic is the Claude forge on the server.

const Rules := preload("res://scripts/spell_rules.gd")

const MORPH_WORDS := {"wings": "wings", "wing": "wings", "tail": "scorpion_tail", "sting": "scorpion_tail", "claw": "claws",
	"horn": "horns", "spider leg": "spider_legs", "tentacle": "tentacles", "arms": "extra_arms"}
const CREATURE_WORDS := {"wolf": "wolf", "wolves": "wolf", "skeleton": "skeleton", "archer": "skeleton_archer", "ghoul": "ghoul",
	"wraith": "wraith", "ghost": "wraith", "spider": "giant_spider", "golem": "golem", "slime": "slime", "bat": "bat", "tree": "treant",
	"spirit": "spirit", "wisp": "spirit"}
## summoned creatures take the element named in the words ("fire spirits")
const STYLE_WORDS := {"fire": "fire", "flame": "fire", "ice": "ice", "frost": "ice", "lightning": "lightning", "storm": "lightning",
	"poison": "nature", "shadow": "shadow", "holy": "holy", "water": "water", "stone": "earth", "wind": "wind", "blood": "blood"}

## [keywords, element, effect kind, (optional) words that rule it out]; the effect is built in _effect().
const RULES := [
	[["wings", "wing", " tail", "claws", "horns", "tentacle", "spider legs", "extra arms"], "chaos", "morph"],
	[["summon", "raise", "skeleton", "wolves", "undead", "minion", "golem", "spawn", "spirits"], "shadow", "summon"],
	[["invisible", "decoy", "illusion", "mirror image", "clone", "phantom"], "arcane", "illusion"],
	[["dome", "barrier"], "holy", "barrier"],
	[["grab", "pull", "seize", "telekinesis", "fetch", "snatch"], "arcane", "grab", ["black hole", "vortex", "gravity"]],
	[["fire", "flame", "burn", "inferno", "blaze", "ember", "lava", "magma"], "fire", "fire"],
	[["ice", "frost", "freeze", "snow", "cold", "glacier", "blizzard"], "ice", "ice"],
	[["lightning", "thunder", "shock", "zap", "storm", "electric", "bolt"], "lightning", "chain"],
	[["heal", "cure", "mend", "restore", "life"], "holy", "heal"],
	[["shield", "protect", "ward", "armor"], "arcane", "shield"],
	[["wall", "castle", "fort", "rock", "stone", "earth"], "earth", "wall"],
	[["teleport", "blink", "jump", "dash", "escape"], "arcane", "blink"],
	[["meteor", "rain", "hail", "sky", "comet"], "fire", "rain"],
	[["black hole", "vortex", "gravity", "void"], "void", "vortex"],
	[["poison", "toxic", "acid", "venom", "plague"], "nature", "poison"],
	[["beam", "laser", "ray"], "arcane", "beam"],
	[["wind", "gust", "push", "tornado"], "wind", "gust"],
]

const ELEMENT_GENITIVE := {"fire": "Ignis", "ice": "Glaciei", "lightning": "Fulguris", "arcane": "Arcani", "nature": "Naturae",
	"shadow": "Umbrae", "holy": "Lucis", "water": "Aquae", "earth": "Terrae", "wind": "Venti", "void": "Vacui", "blood": "Sanguinis", "chaos": "Chai"}
const ELEMENT_EN := {"fire": "Fire", "ice": "Ice", "lightning": "Lightning", "arcane": "the Arcane", "nature": "Nature", "shadow": "Shadow",
	"holy": "Light", "water": "Water", "earth": "Earth", "wind": "Wind", "void": "the Void", "blood": "Blood", "chaos": "Chaos"}
const EFFECT_NOUN := {"projectile": "Pila", "beam": "Radius", "explosion": "Ictus", "zone": "Circulus", "chain": "Catena", "rain": "Imber",
	"wall": "Murus", "summon": "Custos", "heal": "Medela", "shield": "Scutum", "blink": "Saltus", "buff": "Vigor", "light": "Lumen",
	"barrier": "Tholus", "support": "Auxilium", "illusion": "Imago", "morph": "Forma", "grab": "Manus"}
const NOUN_EN := {"Pila": "Orb", "Hasta": "Spear", "Sagittae": "Arrows", "Radius": "Beam", "Ictus": "Blast", "Circulus": "Circle",
	"Catena": "Chain", "Imber": "Rain", "Murus": "Wall", "Custos": "Guardian", "Medela": "Cure", "Scutum": "Shield", "Saltus": "Leap",
	"Vigor": "Strength", "Lumen": "Light", "Tholus": "Dome", "Auxilium": "Aid", "Imago": "Image", "Forma": "Form", "Manus": "Hand"}


static func _pick_words(text: String, map: Dictionary) -> Array:
	var out := []
	for k in map:
		if text.contains(k) and not out.has(map[k]):
			out.append(map[k])
	return out


static func _effect(kind: String, text: String) -> Dictionary:
	match kind:
		"morph":
			return {"type": "morph", "parts": _pick_words(text, MORPH_WORDS).slice(0, 3), "duration": 20}
		"summon":
			var c := _pick_words(text, CREATURE_WORDS)
			var out := {"type": "summon", "kind": "creature", "creature": c[0] if not c.is_empty() else "skeleton", "count": 3, "duration": 15}
			var st := _pick_words(text, STYLE_WORDS)
			if not st.is_empty():
				out["style"] = st[0]
			return out
		"grab":
			var mode := "pull"
			for k in ["throw", "fling", "hurl", "toss"]:
				if text.contains(k):
					mode = "throw"
			if mode == "pull":
				for k in ["hold", "lift", "levitate"]:
					if text.contains(k):
						mode = "hold"
			return {"type": "grab", "target": "auto", "mode": mode, "range": 20, "duration": 2, "strength": 0.6}
		"illusion":
			var ik := "invisible" if text.contains("invisib") else ("mirror" if text.contains("mirror") or text.contains("clone") else "decoy")
			return {"type": "illusion", "kind": ik, "duration": 8}
		"barrier":
			return {"type": "barrier", "shape": "dome", "at": "self", "radius": 4, "duration": 8, "hp": 150}
		"fire":
			return {"type": "projectile", "speed": 36, "size": 0.5, "damage": 14, "status": {"type": "burn", "duration": 2},
				"onHit": [{"type": "explosion", "radius": 3.5, "damage": 12, "knockback": 8}]}
		"ice":
			return {"type": "projectile", "count": 3, "spread": 12, "speed": 45, "size": 0.3, "damage": 9, "shape": "shard",
				"status": {"type": "freeze", "duration": 1}}
		"chain":
			return {"type": "chain", "jumps": 4, "range": 12, "damage": 16, "status": {"type": "stun", "duration": 0.5}}
		"heal":
			return {"type": "heal", "amount": 30, "duration": 2}
		"shield":
			return {"type": "shield", "amount": 35, "duration": 6}
		"wall":
			return {"type": "wall", "length": 8, "height": 3.5, "duration": 7}
		"blink":
			return {"type": "blink", "distance": 12, "direction": "aim"}
		"rain":
			return {"type": "rain", "count": 10, "radius": 5, "damage": 8, "size": 0.6, "onHit": [{"type": "explosion", "radius": 2, "damage": 6}]}
		"vortex":
			return {"type": "zone", "radius": 6, "duration": 3, "dps": 10, "pull": 25}
		"poison":
			return {"type": "zone", "radius": 4, "duration": 5, "dps": 6, "status": {"type": "poison", "duration": 3}}
		"beam":
			return {"type": "beam", "duration": 1.5, "dps": 35, "width": 0.3}
		"gust":
			return {"type": "explosion", "at": "self", "radius": 7, "damage": 4, "knockback": 35}
	return {"type": "projectile", "count": 3, "spread": 10, "speed": 40, "damage": 8, "homing": 0.4}


static func latin_name(element: String, e: Dictionary) -> String:
	var noun: String = EFFECT_NOUN.get(e.get("type", ""), "Pila")
	if e.get("type") == "projectile" and String(e.get("shape", "")) in ["shard", "spear", "bolt"]:
		noun = "Hasta"
	if e.get("type") == "projectile" and int(e.get("count", 1)) > 1:
		noun = "Sagittae"
	return "%s %s" % [noun, ELEMENT_GENITIVE.get(element, "Arcani")]


static func latin_meaning(nm: String) -> String:
	var parts := nm.split(" ")
	if parts.size() < 2:
		return ""
	for el in ELEMENT_GENITIVE:
		if ELEMENT_GENITIVE[el] == parts[1] and NOUN_EN.has(parts[0]):
			return "%s of %s" % [NOUN_EN[parts[0]], ELEMENT_EN[el]]
	return ""


## The raw spell for these words (before the rules clean it).
static func raw_spell(incantation: String) -> Dictionary:
	var text := incantation.to_lower()
	var effects := []
	var element := "arcane"
	for r in RULES:
		var hit := false
		for k in r[0]:
			if text.contains(k):
				hit = true
				break
		if hit and r.size() > 3:
			for k in r[3]:
				if text.contains(k):
					hit = false
		if hit:
			if effects.is_empty():
				element = r[1]
			effects.append(_effect(r[2], text))
			if effects.size() >= 3:
				break
	if effects.is_empty():
		effects.append(_effect("", text))
	var nm := latin_name(element, effects[0])
	return {"name": nm, "meaning": latin_meaning(nm), "element": element, "effects": effects,
		"cast_anim": {"style": CastAnim.style_for({"element": element, "effects": effects})},   # CASTFX
		"flavor": "Forged offline from raw keywords: the spell server could not be reached."}


static func spell(incantation: String) -> Dictionary:
	var sp: Dictionary = Rules.normalize_spell(raw_spell(incantation))
	sp.incantation = incantation
	return sp


static func enchant(incantation: String) -> Dictionary:
	var en: Dictionary = Rules.normalize_enchant({"name": "Glimmering Edge", "element": "arcane",
		"onHit": [{"type": "explosion", "radius": 1.5, "damage": 5, "knockback": 3}]})
	en.incantation = incantation
	return en


## The same shape as a server answer: {spell, source "fallback", ms, error}.
static func result(incantation: String, kind: String, why: String) -> Dictionary:
	var sp := enchant(incantation) if kind == "enchant" else spell(incantation)
	return {"spell": sp, "source": "fallback", "ms": 0, "error": why, "offline": true}


# ---------------------------------------------------------------- BOSS: the Archivist's counter-spells
## The element that answers an element (a water ward against fire, earth against lightning, ...).
const COUNTER_ELEMENT := {"fire": "water", "ice": "fire", "lightning": "earth", "nature": "fire", "poison": "holy",
	"shadow": "holy", "holy": "shadow", "water": "lightning", "earth": "wind", "wind": "ice", "void": "holy",
	"blood": "holy", "arcane": "void", "chaos": "arcane"}
const COUNTER_REMARK := {"fire": "Fire? I have read about fire. Chapter one.", "ice": "Cold hands, cold spells. Predictable.",
	"lightning": "Loud. Bright. Footnoted.", "nature": "Weeds, in my library? No.", "shadow": "You hide in the margins. I read margins.",
	"holy": "Light. How very bright of you.", "water": "Damp pages are a crime.", "earth": "Rocks. A classic. Like you.",
	"wind": "Mind the papers.", "void": "Nothing. I have a whole shelf of it.", "blood": "Do not bleed on the books.",
	"arcane": "Raw magic, no footnotes. Tsk.", "poison": "Poison is a short story.", "chaos": "Chaos has an index too."}


## The offline answer to the spells a party casts most (when the spell server cannot write one):
## by the first spell's kind (projectiles meet a reflecting shield, beams a slowing hush, zones a wind blast,
## chains an earth wall, healing and shields a piercing bolt) in the element that beats its element.
## spells: [{name, meaning, element, effects (summary text)}]. Same shape as a server answer.
static func counter(spells: Array) -> Dictionary:
	var first: Dictionary = spells[0] if not spells.is_empty() and spells[0] is Dictionary else {}
	var el := String(first.get("element", "arcane")).to_lower()
	var fx := String(first.get("effects", "")).to_lower()
	var sp: Dictionary = first.get("spell", {}) if first.get("spell") is Dictionary else {}
	var kind := ""
	for e in sp.get("effects", []):
		if e is Dictionary:
			kind = String(e.get("type", ""))
			break
	if kind == "":
		kind = fx.get_slice(" ", 0).get_slice("(", 0).strip_edges()
	var ce: String = COUNTER_ELEMENT.get(el, "arcane")
	var e := {}
	match kind:
		"projectile", "rain":
			e = {"type": "shield", "amount": 45, "duration": 8, "reflect": true}
		"beam":
			e = {"type": "zone", "at": "aim", "radius": 5, "duration": 4, "dps": 6, "status": {"type": "slow", "duration": 2, "strength": 0.5}}
		"zone", "explosion":
			e = {"type": "explosion", "at": "self", "radius": 8, "damage": 10, "knockback": 22}
		"chain":
			e = {"type": "wall", "length": 7, "height": 3.5, "duration": 6}
		"heal", "shield", "barrier", "buff", "support":
			e = {"type": "projectile", "speed": 34, "size": 0.45, "damage": 16, "homing": 0.35, "status": {"type": "weaken", "duration": 3}}
		"summon":
			e = {"type": "explosion", "at": "self", "radius": 9, "damage": 14, "knockback": 18}
		_:
			e = {"type": "shield", "amount": 40, "duration": 7}
	var nm := latin_name(ce, e)
	var raw := {"name": nm, "meaning": latin_meaning(nm), "element": ce, "effects": [e],
		"flavor": COUNTER_REMARK.get(el, "I have read this one.")}
	var out: Dictionary = Rules.normalize_spell(raw)
	out.counters = spells.map(func(s) -> String: return String(s.get("name", "")) if s is Dictionary else "")
	return {"spell": out, "source": "fallback", "ms": 0, "offline": true}
