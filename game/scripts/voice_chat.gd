class_name VoiceChat
extends Node
## Proximity voice chat in network games (co-op, PvP arena, practice, dungeons).
##
## The way of a voice
##   microphone -> Voice.mic_frames (the same single reading the spell listener uses) ->
##   16 kHz mono (VoiceCodec.Down) -> 20 ms frames -> open mic gate or push to talk ->
##   IMA ADPCM (VoiceCodec, 165-byte packets) -> the host (rpc vup, its own unreliable ordered
##   channel 3, so voice never waits for the game's reliable messages) -> the host takes the
##   sender from the connection (never from the packet), checks size and rate, plays it, and
##   forwards it (vdown) only to players near enough to hear it -> Speaker: jitter buffer,
##   fill for lost packets, an AudioStreamPlayer3D at the speaker's head.
##
## Hearing
##   gain_at(): full volume to FULL m, then (FULL/d)^0.7, fading to silence between FADE and
##   RANGE m (5 m: -3 dB, 10 m: -7 dB, 20 m: -12 dB, 30 m: -17 dB, 40 m: silent). The player's
##   own distance model is off (our curve is used through volume_db), panning stays on. A wall
##   between the camera and the speaker's head (a ray on the world layer) makes the voice a
##   little quieter and muffled: our own low-pass on the samples, because the engine's
##   attenuation filter only works together with its distance model. The dungeons are about
##   250 m under the valley, so nobody hears through the ground. In the lobby nobody has a place
##   yet: voices are flat there.
##
## Sending (settings in the pause menu, saved in user://settings.cfg)
##   "open"  open mic: a level gate that follows the room's noise, with 60 ms sent from before
##           the voice began and 400 ms of hang time, so words are not cut (the default:
##           this is a voice game, hands-free spell pages already listen all the time).
##   "ptt"   push to talk: hold C. Holding V (the spell key) also sends, so the others hear
##           your incantations.
##   "off"   nothing is sent and nothing is heard.
##   K mutes the microphone. Per-player mutes in the pause menu.
##
## Echo without headphones
##   Other players' voices come out of the speakers and back into the microphone. echo_level is
##   the loudness of the voices we play now (after distance and volume, peaks held 0.3 s).
##   EchoGuard learns how much of it comes back into the mic: it starts at a pessimistic 0.5,
##   follows the ratio of the mic's level to theirs (down quickly, up slowly), and falls while
##   voices play and the mic stays quiet, so headphones bring it down by themselves.
##   Gate = echo_level x coupling x margin: while it is up, the open mic gate and the spell
##   listener (Voice.echo_gate) need a level above it, and a hands-free phrase that starts during
##   their speech must be louder than it. Received voice is never sent on. The "Headphones"
##   option turns the guard off.

const RANGE := 40.0          # silent beyond this (m)
const FULL := 3.0            # full volume up to this (m)
const FADE := 25.0           # the last stretch fades to silence
const RELAY_RANGE := 48.0    # the host does not forward a voice to players farther than this
const START_FRAMES := 4      # jitter buffer: 80 ms before a phrase starts to play ...
const MAX_START := 8         # ... up to 160 ms on a connection where the voice runs dry mid-phrase
const MAX_BUFFER := 4800     # at most 300 ms waiting (16 kHz samples); older audio is dropped
const LOW := 480             # below 30 ms in the player and nothing queued: fade out
const RAMP := 40             # 2.5 ms fades at every seam
const FILL_MAX := 6          # gaps up to 120 ms are lost packets (filled); longer ones are pauses
const TALK_LEVEL := 0.008    # a frame this loud counts as speech (indicator)
const HANG := 20             # open mic: 400 ms of quiet before it closes
const PRE := 3               # open mic: 60 ms sent from before the voice began
const ABS_MIN := 0.012       # open mic: quietest voice level
const RATE_MAX := 60.0       # host: voice frames per second from one player
const BURST := 20.0
const OCCLUDED_GAIN := 0.55  # a wall in the way: about -5 dB
const MUFFLED := 0.25        # low-pass coefficient behind a wall (about 900 Hz at 16 kHz)
const MODES := ["open", "ptt", "off"]
const SETTINGS := "user://settings.cfg"

var mode := "open"
var volume := 1.0            # 0 .. 1.5, the Voice bus
var muted := false           # my microphone
var headphones := false      # no echo guard
var muted_peers := {}        # peer id -> true
var speakers := {}           # peer id -> Speaker
var loss := 0.0              # tests: drop this share of the voice packets that arrive
var sending := false
var mic_level := 0.0
var echo_level := 0.0
var guard := EchoGuard.new()
var diag := {sent = 0, sent_bytes = 0, got = 0, relayed = 0, relay_culled = 0, rate_drops = 0, bad = 0,
	lost_sim = 0, cpu_us = 0, cpu_frames = 0, cpu_max_us = 0}

var _down := VoiceCodec.Down.new()
var _enc := VoiceCodec.new()
var _acc := PackedFloat32Array()
var _seq := 0
var _pre: Array = []         # [seq, frame] from just before the voice began
var _open := false
var _hang := 0
var _loud := 0
var _floor := 0.004
var _buckets := {}
var _icon: Texture2D
var _connected_voice: Voice
var _ray_t := 0.0
var _mic_us := 0


# ================================================================ echo guard
## How much of the voices we play comes back into the microphone, learned while they play.
## feed() once per 20 ms microphone frame: mic = its RMS, out = echo_level.
class EchoGuard:
	const MARGIN := 1.6
	var coupling := 0.5        # pessimistic until it has heard the room
	var noise := 0.003
	var mic_held := 0.0        # the mic's level with the same 0.3 s peak hold as echo_level

	func feed(mic: float, out: float) -> void:
		mic_held = maxf(mic, mic_held * 0.936)
		if out < 0.004:
			noise = lerpf(noise, mic, 0.05 if mic < noise else 0.002)
			return
		var m := mic_held - noise
		if m < noise * 1.5:
			if out > 0.02:
				coupling *= 0.99   # voices play loud, the mic stays quiet: little comes back
		else:
			# the ratio while both sound: down quickly, up slowly and by small steps (a loud mic
			# over their voice is mostly our own speech, not echo)
			var r := clampf(m / out, 0.0, coupling * 1.25 + 0.005)
			coupling = lerpf(coupling, r, 0.03 if r < coupling else 0.003)
		coupling = clampf(coupling, 0.02, 1.5)

	func gate(out: float) -> float:
		return out * coupling * MARGIN


# ================================================================ a voice we hear
class Speaker:
	var id := 0
	var node: Node = null
	var gen: AudioStreamGeneratorPlayback = null
	var cap := 0
	var flat := true
	var queue: Array = []      # [frame (PackedVector2Array) or null = fill, seam before it, level]
	var expect := -1
	var playing := false
	var out_v := 0.0           # last sample given to the player
	var lp := 0.0
	var muffle := 0.0
	var gain := 1.0            # distance (and wall) gain now
	var level := 0.0           # loudness of the voice now, before gain
	var talk_t := -10.0
	var rx_t := -10.0
	var stop_t := -10.0
	var start_frames := VoiceChat.START_FRAMES
	var calm_t := 0.0
	var badge: Sprite3D = null
	var stats := {rx = 0, lost = 0, filled = 0, dropped = 0, ends = 0, underruns = 0, culled = 0, pushed = 0, level_sum = 0.0, level_n = 0}

	func ok() -> bool:
		return node != null and is_instance_valid(node) and gen != null

	func attach(parent: Node, as_flat: bool) -> void:
		detach()
		flat = as_flat
		var g := AudioStreamGenerator.new()
		g.mix_rate = VoiceCodec.RATE
		g.buffer_length = 0.5
		if flat:
			var p := AudioStreamPlayer.new()
			p.stream = g
			p.bus = "Voice"
			node = p
		else:
			var p3 := AudioStreamPlayer3D.new()
			p3.stream = g
			p3.bus = "Voice"
			p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
			p3.max_distance = VoiceChat.RANGE + 2.0
			p3.panning_strength = 1.0
			p3.attenuation_filter_cutoff_hz = 20500.0
			node = p3
		node.name = "Voice%d" % id
		parent.add_child(node)
		node.call("play")
		gen = node.call("get_stream_playback")
		cap = gen.get_frames_available() if gen else 0
		playing = false
		out_v = 0.0

	func detach() -> void:
		if node != null and is_instance_valid(node):
			node.queue_free()
		if badge != null and is_instance_valid(badge):
			badge.queue_free()
		node = null
		badge = null
		gen = null
		playing = false
		out_v = 0.0

	func buffered() -> int:
		var n := queue.size() * VoiceCodec.FRAME
		if ok():
			n += cap - gen.get_frames_available()
		return n

	## A packet from this player. hear = false: too far, only counted.
	func receive(pkt: PackedByteArray, now: float, hear: bool) -> void:
		var seq := VoiceCodec.seq_of(pkt)
		var start := VoiceCodec.is_start(pkt)
		var gap := 0
		if expect >= 0:
			gap = (seq - expect) & 0xFFFF
			if gap >= 0x8000:
				return   # old or repeated
		expect = (seq + 1) & 0xFFFF
		stats.rx += 1
		rx_t = now
		if not hear:
			stats.culled += 1
			queue.clear()
			return
		var fr := VoiceCodec.decode(pkt)
		if fr.is_empty():
			return
		var seam := start or gap > 0 or (queue.is_empty() and not playing)
		if not playing and queue.is_empty() and not start and gap <= VoiceChat.FILL_MAX and now - stop_t < 0.3:
			# it ran dry in the middle of a phrase (a late packet): wait a little longer next time
			stats.underruns += 1
			start_frames = mini(start_frames + 1, VoiceChat.MAX_START)
			calm_t = now
		if gap > 0 and gap <= VoiceChat.FILL_MAX and not start and stats.rx > 1:
			# lost packets: fade what was playing to silence, keep the time, then go on
			stats.lost += gap
			stats.filled += gap
			for j in gap:
				queue.append([null, j == 0, 0.0])
		var r := VoiceCodec.rms2(fr)
		stats.level_sum += r
		stats.level_n += 1
		if r > VoiceChat.TALK_LEVEL:
			talk_t = now
		queue.append([fr, seam, r])
		# too much waiting (a burst after a stall): drop the oldest
		while buffered() > VoiceChat.MAX_BUFFER and queue.size() > 1:
			queue.pop_front()
			queue[0][1] = true
			stats.dropped += 1

	## Feed the player from the queue (every frame).
	func pump(now: float) -> void:
		if not ok():
			return
		if not playing:
			if queue.size() >= start_frames or (not queue.is_empty() and now - rx_t > 0.1):
				playing = true
				if now - calm_t > 10.0 and start_frames > VoiceChat.START_FRAMES:
					start_frames -= 1   # a calm connection: back toward 80 ms
					calm_t = now
			else:
				return
		while not queue.is_empty() and gen.get_frames_available() >= VoiceCodec.FRAME:
			var e: Array = queue.pop_front()
			_push(e[0], e[1])
			level = maxf(level, float(e[2]))
		if queue.is_empty() and cap - gen.get_frames_available() < VoiceChat.LOW:
			# the voice stopped (a pause, or a packet that is late): fade out instead of a click
			var tail := PackedVector2Array()
			tail.resize(VoiceChat.RAMP * 2)
			for i in tail.size():
				var v := out_v * (1.0 - float(i + 1) / tail.size())
				tail[i] = Vector2(v, v)
			gen.push_buffer(tail)
			out_v = 0.0
			lp = 0.0
			playing = false
			stop_t = now
			stats.ends += 1

	func _push(fr, seam: bool) -> void:
		var a := PackedVector2Array()
		if fr == null:
			# a lost packet: from the last sample down to silence
			a.resize(VoiceCodec.FRAME)
			for i in VoiceChat.RAMP * 2:
				var v := out_v * (1.0 - float(i + 1) / (VoiceChat.RAMP * 2))
				a[i] = Vector2(v, v)
		else:
			a = fr
			if seam:
				for i in VoiceChat.RAMP:
					var f := float(i) / VoiceChat.RAMP
					var v := lerpf(out_v, a[i].x, f)
					a[i] = Vector2(v, v)
		if muffle > 0.02:
			var k := lerpf(1.0, VoiceChat.MUFFLED, muffle)
			var y := lp
			for i in a.size():
				y += (a[i].x - y) * k
				a[i] = Vector2(y, y)
			lp = y
		else:
			lp = a[a.size() - 1].x
		out_v = a[a.size() - 1].x
		gen.push_buffer(a)
		stats.pushed += 1


# ================================================================ setup
func _ready() -> void:
	var keys := {voice_talk = KEY_C, voice_mute = KEY_K}
	for action in keys:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var ev := InputEventKey.new()
			ev.physical_keycode = keys[action]
			InputMap.action_add_event(action, ev)
	if AudioServer.get_bus_index("Voice") < 0:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, "Voice")
		AudioServer.set_bus_send(i, "Master")
	_load_settings()
	var a := OS.get_cmdline_user_args()
	var k := a.find("--voiceloss")
	if k >= 0 and k + 1 < a.size():
		loss = clampf(float(a[k + 1]), 0.0, 0.9)
	k = a.find("--voicemode")
	if k >= 0 and k + 1 < a.size() and a[k + 1] in MODES:
		mode = a[k + 1]
	_icon = _make_icon()


func _mp() -> MP:
	return get_parent() as MP


func _voice() -> Voice:
	return Game.I.voice if Game.I else null


## Voice chat runs: a network game, in the lobby or a match.
func active() -> bool:
	var mp := _mp()
	return mp != null and mp.active and (mp.phase == "lobby" or mp.phase == "game")


func set_mode(m: String) -> void:
	mode = m if m in MODES else "open"
	_save_settings()


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.5)
	_apply_volume()
	_save_settings()


func set_headphones(on: bool) -> void:
	headphones = on
	_save_settings()


func set_muted(on: bool) -> void:
	muted = on
	if Game.I and Game.I.ui and active():
		Game.I.ui.feed("Microphone %s · [b]K[/b]" % ("muted" if muted else "on"))


func mute_peer(id: int, on: bool) -> void:
	if on:
		muted_peers[id] = true
		if speakers.has(id):
			speakers[id].queue.clear()
	else:
		muted_peers.erase(id)


func _apply_volume() -> void:
	var i := AudioServer.get_bus_index("Voice")
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(volume, 0.0001)))


func _load_settings() -> void:
	var c := ConfigFile.new()
	if c.load(GameSettings.path()) == OK:
		mode = String(c.get_value("voicechat", "mode", "open"))
		if not mode in MODES:
			mode = "open"
		volume = clampf(float(c.get_value("voicechat", "volume", 1.0)), 0.0, 1.5)
		headphones = bool(c.get_value("voicechat", "headphones", false))
	_apply_volume()


func _save_settings() -> void:
	var c := ConfigFile.new()
	c.load(GameSettings.path())
	c.set_value("voicechat", "mode", mode)
	c.set_value("voicechat", "volume", volume)
	c.set_value("voicechat", "headphones", headphones)
	if GameSettings.path() != "":   # tests and screenshots never write the player's file
		c.save(GameSettings.path())


func _unhandled_input(ev: InputEvent) -> void:
	if ev.is_action_pressed("voice_mute") and not ev.is_echo() and active() and not _typing():
		set_muted(not muted)
		get_viewport().set_input_as_handled()


func _typing() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	return (Game.I != null and Game.I.typing) or f is LineEdit or f is TextEdit


# ================================================================ hearing
## Loudness (0..1) of a voice d metres from the listener.
static func gain_at(d: float) -> float:
	if d >= RANGE:
		return 0.0
	var g := pow(FULL / maxf(d, FULL), 0.7)
	if d > FADE:
		g *= 1.0 - smoothstep(FADE, RANGE, d)
	return g


func _process(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	var v := _voice()
	if v and _connected_voice != v:
		_connected_voice = v
		v.mic_frames.connect(_on_mic)
	var on := active()
	if v:
		v.tap = on and mode != "off" and not muted and v.mic_ok()
	if not on:
		if not speakers.is_empty():
			clear()
		sending = false
		echo_level = 0.0
		if v:
			v.echo_gate = 0.0
		return
	var mp := _mp()
	var now := MP.now()
	for id in speakers.keys():
		if not mp.info.has(id) or id == mp.my_id():
			speakers[id].detach()
			speakers.erase(id)
	var cam := get_viewport().get_camera_3d()
	_ray_t -= dt
	var rays := _ray_t <= 0.0
	if rays:
		_ray_t = 0.12
	var echo := 0.0
	for id in speakers:
		var sp: Speaker = speakers[id]
		_place(sp, mp, cam, rays, dt)
		sp.pump(now)
		sp.level *= exp(-dt / 0.3)
		if sp.ok():
			echo += sp.level * sp.gain
		_badge(sp, now)
	echo_level = echo * volume
	if v:
		v.echo_gate = 0.0 if headphones else guard.gate(echo_level)
	var us := Time.get_ticks_usec() - t0 + _mic_us
	_mic_us = 0
	diag.cpu_us += us
	diag.cpu_frames += 1
	diag.cpu_max_us = maxi(diag.cpu_max_us, us)


## Where a voice plays: flat in the lobby, at the speaker's head in a match.
func _place(sp: Speaker, mp: MP, cam: Camera3D, rays: bool, dt: float) -> void:
	if mp.phase != "game":
		if not sp.ok() or not sp.flat:
			sp.attach(self, true)
		sp.gain = 1.0
		(sp.node as AudioStreamPlayer).volume_db = 0.0
		return
	var rpv = mp.peers.get(sp.id)
	if rpv == null or not is_instance_valid(rpv):
		if sp.ok():
			sp.detach()
		sp.gain = 0.0
		return
	var rp: RemotePlayer = rpv
	if not sp.ok() or sp.flat or sp.node.get_parent() != rp:
		sp.attach(rp, false)
	var p3 := sp.node as AudioStreamPlayer3D
	var head: Vector3 = rp.eye()
	p3.global_position = head
	var ear := cam.global_position if cam else Game.I.player.global_position
	var g := gain_at(ear.distance_to(head))
	if rays:
		var blocked := false
		if g > 0.0:
			var q := PhysicsRayQueryParameters3D.create(ear, head, 1)
			blocked = not p3.get_world_3d().direct_space_state.intersect_ray(q).is_empty()
		sp.set_meta("blocked", blocked)
	var target := 1.0 if bool(sp.get_meta("blocked", false)) else 0.0
	sp.muffle = move_toward(sp.muffle, target, dt * 4.0)
	sp.gain = g * lerpf(1.0, OCCLUDED_GAIN, sp.muffle)
	p3.volume_db = linear_to_db(sp.gain) if sp.gain > 0.0005 else -80.0


## The sign above a speaking player's head.
func _badge(sp: Speaker, now: float) -> void:
	if sp.flat or not sp.ok():
		return
	var rp := sp.node.get_parent() as RemotePlayer
	if rp == null:
		return
	if sp.badge == null or not is_instance_valid(sp.badge):
		var b := Sprite3D.new()
		b.texture = _icon
		b.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		b.pixel_size = 0.0055
		b.shaded = false
		b.modulate = Color(0.7, 1.0, 0.8)
		b.name = "VoiceBadge"
		rp.add_child(b)
		sp.badge = b
	var talking := now - sp.talk_t < 0.3 and sp.gain > 0.0 and rp.plate.visible
	sp.badge.visible = talking
	if talking:
		sp.badge.position = Vector3(0, rp.plate.position.y + 0.34, 0)
		var s := 1.0 + clampf(sp.level * 4.0, 0.0, 0.35)
		sp.badge.scale = Vector3.ONE * s


## The players who speak now (names), for the HUD and the lobby.
func speaking_names() -> Array:
	var out := []
	var mp := _mp()
	var now := MP.now()
	for id in speakers:
		var sp: Speaker = speakers[id]
		if now - sp.talk_t < 0.3 and sp.gain > 0.0 and not muted_peers.has(id):
			out.append(String(mp.info.get(id, {}).get("name", "?")))
	return out


func talking(id: int) -> bool:
	var sp: Speaker = speakers.get(id)
	return sp != null and MP.now() - sp.talk_t < 0.3 and sp.gain > 0.0


func clear() -> void:
	for id in speakers:
		speakers[id].detach()
	speakers.clear()
	_buckets.clear()
	_acc.clear()
	_pre.clear()
	_open = false
	sending = false


# ================================================================ sending
func _on_mic(frames: PackedVector2Array, rate: float) -> void:
	if not active():
		return
	var t0 := Time.get_ticks_usec()
	_acc.append_array(_down.feed(frames, rate))
	while _acc.size() >= VoiceCodec.FRAME:
		var fr := _acc.slice(0, VoiceCodec.FRAME)
		_acc = _acc.slice(VoiceCodec.FRAME)
		_frame(fr)
	_mic_us += Time.get_ticks_usec() - t0


func _frame(fr: PackedFloat32Array) -> void:
	_seq = (_seq + 1) & 0xFFFF
	var r := VoiceCodec.rms(fr)
	mic_level = r
	guard.feed(r, echo_level)
	var gate := 0.0 if headphones else guard.gate(echo_level)
	var want := false
	var g := Game.I
	var spell_ptt := g != null and g.ptt_held
	if mode == "ptt":
		want = spell_ptt or (Input.is_action_pressed("voice_talk") and not _typing())
	elif mode == "open":
		var on := maxf(maxf(_floor * 3.0, ABS_MIN), gate)
		var off := maxf(maxf(_floor * 2.0, ABS_MIN * 0.7), gate * 0.75)
		if not _open:
			_floor = lerpf(_floor, r, 0.2 if r < _floor else 0.01)
			_loud = _loud + 1 if r > on else 0
			if _loud >= 2:
				_open = true
				_hang = HANG
		elif r > off:
			_hang = HANG
		else:
			_hang -= 1
			if _hang <= 0:
				_open = false
				_loud = 0
		want = _open or spell_ptt
	if muted or mode == "off":
		want = false
	if not want:
		sending = false
		_pre.append([_seq, fr])
		if _pre.size() > PRE:
			_pre.pop_front()
		return
	if not sending:
		sending = true
		var first := true
		for e in _pre:
			_send(_enc.encode(e[1], e[0], first))
			first = false
		_pre.clear()
		_send(_enc.encode(fr, _seq, first))
		return
	_send(_enc.encode(fr, _seq, false))


func _send(pkt: PackedByteArray) -> void:
	var mp := _mp()
	diag.sent += 1
	diag.sent_bytes += pkt.size()
	if mp.is_host:
		_relay(1, pkt)
	else:
		vup.rpc_id(1, pkt)


## A player's voice comes to the host (from that player only).
@rpc("any_peer", "call_remote", "unreliable_ordered", 3)
func vup(pkt: PackedByteArray) -> void:
	var mp := _mp()
	if not mp.is_host or not active():
		return
	var id := multiplayer.get_remote_sender_id()
	if not mp.info.has(id) or id == 1:
		return
	if pkt.size() != VoiceCodec.PACKET:
		diag.bad += 1
		return
	if not _allow(id):
		diag.rate_drops += 1
		return
	diag.got += 1
	_hear(id, pkt)
	_relay(id, pkt)


## The host sends one voice on to the players near enough to hear it.
func _relay(id: int, pkt: PackedByteArray) -> void:
	var mp := _mp()
	for pid in mp.info:
		if pid == 1 or pid == id:
			continue
		if not _near(mp, id, pid):
			diag.relay_culled += 1
			continue
		vdown.rpc_id(pid, id, pkt)
		diag.relayed += 1


@rpc("authority", "call_remote", "unreliable_ordered", 3)
func vdown(id: int, pkt: PackedByteArray) -> void:
	var mp := _mp()
	if not active() or id == mp.my_id() or not mp.info.has(id):
		return
	if pkt.size() != VoiceCodec.PACKET:
		diag.bad += 1
		return
	diag.got += 1
	_hear(id, pkt)


func _hear(id: int, pkt: PackedByteArray) -> void:
	if mode == "off" or muted_peers.has(id):
		return
	if loss > 0.0 and randf() < loss:
		diag.lost_sim += 1
		return
	var sp: Speaker = speakers.get(id)
	if sp == null:
		sp = Speaker.new()
		sp.id = id
		speakers[id] = sp
	var mp := _mp()
	var hear := mp.phase != "game" or (mp.peers.has(id) and sp.gain > 0.0)
	sp.receive(pkt, MP.now(), hear)


## Host: are these two players near enough to hear each other? (Unknown places: yes.)
func _near(mp: MP, a: int, b: int) -> bool:
	if mp.phase != "game":
		return true
	var pa = _pos_of(mp, a)
	var pb = _pos_of(mp, b)
	if pa == null or pb == null:
		return true
	return (pa as Vector3).distance_to(pb) <= RELAY_RANGE


func _pos_of(mp: MP, id: int):
	if id == mp.my_id():
		return Game.I.player.global_position
	var rp = mp.peers.get(id)
	if rp != null and is_instance_valid(rp):
		return rp.global_position
	return null


## Host: token bucket per player, RATE_MAX frames a second.
func _allow(id: int) -> bool:
	var t := MP.now()
	var b: Array = _buckets.get(id, [BURST, t])
	b[0] = minf(BURST, float(b[0]) + (t - float(b[1])) * RATE_MAX)
	b[1] = t
	_buckets[id] = b
	if float(b[0]) < 1.0:
		return false
	b[0] = float(b[0]) - 1.0
	return true


# ================================================================ HUD
## The microphone line of the HUD (bbcode), "" outside network games.
func hud_bb() -> String:
	if not active():
		return ""
	var t := ""
	var v := _voice()
	if mode == "off":
		t = "[color=#8a8070]Voice chat off[/color]"
	elif v == null or not v.mic_ok():
		t = "[color=#8a8070]Voice chat: no microphone[/color]"
	elif muted:
		t = "[color=#ff9a8a]✕ Mic muted[/color] [color=#a09080]· [b]K[/b] unmutes[/color]"
	elif sending:
		t = "[color=#8fffa0]● Mic live[/color]"
	elif mode == "ptt":
		t = "[color=#a8c0b0]○ Hold [b]C[/b] to talk[/color]"
	else:
		t = "[color=#a8c0b0]○ Open mic[/color] [color=#a09080]· [b]K[/b] mutes[/color]"
	var names := speaking_names()
	if not names.is_empty():
		t += "   [color=#bfe8ff]» %s[/color]" % ", ".join(names)
	return t


## A small speaker with two sound waves, drawn once (the game font has no such sign).
func _make_icon() -> Texture2D:
	var n := 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(24, 32)
	for y in n:
		for x in n:
			var p := Vector2(x + 0.5, y + 0.5)
			var a := 0.0
			# the speaker: a box and a cone
			if p.x >= 8 and p.x <= 18 and absf(p.y - 32) <= 7:
				a = 1.0
			if p.x >= 18 and p.x <= 30 and absf(p.y - 32) <= 7 + (p.x - 18) * 1.0:
				a = 1.0
			# two waves
			var d := p.distance_to(c)
			var ang := absf(atan2(p.y - c.y, p.x - c.x))
			if ang < 0.85 and p.x > 32:
				for r in [14.0, 24.0]:
					a = maxf(a, clampf(1.0 - (absf(d - r) - 2.2) / 1.2, 0.0, 1.0))
			if a > 0.0:
				img.set_pixel(x, y, Color(1, 1, 1, a))
	# a dark rim so it reads on the sky and on snow
	var out := img.duplicate() as Image
	for y in n:
		for x in n:
			if img.get_pixel(x, y).a > 0.0:
				continue
			var m := 0.0
			for o in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2), Vector2i(-1, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1)]:
				var q: Vector2i = Vector2i(x, y) + o
				if q.x >= 0 and q.y >= 0 and q.x < n and q.y < n:
					m = maxf(m, img.get_pixelv(q).a)
			if m > 0.0:
				out.set_pixel(x, y, Color(0.05, 0.08, 0.06, m * 0.8))
	return ImageTexture.create_from_image(out)
