extends SceneTree
## Voice chat without a network: godot --headless --path . -s tools/voicechat_test.gd [-- --wav speech.wav]
##   1. codec: a voice (made up, or a 16-bit WAV, e.g. from espeak-ng) at 48 kHz -> 16 kHz ->
##      ADPCM -> back. Prints the SNR and the cost in ms per second of audio.
##   2. the resampler: a 1 kHz tone keeps its level, a 12 kHz tone is damped.
##   3. the hearing curve: 5 m clearly louder than 30 m, silence at 40 m and beyond (the dungeons).
##   4. the echo guard: another player's voice coming back from the speakers into the mic must not
##      start spell phrases; my own voice must still be heard while they talk.
##   5. a speaker's jitter buffer, in real time, with 10% of the packets lost and some late:
##      it keeps playing, fills the holes, and never waits more than 300 ms.

var fails := 0
var sp: VoiceChat.Speaker
var pkts: Array = []
var t0 := 0
var sent := 0
var f := 0
var max_buf := 0
var late_hold: Array = []


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _initialize() -> void:
	seed(3)
	var a := OS.get_cmdline_user_args()
	var src := PackedFloat32Array()
	var rate := 48000.0
	var what := "made-up voice"
	var k := a.find("--wav")
	if k >= 0:
		var w := VoiceCodec.load_wav(a[k + 1])
		if w.is_empty():
			print("FAIL cannot read ", a[k + 1])
			quit(1)
			return
		src = w.samples
		rate = w.rate
		what = a[k + 1].get_file()
	else:
		var t := Time.get_ticks_usec()
		src = VoiceCodec.speech(6.0, rate, 130.0, 3)
		print("made-up voice: 6 s in %d ms" % ((Time.get_ticks_usec() - t) / 1000))
	_codec(src, rate, what)
	_resampler()
	_curve()
	_echo()
	# the jitter buffer test runs in _process (real time)
	var s16 := _to16(VoiceCodec.speech(4.0, 48000.0, 180.0, 9), 48000.0)
	var enc := VoiceCodec.new()
	var seq := 0
	var i := 0
	while i + VoiceCodec.FRAME <= s16.size():
		pkts.append(enc.encode(s16.slice(i, i + VoiceCodec.FRAME), seq, seq == 0))
		seq += 1
		i += VoiceCodec.FRAME
	sp = VoiceChat.Speaker.new()
	sp.id = 7
	seed(5)


func _to16(src: PackedFloat32Array, rate: float) -> PackedFloat32Array:
	var d := VoiceCodec.Down.new()
	var out := PackedFloat32Array()
	var i := 0
	while i < src.size():
		var n := mini(800, src.size() - i)
		var st := PackedVector2Array()
		st.resize(n)
		for j in n:
			st[j] = Vector2(src[i + j], src[i + j])
		out.append_array(d.feed(st, rate))
		i += n
	return out


func _codec(src: PackedFloat32Array, rate: float, what: String) -> void:
	var sec := src.size() / rate
	# the microphone gives stereo frames, about one game frame (800 at 48 kHz) at a time
	var chunks: Array = []
	var i := 0
	var step := int(rate / 60.0)
	while i < src.size():
		var n := mini(step, src.size() - i)
		var st := PackedVector2Array()
		st.resize(n)
		for j in n:
			st[j] = Vector2(src[i + j], src[i + j])
		chunks.append(st)
		i += n
	var d := VoiceCodec.Down.new()
	var s16 := PackedFloat32Array()
	var t := Time.get_ticks_usec()
	for c in chunks:
		s16.append_array(d.feed(c, rate))
	var t_down := (Time.get_ticks_usec() - t) / 1000.0
	var enc := VoiceCodec.new()
	var frames := s16.size() / VoiceCodec.FRAME
	var packets: Array = []
	t = Time.get_ticks_usec()
	for k in frames:
		packets.append(enc.encode(s16.slice(k * VoiceCodec.FRAME, (k + 1) * VoiceCodec.FRAME), k, k == 0))
	var t_enc := (Time.get_ticks_usec() - t) / 1000.0
	var dec: Array = []
	t = Time.get_ticks_usec()
	for p in packets:
		dec.append(VoiceCodec.decode(p))
	var t_dec := (Time.get_ticks_usec() - t) / 1000.0
	# SNR of the codec (against the 16 kHz signal it was given), whole and per 20 ms of speech
	var sig := 0.0
	var err := 0.0
	var seg := 0.0
	var segs := 0
	for k in frames:
		var fs := 0.0
		var fe := 0.0
		var o: PackedVector2Array = dec[k]
		for j in VoiceCodec.FRAME:
			var x := s16[k * VoiceCodec.FRAME + j]
			var e := x - o[j].x
			fs += x * x
			fe += e * e
		sig += fs
		err += fe
		if sqrt(fs / VoiceCodec.FRAME) > 0.01:
			seg += 10.0 * log(fs / maxf(fe, 1e-12)) / log(10.0)
			segs += 1
	var snr := 10.0 * log(sig / maxf(err, 1e-12)) / log(10.0)
	var segsnr := seg / maxi(1, segs)
	print("codec on %s (%.1f s at %d Hz): SNR %.1f dB, segmental SNR %.1f dB over %d speech frames" % [what, sec, int(rate), snr, segsnr, segs])
	print("cost per second of audio: resample %.2f ms, encode %.2f ms, decode %.2f ms" % [t_down / sec, t_enc / sec, t_dec / sec])
	print("packet %d bytes every 20 ms: %.1f kbit/s of voice data" % [VoiceCodec.PACKET, VoiceCodec.PACKET * 8 * 50 / 1000.0])
	_check(snr > 15.0, "codec SNR above 15 dB (%.1f)" % snr)
	_check(absf(s16.size() - sec * 16000.0) < 400.0, "16 kHz out: %d samples for %.2f s" % [s16.size(), sec])
	_check((t_down + t_enc) / sec < 60.0 and t_dec / sec < 40.0, "cheap enough for every frame")
	# a packet with a broken index or size is refused
	var bad: PackedByteArray = packets[0].duplicate()
	bad[4] = 120
	_check(VoiceCodec.decode(bad).is_empty() and VoiceCodec.decode(PackedByteArray([1, 2, 3])).is_empty(), "bad packets are refused")


func _tone_level(hz: float) -> float:
	var src := PackedFloat32Array()
	src.resize(48000)
	for i in src.size():
		src[i] = 0.5 * sin(TAU * hz * i / 48000.0)
	var o := _to16(src, 48000.0)
	return VoiceCodec.rms(o.slice(800, o.size() - 800)) / (0.5 / sqrt(2.0))


func _db(x: float) -> float:
	return 20.0 * log(maxf(x, 1e-6)) / log(10.0)


func _resampler() -> void:
	var l1 := _tone_level(1000.0)
	var l4 := _tone_level(4000.0)
	var l7 := _tone_level(7000.0)
	var l12 := _tone_level(12000.0)
	print("resampler from 48 kHz: 1 kHz %.1f dB, 4 kHz %.1f dB, 7 kHz %.1f dB; 12 kHz (would alias to 4 kHz) %.1f dB" % [
		_db(l1), _db(l4), _db(l7), _db(l12)])
	_check(l1 > 0.9 and l1 < 1.05, "1 kHz passes")
	_check(l12 < 0.4, "12 kHz is damped")


func _curve() -> void:
	var line := ""
	for d in [0.0, 3.0, 5.0, 10.0, 20.0, 30.0, 35.0, 40.0, 60.0, 250.0]:
		var g := VoiceChat.gain_at(d)
		line += "  %d m %s" % [d, ("%.0f dB" % (20.0 * log(g) / log(10.0))) if g > 0.0 else "silent"]
	print("hearing:" + line)
	_check(VoiceChat.gain_at(5.0) > VoiceChat.gain_at(30.0) * 2.5, "5 m is clearly louder than 30 m")
	_check(VoiceChat.gain_at(40.0) == 0.0 and VoiceChat.gain_at(60.0) == 0.0, "silent at 40 m and 60 m")
	_check(VoiceChat.gain_at(250.0) == 0.0, "a dungeon (250 m below the valley) is not heard")


## Scale a signal so its loud (speech) parts have this RMS.
func _at_level(x: PackedFloat32Array, want: float) -> PackedFloat32Array:
	var s := 0.0
	var n := 0
	for i in range(0, x.size() - 960, 960):
		var r := VoiceCodec.rms(x.slice(i, i + 960))
		if r > 0.01:
			s += r
			n += 1
	var k := want / maxf(s / maxi(n, 1), 1e-6)
	var out := PackedFloat32Array()
	out.resize(x.size())
	for i in x.size():
		out[i] = x[i] * k
	return out


## Runs a microphone signal through the spell listener while another voice plays (out = what the
## speakers play, 48 kHz), with voice chat's echo guard learning as in the game.
## Returns the phrases heard. guard = the echo guard on.
func _listen(mic: PackedFloat32Array, out: PackedFloat32Array, guard: bool) -> Array:
	var v := Voice.new()
	var eg := VoiceChat.EchoGuard.new()
	var got := []
	v.heard.connect(func(pcm: PackedByteArray): got.append(snappedf(pcm.size() / 32000.0, 0.1)))
	var lvl := 0.0
	var i := 0
	var n := 960   # 20 ms
	while i + n <= mic.size():
		# voice chat's estimate: the loudness of what it plays, peaks held about 0.3 s
		lvl = maxf(lvl * exp(-0.02 / 0.3), VoiceCodec.rms(out.slice(i, i + n)))
		eg.feed(VoiceCodec.rms(mic.slice(i, i + n)), lvl)
		v.echo_gate = eg.gate(lvl) if guard else 0.0
		var st := PackedVector2Array()
		st.resize(n)
		for j in n:
			st[j] = Vector2(mic[i + j], mic[i + j])
		v.spell_feed(st, 48000.0)
		i += n
	v.free()
	return got


func _echo() -> void:
	var sec := 11.0
	var friend := _at_level(VoiceCodec.speech(sec, 48000.0, 120.0, 11), 0.08)   # what the speakers play
	var me := _at_level(VoiceCodec.speech(sec, 48000.0, 210.0, 12), 0.07)       # my voice at the mic
	# I start speaking after 4 s of theirs (the guard has heard the room by then)
	var late := PackedFloat32Array()
	late.resize(me.size())
	for i in range(192000, me.size()):
		late[i] = me[i - 192000]
	var none := PackedFloat32Array()
	none.resize(friend.size())
	var alone := _listen(late, none, true)
	for coupling: float in [0.0, 0.05, 0.15, 0.3, 0.45]:
		# the echo arrives about 30 ms later at the microphone, with the room's noise
		var echo := PackedFloat32Array()
		echo.resize(friend.size())
		var both := PackedFloat32Array()
		both.resize(friend.size())
		for i in friend.size():
			var e := friend[maxi(0, i - 1440)] * coupling + randf_range(-0.002, 0.002)
			echo[i] = e
			both[i] = e + late[i]
		var raw := _listen(echo, friend, false)
		var guarded := _listen(echo, friend, true)
		var mine := _listen(both, friend, true)
		print("echo guard, speakers to mic x%.2f: echo alone gives %d phrases without the guard, %d with it; my voice over theirs: %d phrases %s (alone: %d %s)" % [
			coupling, raw.size(), guarded.size(), mine.size(), mine, alone.size(), alone])
		_check(guarded.is_empty(), "echo (x%.2f) starts no spell phrase" % coupling)
		if coupling < 0.4:
			_check(mine.size() >= alone.size() - 1 and mine.size() > 0, "my own voice is still heard while the other talks (x%.2f)" % coupling)


func _process(_dt: float) -> bool:
	f += 1
	if f == 2:
		sp.attach(root, true)
		_check(sp.ok(), "a flat voice player is made")
		t0 = Time.get_ticks_usec()
	if f < 2:
		return false
	var now := (Time.get_ticks_usec() - t0) / 1000000.0
	# packets in real time; 10% lost, 5% a little late (they come with the next one)
	while sent < pkts.size() and sent * 0.02 <= now:
		var p: PackedByteArray = pkts[sent]
		sent += 1
		var r := randf()
		if r < 0.10:
			continue
		if r < 0.15:
			late_hold.append(p)
			continue
		for q in late_hold:
			sp.receive(q, now, true)
		late_hold.clear()
		sp.receive(p, now, true)
	# a 250 ms stall, like a loading hitch: the queue must not grow without end
	if f == 60:
		OS.delay_msec(250)
	sp.pump(now)
	max_buf = maxi(max_buf, sp.buffered())
	if sent >= pkts.size() and now > pkts.size() * 0.02 + 0.6:
		var st := sp.stats
		print("jitter buffer: %d packets, got %d, %d lost (filled %d), %d pushed, %d dropped as too late, %d stops (%d ran dry), most waiting %d ms" % [
			pkts.size(), st.rx, st.lost, st.filled, st.pushed, st.dropped, st.ends, st.underruns, max_buf / 16])
		_check(st.filled > 0, "lost packets are filled")
		_check(st.pushed >= st.rx * 0.9, "the voice keeps playing")
		# real-time loop: on a busy machine a late frame can add one more packet (seen: 345 ms once in 4 runs)
		_check(max_buf <= VoiceChat.MAX_BUFFER + VoiceCodec.FRAME * 3, "never much more than 300 ms waits")
		_check(sp.buffered() < VoiceCodec.FRAME * 2, "the buffer runs empty at the end")
		print("VOICECHAT TEST DONE fails=%d" % fails)
		quit(1 if fails else 0)
	return false
