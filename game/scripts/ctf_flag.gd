class_name CtfFlag
extends Node3D
## One team's flag in capture the flag (the rules are in ctf.gd): a pole with a cloth in the team
## color that waves in the wind (the banner cloth shader), standing on the stone stand in its castle
## yard (Structures.flag_stands). This node is the flag itself; the ring on the ground and the soft
## light stay at the stand (`stand`, a sibling made by make_stand).
##
## A separate node with a small API, so other code (a later "grab" spell, for example) can move it
## the way the rules do:
##   pick_up(actor)  the actor carries it on the back (Actor.ctf_carry: 10 % slower, no blink)
##   drop(at)        it lies at a safe spot near `at` (Ctf.safe_drop: on the ground, never in deep
##                   water) and goes home by itself after Ctf.RETURN_TIME
##   send_home()     back on its stand
##   state           "home" | "carried" | "dropped"
## Only the rules (the host) call these in a game; clients copy the host's state (ctf.gd).

const CLOTH := preload("res://shaders/cloth.gdshader")
const POLE_H := 2.75
const CLOTH_W := 1.5
const CLOTH_H := 0.95
## Soft column of light over a flag that is not carried (seen across the vale).
const BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 col : source_color = vec4(1.0);
uniform float height = 30.0;
varying float hy;
void vertex() { hy = VERTEX.y / height + 0.5; }
void fragment() {
	float edge = abs(dot(NORMAL, VIEW));
	float a = col.a * (1.0 - smoothstep(0.0, 1.0, hy)) * edge * edge;
	ALBEDO = col.rgb;
	ALPHA = a;
}
"""
## The capture ring on the ground around the stand.
const RING_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 col : source_color = vec4(1.0);
uniform float lit = 1.0;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float ring = smoothstep(0.82, 0.9, r) * (1.0 - smoothstep(0.93, 1.0, r));
	float dash = 0.65 + 0.35 * step(0.0, sin(atan(p.y, p.x) * 12.0 + TIME * 0.8));
	float inner = (1.0 - smoothstep(0.0, 0.92, r)) * 0.1;
	ALBEDO = col.rgb;
	ALPHA = (ring * dash * 0.9 + inner) * col.a * lit * (0.8 + 0.2 * sin(TIME * 2.2));
}
"""

signal changed(flag: CtfFlag)

var team := 0
var color := Color.WHITE
var home := Vector3.ZERO       # the top of the stand (the foot of the pole when it is home)
var home_yaw := 0.0
var state := "home"
var carrier: Actor = null
var return_t := 0.0            # dropped: seconds until it goes home by itself
var stand: Node3D              # ring and light at the stand (made by make_stand)
var _pole: Node3D              # pole, cloth and finial
var _cloth: MeshInstance3D
var _light: OmniLight3D
var _beam: MeshInstance3D
var _label: Label3D
var _ring_mat: ShaderMaterial
var _stand_light: OmniLight3D
var _float_from := Vector3.INF # dropped in water: drifts from there to the bank
var _float_t := 0.0
var _trail := 0.0
var hide_beam_for: Actor = null   # the local player's own carried flag: no column in the eyes


func setup(t: int, c: Color, top: Vector3, yaw: float) -> void:
	team = t
	color = c
	home = top
	home_yaw = yaw
	name = "Flag%d" % t
	_build()
	send_home()
	add_to_group("grabbable")   # the grab spell can drag a dropped flag (scripts/grab.gd)


## Grab spell: only a flag lying on the ground, and only a few meters (it must still be touched to take it).
func grab_rule(_caster: Actor) -> Dictionary:
	return {allowed = state == "dropped", max_distance = 6.0, to_hand = false, net = "host"}


## Grab spell, on the host: the dropped flag slides to pos (kept on safe ground); clients get it in the next state.
func grab_to(pos: Vector3) -> void:
	if state != "dropped":
		return
	global_position = Ctf.safe_drop(pos)
	_float_from = Vector3.INF
	if Game.I and Game.I.ctf:
		Game.I.ctf.mark_changed()


func _build() -> void:
	_pole = Node3D.new()
	add_child(_pole)
	var pole := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.04
	cm.bottom_radius = 0.05
	cm.height = POLE_H
	cm.radial_segments = 8
	cm.rings = 1
	pole.mesh = cm
	pole.material_override = Mats.get_mat("wood")
	pole.position.y = POLE_H / 2.0
	_pole.add_child(pole)
	var fin := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.085
	sm.height = 0.17
	sm.radial_segments = 10
	sm.rings = 5
	fin.mesh = sm
	fin.material_override = Mats.get_mat("gold")
	fin.position.y = POLE_H + 0.06
	_pole.add_child(fin)
	# a short gold crossbar the cloth hangs from
	var bar := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.05, 0.05)
	bar.mesh = bm
	bar.material_override = Mats.get_mat("gold")
	bar.position.y = POLE_H - 0.05
	_pole.add_child(bar)
	var q := PlaneMesh.new()
	q.size = Vector2(CLOTH_W, CLOTH_H)
	q.orientation = PlaneMesh.FACE_Z
	q.subdivide_width = 10
	q.subdivide_depth = 6
	var m := ShaderMaterial.new()
	m.shader = CLOTH
	m.set_shader_parameter("albedo_tex", Mats.tex("quatrefoil_jacquard_fabric", "diff"))
	m.set_shader_parameter("tint", color.lerp(Color.WHITE, 0.12))   # the fabric is dark: a full color
	m.set_shader_parameter("hanging", false)
	m.set_shader_parameter("strength", 0.42)
	m.set_shader_parameter("glow", 0.55)   # reads as a team color from far away, also in shade
	q.material = m
	_cloth = MeshInstance3D.new()
	_cloth.mesh = q
	_cloth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_cloth.position = Vector3(CLOTH_W / 2.0 + 0.04, POLE_H - 0.12 - CLOTH_H / 2.0, 0.0)
	_pole.add_child(_cloth)
	_light = OmniLight3D.new()
	_light.light_color = color
	_light.light_energy = 0.9
	_light.omni_range = 4.5
	_light.shadow_enabled = false
	_light.position = Vector3(0.6, POLE_H - 0.5, 0.0)
	_pole.add_child(_light)
	_beam = MeshInstance3D.new()
	var bc := CylinderMesh.new()
	bc.top_radius = 0.32
	bc.bottom_radius = 0.32
	bc.height = 34.0
	bc.radial_segments = 12
	bc.rings = 1
	bc.cap_top = false
	bc.cap_bottom = false
	_beam.mesh = bc
	var bsh := Shader.new()
	bsh.code = BEAM_SHADER
	var bmat := ShaderMaterial.new()
	bmat.shader = bsh
	bmat.set_shader_parameter("col", Color(color.r, color.g, color.b, 0.28))
	bmat.set_shader_parameter("height", 34.0)
	_beam.material_override = bmat
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.position.y = 17.0 + POLE_H
	add_child(_beam)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0011
	_label.font_size = 30
	_label.outline_size = 9
	_label.modulate = color.lerp(Color.WHITE, 0.45)
	_label.position.y = POLE_H + 0.75
	_label.visible = false
	add_child(_label)


## The ring and the soft light at the stand (stays in the yard). Add it next to the flag.
func make_stand() -> Node3D:
	stand = Node3D.new()
	stand.name = "Stand%d" % team
	stand.position = home
	var ring := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(Ctf.CAPTURE_R * 2.2, Ctf.CAPTURE_R * 2.2)
	ring.mesh = pm
	var sh := Shader.new()
	sh.code = RING_SHADER
	_ring_mat = ShaderMaterial.new()
	_ring_mat.shader = sh
	_ring_mat.set_shader_parameter("col", Color(color.r, color.g, color.b, 0.85))
	ring.material_override = _ring_mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the stand's top is 1.34 m over the yard: the ring lies on the paving
	ring.position.y = -1.34 + 0.09
	stand.add_child(ring)
	_stand_light = OmniLight3D.new()
	_stand_light.light_color = color
	_stand_light.light_energy = 1.4
	_stand_light.omni_range = 7.5
	_stand_light.omni_attenuation = 1.4
	_stand_light.shadow_enabled = false
	_stand_light.position.y = 1.2
	stand.add_child(_stand_light)
	return stand


## Where the flag is (its foot) for the rules: the stand, the carrier's back or the ground.
func flag_pos() -> Vector3:
	return global_position


# ---------------------------------------------------------------- API
func pick_up(actor: Actor) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	_set_carrier(actor)
	state = "carried"
	return_t = 0.0
	_float_from = Vector3.INF
	_place()
	changed.emit(self)


## Drops it at a safe spot near `at` (on the ground, out of deep water). Returns where it lies.
func drop(at: Vector3) -> Vector3:
	var p := Ctf.safe_drop(at)
	var deep := TD.height_at(at.x, at.z) < TD.WATER_Y - 0.6
	_set_carrier(null)
	state = "dropped"
	return_t = Ctf.RETURN_TIME
	global_position = p
	# fell in the water: it floats over to the bank
	_float_from = Vector3(at.x, TD.WATER_Y - 0.15, at.z) if deep else Vector3.INF
	_float_t = 0.0
	_place()
	changed.emit(self)
	return p


## Clients: the host's dropped flag, exactly where the host has it.
func set_dropped(p: Vector3, t_left: float) -> void:
	var was := state
	_set_carrier(null)
	state = "dropped"
	return_t = t_left
	if was != "dropped" or global_position.distance_to(p) > 0.3:
		global_position = p
		_float_from = Vector3.INF
		_place()
	changed.emit(self)


func send_home() -> void:
	_set_carrier(null)
	state = "home"
	return_t = 0.0
	_float_from = Vector3.INF
	global_position = home
	_place()
	changed.emit(self)


func _set_carrier(a: Actor) -> void:
	if carrier != null and is_instance_valid(carrier) and carrier != a:
		carrier.ctf_carry = false
	carrier = a
	if a != null:
		a.ctf_carry = true


# ---------------------------------------------------------------- look
func _place() -> void:
	match state:
		"home":
			rotation = Vector3(0, home_yaw, 0)
			_pole.rotation = Vector3.ZERO
			_cloth.rotation = Vector3.ZERO
		"dropped":
			# stuck in the ground at a slant, easy to see
			rotation = Vector3(0, home_yaw, 0)
			_pole.rotation = Vector3(0.0, 0.0, -0.42)
			_cloth.rotation = Vector3.ZERO
		"carried":
			_cloth.rotation = Vector3(0, -PI / 2.0, 0)   # the cloth streams behind the carrier
	_label.visible = state == "dropped"
	if _stand_light:
		_stand_light.light_energy = 1.4 if state == "home" else 0.35
	if _ring_mat:
		_ring_mat.set_shader_parameter("lit", 1.0 if state == "home" else 0.35)


func _process(dt: float) -> void:
	_beam.visible = state != "carried" or carrier != hide_beam_for
	if state == "carried":
		if carrier == null or not is_instance_valid(carrier):
			return
		var yaw: float = carrier.yaw
		var s: float = carrier.size_scale
		var b := Basis(Vector3.UP, yaw)
		global_position = carrier.global_position + b * Vector3(0.12, carrier.height * 0.38 * s, 0.34 * s)
		rotation = Vector3(0, yaw, 0)
		# strapped across the back, low and leaning back: under the name and health bar, the cloth streams behind
		_pole.rotation = Vector3(0.6, 0.0, 0.0)
		_pole.scale = Vector3.ONE * 0.72 * clampf(s, 0.6, 1.4)
		_cloth.scale = Vector3.ONE * 1.3   # a short pole, but a big cloth (it must read from far away)
		_cloth.position = Vector3(CLOTH_W * 1.3 / 2.0 + 0.04, POLE_H - 0.12 - CLOTH_H * 1.3 / 2.0, 0.0)
		# a light trail
		_trail += dt * minf(40.0, 8.0 + carrier.velocity.length() * 4.0)
		var tip := _cloth.global_position
		while _trail >= 1.0:
			_trail -= 1.0
			Game.I.vfx.glow(tip + Vfx.rand_dir() * 0.35, Vector3(0, 0.25, 0), color.lerp(Color.WHITE, 0.25), 0.16, 0.9, 1.0)
		return
	_pole.scale = Vector3.ONE
	_cloth.scale = Vector3.ONE
	_cloth.position = Vector3(CLOTH_W / 2.0 + 0.04, POLE_H - 0.12 - CLOTH_H / 2.0, 0.0)
	if state == "dropped":
		return_t = maxf(0.0, return_t - dt)
		_label.text = "%d" % ceili(return_t)
		if _float_from != Vector3.INF:
			_float_t += dt / 2.5
			var k := clampf(_float_t, 0.0, 1.0)
			var target := global_position
			if k >= 1.0:
				_float_from = Vector3.INF
			else:
				# drawn from the water to its spot on the bank (the rules already have it there)
				var off := (_float_from - target) * (1.0 - k * k * (3.0 - 2.0 * k))
				_pole.position = global_transform.basis.inverse() * off
				_pole.position.y += sin(_float_t * 18.0) * 0.05
				return
		_pole.position = Vector3.ZERO
	else:
		_pole.position = Vector3.ZERO
