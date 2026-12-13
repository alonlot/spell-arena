class_name SpellLights
extends Node3D
## Real light from spells. Projectiles, beams, zones, walls, summons, explosions and light spells ask for a
## light here; a fixed pool of OmniLights (and a few SpotLights) goes to the most important requests
## (brightness and size, nearness to the camera). Lights fade in and out instead of popping, flicker by
## element, fade with distance, and only the top few cast shadows (at quality 2).

const MAX_OMNI := 16
const MAX_SPOT := 4
const MAX_SHADOWS := 3

var _omni: Array[Light3D] = []
var _spot: Array[Light3D] = []
var _reqs: Array = []
var _shadows_ok := true
var max_omni := MAX_OMNI   # SETTINGS hook: the spell light pool in use (Settings > Graphics)
var _t := 0.0


func _ready() -> void:
	var q := 2
	if Game.I and Game.I.main:
		var a = Game.I.main.get("args")
		if a is Dictionary:
			q = int(a.get("quality", "2"))
	_shadows_ok = q >= 2
	for i in MAX_OMNI:
		var l := OmniLight3D.new()
		l.omni_attenuation = 1.4
		_setup(l)
		_omni.append(l)
	for i in MAX_SPOT:
		var s := SpotLight3D.new()
		s.spot_attenuation = 1.2
		s.spot_angle_attenuation = 1.6
		_setup(s)
		_spot.append(s)


func _setup(l: Light3D) -> void:
	l.visible = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 45.0
	l.distance_fade_length = 20.0
	l.distance_fade_shadow = 30.0
	l.shadow_bias = 0.08
	l.light_specular = 0.6
	add_child(l)


## Ask for a light. follow: a node it stays on (or null: it stays at pos). style: the element (flicker).
## dur > 0: it fades out by itself after dur seconds. prio: extra weight (beams, big things).
## Returns the request; change its fields (pos, energy, color, range) or call release() on it.
func request(follow: Node3D, pos: Vector3, color: Color, energy: float, rng: float, style := "arcane", dur := 0.0,
		prio := 1.0, shadow := false, spot := false) -> Dictionary:
	var r := {follow = follow, pos = pos, color = color, energy = energy, range = rng, style = style, dur = dur,
		t = 0.0, prio = prio, shadow = shadow, spot = spot, dir = Vector3.FORWARD, angle = 25.0, alive = true,
		vis = 0.0, slot = -1, seed = randf() * 100.0, pulse = 0.0, flicker = -1.0, offset = Vector3.ZERO,
		cur = 0.0, score = 0.0, want = false}
	_reqs.append(r)
	return r


func release(r: Dictionary) -> void:
	if not r.is_empty():
		r.alive = false


func clear() -> void:
	for r in _reqs:
		r.alive = false
		r.vis = 0.0
	_reqs.clear()
	for l in _omni + _spot:
		l.visible = false


## Brightness multiplier over time for each element.
func _flicker(r: Dictionary) -> float:
	var t: float = _t + r.seed
	var f := 1.0
	match r.style:
		"fire", "chaos":
			f = 0.78 + 0.14 * sin(t * 13.0) * sin(t * 7.3) + 0.08 * sin(t * 31.0)
		"lightning":
			# strobes: mostly dim with short bright flashes
			var step := floori(t * 18.0)
			var h := fposmod(sin(float(step) * 12.9898) * 43758.5453, 1.0)
			f = 1.5 if h > 0.72 else 0.45
		"void", "shadow":
			f = 0.55 + 0.1 * sin(t * 2.2)
		"arcane":
			f = 0.88 + 0.12 * sin(t * 6.0)
		"blood":
			var b := fposmod(t * 1.2, 1.0)
			f = 0.75 + 0.35 * exp(-b * 9.0) + 0.2 * exp(-absf(b - 0.25) * 12.0)
		"wind", "water":
			f = 0.9 + 0.1 * sin(t * 3.0)
		_:
			f = 1.0
	if r.flicker >= 0.0:
		# light spells set their own flicker amount
		f = lerpf(1.0, f * (0.85 + 0.3 * sin(t * 17.0) * sin(t * 5.1)), r.flicker)
	if r.pulse > 0.0:
		f *= 1.0 + 0.4 * sin(t * TAU * r.pulse)
	return f


func _process(dt: float) -> void:
	_t += dt
	var cam := get_viewport().get_camera_3d()
	var cp := cam.global_position if cam else Vector3.ZERO
	# update, score
	for r in _reqs:
		if r.follow != null:
			if is_instance_valid(r.follow) and r.follow.is_inside_tree():
				r.pos = r.follow.global_position + r.offset
			else:
				r.follow = null
				r.alive = false
		r.t += dt
		if r.dur > 0.0 and r.t >= r.dur:
			r.alive = false
		var e: float = r.energy * (1.0 if r.dur <= 0.0 else clampf((r.dur - r.t) / maxf(0.2, r.dur * 0.6), 0.0, 1.0))
		r.cur = e
		r.score = (e * r.range * r.prio) / (1.0 + r.pos.distance_to(cp) / 15.0) if r.alive else -1.0
	var order := _reqs.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score > b.score)
	var want_omni := 0
	var want_spot := 0
	for r in order:
		var want := false
		if r.alive and r.cur > 0.01:
			if r.spot and want_spot < MAX_SPOT:
				want = true
				want_spot += 1
			elif not r.spot and want_omni < max_omni:
				want = true
				want_omni += 1
		r.want = want
		r.vis = move_toward(r.vis, 1.0 if want else 0.0, dt * (6.0 if want else 8.0))
	# give lights to the wanted, take them from the faded
	for r in order:
		if r.slot >= 0 and r.vis <= 0.0 and not r.want:
			var pool: Array[Light3D] = _spot if r.spot else _omni
			pool[r.slot].visible = false
			pool[r.slot].set_meta("busy", false)
			r.slot = -1
	for r in order:
		if r.slot < 0 and r.want:
			var pool2: Array[Light3D] = _spot if r.spot else _omni
			for i in pool2.size():
				if not pool2[i].get_meta("busy", false):
					pool2[i].set_meta("busy", true)
					r.slot = i
					break
	# shadows for the few most important lights that want them
	var shadows := 0
	for r in order:
		if r.slot < 0:
			continue
		var l: Light3D = (_spot if r.spot else _omni)[r.slot]
		var sh: bool = _shadows_ok and r.shadow and r.want and shadows < MAX_SHADOWS
		if sh:
			shadows += 1
		if l.shadow_enabled != sh:
			l.shadow_enabled = sh
		var col: Color = r.color
		if r.style == "void" or r.style == "shadow":
			col = col.lerp(Color(0.45, 0.2, 0.75), 0.4)
		l.light_color = col
		l.light_energy = r.cur * r.vis * _flicker(r)
		l.visible = l.light_energy > 0.005
		if r.spot:
			var s := l as SpotLight3D
			s.spot_range = r.range
			s.spot_angle = r.angle
			var d: Vector3 = r.dir
			var up := Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.FORWARD
			s.global_transform = Transform3D(Basis.looking_at(d, up), r.pos)
		else:
			(l as OmniLight3D).omni_range = r.range
			l.global_position = r.pos
	# forget finished requests
	var keep: Array = []
	for r in _reqs:
		if r.alive or r.slot >= 0:
			keep.append(r)
	_reqs = keep
