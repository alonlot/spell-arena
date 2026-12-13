class_name Narrator
extends Node
## The old wizard who talks to the player (the same voice as the trailer): the tutorial steps and a few
## moments (a first death, a huge spell, the crypts, capture the flag, the Archivist boss).
## Lines are recorded files (assets/voice/narrator/<id>.ogg, text in lines.json; made with ElevenLabs
## text to speech by tools/make_narrator.py). Local only: every player hears their own narrator.
##
##   Game.I.narrate("tut_walk")           # plays the line if it exists, with its subtitle
##   narrate("ev_death")                  # an id with variants ev_death_1, ev_death_2 ... picks one
## Rules: one line at a time (a new line waits in a short queue, old waiting lines are dropped); a line
## does not repeat within REPEAT seconds; event lines (not tut_*) keep a gap of EVENT_GAP seconds
## between them, so he never chatters. Music dips while he speaks. Settings > Audio: narrator volume
## (0 turns him off).

const DIR := "res://assets/voice/narrator/"
const SPEAKER := "Old wizard"
const REPEAT := 90.0
const EVENT_GAP := 25.0
const MAX_QUEUE := 2

static var I: Narrator

var volume := 0.9
var enabled := true      # off in tests and screenshots (game.gd), unless --narrator
var lines := {}          # id -> text (subtitle)
var played: Array = []   # ids played (tests read it)
var _player: AudioStreamPlayer
var _queue: Array = []
var _last := {}          # id -> Time (s) it last played
var _last_event := -1000.0
var _now := 0.0
var _speaking := ""


func _init() -> void:
	I = self


func _ready() -> void:
	_player = AudioStreamPlayer.new()
	_player.bus = "UI" if AudioServer.get_bus_index("UI") >= 0 else "Master"
	_player.finished.connect(_on_finished)
	add_child(_player)
	var f := FileAccess.get_file_as_string(DIR + "lines.json")
	var d = JSON.parse_string(f) if f != "" else null
	if d is Dictionary:
		for k in d:
			lines[String(k)] = _plain(String(d[k]))


## The text without the voice tags ("[chuckles]", "[pause]" ...).
static func _plain(t: String) -> String:
	var re := RegEx.create_from_string("\\[[a-z ]+\\]\\s*")
	return re.sub(t, "", true).strip_edges()


func has_line(id: String) -> bool:
	return lines.has(id) or lines.has(id + "_1")


## force: an end-of-match line, said even right after another event line.
func say(id: String, force := false) -> bool:
	if not enabled or volume <= 0.001:
		return false
	var pick := id
	if not lines.has(pick):
		var vars: Array = []
		var n := 1
		while lines.has("%s_%d" % [id, n]):
			if _now - float(_last.get("%s_%d" % [id, n], -1000.0)) > REPEAT:
				vars.append("%s_%d" % [id, n])
			n += 1
		if vars.is_empty():
			return false
		pick = vars[randi() % vars.size()]
	if _now - float(_last.get(pick, -1000.0)) < REPEAT and not force:
		return false
	var event := not pick.begins_with("tut_")
	if event and _now - _last_event < EVENT_GAP and not force:
		return false
	if _speaking != "":
		# a tutorial step replaces what waits; events wait behind it
		if not event:
			_queue = _queue.filter(func(q): return not String(q).begins_with("tut_"))
		_queue.append(pick)
		while _queue.size() > MAX_QUEUE:
			_queue.pop_front()
		return true
	_play(pick)
	return true


## Stops the current line and the queue (the tutorial ends, the game goes to the menu).
func hush() -> void:
	_queue.clear()
	_speaking = ""
	if _player:
		_player.stop()


func _play(id: String) -> void:
	var path := DIR + id + ".ogg"
	if not ResourceLoader.exists(path):
		return
	var s := load(path) as AudioStream
	if s == null:
		return
	_last[id] = _now
	if not id.begins_with("tut_"):
		_last_event = _now
	_speaking = id
	played.append(id)
	_player.stream = s
	_player.volume_db = linear_to_db(maxf(volume, 0.0001)) + 2.0
	_player.play()
	var g := Game.I
	if g and g.music:
		g.music.duck(0.45, s.get_length() + 0.3)
	if Subtitles.I:
		Subtitles.I.say(SPEAKER, String(lines.get(id, "")))


func _on_finished() -> void:
	_speaking = ""
	if not _queue.is_empty():
		_play(String(_queue.pop_front()))


func _process(dt: float) -> void:
	_now += dt
