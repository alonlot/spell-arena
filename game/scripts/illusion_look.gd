extends RefCounted
## How illusions look (SpellKinds and Decoy preload this as IllusionLook):
##   appearance(a)       what a wizard looks like: body kind and model, robe and trim colors, weapon and its
##                       enchantment glow (read from actor.body, else actor.rig, else the wizard robe of the peer)
##   make_rig(look)      a Rig dressed like that (call finish_rig once it is in the tree: the enchant glow)
##   shimmer_mat(c)      the faint tell of an illusion: a thin rim of light, a slow band that climbs the body and
##                       (driven by the owner) a short flicker with a ripple; drawn as the meshes' overlay
##   dress(rig, mat)     puts the shimmer on a rig's body (the enchanted weapon keeps its own glow); keep()
##                       puts it back after the rig's own hit flash or status looks
##   spectral(rig, k)    see-through (0 solid .. 1 gone), for ghosts and fading copies
##   shatter(...)        the copy breaks: glass-like shards in its own colors, glints, smoke wisps and a sound
##   to_net / from_net   a look as plain values for the network

const Shards := preload("res://scripts/illusion_shards.gd")

static var _shimmer: Shader
static var _rim: Shader


static func appearance(a) -> Dictionary:
	var look := {kind = "wizard", variant = "wizard", tint = Color("5a1d24"), trim = Color("ff5040"), weapon = "staff",
		enchant = Color(0, 0, 0, 0), height = 1.8}
	var r = null
	if a != null and is_instance_valid(a):
		var b = a.get("body")
		r = b if b is Rig else a.get("rig")
		look.height = float(a.get("height")) if a.get("height") != null else 1.8
	if r is Rig and is_instance_valid(r) and (r as Rig).kind != "dummy":
		var rg: Rig = r
		look.kind = rg.kind
		look.variant = rg._variant if rg._variant != "" else rg.kind
		look.tint = rg.tint
		look.trim = rg.trim
		look.weapon = rg.weapon_name
		look.enchant = rg._enchant
	else:
		# no body drawn here (the local wizard in first person): the robe everybody else sees on it
		var robes: Array = RemotePlayer.ROBES
		var row: Array = robes[absi(Game.I.mp.my_id()) % robes.size()]
		look.tint = Color(row[0])
		look.trim = Color(row[1])
		look.variant = "wizard_hood" if Game.I.mp.active else "wizard"
	# the weapon in hand and its glow come from the wizard itself (a body may not carry them)
	if a is Player:
		var w: Dictionary = (a as Player).weapon
		look.weapon = String(w.get("type", look.weapon))
		var en = w.get("enchant")
		look.enchant = Color(en.colors[0]) if en is Dictionary and en.get("colors") is Array and not en.colors.is_empty() else Color(0, 0, 0, 0)
	elif a is RemotePlayer:
		look.weapon = (a as RemotePlayer).weapon_type
		look.enchant = (a as RemotePlayer).enchant_color
	return look


## A rig dressed like look (the hooded wizard model is its own kind here: the rig picks the hood only
## under a RemotePlayer).
static func make_rig(look: Dictionary) -> Rig:
	var k: String = look.get("kind", "wizard")
	var v: String = look.get("variant", k)
	if k == "wizard" and v == "wizard_hood":
		k = v
	return Rig.make(k, look.get("tint", Color.WHITE), look.get("trim", Color.WHITE), look.get("weapon", "staff"))


## After the rig is in the tree: the weapon's enchant glow.
static func finish_rig(rig: Rig, look: Dictionary) -> void:
	var en: Color = look.get("enchant", Color(0, 0, 0, 0))
	if en.a > 0.0 and rig.weapon_name != "":
		rig.set_weapon(rig.weapon_name, en)


static func shimmer_mat(color: Color, strength := 1.0) -> ShaderMaterial:
	if _shimmer == null:
		_shimmer = Shader.new()
		_shimmer.code = """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(0.7, 0.8, 1.0, 1.0);
uniform float strength = 1.0;
uniform float flicker = 0.0;
uniform float seed = 0.0;
varying float oy;
void vertex() {
	oy = VERTEX.y;
	// the flicker: a quick sideways ripple through the body
	VERTEX.x += sin(VERTEX.y * 34.0 + TIME * 55.0 + seed * 6.0) * 0.022 * flicker;
	VERTEX += NORMAL * 0.003;
}
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	// a soft band of light climbs the body every few seconds
	float band_y = fract(TIME * 0.21 + seed) * 5.0 - 1.2;
	float band = smoothstep(0.16, 0.0, abs(oy - band_y));
	float fine = 0.8 + 0.2 * sin(oy * 70.0 - TIME * 2.5);
	float a = (f * 0.42 * fine + band * (0.07 + 0.3 * f)) * strength;
	a += flicker * (0.12 + f * 0.9) * (0.6 + 0.4 * sin(oy * 90.0 + TIME * 40.0));
	ALBEDO = color.rgb * a;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _shimmer
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("strength", strength)
	m.set_shader_parameter("seed", randf())
	return m


## A soft rim of light (the ally tell of summoned creatures): only the silhouette glows, faintly.
static func rim_mat(color: Color, strength := 1.0) -> ShaderMaterial:
	if _rim == null:
		_rim = Shader.new()
		_rim.code = """
shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(0.5, 1.0, 0.7, 1.0);
uniform float strength = 1.0;
void vertex() { VERTEX += NORMAL * 0.004; }
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.5);
	float pulse = 0.85 + 0.15 * sin(TIME * 2.2);
	ALBEDO = color.rgb * f * 0.55 * strength * pulse;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _rim
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("strength", strength)
	return m


## The rig's body meshes (not its weapon when the weapon carries an enchant glow).
static func body_meshes(rig: Rig) -> Array:
	var out: Array = []
	var skip: Array = []
	if rig.weapon and is_instance_valid(rig.weapon) and rig._enchant.a > 0.0:
		skip = rig.weapon.find_children("*", "MeshInstance3D", true, false)
	for mi in rig.find_children("*", "MeshInstance3D", true, false):
		if not skip.has(mi):
			out.append(mi)
	return out


static func dress(rig: Rig, mat: Material) -> void:
	for mi in body_meshes(rig):
		(mi as MeshInstance3D).material_overlay = mat


## Puts the shimmer back when the rig dropped its own overlay (a hit flash ended, a status passed).
static func keep(rig: Rig, mat: Material) -> void:
	if rig._overlay != null:
		return
	for mi in rig._meshes:
		if is_instance_valid(mi) and (mi as GeometryInstance3D).material_overlay == null:
			if rig.weapon and is_instance_valid(rig.weapon) and rig._enchant.a > 0.0 and rig.weapon.is_ancestor_of(mi):
				continue
			(mi as GeometryInstance3D).material_overlay = mat


## See-through: 0 solid .. 1 gone (GeometryInstance3D.transparency on every mesh).
static func spectral(rig: Node3D, k: float, shadow := true) -> void:
	for mi in rig.find_children("*", "MeshInstance3D", true, false):
		var g := mi as GeometryInstance3D
		g.transparency = clampf(k, 0.0, 1.0)
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow and k < 0.5 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The copy breaks. hit_dir: the way the blow travelled (zero = all around). power 1 = killed, 0.5 = faded.
static func shatter(at: Vector3, height: float, look: Dictionary, color: Color, hit_dir := Vector3.ZERO, power := 1.0) -> void:
	var g := Game.I
	var cols: Array = [look.get("tint", Color.GRAY), (look.get("tint", Color.GRAY) as Color).lightened(0.25), look.get("trim", Color.WHITE),
		(look.get("tint", Color.GRAY) as Color).darkened(0.35), Color(0.82, 0.66, 0.55), color.lerp(Color.WHITE, 0.4)]
	Shards.spawn(g.main, at, height, cols, color, int(34 * power) + 8, hit_dir, power)
	var mid := at + Vector3(0, height * 0.55, 0)
	var vfx: Vfx = g.vfx
	for i in int(22 * power) + 6:
		var p := at + Vector3(randf_range(-0.3, 0.3), randf() * height, randf_range(-0.3, 0.3))
		vfx.glow(p, Vfx.rand_dir() * 1.2 + Vector3(0, 0.8, 0), color.lerp(Color.WHITE, 0.5 + randf() * 0.5), 0.05, randf_range(0.5, 1.1), 1.2)
	# the image's substance drifts off as thin wisps
	for i in int(10 * power) + 5:
		var p := at + Vector3(randf_range(-0.35, 0.35), randf() * height, randf_range(-0.35, 0.35))
		vfx.smoke(p, Vector3(randf_range(-0.4, 0.4), randf_range(0.5, 1.3), randf_range(-0.4, 0.4)), color.darkened(0.25).lerp(Color(0.6, 0.6, 0.66), 0.4),
			randf_range(0.35, 0.7), randf_range(1.1, 1.9), 0.28)
	vfx.flash(mid, color.lerp(Color.WHITE, 0.4), 2.5 * power + 0.5, 5.0, 0.25)
	if power >= 0.9:
		vfx.shockwave(mid, color, 1.6, 0.25, 0.025)
	g.audio.sfx("shatter", mid, 0.45 + 0.35 * power, randf_range(1.15, 1.4))
	g.audio.sfx("whisper", mid, 0.3, 1.3)


## A look as plain values (colors as html) for an RPC, and back.
static func to_net(look: Dictionary) -> Dictionary:
	return {k = look.get("kind", "wizard"), v = look.get("variant", "wizard"), t = (look.get("tint", Color.WHITE) as Color).to_html(false),
		r = (look.get("trim", Color.WHITE) as Color).to_html(false), w = look.get("weapon", "staff"),
		e = (look.get("enchant", Color(0, 0, 0, 0)) as Color).to_html(true), h = float(look.get("height", 1.8))}


static func from_net(d: Dictionary) -> Dictionary:
	var k := String(d.get("k", "wizard"))
	if not (k in ["wizard", "wizard_hood", "archmage", "knight"]):
		k = "wizard"
	var v := String(d.get("v", k))
	if not (v in ["wizard", "wizard_hood", "archmage", "knight"]):
		v = k
	var w := String(d.get("w", "staff"))
	if w != "" and not Weapons.DATA.has(w):
		w = "staff"
	return {kind = k, variant = v, tint = _hcol(d.get("t"), Color("5a1d24")), trim = _hcol(d.get("r"), Color("ff5040")), weapon = w,
		enchant = _hcol(d.get("e"), Color(0, 0, 0, 0)), height = clampf(float(d.get("h", 1.8)), 0.8, 3.0)}


static func _hcol(v, def: Color) -> Color:
	return Color.from_string(v, def) if v is String and (v as String).length() <= 9 else def
