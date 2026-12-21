extends RefCounted

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Elevation = preload("../addons/tunnelx/geometry/elevation.gd")

var _low := 0.0
var _high := 0.0
var _values := {}
var _view := Rect2()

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
	_view = view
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

# The proximity display includes zero-length dropdowns and penalises
# Centreline traversal. Update Node Z deliberately excludes both.
func _proximity(doc: Sketch, origin: int, weights: bool) -> void:
	_values.clear()
	var links := _links(doc)
	var heap: Array[Array] = [[0.0, origin]]
	var longest := 0.0
	var nearest := INF
	while heap:
		var entry := Elevation._pop(heap)
		var node: int = entry[1]
		if node in _values:
			continue
		longest = entry[0]
		_values[node] = longest
		if doc.surveyed.has(node):
			nearest = minf(nearest, longest)
		for edge in links.get(node, []):
			if not _values.has(edge[0]):
				Elevation._push(heap, [longest + edge[1], edge[0]])
	for node in _values:
		var d: float = _values[node]
		if weights:
			_values[node] = 1.0 if d <= nearest else pow(nearest / d, 2)
		else:
			_values[node] = 1.0 - d / longest if longest else 1.0

static func _links(doc: Sketch) -> Dictionary:
	var links := {}
	for p in doc.paths:
		var distance := 0.0
		if p.style != "connective" or p._area_signal != "dropdown":
			for i in range(1, p.points.size()):
				distance += p.points[i].distance_to(p.points[i - 1])
			if p.style == "centreline":
				distance *= 10
		links.get_or_add(p.start, []).append([p.finish, distance])
		links.get_or_add(p.finish, []).append([p.start, distance])
	return links

static func _ramp(fraction: float) -> Color:
	return Color.from_hsv(0.6 * (1.0 - float(int(fraction * 400) % 200) / 200.0) + 0.06, 1, 1)

func _path_colour(doc: Sketch, path: Sketch.Stroke, mode: int, styles) -> Color:
	if mode == 2:
		var attrs: Array = styles._attributes(path)
		if attrs:
			var colour: Color = styles._area_colour(attrs[0])
			if colour.a:
				return colour.darkened(0.3)
	elif mode == 1 and doc.heights.has(path.start) and doc.heights.has(path.finish):
		return _ramp(_height((doc.heights[path.start] + doc.heights[path.finish]) * 0.5))
	elif mode >= 3 and path.start in _values and path.finish in _values:
		return _ramp((_values[path.start] + _values[path.finish]) * 0.5)
	return Color.TRANSPARENT

func _face(face: Dictionary, paths: Array, mode: int, panel) -> void:
	var styles = panel._styles
	var shared := []
	var tags := PackedStringArray()
	var total := 0.0
	var count := 0
	face._visible = true
	for edge in face.walk:
		if not panel._matches(paths[absi(edge) - 1]):
			face._visible = false
			break
	for i in face.boundary.size():
		var path: Sketch.Stroke = paths[absi(face.boundary[i]) - 1]
		var attrs: Array = styles._attributes(path)
		if i == 0:
			shared = attrs
			tags = path._subsets.duplicate()
		else:
			for j in range(shared.size() - 1, -1, -1):
				if shared[j] not in attrs:
					shared.remove_at(j)
			for j in range(tags.size() - 1, -1, -1):
				if tags[j] not in path._subsets:
					tags.remove_at(j)
		var node := path.start if face.boundary[i] > 0 else path.finish
		if node in _values:
			total += _values[node]
			count += 1
	face.subsets = tags
	face._colour = styles._area_colour(shared.back() if shared else "default")
	face._fraction = _height(face.z) if mode == 1 else (total / count if count else 0.0)
