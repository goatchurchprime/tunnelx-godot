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

class Batch:
	var _styles
	var _detail := false
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	var directions := PackedVector2Array()
	var distances := PackedVector2Array()
	var styles := PackedFloat32Array()
	var indices := PackedInt32Array()

	func add(path: Sketch.Stroke, start: float, finish: float, path_id: int) -> void:
		var points := path.points
		var length := 0.0
		for i in range(1, points.size()):
			length += points[i].distance_to(points[i - 1])
		var key := "elev" if path.style == "connective" and path._elevation_path else path.style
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
			elif boundary and i == 1:
				# The opaque stroke shader uses alpha only as the first-segment
				# marker for Java's active path direction tick.
				colour.a = 0
			_segment(previous, next, along, span, colour, attributes)
			previous = next

	func _segment(a: Vector3, b: Vector3, along: Vector2, span: Vector2, colour: Color, attributes: PackedFloat32Array) -> void:
		var base := vertices.size()
		for corner in 4:
			vertices.append(a if corner < 2 else b)
			colours.append(colour)
			directions.append(along)
			distances.append(span)
			styles.append_array(attributes)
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
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
				Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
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
		batches[layer]._detail = _detail
		batches[layer]._styles = _styles
	for path_id in doc.paths.size():
		var path := doc.paths[path_id]
		var batch: Batch = batches.get(_layer(path.style))
		if batch:
			batch.add(path, doc.heights.get(path.start, 0.0), doc.heights.get(path.finish, 0.0), path_id)
	for layer in batches:
		batches[layer].apply(get_node(layer))
	var framed := false
	bounds = AABB()
	for layer in [$Paths, $Centreline, $Connective, $Invisible]:
		if layer.mesh:
			bounds = bounds.merge(layer.get_aabb()) if framed else layer.get_aabb()
			framed = true
