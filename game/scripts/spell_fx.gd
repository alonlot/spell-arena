class_name SpellFx
extends Node3D
## How spells look, per element style. The spell engine (spells.gd) decides what happens;
## this module draws it: projectile bodies and trails, lightning bolts, rune circles,
## ground marks (decals), layered explosions, light pillars, screen effects, hit-stop and sky changes.
## Small spells get the same care as big ones: a layered glow (white-hot centre, colored halo, soft outer
## glow that never shrinks below a few pixels), a hot-headed ribbon, sparks, heat haze, a muzzle flash and a
## clear impact (flare, ring, sparks, mark). Strong spells charge up first (charge_begin/charge_tick).

const STYLES := {
	"fire": {core = 3, ribbon = true, smoke = Color(0.13, 0.11, 0.1), debris = "ember", decal = "scorch"},
	"ice": {core = 2, ribbon = true, smoke = Color(0.85, 0.92, 1.0), debris = "ice", decal = "frost"},
	"lightning": {core = 0, ribbon = true, smoke = Color(0.5, 0.5, 0.6), debris = "", decal = "scorch"},
	"arcane": {core = 0, ribbon = true, smoke = Color(0.35, 0.25, 0.5), debris = "", decal = "rune"},
	"nature": {core = 0, ribbon = false, smoke = Color(0.35, 0.45, 0.25), debris = "leaf", decal = "moss"},
	"shadow": {core = 1, ribbon = false, smoke = Color(0.06, 0.04, 0.08), debris = "", decal = "scorch"},
	"holy": {core = 2, ribbon = true, smoke = Color(1.0, 0.95, 0.8), debris = "", decal = "rune"},
	"water": {core = 2, ribbon = true, smoke = Color(0.8, 0.9, 1.0), debris = "", decal = "splat"},
	"earth": {core = 3, ribbon = false, smoke = Color(0.45, 0.38, 0.3), debris = "rock", decal = "crater"},
	"wind": {core = 0, ribbon = true, smoke = Color(0.85, 0.9, 0.9), debris = "leaf", decal = ""},
	"void": {core = 1, ribbon = false, smoke = Color(0.05, 0.02, 0.08), debris = "rock", decal = "crater"},
	"blood": {core = 1, ribbon = true, smoke = Color(0.25, 0.02, 0.03), debris = "", decal = "splat"},
	"chaos": {core = 3, ribbon = true, smoke = Color(0.2, 0.1, 0.2), debris = "ember", decal = "scorch"},
}

const MAX_TRAILS := 64
const MAX_DECALS := 32
const TRAIL_PTS := 48
## vfx.core of a spell -> core shader mode
const CORE_MODES := {"sharp": 0, "void": 1, "crystal": 2, "smoky": 3, "soft": 4}
const IMPACTS := ["burst", "pillar", "ring", "crater", "implode", "geyser"]
const SLOWMO_COOLDOWN := 6.0
const LAYERED_DENSITY := 0.4   # element particles left when a spell brings its own particle layers
const FORM_SCALE := 0.55       # a form part of scale 1 next to the built-in orb of the same size

var _ribbon_mat: ShaderMaterial
var _trail_mesh: ImmediateMesh
var _trails: Array = []       # {pts, ts, width, color, life, alive}
var _bolts: Array = []        # {a, b, t, dur, width, color, regen, pts (Array of PackedVector3Array)}
var _items: Array = []        # timed nodes: {node, t, dur, kind, mat, ...}
var _decals: Array = []
var _core_mats := {}
var _decal_tex := {}
var _runes_shader: Shader
var _pillar_shader: Shader
var _beam_shader: Shader
var _wall_shader: Shader
var _ice_shader: Shader
var _shield_shader: Shader
var _post: ColorRect
var _post_mat: ShaderMaterial
var _chroma := 0.0
var _blur := 0.0
var _flash := Color(1, 1, 1, 0)
var _stop_t := 0.0
var _sky := {}                # {mode, t, dur}
var _env_base := {}
var _halo_mat: ShaderMaterial
var _haze_mat: ShaderMaterial
var _quad: QuadMesh
var _slowmo_cd := 0.0


func _ready() -> void:
	_runes_shader = load("res://shaders/fx/runes.gdshader")
	_pillar_shader = load("res://shaders/fx/pillar.gdshader")
	_beam_shader = load("res://shaders/fx/beam.gdshader")
	_wall_shader = load("res://shaders/fx/energy_wall.gdshader")
	_ice_shader = load("res://shaders/fx/ice.gdshader")
	_shield_shader = load("res://shaders/fx/shield.gdshader")
	_ribbon_mat = ShaderMaterial.new()
	_ribbon_mat.shader = load("res://shaders/fx/ribbon.gdshader")
	_ribbon_mat.set_shader_parameter("noise_tex", Vfx.noise())
	_quad = QuadMesh.new()
	_quad.size = Vector2(1, 1)
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = load("res://shaders/fx/halo.gdshader")
	_haze_mat = ShaderMaterial.new()
	_haze_mat.shader = load("res://shaders/fx/haze.gdshader")
	_haze_mat.set_shader_parameter("noise_tex", Vfx.noise())
	_trail_mesh = ImmediateMesh.new()
	var tmi := MeshInstance3D.new()
	tmi.mesh = _trail_mesh
	tmi.material_override = _ribbon_mat
	tmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tmi.custom_aabb = AABB(Vector3(-300, -100, -300), Vector3(600, 300, 600))
	add_child(tmi)
	var layer := CanvasLayer.new()
	layer.layer = 0
	add_child(layer)
	_post = ColorRect.new()
	_post.set_anchors_preset(Control.PRESET_FULL_RECT)
	_post.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_post_mat = ShaderMaterial.new()
	_post_mat.shader = load("res://shaders/fx/postfx.gdshader")
	_post_mat.set_shader_parameter("vignette", 0.0)
	_post.material = _post_mat
	_post.visible = false
	layer.add_child(_post)


static func style_of(e: Dictionary, spell: Dictionary) -> String:
	var s = e.get("style", null)
	if s is String and STYLES.has(s):
		return s
	s = spell.get("element", "arcane")
	return s if s is String and STYLES.has(s) else "arcane"


static func look(spell: Dictionary) -> Dictionary:
	var v = spell.get("vfx", null)
	return v if v is Dictionary else {}


static func _num(v, lo: float, hi: float, def: float) -> float:
	if v is float or v is int:
		return clampf(float(v), lo, hi)
	return def


static func _pick(v, list: Array, def: String) -> String:
	return v if v is String and list.has(v) else def


## The look fields of a spell (vfx block), typed, clamped and with defaults; an effect may override
## core and impact. Spells from the network skip the schema, so this checks every value again.
static func look_of(spell: Dictionary, e: Dictionary = {}) -> Dictionary:
	var v := look(spell)
	var cols: Array = spell.get("colors", []) if spell.get("colors") is Array else []
	var c1 := Color.WHITE
	if cols.size() > 1 and cols[1] is String and String(cols[1]).begins_with("#"):
		c1 = Color(cols[1])
	var acc = v.get("accent", null)
	var accent := c1.lerp(Color.WHITE, 0.45)
	if acc is String and acc.begins_with("#") and acc.length() == 7:
		accent = Color(acc)
	# the custom look (vfx.layers / surface / form, the effect's own vfx wins): see SpellLook
	var x := SpellLook.ext(spell, e)
	var layers: Array = x.layers if x.get("layers") is Array else []
	var dens := _num(v.get("density"), 0.3, 2.0, 1.0)
	if not layers.is_empty():
		# the spell's own particle layers carry the look: fewer element particles, so it is not noisy
		dens *= LAYERED_DENSITY
	return {
		intensity = _num(v.get("intensity"), 0.5, 2.0, 1.0),
		density = dens,
		trail_len = _num(v.get("trailLength"), 0.3, 3.0, 1.0),
		glow = _num(v.get("glow"), 0.3, 2.0, 1.0),
		core = _pick(e.get("core", v.get("core")), CORE_MODES.keys(), "auto"),
		impact = _pick(e.get("impact", v.get("impact")), IMPACTS, "auto"),
		accent = accent,
		charge = _num(v.get("charge"), 0.0, 1.0, -1.0),
		layers = layers,
		surface = x.surface if x.get("surface") is Dictionary else {},
		form = x.form if x.get("form") is Array else [],
		pal = SpellLook.palette(spell),
		seed = SpellLook.seed_of(spell),
	}


## True when the layers of a look have this phase (and, if given, this motion).
static func has_phase(lk: Dictionary, phase: String, motion := "") -> bool:
	for l in lk.get("layers", []):
		if l is Dictionary and str(l.get("phase", "impact")) == phase and (motion == "" or str(l.get("motion", "")) == motion):
			return true
	return false


## The surface-formula material of a look for one mesh kind (null = the element look).
static func surface_mat(lk: Dictionary, variant: String, unique := false) -> ShaderMaterial:
	var sf = lk.get("surface", {})
	if not (sf is Dictionary) or sf.is_empty():
		return null
	return SpellShader.material_for(sf, lk.get("pal", []), variant, int(lk.get("seed", 0)), unique)


func clear() -> void:
	_trails.clear()
	_bolts.clear()
	for it in _items:
		if is_instance_valid(it.node):
			it.node.queue_free()
	_items.clear()
	for d in _decals:
		if is_instance_valid(d.node):
			d.node.queue_free()
	_decals.clear()
	_trail_mesh.clear_surfaces()


func _cam() -> Camera3D:
	return get_viewport().get_camera_3d()


func _vfx() -> Vfx:
	return Game.I.vfx


# ---------------------------------------------------------------- materials
func core_mat(style: String, color: Color, c2: Color, energy := 3.0, mode := -1) -> ShaderMaterial:
	var key := style + color.to_html() + c2.to_html() + str(energy) + str(mode)
	if _core_mats.has(key):
		return _core_mats[key]
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/fx/core.gdshader")
	m.set_shader_parameter("noise_tex", Vfx.noise())
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("color2", c2)
	m.set_shader_parameter("energy", energy)
	m.set_shader_parameter("mode", mode if mode >= 0 else STYLES.get(style, STYLES.arcane).core)
	_core_mats[key] = m
	return m


func beam_mat(color: Color, c2: Color, style: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _beam_shader
	m.set_shader_parameter("noise_tex", Vfx.noise())
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("color2", c2)
	m.set_shader_parameter("hot", 1.0 if style in ["holy", "lightning", "fire"] else 0.0)
	return m


# ---------------------------------------------------------------- glow sprites
## A spell color that still shows when added to the screen (very dark colors lean toward the second color).
static func bright(c: Color, c2: Color) -> Color:
	return c if c.get_luminance() > 0.22 else c.lerp(c2, 0.65)


## A glow sprite with its own colors. All of them share one material (per-instance values).
func halo_node(col_a: Color, col_b: Color, radius: float, energy := 1.0, hot := 1.0, mode := 0, min_ang := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _halo_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = radius * 3.0 + 2.0
	mi.scale = Vector3.ONE * radius
	mi.set_instance_shader_parameter("col_a", col_a)
	mi.set_instance_shader_parameter("col_b", col_b)
	mi.set_instance_shader_parameter("energy", energy)
	mi.set_instance_shader_parameter("hot", hot)
	mi.set_instance_shader_parameter("mode", float(mode))
	mi.set_instance_shader_parameter("min_ang", min_ang)
	mi.set_instance_shader_parameter("seed", randf())
	return mi


## A flash that swells and fades: muzzle flashes and hits. normal: if set, mode 2 rings lie across it.
func flare(pos: Vector3, col_a: Color, col_b: Color, radius: float, dur: float, mode := 1, normal := Vector3.ZERO, energy := 1.0) -> void:
	var mi := halo_node(col_a, col_b, radius, energy, 1.0, mode, 0.004)
	add_child(mi)
	mi.global_position = pos
	if normal != Vector3.ZERO:
		mi.set_instance_shader_parameter("billboard", 0.0)
		var up := Vector3.UP if absf(normal.normalized().y) < 0.95 else Vector3.FORWARD
		mi.global_transform = Transform3D(Basis.looking_at(-normal, up).scaled(Vector3.ONE * radius), pos + normal * 0.05)
	_items.append({node = mi, t = 0.0, dur = dur, kind = "ring" if mode == 2 else "flare", r = radius, e = energy})


## Heat shimmer (mode 0) or lens pull (mode 1) that bends the picture around a point.
func haze_node(radius: float, strength: float, mode := 0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _haze_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = radius * 2.0 + 1.0
	mi.scale = Vector3.ONE * radius
	# drawn before the other see-through things, so glows and flames add on top of the bent picture
	mi.sorting_offset = -60.0
	mi.set_instance_shader_parameter("strength", strength)
	mi.set_instance_shader_parameter("mode", float(mode))
	return mi


# ---------------------------------------------------------------- projectile bodies
## Builds the visible body of a projectile. Returns {node, mesh, wings, halo}.
## lk: look_of() of the spell (core type, glow, accent).
## smat: a surface-formula material (vfx.surface) for the glowing parts instead of the element core.
func build_projectile(shape: String, style: String, color: Color, c2: Color, size: float, shapes: Dictionary, lk: Dictionary = {},
		smat: Material = null) -> Dictionary:
	var root := Node3D.new()
	var core: String = lk.get("core", "auto")
	var mode: int = CORE_MODES.get(core, -1)
	var mat: Material = smat if smat else core_mat(style, color, c2, 3.0, mode)
	var out := {node = root, mesh = null, wings = [], halo = null}
	match shape:
		"bird":
			var body := MeshInstance3D.new()
			body.mesh = shapes.orb
			body.material_override = mat
			body.scale = Vector3(0.35, 0.3, 1.0) * size
			root.add_child(body)
			var head := MeshInstance3D.new()
			head.mesh = shapes.orb
			head.material_override = core_mat(style, c2, Color.WHITE)
			head.scale = Vector3.ONE * 0.3 * size
			head.position = Vector3(0, 0.08, -0.45) * size
			root.add_child(head)
			for sgn in [-1.0, 1.0]:
				var pivot := Node3D.new()
				pivot.position = Vector3(0.1 * sgn, 0.05, 0) * size
				var wing := MeshInstance3D.new()
				var pm := PrismMesh.new()
				pm.size = Vector3(0.9, 0.04, 0.7)
				pm.left_to_right = 0.0 if sgn > 0.0 else 1.0
				wing.mesh = pm
				wing.material_override = mat
				wing.scale = Vector3.ONE * size * 1.3
				wing.position = Vector3(0.55 * sgn, 0, 0.1) * size
				wing.rotation.x = PI / 2.0
				pivot.add_child(wing)
				root.add_child(pivot)
				out.wings.append(pivot)
			out.mesh = body
		"meteor":
			var rock := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.5; sm.height = 1.0; sm.radial_segments = 7; sm.rings = 4
			rock.mesh = sm
			var rm: ORMMaterial3D = (Mats.get_mat("rock") as ORMMaterial3D).duplicate()
			rm.albedo_color = Color(0.35, 0.3, 0.28)
			rm.emission_enabled = true
			rm.emission = color
			rm.emission_energy_multiplier = 1.6
			rock.material_override = rm
			rock.scale = Vector3.ONE * size * 1.1
			root.add_child(rock)
			var glow := MeshInstance3D.new()
			glow.mesh = shapes.orb
			glow.material_override = smat if smat else core_mat("fire", color, c2, 2.0)
			glow.scale = Vector3.ONE * size * 1.35
			root.add_child(glow)
			out.mesh = rock
		"blade":
			var b := MeshInstance3D.new()
			var pm := PrismMesh.new()
			pm.size = Vector3(1.8, 0.35, 0.05)
			b.mesh = pm
			b.material_override = mat
			b.scale = Vector3.ONE * size
			b.rotation.x = -PI / 2.0
			var spin := Node3D.new()
			spin.add_child(b)
			root.add_child(spin)
			out.mesh = spin
		"bolt":
			var s := MeshInstance3D.new()
			s.mesh = shapes.spear
			s.material_override = smat if smat else core_mat(style, color.lerp(Color.WHITE, 0.4), c2, 4.0)
			s.scale = Vector3(0.45, 1.5, 0.45) * size
			s.rotation.x = -PI / 2.0
			root.add_child(s)
			out.mesh = s
		"skull":
			var cr := MeshInstance3D.new()
			cr.mesh = shapes.orb
			cr.material_override = smat if smat else core_mat("shadow", color, c2, 3.0)
			cr.scale = Vector3(0.9, 0.85, 1.0) * size
			root.add_child(cr)
			var jaw := MeshInstance3D.new()
			var jb := BoxMesh.new()
			jb.size = Vector3(0.5, 0.18, 0.4)
			jaw.mesh = jb
			jaw.material_override = cr.material_override
			jaw.scale = Vector3.ONE * size
			jaw.position = Vector3(0, -0.38, -0.12) * size
			root.add_child(jaw)
			for sgn in [-1.0, 1.0]:
				var eye := MeshInstance3D.new()
				eye.mesh = shapes.orb
				eye.material_override = core_mat("fire", c2, Color.WHITE, 6.0)
				eye.scale = Vector3.ONE * 0.2 * size
				eye.position = Vector3(0.17 * sgn, 0.02, -0.4) * size
				root.add_child(eye)
			out.mesh = cr
		_:
			var mi := MeshInstance3D.new()
			mi.mesh = shapes.get(shape, shapes.orb)
			mi.material_override = mat
			mi.scale = Vector3.ONE * size
			if shape in ["shard", "spear", "crescent"]:
				mi.rotation.x = -PI / 2.0
			root.add_child(mi)
			out.mesh = mi
	for c in root.get_children():
		if c is GeometryInstance3D:
			c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the layered glow: white-hot centre, colored halo, soft outer glow (readable at any distance)
	var dark: bool = core == "void" or (core == "auto" and STYLES.get(style, STYLES.arcane).core == 1)
	var hot: float = {"sharp": 1.0, "soft": 0.55, "smoky": 0.6, "crystal": 0.9, "void": 0.12}.get(core, 0.15 if dark else 0.9)
	var glow: float = lk.get("glow", 1.0)
	var ca := bright(color, c2).lerp(c2, 0.2)
	var cb: Color = lk.get("accent", c2)
	if dark:
		ca = bright(c2, color)
	var hr := minf(size * 1.8 + 0.2, size * 1.1 + 0.55)
	if shape == "meteor":
		hr = size * 1.9
	if dark:
		hr *= 0.75
		glow *= 0.7
	var h := halo_node(ca, cb, hr, glow, hot, 0, 0.0095)
	root.add_child(h)
	out.halo = h
	# heat shimmer around fire, a lens pull around void
	if size >= 0.28:
		if style == "fire" or core == "smoky" or shape == "meteor":
			root.add_child(haze_node(size * 1.9 + 0.2, 0.03))
		elif dark:
			root.add_child(haze_node(size * 2.4 + 0.3, 0.05, 1))
	return out


## A projectile body composed by the spell (vfx.form, see SpellShapes) with a softer halo around it.
## form: the node SpellShapes.build() made. -Z of the form points along the flight.
func build_form(form: Node3D, style: String, color: Color, c2: Color, size: float, lk: Dictionary = {}) -> Dictionary:
	var root := Node3D.new()
	form.scale = Vector3.ONE * size * FORM_SCALE
	root.add_child(form)
	var glow: float = lk.get("glow", 1.0)
	var ca := bright(color, c2).lerp(c2, 0.2)
	# a soft glow around the body; kept dim so it does not wash the composed shape out into a white blob
	var dark: bool = lk.get("core", "auto") in ["void", "smoky"]
	var h := halo_node(ca, lk.get("accent", c2), minf(size * 1.2 + 0.15, size * 0.8 + 0.4), glow * (0.3 if dark else 0.5), 0.0 if dark else 0.25, 0, 0.0095)
	root.add_child(h)
	if size >= 0.28 and (style == "fire" or lk.get("core", "auto") == "smoky"):
		root.add_child(haze_node(size * 1.7 + 0.2, 0.025))
	return {node = root, mesh = form, wings = [], halo = h, form = true}


## Per-frame body animation of the new shapes.
func animate_projectile(p: Dictionary, dt: float) -> void:
	if p.get("form", false):
		return
	match p.shape:
		"bird":
			var f: float = sin(p.t * 16.0 + p.phase) * 0.8
			p.wings[0].rotation.z = f
			p.wings[1].rotation.z = -f
		"blade":
			p.mesh.rotation.y += dt * 22.0
		"meteor":
			p.mesh.rotation += Vector3(dt * 2.0, dt * 3.1, 0)
		"skull":
			p.mesh.rotation.z = sin(p.t * 7.0) * 0.15


# ---------------------------------------------------------------- trails
## A ribbon that follows a moving thing. wisp 0..1: how much the tail frays into smoky wisps.
func trail_new(color: Color, width: float, life := 0.35, wisp := 0.5) -> Dictionary:
	if _trails.size() >= MAX_TRAILS:
		return {}
	var t := {pts = PackedVector3Array(), ts = PackedFloat32Array(), width = width, color = color, life = life, alive = true, age = 0.0,
		wisp = wisp}
	_trails.append(t)
	return t


func trail_push(t: Dictionary, pos: Vector3) -> void:
	if t.is_empty():
		return
	t.pts.append(pos)
	t.ts.append(t.age)
	if t.pts.size() > TRAIL_PTS:
		t.pts.remove_at(0)
		t.ts.remove_at(0)


func trail_end(t: Dictionary) -> void:
	if not t.is_empty():
		t.alive = false


## Projectile flight: trail point plus the particles of its style. vfx.density scales the amount.
func projectile_tick(p: Dictionary, dt: float) -> void:
	if p.has("trail_r"):
		trail_push(p.trail_r, p.pos)
	var mode: String = p.trail_mode
	if mode == "none":
		return
	var lk: Dictionary = p.get("look", {})
	# fewer particles when the sky is full of projectiles (rain)
	var n_proj: int = Game.I.spells.projectiles.size()
	var budget := 1.0 if n_proj < 30 else (0.5 if n_proj < 80 else 0.25)
	var reps: float = float(lk.get("density", 1.0)) * budget * clampf(dt * 60.0, 0.5, 2.0)
	var n := int(reps)
	if randf() < reps - n:
		n += 1
	for i in n:
		_projectile_particles(p, mode, lk)


func _projectile_particles(p: Dictionary, mode: String, lk: Dictionary) -> void:
	var vfx := _vfx()
	var pos: Vector3 = p.pos
	var size: float = p.size
	var back: Vector3 = -p.vel * 0.04
	var c: Color = p.color
	var c2: Color = p.color2
	var acc: Color = lk.get("accent", c2)
	if mode == "sparks":
		vfx.streak(pos, Vfx.rand_dir() * 4.0 + back, c, size * 0.25, 0.3, 4.0)
		return
	# no dark puffs right in front of the camera when the player throws a big one
	var cam := _cam()
	var smoky := cam == null or cam.global_position.distance_to(pos) > size * 2.5 + 2.5
	if mode == "smoke":
		if smoky:
			vfx.smoke(pos, back + Vector3(0, 0.5, 0), STYLES.get(p.style, STYLES.arcane).smoke, size * 1.2, 1.0, 0.45)
		return
	var style: String = p.style
	if style == "chaos":
		style = ["fire", "lightning", "arcane", "void"][randi() % 4]
	# the look of the core adds its own layer
	match lk.get("core", "auto"):
		"smoky":
			if randf() < 0.5:
				vfx.smoke(pos, back * 0.6 + Vector3(0, 0.6, 0), STYLES.get(p.style, STYLES.arcane).smoke, size * 1.5, 1.1, 0.4)
		"crystal":
			if randf() < 0.6:
				vfx.glow(pos + Vfx.rand_dir() * size * 0.7, back * 0.3, Color(0.9, 0.97, 1.0), size * 0.18 + 0.04, 0.45, 2.0)
		"void":
			var d0 := Vfx.rand_dir()
			vfx.glow(pos + d0 * size * 1.6, -d0 * size * 5.0 + p.vel * 0.9, acc, size * 0.22 + 0.05, 0.28, 0.0)
		"sharp":
			if randf() < 0.5:
				vfx.streak(pos, back * 3.0 + Vfx.rand_dir() * 1.5, acc, size * 0.1 + 0.03, 0.18, 0.0, 2.0)
	if p.shape == "meteor":
		for i in 2:
			vfx.flame(pos + Vfx.rand_dir() * size * 0.3, back * 2.0 + Vfx.rand_dir(), c, size * 1.8, randf_range(0.3, 0.5))
		vfx.smoke(pos, back + Vector3(0, 0.6, 0), Color(0.12, 0.1, 0.1), size * 1.6, 1.8, 0.55)
		if randf() < 0.5:
			vfx.streak(pos + Vfx.rand_dir() * size * 0.5, back * 2.0 + Vfx.rand_dir() * 3.0 + Vector3(0, 1.5, 0), acc, size * 0.12, 0.6, 4.0)
		return
	# sparks and embers shed by the hot core: small spells read as dangerous at a glance
	if style in ["fire", "lightning", "arcane", "holy", "ice"] and randf() < 0.45:
		var sv := back * 1.5 + Vfx.rand_dir() * (2.0 + size * 3.0)
		if style == "fire":
			vfx.streak(pos + Vfx.rand_dir() * size * 0.3, sv + Vector3(0, 1.0, 0), acc.lerp(Color(1.0, 0.6, 0.2), 0.4), size * 0.09 + 0.03, randf_range(0.3, 0.6), -1.5, 1.5)
		else:
			vfx.streak(pos + Vfx.rand_dir() * size * 0.3, sv, acc, size * 0.08 + 0.025, randf_range(0.15, 0.3), 2.0, 2.0)
	match style:
		"fire":
			vfx.flame(pos + Vfx.rand_dir() * size * 0.2, back + Vfx.rand_dir() * 0.5 + Vector3(0, 0.5, 0), c, size * 2.0, randf_range(0.2, 0.38))
			if randf() < 0.35:
				vfx.smoke(pos, back + Vector3(0, 0.8, 0), STYLES.fire.smoke, size * 1.4, 1.2, 0.35)
		"ice":
			vfx.glow(pos + Vfx.rand_dir() * size * 0.5, back, c2.lerp(Color.WHITE, 0.5), size * 0.35, 0.5, 2.0, 1.0)
			if randf() < 0.3:
				vfx.smoke(pos, back * 0.5, Color(0.85, 0.93, 1.0), size * 1.3, 0.9, 0.18)
		"lightning":
			vfx.streak(pos, Vfx.rand_dir() * 6.0, c2.lerp(Color.WHITE, 0.5), size * 0.15, 0.15, 0.0, 3.0)
			if randf() < 0.12:
				bolt(pos, pos + Vfx.rand_dir() * (0.8 + size * 2.0), c, 0.06, 0.08, false)
		"arcane":
			# two motes circle the core and leave sparkles behind
			var a: float = p.t * 14.0
			for k in 2:
				var ak := a + PI * k
				var o: Vector3 = (p.side * cos(ak) + p.up2 * sin(ak)) * (size * 0.9 + 0.1)
				vfx.glow(pos + o, back * 0.5, c2 if k == 0 else acc, size * 0.4 + 0.06, 0.45, 3.0)
		"nature":
			vfx.glow(pos + Vfx.rand_dir() * size * 0.4, back, c, size * 0.5, 0.4)
			if randf() < 0.12:
				vfx.debris("leaf", pos, 1, 2.0, 0.35, 1.6, Vector3.UP, 1.0, c.lerp(Color(0.4, 0.7, 0.2), 0.5))
		"shadow", "void":
			if smoky:
				vfx.smoke(pos + Vfx.rand_dir() * size * 0.3, back + Vfx.rand_dir() * 0.4, STYLES[style].smoke, size * 1.6, 0.7, 0.7, 2.0)
			if randf() < 0.6:
				# energy is pulled into the dark heart
				var d := Vfx.rand_dir()
				vfx.glow(pos + d * size * 1.5, -d * size * 4.0 + p.vel * 0.9, bright(c2, c), size * 0.25 + 0.04, 0.3, 0.0)
		"holy":
			vfx.glow(pos + Vfx.rand_dir() * size * 0.6, Vector3(0, 1.2, 0) + back * 0.3, c2.lerp(Color.WHITE, 0.4), size * 0.4, 0.8, 1.5)
		"water", "blood":
			vfx.drop(pos + Vfx.rand_dir() * size * 0.3, back + Vfx.rand_dir() * 1.5, c.lerp(Color.WHITE, 0.25 if style == "water" else 0.0), size * 0.25, 0.6)
		"earth":
			if randf() < 0.5:
				vfx.smoke(pos, back * 0.5, STYLES.earth.smoke, size * 1.2, 1.0, 0.3)
			if randf() < 0.08:
				vfx.debris("rock", pos, 1, 2.0, size * 0.25, 1.2, -p.vel.normalized(), 0.8)
		"wind":
			var a2: float = p.t * 18.0 + p.phase
			var o2: Vector3 = (p.side * cos(a2) + p.up2 * sin(a2)) * size * 1.4
			vfx.streak(pos + o2, (p.side * -sin(a2) + p.up2 * cos(a2)) * 8.0, Color(0.85, 0.95, 1.0) * 0.5, size * 0.2, 0.25, 0.0, 2.0)


# ---------------------------------------------------------------- lightning
## A jagged bolt from a to b with branches. Lives dur seconds and flickers.
func bolt(a: Vector3, b: Vector3, color: Color, width := 0.12, dur := 0.3, branches := true) -> void:
	if _bolts.size() > 30:
		return
	_bolts.append({a = a, b = b, t = 0.0, dur = dur, width = width, color = color, regen = 0.0, strands = [], branches = branches})


func _jag(a: Vector3, b: Vector3, rough: float) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var d := a.distance_to(b)
	var n := clampi(int(d * 1.6), 4, 40)
	for i in n + 1:
		var k := float(i) / n
		var p := a.lerp(b, k)
		if i > 0 and i < n:
			p += Vfx.rand_dir() * rough * minf(1.0, d * 0.15) * sin(k * PI)
		pts.append(p)
	return pts


func _regen_bolt(bt: Dictionary) -> void:
	bt.strands = [_jag(bt.a, bt.b, 0.9)]
	if bt.branches:
		var main: PackedVector3Array = bt.strands[0]
		for i in randi_range(1, 3):
			if main.size() < 4:
				break
			var s: Vector3 = main[randi_range(1, main.size() - 2)]
			var dir: Vector3 = (bt.b - bt.a).normalized() + Vfx.rand_dir() * 0.9
			bt.strands.append(_jag(s, s + dir.normalized() * bt.a.distance_to(bt.b) * randf_range(0.15, 0.35), 0.5))


# ---------------------------------------------------------------- ribbon drawing
func _strip(pts: PackedVector3Array, widths: PackedFloat32Array, alphas: PackedFloat32Array, color: Color, cam: Vector3,
		uv2 := Vector2.ZERO) -> void:
	var n := pts.size()
	if n < 2:
		return
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for i in n:
		var p := pts[i]
		var tang := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)])
		var side := tang.cross(cam - p)
		if side.length_squared() < 1e-8:
			side = Vector3.UP
		# never thinner than a couple of pixels, so far trails still read
		side = side.normalized() * maxf(widths[i], p.distance_to(cam) * 0.0038)
		var l := p - side
		var r := p + side
		if i > 0:
			var u0 := float(i - 1) / (n - 1)
			var u1 := float(i) / (n - 1)
			var c0 := Color(color.r, color.g, color.b, alphas[i - 1])
			var c1 := Color(color.r, color.g, color.b, alphas[i])
			_tri(prev_l, u0, 0.0, c0, prev_r, u0, 1.0, c0, r, u1, 1.0, c1, uv2)
			_tri(prev_l, u0, 0.0, c0, r, u1, 1.0, c1, l, u1, 0.0, c1, uv2)
		prev_l = l
		prev_r = r


func _tri(a: Vector3, au: float, av: float, ac: Color, b: Vector3, bu: float, bv: float, bc: Color, c: Vector3, cu: float, cv: float, cc: Color,
		uv2: Vector2) -> void:
	_trail_mesh.surface_set_color(ac); _trail_mesh.surface_set_uv(Vector2(au, av)); _trail_mesh.surface_set_uv2(uv2); _trail_mesh.surface_add_vertex(a)
	_trail_mesh.surface_set_color(bc); _trail_mesh.surface_set_uv(Vector2(bu, bv)); _trail_mesh.surface_set_uv2(uv2); _trail_mesh.surface_add_vertex(b)
	_trail_mesh.surface_set_color(cc); _trail_mesh.surface_set_uv(Vector2(cu, cv)); _trail_mesh.surface_set_uv2(uv2); _trail_mesh.surface_add_vertex(c)


func _draw_ribbons(dt: float) -> void:
	_trail_mesh.clear_surfaces()
	var cam := _cam()
	if cam == null:
		return
	var cp := cam.global_position
	var any := false
	for t in _trails.duplicate():
		t.age += dt
		while t.ts.size() > 0 and t.age - t.ts[0] > t.life:
			t.pts.remove_at(0)
			t.ts.remove_at(0)
		if not t.alive and t.pts.size() < 2:
			_trails.erase(t)
			continue
		if t.pts.size() >= 2:
			any = true
	for bt in _bolts.duplicate():
		bt.t += dt
		if bt.t >= bt.dur:
			_bolts.erase(bt)
			continue
		bt.regen -= dt
		if bt.regen <= 0.0:
			bt.regen = 0.05
			_regen_bolt(bt)
		any = true
	if not any:
		return
	_trail_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in _trails:
		var n: int = t.pts.size()
		if n < 2:
			continue
		# head first: the shader expects UV.x = 0 at the head
		var pts := PackedVector3Array()
		var w := PackedFloat32Array()
		var al := PackedFloat32Array()
		for i in range(n - 1, -1, -1):
			var k := float(n - 1 - i) / (n - 1)
			pts.append(t.pts[i])
			# a rounded head that swells, then tapers toward the tail
			w.append(t.width * minf(1.0, 0.45 + k * 6.0) * (1.0 - k * 0.75))
			al.append(clampf(1.0 - (t.age - t.ts[i]) / t.life, 0.0, 1.0))
		_strip(pts, w, al, t.color, cp, Vector2(0.0, t.wisp))
	for bt in _bolts:
		var fade: float = 1.0 - bt.t / bt.dur
		var flick := 0.6 + randf() * 0.4
		for si in bt.strands.size():
			var s: PackedVector3Array = bt.strands[si]
			var w2 := PackedFloat32Array()
			var al2 := PackedFloat32Array()
			var bw: float = bt.width * (1.0 if si == 0 else 0.5)
			for i in s.size():
				w2.append(bw * (1.0 if si == 0 else (1.0 - float(i) / s.size())))
				al2.append(fade * flick)
			_strip(s, w2, al2, bt.color, cp, Vector2(1.0, 0.0))
	_trail_mesh.surface_end()


# ---------------------------------------------------------------- rune circles, pillars
func _draped_plane(center: Vector3, radius: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 10
	var flat := absf(center.y - TD.height_at(center.x, center.z)) > 0.4
	for j in n:
		for i in n:
			var quad := [Vector2(i, j), Vector2(i + 1, j), Vector2(i + 1, j + 1), Vector2(i, j), Vector2(i + 1, j + 1), Vector2(i, j + 1)]
			for q in quad:
				var u: float = q.x / n
				var v: float = q.y / n
				var x := (u - 0.5) * 2.0 * radius
				var z := (v - 0.5) * 2.0 * radius
				var y := 0.0
				if not flat:
					y = TD.height_at(center.x + x, center.z + z) - center.y
				st.set_uv(Vector2(u, v))
				st.add_vertex(Vector3(x, y + 0.07, z))
	return st.commit()


## A turning magic circle. ground: draped on the terrain at pos; else it faces normal.
func runes(pos: Vector3, radius: float, color: Color, c2: Color, dur: float, ground := true, normal := Vector3.UP,
		points := 5.0, energy := 3.0) -> Node3D:
	var mi := MeshInstance3D.new()
	var m := ShaderMaterial.new()
	m.shader = _runes_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("color2", c2)
	m.set_shader_parameter("energy", energy)
	m.set_shader_parameter("points", points)
	m.set_shader_parameter("seed", randf() * 10.0)
	m.set_shader_parameter("grow", 0.0)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if ground:
		mi.mesh = _draped_plane(pos, radius)
		mi.global_position = pos
	else:
		var q := QuadMesh.new()
		q.size = Vector2(radius * 2.0, radius * 2.0)
		mi.mesh = q
		var up := Vector3.UP if absf(normal.y) < 0.95 else Vector3.FORWARD
		mi.global_transform = Transform3D(Basis.looking_at(-normal, up), pos)
	_items.append({node = mi, t = 0.0, dur = dur, kind = "runes", mat = m})
	return mi


func pillar(pos: Vector3, color: Color, radius: float, height: float, dur: float) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius * 0.7
	cm.bottom_radius = radius
	cm.height = height
	cm.cap_top = false
	cm.cap_bottom = false
	cm.radial_segments = 24
	mi.mesh = cm
	var m := ShaderMaterial.new()
	m.shader = _pillar_shader
	m.set_shader_parameter("noise_tex", Vfx.noise())
	m.set_shader_parameter("color", color)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos + Vector3(0, height * 0.5, 0)
	_items.append({node = mi, t = 0.0, dur = dur, kind = "pillar", mat = m})


## A dark sphere that grows and collapses (void, shadow).
func dark_sphere(pos: Vector3, color: Color, c2: Color, r: float, dur: float) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0; sm.height = 2.0; sm.radial_segments = 24; sm.rings = 12
	mi.mesh = sm
	mi.material_override = core_mat("void", color, c2, 3.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.01
	_items.append({node = mi, t = 0.0, dur = dur, kind = "dark", r = r})


# ---------------------------------------------------------------- decals
func _decal_texture(kind: String) -> Array:
	if _decal_tex.has(kind):
		return _decal_tex[kind]
	var S := 128
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var emi: Image = null
	var nz := FastNoiseLite.new()
	nz.seed = randi()
	nz.frequency = 0.06
	nz.fractal_octaves = 3
	if kind == "scorch" or kind == "crater":
		emi = Image.create(S, S, false, Image.FORMAT_RGBA8)
	var spokes := []
	for i in 9:
		spokes.append(randf() * TAU)
	for y in S:
		for x in S:
			var u := (x + 0.5) / S * 2.0 - 1.0
			var v := (y + 0.5) / S * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var a := atan2(v, u)
			var c := Color(0, 0, 0, 0)
			match kind:
				"scorch":
					var k := clampf(1.0 - (r + (n - 0.5) * 0.6), 0.0, 1.0)
					c = Color(0.05, 0.04, 0.035, smoothstep(0.0, 0.5, k) * 0.92)
					var ember := smoothstep(0.62, 0.8, n) * smoothstep(0.85, 0.3, r)
					emi.set_pixel(x, y, Color(1.0, 0.35, 0.05, 1.0) * ember)
				"crater":
					var k2 := clampf(1.0 - (r + (n - 0.5) * 0.4), 0.0, 1.0)
					var crack := 0.0
					for s in spokes:
						crack = maxf(crack, smoothstep(0.06, 0.0, absf(angle_difference(a, s + (n - 0.5) * 0.5))) * smoothstep(1.0, 0.2, r))
					var dark := 0.15 + 0.2 * n
					c = Color(dark * 0.8, dark * 0.7, dark * 0.6, maxf(smoothstep(0.0, 0.45, k2) * 0.85, crack))
					emi.set_pixel(x, y, Color(1.0, 0.4, 0.1, 1.0) * crack * 0.6)
				"frost":
					var k3 := clampf(1.0 - (r + (n - 0.5) * 0.5), 0.0, 1.0)
					var streak := 0.0
					for s in spokes:
						streak = maxf(streak, smoothstep(0.04, 0.0, absf(angle_difference(a, s))) * (1.0 - r))
					c = Color(0.85, 0.93, 1.0, clampf(smoothstep(0.0, 0.4, k3) * (0.45 + n * 0.4) + streak, 0.0, 0.95))
				"splat":
					var k4 := smoothstep(0.55, 0.6, n * 0.9 + (1.0 - r) * 0.7 - 0.2)
					var drop := smoothstep(0.75, 0.78, nz.get_noise_2d(x * 3.0, y * 3.0) * 0.5 + 0.5) * smoothstep(1.0, 0.6, r)
					c = Color(1, 1, 1, maxf(k4, drop) * 0.85)
				"moss":
					var k5 := smoothstep(0.45, 0.6, n + (1.0 - r) * 0.5 - 0.3)
					c = Color(0.25 + n * 0.2, 0.45 + n * 0.2, 0.12, k5 * 0.9)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	var out := [ImageTexture.create_from_image(img), null]
	if emi:
		emi.generate_mipmaps()
		out[1] = ImageTexture.create_from_image(emi)
	_decal_tex[kind] = out
	return out


## A mark on the ground: scorch, crater, frost, splat (tinted by color) or moss. Fades over dur.
## normal: the surface it lies on (walls too); the default is flat ground.
func decal(pos: Vector3, kind: String, size: float, dur: float, color := Color.WHITE, normal := Vector3.UP) -> void:
	if kind == "" or kind == "rune" or Game.I == null:
		return
	if _decals.size() >= MAX_DECALS:
		var old: Dictionary = _decals.pop_front()
		if is_instance_valid(old.node):
			old.node.queue_free()
	var tex := _decal_texture(kind)
	var d := Decal.new()
	d.size = Vector3(size, 2.0, size)
	d.texture_albedo = tex[0]
	if tex[1]:
		d.texture_emission = tex[1]
		d.emission_energy = 4.0
	d.modulate = color if kind == "splat" else Color.WHITE
	d.upper_fade = 0.6
	d.lower_fade = 0.4
	d.normal_fade = 0.5
	add_child(d)
	if absf(normal.normalized().y) > 0.97:
		d.global_position = pos
		d.rotation.y = randf() * TAU
	else:
		# the decal projects along its own Y axis: turn Y to the surface normal
		var y := normal.normalized()
		var x := y.cross(Vector3.UP).normalized().rotated(y, randf() * TAU)
		d.global_transform = Transform3D(Basis(x, y, x.cross(y)), pos)
	_decals.append({node = d, t = 0.0, dur = dur, ember = tex[1] != null})


# ---------------------------------------------------------------- screen effects
func screen_pulse(world_pos: Vector3, strength: float, color := Color(1, 1, 1, 0)) -> void:
	var cam := _cam()
	if cam == null:
		return
	var d := cam.global_position.distance_to(world_pos)
	var k := clampf(strength * (1.0 - d / 60.0), 0.0, 1.0)
	if k <= 0.01:
		return
	_chroma = maxf(_chroma, 0.012 * k)
	_blur = maxf(_blur, 0.05 * k)
	if color.a > 0.0:
		_flash = Color(color.r, color.g, color.b, maxf(_flash.a, color.a * k))
	if not cam.is_position_behind(world_pos):
		var sp := cam.unproject_position(world_pos)
		var vs := get_viewport().get_visible_rect().size
		_post_mat.set_shader_parameter("center", Vector2(clampf(sp.x / vs.x, 0, 1), clampf(sp.y / vs.y, 0, 1)))
	else:
		_post_mat.set_shader_parameter("center", Vector2(0.5, 0.5))


## Freeze the action for a moment (very big impacts).
func hit_stop(dur: float) -> void:
	if Game.I.paused or _stop_t > 0.0 or Game.I.mp.active:
		return
	_stop_t = dur
	Engine.time_scale = 0.12


## A short slow motion for the biggest impacts (real seconds). It has a cooldown so it never gets tiring,
## and it is off in network play (time must run the same for everyone).
func slow_mo(scale: float, dur: float) -> void:
	if Game.I.paused or _stop_t > 0.0 or _slowmo_cd > 0.0 or Game.I.mp.active:
		return
	_slowmo_cd = SLOWMO_COOLDOWN
	_stop_t = dur
	Engine.time_scale = scale
	_chroma = maxf(_chroma, 0.008)
	_blur = maxf(_blur, 0.04)


## The first-person camera feels a blast: shake, a kick away from it and a FOV punch, by distance.
func camera_shock(pos: Vector3, power: float) -> void:
	var pl: Player = Game.I.player
	if pl == null or not pl.alive or not pl.camera.current:
		return
	var d := pl.camera.global_position.distance_to(pos)
	var k := clampf(1.0 - d / (6.0 + power * 14.0), 0.0, 1.0)
	if k <= 0.0:
		return
	pl.blast_kick(pos, power * k)


## Darken or tint the sky for a while (vfx.sky of a spell).
func sky(mode: String, dur: float) -> void:
	if mode == "" or mode == "none":
		return
	var w = Game.I.main.get("world")
	if w == null or w.env == null:
		return
	if _env_base.is_empty():
		var env: Environment = w.env
		_env_base = {bright = env.adjustment_brightness, sat = env.adjustment_saturation, sun = w.sun.light_energy,
			sun_col = w.sun.light_color, fog = env.fog_light_color}
	_sky = {mode = mode, t = 0.0, dur = maxf(2.0, dur)}


func _tick_sky(dt: float) -> void:
	if _sky.is_empty():
		return
	var w = Game.I.main.get("world")
	_sky.t += dt
	var k := minf(1.0, _sky.t / 0.8) * minf(1.0, (_sky.dur - _sky.t) / 1.5)
	k = clampf(k, 0.0, 1.0)
	var env: Environment = w.env
	var tint := Color.WHITE
	var dark := 0.0
	match _sky.mode:
		"darken": dark = 0.55
		"storm": dark = 0.5; tint = Color(0.7, 0.75, 0.95)
		"blood": dark = 0.35; tint = Color(1.0, 0.45, 0.4)
		"golden": dark = -0.15; tint = Color(1.0, 0.85, 0.55)
	env.adjustment_brightness = _env_base.bright * (1.0 - dark * 0.5 * k)
	env.adjustment_saturation = _env_base.sat * (1.0 - 0.3 * k * signf(maxf(dark, 0.0)))
	w.sun.light_energy = _env_base.sun * (1.0 - dark * k)
	w.sun.light_color = _env_base.sun_col.lerp(_env_base.sun_col * tint, k)
	env.fog_light_color = _env_base.fog.lerp(_env_base.fog * tint * (1.0 - dark * 0.6), k)
	if _sky.mode == "storm" and randf() < dt * 0.8 * k:
		var cam := _cam()
		if cam:
			var p := cam.global_position + Vector3(randf_range(-60, 60), 0, randf_range(-60, 60))
			p.y = TD.height_at(p.x, p.z)
			bolt(p + Vector3(randf_range(-8, 8), 70, randf_range(-8, 8)), p, Color(0.75, 0.8, 1.0), 0.5, 0.35)
			_vfx().flash(p + Vector3(0, 20, 0), Color(0.8, 0.85, 1.0), 120.0, 120.0, 0.3)
			Game.I.audio.sfx("thunder", p, 1.0)
	if _sky.t >= _sky.dur:
		env.adjustment_brightness = _env_base.bright
		env.adjustment_saturation = _env_base.sat
		w.sun.light_energy = _env_base.sun
		w.sun.light_color = _env_base.sun_col
		env.fog_light_color = _env_base.fog
		_sky = {}


# ---------------------------------------------------------------- big recipes
## The cast: a magic circle at the hand, a muzzle flash, a cone of sparks along the aim and,
## for the player, a flare at the staff tip. power: the spell's power (bigger casts flash harder).
func cast_flourish(caster: Actor, origin: Vector3, dir: Vector3, spell: Dictionary) -> void:
	var c0 := Color(spell.colors[0]) if spell.has("colors") else Color.WHITE
	var c1 := Color(spell.colors[1]) if spell.has("colors") and spell.colors.size() > 1 else Color.WHITE
	var style := style_of({}, spell)
	var lk := look_of(spell)
	var acc: Color = lk.accent
	var vfx := _vfx()
	var is_player := caster == Game.I.player
	var pw := clampf(float(spell.get("power", 20.0)) / 120.0, 0.0, 1.0)
	var at := origin + dir * (0.5 if is_player else 0.3)
	var cb := bright(c0, c1)
	runes(at, 0.36 * (1.0 + pw * 0.3) if is_player else 0.6 * (1.0 + pw * 0.4), c0, c1, 0.4, false, dir, 5.0 + float(randi() % 3), 2.0 if is_player else 2.5)
	vfx.flash(at, cb, 8.0 + pw * 10.0, 6.0 + pw * 4.0, 0.25)
	# muzzle flash: a hot flare, a shock ring across the aim, a cone of sparks
	var fr := (0.2 if is_player else 0.5) * (1.0 + pw) * float(lk.glow)
	flare(at, cb, acc, fr, 0.14 + pw * 0.08, 1, Vector3.ZERO, 1.2)
	flare(at + dir * 0.1, cb, acc, fr * 1.6, 0.22, 2, dir, 0.8)
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 0.01:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(dir).normalized()
	var dens: float = lk.density
	# close to the first-person camera everything looks bigger: smaller sparks, a little farther out
	var near := 0.45 if is_player else 1.0
	var sp := at + dir * (0.35 if is_player else 0.0)
	for i in int(14 * dens):
		var a := float(i) / 14.0 * TAU
		var o := (side * cos(a) + up * sin(a))
		vfx.glow(sp + o * 0.15, o * 3.0 * near + dir * 2.0, c1, 0.18 * near, 0.35, 3.0)
	for i in int((6 + pw * 10) * dens):
		var v := (dir + Vfx.rand_dir() * 0.45 * near).normalized() * randf_range(5.0, 12.0)
		vfx.streak(sp, v, acc if i % 2 == 0 else cb, (0.05 + pw * 0.04) * near, randf_range(0.12, 0.25), 3.0, 4.0)
	if is_player:
		var tip: Vector3 = Game.I.player.tip_pos()
		flare(tip, cb, acc, 0.16 + pw * 0.15, 0.18, 1, Vector3.ZERO, 0.9)
	match style:
		"fire", "chaos":
			for i in 6:
				vfx.flame(at, dir * 4.0 + Vfx.rand_dir(), c0, 0.4, 0.3)
			vfx.smoke(at + dir * 0.3, dir * 1.5 + Vector3(0, 0.5, 0), STYLES.fire.smoke, 0.5, 0.8, 0.3)
		"lightning":
			for i in 3:
				bolt(at, at + (dir + Vfx.rand_dir() * 0.7).normalized() * 1.5, c0, 0.04, 0.12, false)
		"shadow", "void":
			for i in 10:
				var d := Vfx.rand_dir()
				vfx.glow(at + d * 0.8, -d * 4.0, bright(c1, c0), 0.12, 0.2, 0.0)
		"earth":
			vfx.smoke(at, dir * 2.0, STYLES.earth.smoke, 0.5, 0.8, 0.35)
	sky(look(spell).get("sky", "none"), 5.0)


## The hit of a projectile (or a chain arc): a flash, sparks, a small shock ring, a mark where it hit the
## world. world: it hit the ground or a wall (then it leaves a mark along the surface).
func impact(pos: Vector3, normal: Vector3, color: Color, c2: Color, style: String, size: float, ground := false, lk: Dictionary = {}) -> void:
	var vfx := _vfx()
	var s: Dictionary = STYLES.get(style, STYLES.arcane)
	var dens: float = lk.get("density", 1.0)
	var glow: float = lk.get("glow", 1.0)
	var acc: Color = lk.get("accent", c2)
	var cb := bright(color, c2)
	if normal.length_squared() < 0.01:
		normal = Vector3.UP
	normal = normal.normalized()
	vfx.flash(pos, cb, 6.0 + size * 10.0, 3.0 + size * 5.0, 0.18)
	# the hit reads at once: a hot flare, a shock ring across the surface, a burst of sparks
	flare(pos + normal * 0.1, cb, acc, (0.5 + size * 1.6) * glow, 0.16 + size * 0.06, 1, Vector3.ZERO, 1.1)
	flare(pos, cb, acc, 0.6 + size * 2.4, 0.3 + size * 0.1, 2, normal, 0.9)
	if size >= 0.45:
		vfx.shockwave(pos, cb, 1.0 + size * 2.5, 0.25, 0.025)
	var n := int((10 + size * 16) * dens)
	for i in n:
		var d := (normal + Vfx.rand_dir() * 0.9).normalized()
		if i % 2 == 0:
			vfx.streak(pos, d * randf_range(5.0, 12.0), acc if randf() < 0.45 else cb, 0.06 + size * 0.1, randf_range(0.2, 0.45), 9.0)
		else:
			vfx.glow(pos, d * randf_range(1.0, 4.0), cb, size * 1.2, randf_range(0.15, 0.3), 4.0)
	match style:
		"fire", "chaos":
			for i in 5:
				vfx.flame(pos, normal * 2.0 + Vfx.rand_dir() * 1.5, color, size * 2.2, randf_range(0.25, 0.45))
			vfx.smoke(pos, normal + Vector3(0, 1, 0), s.smoke, size * 2.0, 1.4, 0.4)
			vfx.debris("ember", pos, 2 + int(size * 3), 4.0, 0.12, 1.2, normal, 0.9)
		"ice":
			vfx.debris("ice", pos, 4 + int(size * 4), 6.0, size * 0.5, 1.4, normal, 0.9)
			vfx.smoke(pos, normal * 0.5, s.smoke, size * 2.0, 1.0, 0.25)
		"water", "blood":
			for i in 10:
				vfx.drop(pos, (normal + Vfx.rand_dir() * 0.8).normalized() * randf_range(2.0, 6.0), color, size * 0.35, 0.8)
		"earth", "void":
			vfx.debris("rock", pos, 3 + int(size * 4), 6.0, size * 0.45, 1.6, normal, 0.8)
			vfx.smoke(pos, normal, s.smoke, size * 2.2, 1.2, 0.4)
		"shadow":
			vfx.smoke(pos, normal, s.smoke, size * 2.5, 0.8, 0.7, 2.5)
		"nature":
			vfx.debris("leaf", pos, 4, 3.0, 0.35, 2.0, normal, 1.0, color.lerp(Color(0.4, 0.7, 0.2), 0.5))
		"lightning":
			for i in 2:
				bolt(pos, pos + (normal + Vfx.rand_dir()).normalized() * (1.0 + size * 2.0), color, 0.05, 0.12, false)
		"arcane", "holy":
			for i in int(8 * dens):
				var d2 := Vfx.rand_dir()
				vfx.glow(pos + d2 * 0.1, d2 * randf_range(2.0, 4.0) + normal, c2 if i % 2 == 0 else acc, 0.12 + size * 0.15, randf_range(0.4, 0.7), 2.5)
	var kind: String = lk.get("impact", "auto")
	if kind != "auto" and size >= 0.3:
		_impact_shape(kind, pos, normal, size * 1.6, cb, c2, acc, style, false)
	if ground:
		decal(pos - normal * 0.2, s.decal, maxf(1.0, size * 3.0), 8.0, color, normal)
	camera_shock(pos, 0.12 + size * 0.25)


## Extra layers for vfx.impact (or an effect's "impact"): the shape of a blast.
func _impact_shape(kind: String, pos: Vector3, normal: Vector3, R: float, color: Color, c2: Color, acc: Color, style: String, big: bool) -> void:
	var vfx := _vfx()
	var gy := Game.I.spells.ground_at(pos.x, pos.z, pos.y + 0.5)
	var gpos := Vector3(pos.x, gy, pos.z)
	var near_ground := pos.y - gy < R * 0.8 + 0.5
	match kind:
		"pillar":
			pillar(gpos if near_ground else pos, color.lerp(Color.WHITE, 0.3), R * 0.35 + 0.2, 10.0 + R * 4.0, 0.9 + R * 0.05)
			for i in int(10 + R * 6):
				var o := Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)) * R * 0.3
				vfx.streak(pos + o, Vector3(0, randf_range(10.0, 22.0), 0), acc if i % 2 == 0 else color, 0.08 + R * 0.02, randf_range(0.4, 0.8), -2.0, 0.6)
		"ring":
			for k in 3:
				flare(pos, color, acc, R * (1.2 + k * 0.6), 0.35 + k * 0.12, 2, normal, 1.0 - k * 0.2)
			var side := normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
			var up2 := normal.cross(side)
			for i in int(24 + R * 6):
				var a := float(i) / (24.0 + R * 6.0) * TAU
				var d := side * cos(a) + up2 * sin(a)
				vfx.streak(pos + d * 0.2, d * R * randf_range(4.0, 6.0), acc if i % 3 == 0 else color, 0.07 + R * 0.015, 0.35, 0.0, 2.0)
		"crater":
			vfx.debris("rock", gpos + Vector3(0, 0.4, 0), int(6 + R * 3), R * 3.0, 0.35 + R * 0.08, 2.2, Vector3.UP, 0.7)
			for i in int(8 + R * 2):
				var d2 := Vfx.rand_dir()
				d2.y = absf(d2.y) * 0.25
				vfx.smoke(gpos + Vector3(0, 0.3, 0), d2 * R * 2.0, STYLES.earth.smoke, R * 0.45 + 0.4, randf_range(1.6, 2.6), 0.5, 1.4)
			decal(gpos, "crater", R * 2.6, 16.0, color)
			flare(gpos + Vector3(0, 0.1, 0), color, acc, R * 1.8, 0.5, 2, Vector3.UP, 1.0)
		"implode":
			for i in int(26 + R * 6):
				var d3 := Vfx.rand_dir()
				vfx.glow(pos + d3 * R * 1.6, -d3 * R * 5.0, acc if i % 2 == 0 else c2, 0.25 + R * 0.04, 0.3, 0.0)
				if i % 3 == 0:
					vfx.streak(pos + d3 * R * 1.8, -d3 * R * 6.0, color, 0.08, 0.28, 0.0, 0.0)
			dark_sphere(pos, color, c2, R * 0.45, 0.45)
			vfx.shockwave(pos, acc, R * 1.2, 0.3, -0.04)
		"geyser":
			var col := color.lerp(Color.WHITE, 0.2)
			for i in int(30 + R * 8):
				var v := Vector3(randf_range(-1, 1) * R * 0.6, randf_range(R * 3.0, R * 6.0) + 6.0, randf_range(-1, 1) * R * 0.6)
				if style in ["water", "blood", "nature"]:
					vfx.drop(gpos + Vector3(0, 0.2, 0), v, col, randf_range(0.15, 0.35), randf_range(1.0, 1.6), 14.0)
				elif style == "fire":
					vfx.flame(gpos + Vector3(0, 0.3, 0), v * 0.6, color, R * 0.4 + 0.3, randf_range(0.5, 0.9), 1.0, 0.6)
				else:
					vfx.glow(gpos + Vector3(0, 0.2, 0), v * 0.7, acc if i % 2 == 0 else col, 0.25 + R * 0.04, randf_range(0.8, 1.3), 0.8, 9.0)
			vfx.smoke(gpos, Vector3(0, R * 1.5, 0), STYLES.get(style, STYLES.arcane).smoke, R * 0.6, 2.0, 0.35)
		"burst":
			for i in int(16 + R * 6):
				var d4 := Vfx.rand_dir()
				vfx.streak(pos, d4 * R * randf_range(3.0, 7.0), acc if i % 2 == 0 else color, 0.08 + R * 0.02, randf_range(0.3, 0.6), 6.0, 1.0)
			flare(pos, color, acc, R * 1.5, 0.3, 1, Vector3.ZERO, 1.2)


## Charge-up before a strong spell: motes and light are pulled into the casting hand and a rune circle
## forms in front of it. Returns the state for charge_tick and charge_end.
func charge_begin(spell: Dictionary, dur: float) -> Dictionary:
	var c0 := Color(spell.colors[0]) if spell.has("colors") else Color.WHITE
	var c1 := Color(spell.colors[1]) if spell.has("colors") and spell.colors.size() > 1 else Color.WHITE
	var lk := look_of(spell)
	var circle := runes(Vector3.ZERO, 0.24, c0, c1, dur + 0.2, false, Vector3.FORWARD, 5.0 + float(randi() % 3), 2.2)
	var orb := halo_node(bright(c0, c1), lk.accent, 0.05, lk.glow, 0.8, 0, 0.0)
	add_child(orb)
	return {circle = circle, orb = orb, c0 = c0, c1 = c1, acc = lk.accent, dens = lk.density, style = style_of({}, spell)}


func charge_tick(st: Dictionary, pos: Vector3, dir: Vector3, k: float) -> void:
	var vfx := _vfx()
	var cb := bright(st.c0, st.c1)
	if is_instance_valid(st.circle):
		var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
		var s := 0.35 + 0.65 * k
		st.circle.global_transform = Transform3D(Basis.looking_at(-dir, up).scaled(Vector3.ONE * s), pos + dir * 0.3)
	if is_instance_valid(st.orb):
		st.orb.global_position = pos + dir * 0.05
		st.orb.scale = Vector3.ONE * (0.04 + 0.12 * k * k)
	var n := int((2.0 + k * 3.0) * float(st.dens))
	for i in n:
		# motes come from in front of the hand (the first-person camera is right behind it)
		var d := (Vfx.rand_dir() + dir * 0.9).normalized()
		var r := randf_range(0.18, 0.4) * (1.1 - k * 0.4)
		var life := randf_range(0.12, 0.2)
		var col: Color = st.acc if i % 3 == 0 else (cb if i % 3 == 1 else st.c1)
		if i % 2 == 0:
			vfx.streak(pos + d * r, -d * r / life, col, 0.012 + k * 0.01, life, 0.0, 0.0)
		else:
			vfx.glow(pos + d * r, -d * r / life, col, 0.02 + k * 0.025, life, 0.0)
	match st.style:
		"lightning":
			if randf() < 0.25 + k * 0.4:
				bolt(pos, pos + Vfx.rand_dir() * randf_range(0.3, 0.7), st.c0, 0.02, 0.06, false)
		"fire", "chaos":
			if randf() < 0.5:
				vfx.flame(pos + Vfx.rand_dir() * 0.08, Vector3(0, 0.6, 0), st.c0, 0.12 + k * 0.12, 0.25)
		"shadow", "void":
			if randf() < 0.5:
				vfx.smoke(pos + Vfx.rand_dir() * 0.3, -dir * 0.2, STYLES["void"].smoke, 0.25, 0.4, 0.5, 2.0)


func charge_end(st: Dictionary) -> void:
	if st.is_empty():
		return
	for key in ["circle", "orb"]:
		if is_instance_valid(st[key]):
			st[key].queue_free()


## A layered explosion. R: radius in meters. intensity from the spell's vfx block.
func explosion(pos: Vector3, R: float, color: Color, c2: Color, style: String, intensity := 1.0, lk: Dictionary = {}) -> void:
	var vfx := _vfx()
	var acc: Color = lk.get("accent", c2)
	var kind: String = lk.get("impact", "auto")
	var s: Dictionary = STYLES.get(style, STYLES.arcane)
	var gy := Game.I.spells.ground_at(pos.x, pos.z, pos.y + 0.5)
	var near_ground := pos.y - gy < R * 0.8
	var gpos := Vector3(pos.x, gy, pos.z)
	var inten := clampf(intensity, 0.5, 2.0)
	var big := R * inten
	if style == "chaos":
		style = ["fire", "lightning", "arcane", "void"][randi() % 4]
	vfx.flash(pos, bright(color, c2).lerp(Color.WHITE, 0.3), 25.0 + big * 8.0, R * 4.5, 0.5, big >= 4.0)
	# the first frame: a white-hot flare and a shock ring
	flare(pos, bright(color, c2), acc, R * 1.1 * float(lk.get("glow", 1.0)), 0.22 + R * 0.02, 1, Vector3.ZERO, 0.9)
	if near_ground:
		flare(gpos + Vector3(0, 0.15, 0), bright(color, c2), acc, R * 1.6, 0.45, 2, Vector3.UP, 1.0)
	if kind != "auto":
		_impact_shape(kind, pos, Vector3.UP, R * inten, bright(color, c2), c2, acc, style, big >= 6.0)
	vfx.shockwave(pos, color, R * 1.7, 0.45 + R * 0.02, 0.03 + minf(0.05, big * 0.006))
	vfx.shell(pos, color, R * 0.9, 0.25 + R * 0.02, 0.4)
	if near_ground:
		vfx.ring(gpos + Vector3(0, 0.08, 0), c2, R * 1.3, 0.55)
	# sparks fly out on arcs
	for i in int(10 + big * 6):
		var d := Vfx.rand_dir()
		d.y = absf(d.y) * 0.8 + 0.2
		vfx.streak(pos, d * randf_range(R * 2.0, R * 5.0), c2 if randf() < 0.5 else color, 0.08 + R * 0.015, randf_range(0.4, 0.9), 12.0, 1.2)
	match style:
		"fire":
			# hot flames inside, darker red ones outside, so the fireball has depth instead of one white blob
			for i in int(10 + big * 5):
				var d2 := Vfx.rand_dir()
				var outer := i % 2 == 1
				var fc := color.darkened(0.45) if outer else color
				vfx.flame(pos + d2 * R * 0.2, d2 * R * randf_range(1.2, 2.6) * (1.25 if outer else 0.8) + Vector3(0, R * 0.5, 0), fc,
					R * randf_range(0.45, 0.75), randf_range(0.5, 0.9), 3.0, 0.7)
			for i in int(4 + big * 2):
				vfx.smoke(pos + Vfx.rand_dir() * R * 0.4, Vector3(randf_range(-1, 1), randf_range(2.0, 4.0), randf_range(-1, 1)), s.smoke, R * 0.5, randf_range(2.2, 3.5), 0.6, 0.8)
			vfx.debris("ember", pos, int(6 + big * 2), R * 2.5, 0.25, 2.0, Vector3.UP, 1.0)
		"ice":
			vfx.debris("ice", pos, int(8 + big * 3), R * 3.0, 0.7, 2.2, Vector3.UP, 1.0)
			for i in int(6 + big * 2):
				var d3 := Vfx.rand_dir()
				d3.y = absf(d3.y) * 0.2
				vfx.smoke(gpos + Vector3(0, 0.4, 0), d3 * R * 1.5, s.smoke, R * 0.45, randf_range(1.8, 2.6), 0.35, 1.5)
			for i in 20:
				vfx.glow(pos + Vfx.rand_dir() * R * 0.6, Vector3(0, 0.3, 0), Color(0.9, 0.97, 1.0), 0.15, randf_range(1.0, 2.0), 0.5, 0.3)
		"lightning":
			for i in 5 + int(big * 0.5):
				var to := pos + Vfx.rand_dir() * R * 1.4
				if near_ground:
					to.y = gy
				bolt(pos, to, color.lerp(Color.WHITE, 0.4), 0.1 + R * 0.01, 0.35)
			bolt(pos + Vector3(randf_range(-2, 2), 40, randf_range(-2, 2)), pos, Color(0.9, 0.95, 1.0), 0.35 + R * 0.03, 0.3)
			vfx.smoke(pos, Vector3(0, 1.5, 0), s.smoke, R * 0.5, 1.5, 0.3)
		"arcane", "holy":
			if near_ground:
				runes(gpos, R * 1.1, color, c2, 1.4, true, Vector3.UP, 6.0, 3.5)
			if style == "holy":
				pillar(gpos, color.lerp(Color.WHITE, 0.4), R * 0.45, 30.0, 1.2)
			for i in int(20 + big * 6):
				var d4 := Vfx.rand_dir()
				vfx.glow(pos + d4 * R * 0.3, d4 * R * randf_range(1.0, 2.5), c2 if randf() < 0.5 else color, 0.35, randf_range(0.5, 1.1), 2.0)
		"nature":
			vfx.debris("leaf", pos, int(12 + big * 3), R * 2.0, 0.45, 3.0, Vector3.UP, 1.0, color.lerp(Color(0.4, 0.7, 0.2), 0.5))
			for i in int(10 + big * 3):
				vfx.glow(pos + Vfx.rand_dir() * R * 0.5, Vector3(0, 1.0, 0) + Vfx.rand_dir(), color, 0.3, randf_range(0.8, 1.6), 1.0)
			vfx.smoke(pos, Vector3(0, 1, 0), s.smoke, R * 0.5, 2.0, 0.3)
		"shadow", "void":
			# first pulled in, then the dark heart bursts
			for i in int(20 + big * 4):
				var d5 := Vfx.rand_dir()
				vfx.glow(pos + d5 * R * 1.4, -d5 * R * 3.0, c2, 0.3, 0.35, 0.5)
			dark_sphere(pos, color, c2, R * 0.7, 0.7)
			for i in int(6 + big * 2):
				vfx.smoke(pos + Vfx.rand_dir() * R * 0.4, Vfx.rand_dir() * R * 1.2 + Vector3(0, 1, 0), s.smoke, R * 0.5, randf_range(1.5, 2.5), 0.75, 1.5)
			if style == "void":
				vfx.debris("rock", gpos + Vector3(0, 0.5, 0), int(5 + big * 2), R * 2.0, 0.6, 2.0, Vector3.UP, 0.7)
		"water", "blood":
			for i in int(30 + big * 8):
				var d6 := Vfx.rand_dir()
				d6.y = absf(d6.y) + 0.3
				vfx.drop(pos, d6.normalized() * randf_range(R * 1.5, R * 3.5), color.lerp(Color.WHITE, 0.2 if style == "water" else 0.0), randf_range(0.15, 0.35), randf_range(0.8, 1.4), 14.0)
			vfx.smoke(pos, Vector3(0, 1, 0), s.smoke, R * 0.5, 1.2, 0.3 if style == "water" else 0.5)
		"earth":
			vfx.debris("rock", gpos + Vector3(0, 0.5, 0), int(10 + big * 3), R * 3.0, 0.7, 2.5, Vector3.UP, 0.7)
			for i in int(6 + big * 2):
				var d7 := Vfx.rand_dir()
				d7.y = absf(d7.y) * 0.3
				vfx.smoke(gpos + Vector3(0, 0.6, 0), d7 * R * 1.8 + Vector3(0, 1, 0), s.smoke, R * 0.5, randf_range(2.0, 3.0), 0.55, 1.2)
		"wind":
			for i in 36:
				var a := float(i) / 36.0 * TAU
				var o := Vector3(cos(a), 0, sin(a))
				vfx.streak(pos + o * R * 0.3, (o * 0.6 + Vector3(-o.z, 0.25, o.x)) * R * 3.0, Color(0.8, 0.9, 1.0) * 0.6, 0.1, 0.5, 0.0, 1.5)
			vfx.debris("leaf", pos, 8, R * 2.5, 0.3, 2.0, Vector3.UP, 1.0, Color(0.55, 0.6, 0.3))
	if near_ground:
		decal(gpos, s.decal, R * 2.2, 14.0, color)
	screen_pulse(pos, 0.4 + big * 0.12, Color(color.r, color.g, color.b, 0.12) if big >= 6.0 else Color(1, 1, 1, 0))
	camera_shock(pos, 0.4 + big * 0.22)
	var cam := _cam()
	if cam and cam.global_position.distance_to(pos) < 45.0:
		if big >= 6.0:
			slow_mo(0.3, 0.32)
		elif big >= 3.5:
			hit_stop(0.05)


## The look of a summon appearing, a heal or a blink.
func heal_fx(actor: Actor, color: Color) -> void:
	var base := actor.global_position
	pillar(base, color, 0.9, 12.0, 1.1)
	runes(base, 1.4, color, Color.WHITE, 1.1, true, Vector3.UP, 6.0, 2.5)
	var vfx := _vfx()
	for i in 40:
		var a := randf() * TAU
		var r := randf_range(0.3, 1.0)
		vfx.glow(base + Vector3(cos(a) * r, randf() * 0.3, sin(a) * r), Vector3(0, randf_range(1.5, 3.5), 0), color.lerp(Color.WHITE, 0.3), 0.25, randf_range(0.8, 1.4), 0.5)


func blink_fx(start: Vector3, end: Vector3, color: Color, c2: Color) -> void:
	var vfx := _vfx()
	# implosion where you were, burst where you land
	for i in 30:
		var d := Vfx.rand_dir()
		vfx.glow(start + d * 1.6, -d * 5.0, c2, 0.3, 0.3, 0.5)
		vfx.streak(end, d * randf_range(5.0, 10.0), color, 0.08, 0.35, 2.0)
	vfx.shockwave(end, color, 3.0, 0.35, 0.05)
	vfx.flash(end, color, 12.0, 8.0, 0.3)
	vfx.smoke(start, Vector3(0, 0.5, 0), Color(0.3, 0.3, 0.35), 1.2, 0.9, 0.35)
	if start.distance_to(end) > 1.0:
		var t := trail_new(color, 0.5, 0.4)
		if not t.is_empty():
			for k in 10:
				trail_push(t, start.lerp(end, k / 9.0))
			trail_end(t)


## A hex shield bubble for an actor. Returns the material so the actor can ripple it on hits.
func shield_mat(color: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shield_shader
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("energy", 2.0)
	return m


## Material for a wall of the given style. Returns {mat, kind}: kind rock, ice or energy.
func wall_mat(style: String, color: Color, c2: Color) -> Dictionary:
	match style:
		"ice":
			var m := ShaderMaterial.new()
			m.shader = _ice_shader
			m.set_shader_parameter("noise_tex", Vfx.noise())
			m.set_shader_parameter("tint", color.lerp(Color(0.7, 0.9, 1.0), 0.5))
			return {mat = m, kind = "ice"}
		"fire", "arcane", "holy", "lightning", "shadow", "void", "chaos", "blood", "wind", "water":
			var m2 := ShaderMaterial.new()
			m2.shader = _wall_shader
			m2.set_shader_parameter("noise_tex", Vfx.noise())
			m2.set_shader_parameter("color", color)
			m2.set_shader_parameter("color2", c2)
			m2.set_shader_parameter("energy", 2.5 if style != "shadow" and style != "void" else 1.5)
			return {mat = m2, kind = "energy"}
	return {mat = null, kind = "rock"}


## Particles that rise from a wall of the given style.
func wall_tick(pos: Vector3, yaw: float, length: float, h: float, color: Color, style: String) -> void:
	var vfx := _vfx()
	var along := Vector3(cos(yaw), 0, -sin(yaw))
	var p := pos + along * randf_range(-0.5, 0.5) * length
	match style:
		"fire", "chaos":
			vfx.flame(p + Vector3(0, randf() * h * 0.3, 0), Vector3(0, randf_range(2.0, 4.0), 0), color, randf_range(0.8, 1.4), randf_range(0.4, 0.8), 1.0, 0.4)
			if randf() < 0.2:
				vfx.smoke(p + Vector3(0, h, 0), Vector3(0, 1.5, 0), STYLES.fire.smoke, 1.2, 2.0, 0.3)
		"ice":
			if randf() < 0.3:
				vfx.smoke(p, Vector3(randf_range(-0.5, 0.5), 0.1, randf_range(-0.5, 0.5)), STYLES.ice.smoke, 1.0, 2.0, 0.15)
		"lightning":
			if randf() < 0.15:
				var a := p + Vector3(0, randf() * h, 0)
				bolt(a, a + along * randf_range(-2, 2) + Vector3(0, randf_range(-1, 1), 0), color, 0.05, 0.1, false)
		"shadow", "void":
			vfx.smoke(p + Vector3(0, randf() * h, 0), Vector3(0, 0.6, 0), STYLES.shadow.smoke, 1.0, 1.0, 0.5)
		"arcane", "holy":
			vfx.glow(p + Vector3(0, randf() * h, 0), Vector3(0, 1.2, 0), color, 0.25, 0.8, 0.5)


# ---------------------------------------------------------------- tick
func _process(dt: float) -> void:
	var real_dt := dt / maxf(0.05, Engine.time_scale)
	_slowmo_cd = maxf(0.0, _slowmo_cd - real_dt)
	if _stop_t > 0.0:
		# real time, not game time; slow motion eases back to full speed at the end
		_stop_t -= real_dt
		if _stop_t <= 0.0:
			Engine.time_scale = 1.0
		elif _stop_t < 0.12 and Engine.time_scale < 1.0:
			Engine.time_scale = lerpf(1.0, Engine.time_scale, _stop_t / 0.12)
	_draw_ribbons(dt)
	for it in _items.duplicate():
		it.t += dt
		var k: float = it.t / it.dur
		if k >= 1.0 or not is_instance_valid(it.node):
			if is_instance_valid(it.node):
				it.node.queue_free()
			_items.erase(it)
			continue
		match it.kind:
			"runes":
				it.mat.set_shader_parameter("grow", minf(1.0, it.t / 0.25))
				it.mat.set_shader_parameter("alpha", minf(1.0, (1.0 - k) * 3.0))
			"pillar":
				it.mat.set_shader_parameter("alpha", minf(1.0, it.t * 6.0) * minf(1.0, (1.0 - k) * 2.5))
				it.node.scale = Vector3(1.0 + k * 0.4, 1.0, 1.0 + k * 0.4)
			"dark":
				var e := sin(k * PI)
				it.node.scale = Vector3.ONE * maxf(0.01, it.r * e)
			"flare":
				# swells fast, fades with a soft tail
				var sw := 0.55 + 0.45 * (1.0 - pow(1.0 - minf(1.0, k * 3.0), 3.0))
				it.node.scale = Vector3.ONE * it.r * sw
				it.node.set_instance_shader_parameter("energy", it.e * pow(1.0 - k, 1.6))
			"ring":
				var g := 1.0 - pow(1.0 - k, 3.0)
				it.node.set_instance_shader_parameter("ring", 0.12 + 0.88 * g)
				it.node.set_instance_shader_parameter("energy", it.e * (1.0 - k))
			"follow":
				pass
	for d in _decals.duplicate():
		d.t += dt
		if not is_instance_valid(d.node) or d.t >= d.dur:
			if is_instance_valid(d.node):
				d.node.queue_free()
			_decals.erase(d)
			continue
		var node: Decal = d.node
		var f: float = clampf((d.dur - d.t) / (d.dur * 0.35), 0.0, 1.0)
		node.albedo_mix = f
		if d.ember:
			node.emission_energy = 4.0 * maxf(0.0, 1.0 - d.t / 3.0)
	# screen effects fade in real time, so a slow motion does not stretch them
	_chroma = maxf(0.0, _chroma - real_dt * 0.05)
	_blur = maxf(0.0, _blur - real_dt * 0.25)
	_flash.a = maxf(0.0, _flash.a - real_dt * 0.6)
	var on := _chroma > 0.0005 or _blur > 0.002 or _flash.a > 0.005
	_post.visible = on
	if on:
		_post_mat.set_shader_parameter("chroma", _chroma)
		_post_mat.set_shader_parameter("blur", _blur)
		_post_mat.set_shader_parameter("flash", _flash)
	if Game.I and Game.I.main:
		_tick_sky(dt)
