extends RefCounted

const _Fill = preload("area_fill.gd")
const _Layout = preload("../geometry/symbol_layout.gd")
const _Sketch = preload("../document/sketch.gd")

static func _preview(id: int, path, styles, missing: Array) -> Array:
	if not path._symbols:
		return []
	var rules: Dictionary = styles._rules(path)
	var parts := []
	var preview := _Layout.new()
	for key in path._symbols:
		var components: Array = rules.get(key, {}).get("parts", [])
		if not components:
			missing.append(key)
		for component in components:
			var sketch: Dictionary = styles._sketch(component.name)
			if not sketch:
				missing.append(component.name + ".xml")
				continue
			# Java RefreshSymbol shows at most two provisional copies.
			var job := preview._job(id, path.points, {}, component, sketch, true)
			var copies := []
			while copies.size() < 2 and preview._next(job, copies):
				var placed: Dictionary = copies.back()
				_append(parts, placed.transform, sketch, placed.filled, {})
	return parts

static func _append(parts: Array, transform: Transform2D, sketch: Dictionary, filled: bool, trim: Dictionary, width := 0.0) -> void:
	for stroke in sketch.strokes:
		var line: PackedVector2Array = transform * stroke
		if filled and line[0] == line[-1]:
			line.resize(line.size() - 1)
		if not trim:
			parts.append({"points": line, "bounds": _Layout._bounds(line), "filled": filled and line.size() >= 3})
			continue
		# Clip the ink, including its width, rather than the centreline. Keep
		# these polygons for picking and redraws, never in the XML sketch.
		var ink := [line] if filled else Geometry2D.offset_polyline(line, width / 2, Geometry2D.JOIN_ROUND, Geometry2D.END_BUTT)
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

static func _add_ink(parts: Array, polygon: PackedVector2Array) -> bool:
	# A band narrower than a float at the sketch offset collapses to a line.
	if not Geometry2D.triangulate_polygon(polygon):
		return false
	parts.append({"points": polygon, "bounds": _Layout._bounds(polygon), "filled": true, "trim": true})
	return true
