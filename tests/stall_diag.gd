extends SceneTree
const Types := preload("res://scripts/game_types.gd")
func _init() -> void:
	var name: String = OS.get_environment("MAP") if OS.get_environment("MAP") != "" else "Santa Fe"
	var json := FileAccess.get_file_as_string("res://maps/%s.json" % name)
	var gs := GameState.new(4, json, Types.GameMode.CLASSIC)
	var still := [0.0, 0.0, 0.0, 0.0]
	var steps := 0
	var dt := 1.0 / 60.0
	while not gs.game_over and steps < 60 * 300:
		gs.update(dt, [])
		steps += 1
		for p in gs.players:
			if absf(p.speed) < 0.05 and not p.ai.waiting:
				still[p.slot] += dt
			else:
				still[p.slot] = 0.0
			if still[p.slot] > 25.0:
				_dump(gs, p, steps)
				quit(0)
				return
	print("no stall; over=%s steps=%d" % [gs.game_over, steps])
	quit(0)

func _dump(gs: GameState, p: Types.Player, steps: int) -> void:
	var t := gs.track
	var b := p.ai
	print("STALL at t=%.0fs: P%d state=%d pos=s%d/%.1f dir=%d world=%s carry=%d cars=%d/%d tgt=s%d/%.1f path=%s pathdir=%d dirsign=%d ring=%d flip=%s" % [steps / 60.0, p.slot, b.state, p.pos.segment, p.pos.distance, p.dir, t.world_pos(p.pos), p.carry_colour, p.front_cars.size(), p.rear_cars.size(), b.target_pos.segment, b.target_pos.distance, str(b.path), b.path_dir, b.dir_sign, p.ring_switch, p.ring_flippable])
	var seg := t.get_segment(p.pos.segment)
	print("  segment %d: A=%d B=%d len=%.1f  switchA=%s switchB=%s degA=%d degB=%d" % [p.pos.segment, seg.node_a, seg.node_b, seg.length, t.find_switch(seg.node_a) != null, t.find_switch(seg.node_b) != null, t.node_degree(seg.node_a), t.node_degree(seg.node_b)])
	for sw in t.switches:
		if sw.node == seg.node_a or sw.node == seg.node_b:
			print("  switch node=%d stem=%d normal=%d reverse=%d reversed=%s occupied=%s" % [sw.node, sw.stem_segment, sw.normal_segment, sw.reverse_segment, sw.reversed, gs.is_switch_occupied(sw.node)])
	var body := gs.physics.find_body(p.body_id)
	print("  body speed=%.2f rf=%.1f rb=%.1f" % [body.speed, body.radius_fwd, body.radius_back])
	for o in gs.players:
		if o != p:
			print("  other P%d s%d/%.1f dir=%d spd=%.1f cars=%d/%d state=%d world=%s" % [o.slot, o.pos.segment, o.pos.distance, o.dir, o.speed, o.front_cars.size(), o.rear_cars.size(), o.ai.state, t.world_pos(o.pos)])
	for c in gs.cars:
		if c.free and t.world_pos(c.pos).distance_to(t.world_pos(p.pos)) < 8.0:
			print("  free car #%d colour=%d s%d/%.1f world=%s" % [c.id, c.colour, c.pos.segment, c.pos.distance, t.world_pos(c.pos)])
	print("  contacts: %d" % gs.physics.contacts.size())
	for ct in gs.physics._contact_c:
		print("   contact A=%d B=%d ja=%.2f jb=%.2f pen=%.3f" % [ct.body_a, ct.body_b, ct.ja, ct.jb, ct.pen])
	for i in range(gs.physics.bodies.size()):
		var bb := gs.physics.bodies[i]
		print("   body[%d] id=%d engine=%s s%d/%.1f dir=%d spd=%.2f" % [i, bb.id, bb.is_engine, bb.segment, bb.distance, bb.dir, bb.speed])
