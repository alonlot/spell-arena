extends Node3D
## Glass-like pieces of a broken illusion (IllusionLook.shatter): thin shards in the copy's own colors
## that burst out, tumble, glint, bounce once on the ground and fade. Frees itself when done.

const LIFE := 1.6

static var _mesh: ArrayMesh
static var _mats := {}

var parts: Array = []      # {mi, vel, axis, spin, life, max, floor}
var t := 0.0


static func spawn(parent: Node, at: Vector3, height: float, colors: Array, glow: Color, count: int, hit_dir: Vector3, power: float) -> Node3D:
	var n: Node3D = (load("res://scripts/illusion_shards.gd") as GDScript).new()
	parent.add_child(n)
	n.global_position = at
	n.call("_fill", height, colors, glow, mini(count, 70), hit_dir, power)
	return n


static func _shard_mesh() -> ArrayMesh:
	if _mesh:
		return _mesh
	# a thin bevelled sliver of glass: two triangles back to back with a little thickness
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(0, 0.5, 0)
	var b := Vector3(-0.28, -0.35, 0)
	var c := Vector3(0.34, -0.2, 0)
	var th := Vector3(0, 0, 0.035)
	for tri in [[a + th, b + th, c + th], [a - th, c - th, b - th], [a + th, a - th, b - th], [a + th, b - th, b + th],
			[b + th, b - th, c - th], [b + th, c - th, c + th], [c + th, c - th, a - th], [c + th, a - th, a + th]]:
		var nrm: Vector3 = ((tri[1] - tri[0]) as Vector3).cross(tri[2] - tri[0]).normalized()
		for v in tri:
			st.set_normal(nrm)
			st.add_vertex(v)
	_mesh = st.commit()
	return _mesh


static func _mat(c: Color, glow: Color) -> StandardMaterial3D:
	var key := c.to_html() + glow.to_html()
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, 0.82)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.metallic = 0.35
	m.roughness = 0.06
	m.metallic_specular = 0.9
	m.rim_enabled = true
	m.rim = 0.9
	m.rim_tint = 0.2
	m.emission_enabled = true
	m.emission = c.lerp(glow, 0.55)
	m.emission_energy_multiplier = 0.7
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if _mats.size() > 64:
		_mats.clear()
	_mats[key] = m
	return m


func _fill(height: float, colors: Array, glow: Color, count: int, hit_dir: Vector3, power: float) -> void:
	var mesh := _shard_mesh()
	var push := Vector3(hit_dir.x, 0, hit_dir.z)
	push = push.normalized() if push.length_squared() > 0.01 else Vector3.ZERO
	var base_y := global_position.y
	for i in count:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _mat(colors[i % colors.size()], glow)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		# spread over the body: wider at the robe's hem, narrow at the head
		var y := randf() * height
		var w := lerpf(0.36, 0.16, y / maxf(height, 0.1))
		var a := randf() * TAU
		var off := Vector3(cos(a) * w * sqrt(randf()), y, sin(a) * w * sqrt(randf()))
		mi.position = off
		var s := randf_range(0.05, 0.13) * (1.0 if randf() < 0.85 else 1.6)
		mi.scale = Vector3(s, s * randf_range(0.8, 1.6), s)
		mi.basis = Basis(Vfx.rand_dir(), randf() * TAU).scaled(mi.scale)
		var out := Vector3(off.x, 0, off.z).normalized() if Vector2(off.x, off.z).length() > 0.01 else Vfx.rand_dir()
		var vel := out * randf_range(1.0, 3.2) * (0.5 + 0.5 * power) + Vector3(0, randf_range(0.6, 2.6) * power + 0.3, 0)
		vel += push * randf_range(1.5, 4.0) * power
		parts.append({mi = mi, vel = vel, axis = Vfx.rand_dir(), spin = randf_range(5.0, 16.0), life = LIFE * randf_range(0.6, 1.0),
			max = LIFE, floor = base_y + 0.03, s = mi.scale, bounced = false})


func _process(dt: float) -> void:
	if Game.I == null:
		queue_free()
		return
	if Game.I.paused:
		return
	t += dt
	var alive := 0
	for p in parts:
		var mi: MeshInstance3D = p.mi
		if p.life <= 0.0:
			continue
		p.life -= dt
		if p.life <= 0.0:
			mi.visible = false
			continue
		alive += 1
		p.vel.y -= 9.0 * dt
		p.vel *= 1.0 - minf(1.0, dt * 0.6)
		var gp: Vector3 = mi.global_position + p.vel * dt
		if gp.y < p.floor:
			gp.y = p.floor
			if not p.bounced:
				p.bounced = true
				p.vel = Vector3(p.vel.x * 0.4, absf(p.vel.y) * 0.3, p.vel.z * 0.4)
				p.spin *= 0.4
				if randf() < 0.15:
					Game.I.vfx.glow(gp + Vector3(0, 0.05, 0), Vector3(0, 0.4, 0), Color(1, 1, 1), 0.04, 0.25, 2.0)
			else:
				p.vel = Vector3(p.vel.x * 0.8, 0, p.vel.z * 0.8)
				p.spin *= 0.9
		mi.global_position = gp
		mi.basis = Basis(p.axis, p.spin * t).scaled(p.s)
		var k: float = p.life / p.max
		mi.transparency = clampf(1.0 - k * 1.6, 0.0, 1.0)
		if randf() < 0.012:
			Game.I.vfx.glow(gp, Vector3.ZERO, Color(1, 1, 1), 0.06, 0.12, 4.0)
	if alive == 0 or t > LIFE + 0.5:
		queue_free()
