class_name PhysicsEngine
extends RefCounted
## Hybrid track physics, ported from the original Shunt's Physics.cpp.
##
## Bodies keep a single degree of freedom (arc length along the track), but
## collision detection is 2D: each vehicle is an oriented box at its world
## position and contact impulses are projected back onto each body's track
## tangent. Pushing, wedging at switch frogs and buffer packing all fall out
## of one sequential-impulse solve.


class PhysBody:
	var id: int = 0
	var segment: int = 0
	var distance: float = 0.0
	var dir: int = 1              # facing: +1 = toward the segment's nodeB
	var speed: float = 0.0        # along facing; negative = reversing
	var mass: float = 1.0
	var friction: float = 0.0     # deceleration toward zero, units/s^2
	var radius_fwd: float = 0.8   # collision boundary ahead of pos
	var radius_back: float = 0.8  # collision boundary behind pos
	var moved: float = 0.0        # distance travelled during the last step()
	var active: bool = true
	var is_engine: bool = false
	var wedged: bool = false


## An approaching impact resolved during the last step().
class Contact:
	var segment: int = 0
	var distance: float = 0.0
	var speed: float = 0.0
	var body_a: int = -1
	var body_b: int = -1          # -1 for a buffer stop
	var px: float = 0.0
	var py: float = 0.0


class Collider:
	var body: int = 0             # index into bodies
	var cx: float = 0.0
	var cy: float = 0.0
	var ux: float = 1.0           # unit heading (+distance direction)
	var uy: float = 0.0
	var half_len: float = 0.8
	var half_wid: float = 0.34


class ContactC:
	var body_a: int = 0
	var body_b: int = -1
	var nx: float = 0.0
	var ny: float = 0.0
	var ja: float = 0.0
	var jb: float = 0.0
	var pen: float = 0.0
	var px: float = 0.0
	var py: float = 0.0


const SUB_STEPS := 4
const SOLVER_ITERS := 40
const MAX_SPEED := 30.0
const HALF_LEN := 0.8
const HALF_WID := 0.34
const RESTITUTION := 0.0
const SLOP := 0.02
const BAUMGARTE := 0.35
const CONTACT_EPS := 0.001
const FOUL_REST_SPEED := 0.1
const FROG_CLEARANCE := 0.5
const FOUL_NUDGE_SPEED := 2.0

var bodies: Array[PhysBody] = []
var contacts: Array[Contact] = []
var _colliders: Array[Collider] = []
var _contact_c: Array[ContactC] = []
var _next_body_id: int = 0


func clear() -> void:
	bodies.clear()
	contacts.clear()
	_colliders.clear()
	_contact_c.clear()
	_next_body_id = 0


func add_body(segment: int, distance: float, dir: int, mass: float, friction: float, is_engine: bool = false) -> int:
	var b := PhysBody.new()
	b.id = _next_body_id
	_next_body_id += 1
	b.segment = segment
	b.distance = distance
	b.dir = dir
	b.mass = mass
	b.friction = friction
	b.is_engine = is_engine
	bodies.append(b)
	return b.id


func remove_body(id: int) -> void:
	for b in bodies:
		if b.id == id:
			b.active = false


func find_body(id: int) -> PhysBody:
	for b in bodies:
		if b.id == id and b.active:
			return b
	return null


# ───────────────────────────── geometry helpers ─────────────────────────────

## Distance from pos in dir to the nearest dead end along the routed path,
## capped at cap.
func _dist_to_dead_end(track: TrackGraph, seg: int, coord: float, dir: int, cap: float) -> float:
	var d := dir
	var acc := 0.0
	for _hop in range(64):
		var s := track.segments[seg]
		var exit_coord := s.length if d > 0 else 0.0
		var span := (exit_coord - coord) * float(d)
		if span < 0.0:
			span = 0.0
		if acc + span >= cap:
			return cap
		var node := s.node_b if d > 0 else s.node_a
		var next := track.route_through(seg, node)
		if next < 0:
			return acc + span
		acc += span
		var ns := track.segments[next]
		d = 1 if ns.node_a == node else -1
		coord = 0.0 if d > 0 else ns.length
		seg = next
	return cap


# Scratch results for the separating-axis test (avoids allocations).
var _sat_nx: float = 0.0
var _sat_ny: float = 0.0
var _sat_pen: float = 0.0


func _obb_overlap(a: Collider, b: Collider) -> bool:
	var dx := b.cx - a.cx
	var dy := b.cy - a.cy
	var best := -1.0e9
	var bnx := 1.0
	var bny := 0.0
	for k in range(4):
		var lx: float
		var ly: float
		match k:
			0: lx = a.ux; ly = a.uy
			1: lx = -a.uy; ly = a.ux
			2: lx = b.ux; ly = b.uy
			_: lx = -b.uy; ly = b.ux
		var pa := a.half_len * absf(a.ux * lx + a.uy * ly) + a.half_wid * absf(-a.uy * lx + a.ux * ly)
		var pb := b.half_len * absf(b.ux * lx + b.uy * ly) + b.half_wid * absf(-b.uy * lx + b.ux * ly)
		var dist := dx * lx + dy * ly
		var sep := absf(dist) - (pa + pb)
		if sep > 0.0:
			return false
		if sep > best:
			best = sep
			var sgn := 1.0 if dist >= 0.0 else -1.0
			bnx = lx * sgn
			bny = ly * sgn
	_sat_nx = bnx
	_sat_ny = bny
	_sat_pen = -best
	return true


# ───────────────────────────── colliders + contacts ─────────────────────────────

func _build_colliders(track: TrackGraph) -> void:
	_colliders.clear()
	for i in range(bodies.size()):
		var b := bodies[i]
		if not b.active:
			continue
		var start := -(b.radius_back - HALF_LEN)
		var end := b.radius_fwd - HALF_LEN
		if end < start:
			end = start
		var o := start
		var base := TrackPos.new(b.segment, b.distance)
		while o <= end + 1.0e-3:
			var cp: TrackPos
			var facing_dir: int
			if o >= 0.0:
				var r := track.advance(base, b.dir, o)
				cp = r.pos
				facing_dir = r.dir
			else:
				var r2 := track.advance(base, -b.dir, -o)
				cp = r2.pos
				facing_dir = -r2.dir
			var ang := track.track_angle_sd(cp.segment, cp.distance, 1)
			if facing_dir < 0:
				ang += PI
			var c := Collider.new()
			c.body = i
			var w := track.world_pos_sd(cp.segment, cp.distance)
			c.cx = w.x
			c.cy = w.y
			c.ux = cos(ang)
			c.uy = sin(ang)
			c.half_len = HALF_LEN
			c.half_wid = HALF_WID
			_colliders.append(c)
			o += 2.0 * HALF_LEN


func _detect_contacts(track: TrackGraph) -> void:
	_contact_c.clear()
	var n := _colliders.size()
	var reach := 2.0 * sqrt(HALF_LEN * HALF_LEN + HALF_WID * HALF_WID)
	var reach2 := reach * reach
	for i in range(n):
		var ca := _colliders[i]
		for j in range(i + 1, n):
			var cb := _colliders[j]
			if ca.body == cb.body:
				continue
			var ddx := cb.cx - ca.cx
			var ddy := cb.cy - ca.cy
			if ddx * ddx + ddy * ddy > reach2:
				continue   # broad phase: too far apart to touch
			if not _obb_overlap(ca, cb):
				continue
			var ct := ContactC.new()
			ct.body_a = ca.body
			ct.body_b = cb.body
			ct.nx = _sat_nx
			ct.ny = _sat_ny
			ct.ja = ca.ux * _sat_nx + ca.uy * _sat_ny
			ct.jb = cb.ux * _sat_nx + cb.uy * _sat_ny
			ct.pen = _sat_pen
			ct.px = (ca.cx + cb.cx) * 0.5
			ct.py = (ca.cy + cb.cy) * 0.5
			_contact_c.append(ct)

	# Body-vs-buffer: a leading edge that has reached a dead end.
	for i in range(bodies.size()):
		var b := bodies[i]
		if not b.active:
			continue
		var face_ang := track.track_angle_sd(b.segment, b.distance, 1)
		if b.dir < 0:
			face_ang += PI
		var fx := cos(face_ang)
		var fy := sin(face_ang)

		var front_gap := _dist_to_dead_end(track, b.segment, b.distance, b.dir, b.radius_fwd + 1.0)
		if front_gap <= b.radius_fwd + SLOP:
			var ct := ContactC.new()
			ct.body_a = i
			ct.body_b = -1
			ct.nx = fx
			ct.ny = fy
			ct.ja = 1.0
			ct.pen = maxf(0.0, b.radius_fwd - front_gap)
			var w := track.world_pos_sd(b.segment, b.distance)
			ct.px = w.x
			ct.py = w.y
			_contact_c.append(ct)

		var back_gap := _dist_to_dead_end(track, b.segment, b.distance, -b.dir, b.radius_back + 1.0)
		if back_gap <= b.radius_back + SLOP:
			var ct2 := ContactC.new()
			ct2.body_a = i
			ct2.body_b = -1
			ct2.nx = -fx
			ct2.ny = -fy
			ct2.ja = -1.0
			ct2.pen = maxf(0.0, b.radius_back - back_gap)
			var w2 := track.world_pos_sd(b.segment, b.distance)
			ct2.px = w2.x
			ct2.py = w2.y
			_contact_c.append(ct2)


# ───────────────────────────── step ─────────────────────────────

func step(track: TrackGraph, dt: float) -> void:
	contacts.clear()
	for b in bodies:
		b.moved = 0.0
		b.wedged = false

	var sub_dt := dt / float(SUB_STEPS)

	for _sub in range(SUB_STEPS):
		# 1. Friction
		for b in bodies:
			if not b.active or b.friction <= 0.0:
				continue
			var dv := b.friction * sub_dt
			if b.speed > dv:
				b.speed -= dv
			elif b.speed < -dv:
				b.speed += dv
			else:
				b.speed = 0.0

		# 2. Contacts at current positions
		_build_colliders(track)
		_detect_contacts(track)

		# 3. Velocity solve
		if not _contact_c.is_empty():
			for iter in range(SOLVER_ITERS):
				var any_active := false
				for ct in _contact_c:
					var A := bodies[ct.body_a]
					var B: PhysBody = bodies[ct.body_b] if ct.body_b >= 0 else null
					var s_b := B.speed if B != null else 0.0
					var vn := A.speed * ct.ja - s_b * ct.jb
					if vn <= CONTACT_EPS:
						continue
					var inv_mass_a := 1.0 / A.mass
					var k := ct.ja * ct.ja * inv_mass_a
					if B != null:
						k += ct.jb * ct.jb / B.mass
					if k < 1.0e-6:
						continue
					any_active = true
					var P := -(1.0 + RESTITUTION) * vn / k
					A.speed += ct.ja * P * inv_mass_a
					if B != null:
						B.speed += -ct.jb * P / B.mass

					if iter == 0 and vn > 0.5:
						var rc := Contact.new()
						rc.segment = A.segment
						rc.distance = A.distance
						rc.speed = vn
						rc.body_a = A.id
						rc.body_b = B.id if B != null else -1
						rc.px = ct.px
						rc.py = ct.py
						contacts.append(rc)
				if not any_active:
					break

		# 4. Integrate along the track; leading edge clamped at buffers.
		for b in bodies:
			if not b.active:
				continue
			b.speed = clampf(b.speed, -MAX_SPEED, MAX_SPEED)
			if absf(b.speed) < 1.0e-5:
				continue
			var forward := b.speed > 0.0
			var move_dir := b.dir if forward else -b.dir
			var lead_r := b.radius_fwd if forward else b.radius_back
			var want := absf(b.speed) * sub_dt

			var gap := _dist_to_dead_end(track, b.segment, b.distance, move_dir, lead_r + want + 1.0)
			var allowed := want
			if gap - lead_r < want:
				allowed = maxf(0.0, gap - lead_r)
				b.speed = 0.0

			if allowed > 0.0:
				var res := track.advance(TrackPos.new(b.segment, b.distance), move_dir, allowed)
				b.segment = res.pos.segment
				b.distance = res.pos.distance
				b.dir = res.dir if forward else -res.dir
				b.moved += allowed

		# 5. Positional correction
		_build_colliders(track)
		_detect_contacts(track)
		for ct in _contact_c:
			var corr := ct.pen - SLOP
			if corr <= 0.0:
				continue
			var A := bodies[ct.body_a]
			var B: PhysBody = bodies[ct.body_b] if ct.body_b >= 0 else null
			var inv_mass_a := 1.0 / A.mass
			var k := ct.ja * ct.ja * inv_mass_a
			if B != null:
				k += ct.jb * ct.jb / B.mass
			if k < 1.0e-6:
				if not A.is_engine:
					A.wedged = true
				if B != null and not B.is_engine:
					B.wedged = true
				continue
			var lambda := BAUMGARTE * corr / k
			_slide(track, A, -ct.ja * lambda * inv_mass_a)
			if B != null:
				_slide(track, B, ct.jb * lambda / B.mass)

	_clear_switch_fouling(track, dt)

	# Drop removed bodies once the step is done.
	var kept: Array[PhysBody] = []
	for b in bodies:
		if b.active:
			kept.append(b)
	bodies = kept


func _slide(track: TrackGraph, b: PhysBody, along: float) -> void:
	if absf(along) < 1.0e-5:
		return
	var md := b.dir if along > 0.0 else -b.dir
	var res := track.advance(TrackPos.new(b.segment, b.distance), md, absf(along))
	b.segment = res.pos.segment
	b.distance = res.pos.distance


## Roll any resting free car off a switch frog it's fouling, so it can't trap
## a train arriving from another branch.
func _clear_switch_fouling(track: TrackGraph, dt: float) -> void:
	var max_nudge := FOUL_NUDGE_SPEED * dt
	for b in bodies:
		if not b.active or b.is_engine:
			continue
		if not b.wedged:
			continue
		if absf(b.speed) > FOUL_REST_SPEED:
			continue
		var seg := track.segments[b.segment]
		var switch_a := track.find_switch(seg.node_a) != null
		var switch_b := track.find_switch(seg.node_b) != null
		var edge_to_a := b.distance - HALF_LEN
		var edge_to_b := seg.length - (b.distance + HALF_LEN)
		var foul_a := switch_a and edge_to_a < FROG_CLEARANCE
		var foul_b := switch_b and edge_to_b < FROG_CLEARANCE
		if not foul_a and not foul_b:
			continue
		var lo := HALF_LEN + (FROG_CLEARANCE if switch_a else 0.0)
		var hi := seg.length - HALF_LEN - (FROG_CLEARANCE if switch_b else 0.0)
		if hi < lo:
			continue
		var target := b.distance - max_nudge if foul_b else b.distance + max_nudge
		b.distance = clampf(target, lo, hi)
