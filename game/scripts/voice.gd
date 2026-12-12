class_name Voice
extends Node
## Push-to-talk recording. The microphone feeds a muted bus with an AudioEffectRecord.
## stop() returns the words as 16 kHz mono 16-bit PCM for the server's speech-to-text.

var _rec: AudioEffectRecord
var _mic: AudioStreamPlayer
var _ok := false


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
	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = "Record"
	add_child(_mic)
	_mic.play()
	_ok = AudioServer.get_input_device_list().size() > 0


func available() -> bool:
	return _ok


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
