class_name VehicleFactory
extends RefCounted
## Builds the 3D locomotives and freight cars out of primitive parts, baked
## into a single mesh per vehicle so a full yard stays cheap to draw.
##
## Every vehicle is a Node3D whose local +X axis runs along the track toward
## its "front" and whose origin sits at rail height on the track centreline.

const Types := preload("res://scripts/game_types.gd")

const WHEEL_RADIUS := 0.13
const DECK_Y := 0.30          # top of the underframe
const GAUGE := 0.5


## Two two-axle trucks with wheels.
static func _running_gear(bk: MeshBaker, truck_x: float, axle_spacing: float) -> void:
	var wheel_mat := Materials.dark_metal()
	var frame_mat := Materials.solid(Color(0.16, 0.16, 0.17), 0.7, 0.4)
	for tx: float in [-truck_x, truck_x]:
		for z: float in [-GAUGE * 0.5 - 0.05, GAUGE * 0.5 + 0.05]:
			bk.box(Vector3(axle_spacing + 0.22, 0.09, 0.04), Vector3(tx, WHEEL_RADIUS + 0.02, z), frame_mat)
		bk.box(Vector3(0.12, 0.06, GAUGE + 0.14), Vector3(tx, WHEEL_RADIUS + 0.08, 0.0), frame_mat)
		for ax: float in [-axle_spacing * 0.5, axle_spacing * 0.5]:
			bk.cylinder(0.025, GAUGE + 0.08, Vector3(tx + ax, WHEEL_RADIUS, 0.0), wheel_mat, Vector3.BACK, 8)
			for z: float in [-GAUGE * 0.5, GAUGE * 0.5]:
				bk.cylinder(WHEEL_RADIUS, 0.05, Vector3(tx + ax, WHEEL_RADIUS, z), wheel_mat, Vector3.BACK, 14)


static func _couplers(bk: MeshBaker, half_len: float) -> void:
	var mat := Materials.dark_metal()
	for sx: float in [-1.0, 1.0]:
		bk.box(Vector3(0.14, 0.06, 0.06), Vector3(sx * (half_len + 0.05), DECK_Y - 0.06, 0.0), mat)
		bk.box(Vector3(0.05, 0.10, 0.10), Vector3(sx * (half_len + 0.12), DECK_Y - 0.06, 0.0), mat)


## A diesel switcher in the player's colour. Extras: meta "smoke"
## (GPUParticles3D at the exhaust) and meta "label" (Label3D).
static func make_locomotive(colour: Color, label_text: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Locomotive"
	var bk := MeshBaker.new()
	var body_mat := Materials.solid(colour, 0.45, 0.15)
	var trim_mat := Materials.solid(colour.darkened(0.45), 0.5, 0.2)
	var dark := Materials.dark_metal()
	var yellow := Materials.solid(Color(0.95, 0.8, 0.15), 0.6)
	var rail_mat := Materials.steel()
	var glass := Materials.glass()

	var half_len := 0.72
	# Underframe / deck
	bk.box(Vector3(half_len * 2.0, 0.08, 0.66), Vector3(0.0, DECK_Y - 0.04, 0.0), dark)
	for z: float in [-0.30, 0.30]:
		bk.box(Vector3(half_len * 2.0 - 0.1, 0.02, 0.07), Vector3(0.0, DECK_Y + 0.01, z), Materials.solid(Color(0.3, 0.3, 0.3), 0.9))
	for sx: float in [-1.0, 1.0]:
		bk.box(Vector3(0.06, 0.18, 0.62), Vector3(sx * (half_len - 0.03), DECK_Y - 0.12, 0.0), yellow)

	# Long hood (front)
	var hood_len := 0.86
	var hood_h := 0.36
	var hood_x := 0.20
	bk.box(Vector3(hood_len, hood_h, 0.48), Vector3(hood_x, DECK_Y + hood_h * 0.5, 0.0), body_mat)
	bk.box(Vector3(hood_len - 0.08, 0.05, 0.34), Vector3(hood_x, DECK_Y + hood_h + 0.025, 0.0), trim_mat)
	bk.box(Vector3(0.03, hood_h - 0.10, 0.36), Vector3(hood_x + hood_len * 0.5 + 0.005, DECK_Y + hood_h * 0.5, 0.0), dark)
	for z: float in [-0.31, 0.31]:
		bk.cylinder(0.012, hood_len, Vector3(hood_x, DECK_Y + 0.30, z), rail_mat, Vector3.RIGHT, 6)
		for x: float in [hood_x - hood_len * 0.42, hood_x, hood_x + hood_len * 0.42]:
			bk.cylinder(0.01, 0.30, Vector3(x, DECK_Y + 0.15, z), rail_mat, Vector3.UP, 6)

	# Cab
	var cab_len := 0.42
	var cab_h := 0.56
	var cab_x := -0.40
	bk.box(Vector3(cab_len, cab_h, 0.62), Vector3(cab_x, DECK_Y + cab_h * 0.5, 0.0), body_mat)
	bk.box(Vector3(cab_len + 0.06, 0.05, 0.68), Vector3(cab_x, DECK_Y + cab_h + 0.025, 0.0), trim_mat)
	for z: float in [-0.311, 0.311]:
		bk.box(Vector3(cab_len - 0.12, 0.22, 0.01), Vector3(cab_x, DECK_Y + cab_h - 0.18, z), glass)
	bk.box(Vector3(0.01, 0.20, 0.46), Vector3(cab_x + cab_len * 0.5 + 0.001, DECK_Y + cab_h - 0.17, 0.0), glass)
	bk.box(Vector3(0.01, 0.20, 0.46), Vector3(cab_x - cab_len * 0.5 - 0.001, DECK_Y + cab_h - 0.17, 0.0), glass)

	# Short hood (rear)
	bk.box(Vector3(0.20, 0.26, 0.46), Vector3(-0.71 + 0.10, DECK_Y + 0.13, 0.0), body_mat)

	# Exhaust stack
	var stack_x := hood_x + 0.12
	var stack_top := DECK_Y + hood_h + 0.05 + 0.14
	bk.cylinder(0.055, 0.14, Vector3(stack_x, stack_top - 0.07, 0.0), dark, Vector3.UP, 10)

	# Horn on the cab roof
	bk.cylinder(0.03, 0.14, Vector3(cab_x + 0.1, DECK_Y + cab_h + 0.08, 0.12), rail_mat, Vector3.RIGHT, 6)

	# Headlights (front) and tail lamp (rear)
	bk.box(Vector3(0.02, 0.07, 0.07), Vector3(hood_x + hood_len * 0.5 + 0.02, DECK_Y + hood_h - 0.08, 0.0), Materials.emissive(Color(1.0, 0.95, 0.8), 4.0))
	bk.box(Vector3(0.02, 0.06, 0.06), Vector3(-half_len - 0.01, DECK_Y + 0.26, 0.0), Materials.emissive(Color(1.0, 0.3, 0.2), 2.0))

	# Colour band along the skirt
	bk.box(Vector3(half_len * 2.0 - 0.2, 0.04, 0.70), Vector3(0.0, DECK_Y + 0.05, 0.0), Materials.solid(colour.lightened(0.35), 0.5))

	_couplers(bk, half_len)
	_running_gear(bk, 0.42, 0.30)
	bk.commit(root, "Body")

	var smoke := _make_smoke(Vector3(stack_x, stack_top, 0.0))
	root.add_child(smoke)
	root.set_meta("smoke", smoke)

	var spot := SpotLight3D.new()
	spot.position = Vector3(hood_x + hood_len * 0.5 + 0.03, DECK_Y + hood_h - 0.08, 0.0)
	spot.rotation.y = -PI * 0.5
	spot.rotation.x = -0.12
	spot.spot_range = 9.0
	spot.spot_angle = 22.0
	spot.light_energy = 1.6
	spot.light_color = Color(1.0, 0.95, 0.8)
	spot.shadow_enabled = false
	root.add_child(spot)

	var label := Label3D.new()
	label.text = label_text
	label.font_size = 30
	label.pixel_size = 0.0009
	label.fixed_size = true
	label.outline_size = 10
	label.modulate = colour.lightened(0.2)
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0.0, 1.55, 0.0)
	root.add_child(label)
	root.set_meta("label", label)

	return root


static func _make_smoke(at: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.position = at
	p.amount = 110
	p.lifetime = 2.4
	p.preprocess = 1.0
	p.local_coords = false
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 14.0
	pm.initial_velocity_min = 0.7
	pm.initial_velocity_max = 1.2
	pm.gravity = Vector3(0, 0.12, 0)
	pm.damping_min = 0.6
	pm.damping_max = 0.9
	pm.scale_min = 0.18
	pm.scale_max = 0.30
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 0.3))
	sc.add_point(Vector2(1.0, 1.6))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	var grad := Gradient.new()
	grad.set_color(0, Color(0.42, 0.42, 0.42, 0.0))
	grad.add_point(0.12, Color(0.42, 0.42, 0.42, 0.55))
	grad.set_color(grad.get_point_count() - 1, Color(0.5, 0.5, 0.5, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.04
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.5, 0.5)
	quad.material = Materials.soft_particle(Color(1, 1, 1, 1))
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.set_meta("ramp", grad)
	return p


## A freight car in one of the four cargo colours. Two body styles so a
## yard full of cars doesn't look like clones; style is picked by id.
static func make_car(colour_index: int, style_seed: int) -> Node3D:
	var root := Node3D.new()
	root.name = "Car"
	var bk := MeshBaker.new()
	var colour := Types.car_colour(colour_index)
	var body_mat := Materials.solid(colour, 0.6, 0.05)
	var trim_mat := Materials.solid(colour.darkened(0.4), 0.7)
	var dark := Materials.dark_metal()
	var half_len := 0.72

	bk.box(Vector3(half_len * 2.0, 0.07, 0.62), Vector3(0.0, DECK_Y - 0.035, 0.0), dark)
	_couplers(bk, half_len)

	if style_seed % 3 == 2:
		# Tank car
		var tank_r := 0.27
		bk.cylinder(tank_r, 1.30, Vector3(0.0, DECK_Y + tank_r + 0.04, 0.0), body_mat, Vector3.RIGHT, 20)
		for sx: float in [-0.65, 0.65]:
			bk.sphere(tank_r, Vector3(sx, DECK_Y + tank_r + 0.04, 0.0), body_mat, Vector3(0.35, 1.0, 1.0))
		for sx: float in [-0.42, 0.42]:
			bk.box(Vector3(0.10, 0.34, 0.60), Vector3(sx, DECK_Y + 0.17, 0.0), trim_mat)
		bk.cylinder(0.09, 0.10, Vector3(0.0, DECK_Y + tank_r * 2.0 + 0.08, 0.0), trim_mat, Vector3.UP, 12)
		bk.box(Vector3(0.9, 0.015, 0.24), Vector3(0.0, DECK_Y + tank_r * 2.0 + 0.05, 0.0), dark)
	else:
		# Box car (ribbed on style 1)
		var body_h := 0.52
		bk.box(Vector3(1.36, body_h, 0.60), Vector3(0.0, DECK_Y + body_h * 0.5, 0.0), body_mat)
		bk.box(Vector3(1.40, 0.05, 0.64), Vector3(0.0, DECK_Y + body_h + 0.025, 0.0), trim_mat)
		var door_mat := Materials.solid(colour.darkened(0.25), 0.65)
		for z: float in [-0.305, 0.305]:
			bk.box(Vector3(0.36, body_h - 0.10, 0.012), Vector3(0.0, DECK_Y + body_h * 0.5 - 0.02, z), door_mat)
			if style_seed % 3 == 1:
				for x: float in [-0.58, -0.40, 0.40, 0.58]:
					bk.box(Vector3(0.025, body_h - 0.06, 0.02), Vector3(x, DECK_Y + body_h * 0.5, z), trim_mat)
		for sx: float in [-0.69, 0.69]:
			bk.box(Vector3(0.02, body_h - 0.1, 0.16), Vector3(sx, DECK_Y + body_h * 0.5, 0.18), dark)

	_running_gear(bk, 0.44, 0.28)
	bk.commit(root, "Body")
	return root


## The standard facing: local +X along heading `angle` (radians in the 2D
## track plane, measured from +X toward +Y which maps onto +Z).
static func heading_basis(angle: float) -> Basis:
	return Basis(Vector3.UP, -angle)
