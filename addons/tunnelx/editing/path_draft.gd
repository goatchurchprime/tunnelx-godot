extends RefCounted

const Sketch = preload("../document/sketch.gd")

var _points := PackedVector2Array()
var _start := -1
var _next_id := 0

func _begin(doc: Sketch, point: Vector2, node: int) -> void:
	_next_id = 0 if doc.positions.is_empty() else int(doc.positions.keys().max()) + 1
	_start = node
	if node == -1:
		_start = _next_id
		_next_id += 1
	_points = PackedVector2Array([doc.positions.get(_start, point)])

func _append(point: Vector2) -> void:
	if _points[-1] != point:
		_points.append(point)

func _finish(doc: Sketch, point: Vector2, node: int, style: String) -> Sketch.Stroke:
	var closing := node == _start
	if closing and _points.size() < 3:
		return null
	_append(_points[0] if closing else doc.positions.get(node, point))
	if _points.size() < 2:
		return null
	var path := Sketch.Stroke.new()
	path.style = style
	path.start = _start
	path.finish = _next_id if node == -1 else node
	path.points = _points
	return path
