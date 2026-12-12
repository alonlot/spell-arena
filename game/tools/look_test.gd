extends SceneTree
## Visual test of the custom-look systems (VfxLayers, SpellShader, SpellShapes) with five hand-written
## spells. Each spell is staged on a plain field: cast at the left, the projectile in flight, the impact
## and its lingering zone at the right. Saves a wide shot and a close-up of the projectile per spell.
## Run (needs a GPU or Mesa lavapipe):
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 --fixed-fps 30 \
##       --script tools/look_test.gd -- --out /tmp/look [--only 2] [--stress]
## --stress: casts 20 spells at once and prints the particle budget and frame time instead.

const SPELLS := [
	{
		"name": "Magma Heart", "element": "fire", "colors": ["#ff4800", "#ffc23a"],
		"vfx": {"accent": "#1c0a04",
			"surface": {"color": "mix(c1, c2, fbm(p * 4.0 + vec3(0, t * 0.8, 0)))", "alpha": "max(cracks(p * 3.0 + vec3(0, t * 0.1, 0)), 0.6 * cracks(p * 7.0 + 3.0)) + 0.04 * fres", "glow": "1.2 + 3.0 * cracks(p * 3.0 + vec3(0, t * 0.1, 0)) * (0.6 + 0.4 * pulse(t, 1.5))"},
			"form": [{"prim": "sphere", "scale": 0.97, "material": "stone", "color": "#2a140a"}, {"prim": "sphere", "scale": 1.0, "material": "core"}],
			"layers": [
				{"phase": "cast", "kind": "ember", "motion": "implode", "count": 50, "life": 0.6, "radius": 1.0, "size": [0.08, 0.03], "colors": ["c2", "c1"], "glow": 3},
				{"phase": "flight", "kind": "flame", "motion": "trail", "rate": 60, "life": 0.45, "speed": 0.5, "radius": 0.2, "size": [0.7, 0.2], "colors": ["c2", "c1", "#401000"], "turbulence": 0.6, "glow": 2},
				{"phase": "flight", "kind": "ember", "motion": "trail", "rate": 40, "life": 1.0, "speed": 1.5, "spread": 1, "gravity": 6, "size": [0.06, 0.02], "colors": ["#fff0a0", "c1"], "glow": 4},
				{"phase": "flight", "kind": "smoke", "motion": "trail", "rate": 16, "life": 1.6, "speed": 0.4, "size": [0.4, 1.4], "colors": ["#2a2018", "#504540"], "blend": "alpha", "alpha": 0.55, "gravity": -1.2},
				{"phase": "impact", "kind": "spark", "motion": "burst", "count": 90, "life": 0.8, "speed": 13, "spread": 1, "gravity": 12, "drag": 1.2, "size": [0.12, 0.03], "colors": ["#fff4c0", "c1"], "glow": 4, "light": {"energy": 5, "range": 10}},
				{"phase": "impact", "kind": "flame", "motion": "burst", "count": 40, "life": 0.7, "speed": 5, "spread": 1, "drag": 3, "size": [1.2, 0.3], "colors": ["c2", "c1", "#300800"], "glow": 2},
				{"phase": "impact", "kind": "smoke", "motion": "rise", "count": 26, "life": 2.5, "speed": 1.5, "radius": 1.5, "size": [1.0, 2.6], "colors": ["#3a2a20", "#5a5048"], "blend": "alpha", "alpha": 0.6, "turbulence": 0.6},
				{"phase": "linger", "kind": "ember", "motion": "rise", "rate": 40, "life": 1.6, "speed": 1.2, "radius": 2.6, "spread": 1, "size": [0.07, 0.02], "colors": ["#fff0a0", "c1"], "glow": 4, "fade": "flicker"},
			],
		},
	},
	{
		"name": "Starwell of the Void", "element": "void", "colors": ["#6a2aff", "#ff4ad8"],
		"vfx": {"accent": "#a0e8ff",
			"surface": {"color": "mix(c1, c2, r) * pow(stripes(a / (2.0 * pi) * 2.0 + r * 2.2 - t * 0.35, 1.0), 3.0) * (1.0 - r) + c3 * exp(-r * 7.0) * 3.0 + c3 * step(0.93, noise(p * 30.0)) * 2.0", "glow": "1.6"},
			"form": [{"prim": "sphere", "scale": 1.0, "material": "glass", "color": "#140428"}, {"prim": "sphere", "scale": 0.92, "material": "core"},
				{"prim": "ring", "scale": 1.45, "rot": [70, 0, 20], "material": "metal", "color": "#b8a0ff", "spin": [0, 0, 0.6]},
				{"prim": "ring", "scale": 1.7, "rot": [-60, 30, 0], "material": "core", "color": "c2", "spin": [0, 0, -0.4]}],
			"layers": [
				{"phase": "cast", "kind": "star", "motion": "implode", "count": 30, "life": 0.7, "radius": 1.6, "size": [0.25, 0.05], "colors": ["c3", "c2"], "glow": 3},
				{"phase": "flight", "kind": "mote", "motion": "orbit", "rate": 50, "life": 1.2, "speed": 3, "radius": 1.2, "spread": 0.8, "size": [0.12, 0.04], "colors": ["c3", "c2", "c1"], "glow": 3, "fade": "pulse"},
				{"phase": "flight", "kind": "mist", "motion": "trail", "rate": 24, "life": 1.2, "speed": 0.3, "radius": 0.4, "size": [0.8, 1.6], "colors": ["#1a0830", "#0a0418"], "blend": "alpha", "alpha": 0.7},
				{"phase": "impact", "kind": "star", "motion": "implode", "count": 60, "life": 0.6, "radius": 3.5, "size": [0.3, 0.08], "colors": ["c3", "c2"], "glow": 4},
				{"phase": "impact", "kind": "ring", "motion": "burst", "count": 6, "life": 0.9, "speed": 0.5, "spread": 0.2, "size": [0.5, 6.0], "colors": ["c2", "c1"], "glow": 2.5, "fade": "late", "light": {"energy": 4, "range": 9}},
				{"phase": "linger", "kind": "mote", "motion": "vortex", "rate": 90, "life": 1.6, "speed": 2.0, "radius": 2.8, "size": [0.1, 0.03], "colors": ["c3", "c2", "c1"], "glow": 3},
				{"phase": "linger", "kind": "mist", "motion": "swirl", "rate": 14, "life": 2.0, "speed": 2, "radius": 2.2, "size": [1.5, 2.5], "colors": ["#1a0830"], "blend": "alpha", "alpha": 0.5},
			],
		},
	},
	{
		"name": "Gale of a Thousand Feathers", "element": "wind", "colors": ["#e8f6ff", "#8fd0ff"],
		"vfx": {"accent": "#ffffff",
			"surface": {"color": "mix(c2, c1, fbm(vec3(swirl(uv - 0.5, 7.0) * 5.0, t * 0.5)))", "alpha": "0.35 * smoothstep(0.35, 0.75, fbm(vec3(swirl(uv - 0.5, 7.0) * 4.0, t)))", "glow": "1.2"},
			"form": [{"prim": "wing", "scale": 0.9, "material": "solid", "color": "#e8eef6"}, {"prim": "sphere", "scale": 0.35, "material": "core", "color": "c2"},
				{"prim": "tail", "scale": [0.6, 0.6, 0.7], "pos": [0, 0, 0.3], "material": "solid", "color": "#dce8f4"}],
			"layers": [
				{"phase": "cast", "kind": "feather", "motion": "swirl", "count": 24, "life": 0.9, "speed": 4, "radius": 0.9, "size": [0.3, 0.2], "colors": ["#ffffff", "c2"]},
				{"phase": "flight", "kind": "feather", "motion": "swirl", "rate": 30, "life": 1.3, "speed": 5, "radius": 1.3, "size": [0.32, 0.22], "colors": ["#ffffff", "#c8e0f0"], "fade": "late"},
				{"phase": "flight", "kind": "arc", "motion": "trail", "rate": 20, "life": 0.25, "speed": 1, "radius": 0.5, "size": [0.5, 0.3], "colors": ["c2", "c1"], "glow": 2, "fade": "flicker"},
				{"phase": "flight", "kind": "mist", "motion": "trail", "rate": 20, "life": 0.8, "speed": 0.5, "size": [0.5, 1.4], "colors": ["#ffffff"], "blend": "alpha", "alpha": 0.25},
				{"phase": "impact", "kind": "feather", "motion": "burst", "count": 60, "life": 2.2, "speed": 9, "spread": 1, "drag": 2.5, "gravity": 1.5, "turbulence": 1.2, "size": [0.35, 0.3], "colors": ["#ffffff", "#d0e4f4"]},
				{"phase": "impact", "kind": "dust", "motion": "wave", "count": 50, "life": 0.9, "speed": 9, "drag": 2, "radius": 0.5, "size": [0.6, 1.5], "colors": ["#e0d8c8"], "blend": "alpha", "alpha": 0.6},
				{"phase": "linger", "kind": "feather", "motion": "vortex", "rate": 50, "life": 2.0, "speed": 1.6, "radius": 2.4, "size": [0.3, 0.2], "colors": ["#ffffff", "c2"], "fade": "in_out"},
				{"phase": "linger", "kind": "mist", "motion": "vortex", "rate": 20, "life": 1.6, "speed": 1.5, "radius": 2.0, "size": [1.0, 1.8], "colors": ["#ffffff"], "blend": "alpha", "alpha": 0.3},
			],
		},
	},
	{
		"name": "River of Runes", "element": "holy", "colors": ["#ffc040", "#fff2c0"],
		"zone_vfx": {"surface": {"color": "c1 * (smoothstep(0.04, 0.0, abs(r - 0.92)) + smoothstep(0.03, 0.0, abs(r - 0.75)) + step(0.8, stripes(polar(rot(uv - 0.5, t * 0.4)).y, 16.0)) * step(0.76, r) * step(r, 0.91)) + c2 * 0.5 * exp(-r * 5.0)", "glow": "2.0"}},
		"vfx": {"accent": "#ff7a20",
			"surface": {"color": "mix(c1, c2, pow(fres, 0.5)) * (0.55 + 0.45 * stripes(uv.y * 6.0 - t * 2.5, 1.0)) + c3 * 0.6 * pow(ridged(p * 3.0 - vec3(t * 3.0, 0, 0)), 4.0)", "alpha": "0.4 + 0.6 * fres", "glow": "1.8"},
			"form": [{"prim": "rune", "scale": 0.9, "material": "core", "color": "c1", "spin": [0, 0, 0.5]}, {"prim": "sphere", "scale": 0.4, "material": "core", "color": "c2"},
				{"prim": "ring", "scale": 1.15, "material": "metal", "color": "#e0b040", "spin": [0, 0, -0.8]}],
			"layers": [
				{"phase": "cast", "kind": "rune", "motion": "orbit", "rate": 24, "life": 0.8, "speed": 2, "radius": 0.8, "spread": 0, "size": [0.35, 0.25], "colors": ["c2", "c1"], "glow": 3, "duration": 1.0},
				{"phase": "flight", "kind": "rune", "motion": "trail", "rate": 40, "life": 0.9, "speed": 0.6, "radius": 0.5, "spread": 0.3, "size": [0.4, 0.2], "colors": ["c2", "c1", "c3"], "glow": 3, "fade": "in_out"},
				{"phase": "flight", "kind": "mote", "motion": "spiral", "rate": 90, "life": 0.7, "speed": 4, "radius": 0.6, "size": [0.1, 0.03], "colors": ["#ffffff", "c1"], "glow": 4},
				{"phase": "impact", "kind": "ring", "motion": "burst", "count": 3, "life": 0.8, "speed": 0.1, "spread": 0, "size": [0.6, 5.0], "colors": ["c2", "c3"], "glow": 3, "light": {"energy": 4, "range": 8}},
				{"phase": "impact", "kind": "rune", "motion": "fountain", "count": 30, "life": 1.3, "speed": 7, "spread": 0.6, "gravity": 5, "size": [0.45, 0.2], "colors": ["c2", "c1"], "glow": 3},
				{"phase": "linger", "kind": "rune", "motion": "orbit", "rate": 16, "life": 2.0, "speed": 1.2, "radius": 2.6, "spread": 0, "size": [0.5, 0.4], "colors": ["c1", "c3"], "glow": 2.5, "fade": "in_out"},
				{"phase": "linger", "kind": "mote", "motion": "rise", "rate": 50, "life": 1.5, "speed": 1.5, "radius": 2.6, "size": [0.08, 0.02], "colors": ["c2", "c1"], "glow": 3},
			],
		},
	},
	{
		"name": "Crowned Wraith", "element": "shadow", "colors": ["#30ff8a", "#d0ffe4"],
		"vfx": {"accent": "#043018",
			"surface": {"color": "mix(c1, c2, fbm(p * 3.0 - vec3(0, t * 2.0, 0)))", "alpha": "0.45 * fres * smoothstep(0.35, 0.75, fbm(p * 4.0 - vec3(0, t * 3.0, 0)))", "glow": "2.0 + pulse(t, 4.0)"},
			"form": [{"prim": "skull", "scale": 0.8, "material": "solid", "color": "#a89c86"}, {"prim": "crown", "pos": [0, 0.62, 0.05], "scale": 0.62, "material": "metal", "color": "#d8a828", "spin": 0.25},
				{"prim": "sphere", "scale": 1.25, "material": "core"}],
			"layers": [
				{"phase": "cast", "kind": "flame", "motion": "rise", "count": 30, "life": 0.7, "speed": 2, "radius": 0.5, "size": [0.6, 0.1], "colors": ["c1", "c3"], "glow": 2},
				{"phase": "flight", "kind": "flame", "motion": "rise", "rate": 70, "life": 0.5, "speed": 2.2, "radius": 0.45, "size": [0.45, 0.1], "colors": ["c1", "c3"], "glow": 2.0, "turbulence": 0.5},
				{"phase": "flight", "kind": "mist", "motion": "trail", "rate": 26, "life": 1.0, "speed": 0.4, "radius": 0.3, "size": [0.7, 1.5], "colors": ["#0a3018", "#020a06"], "blend": "alpha", "alpha": 0.6},
				{"phase": "flight", "kind": "spark", "motion": "trail", "rate": 30, "life": 0.6, "speed": 2, "spread": 1, "gravity": -2, "size": [0.06, 0.02], "colors": ["c2", "c1"], "glow": 4},
				{"phase": "impact", "kind": "flame", "motion": "fountain", "count": 60, "life": 1.0, "speed": 7, "spread": 0.5, "gravity": 4, "size": [0.9, 0.2], "colors": ["c1", "c3"], "glow": 2.0, "light": {"energy": 5, "range": 10}},
				{"phase": "impact", "kind": "ash", "motion": "burst", "count": 50, "life": 2.0, "speed": 6, "spread": 1, "drag": 1.5, "gravity": 2, "turbulence": 1, "size": [0.12, 0.08], "colors": ["#202020", "#404040"], "blend": "alpha"},
				{"phase": "linger", "kind": "flame", "motion": "rise", "rate": 70, "life": 0.9, "speed": 2.5, "radius": 2.5, "size": [0.8, 0.15], "colors": ["c1", "c3"], "glow": 1.8},
				{"phase": "linger", "kind": "mist", "motion": "swirl", "rate": 12, "life": 2.5, "speed": 1, "radius": 2.5, "size": [1.6, 2.6], "colors": ["#0a2a14"], "blend": "alpha", "alpha": 0.5},
			],
		},
	},
]

var out_dir := "/tmp/look"
var only := -1
var stress := false
var cam: Camera3D
var stage: Node3D
var frame := 0
var idx := 0
var proj: Node3D
var proj_set: Node3D
var times: Array = []


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		match a[i]:
			"--out": out_dir = a[i + 1]
			"--only": only = int(a[i + 1])
			"--stress": stress = true
	DirAccess.make_dir_recursive_absolute(out_dir)
	var world := Node3D.new()
	world.name = "LookTest"
	root.add_child(world)
	current_scene = world
	_build_env(world)
	cam = Camera3D.new()
	cam.fov = 60.0
	world.add_child(cam)
	cam.current = true
	stage = Node3D.new()
	world.add_child(stage)
	VfxLayers.parent_node = world
	idx = maxi(only, 0)
	if stress:
		await process_frame
		_stress_start()
	else:
		_stage(idx)
	process_frame.connect(_tick)


func _build_env(world: Node3D) -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.12, 0.16, 0.3)
	sm.sky_horizon_color = Color(0.45, 0.4, 0.45)
	sm.ground_horizon_color = Color(0.3, 0.27, 0.28)
	sm.ground_bottom_color = Color(0.08, 0.07, 0.07)
	sm.sun_angle_max = 20.0
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -40, 0)
	sun.light_energy = 0.7
	sun.light_color = Color(1.0, 0.85, 0.7)
	sun.shadow_enabled = true
	world.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.22, 0.2, 0.18)
	gm.roughness = 0.95
	gm.albedo_texture = Vfx.noise()
	gm.uv1_scale = Vector3(12, 12, 12)
	ground.material_override = gm
	world.add_child(ground)
	for i in 6:
		var rock := MeshInstance3D.new()
		var bm := SphereMesh.new()
		bm.radius = 0.6 + (i % 3) * 0.3
		bm.height = bm.radius * 1.4
		rock.mesh = bm
		rock.material_override = gm
		rock.position = Vector3(-9 + i * 3.7, 0.1, -5.5 - (i % 2) * 2.0)
		world.add_child(rock)


func _clear() -> void:
	VfxLayers.clear_all()
	for c in stage.get_children():
		c.queue_free()
	proj = null


## Builds the projectile body of a spell: form + surface, scaled by size.
func _body(spell: Dictionary, size: float) -> Node3D:
	var pal := SpellLook.palette(spell)
	var sd := SpellLook.seed_of(spell)
	var x := SpellLook.ext(spell)
	var mat := SpellShader.material_for(x.get("surface", {}), pal, "sphere", sd)
	var body := SpellShapes.build(x.get("form", []), pal, mat, sd)
	var n := Node3D.new()
	if body:
		n.add_child(body)
		body.scale = Vector3.ONE * size
	return n


func _stage(i: int) -> void:
	_clear()
	frame = 0
	var spell: Dictionary = SPELLS[i]
	print("LOOK: staging ", spell.name)
	SpellLook.warm(spell)
	cam.look_at_from_position(Vector3(0.5, 2.6, 10.5), Vector3(0.5, 1.3, 0), Vector3.UP)


func _step_spell() -> void:
	var spell: Dictionary = SPELLS[idx]
	var pal := SpellLook.palette(spell)
	var sd := SpellLook.seed_of(spell)
	var x := SpellLook.ext(spell)
	var layers: Array = x.get("layers", [])
	var size := 0.55
	if spell.name == "River of Runes":
		if frame == 1:
			# a beam from the caster to the target
			var beam := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.35
			cm.bottom_radius = 0.35
			cm.height = 1.0
			cm.radial_segments = 24
			cm.rings = 1
			cm.cap_top = false
			cm.cap_bottom = false
			beam.mesh = cm
			var bm := SpellShader.material_for(x.surface, pal, "beam", sd, true)
			bm.set_shader_parameter("uv_scale", Vector2(1, 10))
			beam.material_override = bm
			beam.position = Vector3(0, 1.4, 0)
			beam.rotation_degrees = Vector3(0, 0, 90)
			beam.scale = Vector3(1, 10, 1)
			stage.add_child(beam)
			var hs := _body(spell, 0.55)
			stage.add_child(hs)
			hs.position = Vector3(-5, 1.4, 0)
			hs.rotation_degrees = Vector3(0, -90, 0)
			var s := VfxLayers.attach("flight", layers, Vector3(-5, 1.4, 0), pal, sd, {dir = Vector3.RIGHT, line = 10.0})
			VfxLayers.set_line(s, Vector3(-5, 1.4, 0), Vector3(5, 1.4, 0))
			VfxLayers.attach("cast", layers, Vector3(-5.6, 1.4, 0), pal, sd, {dir = Vector3.RIGHT})
		if frame == 14:
			VfxLayers.attach("impact", layers, Vector3(5, 0.05, 0), pal, sd, {dir = Vector3.UP})
			_zone(spell, Vector3(5, 0.03, 0))
		return
	if frame == 1:
		proj = _body(spell, size)
		stage.add_child(proj)
		proj.position = Vector3(-6.0, 1.5, 0)
		proj.look_at_from_position(proj.position, proj.position + Vector3.RIGHT, Vector3.UP)
		VfxLayers.attach("flight", layers, proj, pal, sd)
	if proj and is_instance_valid(proj):
		proj.position.x += 7.0 / 30.0
	if frame == 12:
		VfxLayers.attach("impact", layers, Vector3(5, 0.4, 0), pal, sd, {dir = Vector3.UP})
		_zone(spell, Vector3(5, 0.03, 0))
	if frame == 16:
		VfxLayers.attach("cast", layers, Vector3(-6.5, 1.5, 0), pal, sd, {dir = Vector3.RIGHT})


## The lingering zone: a ground disc with the surface formula and the linger layers.
func _zone(spell: Dictionary, at: Vector3) -> void:
	var pal := SpellLook.palette(spell)
	var sd := SpellLook.seed_of(spell)
	var x := SpellLook.ext(spell, {"vfx": spell.get("zone_vfx", {})})     # an effect's own vfx wins
	var m := SpellShader.material_for(x.get("surface", {}), pal, "disc", sd)
	if m:
		var disc := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(6, 6)
		disc.mesh = pm
		disc.material_override = m
		disc.position = at
		stage.add_child(disc)
	VfxLayers.attach("linger", x.get("layers", []), at, pal, sd, {duration = 8.0})


func _tick() -> void:
	frame += 1
	if stress:
		_stress_tick()
		return
	_step_spell()
	var name := str(SPELLS[idx].name).to_lower().replace(" ", "_")
	if frame == 24:
		_save(out_dir.path_join("%d_%s_wide.png" % [idx, name]))
		var target: Vector3 = proj.global_position if proj and is_instance_valid(proj) else Vector3(-5, 1.4, 0)
		cam.look_at_from_position(target + Vector3(2.0, 0.45, 1.7), target, Vector3.UP)
	if frame == 26:
		_save(out_dir.path_join("%d_%s_close.png" % [idx, name]))
		if only >= 0 or idx >= SPELLS.size() - 1:
			print("LOOK TEST DONE live=%d" % VfxLayers.live_particles())
			quit()
		else:
			idx += 1
			_stage(idx)


func _save(path: String) -> void:
	var img := root.get_texture().get_image()
	img.save_png(path)
	print("saved ", path, " live particles ", VfxLayers.live_particles())


# ---------------------------------------------------------------- stress
func _stress_start() -> void:
	cam.look_at_from_position(Vector3(0, 8, 22), Vector3(0, 1, 0), Vector3.UP)
	for k in 20:
		var spell: Dictionary = SPELLS[k % SPELLS.size()]
		var pal := SpellLook.palette(spell)
		var sd := SpellLook.seed_of(spell)
		var x := SpellLook.ext(spell)
		var p := _body(spell, 0.5)
		stage.add_child(p)
		p.position = Vector3(-12 + (k % 10) * 2.6, 1.5 + (k / 10) * 2.0, -2.0 + (k % 3))
		VfxLayers.attach("flight", x.layers, p, pal, sd)
		VfxLayers.attach("linger", x.layers, Vector3(-12 + (k % 10) * 2.6, 0, 4 + (k / 10) * 4.0), pal, sd, {duration = 30.0})


func _stress_tick() -> void:
	for p in stage.get_children():
		p.position.x += 0.05 * sin(frame * 0.05)
	times.append(Time.get_ticks_usec())
	if frame == 10:
		VfxLayers.attach("impact", SPELLS[0].vfx.layers, Vector3(0, 0.5, 0), SpellLook.palette(SPELLS[0]), 1)
	if frame == 40:
		var dt := float(times[-1] - times[10]) / 29.0 / 1000.0
		print("STRESS: 20 spells, live particle budget %d, %d layer sets, %.1f ms per frame on this renderer" % [
			VfxLayers.live_particles(), VfxLayers._inst._sets.size(), dt])
		_save(out_dir.path_join("stress.png"))
		quit()
