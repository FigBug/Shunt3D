class_name GameTypes
extends RefCounted
## Shared data types for the simulation: players, cars, AI brains.

enum CarColour { RED, BLUE, GREEN, YELLOW, COUNT }
enum GameMode { CLASSIC, RANDOM }

## Throttle top speed; also normalises engine speed for audio.
const ENGINE_TOP_SPEED := 6.0

const SLOT_COLOURS: Array[Color] = [
	Color8(255, 140, 0),    # orange
	Color8(180, 50, 200),   # purple
	Color8(0, 200, 200),    # cyan
	Color8(215, 215, 215),  # silver
]

const CAR_COLOURS: Array[Color] = [
	Color8(220, 60, 60),
	Color8(60, 100, 220),
	Color8(50, 180, 70),
	Color8(220, 200, 50),
]

const CAR_COLOUR_NAMES: Array[String] = ["Red", "Blue", "Green", "Yellow"]


static func car_colour(c: int) -> Color:
	if c >= 0 and c < CAR_COLOURS.size():
		return CAR_COLOURS[c]
	return Color.GRAY


class Car:
	var id: int = 0
	var colour: int = CarColour.RED
	var pos: TrackPos = TrackPos.new()
	var dir: int = 1
	var free: bool = true
	var body_id: int = -1


class AiBrain:
	enum State { IDLE, SEEKING_CAR, RETURNING_HOME, LEAVING_DROP_OFF, WANDERING }
	var state: int = State.IDLE
	var target_car_id: int = -1
	var target_pos: TrackPos = TrackPos.new()
	var think_timer: float = 0.0
	var switch_cooldown: float = 0.0
	var last_pos: Vector2 = Vector2.ZERO
	var stuck_count: int = 0
	var path: Array[int] = []
	var path_dir: int = 1
	var last_seg: int = -1
	var waiting: bool = false
	var wait_count: int = 0
	var backoff_timer: float = 0.0
	var backoff_dir: int = 0
	var best_dist_to_target: float = 1.0e9
	var no_progress: int = 0
	var jam_count: int = 0      # consecutive jams without progress (see _ai_update)
	var dir_sign: int = 0
	var dir_timer: float = 0.0
	var want_boost: bool = false


## Per-frame input for a human-driven engine.
class PlayerInput:
	var throttle: float = 0.0       # -1..1
	var flip_held: bool = false     # throw the lined-up switch
	var uncouple_held: bool = false
	var horn_held: bool = false


class Player:
	var controller_index: int = -1  # -1 = AI
	var slot: int = 0
	var colour: Color = Color.WHITE

	var pos: TrackPos = TrackPos.new()
	var dir: int = 1
	var body_id: int = -1
	var prev_segment: int = -1
	var speed: float = 0.0

	var front_cars: Array[int] = []
	var rear_cars: Array[int] = []
	var score: int = 0
	var delivery_streak: int = 0
	var delivery_timer: float = 0.0
	var carry_colour: int = CarColour.RED
	var has_colour_lock: bool = false

	var prev_toggle: bool = false
	var prev_uncouple: bool = false
	var horn_held: bool = false
	var recouple_lock: bool = false
	var recouple_lock_dist: float = 0.0
	var collision_cooldown: float = 0.0
	var ram_cooldown: float = 0.0

	var ring_switch: int = -1
	var ring_flippable: bool = false

	var boost: float = 1.0
	var boosting: bool = false

	var ai: AiBrain = null

	func total_cars() -> int:
		return front_cars.size() + rear_cars.size()

	func is_ai() -> bool:
		return ai != null
