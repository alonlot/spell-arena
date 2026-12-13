extends SceneTree
## Headless test of the Archivist boss in practice mode: he wakes (intro), reads (a counter request goes out
## through ArchivistAI.counter_hook, a stub here, and comes back), writes and shows the page, casts the
## counter, fights (slam, storm, chain, bolt), staggers into phase 2 (reads again: this time the stub fails,
## so the offline counter is written) and phase 3, then dies (book burns, he crumbles) and is removed.
## Ends with "BOSS TEST DONE ..." (and "BOSS TEST FAIL ..." lines for anything that did not happen).
## Run: godot --headless --path . --fixed-fps 30 -s res://tools/boss_test.gd -- --start practice --quality 1

const Rules := preload("res://scripts/spell_rules.gd")

var main: Node
var f := 0
var boss: Enemy
var ai: ArchivistAI
var seen := {}
var asked: Array = []
var stage := ""
var stage_f := 0
var fails: Array = []
var hook_n := 0
var removed := false
var stun_checked := false
var stun_t0 := 0.0
var stun_f := 0


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _stage(s: String) -> void:
	stage = s
	stage_f = 0
	print("--- ", s, " at frame ", f, " (", "%.1f" % (f / 30.0), " s, wall %.1f s)" % (Time.get_ticks_msec() / 1000.0))


## The forge stub: the first answer is a water ward, the second "fails" (the boss writes an offline one).
func _hook(ask: Array) -> Dictionary:
	hook_n += 1
	asked.append(ask.map(func(s) -> String: return String(s.name)))
	print("COUNTER REQUEST %d: %s" % [hook_n, JSON.stringify(ask.map(func(s) -> Dictionary: return {name = s.name, element = s.element, effects = s.effects}))])
	await create_timer(1.5).timeout
	if hook_n == 2:
		return {error = "stub: the forge is busy"}
	var sp := Rules.normalize_spell({name = "Murus Aquae", meaning = "Wall of Water", element = "water",
		flavor = "Fire? I have read about fire. Chapter one.",
		effects = [{type = "shield", amount = 40, duration = 8, reflect = true}]})
	return {spell = sp, source = "claude", ms = 1500}


func _process(_dt: float) -> bool:
	f += 1
	stage_f += 1
	var g: Game = Game.I
	if g == null or g.player == null:
		return false
	g.player.practice_immortal = true
	g.player.hp = g.player.max_hp
	if f == 5:
		ArchivistAI.counter_hook = _hook
		CreatureAI.log_specials = true
		for a in g.actors.duplicate():
			if a is Enemy:
				(a as Enemy).remove_me = true
		var c := g.spawn_point(40.0, 90.0)
		g.player.global_position = c + Vector3(0, 0.5, 0)
		# the player "cast" these spells this run
		for i in 4:
			BossLedger.note(1, g.presets["emberBolt"])
		BossLedger.note(1, g.presets["frostShards"])
		BossLedger.note(1, g.presets["stormCrown"])
		var p := c + Vector3(0, 0, -13.0)
		p.y = g.spells.ground_at(p.x, p.z, p.y + 20.0) + 0.5
		boss = g.spawn_bot({pos = p, tier = 1, creature = "archivist", level = 1.0})
		ai = boss.ai as ArchivistAI
		if OS.get_cmdline_user_args().has("--quickdeath"):
			boss.take_damage(boss.hp + 50.0, g.player)
		print("boss %s hp %d at %s (rig %s, game state %s)" % [boss.display_name, int(boss.max_hp), p.snapped(Vector3.ONE * 0.1), boss.rig.get_class(), g.state])
		_stage("death" if OS.get_cmdline_user_args().has("--quickdeath") else "wake")
		return false
	if f < 5:
		return false
	if not is_instance_valid(boss):   # (a freed boss also compares equal to null: test validity first)
		if not removed:
			removed = true
			print("boss removed at frame ", f)
		_finish()
		return true
	var ar := boss.rig as ArchivistRig
	var clip := ar.clip_name()
	if clip != "" and not seen.has(clip):
		seen[clip] = f
		print("ACTION %s at %.1f s (phase %d, hp %d%%)" % [clip, f / 30.0, ai.phase, int(100.0 * boss.hp / boss.max_hp)])
	# keep the player near him: slams need < 9 m, chains > 6 m
	var to := boss.global_position - g.player.global_position
	to.y = 0.0
	var want := 8.0 if (f / 300) % 2 == 0 else 13.0
	if to.length() > want + 1.0 or to.length() < want - 1.0:
		var p2 := boss.global_position - to.normalized() * want
		p2.y = g.spells.ground_at(p2.x, p2.z, p2.y + 10.0) + 0.1
		g.player.global_position = p2
	g.player.yaw = atan2(-to.x, -to.z)
	if stage == "wake" and stage_f % 150 == 75 and not ai.awake:
		print("  (asleep: boss at %s, player at %s, alive %s, team %s/%s, state %s, book %s)" % [boss.global_position.snapped(Vector3.ONE * 0.1),
			g.player.global_position.snapped(Vector3.ONE * 0.1), g.player.alive, boss.team, g.player.team, g.state, g.book_open])
	match stage:
		"wake":
			if seen.has("show") and seen.has("cast") or stage_f > 30 * 40:
				if not seen.has("show"):
					fails.append("no counter page shown in phase 1")
				if ar.counter_visible() or seen.has("show"):
					print("COUNTER PAGE: ", JSON.stringify(ArchivistAI.last_counter.get("spell", {}).get("name", "")))
				_stage("fight1")
				ai.queue.append_array([5, 6, 7, 4])   # (his choice is random: make sure each attack plays once)
		"fight1":
			if not stun_checked and ai.act_id >= 0 and stage_f > 30:
				stun_checked = true
				stun_t0 = ai.act_t
				stun_f = f
				boss.apply_status({type = "stun", duration = 1.0, strength = 1.0}, g.player)
			if stun_f > 0 and f == stun_f + 15:
				if ai.act_id >= 0 and ai.act_t - stun_t0 > 0.2:
					fails.append("stun did not pause his action")
				else:
					print("stun pauses the timeline: ok")
			if stage_f > 30 * 16:
				boss.hp = boss.max_hp * 0.6
				_stage("phase2")
		"phase2":
			if stage_f > 30 * 22:
				boss.hp = boss.max_hp * 0.3
				_stage("phase3")
		"phase3":
			if stage_f > 30 * 12:
				Actor.hint_element = "holy"
				boss.take_damage(boss.hp + 50.0, g.player)
				_stage("death")
		"death":
			if stage_f == 30 * 3:
				print("death at 3 s: model visible %s, book visible %s" % [ar.model.visible, ar._book.visible])
			if stage_f > 30 * 14:
				fails.append("boss not removed after death")
				_finish()
				return true
	if f > 30 * 160:
		fails.append("timeout")
		_finish()
		return true
	return false


func _finish() -> void:
	ArchivistAI.counter_hook = Callable()   # a static lambda bound to this script would hang the exit
	for want in ["intro", "read", "write", "show", "cast", "slam", "storm", "chain", "bolt", "stagger"]:
		if not seen.has(want):
			fails.append("action %s never played" % want)
	if hook_n < 2:
		fails.append("only %d counter requests (want 2+)" % hook_n)
	if ai and ai.counters_n < 2:
		fails.append("only %d counters" % ai.counters_n)
	if ai and ai.phase < 3:
		fails.append("phase %d at the end" % ai.phase)
	for x in fails:
		print("BOSS TEST FAIL ", x)
	printerr("BOSS TEST DONE actions=%d counters=%d requests=%s last=%s (%s) fails=%d" % [seen.size(), ai.counters_n if ai else 0,
		JSON.stringify(asked), ArchivistAI.last_counter.get("spell", {}).get("name", "-"), ArchivistAI.last_counter.get("source", "-"), fails.size()])
	quit()
