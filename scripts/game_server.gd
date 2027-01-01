class_name GameServer
extends Node
## Dedicated server: hosts any number of rooms, each a lobby that becomes a
## GameState stepped at a fixed 60 Hz with the connected players' inputs and
## AI in the unfilled slots. Snapshots go out at 30 Hz, events reliably as
## they happen. Run with:  godot --headless --path . -- --server
##
## Env: SHUNT_PORT (default 7777), SHUNT_SERVER_TIMESCALE (debug: sim steps
## per tick, to reach game-over quickly).

const Types := preload("res://scripts/game_types.gd")

const TICK_RATE := 60
const SNAPSHOT_EVERY := 2          # ticks → 30 snapshots/s
const MAX_ROOMS := 64
const MAX_MAP_JSON := 512 * 1024
const MAX_NAME := 16
const CODE_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const IDLE_TIMEOUT := 3600.0       # lobby / post-game rooms closed after an hour idle

enum Phase { LOBBY, PLAYING, OVER }


class Room:
	var code: String = ""
	var host: int = -1
	var peers: Array[int] = []           # join order
	var names: Dictionary = {}           # peer -> String
	var map_name: String = ""
	var map_json: String = ""
	var mode: int = Types.GameMode.CLASSIC
	var num_players: int = 2
	var phase: int = Phase.LOBBY
	var state: GameState = null
	var slot_peers: Array[int] = []      # slot -> peer id, -1 = AI (fixed for a game)
	var inputs: Dictionary = {}          # peer -> PlayerInput
	var tick: int = 0
	var idle: float = 0.0


var rooms: Dictionary = {}       # code -> Room
var peer_room: Dictionary = {}   # peer -> code
var timescale: int = 1
var _end_after: float = 0.0     # debug: force game over after this many sim seconds
var _rng := RandomNumberGenerator.new()
var _stats_timer: float = 0.0


func _ready() -> void:
	_rng.randomize()
	Engine.physics_ticks_per_second = TICK_RATE
	Engine.max_fps = TICK_RATE   # headless: don't spin the main loop faster than the sim
	var port := Net.DEFAULT_PORT
	if OS.get_environment("SHUNT_PORT") != "":
		port = int(OS.get_environment("SHUNT_PORT"))
	if OS.get_environment("SHUNT_SERVER_TIMESCALE") != "":
		timescale = maxi(1, int(OS.get_environment("SHUNT_SERVER_TIMESCALE")))
	if OS.get_environment("SHUNT_SERVER_ENDAFTER") != "":
		_end_after = float(OS.get_environment("SHUNT_SERVER_ENDAFTER"))
	var err := Net.start_server(port)
	if err != OK:
		push_error("Shunt server: could not listen on UDP %d (%s)" % [port, error_string(err)])
		get_tree().quit(1)
		return
	Net.server = self
	print("Shunt server listening on UDP %d (protocol %d)" % [port, Net.PROTOCOL_VERSION])


# ───────────────────────────── connections ─────────────────────────────

func peer_connected(id: int) -> void:
	print("[%s] peer %d connected" % [_now(), id])


func peer_disconnected(id: int) -> void:
	print("[%s] peer %d disconnected" % [_now(), id])
	_leave(id)


func _now() -> String:
	return Time.get_datetime_string_from_system(true, true)


func _clean_name(n: String) -> String:
	var s := n.strip_edges().left(MAX_NAME)
	return s if not s.is_empty() else "Player"


func _valid_map(json: String) -> bool:
	if json.is_empty() or json.length() > MAX_MAP_JSON:
		return false
	var tg := TrackGraph.new()
	return tg.load_from_json(json, 0.04)


func _new_code() -> String:
	for _attempt in range(1000):
		var code := ""
		for _i in range(4):
			code += CODE_ALPHABET[_rng.randi_range(0, CODE_ALPHABET.length() - 1)]
		if not rooms.has(code):
			return code
	return ""


func _room_of(peer: int) -> Room:
	if not peer_room.has(peer):
		return null
	return rooms.get(peer_room[peer], null)


func _info(r: Room) -> Dictionary:
	var players: Array = []
	if r.phase == Phase.LOBBY:
		for i in range(r.peers.size()):
			players.append({"peer": r.peers[i], "name": r.names[r.peers[i]], "slot": i})
	else:
		for slot in range(r.slot_peers.size()):
			var pid := r.slot_peers[slot]
			if pid >= 0:
				players.append({"peer": pid, "name": r.names.get(pid, "?"), "slot": slot})
	return {
		"code": r.code,
		"phase": r.phase,
		"host": r.host,
		"map": r.map_name,
		"mode": r.mode,
		"num_players": r.num_players,
		"players": players,
	}


func _broadcast_room(r: Room) -> void:
	var info := _info(r)
	for p in r.peers:
		Net.s_room.rpc_id(p, info)


func _error(peer: int, msg: String) -> void:
	Net.s_error.rpc_id(peer, msg)


# ───────────────────────────── lobby ─────────────────────────────

func create_room(peer: int, version: int, player_name: String, map_name: String, map_json: String, mode: int, num_players: int) -> void:
	if version != Net.PROTOCOL_VERSION:
		_error(peer, "Your game version doesn't match the server. Please update.")
		return
	_leave(peer)
	if rooms.size() >= MAX_ROOMS:
		_error(peer, "The server is full right now. Try again later.")
		return
	if not _valid_map(map_json):
		_error(peer, "That map couldn't be loaded.")
		return
	var r := Room.new()
	r.code = _new_code()
	if r.code.is_empty():
		_error(peer, "Could not allocate a game code.")
		return
	r.host = peer
	r.peers.append(peer)
	r.names[peer] = _clean_name(player_name)
	r.map_name = map_name.left(64)
	r.map_json = map_json
	r.mode = clampi(mode, 0, 1)
	r.num_players = clampi(num_players, 2, GameState.MAX_PLAYERS)
	rooms[r.code] = r
	peer_room[peer] = r.code
	print("[%s] room %s created by %s (peer %d), map %s" % [_now(), r.code, r.names[peer], peer, r.map_name])
	_broadcast_room(r)


func join_room(peer: int, version: int, player_name: String, code: String) -> void:
	if version != Net.PROTOCOL_VERSION:
		_error(peer, "Your game version doesn't match the server. Please update.")
		return
	_leave(peer)
	var c := code.strip_edges().to_upper()
	var r: Room = rooms.get(c, null)
	if r == null:
		_error(peer, "No game found with code %s." % c)
		return
	if r.phase != Phase.LOBBY:
		_error(peer, "That game has already started.")
		return
	if r.peers.size() >= GameState.MAX_PLAYERS:
		_error(peer, "That game is full.")
		return
	r.peers.append(peer)
	r.names[peer] = _clean_name(player_name)
	r.num_players = maxi(r.num_players, r.peers.size())
	r.idle = 0.0
	peer_room[peer] = c
	print("[%s] %s (peer %d) joined room %s" % [_now(), r.names[peer], peer, c])
	_broadcast_room(r)


func leave_room(peer: int) -> void:
	_leave(peer)


func _leave(peer: int) -> void:
	var r := _room_of(peer)
	peer_room.erase(peer)
	if r == null:
		return
	var was_name: String = r.names.get(peer, "?")
	r.peers.erase(peer)
	r.names.erase(peer)
	r.inputs.erase(peer)
	if r.phase != Phase.LOBBY:
		var slot := r.slot_peers.find(peer)
		if slot >= 0:
			r.slot_peers[slot] = -1
			if r.state != null:
				r.state.make_ai(slot)
	if r.peers.is_empty():
		rooms.erase(r.code)
		print("[%s] room %s closed (empty)" % [_now(), r.code])
		return
	if r.host == peer:
		r.host = r.peers[0]
	print("[%s] %s left room %s" % [_now(), was_name, r.code])
	_broadcast_room(r)


func set_options(peer: int, map_name: String, map_json: String, mode: int, num_players: int) -> void:
	var r := _room_of(peer)
	if r == null or r.host != peer or r.phase != Phase.LOBBY:
		return
	if not map_json.is_empty():
		if not _valid_map(map_json):
			_error(peer, "That map couldn't be loaded.")
			return
		r.map_json = map_json
		r.map_name = map_name.left(64)
	r.mode = clampi(mode, 0, 1)
	r.num_players = clampi(maxi(num_players, r.peers.size()), 2, GameState.MAX_PLAYERS)
	r.idle = 0.0
	_broadcast_room(r)


func start_game(peer: int) -> void:
	var r := _room_of(peer)
	if r == null or r.host != peer or r.phase != Phase.LOBBY:
		return
	_start(r)


func play_again(peer: int, map_name: String, map_json: String, mode: int) -> void:
	var r := _room_of(peer)
	if r == null or r.host != peer or r.phase != Phase.OVER:
		return
	if not map_json.is_empty():
		if not _valid_map(map_json):
			_error(peer, "That map couldn't be loaded.")
			return
		r.map_json = map_json
		r.map_name = map_name.left(64)
	r.mode = clampi(mode, 0, 1)
	_start(r)


func _start(r: Room) -> void:
	r.num_players = clampi(maxi(r.num_players, r.peers.size()), 2, GameState.MAX_PLAYERS)
	r.state = GameState.new(r.num_players, r.map_json, r.mode)
	r.slot_peers.clear()
	var names: Array = []
	for slot in range(r.num_players):
		var pid := r.peers[slot] if slot < r.peers.size() else -1
		r.slot_peers.append(pid)
		names.append(r.names.get(pid, "") if pid >= 0 else "")
		if pid >= 0:
			r.state.spawn_player(slot, slot)
	r.phase = Phase.PLAYING
	r.tick = 0
	r.idle = 0.0
	r.inputs.clear()
	var cfg := {
		"map": r.map_name,
		"map_json": r.map_json,
		"mode": r.mode,
		"num_players": r.num_players,
		"names": names,
		"your_slot": -1,
	}
	for p in r.peers:
		cfg["your_slot"] = r.slot_peers.find(p)
		Net.s_game_start.rpc_id(p, cfg)
	print("[%s] room %s started: %s, %d players (%d human)" % [_now(), r.code, r.map_name, r.num_players, r.peers.size()])
	_broadcast_room(r)


# ───────────────────────────── gameplay ─────────────────────────────

func input(peer: int, throttle: float, buttons: int) -> void:
	var r := _room_of(peer)
	if r == null or r.phase != Phase.PLAYING:
		return
	var inp: Types.PlayerInput = r.inputs.get(peer, null)
	if inp == null:
		inp = Types.PlayerInput.new()
		r.inputs[peer] = inp
	inp.throttle = clampf(throttle, -1.0, 1.0) if is_finite(throttle) else 0.0
	inp.flip_held = (buttons & 1) != 0
	inp.uncouple_held = (buttons & 2) != 0
	inp.horn_held = (buttons & 4) != 0


func _physics_process(dt: float) -> void:
	var closed: Array[Room] = []
	for r: Room in rooms.values():
		if r.phase == Phase.PLAYING:
			_tick(r)
		else:
			r.idle += dt
			if r.idle > IDLE_TIMEOUT:
				closed.append(r)
	for r in closed:
		for p in r.peers:
			_error(p, "The game was closed after an hour of inactivity.")
			peer_room.erase(p)
		rooms.erase(r.code)
		print("[%s] room %s closed (idle)" % [_now(), r.code])

	if OS.get_environment("SHUNT_STATS") != "":
		_stats_timer += dt
		if _stats_timer > 5.0:
			_stats_timer = 0.0
			print("rooms=%d peers=%d physics=%.2fms" % [rooms.size(), peer_room.size(),
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0])


func _tick(r: Room) -> void:
	var inputs: Array = []
	for slot in range(r.num_players):
		var pid := r.slot_peers[slot]
		inputs.append(r.inputs.get(pid, null) if pid >= 0 else null)

	var events := StreamPeerBuffer.new()
	var step := 1.0 / float(TICK_RATE)
	for _i in range(timescale):
		r.state.update(step, inputs)
		NetSnapshot.encode_events(r.state, events)
		if _end_after > 0.0 and r.state.elapsed >= _end_after:
			r.state.game_over = true   # debug: SHUNT_SERVER_ENDAFTER
		if r.state.game_over:
			break
	r.tick += 1

	if events.data_array.size() > 0:
		var data := events.data_array
		for p in r.peers:
			Net.s_events.rpc_id(p, data)

	var final := r.state.game_over
	if r.tick % SNAPSHOT_EVERY == 0 or final:
		var snap := NetSnapshot.encode(r.state, r.tick)
		for p in r.peers:
			Net.s_snapshot.rpc_id(p, snap)

	if final:
		r.phase = Phase.OVER
		r.idle = 0.0
		print("[%s] room %s finished after %.0fs" % [_now(), r.code, r.state.elapsed])
		_broadcast_room(r)
