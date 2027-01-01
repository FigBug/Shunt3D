extends SceneTree
## Headless smoke test: load every map, run an AI-only game at 60 Hz for up to
## a few simulated minutes and report whether every car gets delivered.
##
##   Godot --headless --path . --script tests/sim_test.gd

const Types := preload("res://scripts/game_types.gd")


func _init() -> void:
	var dir := DirAccess.open("res://maps")
	var maps: Array[String] = []
	for f in dir.get_files():
		if f.ends_with(".json"):
			maps.append(f)
	maps.sort()

	var failures := 0
	for f in maps:
		var json := FileAccess.get_file_as_string("res://maps/" + f)
		for mode in [Types.GameMode.CLASSIC]:
			var gs := GameState.new(4, json, mode)
			var t0 := Time.get_ticks_msec()
			var steps := 0
			var max_steps := 60 * 60 * 6   # six simulated minutes
			var inputs: Array = []
			while not gs.game_over and steps < max_steps:
				gs.update(1.0 / 60.0, inputs)
				steps += 1
			var ms := Time.get_ticks_msec() - t0
			var status := "delivered all" if gs.game_over else "TIMED OUT (%d cars left)" % gs.cars_remaining()
			var scores: Array[int] = []
			for p in gs.players:
				scores.append(p.score)
			print("%-16s nodes=%3d segs=%3d switches=%2d cars=%2d  %s in %.1fs sim, %d ms real (%.2f ms/frame)  scores=%s" % [
				f, gs.track.num_nodes(), gs.track.num_segments(), gs.track.switches.size(),
				gs.track.car_count, status, steps / 60.0, ms, float(ms) / maxi(1, steps), str(scores)])
			if not gs.game_over:
				failures += 1
	print("done, failures=%d" % failures)
	quit(1 if failures > 0 else 0)
