extends SceneTree
## Capture the flag over the network, 1v1 plus a late joiner. The host decides every touch (with its
## own copies of the players' positions); a client only asks.
##   host:   the match starts in "ctf"; the host is blue in Greywatch, the guest red in Emberhold. The
##           host refuses the guest's touch from far away, gives the guest the blue flag when the guest
##           stands at it, counts the capture at the red stand, then takes the red flag itself and
##           waits for the late joiner.
##   client: claims the blue flag from its spawn (refused: the flag stays home), stands at the blue flag
##           (the flag stays home until the host says "taken"), carries it to its own stand and sees
##           the capture (score 0:1, the flag back home, the event).
##   late:   joins the running match and must get the whole state at once: the score, the red flag
##           carried by the host, the blue flag home, a team and a spawn in that team's castle.
## Three processes, the host first, the late one some 40 s later (port 7922 here):
##   godot --headless --path . -s res://tools/ctf_mptest.gd -- --host ctf --port 7922 --name Hosta --crole host --quality 1
##   godot --headless --path . -s res://tools/ctf_mptest.gd -- --join 127.0.0.1 --port 7922 --name Guesto --crole client --quality 1
##   godot --headless --path . -s res://tools/ctf_mptest.gd -- --join 127.0.0.1 --port 7922 --name Latey --crole late --quality 1
## Each prints CTFNET lines, then "CTFNET <role> PASS" or "CTFNET <role> FAIL: ...".

var main: Node
var role := ""
var t := 0.0
var gt := -1.0
var done := false
var fails: Array[String] = []
var step := 0
var mark := 0.0
var seen := {}


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--crole") + 1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func check(name: String, ok: bool, info := "") -> void:
	print("CTFNET %s %s %s %s" % [role, name, "PASS" if ok else "FAIL", info])
	if not ok:
		fails.append(name)


func _finish() -> void:
	if done:
		return
	done = true
	print("CTFNET %s %s" % [role, "PASS" if fails.is_empty() else "FAIL: " + ", ".join(fails)])
	quit(0 if fails.is_empty() else 1)


func _beside(f: CtfFlag, off := 1.0) -> Vector3:
	var p := f.flag_pos() + Vector3(off, 0, 0)
	return Vector3(p.x, Game.I.spells.ground_at(p.x, p.z, p.y + 1.0) + 0.05, p.z)


func _stand_ground(team: int) -> Vector3:
	var s := Ctf.stand_pos(team)
	return Vector3(s.x + 1.2, s.y - 1.34 + 0.05, s.z)


func _put(p: Vector3) -> void:
	var pl := Game.I.player
	pl.global_position = p
	pl.velocity = Vector3.ZERO


func _process(dt: float) -> bool:
	t += dt
	var g: Game = Game.I
	if g == null or done:
		return false
	var mp: MP = g.mp
	if t > 150.0:
		fails.append("timeout (step %d, phase %s)" % [step, mp.phase])
		_finish()
		return false
	if mp.phase == "lobby":
		if role == "client" and t > 1.0 and not mp.info.get(mp.my_id(), {}).get("ready", false):
			mp.set_ready(true)
		if role == "host" and mp.info.size() >= 2 and mp.all_ready():
			mp.start_match(false)
		return false
	if mp.phase != "game" or not g.ctf.on or g.ctf.flags.size() < 2:
		return false
	if gt < 0.0:
		gt = 0.0
	gt += dt
	match role:
		"host":
			_host(g, mp)
		"client":
			_client(g, mp)
		"late":
			_late(g, mp)
	return false


func _host(g: Game, mp: MP) -> void:
	var c: Ctf = g.ctf
	var guest: RemotePlayer = null
	for id in mp.peers:
		if mp.info.get(id, {}).get("name", "") == "Guesto":
			guest = mp.peers[id]
	if c.flags[0].state == "carried" and c.flags[0].carrier == guest and guest != null:
		seen.guest_carried = true
	if step == 0 and gt > 2.0:
		step = 1
		var p := g.player
		check("host blue in Greywatch", p.team == Ctf.TEAM_IDS[0] and TD.castle_dist(TD.CASTLE, p.global_position.x, p.global_position.z) <= 0.0,
			"team %d at %s" % [p.team, p.global_position.snapped(Vector3.ONE * 0.1)])
		check("guest red", guest != null and guest.team == Ctf.TEAM_IDS[1], "team %d" % (guest.team if guest else -1))
	if step == 1 and c.score[1] >= 1:
		step = 2
		mark = gt
		check("far touch refused by the host", c.diag.refused >= 1, "refused %d" % c.diag.refused)
		check("guest carried the blue flag (host's decision)", seen.get("guest_carried", false))
		check("capture counted on the host", c.score == [0, 1] and c.diag.captures == 1 and c.flags[0].state == "home",
			"score %s captures %d blue %s" % [c.score, c.diag.captures, c.flags[0].state])
		# now the host takes the red flag and keeps it (the late joiner must see it carried)
		_put(_beside(c.flags[1]))
	if step == 2 and gt > mark + 1.0:
		step = 3
		check("host takes the red flag", c.flags[1].state == "carried" and c.flags[1].carrier == g.player, "red %s" % c.flags[1].state)
		_put(_beside(c.flags[1], 3.0))   # stay near it, off the guest's stand
	var late_in := false
	for id in mp.info:
		late_in = late_in or mp.info[id].get("name", "") == "Latey"
	if step == 3 and late_in:
		step = 4
		mark = gt
	if step == 4 and gt > mark + 8.0:
		check("still carried while the late one looks", c.flags[1].state == "carried" and c.score == [0, 1])
		_finish()


func _client(g: Game, mp: MP) -> void:
	var c: Ctf = g.ctf
	var p := g.player
	var blue: CtfFlag = c.flags[0]
	if step == 0 and gt > 2.0:
		step = 1
		check("guest red in Emberhold", p.team == Ctf.TEAM_IDS[1] and TD.castle_dist(TD.CASTLE2, p.global_position.x, p.global_position.z) <= 0.0,
			"team %d at %s" % [p.team, p.global_position.snapped(Vector3.ONE * 0.1)])
		# a touch from the far castle: the host must refuse it
		c.claim(0)
		mark = gt
	if step == 1 and gt > mark + 2.0:
		step = 2
		check("far touch: the flag stays home", blue.state == "home" and not p.ctf_carry, "blue %s" % blue.state)
		_put(_beside(blue))
		mark = gt
		seen.local_state_after_touch = blue.state
	if step == 2 and gt > mark and not seen.has("one_frame"):
		seen.one_frame = blue.state   # the frame after standing at it: nothing taken locally yet
	if step == 2 and gt > mark + 3.0:
		step = 3
		check("touch decided by the host", seen.get("one_frame", "") == "home", "first frame: %s" % seen.get("one_frame", "?"))
		check("guest carries the blue flag", blue.state == "carried" and blue.carrier == p and p.ctf_carry, "blue %s" % blue.state)
		_put(_stand_ground(1))
		mark = gt
	if step == 3 and gt > mark + 3.0:
		step = 4
		check("capture seen by the guest", c.score == [0, 1] and blue.state == "home" and not p.ctf_carry and int(c.diag.get("ev_captured", 0)) >= 1,
			"score %s blue %s events %d" % [c.score, blue.state, int(c.diag.get("ev_captured", 0))])
		mark = gt
	if step == 4 and gt > mark + 3.0:
		check("the host's take seen by the guest", c.flags[1].state == "carried" and c.flags[1].carrier != null and c.flags[1].carrier != p, "red %s" % c.flags[1].state)
		_finish()


func _late(g: Game, mp: MP) -> void:
	var c: Ctf = g.ctf
	var p := g.player
	if gt > 3.0:
		var t := Ctf.TEAM_IDS.find(p.team)
		var red: CtfFlag = c.flags[1]
		check("late joiner got the score", c.score == [0, 1], "score %s" % [c.score])
		check("late joiner sees the red flag carried by the host", red.state == "carried" and red.carrier != null and red.carrier != p and mp._actor_key(red.carrier) == 1,
			"red %s by %s" % [red.state, c.name_of(red.carrier)])
		check("late joiner sees the blue flag home", c.flags[0].state == "home")
		check("late joiner has a team and spawned in its castle", t >= 0 and p.alive and TD.castle_dist(TD.castles()[t], p.global_position.x, p.global_position.z) <= 1.0,
			"team %d at %s" % [t, p.global_position.snapped(Vector3.ONE * 0.1)])
		check("late joiner HUD", c.hud.top_bb().contains("Hosta"), c.hud.top_bb().replace("\n", " | ").left(200))
		_finish()
