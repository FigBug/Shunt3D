extends Node
## Top-level flow: title screen → game → title screen.

const Types := preload("res://scripts/game_types.gd")

var settings := Settings.new()
var input_manager := InputManager.new()
var title: TitleScreen
var world: GameWorld
var hud: Hud
var _end_ready: bool = false
var _screenshot_timer: float = -1.0


func _ready() -> void:
	settings.load_settings()
	input_manager.keyboard_slot = 0 if settings.keyboard_player else -1
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(settings.volume, 0.0001)))
	get_window().min_size = Vector2i(960, 540)

	if OS.get_environment("SHUNT_AUTOSTART") != "":
		var m := OS.get_environment("SHUNT_MAP")
		if m != "":
			settings.map_index = int(m)
		start_game()
	else:
		show_title()
	if OS.get_environment("SHUNT_SCREENSHOT") != "":
		_screenshot_timer = float(OS.get_environment("SHUNT_SCREENSHOT_DELAY")) if OS.get_environment("SHUNT_SCREENSHOT_DELAY") != "" else 2.0


func show_title() -> void:
	_clear()
	title = TitleScreen.new()
	title.name = "Title"
	add_child(title)
	title.setup(settings, input_manager)
	title.start_requested.connect(start_game)
	title.quit_requested.connect(func() -> void: settings.save_settings(); get_tree().quit())


func start_game() -> void:
	settings.save_settings()
	_clear()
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


func _clear() -> void:
	if title != null:
		title.queue_free()
		title = null
	if world != null:
		world.queue_free()
		world = null
	if hud != null:
		hud.queue_free()
		hud = null


func _unhandled_key_input(event: InputEvent) -> void:
	if world == null or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	if k.keycode == KEY_ESCAPE:
		show_title()
	elif world.state.game_over and _end_ready:
		show_title()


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
	if world == null:
		return
	if world.state.game_over:
		var any := InputManager.any_pad_button(JOY_BUTTON_A) or InputManager.any_pad_button(JOY_BUTTON_START)
		if not any and world.end_timer() > 1.0:
			_end_ready = true
		if any and _end_ready:
			show_title()
