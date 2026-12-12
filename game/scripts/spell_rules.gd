extends RefCounted
## GDScript port of public/js/spell-schema.js (normalizeSpell and normalizeEnchant).
## The host of a network game cleans every spell that comes from another computer.
## First choice: the host's own spell server (POST /api/validate) runs the real
## spell-schema.js. This file is the fallback when that server does not answer, so keep it
## in step with spell-schema.js. Unknown `vfx` fields (new looks added later) are kept but
## clamped to a safe range: numbers 0 to 2, strings 24 characters.
## Used with preload (no class_name): const Rules := preload("res://scripts/spell_rules.gd")

const EFFECT_TYPES := ["projectile", "beam", "explosion", "zone", "chain", "rain", "wall", "summon", "heal", "shield", "blink", "buff"]
const STATUS_TYPES := ["burn", "poison", "freeze", "slow", "stun", "levitate", "blind", "shrink", "weaken"]
const SHAPES := ["orb", "shard", "spear", "ring", "cube", "star", "disc", "crescent", "bird", "meteor", "blade", "bolt", "skull"]
const PATHS := ["straight", "wave", "spiral", "zigzag", "boomerang"]
const BUFF_STATS := ["speed", "jump", "damage", "regen", "manaRegen", "lifesteal"]
const SUMMON_KINDS := ["turret", "orbiter"]
const BLINK_DIRS := ["forward", "back", "up", "aim", "random"]
const WALL_SHAPES := ["line", "ring"]
const AT_VALUES := ["self", "aim"]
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
	return int(roundf(float(_num(v, mn, mx, def))))


static func _pick(v, list: Array, def):
	return v if v is String and list.has(v) else def


static func _bool(v, def := false) -> bool:
	return v if v is bool else def


static func _color(v, def: String) -> String:
	if v is String:
		var s := (v as String).strip_edges()
		if s.length() == 7 and s.begins_with("#") and s.substr(1).is_valid_hex_number():
			return s.to_lower()
	return def


static func _str(v, mx: int, def: String) -> String:
	if v is String and (v as String).strip_edges() != "":
		return (v as String).strip_edges().left(mx)
	return def


static func _lower(v):
	return (v as String).to_lower() if v is String else v


# ---------------------------------------------------------------- looks
## Known fields like spell-schema.js; anything else: numbers 0..2, short strings, booleans.
static func norm_vfx(v) -> Dictionary:
	var r: Dictionary = v if v is Dictionary else {}
	var out := {
		"intensity": _num(r.get("intensity"), 0.5, 2.0, 1.0),
		"trail": _pick(r.get("trail"), TRAILS, "auto"),
		"sky": _pick(r.get("sky"), SKIES, "none"),
		"sfx": _pick(r.get("sfx"), SFX, "auto"),
	}
	var extra := 0
	for k in r:
		if not (k is String) or out.has(k) or extra >= 16 or (k as String).length() > 24:
			continue
		var x = r[k]
		if x is float or x is int:
			out[k] = _num(x, 0.0, 2.0, 0.0)
		elif x is bool:
			out[k] = x
		elif x is String:
			out[k] = (x as String).strip_edges().left(24)
		else:
			continue
		extra += 1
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
	var st = norm_status(e.get("status"))
	var cnt = e.get("count")
	var many: bool = (cnt is float or cnt is int) and float(cnt) > 1.0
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
			if e.kind == "turret":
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
	return p * g.call("repeat")


static func scale_damage(list: Array, f: float) -> void:
	for e in list:
		for k in ["damage", "dps"]:
			if e.has(k) and (e[k] is float or e[k] is int):
				e[k] = roundf(float(e[k]) * f * 10.0) / 10.0
		for k in ["onHit", "onExpire", "fire"]:
			if e.get(k) is Array:
				scale_damage(e[k], f)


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
	var computed := roundf(8.0 + power * 0.38)
	var asked: float = _num(r.get("manaCost"), 5.0, 100.0, computed)
	var mana := roundf(minf(100.0, maxf(5.0, maxf(computed, asked * 0.8))))
	var cd := roundf(minf(15.0, maxf(maxf(0.35, float(_num(r.get("cooldown"), 0.3, 15.0, 0.0))), 0.3 + power / 70.0)) * 10.0) / 10.0
	return {
		"name": _str(r.get("name"), 40, "Nameless Weave"),
		"flavor": _str(r.get("flavor"), 140, ""),
		"incantation": _str(r.get("incantation"), 200, ""),
		"element": element,
		"colors": colors,
		"vfx": norm_vfx(r.get("vfx")),
		"manaCost": mana,
		"cooldown": cd,
		"power": roundf(power),
		"effects": effects,
	}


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
	var on_hit := norm_list(r.get("onHit"), 2, colors).slice(0, 3)
	var on_swing := norm_list(r.get("onSwing"), 2, colors).slice(0, 2)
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
		"flavor": _str(r.get("flavor"), 140, ""),
		"incantation": _str(r.get("incantation"), 200, ""),
		"element": element,
		"colors": colors,
		"vfx": norm_vfx(r.get("vfx")),
		"bonusDamage": roundf(float(_num(r.get("bonusDamage"), 0.0, 15.0, 4.0))),
		"onHit": on_hit,
		"onSwing": on_swing,
		"swingMana": roundf(minf(25.0, 2.0 + swing_p * 0.35)) if not on_swing.is_empty() else 0.0,
		"passive": passive,
		"power": roundf(hit_p + swing_p),
	}
