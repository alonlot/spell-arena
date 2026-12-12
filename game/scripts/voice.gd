class_name Voice
extends Node
## Push-to-talk recording. The microphone feeds a muted bus with an AudioEffectRecord.
## stop() returns the words as 16 kHz mono 16-bit PCM for the server's speech-to-text.
## Hands-free (spell pages): listen(true) reads the same bus through an AudioEffectCapture, and a
## Vad finds each spoken phrase; heard() gives it as the same PCM.

signal heard(pcm: PackedByteArray)

var _rec: AudioEffectRecord
var _cap: AudioEffectCapture
var _mic: AudioStreamPlayer
var _ok := false
var listening := false
var vad := Vad.new()
var _hold_until := 0


func _ready() -> void:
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


## Hands-free listening on or off (it is paused while push to talk records).
func listen(on: bool) -> void:
	if on == listening or not _ok:
		return
	listening = on
	_cap.clear_buffer()
	vad.reset()


## Ignore the microphone for a while (the game's own speech is playing).
func hold(sec: float) -> void:
	_hold_until = maxi(_hold_until, Time.get_ticks_msec() + int(sec * 1000.0))


## True while a phrase is being spoken (for the HUD).
func hearing() -> bool:
	return listening and vad.speaking


func _process(_dt: float) -> void:
	if not _ok or _cap == null:
		return
	var n := _cap.get_frames_available()
	if n <= 0:
		return
	if not listening or _rec.is_recording_active():
		_cap.clear_buffer()
		return
	var buf := _cap.get_buffer(n)
	if Time.get_ticks_msec() < _hold_until:
		vad.reset()
		return
	for pcm in vad.feed(buf, AudioServer.get_mix_rate()):
		heard.emit(pcm)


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
