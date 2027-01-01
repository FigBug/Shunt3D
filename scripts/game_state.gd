class_name GameState
extends RefCounted
## The whole simulation: track, physics, players (human + AI), cars, scoring.
## A faithful port of the original Shunt's GameState.cpp. Rendering, audio and
## input live elsewhere; this class only exposes state and raises events.

const Types := preload("res://scripts/game_types.gd")

enum SoundType { HORN, COUPLE, UNCOUPLE, COLLISION, SCORE, POINTS }


class SoundEvent:
	var type: int
	var world_pos: Vector2

	func _init(t: int, w: Vector2) -> void:
		type = t
		world_pos = w


## A car was delivered: for the view to play a celebration at the drop-off.
class DeliveryEvent:
	var player_slot: int
	var world_pos: Vector2
	var count: int
	var points: int

	func _init(s: int, w: Vector2, c: int, p: int) -> void:
		player_slot = s
		world_pos = w
		count = c
		points = p


const MAX_PLAYERS := 4
const TRAIN_SPEED := Types.ENGINE_TOP_SPEED
const CAR_SPACING := 1.6
const VEHICLE_HALF_LEN := 0.8
const ENGINE_MASS := 3.0
const CAR_MASS := 1.0
const CAR_FRICTION := 2.0
const ENGINE_FORCE := 24.0
const COAST_FORCE := 6.0
const BRAKE_FORCE := 36.0
const COUPLE_DISTANCE := 0.3
const SCORE_DISTANCE := 2.5
const DELIVERY_STREAK_WINDOW := 1.5
const MAX_CONSIST := 100
const RAM_BREAK_SPEED := 4.0
const RAM_COOLDOWN := 1.0
const RANDOM_ACTIVE_DROP_OFFS := 2
const DROP_OFF_SHUFFLE_PERIOD := 30.0
const INITIAL_CARS := 20
const BACKOFF_SPEED := 0.35
const BOOST_FILL_TIME := 25.0
const BOOST_EMPTY_TIME := 2.5
const BOOST_SPEED_MULT := 1.5
const BOOST_TRIGGER_LEVEL := 0.25
const AI_BOOST_EASE_DIST := 10.0
const COLLISION_SPEED := 2.5

const WIND_CHANGE_INTERVAL := 18.0
const WIND_LERP_SPEED := 0.12
const WIND_MIN_STRENGTH := 0.30
const WIND_ANGLE_CHANGE_MAX := 0.70
const WIND_STRENGTH_CHANGE_MAX := 0.40

var track: TrackGraph = TrackGraph.new()
var physics: PhysicsEngine = PhysicsEngine.new()
var players: Array[Types.Player] = []
var cars: Array[Types.Car] = []
var sound_events: Array[SoundEvent] = []
var delivery_events: Array[DeliveryEvent] = []
var game_over: bool = false
var mode: int = Types.GameMode.CLASSIC
var elapsed: float = 0.0

var wind: Vector2 = Vector2.ZERO
var _target_wind: Vector2 = Vector2.ZERO
var _wind_change_timer: float = 0.0
var _drop_off_shuffle_timer: float = 0.0
var _spawn_drop_off_order: Array[int] = []
var _next_car_id: int = 0
var _rng := RandomNumberGenerator.new()


func _init(num_players: int, map_json: String, game_mode: int = Types.GameMode.CLASSIC) -> void:
	_rng.randomize()
	mode = game_mode

	var loaded := false
	if not map_json.is_empty():
		loaded = track.load_from_json(map_json, 0.04)
	if not loaded:
		track.build_default_yard()

	var num_dz := track.drop_offs.size()
	for i in range(num_dz):
		_spawn_drop_off_order.append(i)
	for i in range(num_dz - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := _spawn_drop_off_order[i]
		_spawn_drop_off_order[i] = _spawn_drop_off_order[j]
		_spawn_drop_off_order[j] = tmp

	if mode == Types.GameMode.RANDOM:
		_shuffle_drop_offs()

	for i in range(num_players):
		spawn_ai(i)

	_place_initial_cars()

	var a := _rng.randf() * TAU
	var s := WIND_MIN_STRENGTH + _rng.randf() * (1.0 - WIND_MIN_STRENGTH)
	wind = Vector2(cos(a) * s, sin(a) * s)
	_target_wind = wind
	_wind_change_timer = WIND_CHANGE_INTERVAL


# ───────────────────────────── drop-offs ─────────────────────────────

func _shuffle_drop_offs() -> void:
	var zones := track.drop_offs
	var n := zones.size()
	_drop_off_shuffle_timer = DROP_OFF_SHUFFLE_PERIOD + (_rng.randf() - 0.5) * 0.4 * DROP_OFF_SHUFFLE_PERIOD
	if n == 0:
		return
	for z in zones:
		z.active = false
	var order: Array[int] = []
	for i in range(n):
		order.append(i)
	order.shuffle()
	var colours: Array[int] = []
	for i in range(Types.CarColour.COUNT):
		colours.append(i)
	colours.shuffle()
	var live := mini(RANDOM_ACTIVE_DROP_OFFS, n)
	for i in range(live):
		var z := zones[order[i]]
		z.active = true
		z.colour_index = colours[i % colours.size()]


func colour_has_active_drop_off(colour_index: int) -> bool:
	for dz in track.drop_offs:
		if dz.active and dz.colour_index == colour_index:
			return true
	return false


func _spawn_pos_near_drop_off(drop_off_index: int) -> Array:
	# returns [TrackPos, dir]
	if drop_off_index >= track.drop_offs.size():
		return [TrackPos.new(0, 5.0), 1]
	var dz_node := track.drop_offs[drop_off_index].node
	for i in range(track.num_segments()):
		var seg := track.get_segment(i)
		if seg.node_a == dz_node:
			return [TrackPos.new(i, minf(3.0, seg.length * 0.3)), 1]
		if seg.node_b == dz_node:
			return [TrackPos.new(i, seg.length - minf(3.0, seg.length * 0.3)), -1]
	return [TrackPos.new(0, 5.0), 1]


# ───────────────────────────── players ─────────────────────────────

func spawn_player(controller_index: int, slot: int) -> void:
	for existing in players:
		if existing.slot == slot:
			existing.controller_index = controller_index
			existing.ai = null
			return
	var p := _make_player(slot)
	p.controller_index = controller_index
	players.append(p)


func spawn_ai(slot: int) -> void:
	var p := _make_player(slot)
	p.controller_index = -1
	p.ai = Types.AiBrain.new()
	players.append(p)


## Hand a human's engine to the AI mid-game (online player disconnected).
func make_ai(slot: int) -> void:
	for p in players:
		if p.slot == slot and p.ai == null:
			p.controller_index = -1
			p.ai = Types.AiBrain.new()
			p.horn_held = false
			return


func _make_player(slot: int) -> Types.Player:
	var dz_idx := _spawn_drop_off_order[slot] if slot < _spawn_drop_off_order.size() else slot
	var spawn := _spawn_pos_near_drop_off(dz_idx)
	var p := Types.Player.new()
	p.slot = slot
	p.colour = Types.SLOT_COLOURS[slot % Types.SLOT_COLOURS.size()]
	p.pos = spawn[0]
	p.dir = spawn[1]
	p.body_id = physics.add_body(p.pos.segment, p.pos.distance, p.dir, ENGINE_MASS, 0.0, true)
	return p


# ───────────────────────────── cars ─────────────────────────────

func _distance_to_switch(start: TrackPos, dir: int, limit: float) -> float:
	var seg := start.segment
	var d := dir
	var pos_dist := start.distance
	var dist := 0.0
	for _steps in range(30):
		var s := track.get_segment(seg)
		var node_ahead := s.node_b if d > 0 else s.node_a
		dist += (s.length - pos_dist) if d > 0 else pos_dist
		if dist > limit:
			return limit
		if track.find_switch(node_ahead) != null:
			return dist
		var next := track.route_through(seg, node_ahead)
		if next < 0:
			return limit
		var ns := track.get_segment(next)
		d = 1 if ns.node_a == node_ahead else -1
		pos_dist = 0.0 if d > 0 else ns.length
		seg = next
	return limit


func _place_cars_from_spawns() -> void:
	var car_len := CAR_SPACING
	var switch_clearance := 2.0 * car_len
	var valid_spawns: Array[TrackPos] = []
	for sp in track.spawns:
		var tp := track.nearest_track_pos(sp.pos)
		var near_switch := _distance_to_switch(tp, 1, switch_clearance) < switch_clearance \
			or _distance_to_switch(tp, -1, switch_clearance) < switch_clearance
		if not near_switch:
			valid_spawns.append(tp)
	if valid_spawns.is_empty():
		return
	var total := maxi(0, track.car_count)
	if total == 0:
		return

	var pool: Array[int] = []
	for i in range(total):
		pool.append(i % Types.CarColour.COUNT)
	pool.shuffle()

	var occupied: Array[Vector2] = []
	for i in range(total):
		var base := valid_spawns[_rng.randi_range(0, valid_spawns.size() - 1)]
		var slot: TrackPos = null
		for step in range(40):
			if slot != null:
				break
			var dirs_to_try := 1 if step == 0 else 2
			for k in range(dirs_to_try):
				var dir := 1 if k == 0 else -1
				var cand := track.advance(base, dir, float(step) * car_len)
				var w := track.world_pos(cand.pos)
				var is_free := true
				for o in occupied:
					if o.distance_to(w) < car_len * 0.9:
						is_free = false
						break
				if is_free:
					slot = cand.pos
					break
		if slot == null:
			continue
		occupied.append(track.world_pos(slot))
		_add_car(pool[i], slot)


func _add_car(colour: int, pos: TrackPos) -> void:
	var car := Types.Car.new()
	car.id = _next_car_id
	_next_car_id += 1
	car.colour = colour
	car.pos = pos
	car.dir = 1
	car.free = true
	car.body_id = physics.add_body(pos.segment, pos.distance, 1, CAR_MASS, CAR_FRICTION)
	cars.append(car)


func _place_initial_cars() -> void:
	if not track.spawns.is_empty():
		_place_cars_from_spawns()
		return

	# Fallback: fill dead-end spurs off switches' reverse legs.
	var spurs: Array = []   # [segment, length, buffer_dist]
	for sw in track.switches:
		var seg := sw.reverse_segment
		var s := track.get_segment(seg)
		for endpoint in [s.node_a, s.node_b]:
			if track.node_degree(endpoint) == 1:
				var buffer_dist := s.length if endpoint == s.node_b else 0.0
				spurs.append([seg, s.length, buffer_dist])
				break
	var usable: Array = []
	for sp in spurs:
		if sp[1] >= 3.0:
			usable.append(sp)
	if usable.is_empty():
		return

	var colours: Array[int] = []
	for i in range(INITIAL_CARS):
		colours.append(i % Types.CarColour.COUNT)
	colours.shuffle()

	var place_spacing := 1.8
	var max_per_spur: Array[int] = []
	var total_capacity := 0
	for sp in usable:
		var m := maxi(0, int((sp[1] - place_spacing) / place_spacing))
		max_per_spur.append(m)
		total_capacity += m
	var cars_per_spur: Array[int] = []
	cars_per_spur.resize(usable.size())
	cars_per_spur.fill(0)
	for i in range(mini(INITIAL_CARS, total_capacity)):
		for _attempt in range(100):
			var si := _rng.randi_range(0, usable.size() - 1)
			if cars_per_spur[si] < max_per_spur[si]:
				cars_per_spur[si] += 1
				break
	var colour_idx := 0
	for si in range(usable.size()):
		var sp: Array = usable[si]
		var buffer_at_end: bool = sp[2] > sp[1] * 0.5
		for ci in range(cars_per_spur[si]):
			var dist: float
			if buffer_at_end:
				dist = sp[1] - float(ci + 1) * place_spacing
			else:
				dist = float(ci + 1) * place_spacing
			if dist < place_spacing or dist > sp[1] - place_spacing:
				continue
			if colour_idx >= colours.size():
				break
			_add_car(colours[colour_idx], TrackPos.new(sp[0], dist))
			colour_idx += 1


func find_car(id: int) -> Types.Car:
	for c in cars:
		if c.id == id:
			return c
	return null


# ───────────────────────────── main update ─────────────────────────────

## inputs: Array indexed by player slot of Types.PlayerInput (or null for AI).
func update(dt: float, inputs: Array) -> void:
	sound_events.clear()
	delivery_events.clear()
	if game_over or dt <= 0.0:
		return
	dt = minf(dt, 0.1)
	elapsed += dt

	for sw in track.switches:
		sw.cooldown = maxf(0.0, sw.cooldown - dt)

	if mode == Types.GameMode.RANDOM:
		_drop_off_shuffle_timer -= dt
		if _drop_off_shuffle_timer <= 0.0:
			_shuffle_drop_offs()

	_update_switch_targets()

	for p in players:
		var speed := 0.0
		var flip_edge := false
		var uncouple_edge := false
		p.horn_held = false

		if p.ai != null:
			speed = _ai_update(p, dt)
		elif p.controller_index >= 0:
			var inp: Types.PlayerInput = null
			if p.slot < inputs.size():
				inp = inputs[p.slot]
			if inp != null:
				var throttle := inp.throttle
				if absf(throttle) < 0.05:
					throttle = 0.0
				speed = throttle * TRAIN_SPEED
				flip_edge = inp.flip_held and not p.prev_toggle
				uncouple_edge = inp.uncouple_held and not p.prev_uncouple
				p.prev_toggle = inp.flip_held
				p.prev_uncouple = inp.uncouple_held
				p.horn_held = inp.horn_held

		var want_boost: bool
		if p.ai != null:
			var brain := p.ai
			var worth := _ai_wants_boost(p)
			if worth and p.boost >= 1.0:
				brain.want_boost = true
			if not worth or p.boost <= 0.0:
				brain.want_boost = false
			want_boost = brain.want_boost and absf(speed) > 0.1
		else:
			want_boost = p.horn_held

		var boosting := want_boost and ((p.boost > 0.0) if p.boosting else (p.boost >= BOOST_TRIGGER_LEVEL))
		if boosting:
			p.boost = maxf(0.0, p.boost - dt / BOOST_EMPTY_TIME)
		else:
			p.boost = minf(1.0, p.boost + dt / BOOST_FILL_TIME)
		p.boosting = boosting
		if boosting:
			speed *= BOOST_SPEED_MULT
		p.horn_held = boosting

		var actual_speed := speed
		var b := physics.find_body(p.body_id)
		if b != null:
			b.mass = ENGINE_MASS + float(p.total_cars()) * CAR_MASS
			b.radius_fwd = VEHICLE_HALF_LEN + float(p.front_cars.size()) * CAR_SPACING
			b.radius_back = VEHICLE_HALF_LEN + float(p.rear_cars.size()) * CAR_SPACING
			var cur := b.speed
			var reversing := speed != 0.0 and cur != 0.0 and ((speed > 0.0) != (cur > 0.0))
			var easing_down := not reversing and absf(cur) > absf(speed) + 1.0e-4
			var force := BRAKE_FORCE if reversing else (COAST_FORCE if easing_down else ENGINE_FORCE)
			var max_dv := force / b.mass * dt
			b.speed = cur + clampf(speed - cur, -max_dv, max_dv)
			actual_speed = b.speed

		_handle_actions(p, actual_speed, flip_edge, uncouple_edge)

	physics.step(track, dt)

	for p in players:
		p.collision_cooldown = maxf(0.0, p.collision_cooldown - dt)
		p.ram_cooldown = maxf(0.0, p.ram_cooldown - dt)

	for ct in physics.contacts:
		if ct.speed <= COLLISION_SPEED:
			continue
		var cw := track.world_pos_sd(ct.segment, ct.distance)
		var nearest: Types.Player = null
		var best := 1.0e9
		for p in players:
			var d := track.world_pos(p.pos).distance_to(cw)
			if d < best:
				best = d
				nearest = p
		if nearest != null and nearest.collision_cooldown <= 0.0:
			sound_events.append(SoundEvent.new(SoundType.COLLISION, cw))
			nearest.collision_cooldown = 2.0

	# Read positions back from the physics bodies.
	for p in players:
		var b := physics.find_body(p.body_id)
		if b == null:
			continue
		p.pos = TrackPos.new(b.segment, b.distance)
		p.dir = b.dir
		p.speed = b.speed

		if p.prev_segment >= 0 and p.prev_segment != p.pos.segment:
			for sw in track.switches:
				if p.pos.segment == sw.stem_segment \
					and (p.prev_segment == sw.normal_segment or p.prev_segment == sw.reverse_segment):
					var aligned := p.prev_segment == sw.reverse_segment
					if sw.reversed != aligned:
						sw.reversed = aligned
						sound_events.append(SoundEvent.new(SoundType.POINTS, track.get_node(sw.node)))
		p.prev_segment = p.pos.segment

		if p.recouple_lock:
			p.recouple_lock_dist += b.moved
			if p.recouple_lock_dist > CAR_SPACING * 2.0:
				p.recouple_lock = false

	for c in cars:
		if not c.free:
			continue
		var b := physics.find_body(c.body_id)
		if b != null:
			c.pos = TrackPos.new(b.segment, b.distance)
			c.dir = b.dir

	# Ram-stealing
	for ct in physics.contacts:
		if ct.speed < RAM_BREAK_SPEED:
			continue
		var a := _player_for_body(ct.body_a)
		var bb := _player_for_body(ct.body_b)
		if a == null or bb == null:
			continue
		var hit := Vector2(ct.px, ct.py)
		_try_ram_break(a, hit)
		_try_ram_break(bb, hit)

	for p in players:
		if p.delivery_timer > 0.0:
			p.delivery_timer -= dt
			if p.delivery_timer <= 0.0:
				p.delivery_streak = 0
		_check_coupling(p)
		_check_scoring(p)

	_update_wind(dt)


# ───────────────────────────── actions ─────────────────────────────

func _handle_actions(p: Types.Player, engine_speed: float, flip: bool, uncouple: bool) -> void:
	if flip and p.ring_switch >= 0 and p.ring_flippable:
		_flip_switch(p.ring_switch)
	if uncouple and p.total_cars() > 0:
		_decouple_all(p, engine_speed)


func _decouple_all(p: Types.Player, engine_speed: float) -> void:
	if p.total_cars() == 0:
		return
	_drop_list(p, p.front_cars, p.dir, engine_speed)
	_drop_list(p, p.rear_cars, -p.dir, -engine_speed)
	sound_events.append(SoundEvent.new(SoundType.UNCOUPLE, track.world_pos(p.pos)))
	p.has_colour_lock = false
	p.recouple_lock = true
	p.recouple_lock_dist = 0.0


func _drop_list(p: Types.Player, list: Array[int], drop_dir: int, car_speed: float) -> void:
	for i in range(list.size()):
		var offset := float(i + 1) * CAR_SPACING
		var drop := track.advance(p.pos, drop_dir, offset)
		var c := find_car(list[i])
		if c == null:
			continue
		c.free = true
		c.pos = drop.pos
		c.dir = drop.dir
		c.body_id = physics.add_body(drop.pos.segment, drop.pos.distance, drop.dir, CAR_MASS, CAR_FRICTION)
		physics.find_body(c.body_id).speed = car_speed
	list.clear()


func _player_for_body(body_id: int) -> Types.Player:
	if body_id < 0:
		return null
	for p in players:
		if p.body_id == body_id:
			return p
	return null


func _try_ram_break(victim: Types.Player, hit: Vector2) -> void:
	if victim.ram_cooldown > 0.0:
		return
	if victim.total_cars() == 0:
		return
	var front_edge := track.world_pos(track.advance(victim.pos, victim.dir, float(victim.front_cars.size()) * CAR_SPACING).pos)
	var rear_edge := track.world_pos(track.advance(victim.pos, -victim.dir, float(victim.rear_cars.size()) * CAR_SPACING).pos)
	var front := hit.distance_to(front_edge) < hit.distance_to(rear_edge)
	var list := victim.front_cars if front else victim.rear_cars
	if list.is_empty():
		return
	victim.ram_cooldown = RAM_COOLDOWN
	_decouple_all(victim, victim.speed)


func _check_coupling(p: Types.Player) -> void:
	if p.total_cars() >= MAX_CONSIST:
		return
	if p.recouple_lock:
		return
	var front_slot := track.advance(p.pos, p.dir, float(p.front_cars.size() + 1) * CAR_SPACING).pos
	var rear_slot := track.advance(p.pos, -p.dir, float(p.rear_cars.size() + 1) * CAR_SPACING).pos

	for c in cars:
		if not c.free:
			continue
		if p.has_colour_lock and c.colour != p.carry_colour:
			continue
		var car_world := track.world_pos(c.pos)
		var df := track.world_pos(front_slot).distance_to(car_world) if c.pos.segment == front_slot.segment else 1.0e9
		var dr := track.world_pos(rear_slot).distance_to(car_world) if c.pos.segment == rear_slot.segment else 1.0e9
		if df < COUPLE_DISTANCE or dr < COUPLE_DISTANCE:
			if not p.has_colour_lock:
				p.carry_colour = c.colour
				p.has_colour_lock = true
			c.free = false
			physics.remove_body(c.body_id)
			c.body_id = -1
			if df <= dr:
				p.front_cars.append(c.id)
			else:
				p.rear_cars.append(c.id)
			sound_events.append(SoundEvent.new(SoundType.COUPLE, car_world))
			front_slot = track.advance(p.pos, p.dir, float(p.front_cars.size() + 1) * CAR_SPACING).pos
			rear_slot = track.advance(p.pos, -p.dir, float(p.rear_cars.size() + 1) * CAR_SPACING).pos
			if p.total_cars() >= MAX_CONSIST:
				return


func _check_scoring(p: Types.Player) -> void:
	if p.total_cars() == 0:
		return
	for dz in track.drop_offs:
		if not dz.active:
			continue
		if p.carry_colour != dz.colour_index:
			continue
		var loco_seg := track.get_segment(p.pos.segment)
		if loco_seg.node_a != dz.node and loco_seg.node_b != dz.node:
			continue
		var dz_pos := track.get_node(dz.node)
		var loco_pos := track.world_pos(p.pos)
		if loco_pos.distance_to(dz_pos) >= SCORE_DISTANCE:
			continue

		var delivered := p.total_cars()
		for car_id in p.front_cars + p.rear_cars:
			for i in range(cars.size() - 1, -1, -1):
				if cars[i].id == car_id:
					cars.remove_at(i)
		p.front_cars.clear()
		p.rear_cars.clear()

		var first_of_shipment := p.delivery_streak == 0
		var gained := 0
		for i in range(delivered):
			p.delivery_streak += 1
			p.score += p.delivery_streak
			gained += p.delivery_streak
		p.delivery_timer = DELIVERY_STREAK_WINDOW
		if first_of_shipment:
			sound_events.append(SoundEvent.new(SoundType.SCORE, dz_pos))
		delivery_events.append(DeliveryEvent.new(p.slot, dz_pos, delivered, gained))
		p.has_colour_lock = false

		var any_cars_left := false
		for c in cars:
			if c.free:
				any_cars_left = true
				break
		if not any_cars_left:
			for other in players:
				if other.total_cars() > 0:
					any_cars_left = true
					break
		if not any_cars_left:
			game_over = true
		return


func _update_wind(dt: float) -> void:
	_wind_change_timer -= dt
	if _wind_change_timer <= 0.0:
		var cur_angle := atan2(wind.y, wind.x)
		var new_angle := cur_angle + (_rng.randf() - 0.5) * WIND_ANGLE_CHANGE_MAX * 2.0
		var new_str := clampf(wind.length() + (_rng.randf() - 0.5) * WIND_STRENGTH_CHANGE_MAX, WIND_MIN_STRENGTH, 1.0)
		_target_wind = Vector2(cos(new_angle) * new_str, sin(new_angle) * new_str)
		_wind_change_timer = WIND_CHANGE_INTERVAL
	wind += (_target_wind - wind) * (WIND_LERP_SPEED * dt)


# ───────────────────────────── switches ─────────────────────────────

func _train_fouls_switch(p: Types.Player, switch_node: int) -> bool:
	var node_pos := track.get_node(switch_node)
	var occupy_radius := 1.2
	if _near_node(p.pos, switch_node, node_pos, occupy_radius):
		return true
	for i in range(p.front_cars.size()):
		if _near_node(track.advance(p.pos, p.dir, float(i + 1) * CAR_SPACING).pos, switch_node, node_pos, occupy_radius):
			return true
	for i in range(p.rear_cars.size()):
		if _near_node(track.advance(p.pos, -p.dir, float(i + 1) * CAR_SPACING).pos, switch_node, node_pos, occupy_radius):
			return true
	return false


func _near_node(tp: TrackPos, node: int, node_pos: Vector2, radius: float) -> bool:
	var seg := track.get_segment(tp.segment)
	if seg.node_a != node and seg.node_b != node:
		return false
	return track.world_pos(tp).distance_to(node_pos) < radius


func is_switch_occupied(switch_node: int) -> bool:
	if track.find_switch(switch_node) == null:
		return false
	for p in players:
		if _train_fouls_switch(p, switch_node):
			return true
	var node_pos := track.get_node(switch_node)
	for c in cars:
		if not c.free:
			continue
		if _near_node(c.pos, switch_node, node_pos, 1.2):
			return true
	return false


func can_toggle_switch(switch_node: int) -> bool:
	var sw := track.find_switch(switch_node)
	if sw == null:
		return false
	return sw.cooldown <= 0.0 and not is_switch_occupied(switch_node)


## Returns [node, dist] of the next switch in this train's direction of travel.
func _next_switch_in_travel(p: Types.Player) -> Array:
	var travel_dir := -p.dir if p.speed < 0.0 else p.dir
	var num_lead := p.front_cars.size() if travel_dir == p.dir else p.rear_cars.size()
	var end_pos := track.advance(p.pos, travel_dir, float(num_lead) * CAR_SPACING)
	var node := track.next_switch_ahead(end_pos.pos, end_pos.dir)
	if node < 0:
		return [-1, 0.0]
	var d := track.world_pos(end_pos.pos).distance_to(track.get_node(node))
	return [node, d]


func _update_switch_targets() -> void:
	var tgt: Array = []
	for p in players:
		tgt.append(_next_switch_in_travel(p))
	for i in range(players.size()):
		var p := players[i]
		p.ring_switch = -1
		p.ring_flippable = false
		var node: int = tgt[i][0]
		if node < 0:
			continue
		var owned := true
		for j in range(players.size()):
			if j == i or tgt[j][0] != node:
				continue
			if tgt[j][1] < tgt[i][1] or (tgt[j][1] == tgt[i][1] and j < i):
				owned = false
				break
		if not owned:
			continue
		p.ring_switch = node
		var sw := track.find_switch(node)
		p.ring_flippable = sw != null and sw.cooldown <= 0.0 and not is_switch_occupied(node)


func _flip_switch(switch_node: int) -> void:
	var sw := track.find_switch(switch_node)
	if sw != null:
		sw.reversed = not sw.reversed
		sw.cooldown = 0.5
		sound_events.append(SoundEvent.new(SoundType.POINTS, track.get_node(sw.node)))


# ───────────────────────────── consist geometry ─────────────────────────────

func car_track_pos(p: Types.Player, front: bool, index: int) -> TrackPos:
	var dist := float(index + 1) * CAR_SPACING
	var walk_dir := p.dir if front else -p.dir
	return track.advance(p.pos, walk_dir, dist).pos


func car_world_pos(p: Types.Player, front: bool, index: int) -> Vector2:
	return track.world_pos(car_track_pos(p, front, index))


func car_angle(p: Types.Player, front: bool, index: int) -> float:
	var dist := float(index + 1) * CAR_SPACING
	var walk_dir := p.dir if front else -p.dir
	var result := track.advance(p.pos, walk_dir, dist)
	return track.track_angle(result.pos, p.dir if front else -p.dir)


func cars_remaining() -> int:
	var n := 0
	for c in cars:
		if c.free:
			n += 1
	for p in players:
		n += p.total_cars()
	return n


# ───────────────────────────── AI ─────────────────────────────

func _other_engine_in_window(seeker: Types.Player, segment: int, lo: float, hi: float) -> bool:
	for other in players:
		if other == seeker:
			continue
		if _in_window(other.pos, segment, lo, hi):
			return true
		for i in range(other.front_cars.size()):
			if _in_window(track.advance(other.pos, other.dir, float(i + 1) * CAR_SPACING).pos, segment, lo, hi):
				return true
		for i in range(other.rear_cars.size()):
			if _in_window(track.advance(other.pos, -other.dir, float(i + 1) * CAR_SPACING).pos, segment, lo, hi):
				return true
	return false


func _in_window(tp: TrackPos, segment: int, lo: float, hi: float) -> bool:
	return tp.segment == segment and tp.distance >= lo and tp.distance <= hi


func _shared_node(seg_a: int, seg_b: int) -> int:
	var a := track.get_segment(seg_a)
	var b := track.get_segment(seg_b)
	if a.node_a == b.node_a or a.node_a == b.node_b:
		return a.node_a
	return a.node_b


func _engine_blocks_target(seeker: Types.Player, target: TrackPos) -> bool:
	if seeker.pos.segment == target.segment:
		var lo := minf(seeker.pos.distance, target.distance)
		var hi := maxf(seeker.pos.distance, target.distance)
		return _other_engine_in_window(seeker, seeker.pos.segment, lo, hi)

	var path := track.find_path(seeker.pos, seeker.dir, target).segments
	if path.is_empty():
		return false

	for i in range(path.size()):
		var seg := path[i]
		var s := track.get_segment(seg)
		var lo: float
		var hi: float
		if i == 0:
			var node := _shared_node(seg, path[1])
			var end_dist := 0.0 if s.node_a == node else s.length
			lo = minf(seeker.pos.distance, end_dist)
			hi = maxf(seeker.pos.distance, end_dist)
		elif i == path.size() - 1:
			var node := _shared_node(seg, path[i - 1])
			var start_dist := 0.0 if s.node_a == node else s.length
			lo = minf(start_dist, target.distance)
			hi = maxf(start_dist, target.distance)
		else:
			lo = 0.0
			hi = s.length
		if _other_engine_in_window(seeker, seg, lo, hi):
			return true
	return false


func _ai_wants_boost(p: Types.Player) -> bool:
	var brain := p.ai
	if brain == null:
		return false
	if brain.state == Types.AiBrain.State.RETURNING_HOME:
		if p.total_cars() == 0:
			return false
	elif brain.state == Types.AiBrain.State.SEEKING_CAR:
		if brain.target_car_id < 0:
			return false
	else:
		return false
	if brain.backoff_timer > 0.0 or brain.waiting:
		return false
	if brain.stuck_count > 0 or brain.no_progress > 0:
		return false
	var dist_to_goal := track.world_pos(p.pos).distance_to(track.world_pos(brain.target_pos))
	if dist_to_goal < AI_BOOST_EASE_DIST:
		return false
	return true


func _ai_wander(p: Types.Player, rethink: bool) -> float:
	var brain := p.ai
	if brain.dir_sign == 0:
		brain.dir_sign = 1 if p.dir >= 0 else -1
	if rethink:
		var cur := track.world_pos(p.pos)
		if brain.last_pos.distance_to(cur) < 0.5:
			brain.dir_sign = -brain.dir_sign
		brain.last_pos = cur
	if brain.switch_cooldown <= 0.0 and p.ring_switch >= 0 and p.ring_flippable:
		if _rng.randf() < 0.5:
			_flip_switch(p.ring_switch)
		brain.switch_cooldown = 0.6
	return float(brain.dir_sign) * TRAIN_SPEED * 0.5


func _ai_update(p: Types.Player, dt: float) -> float:
	var brain := p.ai
	if brain == null:
		return 0.0
	var S := Types.AiBrain.State

	brain.think_timer -= dt
	brain.switch_cooldown -= dt
	brain.dir_timer -= dt
	var rethink := brain.think_timer <= 0.0
	if rethink:
		brain.think_timer = 0.2

	if brain.state == S.IDLE:
		brain.state = S.RETURNING_HOME if p.total_cars() > 0 else S.SEEKING_CAR

	if brain.state == S.SEEKING_CAR and p.total_cars() > 0:
		brain.state = S.RETURNING_HOME
		brain.target_car_id = -1
		brain.path.clear()

	if brain.state == S.LEAVING_DROP_OFF:
		var sw := track.next_switch_ahead(p.pos, p.dir)
		var past_switch := false
		if sw >= 0:
			if track.world_pos(p.pos).distance_to(track.get_node(sw)) < 2.0:
				past_switch = true
		brain.stuck_count += 1
		if past_switch or brain.stuck_count > 30:
			brain.state = S.IDLE
			brain.stuck_count = 0
		return TRAIN_SPEED * 0.7

	if brain.state == S.WANDERING:
		if p.total_cars() > 0:
			brain.state = S.RETURNING_HOME
		else:
			var any_deliverable := false
			for c in cars:
				if c.free and colour_has_active_drop_off(c.colour):
					any_deliverable = true
					break
			if any_deliverable:
				brain.state = S.SEEKING_CAR
				brain.dir_sign = 0
			else:
				return _ai_wander(p, rethink)

	if brain.backoff_timer > 0.0:
		brain.backoff_timer -= dt
		if brain.backoff_timer > 0.0:
			return float(brain.backoff_dir) * TRAIN_SPEED * BACKOFF_SPEED
		brain.path.clear()
		brain.target_car_id = -1
		brain.dir_sign = 0

	if rethink:
		var cur_world := track.world_pos(p.pos)
		if brain.last_pos.distance_to(cur_world) < 0.5:
			brain.stuck_count += 1
		else:
			brain.stuck_count = 0
		brain.last_pos = cur_world

		var dist_to_target := cur_world.distance_to(track.world_pos(brain.target_pos))
		if dist_to_target < brain.best_dist_to_target - 0.5 or dist_to_target > brain.best_dist_to_target + 4.0:
			if brain.best_dist_to_target < 1.0e8 and dist_to_target < brain.best_dist_to_target - 0.5:
				brain.jam_count = 0   # genuine progress toward the goal (not a post-jam rebaseline)
			brain.best_dist_to_target = dist_to_target
			brain.no_progress = 0
		else:
			brain.no_progress += 1

		var nearest_engine := 1.0e9
		for other in players:
			if other != p:
				nearest_engine = minf(nearest_engine, cur_world.distance_to(track.world_pos(other.pos)))

		var jammed := brain.stuck_count > 10 or brain.no_progress > 12
		if jammed:
			var blocked_on_path := _engine_blocks_target(p, brain.target_pos)
			brain.stuck_count = 0
			brain.no_progress = 0
			brain.best_dist_to_target = 1.0e9
			brain.target_car_id = -1
			brain.path.clear()
			brain.jam_count += 1
			# Addition over the original: a shoving match through a chain of
			# loose cars against a distant engine never triggered a back-off, so
			# two AIs could deadlock forever. After repeated jams, yield anyway.
			var persistent := brain.jam_count >= 2
			if nearest_engine < 6.0 or blocked_on_path or persistent:
				brain.backoff_timer = 1.0 + 0.4 * float(p.slot)
				brain.backoff_dir = -brain.dir_sign if brain.dir_sign != 0 else -1
				return float(brain.backoff_dir) * TRAIN_SPEED * BACKOFF_SPEED

	var has_target := false

	if brain.state == S.SEEKING_CAR:
		if rethink and brain.target_car_id >= 0 and _engine_blocks_target(p, brain.target_pos):
			brain.target_car_id = -1
			brain.path.clear()

		if rethink and brain.target_car_id < 0:
			var loco_world := track.world_pos(p.pos)
			var unblocked: Array = []
			var any_car: Array = []
			for c in cars:
				if not c.free:
					continue
				if p.has_colour_lock and c.colour != p.carry_colour:
					continue
				if not colour_has_active_drop_off(c.colour):
					continue
				var d := loco_world.distance_to(track.world_pos(c.pos))
				any_car.append([d, c.id])
				if not _engine_blocks_target(p, c.pos):
					unblocked.append([d, c.id])
			var candidates: Array = unblocked if not unblocked.is_empty() else any_car
			if not candidates.is_empty():
				candidates.sort_custom(func(a, b): return a[0] < b[0])
				var pick := mini(candidates.size() - 1, _rng.randi_range(0, 2))
				brain.target_car_id = candidates[pick][1]

		if brain.target_car_id >= 0:
			var c := find_car(brain.target_car_id)
			if c != null and c.free:
				brain.target_pos = c.pos
				has_target = true
			else:
				brain.target_car_id = -1

		if not has_target:
			brain.state = S.WANDERING
			brain.dir_sign = 0
			return _ai_wander(p, rethink)

	elif brain.state == S.RETURNING_HOME:
		for dz in track.drop_offs:
			if not dz.active:
				continue
			if dz.colour_index == p.carry_colour:
				var dz_node := dz.node
				for si in range(track.num_segments()):
					var seg := track.get_segment(si)
					if seg.node_a == dz_node:
						brain.target_pos = TrackPos.new(si, 0.0)
						break
					if seg.node_b == dz_node:
						brain.target_pos = TrackPos.new(si, seg.length)
						break
				has_target = true
				break

		if not has_target:
			_decouple_all(p, p.speed)
			brain.state = S.SEEKING_CAR
			brain.target_car_id = -1
			brain.path.clear()
			return 0.0

		if rethink:
			var blocked := _engine_blocks_target(p, brain.target_pos)
			brain.wait_count = brain.wait_count + 1 if blocked else 0
			brain.waiting = blocked and brain.wait_count < 10
		if brain.waiting:
			return 0.0

	if not has_target:
		return 0.0

	var seg_changed := p.pos.segment != brain.last_seg
	brain.last_seg = p.pos.segment
	if brain.path.is_empty() or seg_changed:
		var result := track.find_path(p.pos, p.dir, brain.target_pos)
		brain.path = result.segments
		brain.path_dir = result.first_dir
	if brain.path.is_empty():
		return 0.0

	var path_idx := 0
	for i in range(brain.path.size()):
		if brain.path[i] == p.pos.segment:
			path_idx = i
			break

	var move_dir := brain.path_dir
	if path_idx + 1 < brain.path.size():
		var next_seg := brain.path[path_idx + 1]
		var cur_s := track.get_segment(p.pos.segment)
		var nxt_s := track.get_segment(next_seg)
		var next_at_b := nxt_s.node_a == cur_s.node_b or nxt_s.node_b == cur_s.node_b
		var next_at_a := nxt_s.node_a == cur_s.node_a or nxt_s.node_b == cur_s.node_a
		if next_at_b and not next_at_a:
			move_dir = 1
		elif next_at_a and not next_at_b:
			move_dir = -1
		else:
			move_dir = brain.path_dir

		var exit_node := cur_s.node_b if move_dir == 1 else cur_s.node_a
		var sw := track.find_switch(exit_node)
		if sw != null:
			var route := -1
			if p.pos.segment == sw.stem_segment:
				route = sw.reverse_segment if sw.reversed else sw.normal_segment
			elif p.pos.segment == sw.normal_segment or p.pos.segment == sw.reverse_segment:
				route = sw.stem_segment
			if route != next_seg and _train_fouls_switch(p, exit_node):
				move_dir = -move_dir
	else:
		move_dir = 1 if brain.target_pos.distance > p.pos.distance else -1

	var throttle := 1.0 if move_dir == p.dir else -1.0

	if brain.switch_cooldown <= 0.0 and brain.path.size() >= 2:
		for pi in range(maxi(0, path_idx), brain.path.size() - 1):
			var seg_a := brain.path[pi]
			var seg_b := brain.path[pi + 1]
			var s_a := track.get_segment(seg_a)
			var s_b := track.get_segment(seg_b)
			var shared := -1
			if s_a.node_a == s_b.node_a or s_a.node_a == s_b.node_b:
				shared = s_a.node_a
			if s_a.node_b == s_b.node_a or s_a.node_b == s_b.node_b:
				shared = s_a.node_b
			if shared < 0:
				continue
			var sw := track.find_switch(shared)
			if sw == null:
				continue
			if shared == p.ring_switch and p.ring_flippable:
				var current_route := _route_for(sw, seg_a)
				if current_route != seg_b:
					sw.reversed = not sw.reversed
					var new_route := _route_for(sw, seg_a)
					if new_route == seg_b:
						sw.cooldown = 0.5
						brain.switch_cooldown = 0.3
						sound_events.append(SoundEvent.new(SoundType.POINTS, track.get_node(sw.node)))
					else:
						sw.reversed = not sw.reversed
			break

	if brain.state == S.RETURNING_HOME and p.total_cars() == 0:
		brain.state = S.LEAVING_DROP_OFF
		brain.path.clear()
		brain.stuck_count = 0

	var desired_dir := 1 if throttle >= 0.0 else -1
	if brain.dir_sign == 0:
		brain.dir_sign = desired_dir
		brain.dir_timer = 0.5
	elif desired_dir != brain.dir_sign:
		if brain.dir_timer > 0.0:
			desired_dir = brain.dir_sign
		else:
			brain.dir_sign = desired_dir
			brain.dir_timer = 0.5

	return float(desired_dir) * TRAIN_SPEED * 0.7


func _route_for(sw: TrackGraph.SwitchInfo, from_seg: int) -> int:
	if from_seg == sw.stem_segment:
		return sw.reverse_segment if sw.reversed else sw.normal_segment
	if from_seg == sw.normal_segment or from_seg == sw.reverse_segment:
		return sw.stem_segment
	return -1
