class_name SpellSounds
extends Node
## Per-spell generated sounds (made by the server with a sound-effects AI, see server/spell_sounds.js).
## A forged spell can carry "soundId" (12 hex chars). This node fetches the mp3 files from the spell
## server (polling until they are ready), caches them in user://spell_sounds and plays them.
##
##   SpellSounds.ensure(game)                         # once, creates the singleton
##   SpellSounds.prefetch(spell)                      # when a spell is forged/received (starts download)
##   if SpellSounds.play_for(spell, "cast", pos): ... # true = a custom sound played (skip or soften the element sound)
##   SpellSounds.flight_for(spell, projectile_node)   # looping flight sound or null
## Multiplayer: pack_bytes(id) -> PackedByteArray (<= 150 KB) for an RPC, unpack_bytes(id, bytes) on the receiver.

const KINDS := ["cast", "impact", "flight"]
const CACHE := "user://spell_sounds"
const MAX_PACK := 150 * 1024
const POLL_S := 2.5
const POLL_MAX_S := 90.0
const MAX_LOOPS := 6

static var I: SpellSounds

var base := "http://127.0.0.1:5173"
var bus := "SFX"
var volume_db := -2.0
var _streams := {}        # "<id>_<kind>" -> AudioStreamMP3
var _bytes := {}          # "<id>_<kind>" -> PackedByteArray
var _busy := {}           # id -> true while polling/downloading
var _pool: Array[AudioStreamPlayer3D] = []
var _next := 0
var _loops := 0


static func ensure(parent: Node) -> SpellSounds:
	if is_instance_valid(I):
		return I
	I = SpellSounds.new()
	I.name = "SpellSounds"
	parent.add_child(I)
	return I


func _ready() -> void:
	var env := OS.get_environment("SPELL_SERVER")
	if env != "":
		base = env.trim_suffix("/")
	if AudioServer.get_bus_index(bus) < 0:
		bus = "Master"
	DirAccess.make_dir_recursive_absolute(CACHE)
	for i in 8:
		var p := AudioStreamPlayer3D.new()
		p.bus = bus
		p.unit_size = 6.0
		p.max_distance = 90.0
		p.attenuation_filter_cutoff_hz = 9000.0
		add_child(p)
		_pool.append(p)


static func valid_id(id) -> bool:
	if not (id is String) or id.length() != 12:
		return false
	for c in id:
		if not c in "0123456789abcdef":
			return false
	return true


static func id_of(spell) -> String:
	if spell is Dictionary:
		var id = spell.get("soundId", "")
		if valid_id(id):
			return id
	return ""


# ---------------------------------------------------------------- static helpers (safe without the node)
static func prefetch(spell) -> void:
	if is_instance_valid(I):
		I.fetch(id_of(spell))


static func play_for(spell, kind: String, where, vol := 1.0) -> bool:
	return is_instance_valid(I) and I.play(id_of(spell), kind, where, vol)


static func flight_for(spell, parent: Node3D) -> AudioStreamPlayer3D:
	return I.flight_loop(id_of(spell), parent) if is_instance_valid(I) else null


static func has_for(spell, kind: String) -> bool:
	return is_instance_valid(I) and I._streams.has(id_of(spell) + "_" + kind)


# ---------------------------------------------------------------- loading
## Loads the cached files of a spell, or downloads them (polling the server while they are made).
func fetch(id: String) -> void:
	if not valid_id(id) or _busy.has(id):
		return
	if _load_cached(id):
		return
	_busy[id] = true
	var waited := 0.0
	while waited < POLL_MAX_S:
		var st := await _http_get(base + "/api/sounds/%s.json" % id, 8.0)
		if st.is_empty():
			break
		var data = JSON.parse_string(st.get_string_from_utf8())
		if not (data is Dictionary):
			break
		var sounds = data.get("sounds", {})
		if sounds is Dictionary and not sounds.is_empty() and not data.get("pending", false):
			for kind in KINDS:
				if sounds.has(kind) and not _streams.has(id + "_" + kind):
					var bytes := await _http_get(base + "/api/sounds/%s_%s.mp3" % [id, kind], 20.0)
					_store(id, kind, bytes, true)
			break
		if not data.get("pending", false) and (not (sounds is Dictionary) or sounds.is_empty()):
			break      # nothing will come (no key on the server, or generation failed)
		await get_tree().create_timer(POLL_S, true, false, true).timeout
		waited += POLL_S
	_busy.erase(id)


func _load_cached(id: String) -> bool:
	var found := false
	for kind in KINDS:
		var path := CACHE.path_join("%s_%s.mp3" % [id, kind])
		if FileAccess.file_exists(path):
			found = _store(id, kind, FileAccess.get_file_as_bytes(path), false) or found
	return found


func _store(id: String, kind: String, bytes: PackedByteArray, save: bool) -> bool:
	if bytes.size() < 200 or bytes.size() > MAX_PACK or not kind in KINDS:
		return false
	var st := AudioStreamMP3.load_from_buffer(bytes)
	if st == null or st.get_length() <= 0.05:
		return false
	st.loop = kind == "flight"
	var key := id + "_" + kind
	_streams[key] = st
	_bytes[key] = bytes
	if save:
		var f := FileAccess.open(CACHE.path_join(key + ".mp3"), FileAccess.WRITE)
		if f:
			f.store_buffer(bytes)
	return true


func _http_get(url: String, timeout: float) -> PackedByteArray:
	var http := HTTPRequest.new()
	http.timeout = timeout
	http.body_size_limit = MAX_PACK + 1024
	add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return PackedByteArray()
	var r: Array = await http.request_completed
	http.queue_free()
	if r[0] != HTTPRequest.RESULT_SUCCESS or r[1] != 200:
		return PackedByteArray()
	return r[3]


# ---------------------------------------------------------------- playing
## Plays the spell's own sound. where: Vector3 or a Node3D (the sound follows it). false = none loaded.
func play(id: String, kind: String, where, vol := 1.0) -> bool:
	var st: AudioStreamMP3 = _streams.get(id + "_" + kind)
	if st == null or kind == "flight":
		return false
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stop()
	p.stream = st
	p.global_position = where.global_position if where is Node3D else (where if where is Vector3 else Vector3.ZERO)
	p.volume_db = volume_db + linear_to_db(clampf(vol, 0.05, 2.0))
	p.pitch_scale = randf_range(0.97, 1.03)
	p.play()
	return true


## A looping flight sound attached to parent (freed with it). null when the spell has none.
func flight_loop(id: String, parent: Node3D) -> AudioStreamPlayer3D:
	var st: AudioStreamMP3 = _streams.get(id + "_flight")
	if st == null or _loops >= MAX_LOOPS or not is_instance_valid(parent):
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = bus
	p.unit_size = 4.0
	p.max_distance = 50.0
	p.volume_db = volume_db - 4.0
	p.pitch_scale = randf_range(0.96, 1.04)
	p.autoplay = true
	parent.add_child(p)
	_loops += 1
	p.tree_exiting.connect(func() -> void: _loops -= 1)
	return p


# ---------------------------------------------------------------- multiplayer
## All sound files of a spell in one blob for an RPC: "SPS1", then per file: kind (1 byte), size (u32), mp3.
## Drops the flight loop first when the total would pass 150 KB. Empty when nothing is loaded.
func pack_bytes(id: String) -> PackedByteArray:
	var out := PackedByteArray()
	if not valid_id(id):
		return out
	var total := 0
	var kinds: Array = []
	for kind in ["cast", "impact", "flight"]:
		var b: PackedByteArray = _bytes.get(id + "_" + kind, PackedByteArray())
		if b.size() > 0 and total + b.size() + 5 <= MAX_PACK:
			kinds.append(kind)
			total += b.size() + 5
	if kinds.is_empty():
		return out
	out.append_array("SPS1".to_ascii_buffer())
	for kind in kinds:
		var b: PackedByteArray = _bytes[id + "_" + kind]
		var head := PackedByteArray()
		head.resize(5)
		head[0] = KINDS.find(kind)
		head.encode_u32(1, b.size())
		out.append_array(head)
		out.append_array(b)
	return out


## Receives a blob from pack_bytes (from another player: everything is checked). Returns the kinds loaded.
func unpack_bytes(id: String, blob: PackedByteArray) -> Array:
	var got: Array = []
	if not valid_id(id) or blob.size() < 9 or blob.size() > MAX_PACK + 64 or blob.slice(0, 4).get_string_from_ascii() != "SPS1":
		return got
	var i := 4
	while i + 5 <= blob.size() and got.size() < KINDS.size():
		var k := int(blob[i])
		var n := int(blob.decode_u32(i + 1))
		i += 5
		if k < 0 or k >= KINDS.size() or n <= 0 or i + n > blob.size():
			break
		if _store(id, KINDS[k], blob.slice(i, i + n), true):
			got.append(KINDS[k])
		i += n
	return got
