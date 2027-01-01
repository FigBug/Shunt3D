class_name TrackPos
extends RefCounted
## A position on the 1D track graph: a segment index plus the arc-length
## distance from that segment's nodeA.

var segment: int = 0
var distance: float = 0.0


func _init(seg: int = 0, dist: float = 0.0) -> void:
	segment = seg
	distance = dist


func copy() -> TrackPos:
	return TrackPos.new(segment, distance)
