class_name NetClient
extends Node
## Client side of an online game: sends the local player's input to the
## server and drives the GameWorld's state from interpolated snapshots.
## Runs before GameWorld each frame (process_priority) so the world renders
## the state written here.

const INTERP_DELAY := 0.1     # seconds behind the newest snapshot
const SEND_RATE := 30.0       # input packets per second
const MAX_BUFFER := 16

var world: GameWorld
var input_manager: InputManager
var my_slot: int = -1

var _snaps: Array[NetSnapshot.Snap] = []
var _cars_by_id: Dictionary = {}
var _send_acc: float = 0.0
var _held_buttons: int = 0
var _last_throttle: float = 0.0
var _pending_sounds: Array[GameState.SoundEvent] = []
var _pending_deliveries: Array[GameState.DeliveryEvent] = []
var _last_snapshot_at: float = 0.0


func setup(w: GameWorld, slot: int, im: InputManager) -> void:
	world = w
	my_slot = slot
	input_manager = im
	process_priority = -10
	Net.snapshot_received.connect(_on_snapshot)
	Net.events_received.connect(_on_events)


func _exit_tree() -> void:
	if Net.snapshot_received.is_connected(_on_snapshot):
		Net.snapshot_received.disconnect(_on_snapshot)
	if Net.events_received.is_connected(_on_events):
		Net.events_received.disconnect(_on_events)


func _on_snapshot(data: PackedByteArray) -> void:
	var s := NetSnapshot.decode(data)
	if s == null:
		return
	if not _snaps.is_empty() and s.tick <= _snaps[-1].tick:
		return   # stale
	s.recv_time = _now()
	_snaps.append(s)
	_last_snapshot_at = s.recv_time
	while _snaps.size() > MAX_BUFFER:
		_snaps.pop_front()


func _on_events(data: PackedByteArray) -> void:
	var r := NetSnapshot.decode_events(data)
	_pending_sounds.append_array(r[0])
	_pending_deliveries.append_array(r[1])


func _now() -> float:
	return float(Time.get_ticks_usec()) / 1.0e6


## Seconds since the last snapshot arrived (for a "connection lost" hint).
func silence() -> float:
	return _now() - _last_snapshot_at if _last_snapshot_at > 0.0 else 0.0


func _process(dt: float) -> void:
	if world == null or world.state == null:
		return

	# ── input: sample every frame, OR the buttons so short taps register.
	if my_slot >= 0 and not world.state.game_over:
		var inp := input_manager.sample(0)
		_last_throttle = inp.throttle
		if inp.flip_held:
			_held_buttons |= 1
		if inp.uncouple_held:
			_held_buttons |= 2
		if inp.horn_held:
			_held_buttons |= 4
		_send_acc += dt
		if _send_acc >= 1.0 / SEND_RATE:
			_send_acc = 0.0
			var buttons := _held_buttons
			# Keep a button reported while it's physically down; the OR only
			# extends presses that started and ended inside one interval.
			_held_buttons = 0
			if inp.flip_held:
				_held_buttons |= 1
			if inp.uncouple_held:
				_held_buttons |= 2
			if inp.horn_held:
				_held_buttons |= 4
			if Net.online:
				Net.send_input(_last_throttle, buttons)

	# ── interpolation
	if _snaps.is_empty():
		return
	var render_t := _now() - INTERP_DELAY
	var a: NetSnapshot.Snap = null
	var b: NetSnapshot.Snap = _snaps[-1]
	var alpha := 1.0
	if render_t <= _snaps[0].recv_time:
		b = _snaps[0]            # not enough history yet: hold the oldest sample
	else:
		for i in range(_snaps.size() - 1):
			if _snaps[i].recv_time <= render_t and render_t < _snaps[i + 1].recv_time:
				a = _snaps[i]
				b = _snaps[i + 1]
				var span := b.recv_time - a.recv_time
				alpha = clampf((render_t - a.recv_time) / span, 0.0, 1.0) if span > 1.0e-4 else 1.0
				break
		# No bracket: we've run past the newest sample (stall); hold it.
	NetSnapshot.apply(world.state, a, b, alpha, _cars_by_id)
	world.remote_switch_ok = b.switches_ok
	# Drop samples older than the one we're interpolating from.
	while _snaps.size() > 2 and _snaps[1].recv_time <= render_t:
		_snaps.pop_front()

	# ── events for the world to play this frame (it clears them afterwards).
	world.state.sound_events = _pending_sounds
	world.state.delivery_events = _pending_deliveries
	_pending_sounds = []
	_pending_deliveries = []
