class_name GameAudio
extends Node
## Game sound. Three sources:
##  - generated sound effects in assets/sfx/<category>_g<n>.ogg (tools/gen_sfx.py, ElevenLabs),
##  - recorded CC0 samples in assets/sfx/<category>_<n>.ogg (tools/make_sfx.py, OpenGameArt),
##  - small sounds made in code at startup (UI blips, the weaving hum, a few fallbacks).
## sfx(category, ...) picks a variant (generated ones first, the CC0 ones as extra variety),
## play(name, ...) plays a named event (mapped to a category when one exists).
## Mixing: every sound has a class (priority, distance range, how many may play at once), a
## voice pool steals the least important sound when full, far blasts arrive late (speed of
## sound) and muffled, big blasts duck the ambience, and the reverb follows the listener
## (stone castle yard, woods, open valley). Ambience loops (wind, birds, river, torches, a far
## battle) and a low-health heartbeat follow the listener and the game state by themselves.

const RATE := 22050
const POOL := 48
var tts := true
var _streams := {}
var _pool: Array[AudioStreamPlayer3D] = []
var _prio := PackedInt32Array()
var _cat: Array[String] = []
var _start := PackedFloat64Array()
var _ui: Array[AudioStreamPlayer] = []
var _hum: AudioStreamPlayer
var _wind: AudioStreamPlayer          # old name kept: the valley wind ambience player
var _voice_id := ""
var _shout_t := 0.0
var _bank := {}           # category -> Array[AudioStream], generated variants first
var _gen := {}            # category -> how many of them are generated
var _last := {}           # category -> time (s) of its last start
var _last_i := {}         # category -> last variant index (avoid repeats)
var _loops := 0
var _beams := 0
var _amb := {}            # name -> AudioStreamPlayer
var _amb_vol := {}        # name -> current dB
var _heart_t := 0.0
var _duck := 0.0          # ambience duck in dB (positive = quieter)
var _zone_t := 0.0
var _zone := "field"
var _reverb: AudioEffectReverb
var _inter := 0.0
var _now := 0.0

const CAST := {"fire": "fire_cast", "ice": "charge", "lightning": "zap", "arcane": "charge", "nature": "whoosh", "shadow": "imp_shadow",
	"holy": "heal", "water": "splash", "earth": "whoosh", "wind": "whoosh", "void": "imp_shadow", "blood": "flesh", "chaos": "fire_cast"}
const IMPACT := {"fire": "imp_fire", "ice": "imp_ice", "lightning": "imp_lightning", "arcane": "imp_arcane", "nature": "imp_nature",
	"shadow": "imp_shadow", "holy": "imp_holy", "water": "imp_water", "earth": "imp_earth", "wind": "imp_wind", "void": "imp_void",
	"blood": "imp_blood", "chaos": "imp_arcane"}
## vfx.sfx of a spell: an extra signature layer. Names with @ are made in code.
const SIGNATURE := {"roar": "fire_loop", "crackle": "chain", "chime": "heal", "boom": "boom", "whisper": "whisper", "choir": "@choir",
	"thunder": "thunder", "shatter": "shatter", "splash": "splash", "howl": "@howl"}
## play(name): named events that now have recorded/generated categories. Others stay made in code.
const PLAY := {"swing": "swing", "clang": "hit_armor", "hit": "hit_flesh", "chop": "hit_wood", "rumble": "wall_stone",
	"freeze": "freeze", "hurt": "pain", "bow": "bow", "bow_draw": "bow_draw", "pickup": "pickup", "enchant": "enchant",
	"fizzle": "fizzle", "page": "page", "forged": "forged", "horn": "horn", "explosion": "boom", "zap": "chain"}
## Flight loop per style.
const FLY := {"fire": "fire", "ice": "ice", "lightning": "lightning", "arcane": "arcane", "chaos": "arcane", "shadow": "dark",
	"void": "dark", "blood": "dark", "water": "water", "earth": "earth", "wind": "wind", "nature": "wind", "holy": "holy"}
## Played without position (stereo, on the UI bus).
const FLAT := ["forged", "horn", "fanfare", "heartbeat", "page"]
const VOICES := ["grunt", "pain", "death", "chant", "whisper"]
## Sound classes by category prefix (first match wins):
## [prefix, priority 0..3, unit size m, max distance m, max playing at once, min seconds between starts]
const CLASSES := [
	["boom", 3, 22.0, 420.0, 4, 0.05], ["blast_", 3, 20.0, 400.0, 4, 0.05], ["thunder", 3, 30.0, 500.0, 2, 0.3],
	["cast_", 2, 8.0, 160.0, 5, 0.03], ["chain", 2, 8.0, 160.0, 3, 0.05], ["rain_", 2, 10.0, 200.0, 2, 0.2],
	["wall_", 2, 9.0, 170.0, 2, 0.1], ["summon", 2, 7.0, 140.0, 2, 0.1], ["shield", 2, 5.0, 100.0, 3, 0.06],
	["heal", 2, 5.0, 100.0, 3, 0.06], ["blink", 2, 6.0, 110.0, 2, 0.05], ["shatter", 2, 7.0, 140.0, 3, 0.05],
	["freeze", 2, 6.0, 120.0, 2, 0.05], ["enchant", 2, 4.0, 60.0, 2, 0.05], ["charge", 1, 5.0, 90.0, 3, 0.08],
	["death", 2, 6.0, 110.0, 2, 0.1], ["chant", 1, 5.0, 70.0, 2, 0.5], ["whisper", 1, 4.0, 60.0, 2, 0.4],
	["grunt", 1, 4.0, 70.0, 2, 0.25], ["pain", 1, 4.0, 70.0, 2, 0.2],
	["imp_", 1, 7.0, 140.0, 6, 0.025], ["debris", 1, 8.0, 150.0, 3, 0.05], ["crunch", 1, 8.0, 150.0, 2, 0.05],
	["hit_", 1, 5.0, 90.0, 4, 0.03], ["swing", 1, 4.0, 60.0, 3, 0.03], ["bow", 1, 5.0, 90.0, 3, 0.03],
	["bodyfall", 1, 5.0, 80.0, 3, 0.05], ["step", 0, 2.5, 40.0, 4, 0.04], ["page", 3, 3.0, 50.0, 2, 0.05],
	["", 1, 7.0, 140.0, 4, 0.03],
]


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	_make_all()
	_load_bank()
	_make_buses()
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.bus = "SFX"
		p.attenuation_filter_db = -18.0
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		add_child(p)
		_pool.append(p)
		_prio.append(0)
		_cat.append("")
		_start.append(0.0)
	for i in 6:
		var u := AudioStreamPlayer.new()
		u.bus = "UI"
		add_child(u)
		_ui.append(u)
	_hum = AudioStreamPlayer.new()
	_hum.stream = _streams.hum
	_hum.volume_db = -14.0
	_hum.bus = "UI"
	add_child(_hum)
	_make_ambience()
	# On Linux the voice needs speech-dispatcher; without it Godot has no synthesizer.
	var tts_ok: bool = DisplayServer.get_name() != "headless" and ProjectSettings.get_setting("audio/general/text_to_speech", false)
	if OS.get_name() == "Linux" and not FileAccess.file_exists("/usr/lib/x86_64-linux-gnu/libspeechd.so.2"):
		tts_ok = false
	if tts_ok:
		var v := DisplayServer.tts_get_voices_for_language("en")
		if not v.is_empty():
			_voice_id = v[0]
	var ng := 0
	for c in _gen:
		ng += int(_gen[c])
	print("sounds ready in %d ms, %d sample groups, %d generated sounds" % [Time.get_ticks_msec() - t0, _bank.size(), ng])


func _exit_tree() -> void:
	# stop everything so no playback holds a stream when the game quits
	for c in get_children():
		if c is AudioStreamPlayer3D or c is AudioStreamPlayer:
			c.stop()
			c.stream = null


# ---------------------------------------------------------------- bank and buses
func _load_bank() -> void:
	var old := {}
	for f in ResourceLoader.list_directory("res://assets/sfx/"):
		if not f.ends_with(".ogg"):
			continue
		var base := f.get_basename()
		var cat := base.substr(0, base.rfind("_"))
		var st: AudioStream = load("res://assets/sfx/" + f)
		if st == null:
			continue
		var generated := base.substr(base.rfind("_") + 1).begins_with("g")
		if (cat.begins_with("fly_") or cat.begins_with("beam_") or cat.begins_with("amb_")) and st is AudioStreamOggVorbis:
			(st as AudioStreamOggVorbis).loop = true
		if generated:
			if not _bank.has(cat):
				_bank[cat] = []
			_bank[cat].append(st)
			_gen[cat] = int(_gen.get(cat, 0)) + 1
		else:
			if not old.has(cat):
				old[cat] = []
			old[cat].append(st)
	for cat in old:
		if not _bank.has(cat):
			_bank[cat] = []
			_gen[cat] = 0
		_bank[cat].append_array(old[cat])


func _make_buses() -> void:
	if AudioServer.get_bus_index("SFX") >= 0:
		_reverb = AudioServer.get_bus_effect(AudioServer.get_bus_index("SFX"), 1) as AudioEffectReverb
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "SFX")
	AudioServer.set_bus_send(i, "Master")
	# glue: many spells at once get pressed together instead of piling up into the limiter
	var comp := AudioEffectCompressor.new()
	comp.threshold = -14.0
	comp.ratio = 3.0
	comp.attack_us = 1500.0
	comp.release_ms = 180.0
	AudioServer.add_bus_effect(i, comp)
	_reverb = AudioEffectReverb.new()
	_reverb.room_size = 0.4
	_reverb.damping = 0.7
	_reverb.wet = 0.1
	_reverb.dry = 1.0
	_reverb.spread = 0.8
	_reverb.predelay_msec = 40.0
	AudioServer.add_bus_effect(i, _reverb)
	for n in ["Amb", "UI"]:
		AudioServer.add_bus()
		var k := AudioServer.bus_count - 1
		AudioServer.set_bus_name(k, n)
		AudioServer.set_bus_send(k, "Master")
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -0.5
	AudioServer.add_bus_effect(0, lim)


func has_sfx(cat: String) -> bool:
	return _bank.has(cat) or _streams.has(cat.trim_prefix("@"))


func _class(cat: String) -> Array:
	for c in CLASSES:
		if cat.begins_with(c[0]):
			return c
	return CLASSES[CLASSES.size() - 1]


## A variant of a category: a generated one most of the time, a CC0 one now and then, never the
## same one twice in a row.
func _pick(cat: String) -> AudioStream:
	var arr: Array = _bank.get(cat, [])
	if arr.is_empty():
		return null
	var ng: int = _gen.get(cat, 0)
	var i := 0
	for attempt in 2:
		if ng > 0 and (ng == arr.size() or randf() < 0.8):
			i = randi() % ng
		else:
			i = ng + randi() % (arr.size() - ng)
		if i != int(_last_i.get(cat, -1)) or arr.size() == 1:
			break
	_last_i[cat] = i
	return arr[i]


func _listener() -> Vector3:
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam else Vector3.ZERO


func _listener_dist(pos: Vector3) -> float:
	var cam := get_viewport().get_camera_3d()
	return cam.global_position.distance_to(pos) if cam else 0.0


# ---------------------------------------------------------------- playing
func play(sound: String, pos: Vector3, vol := 1.0) -> void:
	var cat: String = PLAY.get(sound, "")
	if cat != "" and _bank.has(cat):
		sfx(cat, pos, vol)
		return
	if not _streams.has(sound):
		return
	_play_stream(_streams[sound], pos, vol, randf_range(0.93, 1.07), sound)


## One random variant of a sample category. delay in seconds (real time).
func sfx(cat: String, pos: Vector3, vol := 1.0, pitch := 1.0, delay := 0.0) -> void:
	if cat == "step":
		cat = _surface(pos)
	var st: AudioStream
	if cat.begins_with("@"):
		st = _streams.get(cat.substr(1))
	else:
		st = _pick(cat)
	if st == null:
		return
	var pv := pitch * randf_range(0.95, 1.05)
	if delay > 0.01:
		get_tree().create_timer(delay, true, false, true).timeout.connect(func() -> void: _play_stream(st, pos, vol, pv, cat))
	else:
		_play_stream(st, pos, vol, pv, cat)


func _play_stream(st: AudioStream, pos: Vector3, vol: float, pitch: float, cat := "") -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if cat in FLAT:
		var u := _ui[0]
		for x in _ui:
			if not x.playing:
				u = x
				break
		u.stream = st
		u.volume_db = linear_to_db(maxf(vol, 0.001))
		u.pitch_scale = pitch
		u.play()
		return
	var c := _class(cat)
	var prio: int = c[1]
	var maxd: float = c[3]
	if now - float(_last.get(cat, -9.0)) < float(c[5]):
		return
	var d := _listener_dist(pos)
	if d > maxd:
		return
	# how many of this category play now; the oldest one gives its place when too many
	var same := 0
	var oldest := -1
	var free := -1
	var steal := -1
	var steal_score := INF
	for i in _pool.size():
		var p := _pool[i]
		if not p.playing:
			if free < 0:
				free = i
			continue
		if _cat[i] == cat:
			same += 1
			if oldest < 0 or _start[i] < _start[oldest]:
				oldest = i
		if _prio[i] <= prio:
			var score := _prio[i] * 1000.0 + _start[i]
			if score < steal_score:
				steal_score = score
				steal = i
	var k := free
	if same >= int(c[4]):
		k = oldest
	elif k < 0:
		k = steal
	if k < 0:
		return
	_last[cat] = now
	var pl := _pool[k]
	pl.stop()
	pl.stream = st
	pl.global_position = pos
	pl.unit_size = c[2]
	pl.max_distance = maxd
	pl.attenuation_filter_cutoff_hz = 4500.0 if prio >= 3 else 7000.0
	pl.volume_db = linear_to_db(maxf(vol, 0.001))
	pl.pitch_scale = pitch
	pl.play()
	_prio[k] = prio
	_cat[k] = cat
	_start[k] = now


func _style(style: String) -> String:
	if style == "chaos" and randf() < 0.5:
		return ["fire", "lightning", "arcane", "void"][randi() % 4]
	return style


func _style_of(spell: Dictionary) -> String:
	return SpellFx.style_of({}, spell)


# ---------------------------------------------------------------- spell events
func cast_sound(spell: Dictionary, pos: Vector3) -> void:
	var st := _style_of(spell)
	if _bank.has("cast_" + st):
		sfx("cast_" + st, pos, 0.85)
	else:
		sfx(CAST.get(st, "charge"), pos, 0.6)
		sfx("whoosh", pos, 0.5, 0.8)
	var sig: String = SpellFx.look(spell).get("sfx", "auto")
	if SIGNATURE.has(sig):
		sfx(SIGNATURE[sig], pos, 0.5)


func impact_sound(style: String, pos: Vector3, size := 0.4) -> void:
	style = _style(style)
	var v := clampf(0.5 + size * 0.6, 0.45, 1.0)
	sfx(IMPACT.get(style, "imp_arcane"), pos, v, 1.12 - minf(0.25, size * 0.25))
	if style == "ice" and size >= 0.5:
		sfx("shatter", pos, v * 0.5)


func explosion_sound(style: String, pos: Vector3, power: float, sig := "auto") -> void:
	style = _style(style)
	var d := _listener_dist(pos)
	var delay := d / 343.0 if d > 20.0 else 0.0
	var v := clampf(0.55 + power / 10.0, 0.55, 1.0)
	var low := clampf(1.12 - power * 0.035, 0.75, 1.1)
	var blast := "blast_" + style
	if _bank.has(blast):
		sfx(blast, pos, v, low, delay)
		if power >= 5.0:
			sfx("boom", pos, v * 0.7, low * 0.92, delay)
		else:
			sfx(IMPACT.get(style, "imp_arcane"), pos, v * 0.6, 1.0, delay)
	else:
		sfx("boom", pos, v, low, delay)
		sfx(IMPACT.get(style, "imp_arcane"), pos, v * 0.8, 1.0, delay * 0.9)
	match style:
		"earth", "void":
			sfx("debris", pos, v * 0.6, 1.0, delay + 0.2)
		"ice":
			sfx("shatter", pos, v * 0.7, 1.0, delay + 0.05)
		"lightning":
			if power >= 6.0:
				sfx("thunder", pos, v * 0.8, 1.0, delay + 0.15)
		"water", "blood":
			sfx("splash", pos, v * 0.5, 1.0, delay)
	if SIGNATURE.has(sig) and sig != "boom":
		sfx(SIGNATURE[sig], pos, v * 0.6, 1.0, delay)
	if power >= 3.0:
		var near := clampf(1.0 - d / 120.0, 0.2, 1.0)
		duck(minf(10.0, 2.0 + power) * near, delay)


## A beam: a loop that follows parent (or stays at pos) for dur seconds.
func beam_start(style: String, pos: Vector3, dur := 1.5, parent: Node3D = null) -> void:
	var cat := "beam_fire" if style == "fire" else "beam_lightning" if style == "lightning" else "beam_energy"
	var st := _pick(cat)
	if st == null or _beams >= 4 or _listener_dist(pos) > 120.0:
		sfx("cast_" + style if _bank.has("cast_" + style) else "zap", pos, 0.6)
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX"
	p.unit_size = 6.0
	p.max_distance = 120.0
	p.volume_db = -30.0
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	p.pitch_scale = {"shadow": 0.75, "void": 0.65, "holy": 1.2, "ice": 1.15, "water": 0.9, "nature": 0.85, "blood": 0.8,
		"earth": 0.7, "wind": 1.1}.get(style, 1.0)
	if parent and parent.is_inside_tree():
		parent.add_child(p)
	else:
		add_child(p)
		p.global_position = pos
	_beams += 1
	p.tree_exiting.connect(func() -> void: _beams -= 1)
	p.play(randf() * 2.0)
	var tw := p.create_tween()
	tw.tween_property(p, "volume_db", -2.0, 0.08)
	tw.tween_interval(maxf(0.1, dur - 0.3))
	tw.tween_property(p, "volume_db", -40.0, 0.3)
	tw.tween_callback(p.queue_free)


func zone_sound(style: String, pos: Vector3) -> void:
	style = _style(style)
	sfx(IMPACT.get(style, "imp_arcane"), pos, 0.6, 0.8)
	sfx("whoosh", pos, 0.4, 0.7)
	if style == "fire":
		sfx("fire_loop", pos, 0.5)


func chain_sound(pos: Vector3) -> void:
	sfx("chain", pos, 0.9)
	sfx("imp_lightning", pos, 0.5)


## A rain of fire, ice, ... over an area (the falling drops make their own impact sounds).
func rain_sound(style: String, pos: Vector3, dur := 2.0) -> void:
	var cat := "rain_ice" if style in ["ice", "water", "wind"] else "rain_fire"
	sfx(cat, pos + Vector3(0, 6, 0), 0.8, 1.0, 0.25)
	if dur > 3.0:
		sfx(cat, pos + Vector3(0, 6, 0), 0.6, 0.95, 0.25 + dur * 0.5)
	if style == "lightning":
		sfx("thunder", pos, 0.6, 1.0, 0.4)


## A wall rising: stone for earth-like styles, ice for ice, a humming barrier for the others.
func wall_sound(style: String, pos: Vector3) -> void:
	match style:
		"ice":
			sfx("wall_ice", pos)
		"fire", "arcane", "holy", "lightning", "shadow", "void", "chaos", "blood", "wind", "water":
			sfx("wall_energy", pos)
		_:
			sfx("wall_stone", pos)


func shield_sound(pos: Vector3, reflect := false) -> void:
	sfx("shield_up", pos, 0.8)
	if reflect:
		sfx("gong", pos, 0.35)


## Something hit a magic shield.
func shield_hit(pos: Vector3, vol := 0.8) -> void:
	sfx("shield_hit", pos, vol)


func summon_sound(pos: Vector3) -> void:
	sfx("summon", pos, 0.9)


func blink_sound(from: Vector3, to: Vector3) -> void:
	sfx("blink", from, 0.7)
	sfx("blink", to, 0.9, 1.15)


## A looping flight sound that follows a projectile. Returns null when too many play.
func flight_loop(style: String, shape: String, parent: Node3D) -> AudioStreamPlayer3D:
	if _loops >= 6:
		return null
	if parent.is_inside_tree() and _listener_dist(parent.global_position) > 90.0:
		return null
	var g: String = "fire" if shape == "meteor" else FLY.get(style, "arcane")
	var st := _pick("fly_" + g)
	if st == null:
		st = _streams.flight
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX"
	p.unit_size = 4.0
	p.max_distance = 60.0
	p.volume_db = -4.0
	p.attenuation_filter_cutoff_hz = 7000.0
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	p.pitch_scale = randf_range(0.92, 1.08) * (0.8 if shape == "meteor" else 1.0)
	parent.add_child(p)
	if p.is_inside_tree():
		p.play(randf() * 3.0)
	else:
		p.autoplay = true
	_loops += 1
	p.tree_exiting.connect(func() -> void: _loops -= 1)
	return p


# ---------------------------------------------------------------- people
## Wordless voices: grunt (attack effort), pain, death, chant (wizard incantation), whisper
## (enemy sorcerer casting).
func voice(kind: String, pos: Vector3, vol := 1.0) -> void:
	if not VOICES.has(kind):
		return
	sfx(kind, pos, vol, randf_range(0.94, 1.06) * (0.92 if kind == "death" else 1.0))


func footstep(pos: Vector3, vol := 0.6, armored := false) -> void:
	sfx("step_armor" if armored else _surface(pos), pos, vol)


func body_fall(pos: Vector3, armored := true) -> void:
	if armored:
		sfx("bodyfall", pos, 0.8)
	else:
		sfx("bodyfall", pos, 0.5, 1.2)


## Short fanfare when a wave is beaten (also played by itself when the game's wave ends).
func wave_cleared() -> void:
	sfx("fanfare", Vector3.ZERO, 0.7)


## Lower the ambience for a moment (big blasts).
func duck(db: float, delay := 0.0) -> void:
	if delay > 0.01:
		get_tree().create_timer(delay, true, false, true).timeout.connect(func() -> void: _duck = maxf(_duck, db))
	else:
		_duck = maxf(_duck, db)


func _surface(pos: Vector3) -> String:
	if pos.y > 150.0:
		return "step_stone" if _bank.has("step_stone") else "step"   # dungeons
	var c := TD.CASTLE
	if TD.rect_dist(pos.x, pos.z, c.x, c.z, c.hw, c.hd) <= 0.0:
		return "step_stone" if _bank.has("step_stone") else "step"
	if absf(pos.x - TD.BRIDGE_X) < 3.5 and absf(pos.z - TD.bridge_z()) < 9.0:
		return "step_wood" if _bank.has("step_wood") else "step"
	if Vector2(pos.x - TD.VILLAGE.x, pos.z - TD.VILLAGE.z).length() < TD.VILLAGE.r:
		return "step_stone" if randf() < 0.6 else "step_grass"
	return "step_grass" if _bank.has("step_grass") else "step"


func hum(on: bool) -> void:
	if on and not _hum.playing:
		_hum.play()
	elif not on:
		_hum.stop()


## True while an enemy's spoken spell name may still be playing (hands-free listening ignores it).
func speaking() -> bool:
	return _shout_t > Time.get_ticks_msec()


func shout(text: String, _pos: Vector3) -> void:
	if not tts or _voice_id == "" or _shout_t > Time.get_ticks_msec():
		return
	_shout_t = Time.get_ticks_msec() + 2500
	DisplayServer.tts_stop()
	DisplayServer.tts_speak(text, _voice_id, 60, 0.8, 1.05)
	# hands-free spell pages must not hear the enemy say a spell name
	if Game.I and Game.I.voice:
		Game.I.voice.hold(0.4 + text.length() * 0.09)


# ---------------------------------------------------------------- ambience, reverb, heartbeat
const AMB := ["amb_wind", "amb_forest", "amb_river", "amb_torch", "amb_battle"]


func _make_ambience() -> void:
	for n in AMB:
		var p := AudioStreamPlayer.new()
		p.bus = "Amb"
		var st := _pick(n)
		p.stream = st if st else (_streams.wind if n == "amb_wind" else null)
		p.volume_db = -60.0
		add_child(p)
		_amb[n] = p
		_amb_vol[n] = -60.0
		if p.stream:
			p.play(randf() * 10.0)
	_wind = _amb.amb_wind


func _process(dt: float) -> void:
	_now += dt
	_duck = maxf(0.0, _duck - dt * 6.0)
	var ai := AudioServer.get_bus_index("Amb")
	if ai >= 0:
		AudioServer.set_bus_volume_db(ai, -_duck)
	_zone_t -= dt
	if _zone_t <= 0.0:
		_zone_t = 0.25
		_update_zones()
	for n in _amb:
		var p: AudioStreamPlayer = _amb[n]
		if p.stream == null:
			continue
		p.volume_db = lerpf(p.volume_db, float(_amb_vol[n]), minf(1.0, dt * 1.5))
	_update_game(dt)


func _update_zones() -> void:
	if _dungeon_zones():
		return
	var l := _listener()
	var c := TD.CASTLE
	var in_castle := 1.0 - clampf(TD.rect_dist(l.x, l.z, c.x, c.z, c.hw, c.hd) / 14.0, 0.0, 1.0)
	var forest := 0.0
	for f in TD.FORESTS:
		var d := Vector2(l.x - f.x, l.z - f.z).length()
		forest = maxf(forest, clampf(1.0 - (d - f.r * 0.7) / 35.0, 0.0, 1.0))
	var water := minf(absf(l.z - TD.river_z(l.x)), Vector2(l.x - TD.LAKE.x, l.z - TD.LAKE.z).length() - TD.LAKE.r)
	var river := clampf(1.0 - water / 45.0, 0.0, 1.0)
	var high := clampf((l.y - 8.0) / 25.0, 0.0, 1.0)
	_amb_vol.amb_wind = lerpf(-20.0, -11.0, high) - in_castle * 5.0 - forest * 3.0
	_amb_vol.amb_forest = lerpf(-34.0, -13.0, forest) - in_castle * 10.0
	_amb_vol.amb_river = lerpf(-60.0, -11.0, river * river)
	_amb_vol.amb_torch = lerpf(-60.0, -15.0, in_castle * in_castle)
	_amb_vol.amb_battle = -60.0
	var g := Game.I
	if g and g.mode == "battle" and g.state == "playing":
		var n := 0
		for a in g.actors:
			if a is Enemy:
				n += 1
		if n > 0:
			_amb_vol.amb_battle = lerpf(-30.0, -17.0, clampf(n / 14.0, 0.0, 1.0))
	# reverb: stone yard (long, bright), woods (short, dull), open valley (dry)
	var z := "castle" if in_castle > 0.85 else "forest" if forest > 0.6 else "field"
	if z != _zone and _reverb:
		_zone = z
		var tw := create_tween().set_parallel()
		var room := {"castle": 0.72, "forest": 0.45, "field": 0.3}
		var wet := {"castle": 0.2, "forest": 0.12, "field": 0.07}
		var damp := {"castle": 0.35, "forest": 0.85, "field": 0.65}
		tw.tween_property(_reverb, "room_size", room[z], 1.2)
		tw.tween_property(_reverb, "wet", wet[z], 1.2)
		tw.tween_property(_reverb, "damping", damp[z], 1.2)


## Game state that needs no call from the game: the heartbeat at low health and the fanfare
## when a wave is beaten.
func _update_game(dt: float) -> void:
	var g := Game.I
	if g == null or g.player == null:
		return
	var p: Actor = g.player
	var f := p.hp / maxf(1.0, p.max_hp)
	if g.state == "playing" and p.alive and f < 0.3:
		_heart_t -= dt
		if _heart_t <= 0.0:
			_heart_t = lerpf(0.62, 1.05, f / 0.3)
			sfx("heartbeat", Vector3.ZERO, lerpf(0.9, 0.35, f / 0.3), lerpf(1.08, 1.0, f / 0.3))
	else:
		_heart_t = 0.0
	if g.mode == "battle" and g.wave > 0 and g.intermission > _inter + 1.0:
		wave_cleared()
	_inter = g.intermission


# ---------------------------------------------------------------- synthesis
var _seed := 1


func _rnd() -> float:
	_seed = (_seed * 1103515245 + 12345) & 0x7fffffff
	return float(_seed) / float(0x3fffffff) - 1.0


func _wav(samples: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	var b := PackedByteArray()
	b.resize(samples.size() * 2)
	var peak := 0.001
	for s in samples:
		peak = maxf(peak, absf(s))
	var g := 0.9 / peak
	for i in samples.size():
		b.encode_s16(i * 2, int(clampf(samples[i] * g, -1.0, 1.0) * 32000.0))
	w.data = b
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = samples.size()
	return w


## Noise through a band filter whose center moves from f0 to f1. env(t) shapes the volume.
func _noise(dur: float, f0: float, f1: float, q: float, env: Callable) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var bp := 0.0
	for i in n:
		var t := float(i) / n
		var f := lerpf(f0, f1, t)
		var k := 2.0 * sin(PI * minf(f, RATE * 0.45) / RATE)
		var x := _rnd()
		# state variable filter
		lp += k * bp
		var hp := x - lp - q * bp
		bp += k * hp
		out[i] = bp * env.call(t)
	return out


func _tone(dur: float, partials: Array, env: Callable, sweep := 1.0) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := PackedFloat32Array()
	ph.resize(partials.size())
	for i in n:
		var t := float(i) / n
		var s := 0.0
		for j in partials.size():
			var pr: Array = partials[j]
			var f: float = pr[0] * lerpf(1.0, sweep, t)
			ph[j] += TAU * f / RATE
			s += sin(ph[j]) * pr[1] * exp(-t * float(pr[2]) * dur)
		out[i] = s * env.call(t)
	return out


func _mix(a: PackedFloat32Array, b: PackedFloat32Array, gb := 1.0, offset := 0) -> PackedFloat32Array:
	var n := maxi(a.size(), b.size() + offset)
	var out := a.duplicate()
	out.resize(n)
	for i in b.size():
		out[i + offset] += b[i] * gb
	return out


func _make_all() -> void:
	var swell := func(t: float) -> float: return sin(PI * t) ** 1.5
	var att := func(t: float) -> float: return minf(1.0, t * 30.0) * exp(-t * 4.0)
	_streams.swing = _wav(_noise(0.28, 600, 2600, 0.6, swell))
	_streams.whoosh = _wav(_noise(0.5, 300, 1500, 0.5, swell))
	_streams.jump = _wav(_noise(0.18, 300, 700, 0.8, swell))
	_streams.clang = _wav(_mix(_tone(0.7, [[523, 1.0, 6], [1288, 0.6, 9], [2210, 0.4, 12], [3170, 0.25, 15]], _dec(1.0)),
		_noise(0.05, 3000, 2000, 0.3, _dec(8.0)), 1.5))
	_streams.hit = _wav(_mix(_tone(0.25, [[140, 1.0, 10], [90, 0.8, 8]], _dec(2.0), 0.6), _noise(0.12, 1800, 400, 0.5, _dec(6.0)), 1.2))
	_streams.thud = _wav(_mix(_tone(0.3, [[70, 1.0, 8], [110, 0.5, 12]], _dec(1.0), 0.7), _noise(0.15, 900, 200, 0.7, _dec(10.0)), 0.8))
	_streams.chop = _wav(_mix(_streams_raw_thud(), _noise(0.08, 4000, 1500, 0.4, _dec(12.0)), 1.0))
	_streams.cast = _wav(_mix(_tone(0.6, [[330, 0.6, 2], [495, 0.4, 3], [660, 0.3, 4]], swell, 1.8), _noise(0.6, 2000, 6000, 0.3, swell), 0.4))
	_streams.chime = _wav(_tone(1.2, [[880, 1.0, 3], [1320, 0.5, 4], [1760, 0.4, 5], [2640, 0.2, 6]], att))
	_streams.zap = _wav(_crackle(0.45))
	_streams.explosion = _wav(_mix(_noise(1.6, 900, 80, 0.9, func(t): return minf(1.0, t * 80.0) * exp(-t * 3.5)),
		_tone(1.0, [[48, 1.0, 3], [36, 0.8, 2]], _dec(1.0), 0.6), 0.9))
	_streams.rumble = _wav(_noise(1.8, 120, 60, 1.0, swell))
	_streams.freeze = _wav(_mix(_noise(0.8, 5000, 8000, 0.15, _dec(4.0)), _tone(0.8, [[1760, 0.5, 4], [2350, 0.4, 5], [3520, 0.3, 6]], att), 0.6))
	_streams.hurt = _wav(_mix(_tone(0.3, [[160, 1.0, 4], [240, 0.5, 5]], swell, 0.7), _noise(0.3, 700, 400, 1.2, swell), 0.5))
	_streams.bow = _wav(_mix(_tone(0.35, [[110, 1.0, 9], [220, 0.6, 11], [330, 0.4, 14]], _dec(1.0), 0.97), _noise(0.25, 800, 3000, 0.5, swell), 0.6))
	_streams.bow_draw = _wav(_noise(0.3, 300, 500, 0.08, func(t): return (0.5 + 0.5 * sin(t * 90.0)) * sin(PI * t)))
	_streams.pickup = _wav(_mix(_tone(0.25, [[660, 1.0, 6]], att), _tone(0.4, [[990, 1.0, 5]], att), 1.0, int(RATE * 0.09)))
	_streams.enchant = _wav(_mix(_tone(1.0, [[440, 0.6, 1], [660, 0.5, 2], [880, 0.4, 2]], swell, 2.0), _noise(1.0, 3000, 8000, 0.2, swell), 0.5))
	_streams.fizzle = _wav(_noise(0.5, 3000, 600, 0.4, _dec(5.0)))
	_streams.page = _wav(_noise(0.35, 2500, 4500, 0.7, func(t): return absf(sin(t * 22.0)) * sin(PI * t)))
	var arp := PackedFloat32Array()
	for k in 4:
		arp = _mix(arp, _tone(0.7, [[[523, 659, 784, 1047][k], 1.0, 4], [[523, 659, 784, 1047][k] * 2.0, 0.3, 6]], att), 1.0, int(RATE * 0.1 * k))
	_streams.forged = _wav(arp)
	_streams.blip_on = _wav(_tone(0.09, [[880, 1.0, 0]], swell))
	_streams.blip_off = _wav(_tone(0.09, [[587, 1.0, 0]], swell))
	_streams.horn = _wav(_tone(1.6, [[196, 1.0, 0], [392, 0.7, 0], [588, 0.4, 0], [784, 0.25, 0]],
		func(t): return minf(1.0, t * 8.0) * minf(1.0, (1.0 - t) * 4.0)))
	_streams.hum = _wav(_tone(2.0, [[110, 0.6, 0], [111.0, 0.6, 0], [165, 0.3, 0], [220.5, 0.2, 0]], func(_t): return 1.0), true)
	var w := _noise(6.0, 300, 300, 1.4, func(t): return 0.6 + 0.4 * sin(t * TAU * 2.0) * sin(t * TAU * 3.0))
	# cross-fade the ends so the loop has no click
	var m := int(RATE * 0.5)
	for i in m:
		var k := float(i) / m
		w[i] = w[i] * k + w[w.size() - m + i] * (1.0 - k)
	w.resize(w.size() - m)
	_streams.wind = _wav(w, true)
	# flight loop: a soft rushing tone with a slow wobble
	var fl := _noise(2.0, 700, 700, 0.9, func(t): return 0.7 + 0.3 * sin(t * TAU * 6.0))
	fl = _mix(fl, _tone(2.0, [[180, 0.25, 0], [270, 0.15, 0]], func(_t): return 1.0), 1.0)
	var fm := int(RATE * 0.3)
	for i in fm:
		var k := float(i) / fm
		fl[i] = fl[i] * k + fl[fl.size() - fm + i] * (1.0 - k)
	fl.resize(fl.size() - fm)
	_streams.flight = _wav(fl, true)
	# signature voices
	_streams.choir = _wav(_mix(_tone(2.2, [[261.6, 0.6, 0], [329.6, 0.5, 0], [392, 0.5, 0], [523.2, 0.3, 0], [264, 0.3, 0], [395, 0.3, 0]], swell),
		_noise(2.2, 900, 1200, 0.25, swell), 0.25))
	_streams.whisper = _wav(_noise(1.6, 2500, 1800, 0.35, func(t): return sin(PI * t) * (0.5 + 0.5 * absf(sin(t * 40.0)))))
	_streams.howl = _wav(_noise(2.0, 300, 900, 0.06, func(t): return sin(PI * t) * (0.7 + 0.3 * sin(t * 18.0))))


func _dec(k: float) -> Callable:
	return func(t: float) -> float: return exp(-t * k)


func _streams_raw_thud() -> PackedFloat32Array:
	return _tone(0.25, [[90, 1.0, 10], [140, 0.5, 14]], func(t): return exp(-t * 2.0), 0.7)


func _crackle(dur: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var v := 0.0
	var hold := 0
	for i in n:
		if hold <= 0:
			v = _rnd()
			hold = 1 + int(absf(_rnd()) * 30.0)
		hold -= 1
		var t := float(i) / n
		out[i] = v * (0.6 + 0.4 * sign(sin(t * 300.0))) * exp(-t * 3.0)
	return out


# ---------------------------------------------------------------- dungeons
## Underground: the vale ambience gives way to the dungeon's own bed (cave wind, crypt drone or
## lapping water), drips fall close by, something growls far off, and the reverb opens into a
## long stone echo. dungeon.gd calls set_dungeon(theme) on the way in and set_dungeon("") out.
const DG_AMB := {"caves": "amb_cave", "crypt": "amb_crypt", "ruins": "amb_flood"}
const DG_VERB := {"caves": [0.9, 0.32, 0.35], "crypt": [0.8, 0.27, 0.5], "ruins": [0.86, 0.3, 0.42]}
var dungeon_theme := ""
var _dg_drip_t := 2.0
var _dg_growl_t := 12.0


func set_dungeon(theme: String) -> void:
	dungeon_theme = theme
	for n in DG_AMB.values():
		if not _amb.has(n):
			var p := AudioStreamPlayer.new()
			p.bus = "Amb"
			p.stream = _pick(n)
			p.volume_db = -60.0
			add_child(p)
			_amb[n] = p
			_amb_vol[n] = -60.0
	_zone_t = 0.0


func _dungeon_zones() -> bool:
	for n in DG_AMB.values():
		if _amb_vol.has(n):
			_amb_vol[n] = -60.0
	if dungeon_theme == "":
		return false
	for n in AMB:
		_amb_vol[n] = -60.0
	var mine: String = DG_AMB.get(dungeon_theme, "amb_crypt")
	if _amb.has(mine):
		_amb_vol[mine] = -13.0
		var p: AudioStreamPlayer = _amb[mine]
		if p.stream and not p.playing:
			p.play(randf() * 8.0)
	var z := "dg_" + dungeon_theme
	if z != _zone and _reverb:
		_zone = z
		var v: Array = DG_VERB.get(dungeon_theme, [0.85, 0.3, 0.45])
		var tw := create_tween().set_parallel()
		tw.tween_property(_reverb, "room_size", v[0], 1.5)
		tw.tween_property(_reverb, "wet", v[1], 1.5)
		tw.tween_property(_reverb, "damping", v[2], 1.5)
	var l := _listener()
	_dg_drip_t -= 0.25
	if _dg_drip_t <= 0.0:
		_dg_drip_t = randf_range(1.5, 4.5) if dungeon_theme != "ruins" else randf_range(0.8, 2.5)
		sfx("drip", l + Vector3(randf_range(-9, 9), 3.0, randf_range(-9, 9)), randf_range(0.5, 1.0), randf_range(0.85, 1.25))
	_dg_growl_t -= 0.25
	if _dg_growl_t <= 0.0:
		_dg_growl_t = randf_range(18.0, 40.0)
		var a := randf() * TAU
		sfx("growl", l + Vector3(cos(a) * 30.0, 0.0, sin(a) * 30.0), 0.7, randf_range(0.8, 1.1))
	return true


## A looping 3D sound attached to a node (a portal hum); null if the sound is missing.
func loop_on(node: Node3D, cat: String, vol_db := -6.0, max_d := 30.0) -> AudioStreamPlayer3D:
	var st := _pick(cat)
	if st == null:
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX"
	p.volume_db = vol_db
	p.max_distance = max_d
	p.unit_size = 4.0
	node.add_child(p)
	p.play()
	return p
