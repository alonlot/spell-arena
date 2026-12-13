extends SceneTree
## Frame time and the cost of the castles (before/after numbers for the second castle).
## Counts the drawn pieces under Structures (mesh instances, their surfaces = draw calls, multimesh
## instances, lights, colliders), then plays N frames in practice mode and prints the mean and the
## 95th percentile of the frame time (headless: CPU only, no GPU work).
## Run: godot --headless --path . --fixed-fps 60 -s res://tools/ctf_perf.gd -- --start practice --quality 1 [--frames 600]
## Prints "CTFPERF ..." lines.

var main: Node
var frames := 600


func _initialize() -> void:
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var a := OS.get_cmdline_user_args()
	if a.has("--frames"):
		frames = int(a[a.find("--frames") + 1])
	_run.call_deferred()


func _count(n: Node, out: Dictionary) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		out.meshes += 1
		out.surfaces += (n as MeshInstance3D).mesh.get_surface_count()
	elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
		out.multimeshes += 1
		var mm := (n as MultiMeshInstance3D).multimesh
		if mm.mesh:
			out.surfaces += mm.mesh.get_surface_count()
		out.instances += mm.instance_count
	elif n is Light3D:
		out.lights += 1
	elif n is CollisionShape3D:
		out.colliders += 1
	for c in n.get_children():
		_count(c, out)


func _stats(label: String, v: Array) -> void:
	v.sort()
	var sum := 0.0
	for x in v:
		sum += x
	print("CTFPERF %s mean=%.2f p50=%.2f p95=%.2f max=%.1f (frames=%d)" % [label, sum / v.size(), v[v.size() / 2], v[int(v.size() * 0.95)], v[-1], v.size()])


func _run() -> void:
	for i in 30:
		await process_frame
	var st: Node = main.get_node("Structures")
	var all := {meshes = 0, surfaces = 0, multimeshes = 0, instances = 0, lights = 0, colliders = 0}
	_count(st, all)
	print("CTFPERF structures meshes=%d surfaces(draw calls)=%d multimeshes=%d instances=%d lights=%d colliders=%d" % [
		all.meshes, all.surfaces, all.multimeshes, all.instances, all.lights, all.colliders])
	for site in st.get_children():
		if site.name.begins_with("Castle"):
			var c := {meshes = 0, surfaces = 0, multimeshes = 0, instances = 0, lights = 0, colliders = 0}
			_count(site, c)
			print("CTFPERF site %s meshes=%d surfaces=%d multimeshes=%d colliders=%d" % [site.name, c.meshes, c.surfaces, c.multimeshes, c.colliders])
	# headless sleeps 6.9 ms between frames (low processor mode): off, so the wall time between frames is
	# the frame's work (scripts, physics, the scene). Run with --fixed-fps 60: one physics step per frame.
	OS.low_processor_usage_mode = false
	OS.low_processor_usage_mode_sleep_usec = 0
	Engine.max_fps = 0
	for i in 10:
		await process_frame
	var wall: Array = []
	var last := Time.get_ticks_usec()
	for i in frames:
		await process_frame
		var t := Time.get_ticks_usec()
		wall.append((t - last) / 1000.0)
		last = t
	_stats("frame_ms", wall)
	print("CTFPERF DONE")
	quit()
