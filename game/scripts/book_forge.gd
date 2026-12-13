class_name BookForge
extends Node3D
## The forge wait, shown in the hand-held spellbook (child of the player's book node).
## While the spell forge works (a few seconds), the Spell Creator page glows, the heard words are
## written on the left page letter by letter, and ink runes write themselves line by line on the
## right page, with a soft quill scratch and small sparks. When the spell comes, the page binds
## with a flash (the game then turns to the new page). When the forge fails, the ink fades and the
## page says why. The player keeps moving and fighting the whole time; only the book shows it.
##
## Game calls: begin(words, color) -> job id, bind(job, spell), fail(job, why).

const INK := Color(0.25, 0.14, 0.06)
const SYL := ["ar", "ve", "lum", "tor", "is", "ka", "ren", "os", "ul", "sae", "mor", "thi", "an", "ex", "qua", "vi",
	"nox", "ra", "el", "dun", "ium", "fer", "sol", "cae", "lis", "or", "um", "gra", "tem", "pyr"]
const LINE_CHARS := 22
const MAX_LINES := 7
const CHAR_DT := 0.055          # seconds per letter of ink

var player: Player
var jobs := {}                  # id -> {words, color, t}
var _next := 1
var _words := ""                # the newest job's words
var _color := Color("b45cff")
var _shown_words := 0.0         # letters of the words written so far
var _ink := ""                  # the rune text to write
var _shown_ink := 0.0
var _state := "idle"            # idle | writing | bind | fade
var _state_t := 0.0
var _msg := ""
var _glow: Array[MeshInstance3D] = []
var _glow_mat: StandardMaterial3D
var _quill: AudioStreamPlayer
var _scratch: Array[AudioStreamWAV] = []
var _scratch_t := 0.0
var _spark_t := 0.0
var _overriding := false


func setup(p: Player, book: Node3D) -> void:
	player = p
	book.add_child(self)
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_mat.no_depth_test = false
	_glow_mat.render_priority = -1   # drawn before the page text: added light must not wash the ink out
	_glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# a glow at the page's edges; the middle stays clear so the ink can be read
	# a soft ring: clear in the middle (the ink stays readable), brightest near the page's border,
	# fading out to nothing at the quad's edge (no hard frame)
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 0.78, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	_glow_mat.albedo_texture = tex
	_glow_mat.albedo_color = Color(1, 1, 1, 0)
	for s in [-1.0, 1.0]:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(0.23, 0.31)
		q.mesh = qm
		q.material_override = _glow_mat
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var tilt: float = -s * 0.12
		var nrm := Vector3(-sin(tilt), cos(tilt), 0.0)
		q.basis = Basis(Vector3(0, 0, 1), tilt) * Basis(Vector3(1, 0, 0), -PI / 2.0)
		q.position = Vector3(s * 0.085, 0.006, 0) + nrm * 0.013
		q.layers = Player.FP_LAYER
		q.visible = false
		add_child(q)
		_glow.append(q)
	_quill = AudioStreamPlayer.new()
	_quill.bus = "UI" if AudioServer.get_bus_index("UI") >= 0 else "Master"
	_quill.volume_db = -17.0
	add_child(_quill)
	for i in 4:
		_scratch.append(_make_scratch(0.07 + i * 0.03, 2600.0 + i * 500.0))


## A new forge request. Returns its job id.
func begin(words: String, color: Color) -> int:
	var id := _next
	_next += 1
	jobs[id] = {words = words, color = color}
	_words = words
	_color = color
	_shown_words = 0.0
	_ink = _make_ink(words)
	_shown_ink = 0.0
	_state = "writing"
	_state_t = 0.0
	_msg = ""
	if player:
		ForgeMotes.of(player).begin(ElementGuess.guess(words))   # CASTFX hook: motes gather at the staff and book
	return id


## The spell came: the page binds with a flash.
func bind(id: int, spell: Dictionary) -> void:
	if not jobs.has(id):
		return
	jobs.erase(id)
	if not jobs.is_empty():
		return   # an older request ended; the newest one is still writing
	_color = Color(String(spell.get("colors", ["#ffd070"])[0]))
	_msg = String(spell.get("name", ""))
	_state = "bind"
	_state_t = 0.0
	_shown_words = _words.length()
	_shown_ink = _ink.length()
	if player:
		ForgeMotes.of(player).bind(_color)   # CASTFX hook: the swirl collapses into the book
		player.book_flash = 0.6
		var at := _page_pos(1.0)
		Game.I.vfx.flash(at, _color, 2.2, 2.0, 0.4)
		Game.I.vfx.burst(at, 26, _color, Color.WHITE, 1.4, 0.05, 0.55)


## The forge failed: the ink fades, the page says why.
func fail(id: int, why: String) -> void:
	if not jobs.has(id):
		return
	jobs.erase(id)
	if not jobs.is_empty():
		return
	_msg = why
	_state = "fade"
	_state_t = 0.0
	if player:
		ForgeMotes.of(player).fail()   # CASTFX hook: the motes fall as ash


func busy() -> bool:
	return _state != "idle"


## A point on the right (s = 1) or left (s = -1) page, in the world.
func _page_pos(s: float, along := 0.0) -> Vector3:
	var p := get_parent() as Node3D
	if p == null:
		return Vector3.ZERO
	return p.to_global(Vector3(s * 0.085, 0.03, along))


func _make_ink(words: String) -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(words)
	var lines: PackedStringArray = []
	for l in MAX_LINES:
		var line := ""
		while line.length() < LINE_CHARS - 6:
			var w := ""
			for k in rng.randi_range(1, 3):
				w += SYL[rng.randi() % SYL.size()]
			line += ("" if line == "" else " ") + w
		lines.append(line.left(LINE_CHARS))
	return "\n".join(lines)


## A short dry quill scratch: band-passed noise with a few rough bumps.
func _make_scratch(dur: float, freq: float) -> AudioStreamWAV:
	var rate := 22050
	var n := int(dur * rate)
	var data := PackedByteArray()
	data.resize(n * 2)
	var lp := 0.0
	var bp := 0.0
	var k := 2.0 * sin(PI * freq / rate)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(freq)
	for i in n:
		var t := float(i) / n
		var env := sin(PI * t) * (0.6 + 0.4 * absf(sin(t * 38.0)))
		var x := rng.randf() * 2.0 - 1.0
		lp += k * bp
		var hp := x - lp - 0.7 * bp
		bp += k * hp
		data.encode_s16(i * 2, int(clampf(bp * env * 0.5, -1.0, 1.0) * 26000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	return w


func _process(dt: float) -> void:
	if player == null or _state == "idle":
		return
	var g := Game.I
	_state_t += dt
	var on_creator := g != null and g.page == 0
	var a := 0.0
	match _state:
		"writing":
			var before := int(_shown_words) + int(_shown_ink)
			if _shown_words < _words.length():
				_shown_words += dt / CHAR_DT
			else:
				_shown_ink = minf(_shown_ink + dt / CHAR_DT, _ink.length())
				if _shown_ink >= _ink.length():
					_shown_ink = 0.0   # the page fills, then a fresh line of ink starts again
					_ink = _make_ink(_ink)
			a = 0.28 + 0.08 * sin(_state_t * 5.0)
			var wrote := int(_shown_words) + int(_shown_ink) != before
			_scratch_t -= dt
			if wrote and on_creator and _scratch_t <= 0.0:
				_scratch_t = randf_range(0.12, 0.3)
				_quill.stream = _scratch[randi() % _scratch.size()]
				_quill.pitch_scale = randf_range(0.85, 1.2)
				_quill.play()
			_spark_t -= dt
			if on_creator and _spark_t <= 0.0:
				_spark_t = 0.09
				var s := -1.0 if _shown_words < _words.length() else 1.0
				g.vfx.burst(_page_pos(s, randf_range(-0.08, 0.08)), 2, _color, Color.WHITE, 0.5, 0.025, 0.45, Vector3.UP, 0.8)
			if on_creator:
				player.book_read = maxf(player.book_read, 0.3)   # hold the book up to see the ink
		"bind":
			a = clampf(1.0 - _state_t / 0.7, 0.0, 1.0) * 0.9
			if _state_t > 0.8:
				_finish()
				return
		"fade":
			a = clampf(0.3 - _state_t * 0.2, 0.0, 0.3)
			if on_creator:
				player.book_read = maxf(player.book_read, 0.3)
			if _state_t > 3.2:
				_finish()
				return
	_glow_mat.albedo_color = Color(_color.r, _color.g, _color.b, a)
	for q in _glow:
		q.visible = on_creator and a > 0.01
	if on_creator:
		_write_pages()
	elif _overriding:
		_restore()


func _write_pages() -> void:
	var lp: Label3D = player._page_left
	var rp: Label3D = player._page_right
	if lp == null or rp == null:
		return
	_overriding = true
	lp.render_priority = 2   # after the glow ring and the motes, so the ink stays dark
	rp.render_priority = 2
	var left := ""
	var right := ""
	var ink_col := INK
	match _state:
		"writing":
			left = "\n\n\nThe forge writes\nyour words:\n\n\"%s\"" % _words.left(int(_shown_words)).left(90)
			right = _ink.left(int(_shown_ink))
			ink_col = _ink_of(0.3)
		"bind":
			left = "\n\n\nThe page binds:\n\n%s" % _msg
			right = _ink
			ink_col = _ink_of(0.45)
		"fade":
			var k := clampf(_state_t / 1.6, 0.0, 1.0)
			left = "\n\n\nThe ink fades.\n\n%s" % _msg.left(120)
			right = _ink
			rp.modulate = Color(ink_col.r, ink_col.g, ink_col.b, 1.0 - k)
	if lp.text != left:
		lp.text = left
	if rp.text != right:
		rp.text = right
	if _state != "fade":
		rp.modulate = ink_col


## Ink in the spell's colour that stays dark enough to read on the white page (ice, wind and holy
## colours are almost white).
func _ink_of(mix: float) -> Color:
	var c := INK.lerp(_color.darkened(0.55), mix)
	while c.get_luminance() > 0.22:
		c = c.darkened(0.2)
	return c


## Back to the page's own text.
func _restore() -> void:
	_overriding = false
	if player._page_right:
		player._page_right.modulate = INK
	var g := Game.I
	if g:
		g.show_page(g.page, false)


func _finish() -> void:
	_state = "idle"
	for q in _glow:
		q.visible = false
	if _overriding:
		_restore()
