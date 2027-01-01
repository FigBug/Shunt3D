class_name Settings
extends RefCounted
## Remembered menu choices, persisted to user://settings.cfg.

const PATH := "user://settings.cfg"

var map_index: int = 0
var num_players: int = 2
var mode_index: int = 0
var volume: float = 0.8
var keyboard_player: bool = true
var player_name: String = ""
var server_address: String = "rabiensoftware.com"
var server_port: int = 7777


func load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	map_index = int(cf.get_value("game", "map_index", map_index))
	num_players = clampi(int(cf.get_value("game", "num_players", num_players)), 2, 4)
	mode_index = clampi(int(cf.get_value("game", "mode_index", mode_index)), 0, 1)
	volume = clampf(float(cf.get_value("audio", "volume", volume)), 0.0, 1.0)
	keyboard_player = bool(cf.get_value("input", "keyboard_player", keyboard_player))
	player_name = str(cf.get_value("online", "player_name", player_name)).left(16)
	server_address = str(cf.get_value("online", "server_address", server_address))
	server_port = int(cf.get_value("online", "server_port", server_port))


func save_settings() -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "map_index", map_index)
	cf.set_value("game", "num_players", num_players)
	cf.set_value("game", "mode_index", mode_index)
	cf.set_value("audio", "volume", volume)
	cf.set_value("input", "keyboard_player", keyboard_player)
	cf.set_value("online", "player_name", player_name)
	cf.set_value("online", "server_address", server_address)
	cf.set_value("online", "server_port", server_port)
	cf.save(PATH)


## The name shown to other players online; defaults to the OS user name.
func display_name() -> String:
	if not player_name.strip_edges().is_empty():
		return player_name.strip_edges()
	var u := OS.get_environment("USER")
	if u.is_empty():
		u = OS.get_environment("USERNAME")
	return u.left(16) if not u.is_empty() else "Player"
