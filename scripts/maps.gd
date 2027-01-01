class_name Maps
extends RefCounted
## The selectable levels: every .json in res://maps, plus any the player drops
## into user://maps (so maps made in the Shunt Level Editor can be added
## without rebuilding). Sorted by name; index 0 is the default.


class MapInfo:
	var name: String
	var path: String

	func _init(n: String, p: String) -> void:
		name = n
		path = p


static var _cache: Array[MapInfo] = []


static func get_maps() -> Array[MapInfo]:
	if _cache.is_empty():
		refresh()
	return _cache


static func refresh() -> void:
	_cache.clear()
	var seen: Dictionary = {}
	for dir_path in ["user://maps", "res://maps"]:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for f in dir.get_files():
			# Exported builds list imported resources with a .remap suffix.
			var fname := f.trim_suffix(".remap")
			if not fname.ends_with(".json"):
				continue
			var name := fname.get_basename()
			if seen.has(name):
				continue
			seen[name] = true
			_cache.append(MapInfo.new(name, dir_path.path_join(fname)))
	_cache.sort_custom(func(a: MapInfo, b: MapInfo) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)


static func load_json(index: int) -> String:
	var maps := get_maps()
	if index < 0 or index >= maps.size():
		return ""
	return FileAccess.get_file_as_string(maps[index].path)
