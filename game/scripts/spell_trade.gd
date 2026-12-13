class_name SpellTrade
extends Node
## Spell pages between players in a network game. A child of MP named "Trade" (same node path on
## every computer, so it has its own RPCs).
##
## Offer: look at a wizard near you and press O (or use "Give a page" in the pause menu): the open
## page goes to the host, which checks it (rate limit, size, both players in the match and near each
## other, at most MAX_WAITING offers waiting for one player) and cleans it like any spell from
## another computer (MP.validate: the spell server's schema, else spell_rules.gd). Only the clean copy
## goes on to the other player, who sees the offer and presses Y (accept) or N (decline). On accept
## the page is copied into their book (cleaned once more on their side). The offering player hears
## the answer. Offers wait OFFER_TTL seconds.
##
## Torn pages (PvP): the host remembers the last forged spell each wizard cast (not the built-in
## preset spells). When one wizard defeats another, the winner may tear that page out of the
## loser's book (TORN_CHANCE): it comes as an offer they can keep (Y) or leave (N).
## Enemy wizards of the battle and the dungeons only cast preset spells, so they drop no pages.

const OFFER_RANGE := 14.0
const OFFER_TTL := 30.0
const MAX_WAITING := 3
const RATE := 0.25            # offers per second per player (one every 4 s) ...
const BURST := 3.0            # ... with a small burst
const TORN_CHANCE := 0.5

var torn_chance := TORN_CHANCE
var offers := {}              # host: offer id -> {from, to, spell, t}
var incoming: Array = []      # this computer: [{id, from, spell, torn, t}], oldest first
var last_cast := {}           # host: peer id -> the last forged spell that wizard cast (clean)
var diag := {sent = 0, refused = [], accepted = 0, declined = 0, torn = 0, received = 0}
var _next := 1
var _bucket := {}             # host: peer -> [tokens, time]


func mp() -> MP:
	return get_parent() as MP


func g() -> Game:
	return Game.I


static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0


func has_offer() -> bool:
	return not incoming.is_empty()


# ---------------------------------------------------------------- offering (any computer)
## O: offer the open page to the wizard in front of you.
func offer_open_page() -> void:
	var sp: Dictionary = g().page_spell()
	if sp.is_empty():
		g().ui.ptt("bad", "Turn to a spell page first. Then look at a wizard and press [b]O[/b] to offer it.")
		return
	var to := look_target()
	if to <= 0:
		g().ui.ptt("bad", "Look at a wizard near you (within %d m) and press [b]O[/b] to offer [b]%s[/b]." % [int(OFFER_RANGE), sp.name])
		return
	offer(to, sp)


## The joined wizard closest to the middle of the view, near enough to trade. 0 when none.
func look_target() -> int:
	var p := g().player
	var eye := p.eye()
	var fwd := -p.camera.global_transform.basis.z
	var best := 0
	var best_dot := 0.8
	for id in mp().peers:
		var rp: RemotePlayer = mp().peers[id]
		if not is_instance_valid(rp) or not rp.alive:
			continue
		var d := rp.center() - eye
		if d.length() > OFFER_RANGE:
			continue
		var dot := fwd.dot(d.normalized())
		if dot > best_dot:
			best_dot = dot
			best = id
	return best


## Wizards in the match (id -> name), for the pause menu list.
func players() -> Dictionary:
	var out := {}
	for id in mp().info:
		if id != mp().my_id() and (id == 1 or mp().peers.has(id)):
			out[id] = String(mp().info[id].get("name", "?"))
	return out


func offer(to: int, spell: Dictionary) -> void:
	if not mp().active or mp().phase != "game":
		g().ui.ptt("bad", "Spell pages can be offered in a network game only.")
		return
	var sp := spell.duplicate(true)
	for k in SpellStore.LOCAL_KEYS:
		sp.erase(k)
	sp.erase("soundUrls")
	var js := JSON.stringify(sp)
	diag.sent = int(diag.sent) + 1
	g().ui.ptt("ok", "You offer [b]%s[/b] to [b]%s[/b] ..." % [sp.get("name", "?"), mp().info.get(to, {}).get("name", "?")])
	g().ui.ptt_idle_later(3.0)
	if mp().is_host:
		_host_offer(1, to, js)
	else:
		offer_up.rpc_id(1, to, js)


## Test hook: send raw text as an offer (bad or oversized offers must be refused by the host).
func offer_raw(to: int, js: String) -> void:
	if mp().is_host:
		_host_offer(1, to, js)
	else:
		offer_up.rpc_id(1, to, js)


# ---------------------------------------------------------------- host: checks and relay
@rpc("any_peer", "call_remote", "reliable")
func offer_up(to: int, js: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not mp().is_host or not mp().info.has(id):
		return
	_host_offer(id, to, js.left(MP.MAX_SPELL_JSON + 1))


func _host_offer(from: int, to: int, js: String) -> void:
	var why := _check(from, to, js)
	if why == "":
		var res: Dictionary = await mp().validate(js, "spell")
		var j := JSON.new()
		var raw = j.data if j.parse(js) == OK else null
		var spell: Dictionary = res.get("spell", {})
		if spell.is_empty() or not (raw is Dictionary) or not (raw.get("effects") is Array) or (raw.effects as Array).is_empty():
			why = "that page cannot be read"
		elif not mp().info.has(to) or not mp().info.has(from):
			why = "that wizard has left"
		else:
			var oid := _next
			_next += 1
			offers[oid] = {from = from, to = to, spell = spell, t = now()}
			print("net: %s offers %s to %s" % [_name(from), spell.name, _name(to)])
			_deliver(to, oid, _name(from), JSON.stringify(spell), false)
			return
	diag.refused.append(why)
	print("net: offer from %s refused: %s" % [_name(from), why])
	_tell(from, "refused", why, _name(to))


## Host: "" when the offer may go on, else why not.
func _check(from: int, to: int, js: String) -> String:
	var m := mp()
	if m.phase != "game":
		return "not in a match"
	if not _allow(from):
		return "too many offers, wait a moment"
	if js.length() > MP.MAX_SPELL_JSON:
		return "that page is too big"
	if to == from or not m.info.has(to) or (to != 1 and not m.peers.has(to)):
		return "no such wizard"
	var waiting := 0
	for o in offers.values():
		if o.to == to:
			waiting += 1
	if waiting >= MAX_WAITING:
		return "%s has too many offers waiting" % _name(to)
	var a = _pos(from)
	var b = _pos(to)
	if a == null or b == null or (a as Vector3).distance_to(b) > OFFER_RANGE + 4.0:
		return "%s is too far away" % _name(to)
	return ""


func _pos(pid: int):
	if pid == 1:
		return g().player.global_position
	var rp = mp().peers.get(pid)
	return rp.global_position if rp != null and is_instance_valid(rp) else null


func _name(pid: int) -> String:
	return String(mp().info.get(pid, {}).get("name", "?"))


func _allow(pid: int) -> bool:
	var t := now()
	var b: Array = _bucket.get(pid, [BURST, t])
	b[0] = minf(BURST, float(b[0]) + (t - float(b[1])) * RATE)
	b[1] = t
	var ok := float(b[0]) >= 1.0
	if ok:
		b[0] = float(b[0]) - 1.0
	_bucket[pid] = b
	return ok


func _deliver(to: int, oid: int, from_name: String, js: String, torn: bool) -> void:
	if to == 1:
		_got_offer(oid, from_name, js, torn)
	else:
		offer_down.rpc_id(to, oid, from_name, js, torn)


@rpc("any_peer", "call_remote", "reliable")
func answer_up(oid: int, yes: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if mp().is_host:
		_host_answer(id, oid, yes)


func _host_answer(from: int, oid: int, yes: bool) -> void:
	var o = offers.get(oid)
	if o == null or int(o.to) != from:
		return
	offers.erase(oid)
	if yes:
		diag.accepted = int(diag.accepted) + 1
	else:
		diag.declined = int(diag.declined) + 1
	print("net: %s %s %s" % [_name(from), "accepts" if yes else "declines", o.spell.name])
	if int(o.from) > 0 and mp().info.has(int(o.from)):
		_tell(int(o.from), "accepted" if yes else "declined", String(o.spell.name), _name(from))


func _tell(pid: int, kind: String, what: String, who: String) -> void:
	if pid == 1:
		told(kind, what, who)
	elif mp().info.has(pid):
		told.rpc_id(pid, kind, what, who)


# ---------------------------------------------------------------- torn pages (host)
## Host: a wizard cast a spell (clean). Forged spells only: the presets are in every book already.
func note_cast(pid: int, spell: Dictionary) -> void:
	if not mp().is_host or spell.is_empty():
		return
	for k in g().presets:
		if String(g().presets[k].name) == String(spell.get("name", "")):
			return
	last_cast[pid] = spell


## Host: a wizard (victim) fell to another wizard's spell (killer). The winner may get a torn page.
func wizard_slain(victim: int, killer: int) -> void:
	if not mp().is_host or victim == killer or killer <= 0 or not mp().info.has(killer):
		return
	var sp := SpellStore.clean_spell(last_cast.get(victim, {}), false)
	if sp.is_empty() or randf() >= torn_chance:
		return
	var oid := _next
	_next += 1
	offers[oid] = {from = 0, to = killer, spell = sp, t = now()}
	diag.torn = int(diag.torn) + 1
	print("net: %s tears %s from %s's book" % [_name(killer), sp.name, _name(victim)])
	_deliver(killer, oid, _name(victim), JSON.stringify(sp), true)


## Host: the peer id of a wizard actor (1 = the host's own), 0 for anything else.
func pid_of(a) -> int:
	if a == null or not is_instance_valid(a):
		return 0
	if a == g().player:
		return 1
	if a is RemotePlayer:
		return a.peer_id
	return 0


# ---------------------------------------------------------------- receiving (any computer)
@rpc("authority", "call_remote", "reliable")
func offer_down(oid: int, from_name: String, js: String, torn: bool) -> void:
	_got_offer(oid, from_name, js, torn)


func _got_offer(oid: int, from_name: String, js: String, torn: bool) -> void:
	if js.length() > MP.MAX_SPELL_JSON:
		return
	# cleaned again here: never trust what comes over the network
	var j := JSON.new()
	var spell := SpellStore.clean_spell(j.data if j.parse(js) == OK else null, false)
	if spell.is_empty():
		return
	if incoming.size() >= MAX_WAITING * 2:
		incoming.pop_front()
	incoming.append({id = oid, from = MP._clean_chat(from_name).left(24), spell = spell, torn = torn, t = now()})
	diag.received = int(diag.received) + 1
	g().audio.play("page", g().player.center(), 0.7)
	_refresh()


## Y / N: answer the oldest offer.
func answer(yes: bool) -> void:
	if incoming.is_empty():
		return
	var o: Dictionary = incoming.pop_front()
	if yes:
		var sp: Dictionary = o.spell
		var have := g().pages_index(sp) >= 0
		if have:
			g().ui.toast("[b]%s[/b] is already in your book" % sp.name)
		else:
			g().add_spell(sp.duplicate(true), "", ("torn from " if o.torn else "from ") + String(o.from))
			g().ui.toast("Written into your spellbook: [b]%s[/b] (%s %s)" % [sp.name, "torn from" if o.torn else "from", o.from])
			g().audio.play("forged", g().player.center())
	if mp().active:
		if mp().is_host:
			_host_answer(1, int(o.id), yes)
		else:
			answer_up.rpc_id(1, int(o.id), yes)
	_refresh()


@rpc("authority", "call_remote", "reliable")
func told(kind: String, what: String, who: String) -> void:
	var w := MP._clean_chat(what).left(80)
	var n := MP._clean_chat(who).left(24)
	match kind:
		"accepted":
			g().ui.feed("[b]%s[/b] took your page [b]%s[/b]." % [n, w])
		"declined":
			g().ui.feed("[b]%s[/b] did not take your page [b]%s[/b]." % [n, w])
		"expired":
			g().ui.feed("[b]%s[/b] did not answer your offer of [b]%s[/b]." % [n, w])
		"refused":
			diag.refused.append(w)
			g().ui.ptt("bad", "Your offer did not go through: %s." % w)


func _refresh() -> void:
	if incoming.is_empty():
		g().ui.trade_offer("")
		return
	var o: Dictionary = incoming[0]
	var sp: Dictionary = o.spell
	var what := "[color=%s][b]%s[/b][/color]%s · %s · mana %d" % [sp.colors[0], sp.name,
		(" [i](%s)[/i]" % sp.meaning) if String(sp.get("meaning", "")) != "" else "", String(sp.element).capitalize(), int(sp.manaCost)]
	var head := ("You tear a page from [b]%s[/b]'s spellbook:" % o.from) if o.torn else ("[b]%s[/b] offers you a spell page:" % o.from)
	var keys := "[b]Y[/b] keep it    [b]N[/b] leave it" if o.torn else "[b]Y[/b] accept    [b]N[/b] decline"
	g().ui.trade_offer("%s\n%s\n%s%s" % [head, what, keys, ("   (%d more waiting)" % (incoming.size() - 1)) if incoming.size() > 1 else ""])


func _process(_dt: float) -> void:
	var t := now()
	if mp().is_host and not offers.is_empty():
		for oid in offers.keys():
			var o: Dictionary = offers[oid]
			if t - float(o.t) > OFFER_TTL:
				offers.erase(oid)
				if int(o.from) > 0 and mp().info.has(int(o.from)):
					_tell(int(o.from), "expired", String(o.spell.name), _name(int(o.to)))
	if not incoming.is_empty() and t - float(incoming[0].t) > OFFER_TTL + 2.0:
		incoming.pop_front()
		_refresh()
	if not mp().active and (not incoming.is_empty() or not offers.is_empty()):
		incoming.clear()
		offers.clear()
		last_cast.clear()
		_bucket.clear()
		_refresh()
