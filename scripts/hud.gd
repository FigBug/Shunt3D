class_name Hud
extends CanvasLayer
## In-game overlay: per-player score + boost, cars remaining, the controls
## hint, and the final standings panel when the game ends.

const Types := preload("res://scripts/game_types.gd")

var state: GameState
var input_manager: InputManager

var _cells: Array[Dictionary] = []
var _cars_label: Label
var _hint_label: Label
var _end_panel: PanelContainer
var _end_rows: VBoxContainer
var _end_built: bool = false
var _toast: Label
var _toast_timer: float = 0.0
var _names: Array[String] = []      # per slot; empty = default P#/AI
var _name_labels: Array[Label] = []
var _foot: Label


func setup(s: GameState, im: InputManager, names: Array[String] = []) -> void:
	state = s
	input_manager = im
	_names = names.duplicate()
	layer = 10

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Top bar
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.offset_left = 14
	bar.offset_right = -14
	bar.offset_top = 12
	bar.add_theme_stylebox_override("panel", _panel_style(Color(0, 0, 0, 0.55), 10.0))
	root.add_child(bar)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 22)
	bar.add_child(hb)

	for p in state.players:
		var cell := VBoxContainer.new()
		cell.custom_minimum_size = Vector2(230, 0)
		cell.add_theme_constant_override("separation", 4)
		hb.add_child(cell)
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 8)
		cell.add_child(top)
		var sw := ColorRect.new()
		sw.color = p.colour
		sw.custom_minimum_size = Vector2(18, 18)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		top.add_child(sw)
		var name := Label.new()
		name.text = _slot_name(p.slot)
		name.add_theme_font_size_override("font_size", 20)
		name.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
		top.add_child(name)
		_name_labels.append(name)
		var score := Label.new()
		score.text = "0"
		score.add_theme_font_size_override("font_size", 22)
		score.add_theme_color_override("font_color", Color.WHITE)
		score.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		score.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		top.add_child(score)
		var boost := ProgressBar.new()
		boost.min_value = 0.0
		boost.max_value = 1.0
		boost.value = 1.0
		boost.show_percentage = false
		boost.custom_minimum_size = Vector2(0, 8)
		boost.add_theme_stylebox_override("background", _panel_style(Color(0.25, 0.05, 0.05, 0.9), 3.0))
		boost.add_theme_stylebox_override("fill", _panel_style(Color(0.92, 0.18, 0.18, 1.0), 3.0))
		cell.add_child(boost)
		var lock := Label.new()
		lock.text = " "
		lock.add_theme_font_size_override("font_size", 13)
		lock.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
		cell.add_child(lock)
		_cells.append({"score": score, "boost": boost, "lock": lock, "boost_fill": boost})

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)

	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_child(right)
	_cars_label = Label.new()
	_cars_label.add_theme_font_size_override("font_size", 20)
	_cars_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	_cars_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right.add_child(_cars_label)
	var mode := Label.new()
	mode.text = "Random drop-offs" if state.mode == Types.GameMode.RANDOM else "Classic"
	mode.add_theme_font_size_override("font_size", 13)
	mode.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	mode.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right.add_child(mode)

	# Controls hint along the bottom
	_hint_label = Label.new()
	_hint_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_hint_label.offset_top = -34
	_hint_label.offset_bottom = -10
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_size_override("font_size", 14)
	_hint_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	var hints: Array[String] = []
	if input_manager.keyboard_slot >= 0:
		hints.append("Keys: W/S throttle · Space switch · X uncouple · H horn/boost")
	if not Input.get_connected_joypads().is_empty():
		hints.append("Pad: stick throttle · Y switch · B uncouple · X horn/boost")
	hints.append("Esc: menu")
	_hint_label.text = "     ".join(hints)
	root.add_child(_hint_label)

	# Toast (centre-top, for random-mode reshuffles etc.)
	_toast = Label.new()
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.offset_top = 90
	_toast.offset_left = -300
	_toast.offset_right = 300
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 26)
	_toast.add_theme_color_override("font_color", Color(1, 0.95, 0.8, 0.0))
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_toast.add_theme_constant_override("outline_size", 8)
	root.add_child(_toast)

	# End-of-game panel
	_end_panel = PanelContainer.new()
	_end_panel.set_anchors_preset(Control.PRESET_CENTER)
	_end_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_end_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_end_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.05, 0.07, 0.92), 14.0, Color(1, 1, 1, 0.5), 2))
	_end_panel.visible = false
	root.add_child(_end_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	vb.custom_minimum_size = Vector2(440, 0)
	_end_panel.add_child(vb)
	var margin := MarginContainer.new()
	var title := Label.new()
	title.text = "Final Standings"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 34)
	vb.add_child(title)
	_end_rows = VBoxContainer.new()
	_end_rows.add_theme_constant_override("separation", 6)
	vb.add_child(_end_rows)
	_foot = Label.new()
	_foot.text = "Press any button to return to the menu"
	_foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_foot.add_theme_font_size_override("font_size", 15)
	_foot.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	vb.add_child(_foot)
	margin.queue_free()


func _slot_name(slot: int) -> String:
	if slot < _names.size() and not _names[slot].is_empty():
		return _names[slot]
	var p := state.players[slot]
	return ("P%d" % (slot + 1)) if p.controller_index >= 0 else ("AI %d" % (slot + 1))


## Rename a slot (online: a player dropped out and became AI).
func set_player_name(slot: int, text: String) -> void:
	while _names.size() <= slot:
		_names.append("")
	_names[slot] = text
	if slot < _name_labels.size():
		_name_labels[slot].text = _slot_name(slot)


## Replace the instructions under the final standings.
func set_end_footer(text: String) -> void:
	_foot.text = text


static func _panel_style(bg: Color, radius: float, border: Color = Color(0, 0, 0, 0), border_w: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(radius))
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	if border_w > 0:
		sb.border_color = border
		sb.set_border_width_all(border_w)
	return sb


func show_toast(text: String) -> void:
	_toast.text = text
	_toast_timer = 3.0


func _process(dt: float) -> void:
	if state == null:
		return
	for i in range(state.players.size()):
		var p := state.players[i]
		var cell := _cells[i]
		(cell["score"] as Label).text = str(p.score)
		(cell["boost"] as ProgressBar).value = p.boost
		var lock := cell["lock"] as Label
		if p.total_cars() > 0:
			lock.text = "%d × %s" % [p.total_cars(), Types.CAR_COLOUR_NAMES[p.carry_colour]]
			lock.add_theme_color_override("font_color", Types.car_colour(p.carry_colour).lightened(0.3))
		else:
			lock.text = "empty"
			lock.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_cars_label.text = "All delivered!" if state.game_over else "%d cars left" % state.cars_remaining()

	if _toast_timer > 0.0:
		_toast_timer -= dt
		var a := clampf(minf(_toast_timer, 0.5) * 2.0, 0.0, 1.0)
		_toast.add_theme_color_override("font_color", Color(1, 0.95, 0.8, a))

	if state.game_over and not _end_built:
		_end_built = true
		_build_end_rows()
		_end_panel.visible = true


func _build_end_rows() -> void:
	var players := state.players
	var order: Array[int] = []
	for i in range(players.size()):
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool: return players[a].score > players[b].score)
	var rank: Array[int] = []
	for k in range(order.size()):
		if k > 0 and players[order[k]].score == players[order[k - 1]].score:
			rank.append(rank[k - 1])
		else:
			rank.append(k + 1)
	var gold := Color8(255, 205, 60)
	for k in range(order.size()):
		var p := players[order[k]]
		var winner := rank[k] == 1
		var row := PanelContainer.new()
		if winner:
			row.add_theme_stylebox_override("panel", _panel_style(Color(gold.r, gold.g, gold.b, 0.16), 6.0))
		else:
			row.add_theme_stylebox_override("panel", _panel_style(Color(1, 1, 1, 0.04), 6.0))
		_end_rows.add_child(row)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 12)
		row.add_child(hb)
		var place := Label.new()
		place.text = "%d." % rank[k]
		place.custom_minimum_size = Vector2(34, 0)
		place.add_theme_font_size_override("font_size", 22)
		place.add_theme_color_override("font_color", gold if winner else Color.WHITE)
		hb.add_child(place)
		var sw := ColorRect.new()
		sw.color = p.colour
		sw.custom_minimum_size = Vector2(18, 18)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(sw)
		var name := Label.new()
		name.text = _slot_name(p.slot) + (" (CPU)" if p.controller_index < 0 and (p.slot >= _names.size() or _names[p.slot].is_empty()) else "")
		name.add_theme_font_size_override("font_size", 22)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(name)
		if winner:
			var tag := Label.new()
			tag.text = "WINNER"
			tag.add_theme_font_size_override("font_size", 14)
			tag.add_theme_color_override("font_color", gold)
			hb.add_child(tag)
		var score := Label.new()
		score.text = str(p.score)
		score.custom_minimum_size = Vector2(60, 0)
		score.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		score.add_theme_font_size_override("font_size", 22)
		score.add_theme_color_override("font_color", gold if winner else Color.WHITE)
		hb.add_child(score)
