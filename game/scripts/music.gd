class_name Music
extends Node
## Adaptive music. States: "menu", "explore", "battle", "boss", "dungeon", "silent". Each state has a few
## tracks; one is picked at random (never the same one twice in a row) and the next one
## crossfades in when it ends, so a state can run for a long time. Seamless loops (their
## .ogg.import has loop=true) repeat until they have played at least MIN_PLAY seconds.
## Stings ("wave_start", "wave_clear", "defeat") play on top and duck the music.
## set_intensity() opens a low-pass filter and raises the music as combat heats up;
## duck() dips it for big moments. follow(game) drives all of this from the game state.
##
## Buses: "Music" (the volume slider, sent to Master) holds the stings; "MusicBed" (sent to
## Music) holds the tracks and the intensity low-pass filter.

const DIR := "res://assets/music/"
const TRACKS := {
	"menu": ["menu_fantasy_orchestral_theme"],
	"explore": ["explore_bards_tale", "explore_old_tower_inn", "explore_rising_moon", "explore_field_of_dreams"],
	"battle": ["battle_theme_a", "battle_determined_pursuit", "battle_fantasy_choir_2", "battle_laments_of_the_war"],
	"boss": ["boss_epic_boss_battle", "boss_fantasy_choir_3"],
	"dungeon": ["dungeon_dungeon_ambience", "dungeon_echoes_of_the_past"],
}
const STINGS := {
	"wave_start": "sting_wave_start",
	"wave_clear": "sting_wave_clear",
	"defeat": "sting_defeat",
}
const BUS := "Music"
const BED_BUS := "MusicBed"
const XFADE := 3.0          # seconds between states and between tracks
const MIN_PLAY := 110.0     # a seamless loop repeats until it played this long
const STING_DUCK := 0.6     # music drops by this much (0..1) under a sting
const SILENT_DB := -60.0

## Music volume, linear 0..1 (the "Music" bus).
var volume := 0.8: set = set_volume
## Fire stings automatically in follow() mode.
var auto_stings := true

var state := "silent"
var intensity := 1.0
var _int_smooth := 1.0
var _layers: Array[Dictionary] = []      # {player, gain, target, rate, name}
var _cur: Dictionary = {}
var _play_t := 0.0
var _play_len := 0.0
var _last := {}                           # state -> last track name
var _streams := {}                        # name -> AudioStream (null if missing)
var _lpf: AudioEffectLowPassFilter
var _lpf_idx := -1
var _sting: AudioStreamPlayer
var _duck := 0.0                          # current dip, 0..1
var _duck_amt := 0.0
var _duck_hold := 0.0
var _hold_gain := 1.0                     # e.g. lower while paused
var _hold_target := 1.0
# follow() mode
var _game: Node
var _g_enemies := 0
var _g_state := ""
var _g_wave := 0
var _g_mode := ""
var _clear_t := -1.0


func _init() -> void:
	name = "Music"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_make_buses()
	_sting = AudioStreamPlayer.new()
	_sting.bus = BUS
	_sting.volume_db = 0.0
	add_child(_sting)
	set_volume(volume)


func _make_buses() -> void:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, BUS)
		AudioServer.set_bus_send(i, "Master")
	if AudioServer.get_bus_index(BED_BUS) < 0:
		AudioServer.add_bus()
		var j := AudioServer.bus_count - 1
		AudioServer.set_bus_name(j, BED_BUS)
		AudioServer.set_bus_send(j, BUS)
	var b := AudioServer.get_bus_index(BED_BUS)
	for k in AudioServer.get_bus_effect_count(b):
		if AudioServer.get_bus_effect(b, k) is AudioEffectLowPassFilter:
			_lpf = AudioServer.get_bus_effect(b, k)
			_lpf_idx = k
	if _lpf == null:
		_lpf = AudioEffectLowPassFilter.new()
		_lpf.cutoff_hz = 20000.0
		_lpf.resonance = 0.5
		AudioServer.add_bus_effect(b, _lpf)
		_lpf_idx = AudioServer.get_bus_effect_count(b) - 1
	AudioServer.set_bus_effect_enabled(b, _lpf_idx, false)


# ---------------------------------------------------------------- public API
## Switch to "menu", "explore", "battle", "boss" or "silent" (crossfade). Same state: no-op.
func play_state(s: String) -> void:
	if s == state:
		return
	if s != "silent" and not TRACKS.has(s):
		push_warning("Music: unknown state '%s'" % s)
		return
	state = s
	if s == "silent":
		_fade_out_all(XFADE * 0.7)
		_cur = {}
		return
	_next_track()


## Short cue over the music: "wave_start", "wave_clear", "defeat".
func sting(sname: String) -> void:
	var n: String = STINGS.get(sname, "")
	var st: AudioStream = _stream(n) if n != "" else null
	if st == null:
		return
	_sting.stream = st
	_sting.play()
	duck(STING_DUCK if sname != "defeat" else 0.85, maxf(0.5, st.get_length() - 1.0))


## 0 = calm (music muffled and a little lower), 1 = full combat. Smoothed over ~1.5 s.
func set_intensity(x: float) -> void:
	intensity = clampf(x, 0.0, 1.0)


## Dip the music by `amount` (0..1, 1 = silent) and hold it for `time` seconds, then recover.
func duck(amount: float, time: float) -> void:
	_duck_amt = maxf(_duck_amt if _duck_hold > 0.0 else 0.0, clampf(amount, 0.0, 1.0))
	_duck_hold = maxf(_duck_hold, time)


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	var i := AudioServer.get_bus_index(BUS)
	if i >= 0:
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(volume, 0.0001)))
		AudioServer.set_bus_mute(i, volume <= 0.001)


## Lower the music while a menu covers the game (1 = normal).
func set_hold(gain: float) -> void:
	_hold_target = clampf(gain, 0.0, 1.0)


func now_playing() -> String:
	return _cur.get("name", "")


## Drive the music from the game: Game node with state/mode/wave/actors/player (see game.gd).
func follow(game: Node) -> void:
	_game = game


# ---------------------------------------------------------------- internals
func _stream(n: String) -> AudioStream:
	if _streams.has(n):
		return _streams[n]
	var path := DIR + n + ".ogg"
	var st: AudioStream = null
	if ResourceLoader.exists(path):
		st = load(path) as AudioStream
	if st == null:
		push_warning("Music: missing track %s" % path)
	_streams[n] = st
	return st


func _pick(s: String) -> String:
	var list: Array = TRACKS[s].filter(func(n): return _stream(n) != null)
	if list.is_empty():
		return ""
	var last: String = _last.get(s, "")
	if list.size() > 1:
		list.erase(last)
		var cur_name: String = _cur.get("name", "")
		if list.size() > 1:
			list.erase(cur_name)
	var n: String = list[randi() % list.size()]
	_last[s] = n
	return n


func _next_track() -> void:
	var n := _pick(state)
	if n == "":
		_fade_out_all(XFADE)
		_cur = {}
		return
	var st := _stream(n)
	_fade_out_all(XFADE)
	var p := AudioStreamPlayer.new()
	p.bus = BED_BUS
	p.stream = st
	p.volume_db = SILENT_DB
	add_child(p)
	p.play()
	_cur = {player = p, gain = 0.0, target = 1.0, rate = 1.0 / XFADE, name = n}
	_layers.append(_cur)
	var length := st.get_length()
	if length <= 0.0:
		length = 120.0
	var looping: bool = st.get("loop") == true
	_play_len = length * ceilf(MIN_PLAY / length) if looping else length
	_play_t = 0.0


func _fade_out_all(t: float) -> void:
	for l in _layers:
		l.target = 0.0
		l.rate = 1.0 / maxf(t, 0.05)


func _process(dt: float) -> void:
	if _game:
		_follow_tick(dt)
	# track end: crossfade into the next one
	if not _cur.is_empty():
		_play_t += dt
		if _play_t >= _play_len - XFADE:
			_next_track()
	# duck envelope: fast attack, hold, slow release
	if _duck_hold > 0.0:
		_duck_hold -= dt
		_duck = move_toward(_duck, _duck_amt, dt / 0.08)
	else:
		_duck = move_toward(_duck, 0.0, dt / 1.2)
		if _duck <= 0.0:
			_duck_amt = 0.0
	_hold_gain = move_toward(_hold_gain, _hold_target, dt / 0.6)
	# intensity: low-pass from about 1.4 kHz (calm) to open, and -5 dB to 0 dB
	_int_smooth = move_toward(_int_smooth, intensity, dt / 1.5)
	var cut := exp(lerpf(log(1400.0), log(20000.0), _int_smooth))
	_lpf.cutoff_hz = cut
	var b := AudioServer.get_bus_index(BED_BUS)
	if b >= 0 and _lpf_idx >= 0 and _lpf_idx < AudioServer.get_bus_effect_count(b):
		AudioServer.set_bus_effect_enabled(b, _lpf_idx, cut < 19000.0)
	var g_all := (1.0 - _duck) * _hold_gain * db_to_linear(lerpf(-5.0, 0.0, _int_smooth))
	for l in _layers.duplicate():
		l.gain = move_toward(l.gain, l.target, dt * l.rate)
		var p: AudioStreamPlayer = l.player
		p.volume_db = linear_to_db(maxf(l.gain * g_all, 0.001))
		if l.gain <= 0.0 and l.target <= 0.0:
			p.stop()
			p.queue_free()
			_layers.erase(l)


## follow() mode: reads the game's flow and picks state, stings and intensity.
func _follow_tick(dt: float) -> void:
	if not is_instance_valid(_game):
		_game = null
		return
	var gs: String = str(_game.get("state"))
	var mode: String = str(_game.get("mode"))
	var wave: int = int(_game.get("wave")) if _game.get("wave") != null else 0
	var actors: Array = _game.get("actors") if _game.get("actors") is Array else []
	var player: Node3D = _game.get("player") as Node3D
	var enemies := 0
	var boss := false
	var near := 0
	for a in actors:
		if not is_instance_valid(a) or not (a is Enemy):
			continue
		var e: Enemy = a
		if e.dummy or e.remove_me or e.hp <= 0.0:
			continue
		if _game.get("player") and e.team == _game.get("player").team:
			continue   # allied summons are not a threat
		enemies += 1
		boss = boss or e.boss
		if player and e.global_position.distance_to(player.global_position) < 30.0:
			near += 1
	if mode != _g_mode or gs == "menu":
		_g_enemies = enemies    # a new game or the menu: no stings for leftover enemies
		_clear_t = -1.0
	set_hold(0.55 if gs == "paused" else 1.0)
	if gs == "menu":
		play_state("menu")
	elif gs == "dead" and _g_state != "dead":
		if auto_stings:
			sting("defeat")
		var mp: Node = _game.get("mp")
		if not (mp and mp.get("active")):
			play_state("silent")
	elif gs != "dead":
		if mode == "practice":
			play_state("explore")
			set_intensity(1.0)
		elif mode == "pvp":
			play_state("battle")
			set_intensity(1.0)
		elif mode == "dungeon":
			_dungeon_tick(boss, near)
		elif mode == "battle":
			if enemies > 0 and _g_enemies == 0 and wave >= _g_wave:
				if auto_stings and wave > 0:
					sting("wave_start")
				_clear_t = -1.0
			elif enemies == 0 and _g_enemies > 0:
				if auto_stings:
					sting("wave_clear")
				_clear_t = 2.5
			if enemies > 0:
				play_state("boss" if boss else "battle")
				set_intensity(clampf(0.5 + 0.18 * near + (0.3 if boss else 0.0), 0.0, 1.0))
			elif _clear_t > 0.0:
				_clear_t -= dt
			else:
				play_state("explore")
				set_intensity(1.0)
	_g_state = gs
	_g_enemies = enemies
	_g_wave = wave
	_g_mode = mode


## Dungeons mode: the vale plays the explore music; underground a dark ambient bed, muffled
## until monsters close in (the low-pass opens with them), and the boss music for the boss.
func _dungeon_tick(boss: bool, near: int) -> void:
	var dg: Node = _game.get("dungeon")
	var inside: bool = dg != null and bool(dg.get("inside"))
	if not inside:
		play_state("explore")
		set_intensity(1.0)
	elif boss and near > 0:
		play_state("boss")
		set_intensity(clampf(0.75 + 0.08 * near, 0.0, 1.0))
	else:
		play_state("dungeon")
		set_intensity(clampf(0.42 + 0.14 * near, 0.0, 1.0))
