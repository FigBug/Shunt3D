class_name NetSnapshot
extends RefCounted
## Compact binary encoding of the parts of a GameState a client needs to
## render it, plus interpolation between two decoded snapshots into a client
## side GameState. Also packs the per-tick sound / delivery events.

const Types := preload("res://scripts/game_types.gd")

const EVENT_SOUND := 0
const EVENT_DELIVERY := 1


class PlayerSnap:
	var seg: int = 0
	var dist: float = 0.0
	var dir: int = 1
	var speed: float = 0.0
	var front: Array[int] = []
	var rear: Array[int] = []
	var score: int = 0
	var carry: int = 0
	var boost: float = 1.0
	var boosting: bool = false
	var horn: bool = false
	var ring_switch: int = -1
	var ring_flippable: bool = false


class CarSnap:
	var id: int = 0
	var colour: int = 0
	var seg: int = 0
	var dist: float = 0.0
	var dir: int = 1
	var free: bool = true
	var speed: float = 0.0


class Snap:
	var tick: int = 0
	var game_over: bool = false
	var wind: Vector2 = Vector2.ZERO
	var players: Array[PlayerSnap] = []
	var switches_reversed: PackedByteArray = PackedByteArray()
	var switches_ok: PackedByteArray = PackedByteArray()
	var dz_active: PackedByteArray = PackedByteArray()
	var dz_colour: PackedByteArray = PackedByteArray()
	var cars: Array[CarSnap] = []
	var recv_time: float = 0.0


# ───────────────────────────── encode ─────────────────────────────

static func encode(state: GameState, tick: int) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u32(tick)
	b.put_u8(1 if state.game_over else 0)
	b.put_float(state.wind.x)
	b.put_float(state.wind.y)

	b.put_u8(state.players.size())
	for p in state.players:
		b.put_u16(p.pos.segment)
		b.put_float(p.pos.distance)
		b.put_8(p.dir)
		b.put_float(p.speed)
		b.put_u8(p.front_cars.size())
		for id in p.front_cars:
			b.put_u16(id)
		b.put_u8(p.rear_cars.size())
		for id in p.rear_cars:
			b.put_u16(id)
		b.put_u16(clampi(p.score, 0, 65535))
		b.put_u8(p.carry_colour)
		b.put_u8(int(clampf(p.boost, 0.0, 1.0) * 255.0))
		var flags := 0
		if p.boosting:
			flags |= 1
		if p.horn_held:
			flags |= 2
		if p.ring_flippable:
			flags |= 4
		b.put_u8(flags)
		b.put_16(p.ring_switch)

	var sws := state.track.switches
	b.put_u8(sws.size())
	for sw in sws:
		var f := 0
		if sw.reversed:
			f |= 1
		if state.can_toggle_switch(sw.node):
			f |= 2
		b.put_u8(f)

	var dzs := state.track.drop_offs
	b.put_u8(dzs.size())
	for dz in dzs:
		b.put_u8((1 if dz.active else 0) | (dz.colour_index << 1))

	b.put_u16(state.cars.size())
	for c in state.cars:
		b.put_u16(c.id)
		b.put_u8(c.colour)
		b.put_u16(c.pos.segment)
		b.put_float(c.pos.distance)
		b.put_8(c.dir)
		b.put_u8(1 if c.free else 0)
		var body := state.physics.find_body(c.body_id) if c.free else null
		b.put_float(body.speed if body != null else 0.0)
	return b.data_array


static func decode(data: PackedByteArray) -> Snap:
	var b := StreamPeerBuffer.new()
	b.data_array = data
	var s := Snap.new()
	if data.size() < 13:
		return null
	s.tick = b.get_u32()
	s.game_over = b.get_u8() != 0
	s.wind = Vector2(b.get_float(), b.get_float())

	var np := b.get_u8()
	for _i in range(np):
		var p := PlayerSnap.new()
		p.seg = b.get_u16()
		p.dist = b.get_float()
		p.dir = b.get_8()
		p.speed = b.get_float()
		var nf := b.get_u8()
		for _j in range(nf):
			p.front.append(b.get_u16())
		var nr := b.get_u8()
		for _j in range(nr):
			p.rear.append(b.get_u16())
		p.score = b.get_u16()
		p.carry = b.get_u8()
		p.boost = float(b.get_u8()) / 255.0
		var flags := b.get_u8()
		p.boosting = (flags & 1) != 0
		p.horn = (flags & 2) != 0
		p.ring_flippable = (flags & 4) != 0
		p.ring_switch = b.get_16()
		s.players.append(p)

	var ns := b.get_u8()
	s.switches_reversed.resize(ns)
	s.switches_ok.resize(ns)
	for i in range(ns):
		var f := b.get_u8()
		s.switches_reversed[i] = f & 1
		s.switches_ok[i] = 1 if (f & 2) != 0 else 0

	var nd := b.get_u8()
	s.dz_active.resize(nd)
	s.dz_colour.resize(nd)
	for i in range(nd):
		var f := b.get_u8()
		s.dz_active[i] = f & 1
		s.dz_colour[i] = f >> 1

	var nc := b.get_u16()
	for _i in range(nc):
		var c := CarSnap.new()
		c.id = b.get_u16()
		c.colour = b.get_u8()
		c.seg = b.get_u16()
		c.dist = b.get_float()
		c.dir = b.get_8()
		c.free = b.get_u8() != 0
		c.speed = b.get_float()
		s.cars.append(c)
	if b.get_available_bytes() != 0:
		return null
	return s


# ───────────────────────────── apply ─────────────────────────────

## Interpolated track position between two samples. Same segment: lerp the
## distance. Different segments: walk along the track from the older sample
## by the fraction of the straight-line distance covered, so cars crossing
## switches and nodes keep moving smoothly instead of popping.
static func _interp_pos(track: TrackGraph, seg_a: int, dist_a: float, dir_a: int, speed_a: float,
		seg_b: int, dist_b: float, dir_b: int, alpha: float) -> Array:
	if alpha >= 1.0:
		return [TrackPos.new(seg_b, dist_b), dir_b]
	if seg_a == seg_b:
		return [TrackPos.new(seg_a, lerpf(dist_a, dist_b, alpha)), dir_b]
	var pa := TrackPos.new(seg_a, dist_a)
	var pb := TrackPos.new(seg_b, dist_b)
	var chord := track.world_pos(pa).distance_to(track.world_pos(pb))
	if chord < 1.0e-4:
		return [pb, dir_b]
	var travel := dir_a if speed_a >= 0.0 else -dir_a
	var mr := track.advance(pa, travel, chord * alpha)
	var facing := mr.dir if speed_a >= 0.0 else -mr.dir
	return [mr.pos, facing]


## Write the interpolation of `a` (older, may be null) and `b` into `state`.
## `cars_by_id` persists Car objects between calls so node identities hold.
static func apply(state: GameState, a: Snap, b: Snap, alpha: float, cars_by_id: Dictionary) -> void:
	var track := state.track
	state.game_over = b.game_over
	state.wind = b.wind if a == null else a.wind.lerp(b.wind, alpha)

	for i in range(mini(state.players.size(), b.players.size())):
		var p := state.players[i]
		var pb := b.players[i]
		var pa: PlayerSnap = a.players[i] if (a != null and i < a.players.size()) else null
		if pa == null:
			p.pos = TrackPos.new(pb.seg, pb.dist)
			p.dir = pb.dir
			p.speed = pb.speed
			p.boost = pb.boost
		else:
			var r := _interp_pos(track, pa.seg, pa.dist, pa.dir, pa.speed, pb.seg, pb.dist, pb.dir, alpha)
			p.pos = r[0]
			p.dir = r[1]
			p.speed = lerpf(pa.speed, pb.speed, alpha)
			p.boost = lerpf(pa.boost, pb.boost, alpha)
		p.front_cars = pb.front.duplicate()
		p.rear_cars = pb.rear.duplicate()
		p.score = pb.score
		p.carry_colour = pb.carry
		p.boosting = pb.boosting
		p.horn_held = pb.horn
		p.ring_switch = pb.ring_switch
		p.ring_flippable = pb.ring_flippable

	var sws := track.switches
	for i in range(mini(sws.size(), b.switches_reversed.size())):
		sws[i].reversed = b.switches_reversed[i] != 0

	var dzs := track.drop_offs
	for i in range(mini(dzs.size(), b.dz_active.size())):
		dzs[i].active = b.dz_active[i] != 0
		dzs[i].colour_index = b.dz_colour[i]

	var prev_by_id: Dictionary = {}
	if a != null:
		for ca in a.cars:
			prev_by_id[ca.id] = ca
	var seen: Dictionary = {}
	var cars: Array[Types.Car] = []
	for cb in b.cars:
		seen[cb.id] = true
		var car: Types.Car = cars_by_id.get(cb.id, null)
		if car == null:
			car = Types.Car.new()
			car.id = cb.id
			car.body_id = -1
			cars_by_id[cb.id] = car
		car.colour = cb.colour
		car.free = cb.free
		var ca: CarSnap = prev_by_id.get(cb.id, null)
		if ca == null or not cb.free:
			car.pos = TrackPos.new(cb.seg, cb.dist)
			car.dir = cb.dir
		else:
			var r := _interp_pos(track, ca.seg, ca.dist, ca.dir, ca.speed, cb.seg, cb.dist, cb.dir, alpha)
			car.pos = r[0]
			car.dir = r[1]
		cars.append(car)
	for id in cars_by_id.keys():
		if not seen.has(id):
			cars_by_id.erase(id)
	state.cars = cars


# ───────────────────────────── events ─────────────────────────────

static func encode_events(state: GameState, b: StreamPeerBuffer) -> void:
	for ev in state.sound_events:
		b.put_u8(EVENT_SOUND)
		b.put_u8(ev.type)
		b.put_float(ev.world_pos.x)
		b.put_float(ev.world_pos.y)
	for d in state.delivery_events:
		b.put_u8(EVENT_DELIVERY)
		b.put_u8(d.player_slot)
		b.put_float(d.world_pos.x)
		b.put_float(d.world_pos.y)
		b.put_u8(d.count)
		b.put_u16(d.points)


## Decode into [Array[SoundEvent], Array[DeliveryEvent]].
static func decode_events(data: PackedByteArray) -> Array:
	var sounds: Array[GameState.SoundEvent] = []
	var deliveries: Array[GameState.DeliveryEvent] = []
	var b := StreamPeerBuffer.new()
	b.data_array = data
	while b.get_available_bytes() >= 1:
		var kind := b.get_u8()
		if kind == EVENT_SOUND:
			if b.get_available_bytes() < 9:
				break
			var t := b.get_u8()
			var pos := Vector2(b.get_float(), b.get_float())
			sounds.append(GameState.SoundEvent.new(t, pos))
		elif kind == EVENT_DELIVERY:
			if b.get_available_bytes() < 12:
				break
			var slot := b.get_u8()
			var pos := Vector2(b.get_float(), b.get_float())
			var count := b.get_u8()
			var points := b.get_u16()
			deliveries.append(GameState.DeliveryEvent.new(slot, pos, count, points))
		else:
			break
	return [sounds, deliveries]
