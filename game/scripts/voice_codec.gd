class_name VoiceCodec
extends RefCounted
## The voice chat codec (Godot has no Opus): mono 16 kHz, 20 ms frames of 320 samples,
## IMA ADPCM with 4 bits per sample (64 kbit/s).
##
## Packet (165 bytes): seq u16 | predictor s16 | step index u8 (bit 7 = first frame of a talk
## spurt) | 160 bytes of codes (two samples per byte, low nibble first). Each packet carries the
## coder state it starts from, so a lost packet costs only its own 20 ms.
##
## Down: the microphone's mix rate (44.1 or 48 kHz, stereo) to 16 kHz mono. A small smoothing
## kernel (1 3 3 1) and linear interpolation: cheap, and it takes the worst of the aliasing away
## (see tools/voicechat_test.gd for the numbers). Playback needs no GDScript
## resampler: the AudioStreamGenerator runs at 16 kHz and the engine resamples it.

const RATE := 16000
const FRAME := 320
const HEADER := 5
const PACKET := HEADER + FRAME / 2
const START := 128

const STEPS := [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
	50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
	337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552,
	1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484,
	7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385,
	24623, 27086, 29794, 32767]
const INDEX := [-1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8]

# encoder state, carried from frame to frame
var _pred := 0
var _idx := 0
static var _steps := PackedInt32Array(STEPS)
static var _index := PackedInt32Array(INDEX)


## One 20 ms frame (320 floats, -1..1) to a packet.
func encode(s: PackedFloat32Array, seq: int, start := false) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(PACKET)
	var pred := _pred
	var idx := _idx
	out.encode_u16(0, seq & 0xFFFF)
	out.encode_s16(2, pred)
	out[4] = idx | (START if start else 0)
	var steps := _steps
	var index := _index
	var o := HEADER
	var lo := 0
	for i in FRAME:
		var x := s[i]
		var v := 32767 if x >= 1.0 else (-32767 if x <= -1.0 else int(x * 32767.0))
		var diff := v - pred
		var code := 0
		if diff < 0:
			code = 8
			diff = -diff
		var step: int = steps[idx]
		var vp := step >> 3
		if diff >= step:
			code |= 4
			diff -= step
			vp += step
		step >>= 1
		if diff >= step:
			code |= 2
			diff -= step
			vp += step
		step >>= 1
		if diff >= step:
			code |= 1
			vp += step
		if code & 8:
			pred -= vp
			if pred < -32768:
				pred = -32768
		else:
			pred += vp
			if pred > 32767:
				pred = 32767
		idx += index[code]
		if idx < 0:
			idx = 0
		elif idx > 88:
			idx = 88
		if i & 1:
			out[o] = lo | (code << 4)
			o += 1
		else:
			lo = code
	_pred = pred
	_idx = idx
	return out


func reset() -> void:
	_pred = 0
	_idx = 0


static func seq_of(pkt: PackedByteArray) -> int:
	return pkt.decode_u16(0)


static func is_start(pkt: PackedByteArray) -> bool:
	return (pkt[4] & START) != 0


## A packet to 320 stereo frames (both channels the same) for an AudioStreamGenerator.
## Returns [] for a packet that is not well formed.
static func decode(pkt: PackedByteArray) -> PackedVector2Array:
	var out := PackedVector2Array()
	if pkt.size() != PACKET:
		return out
	var pred := pkt.decode_s16(2)
	var idx := pkt[4] & 127
	if idx > 88:
		return out
	out.resize(FRAME)
	var steps := _steps
	var index := _index
	for k in FRAME:
		var b := pkt[HEADER + (k >> 1)]
		var code := (b >> 4) if (k & 1) else (b & 15)
		var step: int = steps[idx]
		var vp := step >> 3
		if code & 4:
			vp += step
		if code & 2:
			vp += step >> 1
		if code & 1:
			vp += step >> 2
		if code & 8:
			pred -= vp
			if pred < -32768:
				pred = -32768
		else:
			pred += vp
			if pred > 32767:
				pred = 32767
		idx += index[code]
		if idx < 0:
			idx = 0
		elif idx > 88:
			idx = 88
		var f := pred / 32768.0
		out[k] = Vector2(f, f)
	return out


## Loudness (RMS) of a frame.
static func rms2(a: PackedVector2Array) -> float:
	var s := 0.0
	for v in a:
		s += v.x * v.x
	return sqrt(s / maxf(1.0, a.size()))


static func rms(a: PackedFloat32Array) -> float:
	var s := 0.0
	for v in a:
		s += v * v
	return sqrt(s / maxf(1.0, a.size()))


# ================================================================ resampler
## Microphone frames (stereo, any mix rate) to 16 kHz mono, keeping its place between calls.
class Down:
	var _tail := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	var _pos := 1.5

	func feed(frames: PackedVector2Array, rate: float) -> PackedFloat32Array:
		var buf := _tail + frames
		var n := buf.size()
		var step := rate / float(VoiceCodec.RATE)
		var out := PackedFloat32Array()
		out.resize(int((n - _pos) / step) + 2)
		var p := _pos
		var k := 0
		var last := n - 2.5
		while p < last:
			# smoothed (1 3 3 1) at the two input samples around p, then linear between them
			var q := p - 0.5
			var i := int(q)
			var f := q - i
			var b := buf[i]
			var c := buf[i + 1]
			var d := buf[i + 2]
			var t0 := buf[i - 1] + (b + c) * 3.0 + d
			var t1 := b + (c + d) * 3.0 + buf[i + 3]
			var r := t0 + (t1 - t0) * f
			out[k] = (r.x + r.y) * 0.0625
			k += 1
			p += step
		out.resize(k)
		_tail = buf.slice(n - 4)
		_pos = p - (n - 4)
		return out


# ================================================================ test signals
## A voice-like test signal (for the fake microphone and the codec test): a buzzing source at
## a speaking pitch through two moving formants (changing vowels), syllables at about 4 per
## second, a hiss for consonants, and pauses between phrases. Mono, -1..1.
static func speech(sec: float, rate: float, f0 := 140.0, seed_n := 1) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_n
	var vowels := [[730.0, 1090.0], [270.0, 2290.0], [300.0, 870.0], [530.0, 1840.0], [570.0, 840.0], [660.0, 1720.0]]
	var n := int(sec * rate)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	var f1 := 500.0
	var f2 := 1500.0
	var t1 := 500.0
	var t2 := 1500.0
	# two resonators (state variable filters)
	var lp1 := 0.0
	var bp1 := 0.0
	var lp2 := 0.0
	var bp2 := 0.0
	var hp_prev := 0.0
	var glot := 0.0
	var syl := -1
	var phrase_len := 1.6
	var pause_len := 0.9
	for i in n:
		var t := i / rate
		var cyc := fmod(t, phrase_len + pause_len)
		var voiced := cyc < phrase_len
		var s_t := cyc * 4.2
		var si := int(s_t)
		if si != syl:
			syl = si
			var v: Array = vowels[rng.randi() % vowels.size()]
			t1 = v[0]
			t2 = v[1]
		var sp := s_t - si
		var env := 0.0
		if voiced:
			env = sin(PI * clampf(sp * 1.15, 0.0, 1.0))
			env = env * env
		f1 += (t1 - f1) * 0.0015
		f2 += (t2 - f2) * 0.0015
		var pitch := f0 * (1.0 + 0.06 * sin(TAU * 0.7 * t) + 0.02 * sin(TAU * 5.3 * t))
		ph += pitch / rate
		if ph >= 1.0:
			ph -= 1.0
		glot += ((1.0 - 2.0 * ph) * env - glot) * 0.3   # a softer buzz than a bare sawtooth
		var src := glot
		# a consonant hiss at the start of some syllables
		var noise := rng.randf_range(-1.0, 1.0)
		var hiss := 0.0
		if voiced and sp < 0.12 and (syl % 3) == 0:
			hiss = (noise - hp_prev) * 0.35
		hp_prev = noise
		var k1 := 2.0 * sin(PI * minf(f1, rate * 0.2) / rate)
		var k2 := 2.0 * sin(PI * minf(f2, rate * 0.2) / rate)
		var q := 0.12
		var hp1 := src - lp1 - q * bp1
		bp1 += k1 * hp1
		lp1 += k1 * bp1
		var hp2 := src - lp2 - q * bp2
		bp2 += k2 * hp2
		lp2 += k2 * bp2
		out[i] = clampf((bp1 * 0.09 + bp2 * 0.06) + hiss + noise * 0.002, -1.0, 1.0)
	return out


## A 16-bit PCM WAV file as mono floats: {rate, samples}, or {} when it cannot be read.
static func load_wav(path: String) -> Dictionary:
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() < 44 or b.slice(0, 4).get_string_from_ascii() != "RIFF":
		return {}
	var p := 12
	var ch := 1
	var rate := 16000
	var bits := 16
	while p + 8 <= b.size():
		var id := b.slice(p, p + 4).get_string_from_ascii()
		var sz := b.decode_u32(p + 4)
		if id == "fmt ":
			ch = b.decode_u16(p + 10)
			rate = b.decode_u32(p + 12)
			bits = b.decode_u16(p + 22)
		elif id == "data":
			if bits != 16:
				return {}
			var n := mini(sz, b.size() - p - 8) / (2 * ch)
			var out := PackedFloat32Array()
			out.resize(n)
			for i in n:
				var o := p + 8 + i * 2 * ch
				var v := b.decode_s16(o)
				if ch == 2:
					v = (v + b.decode_s16(o + 2)) / 2
				out[i] = v / 32768.0
			return {rate = float(rate), samples = out}
		p += 8 + sz + (sz & 1)
	return {}
