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

var _buckets := {}
var _stored := {}
var _order := {}
var _next_order := 0
var _preview := -1
var _reranked := 0

func _load_nodes(positions: Dictionary, budget = null) -> void:
	_positions = positions
	_preview = -1
	_visible_ids.clear()
	_reset()
	await _rebuild_shapes(budget)

func _cell(point: Vector2) -> Vector2i:
	return Vector2i((point / _width).floor())

func _near(point: Vector2) -> Array:
	var cell := _cell(point)
	var result := []
	for x in range(-1, 2):
		for y in range(-1, 2):
			for id in _buckets.get(cell + Vector2i(x, y), []):
				var delta: Vector2 = (point - _stored[id]).abs()
				if delta.x < _width and delta.y < _width:
					result.append(id)
	return result

func _rank(id: int, rank: int) -> void:
	_reranked += 1
	_ranks[id] = rank
	if not _shapes.has(rank):
		_shapes[rank] = _outline(rank)

func _preview_start(id: int, point: Vector2) -> void:
	_preview = id
	_positions = _positions.duplicate()
	_positions[id] = point
	_rank(id, _near(point).size())
	_visible_ids[id] = true

func _drop_preview(positions: Dictionary) -> void:
	if _preview >= 0:
		_visible_ids.erase(_preview)
		_ranks.erase(_preview)
		_preview = -1
	_positions = positions
	_reset()

func _insert(id: int, point: Vector2) -> void:
	_stored[id] = point
	_buckets.get_or_add(_cell(point), []).append(id)
	if not _order.has(id):
		_order[id] = _next_order
		_next_order += 1

func _rebuild_shapes(budget = null) -> void:
	_ranks.clear()
	_shapes.clear()
	_buckets.clear()
	_stored.clear()
	_order.clear()
	_next_order = 0
	for id in _positions:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			budget._progress = 70 + 12 * _stored.size() / _positions.size()
			if not await budget._next_frame():
				return
		var point: Vector2 = _positions[id]
		_rank(id, _near(point).size())
		if id != _preview:
			_insert(id, point)

func _repair(positions: Dictionary, touched: Dictionary) -> void:
	# Undo can restore an earlier marker. Its neighbours count earlier
	# entries in the document, independent of node ID or insertion time here.
	var reordered := _preview < 0 and not is_same(_positions, positions)
	_drop_preview(positions)
	if reordered:
		_order.clear()
		_next_order = 0
		for id in positions:
			_order[id] = _next_order
			_next_order += 1
	var dirty := {}
	for id in touched:
		if _stored.get(id) == positions.get(id) and not reordered:
			continue
		if _stored.has(id):
			var old: Vector2 = _stored[id]
			for other in _near(old):
				dirty[other] = true
			var cell := _cell(old)
			_buckets[cell].erase(id)
			if not _buckets[cell]:
				_buckets.erase(cell)
			_stored.erase(id)
			_ranks.erase(id)
		if positions.has(id):
			_insert(id, positions[id])
			for other in _near(positions[id]):
				dirty[other] = true
		else:
			_order.erase(id)
	for id in dirty:
		if not _stored.has(id):
			continue
		var rank := 0
		for other in _near(_stored[id]):
			if _order[other] < _order[id]:
				rank += 1
		_rank(id, rank)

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

# Recount only overlapping markers. The normal ranks and spatial grid
# stay valid as the slice moves.
func _shown_rank(id: int) -> int:
	var rank: int = _ranks[id]
	if not rank or not %Z._enabled:
		return rank
	var earlier := 0
	for other in _near(_positions[id]):
		if (id == _preview or _order[other] < _order[id]) and %Z._node(other):
			earlier += 1
	if not _shapes.has(earlier):
		_shapes[earlier] = _outline(earlier)
	return earlier

func _draw() -> void:
	var segments := PackedVector2Array()
	# Each overlap rank has the same capped outline at every node.
	var outlines := {}
	var z = %Z
	var thin: bool = z._enabled
	var heights: Dictionary = z._heights
	var limits: Vector2 = z._limits + Vector2(-z._EPS, z._EPS)
	for id in _visible_ids:
		if thin:
			var height = heights.get(id)
			if height != null and (height < limits.x or height > limits.y):
				continue
		var rank: int = _shown_rank(id) if thin else _ranks[id]
		if outlines.has(rank):
			segments.append_array(Transform2D(0.0, _positions[id]) * outlines[rank])
			continue
		var shape: PackedVector2Array = _shapes[rank]
		var prior := shape[-1] * _width
		var outline := PackedVector2Array()
		for corner in shape:
			var next := corner * _width
			var cap := (next - prior).normalized() * (_width * 0.5)
			outline.append(prior - cap)
			outline.append(next + cap)
			prior = next
		outlines[rank] = outline
		segments.append_array(Transform2D(0.0, _positions[id]) * outline)
	if not segments.is_empty():
		draw_multiline(segments, Color.BLUE, _width)
	for id in _endpoints:
		_highlight(id, _endpoints[id])
	if _active >= 0:
		_highlight(_active, Color.MAGENTA)
		# Keep the expanded name on the selection layer, so dragging off
		# a station never reshapes all the survey labels.
		var stations := %PlanStations
		if stations.visible and stations._shown.has(_active) and stations._short(_active) != stations._names[_active]:
			var font: Font = %PlanLabels._layout_engine._font("default", {})
			var at: Vector2 = _positions[_active] + Vector2(2, 3) * _width
			var size := maxi(4, int(_width * 15))
			draw_string(font, at + Vector2.DOWN * font.get_ascent(size), stations._names[_active],
					HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color.MAGENTA)

func _highlight(id: int, colour: Color) -> void:
	var line := PackedVector2Array()
	if not %Z._node(id):
		return
	for corner in _shapes[_shown_rank(id)]:
		line.append(_positions[id] + corner * _width)
	line.append(line[0])
	draw_polyline(line, colour, _width)

func _hit(id: int, point: Vector2) -> bool:
	var delta: Vector2 = point - _positions[id]
	if not %Z._node(id):
		return false
	var rank := _shown_rank(id)
	var radius: float = 2.0 if rank == 0 else (rank + 5) * 0.5
	var margin := PICK / _last_scale
	if maxf(absf(delta.x), absf(delta.y)) > margin + radius * _width:
		return false
	if rank == 0:
		return true
	var shape: PackedVector2Array = _shapes[rank]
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
