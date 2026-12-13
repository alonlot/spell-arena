extends SceneTree
## A screenshot of voice chat's look (no network): two wizards stand in front of the player in
## practice, one speaks (the speaker sign over its name), and the HUD shows the microphone line.
##   flock /tmp/render.lock xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --resolution 960x540 \
##       --fixed-fps 30 -s tools/voice_shot.gd -- --out /tmp/voice.png --start practice --quality 1 [--pause 1]
## --pause 1 shows the pause menu with the voice chat panel instead.

var main: Node
var f := 0
var out := "/tmp/voice.png"
var pause := false
var speaker: VoiceChat.Speaker
var t0 := -1


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i] == "--out":
			out = a[i + 1]
		if a[i] == "--pause":
			pause = true
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)


func _wizard(g: Game, id: int, nm: String, side: float, dist: float) -> RemotePlayer:
	var p := g.player
	var fwd := Vector3(-sin(p.yaw), 0, -cos(p.yaw))
	var right := Vector3(cos(p.yaw), 0, -sin(p.yaw))
	var pos := p.global_position + fwd * dist + right * side
	pos.y = TD.height_at(pos.x, pos.z)
	var rp := RemotePlayer.new()
	g.main.add_child(rp)
	rp.setup(id, nm, 0)
	rp.global_position = pos
	rp.rotation.y = p.yaw + PI - side * 0.12
	return rp


func _process(_dt: float) -> bool:
	var g: Game = Game.I
	if g == null or (t0 < 0 and g.state != "playing"):
		return false
	f += 1
	var vc: VoiceChat = g.mp.voice_chat
	if t0 < 0:
		t0 = f
		g.player.pitch = -0.02
		var a := _wizard(g, 2, "Morgana", -0.9, 4.2)
		_wizard(g, 3, "Aldric", 2.2, 7.0)
		speaker = VoiceChat.Speaker.new()
		speaker.id = 2
		speaker.attach(a, false)
		speaker.gain = 0.8
		# the HUD's microphone line as it reads in a network game while you and Morgana talk
		var lbl: RichTextLabel = g.ui.voice_label
		g.ui.voice_label = RichTextLabel.new()   # the HUD stops writing to the real one
		vc.sending = true
		vc.mode = "open"
		lbl.text = "[color=#8fffa0]● Mic live[/color]   [color=#bfe8ff]» Morgana[/color]"
		if pause:
			g.pause()
			g.ui.voice_panel.visible = true
			for c in g.ui.voice_peers.get_children():
				c.queue_free()
			g.ui.voice_peers.add_child(_box("Morgana", false))
			g.ui.voice_peers.add_child(_box("Aldric", true))
	speaker.talk_t = MP.now()
	speaker.level = 0.06 + 0.04 * sin(f * 0.7)
	vc.call("_badge", speaker, MP.now())
	if f - t0 == 45:
		root.get_viewport().get_texture().get_image().save_png(out)
		print("saved ", out)
		quit()
	return false


func _box(nm: String, on: bool) -> CheckBox:
	var cb := CheckBox.new()
	cb.text = nm
	cb.button_pressed = on
	return cb
