class_name SpellLook
extends RefCounted
## Small facade over the custom-look systems (VfxLayers, SpellShader, SpellShapes, SpellSounds):
## palette and seed of a spell, the merged look of one effect, and warm-up when a spell arrives.

const SURFACE_VARIANTS := {
	"projectile": ["sphere"], "rain": ["sphere"], "summon": ["sphere"], "shield": ["sphere"], "explosion": ["sphere"],
	"beam": ["beam"], "zone": ["disc", "sphere"], "wall": ["wall"], "chain": ["beam"],
}


## [c1, c2, c3] as Colors: colors[0], colors[1], then vfx.accent (or colors[2]) or a light c1.
static func palette(spell) -> Array:
	var cols = spell.get("colors", []) if spell is Dictionary else []
	if not (cols is Array):
		cols = []
	var v = spell.get("vfx", {}) if spell is Dictionary else {}
	var acc = v.get("accent", null) if v is Dictionary else null
	var c1 := _c(cols[0] if cols.size() > 0 else null, Color(1, 0.55, 0.25))
	var c2 := _c(cols[1] if cols.size() > 1 else null, c1.lightened(0.4))
	var c3 := _c(acc if acc != null else (cols[2] if cols.size() > 2 else null), c1.lerp(Color.WHITE, 0.6))
	return [c1, c2, c3]


static func _c(v, def: Color) -> Color:
	if v is Color:
		return v
	if v is String and v.begins_with("#") and v.length() == 7 and v.substr(1).is_valid_hex_number():
		return Color.html(v)
	return def


static func seed_of(spell) -> int:
	return VfxLayers.seed_of(str(spell.get("name", "")) if spell is Dictionary else "")


## The custom look for one effect: its own "vfx" keys win over the spell's. {layers, surface, form}
static func ext(spell, effect = null) -> Dictionary:
	var out := {}
	for src in [spell.get("vfx", null) if spell is Dictionary else null, effect.get("vfx", null) if effect is Dictionary else null]:
		if src is Dictionary:
			for k in ["layers", "surface", "form"]:
				if src.has(k):
					out[k] = src[k]
	return out


## Compiles shaders and builds materials of a spell before its first cast (no stutter), and starts
## fetching its generated sounds. With a parent in the scene, the new pipelines are also drawn once,
## tiny and in front of the camera, for a few frames.
static func warm(spell, parent: Node3D = null) -> void:
	if not (spell is Dictionary):
		return
	var pal := palette(spell)
	var sd := seed_of(spell)
	var mats: Array = []
	var layer_lists: Array = []
	var stack: Array = [[null, spell.get("effects", [])]]
	var guard := 0
	_collect(spell, null, pal, sd, mats, layer_lists)
	while not stack.is_empty() and guard < 64:
		guard += 1
		var item: Array = stack.pop_back()
		if not (item[1] is Array):
			continue
		for e in item[1]:
			if not (e is Dictionary):
				continue
			_collect(spell, e, pal, sd, mats, layer_lists)
			for k in ["onHit", "onExpire", "fire"]:
				if e.get(k, null) is Array:
					stack.append([e, e[k]])
	var x := ext(spell)
	if x.get("form", null) is Array:
		var body := SpellShapes.build(x.form, pal, mats[0] if not mats.is_empty() else null, sd)
		if body:
			if parent:
				mats.append(body)
			else:
				body.free()
	SpellSounds.prefetch(spell)
	if parent == null or not parent.is_inside_tree():
		return
	var cam := parent.get_viewport().get_camera_3d()
	if cam == null:
		return
	var holder := Node3D.new()
	holder.name = "LookWarmup"
	parent.add_child(holder)
	holder.global_transform = cam.global_transform.translated_local(Vector3(0, 0, -1.5))
	holder.scale = Vector3.ONE * 0.002
	var q := SphereMesh.new()
	q.radius = 0.5
	q.height = 1.0
	q.radial_segments = 8
	q.rings = 4
	for m in mats:
		if m is Node3D:
			holder.add_child(m)
		elif m is Material:
			var mi := MeshInstance3D.new()
			mi.mesh = q
			mi.material_override = m
			holder.add_child(mi)
	for l in layer_lists:
		VfxLayers.attach(l[0], l[1], holder.global_position, pal, sd, {duration = 0.1, scale = 0.2})
	parent.get_tree().create_timer(0.25).timeout.connect(holder.queue_free)


static func _collect(spell: Dictionary, e, pal: Array, sd: int, mats: Array, layer_lists: Array) -> void:
	var x := ext(spell, e)
	var t := str(e.get("type", "projectile")) if e is Dictionary else "projectile"
	if x.get("surface", null) is Dictionary:
		for v in SURFACE_VARIANTS.get(t, ["sphere"]):
			var m := SpellShader.material_for(x.surface, pal, v, sd)
			if m and not m in mats:
				mats.append(m)
	if e == null and x.get("layers", null) is Array:
		for ph in VfxLayers.PHASES:
			layer_lists.append([ph, x.layers])
	elif e is Dictionary and e.get("vfx", null) is Dictionary and e.vfx.get("layers", null) is Array:
		for ph in VfxLayers.PHASES:
			layer_lists.append([ph, e.vfx.layers])
