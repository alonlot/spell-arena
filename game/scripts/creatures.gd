class_name Creatures
## Monster kinds: stats, looks, element strengths and weaknesses, attacks and sounds.
## Spawn one with Game.I.spawn_bot({pos = Vector3, tier = 0..4, creature = "<kind>", team = int (default 1, the
## enemy team), owner_peer = int, level = float (stat multiplier), elite = bool, boss = bool,
## home = Vector3 + leash = float (stay near a room), path = Array of Vector3 (waypoints to follow),
## indoor = bool (no terrain floor: dungeons below the ground), variant = String (slime element)}).
## Everything in the opts is plain values, so a joined game builds the same creature from them.
## Unknown kinds fall back to a knight (Enemy.setup).

const KINDS := ["skeleton", "skeleton_archer", "ghoul", "wraith", "giant_spider", "spiderling", "wolf", "golem", "slime",
	"bat", "treant", "bone_lord", "spider_queen", "stone_colossus", "lich", "spirit", "archivist"]
const BOSSES := ["bone_lord", "spider_queen", "stone_colossus", "lich", "archivist"]

## body: humanoid model name (Rig) or a procedural body (CreatureRig: spider, wolf, bat, slime).
## hp, speed (m/s), dmg (melee), reach (m), scale, radius, height (before scale), ai (behaviour), res (element ->
## damage multiplier), immune (statuses), snd (sound set), xp (kills score), fly.
const DATA := {
	"skeleton": {name = "Skeleton Warrior", body = "skeleton", hp = 60.0, speed = 4.4, dmg = 9.0, reach = 2.3, ai = "melee",
		weapon = "sword", shield = true, res = {"physical": 0.8, "poison": 0.0, "shadow": 0.5, "void": 0.6, "holy": 1.8, "fire": 1.3, "blood": 0.5},
		immune = ["poison", "blind"], snd = "bone", rise = true},
	"skeleton_archer": {name = "Skeleton Archer", body = "skeleton_archer", hp = 42.0, speed = 4.2, dmg = 10.0, reach = 2.0, ai = "archer",
		weapon = "bow", res = {"physical": 0.8, "poison": 0.0, "shadow": 0.5, "void": 0.6, "holy": 1.8, "fire": 1.3, "blood": 0.5},
		immune = ["poison", "blind"], snd = "bone", rise = true},
	"ghoul": {name = "Ghoul", body = "ghoul", hp = 55.0, speed = 7.2, dmg = 7.0, reach = 2.1, ai = "leaper",
		res = {"poison": 0.0, "shadow": 0.6, "holy": 1.6, "fire": 1.4}, immune = ["poison"], snd = "ghoul"},
	"wraith": {name = "Wraith", body = "wraith", hp = 48.0, speed = 4.6, dmg = 8.0, reach = 2.0, ai = "wraith", fly = 0.6,
		res = {"physical": 0.45, "shadow": 0.0, "void": 0.3, "ice": 0.6, "poison": 0.0, "holy": 2.2, "fire": 1.2, "lightning": 1.2},
		immune = ["poison", "freeze", "slow", "levitate"], snd = "wraith"},
	"giant_spider": {name = "Giant Spider", body = "spider", hp = 85.0, speed = 6.4, dmg = 9.0, reach = 2.3, ai = "spider",
		scale = 1.0, radius = 0.75, height = 1.0, res = {"poison": 0.0, "nature": 0.6, "fire": 1.6, "ice": 1.3}, immune = ["poison"], snd = "spider"},
	"spiderling": {name = "Spiderling", body = "spider", hp = 14.0, speed = 7.6, dmg = 4.0, reach = 1.4, ai = "spider",
		scale = 0.38, radius = 0.32, height = 0.45, res = {"poison": 0.0, "fire": 1.6}, immune = ["poison"], snd = "spider", small = true},
	"wolf": {name = "Dire Wolf", body = "wolf", hp = 52.0, speed = 8.6, dmg = 8.0, reach = 2.1, ai = "pack",
		radius = 0.55, height = 1.15, res = {"ice": 0.6, "fire": 1.3}, snd = "wolf"},
	"golem": {name = "Stone Golem", body = "golem", hp = 230.0, speed = 2.9, dmg = 16.0, reach = 2.9, ai = "golem", scale = 1.45,
		radius = 0.8, res = {"physical": 0.4, "earth": 0.3, "fire": 0.6, "poison": 0.0, "ice": 0.8, "water": 1.7, "lightning": 1.6, "nature": 1.2},
		immune = ["poison", "blind", "levitate"], snd = "golem", heavy = true},
	"slime": {name = "Slime", body = "slime", hp = 40.0, speed = 3.6, dmg = 7.0, reach = 1.6, ai = "slime",
		radius = 0.6, height = 1.0, res = {"physical": 0.7, "poison": 0.0, "earth": 0.6}, immune = ["blind", "poison"], snd = "slime"},
	"bat": {name = "Cave Bat", body = "bat", hp = 12.0, speed = 8.0, dmg = 4.0, reach = 1.3, ai = "bat", fly = 2.6,
		radius = 0.35, height = 0.6, res = {"wind": 1.6, "lightning": 1.3, "holy": 1.3}, snd = "bat", small = true},
	"treant": {name = "Treant", body = "treant", hp = 210.0, speed = 3.0, dmg = 14.0, reach = 3.0, ai = "treant", scale = 1.5,
		radius = 0.8, res = {"physical": 0.7, "water": 0.3, "nature": 0.2, "earth": 0.6, "poison": 0.3, "fire": 2.2, "ice": 1.3, "void": 1.2},
		immune = ["levitate"], snd = "treant", heavy = true},
	# SPELLS3: a floating elemental wisp that keeps its distance and shoots bolts (summoned: in the spell's element)
	"spirit": {name = "Wisp Spirit", body = "spirit", hp = 36.0, speed = 5.4, dmg = 7.0, reach = 1.6, ai = "spirit", fly = 1.0,
		radius = 0.4, height = 0.9, res = {"physical": 0.6, "poison": 0.0, "shadow": 0.8}, immune = ["poison", "blind", "levitate"],
		snd = "spirit", small = true},
	"bone_lord": {name = "The Bone Lord", body = "bone_lord", hp = 900.0, speed = 3.8, dmg = 22.0, reach = 4.2, ai = "bone_lord", scale = 2.2,
		radius = 0.9, weapon = "sword", res = {"physical": 0.7, "poison": 0.0, "shadow": 0.2, "void": 0.4, "holy": 1.6, "fire": 1.2, "blood": 0.4},
		immune = ["poison", "blind", "levitate"], snd = "bone", boss = true},
	"spider_queen": {name = "The Spider Queen", body = "spider", hp = 800.0, speed = 5.0, dmg = 20.0, reach = 3.8, ai = "spider_queen",
		scale = 2.4, radius = 1.6, height = 1.0, res = {"poison": 0.0, "nature": 0.5, "fire": 1.5, "ice": 1.2}, immune = ["poison", "levitate"],
		snd = "spider", boss = true},
	"stone_colossus": {name = "The Stone Colossus", body = "golem", hp = 1100.0, speed = 2.6, dmg = 28.0, reach = 4.6, ai = "colossus",
		scale = 2.6, radius = 1.4, res = {"physical": 0.35, "earth": 0.2, "fire": 0.5, "poison": 0.0, "water": 1.6, "lightning": 1.5},
		immune = ["poison", "blind", "levitate", "stun"], snd = "golem", boss = true, heavy = true},
	"lich": {name = "Lich", body = "lich", hp = 700.0, speed = 4.4, dmg = 12.0, reach = 2.0, ai = "lich", scale = 1.3,
		radius = 0.55, weapon = "staff", res = {"shadow": 0.1, "void": 0.3, "ice": 0.5, "poison": 0.0, "holy": 1.7, "fire": 1.3},
		immune = ["poison", "freeze"], snd = "lich", boss = true},
	# BOSS: a floating undead librarian-archmage who answers the party's favourite spells (ArchivistAI)
	"archivist": {name = "The Archivist", body = "archivist", hp = 1000.0, speed = 2.4, dmg = 18.0, reach = 3.0, ai = "archivist",
		scale = 1.0, radius = 1.1, height = 4.4, fly = 0.35, res = {"shadow": 0.5, "void": 0.6, "poison": 0.0, "holy": 1.4, "fire": 1.3},
		immune = ["poison", "levitate", "blind"], snd = "bone", boss = true, heavy = true},
}

## Spawn and death motes.
const ORB := {
	"skeleton": "6fe0ff", "skeleton_archer": "6fe0ff", "ghoul": "9adf3a", "wraith": "9fe6ff", "giant_spider": "9adf3a",
	"spiderling": "9adf3a", "wolf": "c8b8a0", "golem": "ff9a40", "slime": "b8ff6a", "bat": "a08070", "treant": "c0e060",
	"bone_lord": "ff4020", "spider_queen": "c0ff40", "stone_colossus": "ff9a40", "lich": "40ffb0", "spirit": "d8a0ff",
	"archivist": "5fe8ff",
}

## Element looks of slimes: variant -> [body color, glow color, status on hit].
const SLIME := {
	"green": [Color("4fb83a"), Color("b8ff6a"), "poison"], "blue": [Color("3a8ce0"), Color("aee8ff"), "slow"],
	"red": [Color("d8452a"), Color("ffc060"), "burn"], "purple": [Color("8a3ad8"), Color("ff9cf5"), "weaken"],
}

## Spell kits of the lich (preset names, see data/presets.json).
const LICH_KIT := ["voidOrb", "frostShards", "toxicCloud", "stormCrown", "meteor", "ward", "blinkAway"]

## The element of a blow from its color (the spell engine passes colors only): the nearest element color, or
## "physical" for plain weapon colors (white, cream) and anything far from every element.
const ELEMENT_COLORS := {
	"fire": [Color("ff6a1a"), Color("ffd23a"), Color("ff9a40")], "ice": [Color("7fdcff"), Color("9fe6ff")],
	"lightning": [Color("9ab8ff")], "arcane": [Color("b45cff"), Color("ff9cf5")], "nature": [Color("5fe04a"), Color("d8ff7a")],
	"poison": [Color("9aff40"), Color("7aff3a")], "shadow": [Color("5a2a8a"), Color("1a0a2a"), Color("404040")],
	"holy": [Color("ffe9a0"), Color("ffe08a")], "water": [Color("2f8cff")], "earth": [Color("a8743a"), Color("e0c080")],
	"wind": [Color("c8fff0")], "void": [Color("3a0066"), Color("ff2bd6")], "blood": [Color("c0102a"), Color("ff6070")],
}

static var _el_cache := {}


static func element_of(c: Color) -> String:
	var key := c.to_rgba32()
	if _el_cache.has(key):
		return _el_cache[key]
	var out := "physical"
	var s := c.s
	if s > 0.12 or c.v < 0.3:
		var best := 0.16
		for el in ELEMENT_COLORS:
			for ec in ELEMENT_COLORS[el]:
				var d := Vector3(c.r - ec.r, c.g - ec.g, c.b - ec.b).length_squared()
				if d < best:
					best = d
					out = el
	if _el_cache.size() < 4000:
		_el_cache[key] = out
	return out


static func has(kind: String) -> bool:
	return DATA.has(kind)


static func info(kind: String) -> Dictionary:
	return DATA.get(kind, {})
