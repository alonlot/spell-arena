class_name CastAnim
extends RefCounted
## The cast animation of a spell ("cast_anim" in the spell JSON, designed by the spell forge):
## {style, duration, keys [{t, arm {pitch,yaw,roll}, staff {pitch,yaw,roll}, body {lean,twist}, ease}]}.
## Every style has a hand-made base curve here; the spell's keys replace the base keys near their time
## (a style alone is enough). Spells without one (old books, presets) get a style from their element and kind.
## It is only a visual: the spell still leaves when spells.gd releases it. The curve is timed around that
## moment: the part before the style's release point is stretched over the spell's charge time (or skipped
## for an instant cast) and the follow-through plays after it.
##
## Angles (radians) are offsets from the caster's casting pose:
##   arm.pitch + raises the casting arm, arm.yaw + swings it across the body, arm.roll turns it;
##   staff.pitch + tips the staff's tip toward the target, staff.yaw + tips it to the caster's left, staff.roll spins it;
##   body.lean + leans forward, body.twist + brings the casting shoulder forward.
## Played on the first-person arms (apply_fp, called by Player._view) and on skinned bodies (CastPose,
## a SkeletonModifier3D after the rig's own RigMod): the local player's body, joined players, NPC wizards.
##
##   CastAnim.on_cast(caster, spell, windup)   # spells.gd (windup = seconds until the release, 0 = now)
##   CastAnim.play_of(caster) -> Play or null

const Rules := preload("res://scripts/spell_rules.gd")

## Where in the curve (0..1) the spell leaves.
const RELEASE := {"thrust": 0.45, "sweep": 0.5, "overhead": 0.5, "circle": 0.65, "raise": 0.55, "slam": 0.55, "twirl": 0.6,
	"push": 0.45, "pull": 0.5, "channel": 0.4}
## The book (off) hand follows the casting arm this much in first person (push and pull use both hands).
const BOOK_FOLLOW := {"push": 0.9, "pull": 0.85, "channel": 0.6, "raise": 0.45, "circle": 0.35}
## Base curves: [t, [arm pitch, yaw, roll], [staff pitch, yaw, roll], [lean, twist], ease into this key].
const BASE := {
	"thrust": [
		[0.3, [0.2, -0.05, 0.0], [-0.55, 0.0, 0.0], [-0.1, -0.18], "inout"],
		[0.45, [0.05, 0.05, 0.0], [0.95, 0.0, 0.0], [0.2, 0.22], "out"],
		[0.7, [0.0, 0.02, 0.0], [0.45, 0.0, 0.0], [0.08, 0.08], "inout"]],
	"sweep": [
		[0.3, [0.25, -0.9, 0.3], [0.15, -0.5, 0.0], [0.0, -0.38], "inout"],
		[0.5, [0.1, 0.15, 0.0], [0.55, 0.25, 0.0], [0.1, 0.15], "out"],
		[0.72, [0.05, 0.85, -0.25], [0.25, 0.55, 0.0], [0.05, 0.38], "out"]],
	"overhead": [
		[0.35, [1.45, 0.1, 0.0], [-1.05, 0.0, 0.0], [-0.2, -0.1], "inout"],
		[0.5, [0.3, 0.0, 0.0], [1.15, 0.0, 0.0], [0.28, 0.12], "in"],
		[0.75, [-0.1, 0.0, 0.0], [0.6, 0.0, 0.0], [0.12, 0.05], "out"]],
	"circle": [
		[0.13, [0.35, -0.5, 0.0], [0.0, -0.35, 0.25], [0.0, -0.15], "inout"],
		[0.28, [0.8, 0.0, 0.0], [-0.25, 0.0, 0.5], [-0.08, 0.0], "linear"],
		[0.43, [0.35, 0.5, 0.0], [0.0, 0.35, 0.25], [0.0, 0.15], "linear"],
		[0.55, [-0.1, 0.0, 0.0], [0.2, 0.0, 0.0], [0.05, 0.0], "linear"],
		[0.65, [0.2, 0.0, 0.0], [0.85, 0.0, 0.0], [0.18, 0.1], "out"],
		[0.85, [0.08, 0.0, 0.0], [0.4, 0.0, 0.0], [0.06, 0.04], "inout"]],
	"raise": [
		[0.4, [1.3, 0.0, 0.0], [-0.25, 0.0, 0.0], [-0.15, 0.0], "inout"],
		[0.55, [1.55, 0.05, 0.0], [-0.1, 0.0, 0.2], [-0.22, 0.0], "out"],
		[0.8, [0.85, 0.0, 0.0], [0.1, 0.0, 0.0], [-0.06, 0.0], "inout"]],
	"slam": [
		[0.35, [1.35, 0.1, 0.0], [-0.8, 0.0, 0.0], [-0.2, -0.05], "inout"],
		[0.55, [-0.75, 0.0, 0.0], [1.2, 0.0, 0.0], [0.38, 0.05], "in"],
		[0.8, [-0.5, 0.0, 0.0], [0.9, 0.0, 0.0], [0.26, 0.0], "out"]],
	"twirl": [
		[0.25, [0.35, -0.25, 0.0], [0.0, 0.0, 0.0], [-0.05, -0.15], "inout"],
		[0.45, [0.55, 0.2, 0.0], [-0.2, 0.0, 0.0], [-0.05, 0.12], "inout"],
		[0.6, [0.15, 0.0, 0.0], [0.8, 0.0, 0.0], [0.15, 0.1], "out"],
		[0.82, [0.05, 0.0, 0.0], [0.35, 0.0, 0.0], [0.05, 0.0], "inout"]],
	"push": [
		[0.3, [0.1, 0.1, 0.0], [-0.4, 0.0, 0.0], [-0.12, 0.0], "inout"],
		[0.45, [0.0, 0.15, 0.0], [0.6, 0.0, 0.0], [0.3, 0.05], "out"],
		[0.75, [0.0, 0.1, 0.0], [0.3, 0.0, 0.0], [0.14, 0.0], "inout"]],
	"pull": [
		[0.3, [0.2, 0.0, 0.0], [0.85, 0.0, 0.0], [0.28, 0.1], "out"],
		[0.5, [-0.1, 0.0, 0.0], [-0.5, 0.0, 0.0], [-0.22, -0.1], "in"],
		[0.75, [0.0, 0.0, 0.0], [-0.2, 0.0, 0.0], [-0.08, 0.0], "inout"]],
	"channel": [
		[0.3, [0.25, 0.0, 0.0], [0.3, 0.0, 0.0], [-0.05, 0.0], "inout"],
		[0.4, [0.15, 0.0, 0.0], [0.75, 0.0, 0.0], [0.12, 0.05], "out"],
		[0.55, [0.18, 0.03, 0.0], [0.82, 0.05, 0.1], [0.14, 0.05], "inout"],
		[0.7, [0.13, -0.03, 0.0], [0.72, -0.05, -0.1], [0.13, 0.04], "inout"],
		[0.85, [0.15, 0.0, 0.0], [0.7, 0.0, 0.0], [0.1, 0.03], "inout"]],
}
## Seconds a fresh pose takes to blend in when a cast starts at its release (an instant spell).
const BLEND_IN := 0.07
## A custom key replaces base keys this close to it.
const MERGE := 0.07

static var _plays := {}      # caster instance id -> Play


## One playing cast animation.
class Play:
	extends RefCounted
	var style := "thrust"
	var keys: Array = []     # [{t, arm: Vector3, staff: Vector3, body: Vector2, ease}], t 0..1, rest at both ends
	var duration := 0.6      # seconds of the whole curve at its own speed
	var rel := 0.5           # release point in the curve
	var start := 0.0         # clock at the start
	var wind := 0.0          # seconds from the start to the release
	var spell_name := ""
	var spin := 0.0          # twirl: full turns of the staff by the release

	## Seconds since the start.
	func age() -> float:
		return CastAnim.now() - start

	func release_at() -> float:
		return start + wind

	func total() -> float:
		return wind + (1.0 - rel) * duration

	func done() -> bool:
		return age() >= total()

	## Position in the curve (0..1) at age a.
	func u_at(a: float) -> float:
		if a < wind:
			return rel * clampf(a / maxf(wind, 0.001), 0.0, 1.0)
		return minf(1.0, rel + (a - wind) / maxf((1.0 - rel) * duration, 0.001) * (1.0 - rel))

	## {arm: Vector3, staff: Vector3, body: Vector2, u, w} now (or at age a).
	func pose(a := -1.0) -> Dictionary:
		if a < 0.0:
			a = age()
		var u := u_at(a)
		var s := CastAnim.sample(keys, u)
		var w := 1.0
		if wind <= 0.0:
			w = smoothstep(0.0, CastAnim.BLEND_IN, a)
		if spin != 0.0:
			# a twirl: the staff turns in front of the caster (a whole number of turns by the release)
			var st: Vector3 = s.staff
			st.y += TAU * spin * smoothstep(0.08, rel, u)
			s.staff = st
		s.u = u
		s.w = w
		return s


## The clock (the game's physics time, so the release lines up with spells.gd's charge).
static func now() -> float:
	if Game.I:
		return Game.I.time
	return Time.get_ticks_msec() / 1000.0


# ---------------------------------------------------------------- the data
## A fitting style for a spell without one (same as castStyleFor in spell-schema.js).
static func style_for(spell: Dictionary) -> String:
	var effects = spell.get("effects")
	var e: Dictionary = effects[0] if effects is Array and not effects.is_empty() and effects[0] is Dictionary else {}
	var el := String(spell.get("element", "")).to_lower() if spell.get("element") is String else ""
	match String(e.get("type", "")):
		"projectile":
			if el == "fire" or el == "earth":
				return "overhead"
			if el == "ice" or el == "water":
				return "push"
			if el == "wind":
				return "sweep"
			if el == "void" or el == "shadow":
				return "pull"
			return "thrust"
		"beam":
			return "channel"
		"explosion":
			if e.get("at") == "self":
				return "push" if el == "wind" else "slam"
			return "overhead" if el == "fire" else "thrust"
		"zone":
			var pull = e.get("pull")
			return "pull" if (pull is float or pull is int) and float(pull) > 0.0 else "circle"
		"chain":
			return "thrust"
		"rain":
			return "raise"
		"wall":
			return "circle" if e.get("shape") == "ring" else "slam"
		"summon":
			var k = e.get("kind")
			return "slam" if k == "creature" else ("circle" if k == "orbiter" else "raise")
		"shield", "barrier":
			return "circle"
		"blink", "illusion":
			return "twirl"
		"grab":   # SPELLS3 hook: telekinesis pulls (a throw sweeps)
			return "sweep" if e.get("mode", "") == "throw" else "pull"
		"heal", "support", "buff", "light", "morph":
			return "raise"
	return "thrust"


## The spell's cast animation, cleaned (same rules as the forge); a style from the spell when it has none or
## a bad one.
static func of(spell: Dictionary) -> Dictionary:
	var ca = Rules.norm_cast_anim(spell.get("cast_anim"))
	if ca == null:
		var st := style_for(spell)
		ca = {"style": st, "duration": float(Rules.CAST_DURATION[st])}
	return ca


## The curve: the style's base keys, the spell's keys in their place, rest at 0 and 1.
static func curve(ca: Dictionary) -> Array:
	var style := String(ca.get("style", "thrust"))
	if not BASE.has(style):
		style = "thrust"
	var out: Array = []
	for b in BASE[style]:
		out.append({t = float(b[0]), arm = Vector3(b[1][0], b[1][1], b[1][2]), staff = Vector3(b[2][0], b[2][1], b[2][2]),
			body = Vector2(b[3][0], b[3][1]), ease = String(b[4])})
	var custom = ca.get("keys")
	if custom is Array:
		for k in custom:
			if not (k is Dictionary):
				continue
			var t := clampf(float(k.get("t", 0.5)), 0.0, 1.0)
			out = out.filter(func(o) -> bool: return absf(float(o.t) - t) >= MERGE or o.get("custom", false))
			out.append({t = t, arm = _v3(k.get("arm"), "pitch", "yaw", "roll"), staff = _v3(k.get("staff"), "pitch", "yaw", "roll"),
				body = Vector2(_f(k.get("body"), "lean"), _f(k.get("body"), "twist")), ease = String(k.get("ease", "inout")), custom = true})
	out.sort_custom(func(a, b) -> bool: return float(a.t) < float(b.t))
	if out.is_empty() or float(out[0].t) > 0.0:
		out.push_front({t = 0.0, arm = Vector3.ZERO, staff = Vector3.ZERO, body = Vector2.ZERO, ease = "inout"})
	if float(out[-1].t) < 1.0:
		out.append({t = 1.0, arm = Vector3.ZERO, staff = Vector3.ZERO, body = Vector2.ZERO, ease = "inout"})
	return out


static func _f(d, key: String) -> float:
	if d is Dictionary:
		var v = d.get(key)
		if v is float or v is int:
			return float(v)
	return 0.0


static func _v3(d, a: String, b: String, c: String) -> Vector3:
	return Vector3(_f(d, a), _f(d, b), _f(d, c))


static func _ease(f: float, kind: String) -> float:
	match kind:
		"in":
			return f * f
		"out":
			return 1.0 - (1.0 - f) * (1.0 - f)
		"linear":
			return f
	return f * f * (3.0 - 2.0 * f)


## The pose on the curve at u (0..1): {arm, staff, body}.
static func sample(keys: Array, u: float) -> Dictionary:
	if keys.is_empty():
		return {arm = Vector3.ZERO, staff = Vector3.ZERO, body = Vector2.ZERO}
	var i := 0
	while i < keys.size() - 2 and u > float(keys[i + 1].t):
		i += 1
	var a: Dictionary = keys[i]
	var b: Dictionary = keys[mini(i + 1, keys.size() - 1)]
	var span := float(b.t) - float(a.t)
	var f := clampf((u - float(a.t)) / span, 0.0, 1.0) if span > 0.0001 else 1.0
	f = _ease(f, String(b.ease))
	return {arm = (a.arm as Vector3).lerp(b.arm, f), staff = (a.staff as Vector3).lerp(b.staff, f), body = (a.body as Vector2).lerp(b.body, f)}


## A new Play for this spell: the release comes windup seconds from now.
static func make(spell: Dictionary, windup: float) -> Play:
	var ca := of(spell)
	var p := Play.new()
	p.style = String(ca.style)
	p.keys = curve(ca)
	p.duration = clampf(float(ca.get("duration", 0.7)), 0.3, 1.5)
	p.rel = float(RELEASE.get(p.style, 0.5))
	p.start = now()
	p.wind = maxf(0.0, windup)
	p.spell_name = String(spell.get("name", ""))
	p.spin = 1.0 if p.style == "twirl" else 0.0
	return p


# ---------------------------------------------------------------- playing
## A caster starts a spell (spells.gd): the release comes windup seconds from now (0 = it leaves now).
## When the same spell is already winding up (an NPC wizard's wind-up, then its release), the release is
## moved to now instead of starting over.
static func on_cast(caster: Node, spell: Dictionary, windup: float) -> void:
	if caster == null or not is_instance_valid(caster):
		return
	var id := caster.get_instance_id()
	var cur: Play = _plays.get(id)
	if cur != null and windup <= 0.0 and cur.spell_name == String(spell.get("name", "")) and cur.age() < cur.wind + 0.05:
		cur.wind = cur.age()
		return
	_plays[id] = make(spell, windup)
	var rig = caster.get("body") if caster is Player else caster.get("rig")
	if rig is Rig:
		_ensure_pose(rig, id)
	_prune()


## The animation playing for this caster (null when none).
static func play_of(caster: Node) -> Play:
	if caster == null:
		return null
	return play_of_id(caster.get_instance_id())


static func play_of_id(id: int) -> Play:
	var p: Play = _plays.get(id)
	if p != null and p.done():
		_plays.erase(id)
		return null
	return p


static func _prune() -> void:
	for id in _plays.keys():
		var p: Play = _plays[id]
		if p.done() or instance_from_id(id) == null:
			_plays.erase(id)


## The pose modifier on a skinned body (made once per body; it follows its caster's Play).
static func _ensure_pose(rig: Rig, caster_id: int) -> void:
	var sk: Skeleton3D = rig.skeleton
	if sk == null or not is_instance_valid(sk):
		return
	var cp := sk.get_node_or_null("CastPose")
	if cp == null:
		cp = CastPose.new()
		cp.name = "CastPose"
		sk.add_child(cp)
		(cp as CastPose).setup(sk)
	(cp as CastPose).caster_id = caster_id


## The book hand's gesture per style (first person): keys [u, palm centre, finger direction, palm facing, hand pose]
## in camera space. While it plays the book floats by itself and the left hand gestures: an anticipation,
## a fast release (fingers fly open, or point, or close into a fist), a follow-through, then back to the book.
const REST_KEY := [Vector3(-0.22, -0.27, -0.44), Vector3(0.25, 0.45, -0.85), Vector3(0.85, -0.3, 0.4), "relax"]
const GESTURE := {
	"thrust": [
		[0.3, Vector3(-0.17, -0.2, -0.31), Vector3(0.25, 0.55, -0.8), Vector3(0.85, -0.2, 0.3), "fist"],
		[0.45, Vector3(-0.05, -0.1, -0.62), Vector3(0.1, 0.1, -1.0), Vector3(0.2, -1.0, -0.1), "point"],
		[0.7, Vector3(-0.08, -0.14, -0.55), Vector3(0.12, 0.05, -1.0), Vector3(0.3, -1.0, 0.0), "open"]],
	"sweep": [
		[0.3, Vector3(-0.4, -0.1, -0.38), Vector3(-0.3, 0.6, -0.75), Vector3(0.95, 0.1, 0.25), "open"],
		[0.5, Vector3(-0.08, -0.13, -0.6), Vector3(0.25, 0.35, -0.9), Vector3(0.9, 0.1, 0.3), "spread"],
		[0.72, Vector3(0.16, -0.18, -0.52), Vector3(0.6, 0.25, -0.75), Vector3(0.75, 0.0, 0.6), "open"]],
	"overhead": [
		[0.35, Vector3(-0.22, 0.1, -0.27), Vector3(0.05, 1.0, 0.15), Vector3(0.0, 0.1, -1.0), "claw"],
		[0.5, Vector3(-0.1, -0.1, -0.66), Vector3(0.0, -0.1, -1.0), Vector3(0.0, -1.0, 0.1), "spread"],
		[0.75, Vector3(-0.12, -0.27, -0.52), Vector3(0.0, -0.5, -0.85), Vector3(0.0, -0.85, 0.5), "open"]],
	"circle": [
		[0.13, Vector3(-0.3, -0.12, -0.5), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), "open"],
		[0.28, Vector3(-0.17, 0.02, -0.52), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), "open"],
		[0.43, Vector3(-0.04, -0.12, -0.52), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), "open"],
		[0.55, Vector3(-0.17, -0.25, -0.5), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), "open"],
		[0.65, Vector3(-0.12, -0.1, -0.68), Vector3(0.0, 1.0, 0.1), Vector3(0.0, 0.1, -1.0), "spread"],
		[0.85, Vector3(-0.13, -0.13, -0.6), Vector3(0.0, 1.0, 0.1), Vector3(0.0, 0.1, -1.0), "open"]],
	"raise": [
		[0.4, Vector3(-0.2, -0.32, -0.46), Vector3(0.1, 0.1, -1.0), Vector3(0.0, 1.0, 0.1), "cup"],
		[0.55, Vector3(-0.2, 0.06, -0.5), Vector3(0.05, 0.3, -0.95), Vector3(0.0, 0.95, 0.3), "spread"],
		[0.8, Vector3(-0.2, -0.02, -0.5), Vector3(0.05, 0.2, -1.0), Vector3(0.0, 1.0, 0.2), "open"]],
	"slam": [
		[0.35, Vector3(-0.2, 0.12, -0.36), Vector3(0.1, 0.4, -0.9), Vector3(0.9, 0.0, 0.2), "fist"],
		[0.55, Vector3(-0.15, -0.38, -0.55), Vector3(0.1, -0.2, -1.0), Vector3(0.9, -0.1, 0.2), "fist"],
		[0.8, Vector3(-0.15, -0.33, -0.52), Vector3(0.1, -0.1, -1.0), Vector3(0.8, -0.5, 0.2), "open"]],
	"twirl": [
		[0.25, Vector3(-0.2, -0.16, -0.46), Vector3(0.1, 0.6, -0.8), Vector3(0.8, 0.0, 0.3), "claw"],
		[0.45, Vector3(-0.12, -0.07, -0.5), Vector3(0.6, 0.5, -0.6), Vector3(0.3, 0.3, 0.9), "claw"],
		[0.6, Vector3(-0.1, -0.1, -0.62), Vector3(0.0, 1.0, 0.1), Vector3(0.0, 0.1, -1.0), "spread"],
		[0.82, Vector3(-0.12, -0.14, -0.56), Vector3(0.05, 0.8, -0.5), Vector3(0.0, 0.5, -0.85), "open"]],
	"push": [
		[0.3, Vector3(-0.17, -0.19, -0.3), Vector3(0.0, 1.0, 0.1), Vector3(0.0, 0.1, -1.0), "open"],
		[0.45, Vector3(-0.11, -0.13, -0.66), Vector3(0.0, 1.0, 0.1), Vector3(0.0, 0.1, -1.0), "spread"],
		[0.75, Vector3(-0.13, -0.15, -0.6), Vector3(0.0, 1.0, 0.15), Vector3(0.0, 0.15, -1.0), "open"]],
	"pull": [
		[0.3, Vector3(-0.12, -0.1, -0.68), Vector3(0.0, 0.6, -0.8), Vector3(0.0, -0.8, -0.6), "claw"],
		[0.5, Vector3(-0.2, -0.2, -0.32), Vector3(0.2, 0.5, -0.8), Vector3(0.7, -0.2, 0.6), "fist"],
		[0.75, Vector3(-0.2, -0.22, -0.36), Vector3(0.2, 0.5, -0.8), Vector3(0.7, -0.2, 0.6), "fist"]],
	"channel": [
		[0.3, Vector3(-0.15, -0.16, -0.5), Vector3(0.0, 0.6, -0.8), Vector3(0.0, -0.8, -0.6), "claw"],
		[0.4, Vector3(-0.1, -0.1, -0.64), Vector3(0.0, 1.0, 0.05), Vector3(0.0, 0.05, -1.0), "spread"],
		[0.85, Vector3(-0.1, -0.1, -0.63), Vector3(0.0, 1.0, 0.05), Vector3(0.0, 0.05, -1.0), "spread"]],
}


## The hand bone's transform (in the arm's space) for a palm centre, a finger direction and the way the palm
## faces; hand_rest is the hand bone's rest (FPArm.hand_rest()).
static func hand_frame(palm: Vector3, fingers: Vector3, facing: Vector3, hand_rest: Transform3D) -> Transform3D:
	var f := fingers.normalized()
	var n := (facing - f * facing.dot(f)).normalized()
	if not n.is_finite() or n.length_squared() < 0.5:
		n = Vector3.DOWN
	var r := Basis(n.cross(f), -n, -f)
	var pc := Vector3(0.0, -0.004, -0.045)       # the palm's centre in the hand's design space
	return Transform3D(r, palm - r * pc) * hand_rest


## The gesture keys of a style with rest at both ends: [[u, pos, fingers, facing, pose], ...].
static func gesture_keys(style: String) -> Array:
	var out: Array = [[0.0] + REST_KEY]
	for k in GESTURE.get(style, GESTURE.thrust):
		out.append(k)
	out.append([1.0] + REST_KEY)
	return out


## First person (Player._view): the staff hand swings along an arc around the shoulder and tips the staff;
## the book floats while the left hand gestures (it blends in fast and back out to the book after the curve).
static func apply_fp(pl: Player) -> void:
	if pl._r_pivot == null:
		return
	var p := play_of(pl)
	var dt := pl.get_physics_process_delta_time()
	var want := 0.0
	if p != null:
		var s := p.pose()
		var w: float = s.w
		var arm: Vector3 = s.arm * 0.7 * w
		var staff: Vector3 = s.staff * w
		var body: Vector2 = s.body * w
		var shoulder := Vector3(0.17, -0.1, 0.08)
		var xf := pl._r_pivot.transform
		var v := xf.origin - shoulder
		var turned := Basis(Vector3.UP, arm.y) * Basis(Vector3.RIGHT, arm.x) * v
		var lean_off := Vector3(0.0, -0.05 * body.x, -0.3 * body.x)
		var twist_off := Vector3(-0.12 * body.y, 0.0, -0.18 * body.y)
		xf.origin += (turned - v) + lean_off + twist_off
		xf.basis = Basis.from_euler(Vector3(arm.x * 0.45 - staff.x, arm.y * 0.4 + staff.z, arm.z * 0.6 + staff.y)) * xf.basis
		pl._r_pivot.transform = xf
		# the book hand's gesture
		var keys := gesture_keys(p.style)
		var u: float = s.u
		var i := 0
		while i < keys.size() - 2 and u > float(keys[i + 1][0]):
			i += 1
		var k1: Array = keys[i]
		var k2: Array = keys[i + 1]
		var span := float(k2[0]) - float(k1[0])
		var f := clampf((u - float(k1[0])) / span, 0.0, 1.0) if span > 0.0001 else 1.0
		var fe := f * f * (3.0 - 2.0 * f)
		if u >= p.rel and float(k1[0]) <= p.rel + 0.001 and float(k2[0]) > p.rel:
			fe = 1.0 - (1.0 - f) * (1.0 - f)       # after the release: out (slows into the follow-through)
		var k0: Array = keys[maxi(0, i - 1)]
		var k3: Array = keys[mini(keys.size() - 1, i + 2)]
		var pos := Player._cr(k0[1], k1[1], k2[1], k3[1], fe)
		var hr := pl._arm_l.hand_rest()
		var h1 := hand_frame(k1[1], k1[2], k1[3], hr)
		var h2 := hand_frame(k2[1], k2[2], k2[3], hr)
		var q := h1.basis.get_rotation_quaternion().slerp(h2.basis.get_rotation_quaternion(), fe)
		var hb := Basis(q)
		var pc := Vector3(0.0, -0.004, -0.045)
		var hand := Transform3D(hb, Vector3.ZERO)
		hand.origin = pos - hand.basis * (hr.affine_inverse() * pc) + Vector3(0, -0.04 * body.x, -0.2 * body.x)
		pl._gest_xf = hand * pl._arm_l.hand_in_pivot.affine_inverse()
		# the fingers aim at the coming key's pose (springs make them arrive with the hand)
		pl._gest_pose = k2[4] if f > 0.25 else k1[4]
		pl._gest_trem = 0.0
		if u < p.rel and p.wind > 0.0:
			pl._gest_trem = 0.25 + 0.55 * clampf(p.age() / maxf(p.wind, 0.01), 0.0, 1.0)
		elif p.style == "channel" and u > p.rel:
			pl._gest_trem = 0.35
		want = 1.0
	var rate := 12.0 if want > pl._gest_w else 4.5
	pl._gest_w = move_toward(pl._gest_w, want, dt * rate)
	if pl._gest_w > 0.001:
		var k := pl._gest_w * pl._gest_w * (3.0 - 2.0 * pl._gest_w)
		pl._l_pivot.transform = Player._xf_lerp(pl._l_base, pl._gest_xf, k)
		pl.gesture_free = pl._gest_w
		pl.gesture_pose = pl._gest_pose
		pl.gesture_tremble = pl._gest_trem
