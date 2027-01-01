class_name TitleScreen
extends Node3D
## The menu: a line-up of locomotives under lamps with a paged menu over it.
##   Main → Play Local (players / map / mode / keyboard / volume / start)
##        → Play Online (name → Create or Join → lobby with game code)
##        → Quit
##
## Keyboard: ↑/↓ select · ◂/▸ change · Enter confirm · Esc back.
## Controller: D-pad select / change · A confirm · B back.

const Types := preload("res://scripts/game_types.gd")

signal start_requested
signal quit_requested

enum Page { MAIN, LOCAL, ONLINE, CREATE, JOIN, LOBBY }

const GOLD := Color8(240, 220, 180)
const DIM := Color(0.75, 0.72, 0.66, 0.85)
const GREY := Color(1, 1, 1, 0.5)


class Item:
	var id: String = ""
	var text: Callable = Callable()
	var left: Callable = Callable()
	var right: Callable = Callable()
	var activate: Callable = Callable()
	var edit: LineEdit = null
	var selectable: bool = true
	var size: int = 26
	var colour: Color = GOLD
	var label: Label = null

	func adjustable() -> bool:
		return left.is_valid() or right.is_valid()


var settings: Settings
var input_manager: InputManager

var _locos: Array[Node3D] = []
var _loco_root: Node3D
var _lamps: Array[SpotLight3D] = []
var _camera: Camera3D
var _time: float = 0.0
var _slot_labels: Array[Label3D] = []
var _plinths: Array[Node3D] = []   # turntable under each loco; turns with it
var _prev_pad: Dictionary = {}
var _primed: bool = false
var _loco_count: int = 3
var _loco_names: Array[String] = []

var _page: int = Page.MAIN
var _items: Array[Item] = []
var _sel: int = 0
var _box: VBoxContainer
var _status: Label
var _status_error: bool = false
var _hint: Label
var _busy: bool = false
var _pending_action: String = ""
var _join_code: String = ""


func setup(s: Settings, im: InputManager, status_msg: String = "") -> void:
	settings = s
	input_manager = im
	_build_scene()
	_build_ui()
	Net.connected_to_server.connect(_on_connected)
	Net.connection_failed.connect(_on_connection_failed)
	Net.server_disconnected.connect(_on_server_disconnected)
	Net.room_updated.connect(_on_room_updated)
	Net.net_error.connect(_on_net_error)
	_show_page(Page.MAIN)
	if not status_msg.is_empty():
		_set_status(status_msg, true)


func _exit_tree() -> void:
	for pair in [[Net.connected_to_server, _on_connected], [Net.connection_failed, _on_connection_failed],
			[Net.server_disconnected, _on_server_disconnected], [Net.room_updated, _on_room_updated],
			[Net.net_error, _on_net_error]]:
		var sig: Signal = pair[0]
		var cb: Callable = pair[1]
		if sig.is_connected(cb):
			sig.disconnect(cb)


# ───────────────────────────── 3D backdrop ─────────────────────────────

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
	_camera.position = Vector3(0.0, 3.6, 9.5)
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 1.8, 0.0), Vector3.UP)
	_camera.current = true


func _rebuild_locos() -> void:
	for pl in _plinths:
		pl.queue_free()   # frees the loco with it
	_plinths.clear()
	_locos.clear()
	for l in _lamps:
		l.queue_free()
	_lamps.clear()
	for l in _slot_labels:
		l.queue_free()
	_slot_labels.clear()

	var n := _loco_count
	var spacing := 2.8 if n <= 3 else 2.5
	var start_x := -float(n - 1) * spacing * 0.5
	var disc_h := 0.06
	for i in range(n):
		var colour := Types.SLOT_COLOURS[i % Types.SLOT_COLOURS.size()]
		var x := start_x + float(i) * spacing

		# Each loco stands on its own short turntable: a concrete disc with a
		# stub of rails and sleepers, so the track always runs under the
		# wheels however the loco is turned.
		var plinth := Node3D.new()
		plinth.position = Vector3(x, 0.0, 0.0)
		plinth.rotation.y = deg_to_rad(-72.0)
		_loco_root.add_child(plinth)
		_plinths.append(plinth)
		var disc := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 1.22
		cm.bottom_radius = 1.22
		cm.height = disc_h
		cm.radial_segments = 48
		disc.mesh = cm
		disc.position.y = disc_h * 0.5
		disc.material_override = Materials.solid(Color(0.20, 0.20, 0.22), 0.9)
		plinth.add_child(disc)
		var tg := TrackGraph.new()
		var a := tg.add_node(Vector2(-1.1, 0.0))
		var b := tg.add_node(Vector2(1.1, 0.0))
		tg.add_segment(a, b)
		var tmp := Node3D.new()
		TrackBuilder.build(tmp, tg, 7)
		var stub := Node3D.new()
		stub.position.y = disc_h - TrackBuilder.BALLAST_H   # sleepers rest on the disc
		plinth.add_child(stub)
		for child in tmp.get_children():
			if child.name in ["Rails", "Sleepers"]:
				tmp.remove_child(child)
				stub.add_child(child)
		tmp.free()

		var loco := VehicleFactory.make_locomotive(colour, "")
		var lbl: Label3D = loco.get_meta("label")
		lbl.visible = false
		(loco.get_meta("smoke") as GPUParticles3D).emitting = false
		loco.position = Vector3(0.0, stub.position.y + TrackBuilder.BALLAST_H + 0.07 + TrackBuilder.RAIL_H, 0.0)
		plinth.add_child(loco)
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
	_refresh_slot_labels()


func _refresh_slot_labels() -> void:
	for i in range(_slot_labels.size()):
		var text := ""
		if i < _loco_names.size():
			text = _loco_names[i]
		_slot_labels[i].text = text


## Which locos to show for the current page.
func _update_locos() -> void:
	var names: Array[String] = []
	var n := 3
	match _page:
		Page.LOCAL:
			n = settings.num_players
			for i in range(n):
				names.append("P%d  ·  %s" % [i + 1, input_manager.slot_label(i)])
		Page.CREATE:
			n = settings.num_players
			names.append(settings.display_name())
			for i in range(1, n):
				names.append("open")
		Page.LOBBY:
			var room := Net.room
			n = int(room.get("num_players", 2))
			for i in range(n):
				names.append("AI")
			for pl in room.get("players", []):
				var slot := int(pl["slot"])
				if slot < n:
					names[slot] = str(pl["name"]) + ("  (host)" if int(pl["peer"]) == int(room.get("host", -1)) else "")
		_:
			n = 3
	var changed := n != _loco_count
	_loco_count = n
	_loco_names = names
	if changed or _locos.is_empty():
		_rebuild_locos()
	else:
		_refresh_slot_labels()


# ───────────────────────────── UI chrome ─────────────────────────────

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
	title.offset_top = 40
	title.offset_bottom = 150
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 104)
	title.add_theme_color_override("font_color", GOLD)
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	title.add_theme_constant_override("outline_size", 12)
	root.add_child(title)

	var sub := Label.new()
	sub.text = "a competitive rail-yard shunting game"
	sub.set_anchors_preset(Control.PRESET_TOP_WIDE)
	sub.offset_top = 150
	sub.offset_bottom = 180
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 20)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	root.add_child(sub)

	_box = VBoxContainer.new()
	_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_box.offset_top = 200
	_box.offset_left = -380
	_box.offset_right = 380
	_box.add_theme_constant_override("separation", 4)
	root.add_child(_box)

	_status = Label.new()
	_status.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_status.offset_top = -150
	_status.offset_bottom = -120
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 18)
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_status.add_theme_constant_override("outline_size", 6)
	root.add_child(_status)

	_hint = Label.new()
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_hint.offset_top = -80
	_hint.offset_bottom = -52
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_font_size_override("font_size", 15)
	_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_hint.text = "↑/↓ or D-pad  select      ◂/▸  change      Enter or A  confirm      Esc or B  back"
	root.add_child(_hint)

	var controls := Label.new()
	controls.text = "In game —  Keys: W/S throttle · Space throw switch · X uncouple · H horn+boost      Pad: stick throttle · Y switch · B uncouple · X horn+boost"
	controls.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	controls.offset_top = -36
	controls.offset_bottom = -12
	controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	controls.add_theme_font_size_override("font_size", 13)
	controls.add_theme_color_override("font_color", Color(1, 1, 1, 0.35))
	root.add_child(controls)


func _set_status(text: String, error: bool = false) -> void:
	_status.text = text
	_status_error = error
	_status.add_theme_color_override("font_color", Color8(255, 120, 110) if error else Color(1, 1, 1, 0.75))


# ───────────────────────────── menu model ─────────────────────────────

func _item(id: String, text: Callable, activate: Callable = Callable()) -> Item:
	var it := Item.new()
	it.id = id
	it.text = text
	it.activate = activate
	_items.append(it)
	return it


func _choice(id: String, text: Callable, left: Callable, right: Callable) -> Item:
	var it := _item(id, text)
	it.left = left
	it.right = right
	return it


func _static(id: String, text: String, size: int = 20, colour: Color = GREY) -> Item:
	var it := _item(id, func() -> String: return text)
	it.selectable = false
	it.size = size
	it.colour = colour
	return it


func _entry(id: String, prompt: String, initial: String, max_len: int, on_change: Callable, on_submit: Callable) -> Item:
	var it := _item(id, func() -> String: return prompt, on_submit)
	var le := LineEdit.new()
	le.text = initial
	le.max_length = max_len
	le.custom_minimum_size = Vector2(300, 0)
	le.add_theme_font_size_override("font_size", 24)
	le.text_changed.connect(on_change)
	le.text_submitted.connect(func(_t: String) -> void: on_submit.call())
	it.edit = le
	return it


func _show_page(p: int, keep_selection: bool = false) -> void:
	var prev_id := _items[_sel].id if (keep_selection and _sel < _items.size()) else ""
	_page = p
	_items.clear()
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	if not keep_selection:
		_set_status("")
	match p:
		Page.MAIN:
			_build_main()
		Page.LOCAL:
			_build_local()
		Page.ONLINE:
			_build_online()
		Page.CREATE:
			_build_create()
		Page.JOIN:
			_build_join()
		Page.LOBBY:
			_build_lobby()
	_build_rows()
	_sel = -1
	for i in range(_items.size()):
		if _items[i].selectable and (prev_id.is_empty() or _items[i].id == prev_id):
			_sel = i
			break
	if _sel < 0:
		for i in range(_items.size()):
			if _items[i].selectable:
				_sel = i
				break
	_update_locos()
	_refresh()


func _build_rows() -> void:
	for it in _items:
		var l := Label.new()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_font_size_override("font_size", it.size)
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		l.add_theme_constant_override("outline_size", 6)
		it.label = l
		if it.edit != null:
			var hb := HBoxContainer.new()
			hb.alignment = BoxContainer.ALIGNMENT_CENTER
			hb.add_theme_constant_override("separation", 14)
			l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			hb.add_child(l)
			hb.add_child(it.edit)
			_box.add_child(hb)
		else:
			_box.add_child(l)


func _refresh() -> void:
	for i in range(_items.size()):
		var it := _items[i]
		var text: String = it.text.call()
		var selected := i == _sel
		if it.selectable:
			if selected:
				text = "▸  " + text + "  ◂" if not it.adjustable() and it.edit == null else "▸  " + text
			it.label.add_theme_color_override("font_color", Color.WHITE if selected else DIM)
		else:
			it.label.add_theme_color_override("font_color", it.colour)
		it.label.text = text
		if it.edit != null:
			if selected and not it.edit.has_focus():
				it.edit.grab_focus()
				it.edit.caret_column = it.edit.text.length()
			elif not selected and it.edit.has_focus():
				it.edit.release_focus()


# ───────────────────────────── pages ─────────────────────────────

func _build_main() -> void:
	_item("local", func() -> String: return "Play Local", func() -> void: _show_page(Page.LOCAL))
	_item("online", func() -> String: return "Play Online", func() -> void: _show_page(Page.ONLINE))
	_item("quit", func() -> String: return "Quit", func() -> void: quit_requested.emit())


func _map_name(index: int) -> String:
	var maps := Maps.get_maps()
	if maps.is_empty():
		return "(no maps)"
	return maps[clampi(index, 0, maps.size() - 1)].name


func _step_map(delta: int) -> void:
	var maps := Maps.get_maps()
	if maps.is_empty():
		return
	settings.map_index = (settings.map_index + delta + maps.size()) % maps.size()


func _mode_name(mode: int) -> String:
	return "Random drop-offs" if mode == 1 else "Classic"


func _add_game_options(on_change: Callable) -> void:
	_choice("players", func() -> String: return "Players:  ◂ %d ▸" % settings.num_players,
		func() -> void: settings.num_players = maxi(2, settings.num_players - 1); on_change.call(),
		func() -> void: settings.num_players = mini(4, settings.num_players + 1); on_change.call())
	_choice("map", func() -> String: return "Map:  ◂ %s ▸" % _map_name(settings.map_index),
		func() -> void: _step_map(-1); on_change.call(),
		func() -> void: _step_map(1); on_change.call())
	_choice("mode", func() -> String: return "Mode:  ◂ %s ▸" % _mode_name(settings.mode_index),
		func() -> void: settings.mode_index = 1 - settings.mode_index; on_change.call(),
		func() -> void: settings.mode_index = 1 - settings.mode_index; on_change.call())


func _build_local() -> void:
	_add_game_options(_update_locos)
	_choice("kb", func() -> String: return "Keyboard drives P1:  ◂ %s ▸" % ("On" if settings.keyboard_player else "Off"),
		_toggle_keyboard, _toggle_keyboard)
	_add_volume()
	_static("gap", " ", 10)
	_item("start", func() -> String: return "Start Game", func() -> void: start_requested.emit())
	_item("back", func() -> String: return "Back", func() -> void: _show_page(Page.MAIN))


func _toggle_keyboard() -> void:
	settings.keyboard_player = not settings.keyboard_player
	input_manager.keyboard_slot = 0 if settings.keyboard_player else -1
	_update_locos()


func _add_volume() -> void:
	var it := _choice("volume", func() -> String: return "Volume:  ◂ %d%% ▸" % int(round(settings.volume * 100.0)),
		func() -> void: _set_volume(settings.volume - 0.1),
		func() -> void: _set_volume(settings.volume + 0.1))
	it.size = 22


func _set_volume(v: float) -> void:
	settings.volume = clampf(snappedf(v, 0.1), 0.0, 1.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(settings.volume, 0.0001)))


func _build_online() -> void:
	_entry("name", "Your name:", settings.display_name(), 16,
		func(t: String) -> void: settings.player_name = t,
		func() -> void: _move(1))
	_static("server", "Server: %s" % settings.server_address, 15)
	_static("gap", " ", 10)
	_item("create", func() -> String: return "Create Game", func() -> void: _show_page(Page.CREATE))
	_item("join", func() -> String: return "Join Game", func() -> void: _show_page(Page.JOIN))
	_add_volume()
	_item("back", func() -> String: return "Back", func() -> void: _show_page(Page.MAIN))


func _build_create() -> void:
	_static("head", "Create an online game", 20)
	_add_game_options(_update_locos)
	_static("note", "Empty seats are filled by AI. Friends join with the code shown next.", 14)
	_static("gap", " ", 10)
	_item("create", func() -> String: return "Create", func() -> void: _connect_then("create"))
	_item("back", func() -> String: return "Back", _back)


func _build_join() -> void:
	_static("head", "Join an online game", 20)
	_entry("code", "Game code:", _join_code, 4,
		func(t: String) -> void:
			_join_code = t.to_upper()
			var le: LineEdit = _items[_find("code")].edit
			if le.text != _join_code:
				var col := le.caret_column
				le.text = _join_code
				le.caret_column = col,
		func() -> void: _connect_then("join"))
	_static("gap", " ", 10)
	_item("join", func() -> String: return "Join", func() -> void: _connect_then("join"))
	_item("back", func() -> String: return "Back", _back)


func _build_lobby() -> void:
	var room := Net.room
	var code := str(room.get("code", "----"))
	var host := Net.is_host()
	var n := int(room.get("num_players", 2))
	_static("codehead", "Game code", 16)
	_static("code", code, 52, Color8(255, 235, 170))
	_static("gap0", " ", 6)
	var players: Array = room.get("players", [])
	for slot in range(n):
		var line := "P%d   AI" % (slot + 1)
		for pl in players:
			if int(pl["slot"]) == slot:
				line = "P%d   %s%s" % [slot + 1, pl["name"], "  (host)" if int(pl["peer"]) == int(room.get("host", -1)) else ""]
		_static("slot%d" % slot, line, 22, Types.SLOT_COLOURS[slot % Types.SLOT_COLOURS.size()].lightened(0.35))
	_static("gap1", " ", 6)
	if host:
		_add_game_options(_send_options)
		_static("gap2", " ", 6)
		_item("start", func() -> String: return "Start Game", func() -> void: Net.start_game(); _set_status("Starting…"))
	else:
		_static("opts", "%s  ·  %s" % [str(room.get("map", "")), _mode_name(int(room.get("mode", 0)))], 20, DIM)
		_static("wait", "Waiting for the host to start…", 18)
	_item("leave", func() -> String: return "Leave", _leave_lobby)


func _find(id: String) -> int:
	for i in range(_items.size()):
		if _items[i].id == id:
			return i
	return -1


# ───────────────────────────── online plumbing ─────────────────────────────

func _connect_then(action: String) -> void:
	if _busy:
		return
	if action == "join" and _join_code.strip_edges().length() != 4:
		_set_status("Enter the 4-letter game code.", true)
		return
	_busy = true
	_pending_action = action
	if Net.online:
		_on_connected()
	else:
		_set_status("Connecting to %s…" % settings.server_address)
		Net.connect_to(settings.server_address, settings.server_port)


func _on_connected() -> void:
	if not _busy:
		return
	match _pending_action:
		"create":
			_set_status("Creating game…")
			Net.create_room(settings.display_name(), _map_name(settings.map_index), Maps.load_json(settings.map_index),
				settings.mode_index, settings.num_players)
		"join":
			_set_status("Joining %s…" % _join_code)
			Net.join_room(settings.display_name(), _join_code)


func _on_connection_failed(reason: String) -> void:
	_busy = false
	_set_status(reason, true)


func _on_net_error(msg: String) -> void:
	_busy = false
	if _page == Page.LOBBY:
		Net.disconnect_from_server()
		_show_page(Page.ONLINE)
	_set_status(msg, true)


func _on_room_updated(info: Dictionary) -> void:
	_busy = false
	# Mirror the host's choices so the lobby rows and loco line-up agree.
	var maps := Maps.get_maps()
	for i in range(maps.size()):
		if maps[i].name == str(info.get("map", "")):
			settings.map_index = i
	settings.mode_index = int(info.get("mode", 0))
	settings.num_players = int(info.get("num_players", 2))
	_show_page(Page.LOBBY, _page == Page.LOBBY)


func _on_server_disconnected() -> void:
	_busy = false
	if _page in [Page.LOBBY, Page.CREATE, Page.JOIN]:
		_show_page(Page.ONLINE)
		_set_status("Disconnected from the server.", true)


func _send_options() -> void:
	_update_locos()
	_refresh()
	Net.set_options(_map_name(settings.map_index), Maps.load_json(settings.map_index), settings.mode_index, settings.num_players)


func _leave_lobby() -> void:
	Net.leave_room()
	Net.disconnect_from_server()
	_show_page(Page.ONLINE)


# ───────────────────────────── navigation ─────────────────────────────

func _move(delta: int) -> void:
	if _items.is_empty():
		return
	var i := _sel
	for _n in range(_items.size()):
		i = (i + delta + _items.size()) % _items.size()
		if _items[i].selectable:
			_sel = i
			break
	_refresh()


func _adjust(delta: int) -> void:
	if _sel < 0 or _sel >= _items.size():
		return
	var it := _items[_sel]
	var cb := it.left if delta < 0 else it.right
	if cb.is_valid():
		cb.call()
		_refresh()


func _activate() -> void:
	if _sel < 0 or _sel >= _items.size():
		return
	var it := _items[_sel]
	if it.activate.is_valid():
		it.activate.call()
	elif it.adjustable():
		_adjust(1)


func _back() -> void:
	match _page:
		Page.MAIN:
			quit_requested.emit()
		Page.LOCAL:
			_show_page(Page.MAIN)
		Page.ONLINE:
			Net.disconnect_from_server()
			_show_page(Page.MAIN)
		Page.CREATE, Page.JOIN:
			if _busy:
				_busy = false
				Net.disconnect_from_server()
				_set_status("Cancelled.")
			else:
				_show_page(Page.ONLINE)
		Page.LOBBY:
			_leave_lobby()


func _input(event: InputEvent) -> void:
	# Esc works even while a text field has focus.
	if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_ESCAPE:
		_back()
		get_viewport().set_input_as_handled()


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	match k.keycode:
		KEY_UP:
			_move(-1)
		KEY_DOWN:
			_move(1)
		KEY_LEFT:
			_adjust(-1)
		KEY_RIGHT:
			_adjust(1)
		KEY_ENTER, KEY_KP_ENTER:
			_activate()
		KEY_SPACE:
			if _sel >= 0 and _sel < _items.size() and _items[_sel].edit == null:
				_activate()
		_:
			pass


func _process(dt: float) -> void:
	_time += dt
	# Locos sit in the lower third so the menu has the middle of the screen.
	_camera.position = Vector3(sin(_time * 0.18) * 0.9, 3.6 + sin(_time * 0.11) * 0.15, 9.5)
	_camera.look_at(Vector3(0.0, 1.8, 0.0), Vector3.UP)
	for i in range(_plinths.size()):
		_plinths[i].rotation.y = deg_to_rad(-72.0) + sin(_time * 0.35 + float(i) * 1.3) * 0.12

	if _sel >= 0 and _sel < _items.size():
		var pulse := 0.85 + 0.15 * sin(_time * 4.0)
		_items[_sel].label.add_theme_color_override("font_color", Color(1, 1, 1, pulse))

	_poll_pads()
	var n_pads := Input.get_connected_joypads().size()
	if _prev_pad.get("_n", -1) != n_pads:
		_prev_pad["_n"] = n_pads
		_update_locos()


func _poll_pads() -> void:
	var states := {
		"a": InputManager.any_pad_button(JOY_BUTTON_A) or InputManager.any_pad_button(JOY_BUTTON_START),
		"b": InputManager.any_pad_button(JOY_BUTTON_B),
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
	var pressed := func(k: String) -> bool: return states[k] and not _prev_pad[k]
	if pressed.call("up"):
		_move(-1)
	if pressed.call("down"):
		_move(1)
	if pressed.call("left"):
		_adjust(-1)
	if pressed.call("right"):
		_adjust(1)
	if pressed.call("a"):
		_activate()
	if pressed.call("b"):
		_back()
	for k in states:
		_prev_pad[k] = states[k]
