class_name SpellMatch
extends RefCounted
## Finds which spellbook page a spoken phrase names.
## Speech-to-text writes Latin as English-like words ("Radius Lucis" -> "radius lucius", "radios lucas"),
## so both sides become a rough sound key, and the closest page wins. Each page can be called by its
## Latin name, its English meaning, or the words that first forged it.
## The open page is matched leniently; other pages need a clear, unambiguous match.

const OPEN_PAGE_MIN := 0.70     # the page the book is open on
const OTHER_PAGE_MIN := 0.80    # any other page
const MARGIN := 0.08            # a page that is not the open one must beat the next spell by this much

const _FILLER := ["cast", "casting", "spell", "the", "a", "an", "go", "now", "please", "uh", "um", "and", "oh", "i", "say"]


## A rough sound key: one word per word, letters that sound alike are folded together.
static func key(text: String) -> String:
	var s := text.to_lower()
	for pair in [["á", "a"], ["à", "a"], ["â", "a"], ["ä", "a"], ["é", "e"], ["è", "e"], ["ê", "e"], ["ë", "e"],
			["í", "i"], ["ï", "i"], ["ó", "o"], ["ô", "o"], ["ö", "o"], ["ú", "u"], ["ü", "u"], ["ç", "s"], ["ñ", "n"]]:
		s = s.replace(pair[0], pair[1])
	var words: PackedStringArray = []
	var w := ""
	for ch in s + " ":
		if ch >= "a" and ch <= "z":
			w += ch
		elif ch == "'":
			continue
		elif w != "":
			words.append(w)
			w = ""
	var out: PackedStringArray = []
	for word in words:
		var k := _fold(word)
		if k != "":
			out.append(k)
	return " ".join(out)


static func _fold(w: String) -> String:
	for pair in [["ph", "f"], ["th", "t"], ["ch", "k"], ["ck", "k"], ["qu", "kw"], ["ae", "e"], ["oe", "e"],
			["x", "ks"], ["c", "k"], ["q", "k"], ["z", "s"], ["w", "v"], ["y", "i"], ["j", "i"], ["h", ""]]:
		w = w.replace(pair[0], pair[1])
	# s at the end of an English plural or a Latin ending is often lost or added: keep it, the score copes
	var out := ""
	for ch in w:
		if out == "" or out[-1] != ch:
			out += ch
	return out


static func _skeleton(k: String) -> String:
	var out := ""
	for ch in k:
		if not ch in "aeiou ":
			out += ch
	return out


static func _lev(a: String, b: String) -> int:
	if a == b:
		return 0
	if a.is_empty():
		return b.length()
	if b.is_empty():
		return a.length()
	var prev := PackedInt32Array()
	prev.resize(b.length() + 1)
	for j in b.length() + 1:
		prev[j] = j
	var cur := PackedInt32Array()
	cur.resize(b.length() + 1)
	for i in a.length():
		cur[0] = i + 1
		for j in b.length():
			var cost := 0 if a[i] == b[j] else 1
			cur[j + 1] = mini(mini(prev[j + 1] + 1, cur[j] + 1), prev[j] + cost)
		var t := prev
		prev = cur
		cur = t
	return prev[b.length()]


static func _sim(a: String, b: String) -> float:
	var n := maxi(a.length(), b.length())
	if n == 0:
		return 0.0
	return 1.0 - float(_lev(a, b)) / float(n)


## How well a heard sound key matches a target sound key, 0..1. Extra words around the name
## ("cast radius lucis now") do not count against it: the best run of heard words is used.
static func score_keys(heard: String, target: String) -> float:
	if heard == "" or target == "":
		return 0.0
	var tw := target.split(" ")
	var tflat := target.replace(" ", "")
	var tskel := _skeleton(target)
	var hw := heard.split(" ")
	var best := 0.0
	var span := mini(hw.size(), tw.size() + 2)
	for n in range(1, span + 1):
		for i in hw.size() - n + 1:
			var part := " ".join(hw.slice(i, i + n))
			var flat := part.replace(" ", "")
			var s := 0.65 * _sim(flat, tflat) + 0.35 * _sim(_skeleton(part), tskel)
			best = maxf(best, s)
	# a very short heard phrase cannot be a confident match for a long name
	var ratio := float(heard.replace(" ", "").length()) / float(maxi(tflat.length(), 1))
	if ratio < 0.5:
		best *= 0.6 + 0.8 * ratio
	# a short name ("zap", "ward") matches only when said almost exactly
	if tflat.length() <= 5 and best < 0.9:
		best *= 0.75
	return best


## The phrases a page answers to (sound keys).
static func page_keys(spell: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	for f in ["name", "meaning", "incantation"]:
		var k := key(String(spell.get(f, "")))
		if k.length() >= 3 and not out.has(k):
			out.append(k)
	return out


static func strip_filler(heard_key: String) -> String:
	var keep: PackedStringArray = []
	var fill := {}
	for f in _FILLER:
		fill[_fold(f)] = true
	for w in heard_key.split(" ", false):
		if not fill.has(w):
			keep.append(w)
	return " ".join(keep)


## pages: spells in page order (no Creator page). open: index into pages of the open page, or -1.
## Returns {index, score, via} with index -1 when nothing matches well enough.
static func best(heard: String, pages: Array, open := -1) -> Dictionary:
	var hk := strip_filler(key(heard))
	var none := {index = -1, score = 0.0, via = "", heard = heard}
	if hk.replace(" ", "").length() < 3:
		return none
	var scores: Array = []
	for i in pages.size():
		var sp: Dictionary = pages[i]
		var top := 0.0
		var via := ""
		for k in page_keys(sp):
			var s := score_keys(hk, k)
			if s > top:
				top = s
				via = k
		scores.append({index = i, score = top, via = via})
	if scores.is_empty():
		return none
	var order := scores.duplicate()
	order.sort_custom(func(a, b): return a.score > b.score)
	var first: Dictionary = order[0]
	var second: float = order[1].score if order.size() > 1 else 0.0
	# the open page wins when it is a fair match and close to the best one
	if open >= 0 and open < scores.size():
		var o: Dictionary = scores[open]
		if o.score >= OPEN_PAGE_MIN and o.score >= first.score - 0.05:
			return {index = open, score = o.score, via = o.via, heard = heard}
	if first.score >= OTHER_PAGE_MIN and first.score - second >= MARGIN:
		return {index = first.index, score = first.score, via = first.via, heard = heard}
	none.score = first.score
	none.near = first.index
	return none
