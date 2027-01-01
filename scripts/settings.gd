class_name Settings
extends RefCounted
## Remembered menu choices, persisted to user://settings.cfg.

const PATH := "user://settings.cfg"

var map_index: int = 0
var num_players: int = 2
var mode_index: int = 0
var volume: float = 0.8
var keyboard_player: bool = true


func load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	map_index = int(cf.get_value("game", "map_index", map_index))
	num_players = clampi(int(cf.get_value("game", "num_players", num_players)), 2, 4)
	mode_index = clampi(int(cf.get_value("game", "mode_index", mode_index)), 0, 1)
	volume = clampf(float(cf.get_value("audio", "volume", volume)), 0.0, 1.0)
	keyboard_player = bool(cf.get_value("input", "keyboard_player", keyboard_player))


func save_settings() -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "map_index", map_index)
	cf.set_value("game", "num_players", num_players)
	cf.set_value("game", "mode_index", mode_index)
	cf.set_value("audio", "volume", volume)
	cf.set_value("input", "keyboard_player", keyboard_player)
	cf.save(PATH)
