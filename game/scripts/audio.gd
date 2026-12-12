class_name GameAudio
extends Node
## Two kinds of sounds: recorded CC0 samples in assets/sfx (sfx(category, ...) picks a random
## variant) and sounds made in code at startup (play(name, ...)). Spell sounds are layered per
## element style, far blasts arrive late (speed of sound), and a reverb bus gives them a tail.
## shout() lets an enemy speak its spell name with the system text-to-speech voice.

const RATE := 22050
var tts := true
var _streams := {}
var _pool: Array[AudioStreamPlayer3D] = []
var _next := 0
var _hum: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _voice_id := ""
var _shout_t := 0.0
var _bank := {}           # category -> Array[AudioStream]
var _loops := 0

const CAST := {"fire": "fire_cast", "ice": "charge", "lightning": "zap", "arcane": "charge", "nature": "whoosh", "shadow": "imp_shadow",
	"holy": "heal", "water": "splash", "earth": "whoosh", "wind": "whoosh", "void": "imp_shadow", "blood": "flesh", "chaos": "fire_cast"}
const IMPACT := {"fire": "imp_fire", "ice": "imp_ice", "lightning": "imp_lightning", "arcane": "imp_arcane", "nature": "imp_nature",
	"shadow": "imp_shadow", "holy": "heal", "water": "imp_water", "earth": "imp_earth", "wind": "imp_wind", "void": "imp_shadow",
	"blood": "flesh", "chaos": "imp_arcane"}
## vfx.sfx of a spell: an extra signature layer. Names that are not files are made in code.
const SIGNATURE := {"roar": "fire_loop", "crackle": "zap", "chime": "heal", "boom": "boom", "whisper": "@whisper", "choir": "@choir",
	"thunder": "thunder", "shatter": "shatter", "splash": "splash", "howl": "@howl"}


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	_make_all()
	_load_bank()
	_make_buses()
	for i in 40:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 7.0
		p.max_distance = 140.0
		p.attenuation_filter_cutoff_hz = 9000.0
		p.attenuation_filter_db = -18.0
		p.bus = "SFX"
		add_child(p)
		_pool.append(p)
	_hum = AudioStreamPlayer.new()
	_hum.stream = _streams.hum
	_hum.volume_db = -14.0
	add_child(_hum)
	_wind = AudioStreamPlayer.new()
	_wind.stream = _streams.wind
	_wind.volume_db = -20.0
	_wind.autoplay = true
	add_child(_wind)
	# On Linux the voice needs speech-dispatcher; without it Godot has no synthesizer.
	var tts_ok: bool = DisplayServer.get_name() != "headless" and ProjectSettings.get_setting("audio/general/text_to_speech", false)
	if OS.get_name() == "Linux" and not FileAccess.file_exists("/usr/lib/x86_64-linux-gnu/libspeechd.so.2"):
		tts_ok = false
	if tts_ok:
		var v := DisplayServer.tts_get_voices_for_language("en")
		if not v.is_empty():
			_voice_id = v[0]
	print("sounds ready in %d ms, %d sample groups" % [Time.get_ticks_msec() - t0, _bank.size()])


func play(sound: String, pos: Vector3, vol := 1.0) -> void:
	if not _streams.has(sound):
		return
	_play_stream(_streams[sound], pos, vol, randf_range(0.93, 1.07))


func _play_stream(st: AudioStream, pos: Vector3, vol: float, pitch: float) -> void:
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stream = st
	p.global_position = pos
	p.volume_db = linear_to_db(maxf(vol, 0.001))
	p.pitch_scale = pitch
	p.play()


func _load_bank() -> void:
	for f in ResourceLoader.list_directory("res://assets/sfx/"):
		if not f.ends_with(".ogg"):
			continue
		var cat := f.get_basename()
		cat = cat.substr(0, cat.rfind("_"))
		var st: AudioStream = load("res://assets/sfx/" + f)
		if st == null:
			continue
		if not _bank.has(cat):
			_bank[cat] = []
		_bank[cat].append(st)


func _make_buses() -> void:
	if AudioServer.get_bus_index("SFX") >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "SFX")
	AudioServer.set_bus_send(i, "Master")
	var rv := AudioEffectReverb.new()
	rv.room_size = 0.55
	rv.damping = 0.6
	rv.wet = 0.14
	rv.dry = 1.0
	rv.spread = 0.8
	AudioServer.add_bus_effect(i, rv)
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -0.5
	AudioServer.add_bus_effect(0, lim)


func has_sfx(cat: String) -> bool:
	return _bank.has(cat) or _streams.has(cat.trim_prefix("@"))


## One random variant of a sample category. delay in seconds (real time).
func sfx(cat: String, pos: Vector3, vol := 1.0, pitch := 1.0, delay := 0.0) -> void:
	var st: AudioStream
	if cat.begins_with("@"):
		st = _streams.get(cat.substr(1))
	elif _bank.has(cat):
		var arr: Array = _bank[cat]
		st = arr[randi() % arr.size()]
	if st == null:
		return
	var pv := pitch * randf_range(0.94, 1.06)
	if delay > 0.01:
		get_tree().create_timer(delay, true, false, true).timeout.connect(func() -> void: _play_stream(st, pos, vol, pv))
	else:
		_play_stream(st, pos, vol, pv)


func _listener_dist(pos: Vector3) -> float:
	var cam := get_viewport().get_camera_3d()
	return cam.global_position.distance_to(pos) if cam else 0.0


func _style_of(spell: Dictionary) -> String:
	return SpellFx.style_of({}, spell)


func cast_sound(spell: Dictionary, pos: Vector3) -> void:
	var st := _style_of(spell)
	if st == "chaos":
		st = ["fire", "lightning", "arcane", "void"][randi() % 4]
	sfx(CAST.get(st, "charge"), pos, 0.6)
	sfx("whoosh", pos, 0.5, 0.8)
	play("cast", pos, 0.35)
	var sig: String = SpellFx.look(spell).get("sfx", "auto")
	if SIGNATURE.has(sig):
		sfx(SIGNATURE[sig], pos, 0.7)


func impact_sound(style: String, pos: Vector3, size := 0.4) -> void:
	if style == "chaos":
		style = ["fire", "lightning", "arcane", "void"][randi() % 4]
	var v := clampf(0.45 + size * 0.6, 0.4, 1.0)
	sfx(IMPACT.get(style, "imp_arcane"), pos, v, 1.15 - minf(0.3, size * 0.3))
	if style == "ice" and size >= 0.5:
		sfx("shatter", pos, v * 0.6)


func explosion_sound(style: String, pos: Vector3, power: float, sig := "auto") -> void:
	if style == "chaos":
		style = ["fire", "lightning", "arcane", "void"][randi() % 4]
	var d := _listener_dist(pos)
	var delay := d / 343.0 if d > 20.0 else 0.0
	var v := clampf(0.5 + power / 10.0, 0.5, 1.0)
	var low := clampf(1.15 - power * 0.04, 0.7, 1.1)
	sfx("boom", pos, v, low, delay)
	sfx(IMPACT.get(style, "imp_arcane"), pos, v * 0.8, 1.0, delay * 0.9)
	if power >= 6.0:
		play("explosion", pos, v * 0.7)
	match style:
		"earth", "void":
			sfx("debris", pos, v * 0.7, 1.0, delay + 0.15)
			sfx("crunch", pos, v * 0.5, low, delay)
		"ice":
			sfx("shatter", pos, v * 0.8, 1.0, delay + 0.05)
		"lightning":
			if power >= 4.0:
				sfx("thunder", pos, v, 1.0, delay + 0.1)
		"fire":
			sfx("fire_loop", pos, v * 0.4, 1.0, delay + 0.1)
		"water", "blood":
			sfx("splash", pos, v * 0.7, 1.0, delay)
	if SIGNATURE.has(sig):
		sfx(SIGNATURE[sig], pos, v * 0.8, 1.0, delay)


func beam_start(style: String, pos: Vector3) -> void:
	sfx("beam", pos, 0.8)
	if style == "fire":
		sfx("fire_cast", pos, 0.5)
	elif style == "lightning":
		sfx("zap", pos, 0.6)


func zone_sound(style: String, pos: Vector3) -> void:
	sfx(IMPACT.get(style, "imp_arcane"), pos, 0.6, 0.8)
	sfx("whoosh", pos, 0.5, 0.7)
	if style == "fire":
		sfx("fire_loop", pos, 0.6)


func chain_sound(pos: Vector3) -> void:
	sfx("zap", pos, 0.9)
	sfx("imp_lightning", pos, 0.6)


## A looping flight sound that follows a projectile. Returns null when too many play.
func flight_loop(style: String, shape: String, parent: Node3D) -> AudioStreamPlayer3D:
	if _loops >= 6:
		return null
	var st: AudioStream
	if style == "fire" or shape == "meteor":
		var arr: Array = _bank.get("fire_loop", [])
		if not arr.is_empty():
			st = (arr[0] as AudioStream).duplicate()
			if st is AudioStreamOggVorbis:
				st.loop = true
	if st == null:
		st = _streams.flight
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX"
	p.unit_size = 4.0
	p.max_distance = 50.0
	p.volume_db = -6.0
	p.pitch_scale = {"lightning": 1.6, "ice": 1.3, "shadow": 0.7, "void": 0.6, "earth": 0.75, "wind": 1.2, "holy": 1.4}.get(style, 1.0) * randf_range(0.95, 1.05)
	p.autoplay = true
	parent.add_child(p)
	_loops += 1
	p.tree_exiting.connect(func() -> void: _loops -= 1)
	return p


func hum(on: bool) -> void:
	if on and not _hum.playing:
		_hum.play()
	elif not on:
		_hum.stop()


func shout(text: String, _pos: Vector3) -> void:
	if not tts or _voice_id == "" or _shout_t > Time.get_ticks_msec():
		return
	_shout_t = Time.get_ticks_msec() + 2500
	DisplayServer.tts_stop()
	DisplayServer.tts_speak(text, _voice_id, 60, 0.8, 1.05)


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
