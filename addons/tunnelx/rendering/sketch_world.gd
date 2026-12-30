extends Node3D

const Sketch = preload("../document/sketch.gd")
# SketchLineStyle.SetStrokeWidths: colour, width, dash period and gap.
# All dimensions are multiples of the editor's base stroke width.
const STYLES := {
	"centreline": [Color.RED, 0.5, 0, 0],
	"wall": [Color.BLUE, 2.0, 0, 0],
	"estwall": [Color.BLUE, 2.0, 12, 6],
	"pitchbound": [Color("b300ff"), 1.0, 16, 6],
	"ceilingbound": [Color.CYAN, 1.0, 16, 6],
	"detail": [Color.BLUE, 1.0, 0, 0],
	"invisible": [Color("00e600"), 1.0, 0, 0],
	"connective": [Color("80cc00"), 1.0, 6, 3],
	"elev": [Color("b3b300"), 0.75, 4, 3],
	"filled": [Color.BLACK, 0.0, 0, 0],
}
# base250 visiblesets in fontcolours_b.xml, in TunnelX drawing units.
# Period and gap are for BasicStroke. Spiked lines use drawDottedPath below.
const _DETAIL := {
	"wall": [Color.BLACK, 0.65, 0, 0],
	"estwall": [Color.BLACK, 0.65, 2.5, 1.75],
	"pitchbound": [Color.BLACK, 0.31, 0, 0],
	"ceilingbound": [Color.BLACK, 0.31, 3.5, 1.0],
	"detail": [Color.BLACK, 0.31, 0, 0],
}
var _detail := false
var _styles
var bounds: AABB
var _layers := {}

# OneSketch paints the shadow at the first incident area. Ink waits for
# both endpoints to complete, including all adjoining areas at a junction.
func _order_layers(faces: Array, paths: Array) -> bool:
	var nodes := {}
	var layers := {}
	var step := 1.0 / (faces.size() + 1.0)
	for i in faces.size():
		var face: Sketch.OneArea = faces[i]
		for edge in face.walk:
			var path = paths[absi(edge) - 1]
			for node in [path.start, path.finish]:
				var span: Vector2 = nodes.get(node, Vector2(i + 1, 0))
				span.y = i + 1
				nodes[node] = span
			layers[path] = Vector2.ZERO
	for path in layers:
		var a: Vector2 = nodes[path.start]
		var b: Vector2 = nodes[path.finish]
		layers[path] = Vector2(minf(a.x, b.x) - 0.25, maxf(a.y, b.y) + 0.25) * step
	if layers == _layers:
		return false
	_layers = layers
	return true

var _tolerance := Sketch.OnePath._FLATNESS

class Batch:
	var _tolerance := Sketch.OnePath._FLATNESS
	var _styles
	var _detail := false
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	var directions := PackedVector2Array()
	var distances := PackedVector2Array()
	var styles := PackedFloat32Array()
	var indices := PackedInt32Array()
	var _layers := {}
	var _depths := PackedFloat32Array()
	var _depth := 0.0
	var _shadow := false
	var _unknown_z := false

	func add(path: Sketch.OnePath, start: float, finish: float, path_id: int) -> void:
		var points := path._curve(_tolerance)
		var tick_end := path._ends[1] if points.size() > path.points.size() else 1
		var key := "elev" if path.style == "connective" and path._elevation_path else path.style
		_polyline(points, tick_end, key, start, finish, path_id, path)

	# A normal plan stroke needs only sampled coordinates and scalar attributes.
	# Only detail rendering consults the path for style rules and layer order.
	func _polyline(points: PackedVector2Array, tick_end: int, key: String, start: float,
			finish: float, path_id: int, path: Sketch.OnePath = null) -> void:
		var length := 0.0
		for i in range(1, points.size()):
			length += points[i].distance_to(points[i - 1])
		var style: Array = STYLES.get(key, STYLES.detail)
		var boundary := key in ["pitchbound", "ceilingbound"]
		var unit := 1.0
		if _detail and key in _DETAIL:
			style = _DETAIL[key]
			unit = 0.625
		var rule := {}
		if _detail and _styles:
			rule = _styles._lookup(path, "lines", key)
			if rule:
				var colour: Color = _styles._colour(rule.get("strokecolour", ""), Color.BLACK)
				if colour.a == 0:
					return
				var gap := float(rule.get("spikegap", 0))
				var blank := float(rule.get("gapleng", 0))
				style = [colour, float(rule.get("strokewidth", style[1])), gap, blank]
				unit = 0.625
				if boundary:
					style[2] = gap + 1.0 if blank > 0 else 0.0
					style[3] = 1.0 if blank > 0 else 0.0
		var layers: Vector2 = _layers.get(path, Vector2.ZERO) if path else Vector2.ZERO
		_depth = layers.y if layers.y else 0.000001
		var shadow_width := float(rule.get("shadowstrokewidth", 0))
		var shadow_colour := Color.TRANSPARENT
		if layers.x and shadow_width > 0:
			shadow_colour = _styles._colour(rule.get("shadowstrokecolour", ""), Color.TRANSPARENT)
		var attributes := PackedFloat32Array([style[1] / unit, style[2] / unit, style[3] / unit, path_id])
		# Java drawDottedPath starts the ceiling with half a blank, then
		# alternates 2.5 units of ink and 1.0 blank. Ticks centre on the ink.
		var ceiling := key == "ceilingbound"
		var interval := float(rule.get("spikegap", 2.5)) + (1.0 if ceiling else 0.0)
		var tick := interval / 2.0
		var tick_length := float(rule.get("spikeheight", 1.5 if ceiling else 2.5))
		var previous := Vector3(points[0].x, start, points[0].y) * 0.1
		var distance := 0.0
		for i in range(1, points.size()):
			var offset := distance
			distance += points[i].distance_to(points[i - 1])
			var height := lerpf(start, finish, distance / length) if length > 0 else finish
			var next := Vector3(points[i].x, height, points[i].y) * 0.1
			var along := (points[i] - points[i - 1]).normalized()
			var span := Vector2(offset, distance - offset) * 0.1
			var colour: Color = style[0]
			if shadow_colour.a:
				_shadow = true
				_depth = layers.x
				_segment(previous, next, along, span, shadow_colour,
						PackedFloat32Array([shadow_width / unit, 0, 0, path_id]))
				_shadow = false
				_depth = layers.y
			if _detail and boundary:
				if ceiling:
					# The stroke shader normally centres ink at distance zero.
					span.x += (interval / 2.0) * 0.1
				while interval > 0 and tick_length > 0 and tick <= distance:
					var pos := previous.lerp(next, (tick - offset) / (distance - offset))
					var right := Vector2(-along.y, along.x)
					var tip := pos + Vector3(right.x, 0, right.y) * tick_length * 0.1
					_segment(pos, tip, right, Vector2(0, tick_length * 0.1), colour,
							PackedFloat32Array([attributes[0], 0, 0, path_id]))
					tick += interval
			elif boundary:
				# Opaque plan ink. Alpha below half marks the direction tick.
				# The two middle values additionally identify pitch segments.
				if key == "pitchbound":
					colour.a = 0.25 if i == tick_end else 0.75
				elif i == tick_end:
					colour.a = 0
			_segment(previous, next, along, span, colour, attributes)
			previous = next

	func _segment(a: Vector3, b: Vector3, along: Vector2, span: Vector2, colour: Color, attributes: PackedFloat32Array) -> void:
		var base := vertices.size()
		for corner in 4:
			vertices.append(a if corner < 2 else b)
			# The opposite height lets the vertex shader clip a whole segment,
			# including its padded caps. Unconnected strokes have no limit.
			_depths.append(INF if _unknown_z else (b.y if corner < 2 else a.y))
			colours.append(colour)
			directions.append(along)
			distances.append(span)
			styles.append_array(attributes)
			if _detail:
				_depths.append(_depth)
				_depths.append(float(_shadow))
		indices.append_array(PackedInt32Array([base, base+1, base+2, base+2, base+1, base+3]))

	func apply(target: MeshInstance3D) -> void:
		target.mesh = null
		if vertices.is_empty():
			return
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_COLOR] = colours
		arrays[Mesh.ARRAY_TEX_UV] = directions
		arrays[Mesh.ARRAY_TEX_UV2] = distances
		arrays[Mesh.ARRAY_CUSTOM0] = styles
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		var flags := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		arrays[Mesh.ARRAY_CUSTOM1] = _depths
		flags |= (Mesh.ARRAY_CUSTOM_RGB_FLOAT if _detail else Mesh.ARRAY_CUSTOM_R_FLOAT) << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		target.mesh = mesh

static func _layer(style: String) -> String:
	match style:
		"centreline": return "Centreline"
		"connective": return "Connective"
		"invisible": return "Invisible"
	return "Paths"

func display(doc: Sketch) -> void:
	_rebuild(doc, ["Paths", "Centreline", "Connective", "Invisible"])

func _rebuild(doc: Sketch, layers: Array) -> void:
	var batches := {}
	for layer in layers:
		batches[layer] = Batch.new()
		batches[layer]._tolerance = _tolerance
		batches[layer]._detail = _detail
		batches[layer]._styles = _styles
		if _detail:
			batches[layer]._layers = _layers
	for path_id in doc.paths.size():
		var path := doc.paths[path_id]
		var batch: Batch = batches.get(_layer(path.style))
		if batch:
			batch._unknown_z = not doc.heights.has(path.start) or not doc.heights.has(path.finish)
			batch.add(path, doc.heights.get(path.start, 0.0), doc.heights.get(path.finish, 0.0), path_id)
	for layer in batches:
		batches[layer].apply(get_node(layer))
	var framed := false
	bounds = AABB()
	for layer in [$Paths, $Centreline, $Connective, $Invisible]:
		if layer.mesh:
			bounds = bounds.merge(layer.get_aabb()) if framed else layer.get_aabb()
			framed = true
