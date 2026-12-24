extends Node2D

const _Fill = preload("area_fill.gd")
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

func _load_symbols(doc: _Sketch) -> void:
	_laid_out.clear()
	_dependencies.clear()
	_bounds.clear()
	_trimmed.clear()
	_items.clear()
	_missing.clear()
	for id in doc.paths.size():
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
	if not path._symbols:
		return
	var rules := _styles._rules(path)
	var parts := []
	var preview := _Layout.new()
	for key in path._symbols:
		var components: Array = rules.get(key, {}).get("parts", [])
		if not components:
			_missing.get_or_add(id, []).append(key)
		for component in components:
			var sketch := _styles._sketch(component.name)
			if not sketch:
				_missing.get_or_add(id, []).append(component.name + ".xml")
				continue
			# Java RefreshSymbol shows at most two provisional copies.
			var job := preview._job(id, path.points, {}, component, sketch, true)
			var copies := []
			while copies.size() < 2 and preview._next(job, copies):
				var placed: Dictionary = copies.back()
				_append(parts, placed.transform, sketch, placed.filled, {})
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
				_append(parts, placed.transform, placed.sketch, placed.filled, {})
		_items[id] = parts
		_reclip(id)
	queue_redraw()
	return "%d symbols on %d paths   ·   %d ms" % [layout._placed, result.size(), Time.get_ticks_msec() - start]

func _reclip(id: int) -> void:
	var parts: Array = _items[id]
	while parts and parts.back().get("trim", false):
		parts.pop_back()
	for placed in _trimmed.get(id, []):
		_append(parts, placed.transform, placed.sketch, placed.filled, placed.trim)
	if parts:
		var bounds: Rect2 = parts[0].bounds
		for part in parts:
			bounds = bounds.merge(part.bounds)
		_bounds[id] = bounds
	else:
		_bounds.erase(id)

func _append(parts: Array, transform: Transform2D, sketch: Dictionary, filled: bool, trim: Dictionary) -> void:
	for stroke in sketch.strokes:
		var line: PackedVector2Array = transform * stroke
		if filled and line[0] == line[-1]:
			line.resize(line.size() - 1)
		if not trim:
			parts.append({"points": line, "bounds": _Layout._bounds(line), "filled": filled and line.size() >= 3})
			continue
		# Clip the ink, including its width, rather than the centreline. Keep
		# these polygons for picking and redraws, never in the XML sketch.
		var ink := [line] if filled else Geometry2D.offset_polyline(line, _width / 2, Geometry2D.JOIN_ROUND, Geometry2D.END_BUTT)
		for strip in ink:
			for face in trim.values():
				var outline: PackedVector2Array = face._plan_points if face is _Sketch.OneArea and face._plan_tolerance >= 0 else face.points
				var contours := Geometry2D.intersect_polygons(strip, outline)
				if contours.is_empty():
					continue
				if contours.size() == 1 and _add_ink(parts, contours[0]):
					continue
				# A cut can split the stroke or leave an inner hole. Walk each
				# ring with a doubled bridge before even-odd tessellation.
				var joined := PackedVector2Array()
				for ring in contours:
					joined.append_array(ring)
					joined.append(ring[0])
					joined.append(joined[0])
				var triangles := _Fill._triangles(joined)
				for i in range(0, triangles.size(), 3):
					_add_ink(parts, triangles.slice(i, i + 3))

func _add_ink(parts: Array, polygon: PackedVector2Array) -> bool:
	# A band narrower than a float at the sketch offset collapses to a line.
	if not Geometry2D.triangulate_polygon(polygon):
		return false
	parts.append({"points": polygon, "bounds": _Layout._bounds(polygon), "filled": true, "trim": true})
	return true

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
	for id in _items:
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
