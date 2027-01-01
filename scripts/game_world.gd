class_name GameWorld
extends Node3D
## The 3D view of one game: owns the GameState, builds the yard, keeps the
## vehicle nodes in sync with the simulation, drives effects and audio, and
## frames the whole yard with a single fixed camera.

const Types := preload("res://scripts/game_types.gd")

signal game_finished

var state: GameState
var input_manager: InputManager
## Online client: the state is written from server snapshots by NetClient
## instead of being simulated here.
var remote: bool = false
var remote_switch_ok: PackedByteArray = PackedByteArray()
var sound: SoundManager
var camera: Camera3D
var sun: DirectionalLight3D

var _loco_nodes: Dictionary = {}       # slot -> Node3D
var _car_nodes: Dictionary = {}        # car id -> Node3D
var _car_seen: Dictionary = {}
var _drop_off_visuals: Array[TrackBuilder.DropOffVisual] = []
var _switch_visuals: Array[TrackBuilder.SwitchVisual] = []
var _rings: Array[MeshInstance3D] = []
var _ring_mats: Array[StandardMaterial3D] = []
var _fx_root: Node3D
var _time: float = 0.0
var _end_timer: float = 0.0
var _paused_for_end: bool = false
var _was_over: bool = false
var _profile: bool = OS.get_environment("SHUNT_STATS") != ""
var _prof_acc: Array = [0, 0, 0, 0]
var _prof_n: int = 0

const TIME_OF_DAY_WARM := true


func setup(num_players: int, map_json: String, mode: int, human_slots: Array[bool], im: InputManager, volume: float) -> void:
	input_manager = im
	state = GameState.new(num_players, map_json, mode)
	for i in range(num_players):
		if i < human_slots.size() and human_slots[i]:
			state.spawn_player(i, i)

	_build_environment()
	var yard := Node3D.new()
	yard.name = "Yard"
	add_child(yard)
	TrackBuilder.build(yard, state.track, hash(map_json.substr(0, 64)))

	for dz in state.track.drop_offs:
		var v := TrackBuilder.make_drop_off(state.track, dz)
		add_child(v)
		_drop_off_visuals.append(v)

	for sw in state.track.switches:
		var v := TrackBuilder.make_switch(state.track, sw)
		add_child(v)
		_switch_visuals.append(v)

	_fx_root = Node3D.new()
	_fx_root.name = "FX"
	add_child(_fx_root)

	for p in state.players:
		var label := ("P%d" % (p.slot + 1)) if p.controller_index >= 0 else "AI"
		var loco := VehicleFactory.make_locomotive(p.colour, label)
		loco.name = "Loco%d" % p.slot
		# The floating name tag is only shown on the title-screen line-up;
		# in play the engine colour and the HUD identify each slot.
		(loco.get_meta("label") as Label3D).visible = false
		add_child(loco)
		_loco_nodes[p.slot] = loco

		var ring := MeshInstance3D.new()
		var tor := TorusMesh.new()
		tor.inner_radius = 0.62
		tor.outer_radius = 0.78
		tor.rings = 40
		tor.ring_segments = 6
		ring.mesh = tor
		var rm := StandardMaterial3D.new()
		rm.albedo_color = p.colour
		rm.emission_enabled = true
		rm.emission = p.colour
		rm.emission_energy_multiplier = 2.0
		rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring.material_override = rm
		ring.scale = Vector3(1.0, 0.4, 1.0)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.visible = false
		add_child(ring)
		_rings.append(ring)
		_ring_mats.append(rm)

	sound = SoundManager.new()
	sound.name = "Sound"
	add_child(sound)
	sound.set_volume(volume)

	_build_camera()
	if remote:
		state.cars = []
	_sync_cars(true)
	_sync_vehicles(0.0)


func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.25, 0.45, 0.78)
	sky_mat.sky_horizon_color = Color(0.62, 0.70, 0.82)
	sky_mat.ground_bottom_color = Color(0.2, 0.2, 0.18)
	sky_mat.ground_horizon_color = Color(0.6, 0.62, 0.6)
	sky_mat.sun_angle_max = 20.0
	sky_mat.sun_curve = 0.2
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.55
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.6
	env.ssil_enabled = false
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.05
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = true
	env.fog_light_color = Color(0.75, 0.8, 0.88)
	env.fog_density = 0.0005
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.3
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.08
	if OS.get_environment("SHUNT_LOWFX") != "":   # dev hook: isolate post-processing cost
		env.ssao_enabled = false
		env.glow_enabled = false
		env.fog_enabled = false
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-48.0, 32.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.84) if TIME_OF_DAY_WARM else Color.WHITE
	sun.light_energy = 1.9
	sun.shadow_enabled = OS.get_environment("SHUNT_LOWFX") == ""
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 130.0
	sun.directional_shadow_split_1 = 0.35
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.02
	sun.shadow_normal_bias = 1.2
	add_child(sun)

	# Soft fill from the opposite side so shadowed faces aren't black.
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-30.0, -140.0, 0.0)
	fill.light_color = Color(0.7, 0.8, 1.0)
	fill.light_energy = 0.25
	fill.shadow_enabled = false
	add_child(fill)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = 38.0
	camera.near = 0.5
	camera.far = 400.0
	add_child(camera)
	camera.current = true
	fit_camera()
	get_viewport().size_changed.connect(fit_camera)


## Place the fixed camera so the entire yard fits the viewport: pitched down
## from the south edge, pulled back until every corner of the yard's bounds
## projects inside a margin.
func fit_camera() -> void:
	var b := state.track.bounds().grow(2.0)
	var centre := Vector3(b.get_center().x, 0.0, b.get_center().y)
	var pitch := deg_to_rad(52.0)
	var dir := Vector3(0.0, sin(pitch), cos(pitch)).normalized()   # from target toward camera

	var vp := get_viewport().get_visible_rect().size
	var aspect := vp.x / maxf(1.0, vp.y)
	var tan_v := tan(deg_to_rad(camera.fov) * 0.5)
	var tan_h := tan_v * aspect

	var corners: Array[Vector3] = []
	for x in [b.position.x, b.end.x]:
		for z in [b.position.y, b.end.y]:
			for y in [0.0, 1.2]:
				corners.append(Vector3(x, y, z))

	var lo := 5.0
	var hi := 600.0
	for _i in range(40):
		var mid := (lo + hi) * 0.5
		var xf := Transform3D(Basis.IDENTITY, centre + dir * mid).looking_at(centre, Vector3.UP)
		var inv := xf.affine_inverse()
		var ok := true
		for c in corners:
			var l := inv * c
			if l.z >= -0.1:
				ok = false
				break
			var nx := l.x / (-l.z * tan_h)
			var ny := l.y / (-l.z * tan_v)
			if absf(nx) > 0.97 or absf(ny) > 0.95:
				ok = false
				break
		if ok:
			hi = mid
		else:
			lo = mid
	if OS.get_environment("SHUNT_CAM_DIST") != "":   # dev hook: zoom in to inspect detail
		hi = float(OS.get_environment("SHUNT_CAM_DIST"))
		if OS.get_environment("SHUNT_CAM_AT") != "":
			var parts := OS.get_environment("SHUNT_CAM_AT").split(",")
			centre = Vector3(float(parts[0]), 0.0, float(parts[1]))
	camera.transform = Transform3D(Basis.IDENTITY, centre + dir * hi).looking_at(centre, Vector3.UP)


func _process(dt: float) -> void:
	if state == null:
		return
	_time += dt

	var was_over := _was_over
	var t0 := Time.get_ticks_usec()
	if not remote:
		var inputs: Array = []
		for p in state.players:
			if p.controller_index >= 0:
				inputs.append(input_manager.sample(p.slot))
			else:
				inputs.append(null)
		state.update(dt, inputs)
	var t1 := Time.get_ticks_usec()
	_sync_cars(false)
	_sync_vehicles(dt)
	var t2 := Time.get_ticks_usec()
	_sync_switches()
	var t3 := Time.get_ticks_usec()
	_sync_drop_offs(dt)
	_handle_events()
	if remote:
		state.sound_events = []
		state.delivery_events = []
	_drive_audio()
	var t4 := Time.get_ticks_usec()
	if _profile:
		_prof_acc[0] += t1 - t0; _prof_acc[1] += t2 - t1; _prof_acc[2] += t3 - t2; _prof_acc[3] += t4 - t3
		_prof_n += 1
		if _prof_n >= 120:
			print("world: sim=%.2fms vehicles=%.2fms switches=%.2fms misc=%.2fms" % [_prof_acc[0] / 1000.0 / _prof_n, _prof_acc[1] / 1000.0 / _prof_n, _prof_acc[2] / 1000.0 / _prof_n, _prof_acc[3] / 1000.0 / _prof_n])
			_prof_acc = [0, 0, 0, 0]
			_prof_n = 0

	for v in _drop_off_visuals:
		v.tick(dt)

	if state.game_over and not was_over:
		_end_timer = 0.0
		sound.stop_all_engines()
	if state.game_over:
		_end_timer += dt
	_was_over = state.game_over


## Update a slot's locomotive label text (online names, or "AI" when a
## player drops out). Hidden in play, kept current in case it's shown again.
func set_slot_label(slot: int, text: String) -> void:
	var loco: Node3D = _loco_nodes.get(slot, null)
	if loco != null:
		(loco.get_meta("label") as Label3D).text = text


func _sync_cars(initial: bool) -> void:
	# Create nodes for new cars, remove nodes for delivered ones.
	_car_seen.clear()
	for c in state.cars:
		_car_seen[c.id] = true
		var existing: Node3D = _car_nodes.get(c.id, null)
		if existing != null and existing.get_meta("colour", -1) != c.colour:
			existing.queue_free()
			_car_nodes.erase(c.id)
			existing = null
		if existing == null:
			var n := VehicleFactory.make_car(c.colour, c.id)
			n.name = "Car%d" % c.id
			n.set_meta("colour", c.colour)
			add_child(n)
			_car_nodes[c.id] = n
	for id in _car_nodes.keys():
		if not _car_seen.has(id):
			var n: Node3D = _car_nodes[id]
			n.queue_free()
			_car_nodes.erase(id)


func _place_vehicle(n: Node3D, world: Vector2, angle: float, _dt: float, _speed: float) -> void:
	var target := Transform3D(VehicleFactory.heading_basis(angle), TrackBuilder.to3(world, TrackBuilder.BALLAST_H + 0.07 + TrackBuilder.RAIL_H))
	n.transform = target


func _sync_vehicles(dt: float) -> void:
	var track := state.track
	for p in state.players:
		var loco: Node3D = _loco_nodes[p.slot]
		var w := track.world_pos(p.pos)
		var ang := track.track_angle(p.pos, p.dir)
		_place_vehicle(loco, w, ang, dt, p.speed)

		# Smoke: more with speed, darker when boosting; drifts with the wind.
		var smoke: GPUParticles3D = loco.get_meta("smoke")
		var speed01 := minf(1.0, absf(p.speed) / Types.ENGINE_TOP_SPEED)
		smoke.amount_ratio = 0.12 + 0.88 * speed01
		var pm: ParticleProcessMaterial = smoke.process_material
		pm.gravity = Vector3(state.wind.x * 0.9, 0.12, state.wind.y * 0.9)
		pm.initial_velocity_max = 1.2 + speed01 * 1.0
		var ramp: Gradient = smoke.get_meta("ramp")
		var grey := 0.16 if p.boosting else 0.42
		var mid := ramp.get_color(1)
		var target := Color(grey, grey, grey, 0.7 if p.boosting else 0.55)
		ramp.set_color(1, mid.lerp(target, minf(1.0, 6.0 * dt)))

		# Coupled cars ride rigidly with the engine.
		for i in range(p.front_cars.size()):
			var n: Node3D = _car_nodes.get(p.front_cars[i], null)
			if n != null:
				_place_vehicle(n, state.car_world_pos(p, true, i), state.car_angle(p, true, i), dt, p.speed)
		for i in range(p.rear_cars.size()):
			var n: Node3D = _car_nodes.get(p.rear_cars[i], null)
			if n != null:
				_place_vehicle(n, state.car_world_pos(p, false, i), state.car_angle(p, false, i), dt, p.speed)

		# Switch ring
		var ring := _rings[p.slot]
		if p.ring_switch >= 0:
			ring.visible = true
			var np := track.get_node(p.ring_switch)
			ring.position = TrackBuilder.to3(np, TrackBuilder.BALLAST_H + 0.12)
			var pulse := 1.0 + 0.06 * sin(_time * 5.0)
			ring.scale = Vector3(pulse, 0.4, pulse)
			var a := 0.95 if p.ring_flippable else 0.35
			var c := p.colour
			_ring_mats[p.slot].albedo_color = Color(c.r, c.g, c.b, a)
			_ring_mats[p.slot].emission_energy_multiplier = 2.2 if p.ring_flippable else 0.6
		else:
			ring.visible = false

	for c in state.cars:
		if not c.free:
			continue
		var n: Node3D = _car_nodes.get(c.id, null)
		if n == null:
			continue
		var b := state.physics.find_body(c.body_id)
		var spd := b.speed if b != null else 0.0
		_place_vehicle(n, track.world_pos(c.pos), track.track_angle(c.pos, c.dir), dt, spd)


func _sync_switches() -> void:
	var sws := state.track.switches
	for i in range(sws.size()):
		var ok: bool
		if remote:
			ok = i < remote_switch_ok.size() and remote_switch_ok[i] != 0
		else:
			ok = state.can_toggle_switch(sws[i].node)
		_switch_visuals[i].update(sws[i], ok)


func _sync_drop_offs(_dt: float) -> void:
	var dzs := state.track.drop_offs
	for i in range(dzs.size()):
		var v := _drop_off_visuals[i]
		var key := "%s|%d" % [dzs[i].active, dzs[i].colour_index]
		if v.get_meta("key", "") != key:
			v.set_meta("key", key)
			v.set_state(dzs[i].active, dzs[i].colour_index)


func _handle_events() -> void:
	for ev in state.sound_events:
		match ev.type:
			GameState.SoundType.COUPLE:
				sound.play(ev.type, ev.world_pos, 0.7)
				_spawn_sparks(ev.world_pos, Color(1.0, 0.85, 0.5), 18, 0.35)
			GameState.SoundType.UNCOUPLE:
				sound.play(ev.type, ev.world_pos, 0.9)
				_spawn_sparks(ev.world_pos, Color(0.9, 0.9, 0.9), 14, 0.5)
			GameState.SoundType.COLLISION:
				sound.play(ev.type, ev.world_pos, 0.6)
				_spawn_sparks(ev.world_pos, Color(1.0, 0.6, 0.2), 40, 0.6)
			GameState.SoundType.SCORE:
				sound.play(ev.type, ev.world_pos, 0.7)
			GameState.SoundType.POINTS:
				sound.play(ev.type, ev.world_pos, 0.9)
			_:
				pass
	for d in state.delivery_events:
		var colour: Color = Types.SLOT_COLOURS[d.player_slot % Types.SLOT_COLOURS.size()]
		_spawn_sparks(d.world_pos, colour, 60, 1.0)
		_spawn_score_popup(d.world_pos, "+%d" % d.points, colour)


func _spawn_sparks(world: Vector2, colour: Color, count: int, size: float) -> void:
	var p := GPUParticles3D.new()
	p.one_shot = true
	p.emitting = true
	p.amount = count
	p.lifetime = 0.9
	p.explosiveness = 0.95
	p.local_coords = false
	p.position = TrackBuilder.to3(world, 0.5)
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 80.0
	pm.initial_velocity_min = 1.5 * size + 0.5
	pm.initial_velocity_max = 3.5 * size + 1.0
	pm.gravity = Vector3(0, -6.0, 0)
	pm.scale_min = 0.05 * size + 0.03
	pm.scale_max = 0.12 * size + 0.05
	var g := Gradient.new()
	g.set_color(0, Color(colour.r, colour.g, colour.b, 1.0))
	g.set_color(1, Color(colour.r, colour.g, colour.b, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var mat := Materials.soft_particle(Color.WHITE).duplicate()
	mat.emission_enabled = true
	mat.emission = colour
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = mat
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fx_root.add_child(p)
	p.finished.connect(p.queue_free)


func _spawn_score_popup(world: Vector2, text: String, colour: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 140
	l.pixel_size = 0.006
	l.outline_size = 24
	l.modulate = colour.lightened(0.3)
	l.outline_modulate = Color(0, 0, 0, 0.9)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.position = TrackBuilder.to3(world, 1.6)
	_fx_root.add_child(l)
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", 4.2, 1.6).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(l, "modulate:a", 0.0, 1.6).set_ease(Tween.EASE_IN).set_delay(0.4)
	tw.tween_property(l, "outline_modulate:a", 0.0, 1.6).set_ease(Tween.EASE_IN).set_delay(0.4)
	tw.chain().tween_callback(l.queue_free)


func _drive_audio() -> void:
	var over := state.game_over
	for i in range(SoundManager.MAX_ENGINES):
		if not over and i < state.players.size():
			var p := state.players[i]
			var speed01 := minf(1.0, absf(p.speed) / Types.ENGINE_TOP_SPEED)
			var w := state.track.world_pos(p.pos)
			sound.set_engine(i, true, speed01, w, p.boosting)
			sound.set_horn(i, p.horn_held, w)
		else:
			sound.set_engine(i, false, 0.0, Vector2.ZERO, false)
			sound.set_horn(i, false, Vector2.ZERO)


func end_timer() -> float:
	return _end_timer
