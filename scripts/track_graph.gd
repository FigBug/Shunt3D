class_name TrackGraph
extends RefCounted
## The yard: a graph of nodes joined by track segments (each optionally a
## polyline), with switches, crossings, drop-off zones and car spawn points.
## Ported from the original Shunt's Track.cpp. World coordinates are 2D
## (x, y); the 3D view maps (x, y) onto (x, 0, z).


class Segment:
	var node_a: int = 0
	var node_b: int = 0
	var length: float = 0.0
	var polyline: PackedVector2Array = PackedVector2Array()
	# Cumulative length at the start of each polyline piece (same size as polyline).
	var cum: PackedFloat32Array = PackedFloat32Array()


class SwitchInfo:
	var node: int = 0
	var stem_segment: int = 0
	var normal_segment: int = 0
	var reverse_segment: int = 0
	var reversed: bool = false
	var cooldown: float = 0.0


class CrossingInfo:
	var node: int = 0
	var pair_a1: int = 0
	var pair_a2: int = 0
	var pair_b1: int = 0
	var pair_b2: int = 0


class DropOffZone:
	var colour_index: int = 0
	var node: int = 0
	var active: bool = true


class SpawnPoint:
	var pos: Vector2 = Vector2.ZERO
	var colour: int = -1


class MoveResult:
	var pos: TrackPos
	var dir: int = 1
	var stopped: bool = false

	func _init(p: TrackPos, d: int, s: bool) -> void:
		pos = p
		dir = d
		stopped = s


class PathResult:
	var segments: Array[int] = []
	var first_dir: int = 1


var nodes: Array[Vector2] = []
var segments: Array[Segment] = []
var switches: Array[SwitchInfo] = []
var crossings: Array[CrossingInfo] = []
var drop_offs: Array[DropOffZone] = []
var spawns: Array[SpawnPoint] = []
var car_count: int = 0

# node -> switch (built lazily)
var _switch_by_node: Dictionary = {}
var _crossing_by_node: Dictionary = {}
# node -> Array[int] of incident segments
var _segments_at_node: Dictionary = {}


# ───────────────────────────── construction ─────────────────────────────

func add_node(pos: Vector2) -> int:
	nodes.append(pos)
	return nodes.size() - 1


func add_segment(a: int, b: int) -> int:
	var poly := PackedVector2Array([nodes[a], nodes[b]])
	return add_segment_with_polyline(a, b, poly, nodes[a].distance_to(nodes[b]))


func add_segment_with_polyline(a: int, b: int, poly: PackedVector2Array, len: float) -> int:
	var s := Segment.new()
	s.node_a = a
	s.node_b = b
	s.length = len
	if poly.size() < 2:
		poly = PackedVector2Array([nodes[a], nodes[b]])
	s.polyline = poly
	s.cum.resize(poly.size())
	var acc := 0.0
	for i in range(poly.size()):
		s.cum[i] = acc
		if i + 1 < poly.size():
			acc += poly[i].distance_to(poly[i + 1])
	segments.append(s)
	_index_segment(segments.size() - 1)
	return segments.size() - 1


func _index_segment(idx: int) -> void:
	var s := segments[idx]
	for n in [s.node_a, s.node_b]:
		if not _segments_at_node.has(n):
			_segments_at_node[n] = []
		_segments_at_node[n].append(idx)


func add_switch(node: int, stem: int, normal: int, reverse: int) -> void:
	var sw := SwitchInfo.new()
	sw.node = node
	sw.stem_segment = stem
	sw.normal_segment = normal
	sw.reverse_segment = reverse
	switches.append(sw)
	_switch_by_node[node] = sw


func add_crossing(node: int, a1: int, a2: int, b1: int, b2: int) -> void:
	var cr := CrossingInfo.new()
	cr.node = node
	cr.pair_a1 = a1
	cr.pair_a2 = a2
	cr.pair_b1 = b1
	cr.pair_b2 = b2
	crossings.append(cr)
	_crossing_by_node[node] = cr


func add_drop_off(colour_index: int, node: int) -> void:
	var dz := DropOffZone.new()
	dz.colour_index = colour_index
	dz.node = node
	drop_offs.append(dz)


func add_spawn(pos: Vector2, colour: int) -> void:
	var sp := SpawnPoint.new()
	sp.pos = pos
	sp.colour = colour
	spawns.append(sp)


# ───────────────────────────── queries ─────────────────────────────

func num_nodes() -> int:
	return nodes.size()


func num_segments() -> int:
	return segments.size()


func get_node(i: int) -> Vector2:
	return nodes[i]


func get_segment(i: int) -> Segment:
	return segments[i]


func find_switch(node: int) -> SwitchInfo:
	return _switch_by_node.get(node, null)


func segments_at_node(node: int) -> Array:
	return _segments_at_node.get(node, [])


func node_degree(node: int) -> int:
	return segments_at_node(node).size()


## The segment reached when leaving from_seg through at_node, honouring switch
## state and crossing pairs. -1 if the track ends there.
func route_through(from_seg: int, at_node: int) -> int:
	var sw: SwitchInfo = _switch_by_node.get(at_node, null)
	if sw != null:
		if from_seg == sw.stem_segment:
			return sw.reverse_segment if sw.reversed else sw.normal_segment
		if from_seg == sw.normal_segment or from_seg == sw.reverse_segment:
			return sw.stem_segment
		return -1

	var cr: CrossingInfo = _crossing_by_node.get(at_node, null)
	if cr != null:
		if from_seg == cr.pair_a1: return cr.pair_a2
		if from_seg == cr.pair_a2: return cr.pair_a1
		if from_seg == cr.pair_b1: return cr.pair_b2
		if from_seg == cr.pair_b2: return cr.pair_b1
		return -1

	for i in segments_at_node(at_node):
		if i != from_seg:
			return i
	return -1


## World point for a track position.
func world_pos(pos: TrackPos) -> Vector2:
	return world_pos_sd(pos.segment, pos.distance)


func world_pos_sd(seg_idx: int, distance: float) -> Vector2:
	var seg := segments[seg_idx]
	var poly := seg.polyline
	var n := poly.size()
	if n >= 2:
		var remaining := distance
		for i in range(n - 1):
			var seg_len := poly[i].distance_to(poly[i + 1])
			if remaining <= seg_len or i + 2 == n:
				var t := 0.0
				if seg_len > 0.0:
					t = minf(1.0, remaining / seg_len)
				return poly[i] + (poly[i + 1] - poly[i]) * t
			remaining -= seg_len
		return poly[n - 1]
	var a := nodes[seg.node_a]
	var b := nodes[seg.node_b]
	var t2 := 0.0
	if seg.length > 0.0:
		t2 = distance / seg.length
	return a + (b - a) * t2


## Heading (radians) of travel in `dir` at pos.
func track_angle(pos: TrackPos, dir: int) -> float:
	return track_angle_sd(pos.segment, pos.distance, dir)


func track_angle_sd(seg_idx: int, distance: float, dir: int) -> float:
	var seg := segments[seg_idx]
	var poly := seg.polyline
	var n := poly.size()
	var d: Vector2
	if n >= 2:
		var remaining := distance
		d = poly[n - 1] - poly[n - 2]
		for i in range(n - 1):
			var seg_len := poly[i].distance_to(poly[i + 1])
			if remaining <= seg_len or i + 2 == n:
				d = poly[i + 1] - poly[i]
				break
			remaining -= seg_len
	else:
		d = nodes[seg.node_b] - nodes[seg.node_a]
	var angle := atan2(d.y, d.x)
	if dir < 0:
		angle += PI
	return angle


func tangent_angle(pos: TrackPos) -> float:
	return track_angle(pos, 1)


func node_at_end(segment: int, which_end: int) -> int:
	var seg := segments[segment]
	return seg.node_b if which_end > 0 else seg.node_a


## Move `dist` along the track from pos in `dir`, routing through junctions
## and switches. Stops at buffers (dead ends).
func advance(pos: TrackPos, dir: int, dist: float) -> MoveResult:
	var seg_idx := pos.segment
	var coord := pos.distance
	var d := dir
	var remaining := dist
	if remaining <= 0.0:
		return MoveResult.new(TrackPos.new(seg_idx, coord), d, false)

	for _hop in range(256):
		var seg := segments[seg_idx]
		var new_dist := coord + float(d) * remaining
		if new_dist >= 0.0 and new_dist <= seg.length:
			return MoveResult.new(TrackPos.new(seg_idx, new_dist), d, false)

		var crossed_node: int
		var overflow: float
		if new_dist > seg.length:
			overflow = new_dist - seg.length
			crossed_node = seg.node_b
		else:
			overflow = -new_dist
			crossed_node = seg.node_a

		var next_seg := route_through(seg_idx, crossed_node)
		if next_seg < 0:
			var end_coord := seg.length if new_dist > seg.length else 0.0
			return MoveResult.new(TrackPos.new(seg_idx, end_coord), d, true)

		var ns := segments[next_seg]
		d = 1 if ns.node_a == crossed_node else -1
		coord = 0.0 if d > 0 else ns.length
		seg_idx = next_seg
		remaining = overflow
		if remaining <= 0.0:
			return MoveResult.new(TrackPos.new(seg_idx, coord), d, false)

	return MoveResult.new(TrackPos.new(seg_idx, coord), d, false)


## The node of the next switch reached travelling `dir` from pos, or -1.
func next_switch_ahead(pos: TrackPos, dir: int) -> int:
	var seg := pos.segment
	var cur_dir := dir
	for _steps in range(50):
		var s := segments[seg]
		var node_ahead := s.node_b if cur_dir > 0 else s.node_a
		if _switch_by_node.has(node_ahead):
			return node_ahead
		var next_seg := route_through(seg, node_ahead)
		if next_seg < 0:
			return -1
		var ns := segments[next_seg]
		cur_dir = 1 if ns.node_a == node_ahead else -1
		seg = next_seg
	return -1


## Snap a world point onto the nearest track segment.
func nearest_track_pos(world: Vector2) -> TrackPos:
	var best := TrackPos.new(0, 0.0)
	var best_dist := INF
	for si in range(segments.size()):
		var seg := segments[si]
		var pts := seg.polyline
		var accum := 0.0
		for i in range(pts.size() - 1):
			var a := pts[i]
			var b := pts[i + 1]
			var dv := b - a
			var len := dv.length()
			var t := 0.0
			if len > 0.0:
				t = clampf(((world.x - a.x) * dv.x + (world.y - a.y) * dv.y) / (len * len), 0.0, 1.0)
			var proj := a + dv * t
			var dist := proj.distance_to(world)
			if dist < best_dist:
				best_dist = dist
				best = TrackPos.new(si, accum + t * len)
			accum += len
	return best


## Nodes with only one connected segment (buffer stops / track ends).
func dead_end_nodes() -> Array[int]:
	var result: Array[int] = []
	for n in range(nodes.size()):
		if node_degree(n) == 1:
			result.append(n)
	return result


## Axis-aligned bounds of every node and polyline point.
func bounds() -> Rect2:
	if nodes.is_empty():
		return Rect2()
	var r := Rect2(nodes[0], Vector2.ZERO)
	for p in nodes:
		r = r.expand(p)
	for s in segments:
		for p in s.polyline:
			r = r.expand(p)
	return r


# ───────────────────────────── pathfinding ─────────────────────────────

## BFS over segments respecting switch/crossing topology (ignoring current
## switch *state*). Returns the sequence of segments from the start to the
## target segment, and the direction to take on the first one.
func find_path(start_pos: TrackPos, _start_dir: int, target_pos: TrackPos) -> PathResult:
	var result := PathResult.new()
	var start_seg := start_pos.segment
	var target_seg := target_pos.segment

	if start_seg == target_seg:
		result.segments = [start_seg]
		result.first_dir = 1 if target_pos.distance > start_pos.distance else -1
		return result

	var num_segs := segments.size()
	var num_states := num_segs * 2
	var prev := PackedInt32Array()
	prev.resize(num_states)
	prev.fill(-1)
	var visited := PackedByteArray()
	visited.resize(num_states)
	visited.fill(0)
	var queue: Array[int] = []
	var head := 0

	for end_idx: int in [0, 1]:
		var sid: int = start_seg * 2 + end_idx
		visited[sid] = 1
		prev[sid] = sid
		queue.append(sid)

	var goal_state := -1
	while head < queue.size() and goal_state < 0:
		var cur := queue[head]
		head += 1
		var cur_seg := cur / 2
		var cur_end := cur % 2
		var cs := segments[cur_seg]
		var exit_node := cs.node_a if cur_end == 0 else cs.node_b

		for i in segments_at_node(exit_node):
			if not _can_traverse(cur_seg, exit_node, i):
				continue
			var ns := segments[i]
			var entry_end := 0 if ns.node_a == exit_node else 1
			var other_end := 1 - entry_end

			var nid: int = i * 2 + other_end
			if visited[nid] == 0:
				visited[nid] = 1
				prev[nid] = cur
				queue.append(nid)
				if i == target_seg:
					goal_state = nid
					break

			# Enter segment i and reverse on it (runaround moves).
			var rev_id: int = i * 2 + entry_end
			if visited[rev_id] == 0:
				visited[rev_id] = 1
				prev[rev_id] = cur
				queue.append(rev_id)
				if i == target_seg:
					goal_state = rev_id
					break

	if goal_state < 0:
		return result

	var path_segs: Array[int] = []
	var walk := goal_state
	while walk != prev[walk]:
		path_segs.append(walk / 2)
		walk = prev[walk]
	path_segs.append(walk / 2)
	path_segs.reverse()

	var cleaned: Array[int] = []
	for s in path_segs:
		if cleaned.is_empty() or cleaned[cleaned.size() - 1] != s:
			cleaned.append(s)

	var first_dir := 1
	if cleaned.size() >= 2:
		var ss := segments[start_seg]
		var ns2 := segments[cleaned[1]]
		if ns2.node_a == ss.node_b or ns2.node_b == ss.node_b:
			first_dir = 1
		else:
			first_dir = -1
	else:
		first_dir = 1 if target_pos.distance > start_pos.distance else -1

	result.segments = cleaned
	result.first_dir = first_dir
	return result


func _can_traverse(from_seg: int, node: int, to_seg: int) -> bool:
	if from_seg == to_seg:
		return false
	var ts := segments[to_seg]
	if ts.node_a != node and ts.node_b != node:
		return false
	var sw: SwitchInfo = _switch_by_node.get(node, null)
	if sw != null:
		if from_seg == sw.stem_segment:
			return to_seg == sw.normal_segment or to_seg == sw.reverse_segment
		if from_seg == sw.normal_segment or from_seg == sw.reverse_segment:
			return to_seg == sw.stem_segment
		return false
	var cr: CrossingInfo = _crossing_by_node.get(node, null)
	if cr != null:
		if from_seg == cr.pair_a1: return to_seg == cr.pair_a2
		if from_seg == cr.pair_a2: return to_seg == cr.pair_a1
		if from_seg == cr.pair_b1: return to_seg == cr.pair_b2
		if from_seg == cr.pair_b2: return to_seg == cr.pair_b1
		return false
	return true


# ───────────────────────────── JSON loader ─────────────────────────────

## Load a level exported by the Shunt Level Editor.
func load_from_json(json_text: String, scale: float = 1.0) -> bool:
	var root = JSON.parse_string(json_text)
	if typeof(root) != TYPE_DICTIONARY:
		return false

	var nodes_array: Array = root.get("nodes", [])
	var edges_array: Array = root.get("edges", [])

	var node_map: Dictionary = {}
	for nv in nodes_array:
		var json_id := int(nv.get("id", -1))
		var x := float(nv.get("x", 0.0)) * scale
		var y := float(nv.get("y", 0.0)) * scale
		node_map[json_id] = add_node(Vector2(x, y))

	for ev in edges_array:
		var from_id := int(ev.get("from", -1))
		var buffer_end := bool(ev.get("buffer_end", false))
		var length := float(ev.get("length", 0.0)) * scale
		var to_id := -1
		if ev.has("to") and ev["to"] != null:
			to_id = int(ev["to"])

		var poly := PackedVector2Array()
		for pt in ev.get("polyline", []):
			if typeof(pt) == TYPE_ARRAY and pt.size() >= 2:
				poly.append(Vector2(float(pt[0]) * scale, float(pt[1]) * scale))

		var n_a: int = node_map.get(from_id, -1)
		var n_b := -1
		if to_id >= 0 and node_map.has(to_id):
			n_b = node_map[to_id]
		elif buffer_end and poly.size() >= 2:
			n_b = add_node(poly[poly.size() - 1])
		else:
			continue
		if n_a < 0:
			continue
		add_segment_with_polyline(n_a, n_b, poly, length)

	# Classify switch / crossing nodes from incident edge tangents.
	for nv in nodes_array:
		var json_id := int(nv.get("id", -1))
		var kind := str(nv.get("kind", ""))
		var degree := int(nv.get("degree", 0))
		if kind != "switch" or degree < 3:
			continue
		var node_idx: int = node_map[json_id]
		var incident: Array = segments_at_node(node_idx)
		if incident.size() < 3:
			continue

		if degree == 3 and incident.size() == 3:
			var e0: int = incident[0]
			var e1: int = incident[1]
			var e2: int = incident[2]
			var d0 := _leaving_tangent(node_idx, e0, scale)
			var d1 := _leaving_tangent(node_idx, e1, scale)
			var d2 := _leaving_tangent(node_idx, e2, scale)
			var dot01 := d0.dot(d1)
			var dot12 := d1.dot(d2)
			var dot02 := d0.dot(d2)
			var stem: int
			var leg1: int
			var leg2: int
			if dot01 >= dot12 and dot01 >= dot02:
				leg1 = e0; leg2 = e1; stem = e2
			elif dot12 >= dot01 and dot12 >= dot02:
				leg1 = e1; leg2 = e2; stem = e0
			else:
				leg1 = e0; leg2 = e2; stem = e1
			var d_stem := _leaving_tangent(node_idx, stem, scale)
			var d_l1 := _leaving_tangent(node_idx, leg1, scale)
			var d_l2 := _leaving_tangent(node_idx, leg2, scale)
			var normal := leg1 if d_stem.dot(d_l1) < d_stem.dot(d_l2) else leg2
			var reverse := leg2 if normal == leg1 else leg1
			add_switch(node_idx, stem, normal, reverse)
		elif degree >= 4 and incident.size() >= 4:
			var n := mini(incident.size(), 4)
			var tangents: Array[Vector2] = []
			for i in range(n):
				tangents.append(_leaving_tangent(node_idx, incident[i], scale))
			var pairings := [[0, 1, 2, 3], [0, 2, 1, 3], [0, 3, 1, 2]]
			var best_score := INF
			var best_p := 0
			for p in range(3):
				var pr: Array = pairings[p]
				var score: float = tangents[pr[0]].dot(tangents[pr[1]]) + tangents[pr[2]].dot(tangents[pr[3]])
				if score < best_score:
					best_score = score
					best_p = p
			var bp: Array = pairings[best_p]
			add_crossing(node_idx, incident[bp[0]], incident[bp[1]], incident[bp[2]], incident[bp[3]])

	for dv in root.get("drop_offs", []):
		var colour := int(dv.get("colour", 0))
		var node_id := int(dv.get("node", -1))
		if node_map.has(node_id):
			add_drop_off(colour, node_map[node_id])

	for sv in root.get("spawns", []):
		var x := float(sv.get("x", 0.0)) * scale
		var y := float(sv.get("y", 0.0)) * scale
		add_spawn(Vector2(x, y), int(sv.get("colour", -1)))

	if root.has("car_count"):
		car_count = int(root["car_count"])
	else:
		car_count = spawns.size()
	return true


func _leaving_tangent(node_idx: int, seg_idx: int, scale: float) -> Vector2:
	var seg := segments[seg_idx]
	var from_a := seg.node_a == node_idx
	var sample_dist := minf(seg.length * 0.2, 3.0 * scale)
	var origin := world_pos_sd(seg_idx, 0.0 if from_a else seg.length)
	var sample := world_pos_sd(seg_idx, sample_dist if from_a else seg.length - sample_dist)
	var d := sample - origin
	var len := d.length()
	return d / len if len > 0.0 else Vector2.ZERO


## Fallback yard when no map can be loaded: a single straight line.
func build_default_yard() -> void:
	var n0 := add_node(Vector2(-5.0, 0.0))
	var n1 := add_node(Vector2(40.0, 0.0))
	add_segment(n0, n1)
