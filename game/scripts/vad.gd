class_name Vad
extends RefCounted
## Voice activity detection for hands-free spell pages.
## feed() takes microphone frames, finds where speech starts and stops against the room's noise,
## and returns each finished phrase as 16 kHz mono 16-bit PCM (with a short lead-in, so the first
## sound of the word is not cut).

const CHUNK := 320            # 20 ms at 16 kHz
const PRE_ROLL := 18          # chunks kept before speech starts (360 ms)
const START_CHUNKS := 3       # loud chunks in a row to start (60 ms)
const END_CHUNKS := 28        # quiet chunks in a row to end (560 ms)
const MIN_CHUNKS := 12        # shorter phrases are dropped (240 ms of sound)
const MAX_CHUNKS := 200       # a longer "phrase" is steady noise: dropped, and the floor goes up (4 s)
const CALIBRATE := 25         # chunks after reset that only learn the room (500 ms)
const ABS_MIN := 0.012        # quietest speech level (RMS, 0..1)

var floor_rms := 0.004        # the room's noise level, it follows slowly
var speaking := false
var level := 0.0              # the last chunk's level, for the HUD meter
var gate := 0.0               # a level speech must pass as well (voice chat's echo guard)
var phrase_rms := 0.0         # mean level of the last finished phrase

var _acc := PackedFloat32Array()   # 16 kHz samples not yet in a chunk
var _phase := 0.0
var _pre: Array = []               # PackedFloat32Array chunks
var _cur: Array = []
var _loud := 0
var _quiet := 0
var _len := 0
var _sum := 0.0
var _calib := CALIBRATE


func reset() -> void:
	_acc.clear()
	_pre.clear()
	_cur.clear()
	_loud = 0
	_quiet = 0
	_len = 0
	_calib = CALIBRATE
	speaking = false


## frames: stereo frames at mix_rate. Returns finished phrases (PackedByteArray, 16 kHz s16 mono).
func feed(frames: PackedVector2Array, mix_rate: float) -> Array:
	var out: Array = []
	var step := mix_rate / 16000.0
	var i := _phase
	var n := frames.size()
	while i < n:
		var f := frames[int(i)]
		_acc.append((f.x + f.y) * 0.5)
		i += step
	_phase = i - n
	while _acc.size() >= CHUNK:
		var c := _acc.slice(0, CHUNK)
		_acc = _acc.slice(CHUNK)
		var done := _chunk(c)
		if not done.is_empty():
			out.append(done)
	return out


func _chunk(c: PackedFloat32Array) -> PackedByteArray:
	var sum := 0.0
	for v in c:
		sum += v * v
	var rms := sqrt(sum / c.size())
	level = rms
	var on := maxf(maxf(floor_rms * 3.2, ABS_MIN), gate)
	var off := maxf(maxf(floor_rms * 2.0, ABS_MIN * 0.7), gate * 0.75)
	if _calib > 0:
		_calib -= 1
		floor_rms = lerpf(floor_rms, rms, 0.3)
		return PackedByteArray()
	if not speaking:
		# the floor follows the room: down fast, up slowly (so speech does not raise it much)
		floor_rms = lerpf(floor_rms, rms, 0.25 if rms < floor_rms else 0.01)
		_pre.append(c)
		if _pre.size() > PRE_ROLL:
			_pre.pop_front()
		_loud = _loud + 1 if rms > on else 0
		if _loud >= START_CHUNKS:
			speaking = true
			_cur = _pre.duplicate()
			_pre.clear()
			_quiet = 0
			_len = _loud
			_sum = 0.0
		return PackedByteArray()
	_cur.append(c)
	_len += 1
	_sum += rms
	_quiet = _quiet + 1 if rms < off else 0
	if _len >= MAX_CHUNKS:
		# steady noise, not a spoken name: learn it
		floor_rms = maxf(floor_rms, _sum / _len * 0.9)
		_end()
		return PackedByteArray()
	if _quiet >= END_CHUNKS:
		var chunks := _cur
		var voiced := _len - _quiet
		phrase_rms = _sum / maxf(1.0, voiced)
		_end()
		if voiced < MIN_CHUNKS:
			return PackedByteArray()
		return _pcm(chunks)
	return PackedByteArray()


func _end() -> void:
	speaking = false
	_loud = 0
	_len = 0
	_cur = []


static func _pcm(chunks: Array) -> PackedByteArray:
	var n := 0
	for c in chunks:
		n += c.size()
	var out := PackedByteArray()
	out.resize(n * 2)
	var o := 0
	for c in chunks:
		for v in c:
			out.encode_s16(o, int(clampf(v, -1.0, 1.0) * 32767.0))
			o += 2
	return out
