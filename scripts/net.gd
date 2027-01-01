extends Node
## Network layer shared by the game client and the dedicated server. Lives as
## the "Net" autoload so both ends have the same node path for RPCs.
##
## Client → server RPCs are prefixed c_, server → client s_. The server side
## of each c_ call is forwarded to the GameServer instance; the client side of
## each s_ call is re-emitted as a signal for the menu / game to consume.

const DEFAULT_PORT := 7777
const PROTOCOL_VERSION := 1
const CONNECT_TIMEOUT := 8.0

signal connected_to_server
signal connection_failed(reason: String)
signal server_disconnected
signal room_updated(info: Dictionary)
signal net_error(message: String)
signal game_starting(cfg: Dictionary)
signal snapshot_received(data: PackedByteArray)
signal events_received(data: PackedByteArray)

var server: GameServer = null        # set when this process is the server
var room: Dictionary = {}            # latest room info (client side)
var online: bool = false             # client: connected to a server
var _connecting: float = -1.0


func _ready() -> void:
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func() -> void: _fail("Could not reach the server"))
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _process(dt: float) -> void:
	if _connecting >= 0.0:
		_connecting += dt
		if _connecting > CONNECT_TIMEOUT:
			_fail("Timed out connecting to the server")


# ───────────────────────────── server ─────────────────────────────

func start_server(port: int) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 128)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	return OK


func _on_peer_connected(id: int) -> void:
	if server != null:
		server.peer_connected(id)


func _on_peer_disconnected(id: int) -> void:
	if server != null:
		server.peer_disconnected(id)


# ───────────────────────────── client ─────────────────────────────

func connect_to(address: String, port: int) -> void:
	disconnect_from_server()
	var host := address.strip_edges()
	if host.is_empty():
		_fail("No server address set")
		return
	if not host.is_valid_ip_address():
		var resolved := IP.resolve_hostname(host, IP.TYPE_IPV4)
		if resolved.is_empty():
			_fail("Could not resolve %s" % host)
			return
		host = resolved
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, port)
	if err != OK:
		_fail("Could not open a connection (%s)" % error_string(err))
		return
	multiplayer.multiplayer_peer = peer
	_connecting = 0.0


func disconnect_from_server() -> void:
	_connecting = -1.0
	online = false
	room = {}
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func is_host() -> bool:
	return online and not room.is_empty() and int(room.get("host", -1)) == multiplayer.get_unique_id()


func my_peer_id() -> int:
	return multiplayer.get_unique_id() if online else -1


func _on_connected() -> void:
	_connecting = -1.0
	online = true
	connected_to_server.emit()


func _fail(reason: String) -> void:
	_connecting = -1.0
	online = false
	room = {}
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	connection_failed.emit(reason)


func _on_server_disconnected() -> void:
	online = false
	room = {}
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	server_disconnected.emit()


# Convenience wrappers so callers don't deal with rpc_id.
func create_room(player_name: String, map_name: String, map_json: String, mode: int, num_players: int) -> void:
	c_create_room.rpc_id(1, PROTOCOL_VERSION, player_name, map_name, map_json, mode, num_players)


func join_room(player_name: String, code: String) -> void:
	c_join_room.rpc_id(1, PROTOCOL_VERSION, player_name, code)


func leave_room() -> void:
	if online:
		c_leave_room.rpc_id(1)


func set_options(map_name: String, map_json: String, mode: int, num_players: int) -> void:
	c_set_options.rpc_id(1, map_name, map_json, mode, num_players)


func start_game() -> void:
	c_start_game.rpc_id(1)


func play_again(map_name: String, map_json: String, mode: int) -> void:
	c_play_again.rpc_id(1, map_name, map_json, mode)


func send_input(throttle: float, buttons: int) -> void:
	c_input.rpc_id(1, throttle, buttons)


# ───────────────────────────── RPCs: client → server ─────────────────────────────

@rpc("any_peer", "call_remote", "reliable")
func c_create_room(version: int, player_name: String, map_name: String, map_json: String, mode: int, num_players: int) -> void:
	if server != null:
		server.create_room(multiplayer.get_remote_sender_id(), version, player_name, map_name, map_json, mode, num_players)


@rpc("any_peer", "call_remote", "reliable")
func c_join_room(version: int, player_name: String, code: String) -> void:
	if server != null:
		server.join_room(multiplayer.get_remote_sender_id(), version, player_name, code)


@rpc("any_peer", "call_remote", "reliable")
func c_leave_room() -> void:
	if server != null:
		server.leave_room(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func c_set_options(map_name: String, map_json: String, mode: int, num_players: int) -> void:
	if server != null:
		server.set_options(multiplayer.get_remote_sender_id(), map_name, map_json, mode, num_players)


@rpc("any_peer", "call_remote", "reliable")
func c_start_game() -> void:
	if server != null:
		server.start_game(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func c_play_again(map_name: String, map_json: String, mode: int) -> void:
	if server != null:
		server.play_again(multiplayer.get_remote_sender_id(), map_name, map_json, mode)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func c_input(throttle: float, buttons: int) -> void:
	if server != null:
		server.input(multiplayer.get_remote_sender_id(), throttle, buttons)


# ───────────────────────────── RPCs: server → client ─────────────────────────────

@rpc("authority", "call_remote", "reliable")
func s_room(info: Dictionary) -> void:
	room = info
	room_updated.emit(info)


@rpc("authority", "call_remote", "reliable")
func s_error(message: String) -> void:
	net_error.emit(message)


@rpc("authority", "call_remote", "reliable")
func s_game_start(cfg: Dictionary) -> void:
	game_starting.emit(cfg)


@rpc("authority", "call_remote", "unreliable_ordered")
func s_snapshot(data: PackedByteArray) -> void:
	snapshot_received.emit(data)


@rpc("authority", "call_remote", "reliable")
func s_events(data: PackedByteArray) -> void:
	events_received.emit(data)
