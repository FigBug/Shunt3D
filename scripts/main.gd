extends Node
## Top-level flow: title screen → game (local or online) → title screen.
## Also the entry point for the dedicated server (`-- --server` or
## SHUNT_SERVER=1), which skips all of the above and runs GameServer.

const Types := preload("res://scripts/game_types.gd")

var settings := Settings.new()
var input_manager := InputManager.new()
var title: TitleScreen
var world: GameWorld
var hud: Hud
var net_client: NetClient
var _end_ready: bool = false
var _screenshot_timer: float = -1.0

# Online game bookkeeping
var _online: bool = false
var _online_names: Array[String] = []
var _end_map_index: int = 0
var _end_mode: int = 0
var _end_footer_key: String = ""
var _prev_pad: Dictionary = {}
var _silence_toast: float = 0.0


func _ready() -> void:
	if OS.get_environment("SHUNT_SERVER") != "" or "--server" in OS.get_cmdline_user_args():
		var server := GameServer.new()
		server.name = "Server"
		add_child(server)
		set_process(false)
		set_process_unhandled_key_input(false)
		return

	settings.load_settings()
	input_manager.keyboard_slot = 0 if settings.keyboard_player else -1
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(settings.volume, 0.0001)))
	get_window().min_size = Vector2i(960, 540)

	Net.game_starting.connect(_on_online_game_start)
	Net.server_disconnected.connect(_on_server_disconnected)
	Net.room_updated.connect(_on_room_updated)
	Net.net_error.connect(_on_net_error)

	if OS.get_environment("SHUNT_AUTOSTART") != "":
		var m := OS.get_environment("SHUNT_MAP")
		if m != "":
			settings.map_index = int(m)
		if OS.get_environment("SHUNT_PLAYERS") != "":
			settings.num_players = int(OS.get_environment("SHUNT_PLAYERS"))
		start_game()
	else:
		show_title()
	if OS.get_environment("SHUNT_SCREENSHOT") != "":
		_screenshot_timer = float(OS.get_environment("SHUNT_SCREENSHOT_DELAY")) if OS.get_environment("SHUNT_SCREENSHOT_DELAY") != "" else 2.0
	if OS.get_environment("SHUNT_ONLINE") != "":   # dev hook: create | join:CODE, against SHUNT_SERVER_ADDR
		_dev_online(OS.get_environment("SHUNT_ONLINE"))


func show_title(status: String = "") -> void:
	_clear()
	_online = false
	input_manager.keyboard_slot = 0 if settings.keyboard_player else -1
	title = TitleScreen.new()
	title.name = "Title"
	add_child(title)
	title.setup(settings, input_manager, status)
	title.start_requested.connect(start_game)
	title.quit_requested.connect(func() -> void: settings.save_settings(); get_tree().quit())


func start_game() -> void:
	if _dev_mode.is_empty():
		settings.save_settings()
	_clear()
	_online = false
	var human: Array[bool] = []
	for i in range(settings.num_players):
		human.append(input_manager.slot_is_human(i))
	var json := Maps.load_json(settings.map_index)
	var mode := Types.GameMode.RANDOM if settings.mode_index == 1 else Types.GameMode.CLASSIC

	world = GameWorld.new()
	world.name = "World"
	add_child(world)
	world.setup(settings.num_players, json, mode, human, input_manager, settings.volume)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.setup(world.state, input_manager)
	_end_ready = false


func _on_online_game_start(cfg: Dictionary) -> void:
	if _dev_mode.is_empty():   # scripted test runs must not persist their overrides
		settings.save_settings()
	_clear()
	_online = true
	var n := int(cfg.get("num_players", 2))
	_online_names = []
	var human: Array[bool] = []
	for i in range(n):
		var nm := str(cfg["names"][i]) if i < cfg.get("names", []).size() else ""
		_online_names.append(nm)
		human.append(not nm.is_empty())
	# Online, the local player always has the keyboard as well as pad 1.
	input_manager.keyboard_slot = 0

	world = GameWorld.new()
	world.name = "World"
	world.remote = true
	add_child(world)
	world.setup(n, str(cfg.get("map_json", "")), int(cfg.get("mode", 0)), human, input_manager, settings.volume)
	for slot in range(n):
		world.set_slot_label(slot, _online_names[slot] if not _online_names[slot].is_empty() else "AI")

	net_client = NetClient.new()
	net_client.name = "NetClient"
	add_child(net_client)
	net_client.setup(world, int(cfg.get("your_slot", -1)), input_manager)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.setup(world.state, input_manager, _online_names)
	_end_ready = false
	_end_footer_key = ""

	var maps := Maps.get_maps()
	_end_map_index = settings.map_index
	for i in range(maps.size()):
		if maps[i].name == str(cfg.get("map", "")):
			_end_map_index = i
	_end_mode = int(cfg.get("mode", 0))
	if not _dev_mode.is_empty():
		print("[dev] game start: %s, %d players, my slot %d" % [str(cfg.get("map", "")), n, int(cfg.get("your_slot", -1))])


func _clear() -> void:
	for n in [title, world, hud, net_client]:
		if n != null:
			n.queue_free()
	title = null
	world = null
	hud = null
	net_client = null


func _leave_online(status: String = "") -> void:
	Net.leave_room()
	Net.disconnect_from_server()
	show_title(status)


# ───────────────────────────── online events ─────────────────────────────

func _on_server_disconnected() -> void:
	if _online and world != null:
		_leave_online("Lost the connection to the server.")


func _on_net_error(msg: String) -> void:
	if _online and world != null:
		hud.show_toast(msg)


func _on_room_updated(info: Dictionary) -> void:
	if not _online or world == null:
		return
	var present: Dictionary = {}
	for pl in info.get("players", []):
		present[int(pl["slot"])] = str(pl["name"])
	for slot in range(_online_names.size()):
		if not _online_names[slot].is_empty() and not present.has(slot):
			hud.show_toast("%s left the game" % _online_names[slot])
			_online_names[slot] = ""
			world.set_slot_label(slot, "AI")
			hud.set_player_name(slot, "AI")
	_end_footer_key = ""   # host may have changed


# ───────────────────────────── end of game ─────────────────────────────

func _host_name() -> String:
	var host := int(Net.room.get("host", -1))
	for pl in Net.room.get("players", []):
		if int(pl["peer"]) == host:
			return str(pl["name"])
	return "the host"


func _update_end_footer() -> void:
	var key: String
	var text: String
	if Net.is_host():
		var maps := Maps.get_maps()
		var map_name := maps[_end_map_index].name if not maps.is_empty() else "?"
		var mode_name := "Random drop-offs" if _end_mode == 1 else "Classic"
		key = "host|%d|%d" % [_end_map_index, _end_mode]
		text = "Next map:  ◂ %s ▸        Mode:  ◂ %s ▸\n↑/↓ map  ·  ◂/▸ mode  ·  Enter or A: play again  ·  Esc or B: quit" % [map_name, mode_name]
	else:
		key = "guest|" + _host_name()
		text = "Waiting for %s to pick the next map…\nEsc or B: quit to the menu" % _host_name()
	if key != _end_footer_key:
		_end_footer_key = key
		hud.set_end_footer(text)


func _play_again() -> void:
	var maps := Maps.get_maps()
	if maps.is_empty():
		return
	_end_map_index = clampi(_end_map_index, 0, maps.size() - 1)
	Net.play_again(maps[_end_map_index].name, Maps.load_json(_end_map_index), _end_mode)
	hud.set_end_footer("Starting…")
	_end_footer_key = "starting"


func _step_end_map(delta: int) -> void:
	var maps := Maps.get_maps()
	if maps.is_empty():
		return
	_end_map_index = (_end_map_index + delta + maps.size()) % maps.size()


func _unhandled_key_input(event: InputEvent) -> void:
	if world == null or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	if k.keycode == KEY_ESCAPE:
		if _online:
			_leave_online()
		else:
			show_title()
		return
	if not world.state.game_over or not _end_ready:
		return
	if not _online:
		show_title()
		return
	if not Net.is_host():
		return
	match k.keycode:
		KEY_UP:
			_step_end_map(-1)
		KEY_DOWN:
			_step_end_map(1)
		KEY_LEFT, KEY_RIGHT:
			_end_mode = 1 - _end_mode
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_play_again()
		_:
			pass


var _stats_timer: float = 0.0
var _flow_time: float = 0.0
var _flow_step: int = 0


func _process(dt: float) -> void:
	if OS.get_environment("SHUNT_STATS") != "":
		_stats_timer += dt
		if _stats_timer > 2.0:
			_stats_timer = 0.0
			print("fps=%d process=%.1fms draw_calls=%d objects=%d primitives=%d" % [
				Performance.get_monitor(Performance.TIME_FPS),
				Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
	if OS.get_environment("SHUNT_FLOWTEST") != "":   # dev hook: exercise game -> menu -> game teardown
		_flow_time += dt
		if _flow_time > 1.5 and _flow_step == 0:
			_flow_step = 1
			show_title()
		elif _flow_time > 3.0 and _flow_step == 1:
			_flow_step = 2
			start_game()
	if _screenshot_timer >= 0.0:
		_screenshot_timer -= dt
		if _screenshot_timer < 0.0:
			var img := get_viewport().get_texture().get_image()
			var path := OS.get_environment("SHUNT_SCREENSHOT")
			img.save_png(path)
			print("screenshot saved to ", path)
			get_tree().quit()
			return
	_dev_online_tick(dt)
	if world == null:
		return

	if _online and net_client != null and not world.state.game_over:
		if net_client.silence() > 3.0:
			_silence_toast -= dt
			if _silence_toast <= 0.0:
				_silence_toast = 3.0
				hud.show_toast("Waiting for the server…")
		else:
			_silence_toast = 0.0

	var pad := {
		"a": InputManager.any_pad_button(JOY_BUTTON_A) or InputManager.any_pad_button(JOY_BUTTON_START),
		"b": InputManager.any_pad_button(JOY_BUTTON_B),
		"up": InputManager.any_pad_button(JOY_BUTTON_DPAD_UP),
		"down": InputManager.any_pad_button(JOY_BUTTON_DPAD_DOWN),
		"left": InputManager.any_pad_button(JOY_BUTTON_DPAD_LEFT),
		"right": InputManager.any_pad_button(JOY_BUTTON_DPAD_RIGHT),
	}
	var edge := func(k: String) -> bool: return pad[k] and not _prev_pad.get(k, true)

	if world.state.game_over:
		if not _online:
			if not pad["a"] and world.end_timer() > 1.0:
				_end_ready = true
			if pad["a"] and _end_ready:
				show_title()
		else:
			_update_end_footer()
			if world.end_timer() > 1.0:
				_end_ready = true
			if _end_ready:
				if edge.call("b"):
					_leave_online()
				elif Net.is_host():
					if edge.call("up"):
						_step_end_map(-1)
					if edge.call("down"):
						_step_end_map(1)
					if edge.call("left") or edge.call("right"):
						_end_mode = 1 - _end_mode
					if edge.call("a"):
						_play_again()
	_prev_pad = pad


# ───────────────────────────── dev hook: scripted online session ─────────────────────────────

var _dev_mode: String = ""
var _dev_state: int = 0
var _dev_timer: float = 0.0


func _dev_online(spec: String) -> void:
	_dev_mode = spec
	if OS.get_environment("SHUNT_SERVER_ADDR") != "":
		settings.server_address = OS.get_environment("SHUNT_SERVER_ADDR")
	if OS.get_environment("SHUNT_NAME") != "":
		settings.player_name = OS.get_environment("SHUNT_NAME")
	if OS.get_environment("SHUNT_PORT") != "":
		settings.server_port = int(OS.get_environment("SHUNT_PORT"))
	if OS.get_environment("SHUNT_PLAYERS") != "":
		settings.num_players = int(OS.get_environment("SHUNT_PLAYERS"))
	Net.connected_to_server.connect(func() -> void:
		if _dev_mode.begins_with("join:"):
			Net.join_room(settings.display_name(), _dev_mode.trim_prefix("join:"))
		else:
			Net.create_room(settings.display_name(), Maps.get_maps()[settings.map_index].name,
				Maps.load_json(settings.map_index), settings.mode_index, settings.num_players))
	Net.room_updated.connect(func(info: Dictionary) -> void:
		print("[dev] room %s phase %d players %d" % [info.get("code"), info.get("phase"), info.get("players", []).size()])
		if _dev_mode == "create" and int(info.get("phase", 0)) == 0 and Net.is_host():
			var want := int(OS.get_environment("SHUNT_ONLINE_MIN")) if OS.get_environment("SHUNT_ONLINE_MIN") != "" else 1
			if info.get("players", []).size() >= want:
				Net.start_game())
	Net.connection_failed.connect(func(r: String) -> void: print("[dev] connection failed: ", r))
	Net.net_error.connect(func(m: String) -> void: print("[dev] error: ", m))
	Net.connect_to(settings.server_address, settings.server_port)


func _dev_online_tick(dt: float) -> void:
	if _dev_mode.is_empty() or world == null or not _online:
		return
	_dev_timer += dt
	if world.state.game_over and _dev_state == 0 and world.end_timer() > 1.5:
		_dev_state = 1
		_update_end_footer()
		if OS.get_environment("SHUNT_ONLINE_SHOT") != "":
			get_viewport().get_texture().get_image().save_png(OS.get_environment("SHUNT_ONLINE_SHOT"))
			print("[dev] game over; screenshot saved")
	if world.state.game_over and _dev_state == 1 and world.end_timer() > 3.0:
		_dev_state = 2
		if Net.is_host() and OS.get_environment("SHUNT_ONLINE_REPLAY") != "":
			_step_end_map(1)
			_play_again()
			print("[dev] play again requested")
	if not world.state.game_over:
		_dev_state = 0
	if OS.get_environment("SHUNT_ONLINE_QUIT_AFTER") != "" and _dev_timer > float(OS.get_environment("SHUNT_ONLINE_QUIT_AFTER")):
		print("[dev] quitting; cars left %d score %s" % [world.state.cars_remaining(), str(world.state.players.map(func(p: Types.Player) -> int: return p.score))])
		get_tree().quit()
