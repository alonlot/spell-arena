class_name Voice
extends Node
## Push-to-talk recording. The microphone feeds a muted bus with an AudioEffectRecord.
## stop() returns the words as 16 kHz mono 16-bit PCM for the server's speech-to-text.
## Hands-free (spell pages): listen(true) reads the same bus through an AudioEffectCapture, and a
## Vad finds each spoken phrase; heard() gives it as the same PCM.
## The capture has one reader, so the frames are read here once per frame and handed to every
## user: the spell listener, and voice chat (mic_frames, while tap is on).
## Echo guard: while other players' voices come out of the speakers, echo_gate (set by voice
## chat, see VoiceChat.EchoGuard) raises the level a phrase needs, and a phrase that starts during
## their speech must be louder than it, so their words cannot cast spells.
## Tests: "--fakemic speech[:pitch]" or "--fakemic file.wav" feeds a made-up voice (or a 16-bit
## WAV, looped) instead of the microphone, also headless.

signal heard(pcm: PackedByteArray)
signal mic_frames(frames: PackedVector2Array, mix_rate: float)

var _rec: AudioEffectRecord
var _cap: AudioEffectCapture
var _mic: AudioStreamPlayer
var _ok := false
var listening := false
var vad := Vad.new()
var tap := false              # voice chat wants the microphone frames
var echo_gate := 0.0          # level of the other players' voices that may come back into the mic
var echo_drops := 0           # phrases ignored as echo
var _phrase_echo := 0.0
var _hold_until := 0
var _fake := PackedFloat32Array()
var _fake_rate := 16000.0
var _fake_pos := 0.0
var _fake_t := -1


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var fk := a.find("--fakemic")
	if fk >= 0:
		use_fake(a[fk + 1] if fk + 1 < a.size() else "speech")
	if DisplayServer.get_name() == "headless":
		return
	var idx := AudioServer.get_bus_index("Record")
	if idx < 0:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, "Record")
		AudioServer.set_bus_mute(idx, true)
		AudioServer.add_bus_effect(idx, AudioEffectRecord.new())
	_rec = AudioServer.get_bus_effect(idx, 0)
	for k in AudioServer.get_bus_effect_count(idx):
		if AudioServer.get_bus_effect(idx, k) is AudioEffectCapture:
			_cap = AudioServer.get_bus_effect(idx, k)
	if _cap == null:
		_cap = AudioEffectCapture.new()
		_cap.buffer_length = 0.5
		AudioServer.add_bus_effect(idx, _cap)
	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = "Record"
	add_child(_mic)
	_mic.play()
	_ok = AudioServer.get_input_device_list().size() > 0


func available() -> bool:
	return _ok


## A microphone (or the test's made-up one) gives frames.
func mic_ok() -> bool:
	return _ok or not _fake.is_empty()


## Tests: a made-up voice ("speech" or "speech:<pitch Hz>") or a 16-bit WAV file replaces the mic.
func use_fake(src: String) -> void:
	if src.begins_with("speech"):
		var f0 := float(src.get_slice(":", 1)) if src.contains(":") else 140.0
		_fake_rate = 16000.0
		_fake = VoiceCodec.speech(10.0, _fake_rate, f0, int(f0))
	else:
		var w := VoiceCodec.load_wav(src)
		if w.is_empty():
			push_error("fakemic: cannot read %s" % src)
			return
		_fake_rate = w.rate
		_fake = w.samples
	_fake_pos = 0.0
	_fake_t = -1
	print("voice: fake microphone %s (%.1f s)" % [src, _fake.size() / _fake_rate])


## Hands-free listening on or off (it is paused while push to talk records).
func listen(on: bool) -> void:
	if on == listening or not _ok:
		return
	listening = on
	if _cap:
		_cap.clear_buffer()
	vad.reset()


## Ignore the microphone for a while (the game's own speech is playing).
func hold(sec: float) -> void:
	_hold_until = maxi(_hold_until, Time.get_ticks_msec() + int(sec * 1000.0))


## True while a phrase is being spoken (for the HUD).
func hearing() -> bool:
	return listening and vad.speaking


func _process(_dt: float) -> void:
	var rate := AudioServer.get_mix_rate()
	var buf := PackedVector2Array()
	if not _fake.is_empty():
		buf = _fake_frames(rate)
		if _cap:
			_cap.clear_buffer()
	elif _ok and _cap:
		var n := _cap.get_frames_available()
		if n <= 0:
			return
		var spell := listening and not _rec.is_recording_active()
		if not spell and not tap:
			_cap.clear_buffer()
			return
		buf = _cap.get_buffer(n)
	if buf.is_empty():
		return
	if tap:
		mic_frames.emit(buf, rate)
	# the spell listener (hands-free pages)
	if not listening or not _ok or _rec.is_recording_active():
		return
	if Time.get_ticks_msec() < _hold_until:
		vad.reset()
		return
	spell_feed(buf, rate)


## The spell listener's share of the microphone: phrases to heard(), echo of voice chat left out.
func spell_feed(buf: PackedVector2Array, rate: float) -> void:
	vad.gate = echo_gate
	var was := vad.speaking
	for pcm in vad.feed(buf, rate):
		# a phrase that began while the others spoke must be clearly louder than their echo
		if _phrase_echo > 0.0 and vad.phrase_rms < _phrase_echo * 1.2:
			echo_drops += 1
			print("voice: a phrase heard during voice chat was taken for echo (%.3f < %.3f)" % [vad.phrase_rms, _phrase_echo * 1.2])
			continue
		heard.emit(pcm)
	if vad.speaking and not was:
		_phrase_echo = echo_gate
	elif not vad.speaking:
		_phrase_echo = 0.0


## The made-up microphone: as many frames as real time asks for (looped, linear resampling).
func _fake_frames(rate: float) -> PackedVector2Array:
	var now := Time.get_ticks_usec()
	if _fake_t < 0:
		_fake_t = now
		return PackedVector2Array()
	var n := mini(int((now - _fake_t) * rate / 1000000.0), int(rate * 0.25))
	_fake_t += int(n * 1000000.0 / rate)
	if n <= 0:
		return PackedVector2Array()
	var out := PackedVector2Array()
	out.resize(n)
	var step := _fake_rate / rate
	var m := _fake.size()
	var p := _fake_pos
	for i in n:
		var j := int(p)
		var f := p - j
		var v := _fake[j] + (_fake[(j + 1) % m] - _fake[j]) * f
		out[i] = Vector2(v, v)
		p += step
		if p >= m:
			p -= m
	_fake_pos = p
	return out


func start() -> void:
	if not _ok:
		return
	if not _mic.playing:
		_mic.play()
	_rec.set_recording_active(true)


func stop() -> PackedByteArray:
	var out := PackedByteArray()
	if not _ok or not _rec.is_recording_active():
		return out
	_rec.set_recording_active(false)
	var wav: AudioStreamWAV = _rec.get_recording()
	if wav == null or wav.format != AudioStreamWAV.FORMAT_16_BITS:
		return out
	var data := wav.data
	var ch := 2 if wav.stereo else 1
	var frame_bytes := 2 * ch
	var frames := data.size() / frame_bytes
	var step := float(wav.mix_rate) / 16000.0
	var n := int(frames / step)
	out.resize(n * 2)
	for i in n:
		var f := int(i * step) * frame_bytes
		var v := data.decode_s16(f)
		if ch == 2:
			v = (v + data.decode_s16(f + 2)) / 2
		out.encode_s16(i * 2, v)
	return out
