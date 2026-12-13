class_name ArchivistAI
extends CreatureAI
## The brain of the Archivist boss (creature "archivist", body ArchivistRig).
##
## He sleeps over his book until a wizard comes near (or hurts him), then wakes (intro), points at the
## wizard whose spell the party cast most and pulls a page of their book into his (read). While he
## fights on, the host asks the spell forge for a counter-spell (POST /api/counter with the 1-3 spells
## cast most this run, see BossLedger; offline: OfflineForge.counter). When it comes he writes it in his
## book with the quill (write), shows the page to the party, big and readable (show), and casts it
## through the normal spell engine: a defensive answer (a ward, a reflecting shield) sits on him, an
## attacking one joins his rotation. At 66 % and 33 % health he staggers, then reads again (at most
## three counters a fight). Elements he has read hurt him a little less (never below 60 %).
## Attacks: book slam (a shockwave around the book on the floor; a rune circle shows its reach),
## page storm (volleys of homing pages from his halo), chain grab (a chain from the book catches a wizard,
## holds and throws them; a line of glyphs shows the aim), cast from the book (ink bolts).
##
## Network: the host runs this; attacks reach clients through rig.combo like every creature (id, phase,
## counter), and send_boss_event (mp.gd) carries the counter page and the read/grab target.

const ACTS := {
	0: ["intro", 5.0, 3.4], 1: ["read", 3.4, 2.6], 2: ["write", 2.8, 2.6], 3: ["show", 2.4, 0.6],
	4: ["bolt", 1.6, 0.85], 5: ["slam", 2.6, 1.45], 6: ["storm", 3.6, 1.3], 7: ["chain", 3.2, 1.0],
	8: ["stagger", 2.6, 0.15], 9: ["cast", 2.0, 1.1],
}
const NAMES := ["intro", "read", "write", "show", "bolt", "slam", "storm", "chain", "stagger", "cast"]
const INK := Color(0.37, 0.91, 1.0)
const SLAM_R := 8.0
const CHAIN_RANGE := 24.0
const WAKE_R := 20.0
const MAX_COUNTERS := 3
const STUDY_MIN := 0.6
const DEFENSIVE := ["shield", "barrier", "heal", "buff"]
const OfflineForgeS := preload("res://scripts/offline_forge.gd")
const Rules := preload("res://scripts/spell_rules.gd")

## Tests: replaces the forge request: func(asked: Array) -> {spell, source} (may await).
static var counter_hook := Callable()
## Tests and logs: the last counter {spell, source, asked}.
static var last_counter := {}

var ar: ArchivistRig
var awake := false
var phase := 1
var act_id := -1
var act_t := 0.0
var act_len := 0.0
var act_rel := 0.0
var released := false
var queue: Array = []
var rest_t := 1.0
var counters_n := 0
var shown_n := 0
var asking := false
var answered: Array = []
var counter := {}                 # {spell, source, asked, defensive}
var pending := {}                 # arrived, not yet written
var studied := {}
var grab: Actor
var grab_pid := -1
var grab_hit := false
var read_pid := -1
var _floor_t := 0.0
var _vol_done := 0
var _fx_done := {}
var _bar_on := false
var _papers: Array = []           # [paper mesh, tumble axis, tumble rate] of the page storm's projectiles
static var _paper_mesh: ArrayMesh
static var _paper_mat: StandardMaterial3D


func setup(enemy: Enemy, opts: Dictionary) -> void:
	super.setup(enemy, opts)
	ar = rig as ArchivistRig
	hover_y = fly
	if ar:
		ar.dormant = true
	e.mana = 999.0
	e.max_mana = 999.0
	for k in [4, 5, 6, 7, 9]:
		cds[k] = randf_range(1.0, 3.0)
	cds[5] = 3.0
	cds[7] = 5.0
	cds[6] = 7.0
	if not Game.I.mp.puppet():
		BossLedger.ledger()


# ---------------------------------------------------------------- host
func tick(dt: float) -> void:
	if not e.alive:
		_dead_tick(dt)
		return
	if Game.I.mp.puppet():
		_puppet_tick(dt)
		return
	e.update_common(dt)
	if not e.alive:
		return
	_dt = dt
	for k in cds:
		cds[k] -= dt
	e._target_t -= dt
	if e._target_t <= 0.0 or e.target == null or not is_instance_valid(e.target) or not e.target.alive or e.target.team == e.team:
		e._target_t = 0.5
		e.target = pick_target()
	var tgt: Actor = e.target
	_floor_tick(dt)
	var can := e.can_act()
	var wish := Vector3.ZERO
	if not awake:
		if _should_wake(tgt):
			_wake()
	else:
		_phase_check()
		if act_id >= 0:
			if can:
				act_t += dt * (0.6 if e.statuses.has("slow") else 1.0)
			if not released and act_t >= act_rel:
				released = true
				_announce(act_id, 1)
				_release_act(act_id, tgt)
				_release_fx(act_id, 0.0)
			_act_tick(dt, tgt)
			if act_t >= act_len:
				_end_act()
		elif can:
			rest_t -= dt
			if rest_t <= 0.0:
				_decide(tgt)
		if tgt and can:
			wish = _move(tgt)
	_fly_integrate(dt, wish, tgt)
	# he turns slowly and heavily; locked while an attack leaves
	var face := Vector3.ZERO
	if tgt and can and awake:
		face = _flat(tgt.global_position - e.global_position)
	if face.length_squared() > 0.01:
		var rate := 1.5
		if act_id in [5, 8] or (act_id >= 0 and released and act_id != 6):
			rate = 0.35
		var ty := atan2(-face.x, -face.z)
		e.yaw += clampf(wrapf(ty - e.yaw, -PI, PI), -rate * dt, rate * dt)
	_visual_tick(dt)
	_animate(dt)
	_ui_bar()


func _should_wake(_t: Actor) -> bool:
	if e.hp < e.max_hp - 0.5:
		return true
	for a in Game.I.actors:
		if a != e and is_instance_valid(a) and a.alive and a.team != e.team and not (a is Enemy and (a as Enemy).dummy) \
				and a.global_position.distance_to(e.global_position) < WAKE_R:
			return true
	return false


func _wake() -> void:
	awake = true
	BossLedger.begin_fight()
	_begin(0)
	queue = [1]


func _phase_check() -> void:
	var f := e.hp / maxf(1.0, e.max_hp)
	var want := 1 if f > 0.66 else (2 if f > 0.33 else 3)
	if want <= phase:
		return
	phase = want
	if act_id >= 0 and act_id != 0:
		_cancel_act()
	queue = [8, 1] if counters_n < MAX_COUNTERS else [8]
	rest_t = 0.0


func _decide(t: Actor) -> void:
	if not queue.is_empty():
		_begin(int(queue.pop_front()))
		return
	if not pending.is_empty():
		_begin(2)
		queue = [3, 9]
		return
	if t == null:
		rest_t = 0.5
		return
	var dist := _flat(t.global_position - e.global_position).length()
	var los := Game.I.spells.line_of_sight(e.eye(), t.center())
	var opts: Array = []
	if dist < SLAM_R + 1.0 and cds[5] <= 0.0:
		opts += [5, 5, 5]
	if dist > 6.0 and dist < CHAIN_RANGE and los and cds[7] <= 0.0:
		opts += [7, 7]
	if cds[6] <= 0.0 and dist < 30.0:
		opts += [6, 6]
	if not counter.is_empty() and cds[9] <= 0.0:
		if counter.defensive:
			if e.shield <= 1.0:
				opts += [9, 9, 9]
		elif los:
			opts += [9, 9]
	if los and cds[4] <= 0.0:
		opts += [4, 4]
	if opts.is_empty():
		rest_t = 0.3
		return
	_begin(int(opts[randi() % opts.size()]))


## Start action id (all peers see it through rig.combo).
func _begin(id: int) -> void:
	var a: Array = ACTS[id]
	act_id = id
	act_t = 0.0
	act_len = float(a[1])
	act_rel = float(a[2])
	released = false
	_vol_done = 0
	_fx_done.clear()
	atk_id = -1
	e.windup = act_rel
	var t := e.target
	if t and is_instance_valid(t):
		var to := t.center() - e.hand_pos()
		aim_pitch = atan2(to.y, _flat(to).length())
	if id == 1:
		read_pid = _pid_of(t)
		var ask := BossLedger.top(1, answered)
		if not ask.is_empty():
			var who := _actor_of(int(ask[0].get("by", 1)))
			if who and who.alive and who.global_position.distance_to(e.global_position) < 40.0:
				read_pid = int(ask[0].by)
		Game.I.mp.send_boss_event(e, "tgt", str(read_pid))
	_announce(id, 0)
	_start_fx(id)
	match id:
		1:
			_request_counter()
		5:
			cds[5] = randf_range(7.0, 9.0) - phase * 0.8
		6:
			cds[6] = randf_range(10.0, 13.0) - phase
		7:
			cds[7] = randf_range(9.0, 12.0) - phase
			grab = null
			grab_hit = false
		4:
			cds[4] = randf_range(2.0, 3.2) - phase * 0.4
		9:
			cds[9] = 15.0 if counter.get("defensive", false) else randf_range(7.0, 9.0)
	if log_specials and id >= 4:
		_note(NAMES[id])


func _end_act() -> void:
	var id := act_id
	act_id = -1
	e.windup = 0.0
	rest_t = randf_range(0.5, 1.1) - phase * 0.12
	if id == 7:
		_release_grab()
	ar.chain_to = Vector3.INF
	ar.thread_to = Vector3.INF


func _cancel_act() -> void:
	if act_id == 7:
		_release_grab()
	act_id = -1
	e.windup = 0.0
	ar.stop_clip()
	ar.chain_to = Vector3.INF
	ar.thread_to = Vector3.INF


## Hovering: keep about 11 m from the target, drift sideways, close in for a slam.
func _move(t: Actor) -> Vector3:
	var to := _flat(t.global_position - e.global_position)
	var dist := to.length()
	var dir := to / maxf(dist, 0.01)
	var k := 1.0
	if act_id >= 0:
		k = 0.0 if act_id in [0, 5, 8, 2, 3] else 0.15
	var want := 11.0 if cds.get(5, 0.0) > 1.5 else 6.5
	var v := Vector3.ZERO
	if dist > want + 4.0:
		v = _nav(t.global_position, speed)
	elif dist < want - 3.0:
		v = -dir * speed * 0.7
	else:
		v = _side(dir) * speed * 0.35 * circle_dir
		if randf() < _dt * 0.15:
			circle_dir = -circle_dir
	if home != Vector3.ZERO and leash > 0.0 and _flat(e.global_position - home).length() > leash - 2.0:
		v = _nav(home, speed)
	return v * k


func _floor_tick(dt: float) -> void:
	_floor_t -= dt
	if _floor_t > 0.0:
		return
	_floor_t = 0.25
	var h := Game.I.spells.ray(e.global_position + Vector3(0, 0.5, 0), e.global_position + Vector3(0, -12.0, 0))
	if not h.is_empty():
		ar.floor_y = h.position.y


# ---------------------------------------------------------------- the actions' moments (host)
func _release_act(id: int, t: Actor) -> void:
	match id:
		3:
			_show_counter()
		4:
			if t and is_instance_valid(t):
				var n := 1 if phase == 1 else 3
				var eff := {type = "projectile", speed = 30, size = 0.45, damage = dmg * 0.85, homing = 0.3, shape = "orb", trail = true}
				if n > 1:
					eff.count = n
					eff.spread = 14
				_spell([eff], ["#5fe8ff", "#e8fbff"], (t.center() - e.hand_pos()).normalized())
		5:
			_slam_hit()
		6:
			_volley(t)
		7:
			_grab_try(t)
		9:
			_cast_counter()


## Continuous parts of actions: storm volleys, the chain's hold and throw.
func _act_tick(_dt2: float, t: Actor) -> void:
	if act_id == 6 and released:
		for i in [1, 2]:
			if _vol_done < i and act_t >= 1.3 + 0.6 * i:
				_vol_done = i
				_volley(t)
				_announce(6, 1)
				_release_fx(6, 0.0)
	if act_id == 7 and grab_hit:
		if grab == null or not is_instance_valid(grab) or not grab.alive:
			grab_hit = false
		else:
			ar.chain_to = grab.center()
			if act_t >= 2.15 and not _fx_done.has("throw"):
				_fx_done.throw = true
				var side := e.global_transform.basis.x * (1.0 if randf() < 0.5 else -1.0)
				Actor.hint_element = "physical"
				grab.take_damage(dmg * 0.8, e, Color("9fe6ff"))
				grab.knockback((side + Vector3(0, 0.5, 0)).normalized(), 17.0)
				Game.I.audio.sfx("chain", grab.center(), 1.0, 0.8)
				Game.I.audio.sfx("whoosh", grab.center(), 0.8, 0.8)
				_release_grab()


func _slam_hit() -> void:
	var at := _slam_point()
	for a in Game.I.actors:
		if a == e or not is_instance_valid(a) or not a.alive or a.team == e.team:
			continue
		var d := _flat(a.global_position - at)
		if d.length() > SLAM_R or a.global_position.y - at.y > 1.4:
			continue   # out of reach, or in the air: a jump dodges the shockwave
		var k := 1.0 - 0.5 * d.length() / SLAM_R
		Actor.hint_element = "arcane"
		a.take_damage(dmg * 1.7 * k, e, Color("9fe6ff"))
		a.knockback((d.normalized() + Vector3(0, 0.4, 0)).normalized(), 13.0 * k + 4.0)


func _slam_point() -> Vector3:
	var fl := ar.floor_y if ar.floor_y != -INF else e.global_position.y - fly
	var p := e.global_position + e.forward() * 2.9
	p.y = fl
	return p


func _volley(t: Actor) -> void:
	if ar == null:
		return
	var from: Array = ar.launch_pages(4 + phase)
	for p in from:
		var aim := t.center() if t and is_instance_valid(t) else (p as Vector3) + e.forward() * 10.0
		aim += Vector3(randf_range(-1.5, 1.5), randf_range(-0.3, 0.8), randf_range(-1.5, 1.5))
		var dir := ((aim - (p as Vector3)).normalized() + Vector3(0, 0.25, 0)).normalized()
		var eff := {type = "projectile", speed = 20, size = 0.32, damage = dmg * 0.4, homing = 0.55, shape = "shard", trail = true}
		var spell := {name = "page", colors = ["#f2e6c8", "#5fe8ff"], element = "", effects = [eff]}
		var ctx := {caster = e, spell = spell, team = e.team, depth = 1, root = false, pos = p, dir = dir, point = aim,
			target = t, hit_actor = null}
		Game.I.spells.run_list([eff], ctx)
		# the clients see the same pages (they fly as paper there too, see _paper_tick)
		Game.I.mp.send_enemy_cast(e, spell, {origin = p, dir = dir, point = aim})


func _grab_try(t: Actor) -> void:
	if t == null or not is_instance_valid(t) or not t.alive:
		return
	var from := e.hand_pos()
	var dist := from.distance_to(t.center())
	if dist <= CHAIN_RANGE and Game.I.spells.line_of_sight(from, t.center()) and not t.statuses.has("invisible"):
		grab = t
		grab_hit = true
		grab_pid = _pid_of(t)
		ar.chain_to = t.center()
		Actor.hint_element = "physical"
		t.take_damage(dmg * 0.45, e, Color("9fe6ff"))
		t.apply_status({type = "stun", duration = 1.0, strength = 1.0}, e)
		# pulled toward him, to the reach of his book
		var to := e.global_position + e.forward() * 4.0 - t.global_position
		to.y = 0.0
		t.add_velocity(to.normalized() * minf(16.0, to.length() * 1.6) + Vector3(0, 3.0, 0))
		Game.I.mp.send_boss_event(e, "grab", str(grab_pid))
		Game.I.audio.sfx("chain", t.center(), 1.0, 1.0)
		Game.I.audio.sfx("metal", t.center(), 0.7, 0.8)
	else:
		grab_hit = false
		var miss := from + (t.center() - from).normalized() * minf(dist, CHAIN_RANGE)
		ar.chain_to = miss
		Game.I.mp.send_boss_event(e, "grab", "-1")


func _release_grab() -> void:
	grab_hit = false
	grab = null
	ar.chain_to = Vector3.INF
	Game.I.mp.send_boss_event(e, "grab", "-2")


# ---------------------------------------------------------------- counter-spells (host)
## Ask for a counter to the spells the party cast most (async: he fights on while the forge writes).
func _request_counter() -> void:
	if asking or counters_n >= MAX_COUNTERS:
		return
	asking = true
	counters_n += 1
	if ar:
		ar.studying = 1.0
	var ask: Array = BossLedger.top(3, answered)
	var body_spells: Array = []
	for s in ask:
		body_spells.append({name = s.name, meaning = s.meaning, element = s.element, effects = s.effects})
	var t0 := Time.get_ticks_msec()
	var res: Dictionary = {}
	if counter_hook.is_valid():
		res = await counter_hook.call(ask)
	else:
		res = await Game.I.net.post_json("/api/counter", {spells = body_spells, boss = "archivist"}, 75.0)
	if not is_instance_valid(e) or not e.alive:
		return
	asking = false
	if ar:
		ar.studying = 0.0
	var spell = res.get("spell")
	var source := String(res.get("source", "claude"))
	if spell is Dictionary and not (spell as Dictionary).is_empty():
		spell = Rules.normalize_spell(spell)
	else:
		print("archivist: no counter from the forge (%s); writing an offline one" % String(res.get("error", "?")))
		var off: Dictionary = OfflineForgeS.counter(ask)
		spell = off.spell
		source = "fallback"
		spell.offline = true
	spell.source = source
	var first: Dictionary = (spell.effects[0] if not spell.effects.is_empty() else {}) as Dictionary
	var defensive := DEFENSIVE.has(String(first.get("type", "")))
	pending = {spell = spell, source = source, asked = ask, defensive = defensive}
	last_counter = pending
	answered.append(String(ask[0].name))
	print("archivist: counter %d %s (%s, %d ms) answers %s" % [counters_n, spell.name, source, Time.get_ticks_msec() - t0,
		", ".join(PackedStringArray(ask.map(func(s) -> String: return String(s.name))))])
	# he has read these elements: they hurt him a little less (never below 60 %)
	for s in ask:
		var el := String(s.element)
		if studied.has(el):
			continue
		studied[el] = true
		var r := float(e.resist.get(el, 1.0))
		if r > STUDY_MIN:
			e.resist[el] = maxf(STUDY_MIN, r * 0.8)
	var info := _page_info(pending)
	if ar:
		ar.set_counter(info)
	Game.I.mp.send_boss_event(e, "counter", JSON.stringify(info))


func _page_info(p: Dictionary) -> Dictionary:
	var sp: Dictionary = p.spell
	var cols: Array = sp.get("colors", ["#5fe8ff"])
	return {name = String(sp.get("name", "?")), meaning = String(sp.get("meaning", "")),
		answers = String((p.asked as Array)[0].name) if not (p.asked as Array).is_empty() else "your spell",
		flavor = String(sp.get("flavor", "")), color = String(cols[0]) if not cols.is_empty() else "#5fe8ff",
		source = String(p.get("source", ""))}


func _show_counter() -> void:
	if pending.is_empty() and counter.is_empty():
		return
	if not pending.is_empty():
		counter = pending
		pending = {}
	shown_n += 1
	if ar:
		ar.show_counter(7.0)
	var sp: Dictionary = counter.spell
	var ask: Array = counter.asked
	var mean := String(sp.get("meaning", ""))
	var tag := "  [color=#a09080][i](offline)[/i][/color]" if counter.source == "fallback" else ""
	Game.I.mp.feed_all("✦ [color=#7fe8ff]The Archivist answers [b]%s[/b] with [b]%s[/b]%s[/color]%s" % [
		String(ask[0].name) if not ask.is_empty() else "your spells", String(sp.name), (" (%s)" % mean) if mean != "" else "", tag])
	if shown_n == 1:
		_narrate("boss_archivist_counter")
	cds[9] = 0.0


func _cast_counter() -> void:
	if counter.is_empty():
		return
	var sp: Dictionary = counter.spell
	e.aim_override = e.get_aim()
	Game.I.mp.send_enemy_cast(e, sp, e.aim_override)
	Game.I.spells.cast(e, sp)
	e.aim_override = {}
	_note("counter " + String(sp.name))


# ---------------------------------------------------------------- looks (host and clients)
## Wind-up sounds and telegraphs at the start of an action.
func _start_fx(id: int) -> void:
	var a: Array = ACTS[id]
	if ar:
		ar.play_clip(String(a[0]), true, float(a[1]))
		if id == 0:
			ar.dormant = false
	var au := Game.I.audio
	var p := e.center()
	match id:
		0:
			au.sfx("wood", p, 1.0, 0.6, 0.85)
			au.sfx("gong", p, 0.7, 0.55, 1.0)
			au.sfx("whisper", p, 1.0, 0.7, 2.3)
			au.sfx("page", p, 0.8, 0.8, 3.4)
			_narrate("boss_archivist_intro")
		1:
			au.sfx("whisper", p, 0.9, 0.8)
			au.voice("chant", p, 0.6)
		2:
			au.sfx("page", p, 0.6, 1.1)
			au.sfx("whisper", p, 0.6, 0.9, 0.4)
		3:
			au.sfx("page", p, 1.0, 0.7)
			au.voice("chant", p, 0.9)
		4:
			au.sfx("cast_arcane", p, 0.7, 0.8)
		5:
			au.sfx("chain", p, 0.9, 0.7)
			au.sfx("stone_grind", p, 0.6, 0.8, 0.3)
			Game.I.spells.fx.runes(_slam_point_any(), SLAM_R, Color("ffcf6a"), INK, 1.35, true, Vector3.UP, 7.0, 3.0)
		6:
			au.sfx("whisper", p, 1.0, 1.1)
			au.sfx("page", p, 1.0, 0.9, 0.3)
			au.sfx("page", p, 1.0, 1.2, 0.7)
		7:
			au.sfx("chain", p, 1.0, 0.9)
			au.sfx("chain", p, 0.8, 1.1, 0.5)
		8:
			au.sfx("boss_roar", p, 0.9, 0.62)
			au.sfx("bone_rattle", p, 1.0, 0.7)
			Game.I.vfx.shake = minf(1.0, Game.I.vfx.shake + 0.4)
			Game.I.vfx.burst(p + Vector3(0, 1.0, 0), 50, INK, Color.WHITE, 6.0, 0.6, 0.7)
			Game.I.vfx.debris("leaf", p + Vector3(0, 1.5, 0), 20, 5.0, 0.3, 3.0, Vector3.UP, 0.9, Color(0.93, 0.86, 0.68))
			_narrate("boss_archivist_phase")
		9:
			au.voice("chant", p, 1.0)
			var c := INK
			if not counter.is_empty():
				c = Color(String((counter.spell.get("colors", ["#5fe8ff"]) as Array)[0]))
			Game.I.spells.fx.runes(e.global_position + Vector3(0, 0.05, 0), 3.2, c, Color.WHITE, 1.3, true, Vector3.UP, 6.0, 2.5)


## The world point of the slam's impact (clients too: from the body's pose).
func _slam_point_any() -> Vector3:
	var fl := ar.floor_y if ar and ar.floor_y != -INF else e.global_position.y - fly
	var p := e.global_position + e.forward() * 2.9
	p.y = fl + 0.05
	return p


## The moment an action lands (host: with its damage; clients: from the combo's phase).
func _release_fx(id: int, _pitch: float) -> void:
	var au := Game.I.audio
	var v := Game.I.vfx
	var p := e.center()
	match id:
		0:
			v.burst(e.hand_pos(), 60, INK, Color.WHITE, 6.0, 0.5, 0.8)
			v.flash(e.hand_pos(), INK, 6.0, 12.0, 0.4)
			au.sfx("blast_arcane", p, 0.8, 0.7)
		3:
			au.sfx("forged", e.hand_pos(), 0.9, 0.8)
			v.burst(e.hand_pos() + Vector3(0, 1.0, 0), 40, INK, Color("fff2c8"), 4.0, 0.4, 0.8, Vector3.UP, 0.6)
		4:
			au.sfx("blast_arcane", e.hand_pos(), 0.6, 1.1)
			v.flash(e.hand_pos(), INK, 3.0, 6.0, 0.15)
		5:
			var at := _slam_point_any()
			au.sfx("golem_slam", at, 1.0, 0.85)
			au.sfx("boom", at, 0.8, 0.7)
			au.sfx("wood", at, 1.0, 0.5)
			v.shockwave(at + Vector3(0, 0.3, 0), Color("ffcf6a"), SLAM_R, 0.45, 0.06)
			v.ring(at + Vector3(0, 0.1, 0), INK, SLAM_R, 0.5)
			v.burst(at + Vector3(0, 0.3, 0), 40, Color("8a7a66"), Color("6a5d50"), 6.0, 1.2, 1.0, Vector3.UP, 1.0, {additive = false, spread = 3.0})
			v.debris("rock", at, 14, 7.0, 0.25, 1.6)
			v.debris("leaf", at + Vector3(0, 0.4, 0), 16, 5.0, 0.3, 3.0, Vector3.UP, 0.8, Color(0.93, 0.86, 0.68))
			v.flash(at + Vector3(0, 0.5, 0), Color("ffd890"), 5.0, 12.0, 0.25)
			v.shake = minf(1.0, v.shake + 0.7)
		6:
			au.sfx("whoosh", p, 1.0, 1.2)
			au.sfx("page", p, 1.0, 1.3)
		7:
			au.sfx("chain", e.hand_pos(), 1.0, 1.2)
			au.sfx("whoosh", e.hand_pos(), 0.8, 1.3)
		8:
			v.burst(p, 30, INK, Color("8040ff"), 5.0, 0.5, 0.6)
		9:
			v.flash(e.hand_pos(), INK, 4.0, 8.0, 0.25)


## The page storm's projectiles fly as tumbling sheets of paper (with their trail), not as orbs. Only the look
## changes: the projectile (its flight, homing and damage) is the spells.gd one.
func _paper_tick(dt: float) -> void:
	var sp := Game.I.spells
	for p in sp.projectiles:
		if p.get("caster") != e or p.has("_paper") or String(p.ctx.spell.get("name", "")) != "page":
			continue
		p["_paper"] = true
		var node: Node3D = p.node
		if node == null or not is_instance_valid(node):
			continue
		for c in node.get_children():
			if c is Node3D and not (c is AudioStreamPlayer3D) and not (c is Light3D):
				(c as Node3D).visible = false
		if _paper_mesh == null:
			_paper_mesh = ArchivistRig.bent_page(0.38, 0.5, 0.55)
			_paper_mat = ArchivistRig.page_material()
			_paper_mat.vertex_color_use_as_albedo = false
			_paper_mat.albedo_color = Color(0.82, 0.74, 0.6)
			_paper_mat.emission_energy_multiplier = 0.9
		var mi := MeshInstance3D.new()
		mi.mesh = _paper_mesh
		mi.material_override = _paper_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi)
		mi.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
		_papers.append([mi, Vfx.rand_dir(), randf_range(7.0, 13.0)])
	var i := _papers.size() - 1
	while i >= 0:
		var pp: Array = _papers[i]
		if not is_instance_valid(pp[0]):
			_papers.remove_at(i)
		else:
			(pp[0] as Node3D).rotate_object_local(pp[1], float(pp[2]) * dt)
		i -= 1


## Per-frame telegraphs and the visual threads (host and clients).
func _visual_tick(_dt2: float) -> void:
	if ar == null:
		return
	_paper_tick(_dt2)
	# a ward he casts makes the actor's shield bubble, sized to him: a big bright egg that hid him and his
	# telegraphs in the renders, even made faint. On him it stays hidden (the ward still works; the counter
	# page and the feed say what he cast, and the spell's own layers still show).
	var sf = e.get("_shield_fx")
	if sf is Node3D and (sf as Node3D).visible:
		(sf as Node3D).visible = false
	var v := Game.I.vfx
	var id := act_id
	var t := act_t
	match id:
		1:
			var who := _actor_of(read_pid)
			if who == null:
				who = e.target
			ar.thread_to = who.hand_pos() if who and is_instance_valid(who) and t > 0.8 and t < 2.7 else Vector3.INF
			if who and is_instance_valid(who):
				ar.look_at_point = who.eye()
		2:
			if t > 0.35 and t < 2.5 and randf() < 0.5:
				v.glow(ar.quill_tip(), Vfx.rand_dir() * 0.4 + Vector3(0, 0.3, 0), INK, 0.08, 0.4, 1.5)
		5:
			if t > 0.75 and t < 1.45 and not _fx_done.has("warn"):
				_fx_done.warn = true
				Game.I.spells.fx.runes(_slam_point_any(), SLAM_R, Color("ff7040"), Color("ffcf6a"), 0.75, true, Vector3.UP, 7.0, 4.0)
				Game.I.audio.sfx("heartbeat", e.center(), 0.6, 0.8)
		7:
			var tg := e.target
			if tg and is_instance_valid(tg) and t > 0.25 and t < 1.0:
				# a dotted line of glyphs shows where the chain will fly
				var a := e.hand_pos()
				var b := tg.center()
				for i in 2:
					v.glow(a.lerp(b, randf()), Vector3(0, 0.2, 0), Color("ffcf6a"), 0.1, 0.25, 1.0)
		6:
			if t < 1.3 and randf() < 0.4:
				v.glow(e.center() + Vfx.rand_dir() * 2.5 + Vector3(0, 1.0, 0), Vector3(0, 0.5, 0), INK, 0.12, 0.5, 1.0)


func _ui_bar() -> void:
	# outside a dungeon (practice), his health shows in the dungeon boss bar of the HUD
	var dg = Game.I.get("dungeon")
	if dg != null and String(dg.get("active")) != "":
		return
	var ui = Game.I.ui
	if ui == null or ui.get("dg_boss") == null:
		return
	var on := awake and e.alive and Game.I.player and e.global_position.distance_to(Game.I.player.global_position) < 60.0
	(ui.dg_boss as Control).visible = on
	_bar_on = on
	if on:
		(ui.dg_boss_name as Label).text = "%s%s" % [e.display_name, ["", "", "  ·  enraged", "  ·  desperate"][clampi(phase, 0, 3)]]
		(ui.dg_boss_bar as ProgressBar).max_value = 1.0
		(ui.dg_boss_bar as ProgressBar).value = e.hp / maxf(1.0, e.max_hp)


func _hide_bar() -> void:
	if not _bar_on:
		return
	_bar_on = false
	var ui = Game.I.ui
	if ui and ui.get("dg_boss") != null:
		(ui.dg_boss as Control).visible = false


func _animate(dt: float) -> void:
	rig.rotation.y = e.yaw
	var t := e.target
	if act_id != 1:
		rig.look_at_point = t.eye() if t and is_instance_valid(t) and t.alive and awake else Vector3.INF
	rig.scale = Vector3.ONE * e.scale_base * e.size_scale
	rig.animate(dt, Vector2(e.velocity.x, e.velocity.z).length(), e.can_act(), true)
	rig.position.y = 0.0
	e._update_bars()


# ---------------------------------------------------------------- clients
func _puppet_tick(dt: float) -> void:
	e.update_common(dt)
	var want := e._net_pos + e._net_vel * 0.05
	e.global_position = e.global_position.lerp(want, minf(1.0, dt * 12.0))
	if e.global_position.distance_to(want) > 6.0:
		e.global_position = want
	e.velocity = e._net_vel
	if rig.combo != seen_combo:
		seen_combo = rig.combo
		var id: int = rig.combo % 16
		var ph: int = (rig.combo / 16) % 2
		if ACTS.has(id):
			if ph == 0:
				act_id = id
				act_t = 0.0
				act_len = float(ACTS[id][1])
				_fx_done.clear()
				awake = true
				if id == 8:
					phase = mini(3, phase + 1)
				_start_fx(id)
			else:
				_release_fx(id, 0.0)
				if id == 3:
					shown_n += 1
					if ar:
						ar.show_counter(7.0)
					if shown_n == 1:
						_narrate("boss_archivist_counter")
				if log_specials:
					_note("shown " + NAMES[id])
	if act_id >= 0:
		act_t += dt
		if act_t >= act_len:
			act_id = -1
			ar.thread_to = Vector3.INF
	if act_id == 7 and grab_pid >= 0:
		var g := _actor_of(grab_pid)
		ar.chain_to = g.center() if g else Vector3.INF
	elif act_id != 7:
		ar.chain_to = Vector3.INF
	# clients look at the nearest wizard
	var me: Actor = Game.I.player
	rig.look_at_point = me.eye() if me and me.alive and awake and act_id != 1 else rig.look_at_point
	_floor_tick(dt)
	_visual_tick(dt)
	rig.rotation.y = e.yaw
	rig.scale = Vector3.ONE * e.scale_base * e.size_scale
	rig.animate(dt, Vector2(e._net_vel.x, e._net_vel.z).length(), e.can_act(), true)
	rig.position.y = 0.0
	e._update_bars()
	_ui_bar()


## Host -> clients events (mp.gd boss_event).
func net_event(what: String, data: String) -> void:
	match what:
		"counter":
			var info = JSON.parse_string(data)
			if info is Dictionary and ar:
				ar.set_counter(info)
				last_counter = {spell = {name = info.get("name", "")}, source = info.get("source", ""), info = info}
				print("archivist: the host's counter page reads %s (%s)" % [info.get("name", "?"), info.get("meaning", "")])
		"tgt":
			read_pid = int(data)
		"grab":
			grab_pid = int(data)
			if grab_pid == -1 and ar and e.target:
				ar.chain_to = e.hand_pos() + e.forward() * 12.0


# ---------------------------------------------------------------- damage and death
func on_hurt(_dealt: float, source: Actor) -> void:
	var p := e.center()
	Game.I.audio.sfx("bone_rattle", p, 0.45, 0.8)
	if randf() < 0.4:
		Game.I.audio.sfx("page", p, 0.4, 1.2)
	var dir := Vector3.ZERO
	if source and is_instance_valid(source):
		dir = e.global_position - source.global_position
	rig.hit(dir)
	if source and is_instance_valid(source) and source.alive and source.team != e.team and (e.target == null or randf() < 0.25):
		e.target = source
		e._target_t = 2.0


func on_status(t: String) -> void:
	if t == "freeze":
		Game.I.audio.play("freeze", e.center())
	# stun and freeze pause his timeline (can_act); they do not cancel it


func on_death(_source: Actor) -> bool:
	state = ""
	atk_id = -1
	e.windup = 0.0
	if act_id == 7:
		_release_grab()
	act_id = -1
	var p := e.center()
	var a := Game.I.audio
	a.sfx("wraith_wail", p, 1.0, 0.55)
	a.sfx("gong", p, 0.8, 0.45, 0.3)
	a.sfx("bone_collapse", p, 1.0, 0.7, 1.6)
	a.sfx("fire_cast", p, 0.6, 0.7, 1.2)
	Game.I.vfx.burst(p + Vector3(0, 1.0, 0), 60, INK, Color("fff2c8"), 7.0, 0.6, 1.0)
	Game.I.vfx.shockwave(p, INK, 6.0, 0.6, 0.05)
	_narrate("boss_archivist_death")
	_hide_bar()
	return true


func _dead_tick(dt: float) -> void:
	e.dead_t += dt
	if e.dead_t > (9.0 if not Game.I.mp.puppet() else 12.0):
		e.remove_me = true
	rig.animate(dt, 0.0, false, true)


# ---------------------------------------------------------------- helpers
func _narrate(id: String) -> void:
	if Game.I and Game.I.has_method("narrate"):
		Game.I.narrate(id)


func _pid_of(a: Actor) -> int:
	if a == null or not is_instance_valid(a):
		return -1
	if a == Game.I.player:
		return Game.I.mp.my_id()
	if a is RemotePlayer:
		return int((a as RemotePlayer).peer_id)
	return -1


func _actor_of(pid: int) -> Actor:
	if pid < 0:
		return null
	if pid == Game.I.mp.my_id():
		return Game.I.player
	var rp = Game.I.mp.peers.get(pid)
	if rp != null and is_instance_valid(rp):
		return rp
	return null


## Which boss guards a dungeon's last room: the Archivist in the Sunken Ruins on even levels and in the
## Crypt on every third level; "-- --boss <kind>" on the command line picks any boss (tests, screenshots).
static func dungeon_boss(dungeon_id: String, level: int, fallback: String) -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--boss")
	if i >= 0 and i + 1 < a.size() and Creatures.has(a[i + 1]):
		return a[i + 1]
	if (dungeon_id == "ruins" and level % 2 == 0) or (dungeon_id == "crypt" and level % 3 == 0):
		return "archivist"
	return fallback


## Practice (main.gd: -- --start practice --boss archivist): a boss 18 m in front of the player.
static func practice_spawn(g: Game, kind: String) -> Enemy:
	if not Creatures.has(kind) or g.player == null or g.mode == "dungeon":
		return null
	var f: Vector3 = g.player.forward()
	f.y = 0.0
	f = f.normalized() if f.length() > 0.1 else Vector3.FORWARD
	var p: Vector3 = g.player.global_position + f * 18.0
	p.y = TD.height_at(p.x, p.z) + 0.5
	var b := g.spawn_bot({pos = p, tier = 1, creature = kind, level = 1.0})
	b.yaw = atan2(f.x, f.z)
	return b
