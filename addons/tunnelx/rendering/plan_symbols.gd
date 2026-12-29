extends Node2D

const _Ink = preload("symbol_ink.gd")
const _Layout = preload("../geometry/symbol_layout.gd")
const _Styles = preload("../xml/symbol_styles.gd")
const _Sketch = preload("../document/sketch.gd")
var _styles := _Styles.new()
var _items := {}
var _width := 0.625
var _missing := {}
var _laid_out := {}
var _dependencies := {}

func _invalidated(nodes: Dictionary, removed: PackedInt64Array) -> Dictionary:
	var dirty := {}
	for id in _dependencies:
		var group: Dictionary = _dependencies[id]
		for node in nodes:
			if group.nodes.has(node):
				dirty[id] = true
				break
		for face in removed:
			if group.faces.has(face):
				dirty[id] = true
				break
	for id in dirty:
		_dependencies.erase(id)
	return dirty

var _bounds := {}
var _trimmed := {}

func _load_symbols(doc: _Sketch, budget = null) -> void:
	_laid_out.clear()
	_dependencies.clear()
	_bounds.clear()
	_trimmed.clear()
	_items.clear()
	_missing.clear()
	for id in doc.paths.size():
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		if doc.paths[id]._symbols:
			_layout(id, doc.paths[id])
	queue_redraw()

func _layout(id: int, path: _Sketch.OnePath) -> void:
	_laid_out.erase(id)
	_bounds.erase(id)
	_trimmed.erase(id)
	_items.erase(id)
	_missing.erase(id)
	queue_redraw()
	var missing := []
	var parts := _Ink._preview(id, path, _styles, missing)
	if missing:
		_missing[id] = missing
	if parts:
		_items[id] = parts

func _update_layout(doc: _Sketch, faces: Array, view: Rect2) -> String:
	var start := Time.get_ticks_msec()
	var layout := _Layout.new()
	var result := layout._run(doc, faces, _styles, view)
	for id in result:
		var pid := doc.paths[id]._path_id
		_dependencies[pid] = layout._dependencies[pid]
		_laid_out[id] = result[id].size()
		_trimmed.erase(id)
		var parts := []
		for placed in result[id]:
			if placed.trim:
				_trimmed.get_or_add(id, []).append(placed)
			else:
				_Ink._append(parts, placed.transform, placed.sketch, placed.filled, {})
		_items[id] = parts
		_reclip(id)
	queue_redraw()
	return "%d symbols on %d paths   ·   %d ms" % [layout._placed, result.size(), Time.get_ticks_msec() - start]

func _reclip(id: int) -> void:
	var parts: Array = _items[id]
	while parts and parts.back().get("trim", false):
		parts.pop_back()
	for placed in _trimmed.get(id, []):
		_Ink._append(parts, placed.transform, placed.sketch, placed.filled, placed.trim, _width)
	if parts:
		var bounds: Rect2 = parts[0].bounds
		for part in parts:
			bounds = bounds.merge(part.bounds)
		_bounds[id] = bounds
	else:
		_bounds.erase(id)

func _hit(id: int, point: Vector2, tolerance: float) -> bool:
	tolerance += _width * 0.5
	if id in _bounds and not _bounds[id].grow(tolerance).has_point(point):
		return false
	for part in _items.get(id, []):
		if not part.bounds.grow(tolerance).has_point(point):
			continue
		var line: PackedVector2Array = part.points
		if part.filled and Geometry2D.is_point_in_polygon(point, line):
			return true
		for i in range(1, line.size()):
			if point.distance_to(Geometry2D.get_closest_point_to_segment(point, line[i-1], line[i])) <= tolerance:
				return true
	return false

func _draw() -> void:
	var mask: Image = get_parent()._mask
	var z = get_parent()._z_filter
	for id in _items:
		if z and not z._path(owner.document.paths[id]):
			continue
		var active := mask != null and mask.get_pixel(id % 256, id >> 8).r > 0.5
		var ink := Color(0.0, 0.1, 0.8) if id in _laid_out else Color(0.3, 0.3, 0.6, 0.77)
		if id in get_parent()._outside and not active:
			if get_parent()._detail:
				continue
			ink = Color(0.6, 0.6, 0.9)
		elif get_parent()._detail:
			ink = Color.BLACK
		elif active:
			ink = Color.MAGENTA
		var segments := PackedVector2Array()
		for part in _items[id]:
			if part.filled:
				draw_colored_polygon(part.points, ink)
			elif part.points.size() == 2:
				segments.append_array(part.points)
			else:
				draw_polyline(part.points, ink, _width)
		if segments:
			draw_multiline(segments, ink, _width)
