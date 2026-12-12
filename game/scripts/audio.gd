class_name GameAudio
extends Node
## All sounds are made in code at startup (no sound files). play(name, pos, volume) plays one
## in 3D; shout() lets an enemy speak its spell name with the system text-to-speech voice.

const RATE := 22050
var tts := true
var _streams := {}
var _pool: Array[AudioStreamPlayer3D] = []
var _next := 0
var _hum: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _voice_id := ""
var _shout_t := 0.0


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	_make_all()
	for i in 28:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 6.0
		p.max_distance = 90.0
		p.attenuation_filter_cutoff_hz = 9000.0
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
	print("sounds made in %d ms" % (Time.get_ticks_msec() - t0))


func play(sound: String, pos: Vector3, vol := 1.0) -> void:
	if not _streams.has(sound):
		return
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stream = _streams[sound]
	p.global_position = pos
	p.volume_db = linear_to_db(maxf(vol, 0.001))
	p.pitch_scale = randf_range(0.93, 1.07)
	p.play()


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
