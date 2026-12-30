extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Cuts = preload("subset_cuts.gd")

var _low := 0.0
var _high := 0.0
var _cuts: Cuts

static func _in_view(points: PackedVector2Array, view: Rect2) -> bool:
	if view.has_point(points[0]):
		return true
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		if view.has_point(b):
			return true
		if not Rect2(a, b - a).abs().intersects(view, true):
			continue
		# A crossing can have both ends outside. Test the line normal
		# against the rectangle's projected half extent.
		var n := (b - a).orthogonal()
		if absf(n.dot(view.get_center() - a)) <= n.abs().dot(view.size) * 0.5:
			return true
	return false

func _height_range(doc: Sketch, view: Rect2, visible: Callable) -> void:
	_low = INF
	_high = -INF
	for path in doc.paths:
		if not visible.call(path) or not _in_view(path.points, view):
			continue
		if not doc.heights.has(path.start) or not doc.heights.has(path.finish):
			continue
		var z: float = (doc.heights[path.start] + doc.heights[path.finish]) * 0.5
		_low = minf(_low, z)
		_high = maxf(_high, z)
	if _low == INF:
		_low = 0
		_high = 0

func _height(z: float) -> float:
	return clampf(inverse_lerp(_low, _high, z), 0, 1) if _high > _low else 0.0

func _face(face: Sketch.OneArea, paths: Array, mode: int, panel) -> void:
	var styles = panel._styles
	var tags := PackedStringArray()
	face._visible = true
	for edge in face.walk:
		if not panel._matches(paths[absi(edge) - 1]):
			face._visible = false
			break
	for i in face.boundary.size():
		var path: Sketch.OnePath = paths[absi(face.boundary[i]) - 1]
		if i == 0:
			tags = path._subsets.duplicate()
		else:
			for j in range(tags.size() - 1, -1, -1):
				if tags[j] not in path._subsets:
					tags.remove_at(j)
	face.subsets = tags
	if _cuts:
		face._fraction = 0.0
		return
	var key: String = styles._area_key(face, paths)
	face._colour = styles._area_colour(key)
	face._mask_colour = styles._area_colour(key, "mask")
	face._fraction = _height(face.z) if mode == 1 else 0.0
