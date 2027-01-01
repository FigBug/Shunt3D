extends SceneTree
const Types := preload("res://scripts/game_types.gd")
func _init() -> void:
	var json := FileAccess.get_file_as_string("res://maps/Chicago.json")
	var gs := GameState.new(4, json, Types.GameMode.RANDOM)
	var shuffles := 0
	var last := ""
	for i in range(60 * 180):
		gs.update(1.0 / 60.0, [])
		var key := ""
		for dz in gs.track.drop_offs:
			key += "%s%d " % [dz.active, dz.colour_index]
		if key != last:
			shuffles += 1
			last = key
		if gs.game_over:
			break
	print("random mode: shuffles=%d over=%s left=%d scores=%s" % [shuffles, gs.game_over, gs.cars_remaining(), str(gs.players.map(func(p): return p.score))])
	quit(0)
