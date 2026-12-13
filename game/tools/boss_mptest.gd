extends SceneTree
## Two-process network test of the Archivist boss (co-op). Run the host first, then the client:
##   godot --headless --path . -s res://tools/boss_mptest.gd -- --host coop --port 7944 --bmp host --no_server
##   godot --headless --path . -s res://tools/boss_mptest.gd -- --join 127.0.0.1 --port 7944 --bmp client --no_server
## (--no_server: no spell server and no LAN discovery; the counter comes from a stub here.)
## The host starts the match and puts the boss in front of the party. He wakes, reads, asks for a counter
## (a stub here, no forge needed), writes and shows the page, then casts it. The client must see the boss
## (with his own rig and brain), get the counter page text from the host, see the page shown, see the
## counter spell cast (its ward on him) and the feed line, the page storm's pages flying as paper, then see
## him die. Each side prints BMPTEST lines
## and "BMPTEST <role> PASS" or "BMPTEST <role> FAIL: ...".

const Rules := preload("res://scripts/spell_rules.gd")
const STUB_NAME := "Murus Aquae"

var main: Node
var role := ""
var fails: Array = []
var boss: Enemy
var _t := 0.0
var _said := 0.0
var seen := {"boss": false, "rig": false, "awake": false, "page": "", "shown": false, "ward": false, "feed": false, "dead": false, "pages": 0, "paper": 0}


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--bmp") + 1] if a.has("--bmp") else "host"
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	_run.call_deferred()


func _wait(sec: float) -> void:
	for i in maxi(1, int(sec * 60.0)):
		await physics_frame


func _until(cond: Callable, max_t: float) -> bool:
	var w := 0.0
	while not cond.call():
		await physics_frame
		w += 1.0 / 60.0
		if w > max_t:
			return false
	return true


func _physics_process(_dt: float) -> bool:
	var g := Game.I
	if g == null or g.player == null:
		return false
	g.player.invuln = 1.0
	g.player.hp = maxf(g.player.hp, g.player.max_hp * 0.8)
	_t += _dt
	if _t - _said > 3.0 and g.mp.phase != "game":
		_said = _t
		print("BMPTEST %s %.0f s: net phase %s, active %s, roster %d" % [role, _t, g.mp.phase, g.mp.active, g.mp.info.size()])
	if role == "client":
		_client_watch(g)
	return false


func _client_watch(g: Game) -> void:
	if boss == null or not is_instance_valid(boss):
		boss = null
		for a in g.actors:
			if a is Enemy and (a as Enemy).ai is ArchivistAI:
				boss = a
		if boss == null:
			return
		seen.boss = true
		seen.rig = boss.rig is ArchivistRig
		print("BMPTEST client sees %s (rig %s) at %s" % [boss.display_name, "ArchivistRig" if seen.rig else "other", boss.global_position.snapped(Vector3.ONE * 0.1)])
	var ai := boss.ai as ArchivistAI
	if ai.awake and not seen.awake:
		seen.awake = true
		print("BMPTEST client: he woke up (intro)")
	if seen.page == "" and ArchivistAI.last_counter.has("info"):
		seen.page = String(ArchivistAI.last_counter.info.get("name", ""))
		print("BMPTEST client: counter page text from the host: %s" % JSON.stringify(ArchivistAI.last_counter.info))
	if ai.shown_n > 0 and not seen.shown:
		seen.shown = true
		print("BMPTEST client: the page is shown (visible %s)" % (boss.rig as ArchivistRig).counter_visible())
	if boss.shield > 0.0 and not seen.ward:
		seen.ward = true
		print("BMPTEST client: the counter spell was cast (ward %d on him)" % int(boss.shield))
	if not seen.feed:
		for c in g.ui.feed_box.get_children():
			if c is RichTextLabel and (c as RichTextLabel).text.contains("answers"):
				seen.feed = true
				print("BMPTEST client feed: ", (c as RichTextLabel).text)
	for p in g.spells.projectiles:
		if p.get("caster") == boss and String(p.ctx.spell.get("name", "")) == "page" and not p.has("_counted"):
			# (judged two frames after it appears: the boss's tick dresses it as paper after this check runs)
			if not p.has("_seen_t"):
				p["_seen_t"] = _t
				continue
			if _t - float(p._seen_t) < 0.03:
				continue
			p["_counted"] = true
			seen.pages = int(seen.pages) + 1
			if p.has("_paper"):
				seen.paper = int(seen.paper) + 1
	if not boss.alive and not seen.dead:
		seen.dead = true
		print("BMPTEST client: he died")


func _stub(ask: Array) -> Dictionary:
	print("BMPTEST host: counter asked for %s" % JSON.stringify(ask.map(func(s) -> String: return String(s.name))))
	await create_timer(1.0).timeout
	var sp := Rules.normalize_spell({name = STUB_NAME, meaning = "Wall of Water", element = "water",
		flavor = "Fire? I have read about fire. Chapter one.", colors = ["#3fa8ff", "#d8f4ff"],
		effects = [{type = "shield", amount = 40, duration = 8, reflect = true}]})
	return {spell = sp, source = "claude", ms = 1000}


func _run() -> void:
	await _wait(0.5)
	var g := Game.I
	var mp: MP = g.mp
	if role == "client":
		# (the phase reads "lobby" before the join even starts: wait for the host's roster)
		if not await _until(func(): return mp.active and not mp.is_host and mp.phase == "lobby" and mp.info.size() >= 2, 60.0):
			_done(["never got into the host's lobby"])
			return
		await _wait(1.0)
		mp.set_ready(true)
	else:
		if not await _until(func(): return mp.info.size() >= 2 and mp.all_ready(), 90.0):
			_done(["the client never came"])
			return
		mp.start_match(false)
	if not await _until(func(): return mp.phase == "game" and g.state == "playing", 30.0):
		_done(["match did not start"])
		return
	print("BMPTEST %s in the match: mode %s" % [role, g.mode])
	if role == "host":
		await _host_run(g, mp)
	else:
		await _client_run(g, mp)


func _host_run(g: Game, mp: MP) -> void:
	ArchivistAI.counter_hook = _stub
	await _wait(2.0)
	for i in 3:
		BossLedger.note(1, g.presets["emberBolt"])
	var f: Vector3 = g.player.forward()
	f.y = 0.0
	f = f.normalized() if f.length() > 0.1 else Vector3.FORWARD
	var p: Vector3 = g.player.global_position + f * 13.0
	p.y = g.spells.ground_at(p.x, p.z, p.y + 20.0) + 0.5
	boss = g.spawn_bot({pos = p, tier = 1, creature = "archivist", level = 1.0})
	var ai := boss.ai as ArchivistAI
	print("BMPTEST host spawned %s (net id %d)" % [boss.display_name, boss.net_id])
	# he wakes, reads, writes, shows and casts the counter
	if not await _until(func(): return ai.shown_n > 0, 40.0):
		fails.append("no counter page shown")
	if not await _until(func(): return boss.shield > 0.0, 15.0):
		fails.append("no counter cast")
	else:
		print("BMPTEST host: counter %s cast" % ArchivistAI.last_counter.get("spell", {}).get("name", "?"))
	# a page storm: the client must see the pages fly (as paper)
	ai.queue = [6]
	ai.rest_t = 0.0
	await _until(func(): return ai.act_id == 6, 10.0)
	await _until(func(): return ai.act_id != 6, 10.0)
	print("BMPTEST host: page storm done")
	await _wait(1.0)
	Actor.hint_element = "holy"
	boss.take_damage(boss.hp + 50.0, g.player)
	print("BMPTEST host: killed him")
	await _wait(10.0)   # the client checks the death and leaves; then the host
	_done(fails)


func _client_run(g: Game, mp: MP) -> void:
	await _until(func(): return seen.dead, 90.0)
	await _wait(1.0)
	if not seen.boss:
		fails.append("never saw the boss")
	if not seen.rig:
		fails.append("the boss has no Archivist rig here")
	if not seen.awake:
		fails.append("never saw him wake")
	if seen.page != STUB_NAME:
		fails.append("counter page text missing (got '%s')" % seen.page)
	if not seen.shown:
		fails.append("page never shown")
	if not seen.ward:
		fails.append("counter cast never seen")
	if not seen.feed:
		fails.append("no feed line")
	if not seen.dead:
		fails.append("never saw him die")
	print("BMPTEST client saw %d storm pages (%d as paper)" % [seen.pages, seen.paper])
	if int(seen.pages) == 0:
		fails.append("no storm pages seen")
	elif int(seen.paper) < int(seen.pages):
		fails.append("storm pages without the paper look")
	_done(fails)


func _done(f: Array) -> void:
	ArchivistAI.counter_hook = Callable()
	if f.is_empty():
		print("BMPTEST %s PASS" % role)
	else:
		print("BMPTEST %s FAIL: %s" % [role, ", ".join(f)])
	quit(0 if f.is_empty() else 1)
