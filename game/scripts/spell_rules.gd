extends RefCounted
## GDScript port of public/js/spell-schema.js (normalizeSpell and normalizeEnchant).
## The host of a network game cleans every spell that comes from another computer.
## First choice: the host's own spell server (POST /api/validate) runs the real
## spell-schema.js. This file is the fallback when that server does not answer, so keep it
## in step with spell-schema.js and vfx-ext.js (check: game/tools/check_spell_rules.sh must report
## 0 mismatches). Surface formulas are checked with SpellShader's parser (same grammar as vfx-surface.js).
## Used with preload (no class_name): const Rules := preload("res://scripts/spell_rules.gd")

const EFFECT_TYPES := ["projectile", "beam", "explosion", "zone", "chain", "rain", "wall", "summon", "heal", "shield", "blink", "buff", "light",
	"barrier", "support", "illusion", "morph", "grab"]
const STATUS_TYPES := ["burn", "poison", "freeze", "slow", "stun", "levitate", "blind", "shrink", "weaken"]
const SHAPES := ["orb", "shard", "spear", "ring", "cube", "star", "disc", "crescent", "bird", "meteor", "blade", "bolt", "skull"]
const PATHS := ["straight", "wave", "spiral", "zigzag", "boomerang"]
const BUFF_STATS := ["speed", "jump", "damage", "regen", "manaRegen", "lifesteal"]
const SUMMON_KINDS := ["turret", "orbiter", "creature"]
const CREATURES := ["skeleton", "skeleton_archer", "ghoul", "wraith", "giant_spider", "spiderling", "wolf", "golem", "slime", "bat", "treant", "spirit"]
const CREATURE_WEIGHT := {"golem": 1.5, "treant": 1.4, "giant_spider": 1.3, "wraith": 1.1, "skeleton_archer": 1.0, "ghoul": 1.0, "spirit": 1.0, "wolf": 0.9,
	"skeleton": 0.8, "slime": 0.7, "bat": 0.5, "spiderling": 0.4}
const CREATURE_BUDGET := 150.0
const BARRIER_SHAPES := ["dome", "bubble", "ward"]
const BARRIER_AT := ["self", "aim", "ally"]
const BLOCKS := ["enemy", "all"]
const SUPPORT_KINDS := ["heal", "haste", "mana", "cleanse", "revive", "aura"]
const SUPPORT_TARGETS := ["allies", "self", "ally"]
const ILLUSION_KINDS := ["decoy", "mirror", "invisible", "army", "fakewall"]
const ILLUSION_COUNT := {"decoy": [1, 3, 1], "mirror": [2, 4, 3], "invisible": [1, 1, 1], "army": [3, 12, 8], "fakewall": [1, 1, 1]}
const MORPH_PARTS := ["wings", "scorpion_tail", "claws", "horns", "spider_legs", "tentacles", "extra_arms"]
const BLINK_DIRS := ["forward", "back", "up", "aim", "random"]
const GRAB_TARGETS := ["auto", "actor", "item"]
const GRAB_MODES := ["pull", "hold", "throw"]
const GRAB_FORCE := {"pull": 0.0, "hold": 10.0, "throw": 22.0}
const WALL_SHAPES := ["line", "ring"]
const AT_VALUES := ["self", "aim"]
const LIGHT_AT := ["aim", "self", "follow"]
const LIGHT_KINDS := ["orb", "wisp", "flare", "halo", "spot"]
const CORES := ["auto", "sharp", "soft", "smoky", "crystal", "void"]
const IMPACTS := ["auto", "burst", "pillar", "ring", "crater", "implode", "geyser"]
# custom look (public/js/vfx-ext.js)
const PHASES := ["cast", "flight", "impact", "linger"]
const PARTICLE_KINDS := ["spark", "ember", "flame", "smoke", "mist", "petal", "leaf", "feather", "shard", "crystal",
	"rune", "ash", "bubble", "droplet", "ring", "star", "snowflake", "arc", "dust", "mote"]
const MOTIONS := ["burst", "spiral", "orbit", "rise", "fall", "swirl", "trail", "swarm", "fountain", "implode", "vortex", "wave"]
const FADES := ["linear", "late", "in_out", "flicker", "pulse"]
const BLENDS := ["add", "alpha"]
const ORIENTS := ["auto", "billboard", "tumble", "streak"]
const PRIMS := ["sphere", "spike", "ring", "blade", "horn", "wing", "cube", "torus", "crystal", "tail", "skull", "eye", "crown", "rune"]
const PART_MATERIALS := ["core", "solid", "glass", "metal", "stone"]
const ALPHA_KINDS := ["smoke", "mist", "dust", "ash", "leaf", "feather", "petal"]
const MAX_LAYERS := 8
const MAX_PARTS := 8
const SOUND_KINDS := ["cast", "impact", "flight"]
const SURFACE_SLOTS := ["color", "alpha", "glow", "distort"]
const ELEMENTS := ["fire", "ice", "lightning", "arcane", "nature", "shadow", "holy", "water", "earth", "wind", "void", "blood", "chaos"]
const ELEMENT_COLORS := {
	"fire": ["#ff6a1a", "#ffd23a"], "ice": ["#7fdcff", "#ffffff"], "lightning": ["#9ab8ff", "#ffffff"],
	"arcane": ["#b45cff", "#ff9cf5"], "nature": ["#5fe04a", "#d8ff7a"], "shadow": ["#5a2a8a", "#1a0a2a"],
	"holy": ["#ffe9a0", "#ffffff"], "water": ["#2f8cff", "#9fe6ff"], "earth": ["#a8743a", "#e0c080"],
	"wind": ["#c8fff0", "#ffffff"], "void": ["#3a0066", "#ff2bd6"], "blood": ["#c0102a", "#ff6070"],
	"chaos": ["#ff2bd6", "#2bffea"],
}
const TRAILS := ["auto", "ribbon", "sparks", "smoke", "none"]
const SKIES := ["none", "darken", "storm", "blood", "golden"]
const SFX := ["auto", "roar", "crackle", "chime", "boom", "whisper", "choir", "thunder", "shatter", "splash", "howl"]
const MAX_DEPTH := 3
# cast animation (CASTFX; spell-schema.js normCastAnim)
const CAST_STYLES := ["thrust", "sweep", "overhead", "circle", "raise", "slam", "twirl", "push", "pull", "channel"]
const CAST_EASES := ["in", "out", "inout", "linear"]
const CAST_DURATION := {"thrust": 0.55, "sweep": 0.7, "overhead": 0.8, "circle": 1.0, "raise": 0.9, "slam": 0.8, "twirl": 0.9,
	"push": 0.6, "pull": 0.7, "channel": 1.4}
const CAST_LIMITS := {
	"arm": {"pitch": [-1.0, 1.6], "yaw": [-1.0, 1.0], "roll": [-1.0, 1.0]},
	"staff": {"pitch": [-1.2, 1.3], "yaw": [-0.8, 0.8], "roll": [-1.6, 1.6]},
	"body": {"lean": [-0.35, 0.4], "twist": [-0.5, 0.5]},
}
const CAST_MAX_KEYS := 6
const POWER_CAP := 230.0
const ENCHANT_HIT_CAP := 45.0
const ENCHANT_SWING_CAP := 28.0


# ---------------------------------------------------------------- small helpers (same as the JS)
static func _num(v, mn: float, mx: float, def):
	var n := NAN
	if v is float or v is int:
		n = float(v)
	elif v is String and (v as String).strip_edges().is_valid_float():
		n = (v as String).strip_edges().to_float()
	if is_nan(n) or is_inf(n):
		return def
	return clampf(n, mn, mx)


static func _int(v, mn: float, mx: float, def) -> int:
	return int(_round(float(_num(v, mn, mx, def))))


static func _pick(v, list: Array, def):
	return v if v is String and list.has(v) else def


static func _bool(v, def := false) -> bool:
	return v if v is bool else def


static func _hex(s: String) -> bool:
	for c in s:
		if not c in "0123456789abcdefABCDEF":
			return false
	return s != ""


static func _color(v, def):
	if v is String:
		var s := (v as String).strip_edges()
		if s.length() == 7 and s.begins_with("#") and _hex(s.substr(1)):
			return s.to_lower()
	return def


## Math.round of JavaScript (halves go up, also for negative numbers).
static func _round(x: float) -> float:
	return floorf(x + 0.5)


static func _r3(x) -> float:
	return floorf(float(x) * 1000.0 + 0.5) / 1000.0


## JavaScript truthiness.
static func _truthy(v) -> bool:
	if v == null:
		return false
	if v is bool:
		return v
	if v is float or v is int:
		return float(v) != 0.0 and not is_nan(float(v))
	if v is String:
		return v != ""
	return true


## Number(v) of JavaScript for the values JSON can hold (NaN when it is not a number).
static func _js_number(v) -> float:
	if v == null:
		return 0.0
	if v is bool:
		return 1.0 if v else 0.0
	if v is float or v is int:
		return float(v)
	if v is String:
		var t := (v as String).strip_edges()
		if t == "":
			return 0.0
		return t.to_float() if t.is_valid_float() else NAN
	return NAN


## String(n) of JavaScript for finite numbers.
static func _js_num_str(x: float) -> String:
	if x == floorf(x) and absf(x) < 1e15:
		return str(int(x))
	return str(x)


static func _str(v, mx: int, def: String) -> String:
	if v is String and (v as String).strip_edges() != "":
		return (v as String).strip_edges().left(mx)
	return def


static func _lower(v):
	return (v as String).to_lower() if v is String else v


# ---------------------------------------------------------------- looks
## Same as normVfx (spell-schema.js): the element look fields.
static func norm_vfx(v) -> Dictionary:
	var r: Dictionary = v if v is Dictionary else {}
	var out := {
		"intensity": _num(r.get("intensity"), 0.5, 2.0, 1.0),
		"trail": _pick(r.get("trail"), TRAILS, "auto"),
		"sky": _pick(r.get("sky"), SKIES, "none"),
		"sfx": _pick(r.get("sfx"), SFX, "auto"),
		"core": _pick(r.get("core"), CORES, "auto"),
		"impact": _pick(r.get("impact"), IMPACTS, "auto"),
		"density": _num(r.get("density"), 0.3, 2.0, 1.0),
		"trailLength": _num(r.get("trailLength"), 0.3, 3.0, 1.0),
		"glow": _num(r.get("glow"), 0.3, 2.0, 1.0),
	}
	var accent = _color(r.get("accent"), null)
	if accent != null:
		out["accent"] = accent
	var charge = _num(r.get("charge"), 0.0, 1.0, null)
	if charge != null:
		out["charge"] = charge
	return out


# ---------------------------------------------------------------- custom look (vfx-ext.js)
static func _xpick(v, list: Array, def):
	var s = (v as String).strip_edges().to_lower() if v is String else v
	return s if s is String and list.has(s) else def


## "c1" | "c2" | "c3" | "#rrggbb" (also "#rgb")
static func color_ref(v, def := "c1") -> String:
	if not (v is String):
		return def
	var s := (v as String).strip_edges().to_lower()
	if s == "c1" or s == "c2" or s == "c3":
		return s
	if s.length() == 7 and s.begins_with("#") and _hex(s.substr(1)):
		return s
	if s.length() == 4 and s.begins_with("#") and _hex(s.substr(1)):
		return "#" + s[1] + s[1] + s[2] + s[2] + s[3] + s[3]
	return def


static func _vec3(v, mn: float, mx: float, def: Array) -> Array:
	if not (v is Array):
		return def
	var out := []
	for i in 3:
		out.append(_r3(_num(v[i] if i < v.size() else null, mn, mx, def[i])))
	return out


static func norm_layer(l):
	if not (l is Dictionary):
		return null
	var kind = _xpick(l.get("kind"), PARTICLE_KINDS, null)
	if kind == null:
		return null
	var out := {"phase": _xpick(l.get("phase"), PHASES, "impact"), "kind": kind, "motion": _xpick(l.get("motion"), MOTIONS, "burst")}
	if l.has("rate") and not l.has("count"):
		out["rate"] = _round(_num(l.get("rate"), 1.0, 300.0, 30.0))
	else:
		out["count"] = _round(_num(l.get("count"), 1.0, 200.0, 24.0))
	var life = l.get("life")
	if life == null:
		life = l.get("lifetime")
	out["life"] = _r3(_num(life, 0.1, 4.0, 0.8))
	out["speed"] = _r3(_num(l.get("speed"), 0.0, 30.0, 3.0))
	out["spread"] = _r3(_num(l.get("spread"), 0.0, 1.0, 0.5))
	out["radius"] = _r3(_num(l.get("radius"), 0.0, 8.0, 0.3))
	var size = l.get("size")
	if size is float or size is int or size is String:
		size = [size, float(_num(size, 0.01, 4.0, 0.2)) * 0.5]
	if size is Array:
		out["size"] = [_r3(_num(size[0] if size.size() > 0 else null, 0.01, 4.0, 0.2)), _r3(_num(size[1] if size.size() > 1 else null, 0.0, 4.0, 0.1))]
	else:
		out["size"] = [0.2, 0.1]
	var cols = l.get("colors")
	if not (cols is Array):
		cols = [l.get("color")] if _truthy(l.get("color")) else ["c1", "c2"]
	var cl := []
	for i in mini(3, cols.size()):
		cl.append(color_ref(cols[i], "c1" if i == 0 else "c2"))
	out["colors"] = cl if not cl.is_empty() else ["c1"]
	out["alpha"] = _r3(_num(l.get("alpha"), 0.05, 1.0, 1.0))
	out["fade"] = _xpick(l.get("fade"), FADES, "linear")
	out["gravity"] = _r3(_num(l.get("gravity"), -20.0, 20.0, 0.0))
	out["drag"] = _r3(_num(l.get("drag"), 0.0, 10.0, 1.0))
	out["turbulence"] = _r3(_num(l.get("turbulence"), 0.0, 5.0, 0.0))
	out["spin"] = _r3(_num(l.get("spin"), -20.0, 20.0, 0.0))
	out["glow"] = _r3(_num(l.get("glow"), 0.0, 8.0, 1.5))
	out["blend"] = _xpick(l.get("blend"), BLENDS, "alpha" if ALPHA_KINDS.has(kind) else "add")
	out["orient"] = _xpick(l.get("orient"), ORIENTS, "auto")
	if l.has("duration"):
		out["duration"] = _r3(_num(l.get("duration"), 0.1, 15.0, 1.0))
	if _truthy(l.get("light")):
		var li: Dictionary = l.light if l.light is Dictionary else {}
		out["light"] = {"energy": _r3(_num(li.get("energy"), 0.2, 8.0, 2.0)), "range": _r3(_num(li.get("range"), 1.0, 20.0, 6.0))}
	return out


static func norm_part(p):
	if not (p is Dictionary):
		return null
	var prim = _xpick(p.get("prim"), PRIMS, null)
	if prim == null:
		return null
	var sc = p.get("scale")
	var out := {
		"prim": prim,
		"pos": _vec3(p.get("pos"), -3.0, 3.0, [0.0, 0.0, 0.0]),
		"rot": _vec3(p.get("rot"), -360.0, 360.0, [0.0, 0.0, 0.0]),
		"scale": _vec3(sc, 0.05, 4.0, [1.0, 1.0, 1.0]) if sc is Array else _r3(_num(sc, 0.05, 4.0, 1.0)),
		"color": color_ref(p.get("color"), "c1"),
		"material": _xpick(p.get("material"), PART_MATERIALS, "core"),
	}
	var sp = p.get("spin")
	if sp is Array:
		out["spin"] = _vec3(sp, -10.0, 10.0, [0.0, 0.0, 0.0])
	elif p.has("spin"):
		out["spin"] = _r3(_num(sp, -10.0, 10.0, 0.0))
	if p.has("pulse"):
		out["pulse"] = _r3(_num(p.get("pulse"), 0.0, 1.0, 0.0))
	return out


## Keeps the valid formulas of a surface (SpellShader's parser, same grammar as vfx-surface.js). null = none.
static func norm_surface(s):
	if s is String:
		s = {"color": s}   # a lone formula is the color
	if not (s is Dictionary):
		return null
	var out := {}
	var total := 0
	for slot in SURFACE_SLOTS:
		var src = s.get(slot)
		if (src is float or src is int) and is_finite(float(src)):
			src = _js_num_str(clampf(float(src), -SpellShader.MAX_NUM, SpellShader.MAX_NUM))
		if not (src is String) or (src as String).strip_edges() == "":
			continue
		src = (src as String).strip_edges()
		var r := SpellShader.parse(src)
		if r.has("error") or not int(r.ast.dim) in SpellShader.SLOTS[slot] or total + int(r.nodes) > SpellShader.MAX_NODES * 2:
			continue
		total += int(r.nodes)
		out[slot] = src
	return out if not out.is_empty() else null


## The custom-look fields (layers, surface, form) of a vfx object, cleaned.
static func norm_vfx_ext(v) -> Dictionary:
	var out := {}
	if not (v is Dictionary):
		return out
	if v.get("layers") is Array:
		var layers := []
		for l in (v.layers as Array).slice(0, MAX_LAYERS * 2):
			var n = norm_layer(l)
			if n != null and layers.size() < MAX_LAYERS:
				layers.append(n)
		if not layers.is_empty():
			out["layers"] = layers
	var surface = norm_surface(v.get("surface"))
	if surface != null:
		out["surface"] = surface
	if v.get("form") is Array:
		var form := []
		for p in (v.form as Array).slice(0, MAX_PARTS * 2):
			var n = norm_part(p)
			if n != null and form.size() < MAX_PARTS:
				form.append(n)
		if not form.is_empty():
			out["form"] = form
	return out


static var _ctl_re: RegEx
static var _ws_re: RegEx


## Spell "sound": short sound prompts. null when empty.
static func norm_sound(s):
	if not (s is Dictionary):
		return null
	if _ctl_re == null:
		_ctl_re = RegEx.create_from_string("[\\x{00}-\\x{1f}\\x{7f}<>{}]")
		_ws_re = RegEx.create_from_string("\\s+")
	var out := {}
	for k in SOUND_KINDS:
		if not (s.get(k) is String):
			continue
		var t := _ws_re.sub(_ctl_re.sub(s[k], " ", true), " ", true).strip_edges().left(160)
		if t.length() >= 3:
			out[k] = t
	return out if not out.is_empty() else null


## Same as normCastAnim (spell-schema.js): the optional cast animation. null when missing or bad.
static func norm_cast_anim(v):
	if not (v is Dictionary):
		return null
	var st = v.get("style")
	var style = _pick((st as String).strip_edges().to_lower() if st is String else st, CAST_STYLES, null)
	if style == null:
		return null
	var out := {"style": style, "duration": _r3(_num(v.get("duration"), 0.3, 1.5, CAST_DURATION[style]))}
	var keys := []
	var src_keys = v.get("keys")
	if src_keys is Array:
		for k in (src_keys as Array).slice(0, CAST_MAX_KEYS):
			if not (k is Dictionary):
				continue
			var t = _num(k.get("t"), 0.0, 1.0, null)
			if t == null:
				continue
			var key := {"t": _r3(t)}
			for g in CAST_LIMITS:
				var src = k.get(g)
				if not (src is Dictionary):
					src = {}
				var part := {}
				for f in CAST_LIMITS[g]:
					var lim: Array = CAST_LIMITS[g][f]
					part[f] = _r3(_num(src.get(f), lim[0], lim[1], 0.0))
				key[g] = part
			key["ease"] = _pick(k.get("ease"), CAST_EASES, "inout")
			# stable insertion by t (same order as the JS sort)
			var i := keys.size()
			while i > 0 and float(keys[i - 1].t) > float(key.t):
				i -= 1
			keys.insert(i, key)
	if not keys.is_empty():
		out["keys"] = keys
	return out


# ---------------------------------------------------------------- effects
static func norm_status(s):
	if not (s is Dictionary):
		return null
	var t = _pick(s.get("type"), STATUS_TYPES, null)
	if t == null:
		return null
	return {"type": t, "duration": _num(s.get("duration"), 0.3, 6.0, 2.0), "strength": _num(s.get("strength"), 0.1, 1.0, 0.5)}


static func norm_list(list, depth: int, colors: Array) -> Array:
	var out := []
	if not (list is Array) or depth > MAX_DEPTH:
		return out
	for e in (list as Array).slice(0, 6):
		var n = norm_effect(e, depth, colors)
		if n != null:
			out.append(n)
	return out


static func norm_effect(e, depth := 1, colors := ["#ffffff", "#ffffff"]):
	if not (e is Dictionary):
		return null
	var type = _pick(e.get("type"), EFFECT_TYPES, null)
	if type == null:
		return null
	var b := {
		"type": type,
		"color": _color(e.get("color"), colors[0]),
		"delay": _num(e.get("delay"), 0.0, 5.0, 0.0),
		"repeat": _int(e.get("repeat"), 1, 8, 1),
		"interval": _num(e.get("interval"), 0.05, 2.0, 0.25),
	}
	var sty = _pick(_lower(e.get("style")), ELEMENTS, null)
	if sty != null:
		b["style"] = sty
	var core: String = _pick(e.get("core"), CORES, "auto")
	if core != "auto":
		b["core"] = core
	var imp: String = _pick(e.get("impact"), IMPACTS, "auto")
	if imp != "auto":
		b["impact"] = imp
	if e.get("vfx") is Dictionary:
		var x := norm_vfx_ext(e.vfx)
		if not x.is_empty():
			b["vfx"] = x
	var st = norm_status(e.get("status"))
	var cnt = e.get("count")
	var many: bool = _js_number(cnt) > 1.0
	match type:
		"projectile":
			b.merge({
				"count": _int(cnt, 1, 24, 1), "spread": _num(e.get("spread"), 0.0, 360.0, 20.0 if many else 0.0),
				"speed": _num(e.get("speed"), 3.0, 90.0, 30.0), "size": _num(e.get("size"), 0.1, 3.0, 0.4),
				"damage": _num(e.get("damage"), 0.0, 60.0, 12.0), "gravity": _num(e.get("gravity"), -1.0, 3.0, 0.0),
				"homing": _num(e.get("homing"), 0.0, 1.0, 0.0), "bounces": _int(e.get("bounces"), 0, 6, 0),
				"pierce": _bool(e.get("pierce")), "lifetime": _num(e.get("lifetime"), 0.3, 10.0, 3.0),
				"knockback": _num(e.get("knockback"), -30.0, 40.0, 3.0), "path": _pick(e.get("path"), PATHS, "straight"),
				"shape": _pick(e.get("shape"), SHAPES, "orb"), "trail": _bool(e.get("trail"), true), "status": st,
				"onHit": norm_list(e.get("onHit"), depth + 1, colors), "onExpire": norm_list(e.get("onExpire"), depth + 1, colors),
			})
		"beam":
			b.merge({
				"duration": _num(e.get("duration"), 0.1, 5.0, 1.5), "range": _num(e.get("range"), 4.0, 70.0, 30.0),
				"width": _num(e.get("width"), 0.05, 2.5, 0.3), "dps": _num(e.get("dps"), 0.0, 90.0, 30.0),
				"knockback": _num(e.get("knockback"), -20.0, 20.0, 0.0), "status": st,
			})
		"explosion":
			b.merge({
				"at": _pick(e.get("at"), AT_VALUES, "aim"), "radius": _num(e.get("radius"), 0.5, 14.0, 4.0),
				"damage": _num(e.get("damage"), 0.0, 80.0, 20.0), "knockback": _num(e.get("knockback"), -40.0, 50.0, 10.0), "status": st,
			})
		"zone":
			b.merge({
				"at": _pick(e.get("at"), AT_VALUES, "aim"), "radius": _num(e.get("radius"), 1.0, 12.0, 4.0),
				"duration": _num(e.get("duration"), 0.5, 14.0, 5.0), "dps": _num(e.get("dps"), 0.0, 35.0, 8.0),
				"heal": _num(e.get("heal"), 0.0, 25.0, 0.0), "pull": _num(e.get("pull"), -40.0, 40.0, 0.0),
				"lift": _num(e.get("lift"), 0.0, 20.0, 0.0), "status": st,
			})
		"chain":
			b.merge({
				"jumps": _int(e.get("jumps"), 1, 8, 3), "range": _num(e.get("range"), 3.0, 25.0, 10.0),
				"damage": _num(e.get("damage"), 0.0, 45.0, 15.0), "status": st, "onHit": norm_list(e.get("onHit"), depth + 1, colors),
			})
		"rain":
			b.merge({
				"at": _pick(e.get("at"), AT_VALUES, "aim"), "count": _int(cnt, 1, 40, 12), "radius": _num(e.get("radius"), 1.0, 14.0, 5.0),
				"duration": _num(e.get("duration"), 0.1, 6.0, 2.0), "damage": _num(e.get("damage"), 0.0, 40.0, 8.0),
				"size": _num(e.get("size"), 0.1, 3.0, 0.5), "speed": _num(e.get("speed"), 5.0, 80.0, 30.0),
				"shape": _pick(e.get("shape"), SHAPES, "shard"), "status": st, "onHit": norm_list(e.get("onHit"), depth + 1, colors),
			})
		"wall":
			b.merge({
				"at": _pick(e.get("at"), AT_VALUES, "aim"), "shape": _pick(e.get("shape"), WALL_SHAPES, "line"),
				"length": _num(e.get("length"), 1.0, 22.0, 8.0), "height": _num(e.get("height"), 0.5, 9.0, 3.0),
				"thickness": _num(e.get("thickness"), 0.2, 3.0, 0.8), "duration": _num(e.get("duration"), 1.0, 16.0, 6.0),
				"hp": _num(e.get("hp"), 10.0, 300.0, 80.0), "dps": _num(e.get("dps"), 0.0, 30.0, 0.0), "status": st,
			})
		"summon":
			var kind: String = _pick(e.get("kind"), SUMMON_KINDS, "turret")
			if kind == "creature":
				b.merge({
					"kind": kind, "at": _pick(e.get("at"), AT_VALUES, "aim"), "creature": _pick(_lower(e.get("creature")), CREATURES, "skeleton"),
					"count": _int(cnt, 1, 6, 2), "duration": _num(e.get("duration"), 5.0, 60.0, 20.0), "level": _num(e.get("level"), 0.5, 2.0, 1.0),
				}, true)
				var cost := float(b.count) * float(b.level) * float(b.duration)
				if cost > CREATURE_BUDGET:
					b.duration = _round(maxf(5.0, CREATURE_BUDGET / (float(b.count) * float(b.level))) * 10.0) / 10.0
				return b
			b.merge({
				"kind": kind, "at": _pick(e.get("at"), AT_VALUES, "self" if kind == "orbiter" else "aim"),
				"count": _int(cnt, 1, 8, 3 if kind == "orbiter" else 1), "duration": _num(e.get("duration"), 1.0, 20.0, 8.0),
				"interval": _num(e.get("interval"), 0.2, 4.0, 1.0), "damage": _num(e.get("damage"), 0.0, 30.0, 8.0),
				"size": _num(e.get("size"), 0.15, 2.0, 0.4), "status": st, "fire": norm_list(e.get("fire"), depth + 1, colors),
			}, true)
		"heal":
			b.merge({"amount": _num(e.get("amount"), 1.0, 60.0, 20.0), "duration": _num(e.get("duration"), 0.0, 8.0, 0.0)})
		"shield":
			b.merge({"amount": _num(e.get("amount"), 5.0, 80.0, 30.0), "duration": _num(e.get("duration"), 1.0, 12.0, 5.0), "reflect": _bool(e.get("reflect"))})
		"blink":
			b.merge({"distance": _num(e.get("distance"), 2.0, 30.0, 10.0), "direction": _pick(e.get("direction"), BLINK_DIRS, "forward")})
		"buff":
			b.merge({"stat": _pick(e.get("stat"), BUFF_STATS, "speed"), "amount": _num(e.get("amount"), 0.1, 1.5, 0.5), "duration": _num(e.get("duration"), 1.0, 15.0, 6.0)})
		"light":
			b.merge({
				"at": _pick(e.get("at"), LIGHT_AT, "aim"), "kind": _pick(e.get("kind"), LIGHT_KINDS, "orb"),
				"radius": _num(e.get("radius"), 2.0, 40.0, 10.0), "energy": _num(e.get("energy"), 0.2, 8.0, 2.0),
				"duration": _num(e.get("duration"), 1.0, 120.0, 20.0), "flicker": _num(e.get("flicker"), 0.0, 1.0, 0.2),
				"pulse": _num(e.get("pulse"), 0.0, 2.0, 0.0), "shadows": _bool(e.get("shadows")), "blind": _num(e.get("blind"), 0.0, 1.0, 0.0),
			}, true)
		"barrier":
			var shape: String = _pick(e.get("shape"), BARRIER_SHAPES, "dome")
			b.merge({
				"shape": shape, "at": _pick(e.get("at"), BARRIER_AT, "aim" if shape == "ward" else "self"),
				"radius": _num(e.get("radius"), 1.5, 10.0, 1.6 if shape == "bubble" else 4.0), "length": _num(e.get("length"), 2.0, 20.0, 8.0),
				"duration": _num(e.get("duration"), 2.0, 20.0, 8.0), "hp": _num(e.get("hp"), 20.0, 400.0, 120.0),
				"blocks": _pick(e.get("blocks"), BLOCKS, "enemy"), "absorb": _bool(e.get("absorb")),
			})
		"support":
			var kind: String = _pick(e.get("kind"), SUPPORT_KINDS, "heal")
			b.merge({
				"kind": kind, "target": _pick(e.get("target"), SUPPORT_TARGETS, "allies" if kind == "aura" or kind == "revive" else "self"),
				"radius": _num(e.get("radius"), 2.0, 15.0, 8.0), "amount": _num(e.get("amount"), 1.0, 60.0, 25.0),
				"duration": _num(e.get("duration"), 0.0, 20.0, {"haste": 6.0, "aura": 8.0}.get(kind, 0.0)),
			})
			if kind == "aura":
				b["stat"] = _pick(e.get("stat"), BUFF_STATS, "regen")
		"illusion":
			var kind: String = _pick(e.get("kind"), ILLUSION_KINDS, "decoy")
			var ic: Array = ILLUSION_COUNT[kind]
			b.merge({"kind": kind, "count": _int(cnt, ic[0], ic[1], ic[2]), "duration": _num(e.get("duration"), 2.0, 20.0, 8.0)})
			if kind == "fakewall":
				b["at"] = _pick(e.get("at"), AT_VALUES, "aim")
				b["length"] = _num(e.get("length"), 2.0, 16.0, 8.0)
		"grab":
			var mode: String = _pick(e.get("mode"), GRAB_MODES, "pull")
			b.merge({"target": _pick(e.get("target"), GRAB_TARGETS, "auto"), "mode": mode, "range": _num(e.get("range"), 4.0, 30.0, 20.0),
				"duration": _num(e.get("duration"), 0.5, 4.0, 2.0), "force": _num(e.get("force"), 0.0, 40.0, GRAB_FORCE[mode]),
				"strength": _num(e.get("strength"), 0.1, 1.0, 0.6)})
		"morph":
			var parts := []
			var src = e.get("parts")
			for p in ((src as Array).slice(0, 8) if src is Array else [src]):
				var v = _xpick(p, MORPH_PARTS, null)
				if v != null and not parts.has(v) and parts.size() < 3:
					parts.append(v)
			b.merge({"parts": parts if not parts.is_empty() else ["wings"], "duration": _num(e.get("duration"), 5.0, 60.0, 20.0),
				"material": _pick(e.get("material"), PART_MATERIALS, "solid")})
	return b


# ---------------------------------------------------------------- power, mana, cooldown
static func status_power(s) -> float:
	if not (s is Dictionary):
		return 0.0
	var w: float = {"burn": 6, "poison": 6, "freeze": 9, "stun": 10, "slow": 4, "levitate": 6, "blind": 5, "shrink": 5, "weaken": 5}.get(s.type, 4)
	return w * float(s.duration) * (0.5 + float(s.strength))


static func list_power(list) -> float:
	var p := 0.0
	if list is Array:
		for e in list:
			p += effect_power(e)
	return p


static func effect_power(e: Dictionary) -> float:
	var p := 0.0
	var g := func(k: String) -> float: return float(e.get(k, 0.0))
	match e.type:
		"projectile":
			p = g.call("count") * (g.call("damage") + status_power(e.status) * 0.6) * (1.4 if e.pierce else 1.0) * (1.0 + g.call("homing") * 0.5) * (1.0 + g.call("bounces") * 0.15)
			p += g.call("count") * (list_power(e.onHit) * 0.7 + list_power(e.onExpire) * 0.5)
		"beam":
			p = g.call("dps") * g.call("duration") * 0.8 + status_power(e.status)
		"explosion":
			p = g.call("damage") * (1.0 + g.call("radius") / 7.0) + status_power(e.status) + absf(g.call("knockback")) * 0.2
		"zone":
			p = (g.call("dps") * g.call("duration") * (0.5 + g.call("radius") / 8.0)) * 0.6 + g.call("heal") * g.call("duration") * 0.7 + absf(g.call("pull")) * 0.3 + status_power(e.status)
		"chain":
			p = g.call("damage") * (1.0 + g.call("jumps") * 0.5) + status_power(e.status) + list_power(e.onHit) * g.call("jumps") * 0.5
		"rain":
			p = g.call("count") * (g.call("damage") * 0.55 + status_power(e.status) * 0.2 + list_power(e.onHit) * 0.4)
		"wall":
			p = 6.0 + g.call("length") * g.call("height") * 0.25 + g.call("dps") * g.call("duration") * 0.3
		"summon":
			if e.kind == "creature":
				p = g.call("count") * g.call("level") * g.call("duration") * 0.7 * float(CREATURE_WEIGHT.get(e.creature, 1.0))
			elif e.kind == "turret":
				p = g.call("count") * (g.call("duration") / g.call("interval")) * maxf(4.0, list_power(e.fire)) * 0.35
			else:
				p = g.call("count") * g.call("damage") * g.call("duration") * 0.25
		"heal":
			p = g.call("amount") * 0.9
		"shield":
			p = g.call("amount") * 0.5 * (1.6 if e.reflect else 1.0)
		"blink":
			p = 6.0 + g.call("distance") * 0.3
		"buff":
			p = 6.0 + g.call("amount") * g.call("duration") * 2.0
		"light":
			p = 3.0 + g.call("radius") * 0.1 + g.call("duration") * 0.04 + g.call("blind") * 14.0
		"barrier":
			p = 6.0 + g.call("hp") * 0.12 + g.call("duration") * 0.6 + (g.call("length") * 0.5 if e.shape == "ward" else g.call("radius")) \
				* (0.8 if e.blocks == "all" else 1.0) + (14.0 if e.absorb else 0.0)
		"support":
			var many := 1.3 if e.target == "allies" else 1.0
			match e.kind:
				"heal": p = g.call("amount") * 0.9 * many
				"haste": p = (6.0 + g.call("amount") * g.call("duration") * 0.04) * many
				"mana": p = g.call("amount") * 0.6 * many
				"cleanse": p = 8.0 * many
				"revive": p = 30.0 + g.call("amount") * 0.3
				"aura": p = 8.0 + g.call("amount") * g.call("duration") * 0.05
		"illusion":
			match e.kind:
				"decoy": p = 8.0 + g.call("count") * g.call("duration") * 0.8
				"mirror": p = 12.0 + g.call("count") * g.call("duration") * 1.5
				"invisible": p = 10.0 + g.call("duration") * 2.0
				"army": p = 10.0 + g.call("count") * g.call("duration") * 0.35
				"fakewall": p = 5.0 + float(e.get("length", 8.0)) * g.call("duration") * 0.08
		"grab":
			p = 10.0 + g.call("range") * 0.4 + g.call("strength") * 16.0
			if e.mode == "hold":
				p += g.call("duration") * 4.0 + g.call("force") * 0.4
			elif e.mode == "throw":
				p += 8.0 + g.call("force") * 0.7
		"morph":
			var w := 0.0
			for k in e.parts:
				w += 1.2 if k == "wings" or k == "scorpion_tail" else 1.0
			p = 10.0 + w * g.call("duration") * 0.3
	return p * g.call("repeat")


static func scale_damage(list: Array, f: float) -> void:
	for e in list:
		for k in ["damage", "dps"]:
			if e.has(k) and (e[k] is float or e[k] is int):
				e[k] = _round(float(e[k]) * f * 10.0) / 10.0
		for k in ["onHit", "onExpire", "fire"]:
			if e.get(k) is Array:
				scale_damage(e[k], f)


## Same as grabCooldown (spell-schema.js): a grab sets a floor on the spell's cooldown.
static func grab_cooldown(list) -> float:
	var cd := 0.0
	if not (list is Array):
		return cd
	for e in list:
		if e.type == "grab":
			cd = maxf(cd, 1.5 + float(e.strength) * 2.0 + (1.5 if e.mode == "throw" else (1.0 if e.mode == "hold" else 0.0)))
		for k in ["onHit", "onExpire", "fire"]:
			if e.get(k) is Array:
				cd = maxf(cd, grab_cooldown(e[k]))
	return cd


## Same as noGrab: weapon enchantments lose their grabs.
static func _no_grab(list: Array) -> Array:
	var out := list.filter(func(e) -> bool: return e.type != "grab")
	for e in out:
		for k in ["onHit", "onExpire", "fire"]:
			if e.get(k) is Array:
				e[k] = _no_grab(e[k])
	return out


static func _colors(r: Dictionary, element: String) -> Array:
	var def: Array = ELEMENT_COLORS[element]
	var c = r.get("colors")
	var a = c[0] if c is Array and c.size() > 0 else null
	var b = c[1] if c is Array and c.size() > 1 else null
	return [_color(a, def[0]), _color(b, def[1])]


static func normalize_spell(raw) -> Dictionary:
	var r: Dictionary = raw if raw is Dictionary else {}
	var element: String = _pick(_lower(r.get("element")), ELEMENTS, "arcane")
	var colors := _colors(r, element)
	var effects := norm_list(r.get("effects"), 1, colors)
	if effects.is_empty():
		effects = [norm_effect({"type": "projectile", "damage": 12, "speed": 35, "color": colors[0]}, 1, colors)]
	var power := list_power(effects)
	if power > POWER_CAP:
		scale_damage(effects, POWER_CAP / power)
		power = list_power(effects)
	var computed := _round(8.0 + power * 0.38)
	var asked: float = _num(r.get("manaCost"), 5.0, 100.0, computed)
	var mana := _round(minf(100.0, maxf(5.0, maxf(computed, asked * 0.8))))
	var cd := _round(minf(15.0, maxf(maxf(maxf(0.35, float(_num(r.get("cooldown"), 0.3, 15.0, 0.0))), 0.3 + power / 70.0), grab_cooldown(effects))) * 10.0) / 10.0
	var vfx := norm_vfx(r.get("vfx"))
	vfx.merge(norm_vfx_ext(r.get("vfx")), true)
	var spell := {
		"name": _str(r.get("name"), 40, "Nameless Weave"),
		"meaning": _str(r.get("meaning"), 32, ""),
		"flavor": _str(r.get("flavor"), 140, ""),
		"incantation": _str(r.get("incantation"), 200, ""),
		"element": element,
		"colors": colors,
		"vfx": vfx,
		"manaCost": mana,
		"cooldown": cd,
		"power": _round(power),
		"effects": effects,
	}
	var sound = norm_sound(r.get("sound"))
	if sound != null:
		spell["sound"] = sound
	var cast_anim = norm_cast_anim(r.get("cast_anim"))
	if cast_anim != null:
		spell["cast_anim"] = cast_anim
	return spell


static func _cap_statuses(list: Array) -> void:
	for e in list:
		if e.get("status") is Dictionary:
			e.status.duration = minf(float(e.status.duration), 0.7 if e.status.type in ["freeze", "stun"] else 2.5)
		for k in ["onHit", "onExpire", "fire"]:
			if e.get(k) is Array:
				_cap_statuses(e[k])


static func normalize_enchant(raw) -> Dictionary:
	var r: Dictionary = raw if raw is Dictionary else {}
	var element: String = _pick(_lower(r.get("element")), ELEMENTS, "arcane")
	var colors := _colors(r, element)
	var on_hit := _no_grab(norm_list(r.get("onHit"), 2, colors)).slice(0, 3)
	var on_swing := _no_grab(norm_list(r.get("onSwing"), 2, colors)).slice(0, 2)
	if on_hit.is_empty() and on_swing.is_empty():
		on_hit = [norm_effect({"type": "explosion", "radius": 1.5, "damage": 6, "knockback": 4}, 2, colors)]
	_cap_statuses(on_hit)
	_cap_statuses(on_swing)
	for e in on_swing:
		if e.type == "projectile":
			e.count = mini(int(e.count), 7)
	var hit_p := list_power(on_hit)
	if hit_p > ENCHANT_HIT_CAP:
		scale_damage(on_hit, ENCHANT_HIT_CAP / hit_p)
		hit_p = list_power(on_hit)
	var swing_p := list_power(on_swing)
	if swing_p > ENCHANT_SWING_CAP:
		scale_damage(on_swing, ENCHANT_SWING_CAP / swing_p)
		swing_p = list_power(on_swing)
	var passive = null
	var pv = r.get("passive")
	if pv is Dictionary and BUFF_STATS.has(pv.get("stat")):
		passive = {"stat": pv.stat, "amount": _num(pv.get("amount"), 0.05, 0.4, 0.15)}
	return {
		"kind": "enchant",
		"name": _str(r.get("name"), 40, "Strange Enchantment"),
		"meaning": _str(r.get("meaning"), 32, ""),
		"flavor": _str(r.get("flavor"), 140, ""),
		"incantation": _str(r.get("incantation"), 200, ""),
		"element": element,
		"colors": colors,
		"vfx": norm_vfx(r.get("vfx")),
		"bonusDamage": _round(float(_num(r.get("bonusDamage"), 0.0, 15.0, 4.0))),
		"onHit": on_hit,
		"onSwing": on_swing,
		"swingMana": _round(minf(25.0, 2.0 + swing_p * 0.35)) if not on_swing.is_empty() else 0.0,
		"passive": passive,
		"power": _round(hit_p + swing_p),
	}
