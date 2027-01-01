class_name TrackBuilder
extends RefCounted
## Generates the static 3D yard from a TrackGraph: ballast, sleepers, rails,
## buffer stops, switch posts, drop-off platforms, and surrounding scenery.
## All built procedurally so any map from the Shunt Level Editor works.

const Types := preload("res://scripts/game_types.gd")

const SAMPLE_STEP := 0.35
const SLEEPER_SPACING := 0.40
const GAUGE := 0.5
const RAIL_W := 0.055
const RAIL_H := 0.09
const BALLAST_H := 0.10
const BALLAST_TOP_HALF := 0.78
const BALLAST_BOT_HALF := 1.10


static func to3(p: Vector2, y: float = 0.0) -> Vector3:
	return Vector3(p.x, y, p.y)


## Sample a segment's polyline into [positions: PackedVector2Array, tangents: PackedVector2Array].
static func sample_segment(seg: TrackGraph.Segment, step: float) -> Array:
	var pts := seg.polyline
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	var n := maxi(2, int(ceil(total / step)) + 1)
	var pos := PackedVector2Array()
	var tan := PackedVector2Array()
	for k in range(n):
		var d := total * float(k) / float(n - 1)
		# walk polyline
		var remaining := d
		var p := pts[pts.size() - 1]
		var t := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
		for i in range(pts.size() - 1):
			var l := pts[i].distance_to(pts[i + 1])
			if remaining <= l or i + 2 == pts.size():
				var f := 0.0
				if l > 0.0:
					f = clampf(remaining / l, 0.0, 1.0)
				p = pts[i].lerp(pts[i + 1], f)
				if l > 0.0:
					t = (pts[i + 1] - pts[i]) / l
				break
			remaining -= l
		pos.append(p)
		tan.append(t)
	# Smooth tangents at interior polyline corners so rails don't kink.
	for k in range(1, n - 1):
		tan[k] = (tan[k - 1] + tan[k] + tan[k + 1]).normalized()
	return [pos, tan]


## Extrude a closed 2D profile (lateral offset, height) along a sampled path.
static func _extrude(st: SurfaceTool, pos: PackedVector2Array, tan: PackedVector2Array, profile: PackedVector2Array, smooth: bool) -> void:
	var n := pos.size()
	var m := profile.size()
	for k in range(n - 1):
		var p0 := pos[k]
		var p1 := pos[k + 1]
		var t0 := tan[k]
		var t1 := tan[k + 1]
		var n0 := Vector2(-t0.y, t0.x)   # left normal in the track plane
		var n1 := Vector2(-t1.y, t1.x)
		for j in range(m):
			var a := profile[j]
			var b := profile[(j + 1) % m]
			var v00 := to3(p0 + n0 * a.x, a.y)
			var v01 := to3(p0 + n0 * b.x, b.y)
			var v10 := to3(p1 + n1 * a.x, a.y)
			var v11 := to3(p1 + n1 * b.x, b.y)
			var face_n := (v10 - v00).cross(v01 - v00).normalized()
			if face_n.length_squared() < 0.5:
				face_n = Vector3.UP
			if smooth:
				# Profile-edge normals: perpendicular to the edge, pointing outward.
				var e := (b - a)
				var pn := Vector2(e.y, -e.x).normalized()
				var na := to3(n0 * pn.x, pn.y).normalized()
				var nb := to3(n1 * pn.x, pn.y).normalized()
				st.set_normal(na); st.add_vertex(v00)
				st.set_normal(nb); st.add_vertex(v01)
				st.set_normal(na); st.add_vertex(v10)
				st.set_normal(nb); st.add_vertex(v01)
				st.set_normal(nb); st.add_vertex(v11)
				st.set_normal(na); st.add_vertex(v10)
			else:
				st.set_normal(face_n)
				st.add_vertex(v00); st.add_vertex(v01); st.add_vertex(v10)
				st.add_vertex(v01); st.add_vertex(v11); st.add_vertex(v10)


## Builds everything static for the given track into `root`.
static func build(root: Node3D, track: TrackGraph, rng_seed: int = 1) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed

	var ballast_st := SurfaceTool.new()
	ballast_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rail_st := SurfaceTool.new()
	rail_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var sleeper_xforms: Array[Transform3D] = []

	var ballast_profile := PackedVector2Array([
		Vector2(-BALLAST_BOT_HALF, -0.02), Vector2(-BALLAST_TOP_HALF, BALLAST_H),
		Vector2(BALLAST_TOP_HALF, BALLAST_H), Vector2(BALLAST_BOT_HALF, -0.02),
	])
	var rail_profiles: Array[PackedVector2Array] = []
	for side: float in [-1.0, 1.0]:
		var cx: float = side * GAUGE * 0.5
		var y0 := BALLAST_H + 0.07   # sleeper top
		# Rail: foot, web, head (simplified I-profile as a polygon, wound CCW seen from +X along track)
		rail_profiles.append(PackedVector2Array([
			Vector2(cx - RAIL_W, y0), Vector2(cx - RAIL_W, y0 + 0.015),
			Vector2(cx - RAIL_W * 0.35, y0 + 0.03), Vector2(cx - RAIL_W * 0.6, y0 + RAIL_H - 0.03),
			Vector2(cx - RAIL_W * 0.6, y0 + RAIL_H), Vector2(cx + RAIL_W * 0.6, y0 + RAIL_H),
			Vector2(cx + RAIL_W * 0.6, y0 + RAIL_H - 0.03), Vector2(cx + RAIL_W * 0.35, y0 + 0.03),
			Vector2(cx + RAIL_W, y0 + 0.015), Vector2(cx + RAIL_W, y0),
		]))

	var sleeper_phase := 0.0
	for seg in track.segments:
		var sampled := sample_segment(seg, SAMPLE_STEP)
		var pos: PackedVector2Array = sampled[0]
		var tan: PackedVector2Array = sampled[1]
		_extrude(ballast_st, pos, tan, ballast_profile, false)
		for prof in rail_profiles:
			_extrude(rail_st, pos, tan, prof, false)

		# Sleepers at even spacing along this segment.
		var total := 0.0
		for i in range(pos.size() - 1):
			total += pos[i].distance_to(pos[i + 1])
		var d := SLEEPER_SPACING * 0.5
		while d < total - SLEEPER_SPACING * 0.25:
			var w := track.world_pos_sd(track.segments.find(seg), d)
			var a := track.track_angle_sd(track.segments.find(seg), d, 1)
			var xf := Transform3D(Basis(Vector3.UP, -a), to3(w, BALLAST_H + 0.035))
			sleeper_xforms.append(xf)
			d += SLEEPER_SPACING
		sleeper_phase += total

	var ballast_mi := MeshInstance3D.new()
	ballast_mi.name = "Ballast"
	ballast_mi.mesh = ballast_st.commit()
	ballast_mi.material_override = Materials.ballast()
	ballast_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ballast_mi)

	var rail_mi := MeshInstance3D.new()
	rail_mi.name = "Rails"
	rail_mi.mesh = rail_st.commit()
	rail_mi.material_override = Materials.steel()
	root.add_child(rail_mi)

	# Sleepers as one MultiMesh.
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var sleeper_mesh := BoxMesh.new()
	sleeper_mesh.size = Vector3(0.22, 0.07, 0.95)
	sleeper_mesh.material = Materials.wood()
	mm.mesh = sleeper_mesh
	mm.instance_count = sleeper_xforms.size()
	for i in range(sleeper_xforms.size()):
		mm.set_instance_transform(i, sleeper_xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Sleepers"
	mmi.multimesh = mm
	root.add_child(mmi)

	_build_buffers(root, track)
	_build_ground_and_scenery(root, track, rng)


## Buffer stops at every dead end, baked into one mesh.
static func _build_buffers(root: Node3D, track: TrackGraph) -> void:
	var beam_mat := Materials.solid(Color(0.75, 0.12, 0.10), 0.6, 0.2)
	var post_mat := Materials.dark_metal()
	var lamp_mat := Materials.emissive(Color(1.0, 0.15, 0.1), 3.0)
	var bk := MeshBaker.new()
	var y0 := BALLAST_H
	for node in track.dead_end_nodes():
		var segs := track.segments_at_node(node)
		if segs.is_empty():
			continue
		var si: int = segs[0]
		var seg := track.get_segment(si)
		var at_a := seg.node_a == node
		var ang := track.track_angle_sd(si, 0.0 if at_a else seg.length, -1 if at_a else 1)
		var xf := Transform3D(Basis(Vector3.UP, -ang), to3(track.get_node(node), 0.0))
		for z: float in [-0.32, 0.32]:
			bk.add(_box_mesh(Vector3(0.10, 0.42, 0.10)), xf * Transform3D(Basis.IDENTITY, Vector3(0.05, y0 + 0.21, z)), post_mat)
			bk.add(_box_mesh(Vector3(0.55, 0.08, 0.08)), xf * Transform3D(Basis.IDENTITY, Vector3(-0.22, y0 + 0.12, z)), post_mat)
		bk.add(_box_mesh(Vector3(0.10, 0.18, 0.80)), xf * Transform3D(Basis.IDENTITY, Vector3(0.14, y0 + 0.36, 0.0)), beam_mat)
		bk.add(_box_mesh(Vector3(0.05, 0.06, 0.06)), xf * Transform3D(Basis.IDENTITY, Vector3(0.2, y0 + 0.5, 0.0)), lamp_mat)
	if not bk._parts.is_empty():
		bk.commit(root, "Buffers")


static func _box_instance(parent: Node3D, size: Vector3, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh(size)
	mi.position = pos
	parent.add_child(mi)
	return mi


static func _box_mesh(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


static func _build_ground_and_scenery(root: Node3D, track: TrackGraph, rng: RandomNumberGenerator) -> void:
	var b := track.bounds()
	var margin := 60.0
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(b.size.x + margin * 2.0, b.size.y + margin * 2.0)
	plane.subdivide_depth = 1
	plane.subdivide_width = 1
	ground.mesh = plane
	ground.material_override = Materials.grass()
	ground.position = to3(b.get_center(), -0.03)
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ground)

	# Industrial sheds along the far edges of the yard. Placed before the trees
	# so their footprints (plus a canopy's worth of margin) can keep trees out.
	var shed_mats := [
		Materials.solid(Color(0.55, 0.56, 0.58), 0.8, 0.3),
		Materials.solid(Color(0.45, 0.40, 0.36), 0.85),
		Materials.solid(Color(0.36, 0.42, 0.48), 0.8, 0.2),
	]
	var roof_mat := Materials.solid(Color(0.28, 0.28, 0.30), 0.7, 0.4)
	var n_sheds := 10
	var shed_bk := MeshBaker.new()
	var no_tree_rects: Array[Rect2] = []
	for i in range(n_sheds):
		var edge := i % 4
		var t := rng.randf()
		var p: Vector2
		var ang: float
		var off := rng.randf_range(9.0, 14.0)
		match edge:
			0: p = Vector2(lerpf(b.position.x, b.end.x, t), b.position.y - off); ang = 0.0
			1: p = Vector2(lerpf(b.position.x, b.end.x, t), b.end.y + off); ang = 0.0
			2: p = Vector2(b.position.x - off, lerpf(b.position.y, b.end.y, t)); ang = PI * 0.5
			_: p = Vector2(b.end.x + off, lerpf(b.position.y, b.end.y, t)); ang = PI * 0.5
		var tp := track.nearest_track_pos(p)
		if track.world_pos(tp).distance_to(p) < 5.0:
			continue
		var w := rng.randf_range(5.0, 9.0)
		var dpt := rng.randf_range(3.0, 4.5)
		var h := rng.randf_range(2.0, 3.2)
		# Footprint in the ground plane; sheds are only ever axis-aligned.
		var fp := Vector2(w, dpt) if edge < 2 else Vector2(dpt, w)
		var rect := Rect2(p - fp * 0.5, fp)
		var overlaps := false
		for r in no_tree_rects:
			if r.intersects(rect.grow(1.0)):
				overlaps = true
				break
		if overlaps:
			continue
		var xf := Transform3D(Basis(Vector3.UP, ang), to3(p, 0.0))
		shed_bk.add(_box_mesh(Vector3(w, h, dpt)), xf * Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)), shed_mats[i % shed_mats.size()])
		shed_bk.add(_box_mesh(Vector3(w + 0.4, 0.15, dpt + 0.4)), xf * Transform3D(Basis.IDENTITY, Vector3(0, h + 0.075, 0)), roof_mat)
		shed_bk.add(_box_mesh(Vector3(w + 0.4, 0.5, 0.6)), xf * Transform3D(Basis.IDENTITY, Vector3(0, h + 0.35, 0)), roof_mat)
		no_tree_rects.append(rect.grow(2.2))
	if not shed_bk._parts.is_empty():
		shed_bk.commit(root, "Sheds")
	# The goods sheds behind each drop-off platform, which sit just outside
	# the tree's minimum track distance.
	var no_tree_points: Array[Vector2] = []
	for dz in track.drop_offs:
		no_tree_points.append(track.get_node(dz.node))

	# Trees: scattered around the yard, never within reach of the rails.
	var trunk_mm := MultiMesh.new()
	trunk_mm.transform_format = MultiMesh.TRANSFORM_3D
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.10
	trunk_mesh.bottom_radius = 0.16
	trunk_mesh.height = 1.0
	trunk_mesh.material = Materials.solid(Color(0.33, 0.24, 0.16), 0.95)
	trunk_mm.mesh = trunk_mesh
	var canopy_mm := MultiMesh.new()
	canopy_mm.transform_format = MultiMesh.TRANSFORM_3D
	canopy_mm.use_colors = true
	var canopy_mesh := SphereMesh.new()
	canopy_mesh.radius = 1.0
	canopy_mesh.height = 2.0
	canopy_mesh.radial_segments = 12
	canopy_mesh.rings = 6
	var canopy_mat := Materials.solid(Color(1, 1, 1), 0.95)
	canopy_mat.vertex_color_use_as_albedo = true
	canopy_mesh.material = canopy_mat
	canopy_mm.mesh = canopy_mesh

	var tree_xf: Array[Transform3D] = []
	var tree_col: Array[Color] = []
	var attempts := 0
	var want := int(clampf(b.get_area() / 30.0, 60.0, 260.0))
	var region := b.grow(16.0)
	while tree_xf.size() < want and attempts < want * 12:
		attempts += 1
		var p := Vector2(rng.randf_range(region.position.x, region.end.x), rng.randf_range(region.position.y, region.end.y))
		if b.grow(1.5).has_point(p):
			continue   # keep the yard itself clear
		var tp := track.nearest_track_pos(p)
		var dist := track.world_pos(tp).distance_to(p)
		if dist < 3.2:
			continue
		var blocked := false
		for r in no_tree_rects:
			if r.has_point(p):
				blocked = true
				break
		if not blocked:
			for q in no_tree_points:
				if q.distance_squared_to(p) < 7.0 * 7.0:
					blocked = true
					break
		if blocked:
			continue
		var s := rng.randf_range(0.8, 1.6)
		tree_xf.append(Transform3D(Basis().scaled(Vector3(s, s, s)), to3(p, 0.0)))
		var g := rng.randf_range(0.0, 1.0)
		tree_col.append(Color(0.18 + 0.12 * g, 0.38 + 0.22 * g, 0.14 + 0.08 * g))
	trunk_mm.instance_count = tree_xf.size()
	canopy_mm.instance_count = tree_xf.size()
	for i in range(tree_xf.size()):
		var xf := tree_xf[i]
		var s := xf.basis.get_scale().x
		trunk_mm.set_instance_transform(i, Transform3D(xf.basis, xf.origin + Vector3(0, 0.5 * s, 0)))
		canopy_mm.set_instance_transform(i, Transform3D(xf.basis.scaled(Vector3(1.0, 1.25, 1.0)), xf.origin + Vector3(0, 1.9 * s, 0)))
		canopy_mm.set_instance_color(i, tree_col[i])
	var trunks := MultiMeshInstance3D.new()
	trunks.name = "Trunks"
	trunks.multimesh = trunk_mm
	root.add_child(trunks)
	var canopies := MultiMeshInstance3D.new()
	canopies.name = "Canopies"
	canopies.multimesh = canopy_mm
	root.add_child(canopies)



## Visual for a drop-off zone: a lit platform pad around the node, a painted
## target on the ground and a small goods shed in the cargo colour set back
## from the rails. Returned node has set_state(active, colour_index).
class DropOffVisual:
	extends Node3D
	var pad: MeshInstance3D
	var ring: MeshInstance3D
	var shed_body: MeshInstance3D
	var shed_sign: MeshInstance3D
	var lamp: OmniLight3D
	var label: Label3D
	var pulse: float = 0.0

	func set_state(active: bool, colour_index: int) -> void:
		visible = active
		var c := Types.car_colour(colour_index)
		var pad_mat := StandardMaterial3D.new()
		pad_mat.albedo_color = Color(c.r, c.g, c.b, 0.55)
		pad_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		pad_mat.emission_enabled = true
		pad_mat.emission = c
		pad_mat.emission_energy_multiplier = 1.2
		pad_mat.roughness = 0.8
		pad.material_override = pad_mat
		ring.material_override = Materials.emissive(c.lightened(0.2), 2.5)
		shed_body.material_override = Materials.solid(c.darkened(0.15), 0.7)
		shed_sign.material_override = Materials.emissive(c.lightened(0.3), 1.5)
		lamp.light_color = c
		label.text = Types.CAR_COLOUR_NAMES[colour_index] if colour_index < Types.CAR_COLOUR_NAMES.size() else ""
		label.modulate = c.lightened(0.3)

	func tick(dt: float) -> void:
		pulse += dt
		var s := 1.0 + 0.04 * sin(pulse * 2.4)
		ring.scale = Vector3(s, 1.0, s)


static func make_drop_off(track: TrackGraph, dz: TrackGraph.DropOffZone) -> DropOffVisual:
	var v := DropOffVisual.new()
	v.name = "DropOff"
	var p := track.get_node(dz.node)
	# Orientation: along the track through this node.
	var segs := track.segments_at_node(dz.node)
	var ang := 0.0
	if not segs.is_empty():
		var si: int = segs[0]
		var seg := track.get_segment(si)
		ang = track.track_angle_sd(si, 0.0 if seg.node_a == dz.node else seg.length, 1)
	# Which side of the track has room for a platform? Probe perpendicular
	# offsets; another track closer than the probe means that side is taken.
	var normal := Vector2(-sin(ang), cos(ang))
	var side_clear := func(sgn: float) -> bool:
		for o: float in [1.4, 2.4, 3.4]:
			var probe := p + normal * (sgn * o)
			if track.world_pos(track.nearest_track_pos(probe)).distance_to(probe) < o - 0.35:
				return false
		return true
	var side := 0.0
	if side_clear.call(1.0):
		side = 1.0
	elif side_clear.call(-1.0):
		side = -1.0
	v.transform = Transform3D(Basis(Vector3.UP, -ang), TrackBuilder.to3(p, 0.0))
	if side < 0.0:
		# Mirror the platform to the other side of the rails.
		v.transform = v.transform * Transform3D(Basis.IDENTITY.scaled(Vector3(1.0, 1.0, -1.0)), Vector3.ZERO)
	var compact := side == 0.0

	# Translucent pad lying across the rails (just above the ballast).
	v.pad = MeshInstance3D.new()
	var pad_mesh := BoxMesh.new()
	pad_mesh.size = Vector3(4.6, 0.02, 2.4)
	v.pad.mesh = pad_mesh
	v.pad.position = Vector3(0.0, TrackBuilder.BALLAST_H + 0.005, 0.0)
	v.pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.add_child(v.pad)

	# Glowing ring marking the exact scoring spot.
	v.ring = MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = 1.05
	tor.outer_radius = 1.2
	tor.rings = 48
	tor.ring_segments = 8
	v.ring.mesh = tor
	v.ring.position = Vector3(0.0, TrackBuilder.BALLAST_H + 0.06, 0.0)
	v.ring.scale = Vector3(1.0, 0.35, 1.0)
	v.ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.add_child(v.ring)

	var bk := MeshBaker.new()
	var shed_o := Vector3(0.0, 0.35, 2.4)
	if compact:
		# No room beside the rails (parallel sidings): just a tall sign post.
		shed_o = Vector3(2.6, 0.0, 0.0)
		bk.box(Vector3(0.4, 0.12, 0.4), shed_o + Vector3(0.0, 0.06, 0.0), Materials.concrete())
		bk.cylinder(0.05, 2.2, shed_o + Vector3(0.0, 1.1, 0.0), Materials.dark_metal(), Vector3.UP, 8)
		bk.commit(v, "Post")
		v.shed_body = _box_instance(v, Vector3(0.9, 0.5, 0.08), shed_o + Vector3(0.0, 2.0, 0.0))
		v.shed_sign = _box_instance(v, Vector3(0.8, 0.12, 0.09), shed_o + Vector3(0.0, 2.32, 0.0))
	else:
		# Concrete loading platform beside the track, with the goods shed on it.
		var roof := Materials.solid(Color(0.25, 0.25, 0.27), 0.7, 0.3)
		bk.box(Vector3(4.2, 0.35, 1.5), Vector3(0.0, 0.175, 2.05), Materials.concrete())
		bk.box(Vector3(3.5, 0.12, 1.4), shed_o + Vector3(0.0, 1.56, 0.0), roof)
		bk.box(Vector3(3.5, 0.35, 0.5), shed_o + Vector3(0.0, 1.75, 0.0), roof)
		bk.box(Vector3(1.4, 1.1, 0.03), shed_o + Vector3(0.0, 0.6, -0.56), Materials.solid(Color(0.2, 0.2, 0.22), 0.6, 0.5))
		for x: float in [-1.9, 1.9]:
			bk.cylinder(0.04, 1.6, Vector3(x, 0.35 + 0.8, 1.5), Materials.dark_metal(), Vector3.UP, 8)
			bk.box(Vector3(0.22, 0.08, 0.22), Vector3(x, 0.35 + 1.62, 1.5), Materials.emissive(Color(1.0, 0.95, 0.8), 2.0))
		bk.commit(v, "Platform")
		# Recoloured parts stay separate: the shed walls and the sign strip.
		v.shed_body = _box_instance(v, Vector3(3.2, 1.5, 1.1), shed_o + Vector3(0.0, 0.75, 0.0))
		v.shed_sign = _box_instance(v, Vector3(2.6, 0.22, 0.04), shed_o + Vector3(0.0, 1.32, -0.57))
	v.lamp = OmniLight3D.new()
	v.lamp.position = Vector3(0.0, 1.4, 0.6) if not compact else Vector3(0.0, 1.2, 0.0)
	v.lamp.omni_range = 5.0
	v.lamp.light_energy = 1.2
	v.lamp.shadow_enabled = false
	v.add_child(v.lamp)

	v.label = Label3D.new()
	v.label.font_size = 80
	v.label.pixel_size = 0.005
	v.label.outline_size = 16
	v.label.outline_modulate = Color(0, 0, 0, 0.8)
	v.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	v.label.position = Vector3(0.0, 2.6, 2.4) if not compact else shed_o + Vector3(0.0, 2.9, 0.0)
	v.add_child(v.label)

	v.set_state(dz.active, dz.colour_index)
	return v


## A switch: a lever post with a lamp beside the points, and a flat arrow on
## the ballast pointing down the currently routed leg. update(sw, can_toggle).
class SwitchVisual:
	extends Node3D
	var lamp: MeshInstance3D
	var arrow: MeshInstance3D
	var node_pos: Vector2
	var track: TrackGraph
	var last_key: String = ""

	func update(sw: TrackGraph.SwitchInfo, can_toggle: bool) -> void:
		var key := "%s|%s" % [sw.reversed, can_toggle]
		if key == last_key:
			return
		last_key = key
		var leg := sw.reverse_segment if sw.reversed else sw.normal_segment
		var seg := track.get_segment(leg)
		var from_a := seg.node_a == sw.node
		var sample := track.world_pos_sd(leg, minf(1.2, seg.length) if from_a else seg.length - minf(1.2, seg.length))
		var d := sample - node_pos
		var ang := atan2(d.y, d.x)
		arrow.transform = Transform3D(Basis(Vector3.UP, -ang), TrackBuilder.to3(node_pos + d.normalized() * 0.75, TrackBuilder.BALLAST_H + 0.085))
		var c := Color(0.35, 1.0, 0.35) if can_toggle else Color(1.0, 0.25, 0.2)
		arrow.material_override = Materials.emissive(c, 1.6)
		lamp.material_override = Materials.emissive(c, 3.0)


static func make_switch(track: TrackGraph, sw: TrackGraph.SwitchInfo) -> SwitchVisual:
	var v := SwitchVisual.new()
	v.name = "Switch"
	v.track = track
	v.node_pos = track.get_node(sw.node)
	v.position = TrackBuilder.to3(v.node_pos, 0.0)

	# Flat arrow strip between the rails along the routed leg.
	v.arrow = MeshInstance3D.new()
	var am := BoxMesh.new()
	am.size = Vector3(1.1, 0.02, 0.12)
	v.arrow.mesh = am
	v.arrow.top_level = true
	v.arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.add_child(v.arrow)

	# Lever post beside the stem, offset perpendicular to the stem tangent.
	var stem := track.get_segment(sw.stem_segment)
	var from_a := stem.node_a == sw.node
	var ang := track.track_angle_sd(sw.stem_segment, 0.0 if from_a else stem.length, 1)
	var side := Vector2(-sin(ang), cos(ang)) * 1.25
	var post_at := v.node_pos + Vector2(cos(ang), sin(ang)) * (0.6 if from_a else -0.6) + side
	var post := Node3D.new()
	post.position = TrackBuilder.to3(post_at - v.node_pos, 0.0)
	v.add_child(post)
	var bk := MeshBaker.new()
	bk.box(Vector3(0.3, 0.12, 0.3), Vector3(0, 0.06, 0), Materials.concrete())
	bk.cylinder(0.035, 0.9, Vector3(0, 0.12 + 0.45, 0), Materials.dark_metal(), Vector3.UP, 8)
	bk.box(Vector3(0.05, 0.4, 0.05), Vector3(0.12, 0.5, 0), Materials.solid(Color(0.85, 0.1, 0.1), 0.5, 0.3), Basis(Vector3.BACK, -0.5))
	bk.commit(post, "Post")
	v.lamp = MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = 0.11
	lm.height = 0.22
	v.lamp.mesh = lm
	v.lamp.position = Vector3(0, 1.1, 0)
	v.lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	post.add_child(v.lamp)
	return v
