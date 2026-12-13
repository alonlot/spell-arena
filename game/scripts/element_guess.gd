class_name ElementGuess
extends RefCounted
## A guess of a spell's element from the heard words, before the forge answers (the forge-wait motes take
## its color). Pure functions: guess(words) -> one of KINDS ("" words -> "none"); color_of(kind) -> Color.
## The keyword that comes first in the words wins ("ice and fire" -> ice).

const KINDS := ["fire", "ice", "lightning", "poison", "holy", "shadow", "earth", "water", "wind", "none"]

## kind -> word stems (matched at the start of a word, so "fireball" and "flames" count, "sacrifice" does not)
const WORDS := {
	"fire": ["fire", "flam", "burn", "blaz", "inferno", "ember", "lava", "magma", "pyre", "pyro", "scorch", "ignis", "ash", "dragon", "heat"],
	"ice": ["ice", "icy", "frost", "freez", "froz", "snow", "glaci", "blizzard", "cold", "chill", "hail", "winter"],
	"lightning": ["lightning", "thunder", "storm", "shock", "zap", "spark", "electr", "volt", "bolt", "tempest"],
	"poison": ["poison", "venom", "toxi", "acid", "plague", "rot", "blight", "nox", "sick", "decay"],
	"holy": ["holy", "light", "divine", "sacred", "heal", "bless", "angel", "radian", "gold", "halo", "smite", "dawn", "sun"],
	"shadow": ["shadow", "dark", "night", "void", "curse", "death", "necro", "doom", "abyss", "black", "soul", "ghost", "umbra"],
	"earth": ["earth", "stone", "rock", "boulder", "mountain", "quake", "sand", "dust", "mud", "iron", "terra"],
	"water": ["water", "wave", "tide", "ocean", "sea", "rain", "flood", "aqua", "bubble", "torrent", "river", "splash"],
	"wind": ["wind", "air", "gust", "tornado", "cyclone", "breeze", "gale", "whirl", "feather", "sky", "push"],
}

const COLORS := {
	"fire": Color(1.0, 0.48, 0.12),
	"ice": Color(0.7, 0.9, 1.0),
	"lightning": Color(0.82, 0.74, 1.0),
	"poison": Color(0.42, 0.95, 0.25),
	"holy": Color(1.0, 0.84, 0.38),
	"shadow": Color(0.42, 0.16, 0.62),
	"earth": Color(0.66, 0.47, 0.26),
	"water": Color(0.2, 0.55, 1.0),
	"wind": Color(0.9, 0.97, 1.0),
	"none": Color(0.42, 0.55, 1.0),
}

## Secondary color (the swirl mixes the two): darker core for shadow, white sparks for lightning ...
const COLORS2 := {
	"fire": Color(1.0, 0.85, 0.3),
	"ice": Color(1.0, 1.0, 1.0),
	"lightning": Color(1.0, 1.0, 1.0),
	"poison": Color(0.75, 1.0, 0.45),
	"holy": Color(1.0, 0.97, 0.8),
	"shadow": Color(0.08, 0.02, 0.12),
	"earth": Color(0.85, 0.72, 0.5),
	"water": Color(0.6, 0.88, 1.0),
	"wind": Color(0.75, 0.9, 0.95),
	"none": Color(0.75, 0.55, 1.0),
}

## Draw additively (light) or blended (dust, dark smoke).
const ALPHA_KINDS := ["shadow", "earth"]


## The element the words most likely ask for: the earliest keyword in them, "none" when there is none.
static func guess(words: String) -> String:
	var text := " " + words.to_lower() + " "
	var best := "none"
	var best_at := 1 << 30
	for kind in WORDS:
		for stem in WORDS[kind]:
			var at := _word_at(text, stem)
			if at >= 0 and at < best_at:
				best_at = at
				best = kind
	return best


## Where a word starting with stem begins in text (-1 = nowhere).
static func _word_at(text: String, stem: String) -> int:
	var from := 0
	while true:
		var i := text.find(stem, from)
		if i < 0:
			return -1
		var prev := text[i - 1] if i > 0 else " "
		if not _letter(prev):
			return i
		from = i + 1
	return -1


static func _letter(c: String) -> bool:
	return c.to_lower() != c.to_upper() or (c >= "0" and c <= "9")


static func color_of(kind: String) -> Color:
	return COLORS.get(kind, COLORS.none)


static func color2_of(kind: String) -> Color:
	return COLORS2.get(kind, COLORS2.none)


## Only known names pass (a name from the network is checked here).
static func clean(kind) -> String:
	return kind if kind is String and KINDS.has(kind) else "none"
