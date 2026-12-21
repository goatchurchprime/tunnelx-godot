extends Node2D

# OnePathNode.SetNodeCloseBefore counts earlier neighbours in sketch units,
# independent of zoom. Bucket the search so large surveys stay practical.
const DEFAULT_WIDTH := 0.625
const PICK := 5.0
var _positions := {}
var _ranks := {}
var _shapes := {}
var _visible_ids := {}
var _endpoints := {}
var _width := DEFAULT_WIDTH
var _cycle := -1
var _held := -1
var _active := -1
var _last_scale := 0.0
@onready var _camera := get_viewport().get_camera_3d()

func _load_nodes(positions: Dictionary) -> void:
	_positions = positions
	_visible_ids.clear()
	_reset()
	_rebuild_shapes()

func _preview_start(id: int, point: Vector2) -> void:
	# Appending the last node cannot change ranks of earlier nodes.
	var rank := 0
	for other in _positions.values():
		var delta: Vector2 = (point - other).abs()
		if delta.x < _width and delta.y < _width:
			rank += 1
	_positions = _positions.duplicate()
	_positions[id] = point
	_ranks[id] = rank
	if not _shapes.has(rank):
		_shapes[rank] = _outline(rank)
	_visible_ids[id] = true

func _rebuild_shapes() -> void:
	_ranks.clear()
	_shapes.clear()
	var buckets := {}
	for id in _positions:
		var point: Vector2 = _positions[id]
		var cell := Vector2i((point / _width).floor())
		var rank := 0
		for x in range(-1, 2):
			for y in range(-1, 2):
				for other in buckets.get(cell + Vector2i(x, y), []):
					var delta: Vector2 = (point - other).abs()
					if delta.x < _width and delta.y < _width:
						rank += 1
		if not buckets.has(cell):
			buckets[cell] = []
		buckets[cell].append(point)
		_ranks[id] = rank
		if not _shapes.has(rank):
			_shapes[rank] = _outline(rank)

static func _outline(rank: int) -> PackedVector2Array:
	if rank == 0:
		return PackedVector2Array([Vector2(-2,-2), Vector2(2,-2), Vector2(2,2), Vector2(-2,2)])
	var shape := PackedVector2Array()
	var alternating := rank > 2 and rank % 2 == 1
	for i in rank + 3:
		var angle := TAU * i / (rank + 3)
		var radius := (rank + 5) * 0.5
		if alternating and i % 2 == 1:
			radius *= 0.2
		shape.append(Vector2(sin(angle), cos(angle) if alternating else -cos(angle)) * radius)
	return shape

func _reset() -> void:
	_held = -1
	_active = -1
	_cycle = -1
	queue_redraw()

func _process(_delta: float) -> void:
	# Draw once in TunnelX coordinates. Pan and zoom transform the entire layer.
	_last_scale = get_viewport_rect().size.y / (_camera.size * 10.0)
	scale = Vector2.ONE * _last_scale
	position = _camera.unproject_position(Vector3.ZERO)

func _draw() -> void:
	var segments := PackedVector2Array()
	for id in _visible_ids:
		var centre: Vector2 = _positions[id]
		var shape: PackedVector2Array = _shapes[_ranks[id]]
		var prior := centre + shape[-1] * _width
		for corner in shape:
			var next := centre + corner * _width
			# Extend the butt caps to close the corners of the square.
			var cap := (next - prior).normalized() * (_width * 0.5)
			segments.append(prior - cap)
			segments.append(next + cap)
			prior = next
	if not segments.is_empty():
		draw_multiline(segments, Color.BLUE, _width)
	for id in _endpoints:
		_highlight(id, _endpoints[id])
	if _active >= 0:
		_highlight(_active, Color.MAGENTA)

func _highlight(id: int, colour: Color) -> void:
	var line := PackedVector2Array()
	for corner in _shapes[_ranks[id]]:
		line.append(_positions[id] + corner * _width)
	line.append(line[0])
	draw_polyline(line, colour, _width)

func _hit(id: int, point: Vector2) -> bool:
	var delta: Vector2 = point - _positions[id]
	var radius: float = 2.0 if _ranks[id] == 0 else (_ranks[id] + 5) * 0.5
	var margin := PICK / _last_scale
	if maxf(absf(delta.x), absf(delta.y)) > margin + radius * _width:
		return false
	if _ranks[id] == 0:
		return true
	var shape: PackedVector2Array = _shapes[_ranks[id]]
	if Geometry2D.is_point_in_polygon(delta / _width, shape):
		return true
	var window := Rect2(delta - Vector2.ONE * margin, Vector2.ONE * margin * 2)
	var corners := [window.position, Vector2(window.end.x, window.position.y),
			window.end, Vector2(window.position.x, window.end.y)]
	for i in shape.size():
		if window.has_point(shape[i] * _width):
			return true
		for j in 4:
			if Geometry2D.segment_intersects_segment(shape[i - 1] * _width, shape[i] * _width,
					corners[j - 1], corners[j]) != null:
				return true
	return false

func _press(pixel: Vector2) -> void:
	var candidates: Array[int] = []
	var point := (pixel - position) / _last_scale
	for id in _visible_ids:
		if _hit(id, point):
			candidates.append(id)
	_held = -1 if candidates.is_empty() else candidates[(candidates.find(_cycle) + 1) % candidates.size()]
	_cycle = _held
	_active = _held
	queue_redraw()

func _drag(pixel: Vector2, release: bool) -> void:
	_active = _held if _hit(_held, (pixel - position) / _last_scale) else -1
	if release:
		_held = -1
	queue_redraw()
