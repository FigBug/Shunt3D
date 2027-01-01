class_name TitleScreen
extends Node3D
## The menu: a line-up of the players' locomotives under lamps, with the
## player count, map, mode and volume overlaid.
##
## Keyboard: ←/→ players · ↑/↓ map · M mode · K toggle keyboard for P1 ·
## +/- volume · Enter/Space start · Esc quit.
## Controller: LB/RB players · D-pad ↑/↓ map · D-pad ←/→ mode · A/Start start.

const Types := preload("res://scripts/game_types.gd")

signal start_requested
signal quit_requested

var settings: Settings
var input_manager: InputManager

var _locos: Array[Node3D] = []
var _loco_root: Node3D
var _lamps: Array[SpotLight3D] = []
var _camera: Camera3D
var _time: float = 0.0
var _labels: Dictionary = {}
var _slot_labels: Array[Label3D] = []
var _prev_pad: Dictionary = {}
var _primed: bool = false
var _hint_flash: float = 0.0


func setup(s: Settings, im: InputManager) -> void:
	settings = s
	input_manager = im
	_build_scene()
	_build_ui()
	_rebuild_locos()


func _build_scene() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.045, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.4, 0.5)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.1
	env.glow_hdr_threshold = 0.9
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.05, 0.06, 0.08)
	env.fog_density = 0.02
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	floor.mesh = pm
	floor.material_override = Materials._noisy("asphalt", Color(0.16, 0.165, 0.18), Color(0.10, 0.105, 0.12), 0.95, 2.0)
	add_child(floor)

	# A length of track for the locos to stand on.
	var tg := TrackGraph.new()
	var a := tg.add_node(Vector2(-20.0, 0.0))
	var b := tg.add_node(Vector2(20.0, 0.0))
	tg.add_segment(a, b)
	var yard := Node3D.new()
	add_child(yard)
	# Reuse the builder for rails/sleepers only (no scenery): build into a temp
	# node and keep the rail/sleeper/ballast children.
	var tmp := Node3D.new()
	TrackBuilder.build(tmp, tg, 7)
	for child in tmp.get_children():
		if child.name in ["Ballast", "Rails", "Sleepers"]:
			tmp.remove_child(child)
			yard.add_child(child)
	tmp.free()

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-55.0, -30.0, 0.0)
	key.light_energy = 0.6
	key.light_color = Color(0.6, 0.7, 0.9)
	key.shadow_enabled = true
	add_child(key)

	_loco_root = Node3D.new()
	add_child(_loco_root)

	_camera = Camera3D.new()
	_camera.fov = 35.0
	_camera.position = Vector3(0.0, 3.2, 9.5)
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.5, 0.0), Vector3.UP)
	_camera.current = true


func _rebuild_locos() -> void:
	for l in _locos:
		l.queue_free()
	_locos.clear()
	for l in _lamps:
		l.queue_free()
	_lamps.clear()
	for l in _slot_labels:
		l.queue_free()
	_slot_labels.clear()

	var n := settings.num_players
	var spacing := 2.6
	var start_x := -float(n - 1) * spacing * 0.5
	for i in range(n):
		var colour := Types.SLOT_COLOURS[i]
		var loco := VehicleFactory.make_locomotive(colour, "")
		var lbl: Label3D = loco.get_meta("label")
		lbl.visible = false
		(loco.get_meta("smoke") as GPUParticles3D).emitting = false
		var x := start_x + float(i) * spacing
		loco.position = Vector3(x, TrackBuilder.BALLAST_H + 0.07 + TrackBuilder.RAIL_H, 0.0)
		loco.rotation.y = deg_to_rad(-90.0 + 18.0)   # angled toward the camera
		_loco_root.add_child(loco)
		_locos.append(loco)

		var lamp := SpotLight3D.new()
		lamp.position = Vector3(x, 5.0, 1.2)
		lamp.rotation_degrees = Vector3(-80.0, 0.0, 0.0)
		lamp.spot_range = 9.0
		lamp.spot_angle = 26.0
		lamp.spot_angle_attenuation = 0.8
		lamp.light_energy = 11.0
		lamp.light_color = Color(1.0, 0.95, 0.85)
		lamp.shadow_enabled = true
		add_child(lamp)
		_lamps.append(lamp)

		var sl := Label3D.new()
		sl.font_size = 64
		sl.pixel_size = 0.006
		sl.outline_size = 14
		sl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sl.position = Vector3(x, 0.32, 1.45)
		sl.modulate = colour.lightened(0.25)
		add_child(sl)
		_slot_labels.append(sl)
	_refresh_labels()


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(root)

	var title := Label.new()
	title.text = "SHUNT"
	title.set_anchors_preset(Control.PRESET_TOP_WIDE)
	title.offset_top = 48
	title.offset_bottom = 160
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 104)
	title.add_theme_color_override("font_color", Color8(240, 220, 180))
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	title.add_theme_constant_override("outline_size", 12)
	root.add_child(title)

	var sub := Label.new()
	sub.text = "a competitive rail-yard shunting game"
	sub.set_anchors_preset(Control.PRESET_TOP_WIDE)
	sub.offset_top = 158
	sub.offset_bottom = 190
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 20)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	root.add_child(sub)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	box.offset_top = 215
	box.offset_left = -360
	box.offset_right = 360
	box.add_theme_constant_override("separation", 6)
	root.add_child(box)
	for key in ["players", "map", "mode", "p1", "volume"]:
		var l := Label.new()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_font_size_override("font_size", 26 if key != "volume" else 20)
		l.add_theme_color_override("font_color", Color8(240, 220, 180) if key != "volume" else Color(1, 1, 1, 0.6))
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		l.add_theme_constant_override("outline_size", 6)
		box.add_child(l)
		_labels[key] = l

	var help := Label.new()
	help.text = "←/→ or LB/RB  Players      ↑/↓ or D-pad  Map      M or D-pad ◂▸  Mode      K  P1 keyboard      +/−  Volume"
	help.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	help.offset_top = -120
	help.offset_bottom = -96
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.add_theme_font_size_override("font_size", 14)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.4))
	root.add_child(help)

	var start := Label.new()
	start.name = "Start"
	start.text = "Press Enter, Space or any controller button to start"
	start.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	start.offset_top = -80
	start.offset_bottom = -44
	start.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	start.add_theme_font_size_override("font_size", 22)
	start.add_theme_color_override("font_color", Color(1, 1, 1, 0.75))
	root.add_child(start)
	_labels["start"] = start

	var controls := Label.new()
	controls.text = "In game —  Keys: W/S throttle · Space throw switch · X uncouple · H horn+boost      Pad: stick throttle · Y switch · B uncouple · X horn+boost"
	controls.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	controls.offset_top = -36
	controls.offset_bottom = -12
	controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	controls.add_theme_font_size_override("font_size", 13)
	controls.add_theme_color_override("font_color", Color(1, 1, 1, 0.35))
	root.add_child(controls)


func _refresh_labels() -> void:
	var maps := Maps.get_maps()
	settings.map_index = clampi(settings.map_index, 0, maxi(0, maps.size() - 1))
	(_labels["players"] as Label).text = "%d Players" % settings.num_players
	var map_name := maps[settings.map_index].name if not maps.is_empty() else "(no maps)"
	(_labels["map"] as Label).text = "Map:  ◂ %s ▸" % map_name
	(_labels["mode"] as Label).text = "Mode:  ◂ %s ▸" % ("Random drop-offs" if settings.mode_index == 1 else "Classic")
	(_labels["p1"] as Label).text = "Keyboard drives P1:  %s" % ("On" if settings.keyboard_player else "Off")
	(_labels["volume"] as Label).text = "Volume: %d%%" % int(round(settings.volume * 100.0))
	input_manager.keyboard_slot = 0 if settings.keyboard_player else -1
	for i in range(_slot_labels.size()):
		_slot_labels[i].text = "P%d  ·  %s" % [i + 1, input_manager.slot_label(i)]


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	var maps := Maps.get_maps()
	match k.keycode:
		KEY_ESCAPE:
			quit_requested.emit()
		KEY_LEFT:
			settings.num_players = maxi(2, settings.num_players - 1)
			_rebuild_locos()
		KEY_RIGHT:
			settings.num_players = mini(4, settings.num_players + 1)
			_rebuild_locos()
		KEY_UP:
			if not maps.is_empty():
				settings.map_index = (settings.map_index - 1 + maps.size()) % maps.size()
		KEY_DOWN:
			if not maps.is_empty():
				settings.map_index = (settings.map_index + 1) % maps.size()
		KEY_M:
			settings.mode_index = (settings.mode_index + 1) % 2
		KEY_K:
			settings.keyboard_player = not settings.keyboard_player
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			settings.volume = minf(1.0, settings.volume + 0.1)
		KEY_MINUS, KEY_KP_SUBTRACT:
			settings.volume = maxf(0.0, settings.volume - 0.1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			start_requested.emit()
			return
		_:
			pass
	_refresh_labels()


func _process(dt: float) -> void:
	_time += dt
	# Gentle drift on the camera and a slow idle sway on the lamps.
	_camera.position = Vector3(sin(_time * 0.18) * 0.9, 3.2 + sin(_time * 0.11) * 0.15, 9.5)
	_camera.look_at(Vector3(0.0, 0.55, 0.0), Vector3.UP)
	for i in range(_locos.size()):
		_locos[i].rotation.y = deg_to_rad(-72.0) + sin(_time * 0.35 + float(i) * 1.3) * 0.12

	var start := _labels["start"] as Label
	start.add_theme_color_override("font_color", Color(1, 1, 1, 0.55 + 0.3 * sin(_time * 3.0)))

	_poll_pads()
	var n_pads := Input.get_connected_joypads().size()
	if _prev_pad.get("_n", -1) != n_pads:
		_prev_pad["_n"] = n_pads
		_refresh_labels()


func _poll_pads() -> void:
	var states := {
		"start": InputManager.any_pad_button(JOY_BUTTON_A) or InputManager.any_pad_button(JOY_BUTTON_START),
		"lb": InputManager.any_pad_button(JOY_BUTTON_LEFT_SHOULDER),
		"rb": InputManager.any_pad_button(JOY_BUTTON_RIGHT_SHOULDER),
		"up": InputManager.any_pad_button(JOY_BUTTON_DPAD_UP),
		"down": InputManager.any_pad_button(JOY_BUTTON_DPAD_DOWN),
		"left": InputManager.any_pad_button(JOY_BUTTON_DPAD_LEFT),
		"right": InputManager.any_pad_button(JOY_BUTTON_DPAD_RIGHT),
	}
	if not _primed:
		_primed = true
		for k in states:
			_prev_pad[k] = states[k]
		return
	var maps := Maps.get_maps()
	var changed := false
	if states["rb"] and not _prev_pad["rb"]:
		settings.num_players = mini(4, settings.num_players + 1)
		_rebuild_locos()
	if states["lb"] and not _prev_pad["lb"]:
		settings.num_players = maxi(2, settings.num_players - 1)
		_rebuild_locos()
	if states["down"] and not _prev_pad["down"] and not maps.is_empty():
		settings.map_index = (settings.map_index + 1) % maps.size()
		changed = true
	if states["up"] and not _prev_pad["up"] and not maps.is_empty():
		settings.map_index = (settings.map_index - 1 + maps.size()) % maps.size()
		changed = true
	if states["right"] and not _prev_pad["right"]:
		settings.mode_index = (settings.mode_index + 1) % 2
		changed = true
	if states["left"] and not _prev_pad["left"]:
		settings.mode_index = (settings.mode_index + 1) % 2
		changed = true
	var start_now: bool = states["start"] and not _prev_pad["start"]
	for k in states:
		_prev_pad[k] = states[k]
	if changed:
		_refresh_labels()
	if start_now:
		start_requested.emit()
