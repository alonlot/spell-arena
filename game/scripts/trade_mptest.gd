extends Node
## Spell trading checks inside the co-op network test (mptest.gd adds this node as "TradeTest" for the
## host and client roles; it only acts in co-op). See spell_trade.gd.
##   host:   walks next to the client and offers it a page; later gives it a torn page (chance 1);
##           accepts the page the client offers (a far too strong one: it must arrive clamped).
##   client: accepts every offer; offers the host a too strong page, then an oversized one, one
##           that is not JSON and one too many (rate limit): those three must be refused by the host.
## mptest.gd adds report() to its PASS / FAIL line.

const OFFER := {"name": "Pagina Probatio", "element": "water", "meaning": "Test Page", "colors": ["#40a0ff", "#ffffff"],
	"effects": [{"type": "projectile", "speed": 30, "damage": 10}]}
const TORN := {"name": "Folium Laceratum", "element": "shadow", "colors": ["#6020a0", "#200030"],
	"effects": [{"type": "explosion", "at": "aim", "radius": 3, "damage": 20}]}
const CHEAT := {"name": "Cheat Page", "element": "fire", "manaCost": 1, "cooldown": 0,
	"effects": [{"type": "explosion", "at": "aim", "radius": 60, "damage": 9999}]}

var role := ""
var gt := -1.0
var step := 0
var accepted: Array = []


func _ready() -> void:
	name = "TradeTest"
	var a := OS.get_cmdline_user_args()
	role = a[a.find("--mptest") + 1]


## The offers run before 3 s: from then on the voice chat test walks the client 5 to 60 m away.
func _physics_process(dt: float) -> void:
	var g: Game = Game.I
	var mp: MP = g.mp
	if mp.phase != "game" or mp.mode != "coop":
		return
	gt = maxf(gt, 0.0) + dt
	var tr: SpellTrade = g.trade
	# accept every offer that arrives
	while tr.has_offer():
		var o: Dictionary = tr.incoming[0]
		accepted.append(String(o.spell.name))
		print("MPTEST %s trade: got %s from %s (torn %s), accepting" % [role, o.spell.name, o.from, o.torn])
		tr.answer(true)
	if role == "host":
		var cid := 0
		for id in mp.peers:
			cid = id
		if cid == 0:
			return
		if step == 0 and gt > 1.0:
			step = 1
			var rp: RemotePlayer = mp.peers[cid]
			g.player.global_position = rp.global_position + Vector3(2.0, 0.0, 0.0)
		if step == 1 and gt > 1.4:
			step = 2
			print("MPTEST host trade: offering %s to the client" % OFFER.name)
			tr.offer(cid, OFFER)
		if step == 2 and gt > 7.0:
			step = 3
			tr.torn_chance = 1.0
			tr.note_cast(1, TORN)
			tr.wizard_slain(1, cid)   # as if the client had defeated the host in PvP
	elif role == "client":
		if step == 0 and gt > 2.0:
			step = 1
			tr.offer(1, CHEAT)
			tr.offer_raw(1, "{\"name\": \"" + "x".repeat(MP.MAX_SPELL_JSON + 100) + "\"}")
			tr.offer_raw(1, "{ this is not a spell")
			tr.offer_raw(1, JSON.stringify(OFFER))


func report() -> Array:
	var g: Game = Game.I
	var tr: SpellTrade = g.trade
	var fails := []
	if g.mp.mode != "coop":
		return fails
	var names := g.pages.map(func(s): return s.name)
	print("MPTEST %s trade: book %s, accepted %s, diag %s" % [role, names, accepted, JSON.stringify(tr.diag)])
	if role == "client":
		if not names.has(OFFER.name):
			fails.append("trade: the offered page is not in the client's book")
		if not names.has(TORN.name):
			fails.append("trade: the torn page is not in the client's book")
		var why := " | ".join(tr.diag.refused)
		if not (why.contains("too big") and why.contains("cannot be read") and why.contains("too many")):
			fails.append("trade: the bad offers were not all refused (%s)" % why)
	else:
		var cheat = null
		for sp in g.pages:
			if sp.name == CHEAT.name:
				cheat = sp
		if cheat == null:
			fails.append("trade: the client's page did not reach the host")
		else:
			var ex: Dictionary = cheat.effects[0]
			print("MPTEST host trade: the client's page arrived clamped: damage %.1f radius %.1f mana %d" % [ex.damage, ex.radius, cheat.manaCost])
			if float(ex.damage) > 80.0 or float(ex.radius) > 14.0 or float(cheat.manaCost) < 20.0:
				fails.append("trade: the client's page was not clamped")
		if tr.diag.refused.size() < 3:
			fails.append("trade: the host refused %d bad offers (3 expected)" % tr.diag.refused.size())
		if int(tr.diag.accepted) < 3 or int(tr.diag.torn) < 1:
			fails.append("trade: accepted %d (3 expected), torn %d" % [tr.diag.accepted, tr.diag.torn])
	return fails
