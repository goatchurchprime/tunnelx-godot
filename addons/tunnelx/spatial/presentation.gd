extends Node3D

const Sketch = preload("../document/sketch.gd")
const Areas = preload("../geometry/areas.gd")
const AreaFill = preload("../rendering/area_fill.gd")

var _bounds := AABB()
var _leg_points := PackedVector3Array()
var _leg_ids := PackedInt32Array()
# Only real endpoints are survey stations. Bends are rendering vertices.
var _labels := {}
var _stations := {}
var _notes := []
var _colour: Color
var _without_z := 0
var _drawn := 0
var _source: Node

static func _lines(points: PackedVector3Array, colour: Color) -> ArrayMesh:
	if points.is_empty():
		return null
	var colours := PackedColorArray()
	colours.resize(points.size())
	colours.fill(colour)
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, data)
	return mesh

# Interpolate along the path exactly as for a sloping area boundary.
static func _append(points: PackedVector3Array, stroke: Sketch.OnePath, a: float, b: float) -> void:
	var curve := stroke._curve()
	var length := 0.0
	for i in range(1, curve.size()):
		length += curve[i - 1].distance_to(curve[i])
	var previous := Vector3(curve[0].x, a, curve[0].y) * 0.1
	var distance := 0.0
	for i in range(1, curve.size()):
		var p := curve[i]
		distance += curve[i - 1].distance_to(p)
		# A vertical pitch can have zero length in plan.
		var t := distance / length if length else float(i) / (curve.size() - 1)
		var next := Vector3(p.x, lerpf(a, b, t), p.y) * 0.1
		points.append(previous)
		points.append(next)
		previous = next

func _build(source: Node, offset: Vector3, matches: Dictionary, colour: Color, fallback_z: float) -> void:
	_source = source
	position = offset
	_colour = colour
	var doc: Sketch = source._state.doc
	var ink := PackedVector3Array()
	for i in doc.paths.size():
		var p := doc.paths[i]
		if p.style in ["connective", "invisible"] or p._elevation_centreline:
			continue
		# Keep the whole path flat instead of inventing a slope to the floor.
		var known := doc.heights.has(p.start) and doc.heights.has(p.finish)
		if not known:
			_without_z += 1
		var a: float = doc.heights[p.start] if known else fallback_z
		var b: float = doc.heights[p.finish] if known else fallback_z
		if p.style == "centreline":
			if known and p.tail:
				_labels[_leg_points.size()] = p.tail
			_append(_leg_points, p, a, b)
			if known and p.head:
				_labels[_leg_points.size() - 1] = p.head
			for segment in p.points.size() - 1:
				_leg_ids.append(matches.get(i, -1) if known else -1)
		else:
			_append(ink, p, a, b)
	if not ink.is_empty():
		$Paths.mesh = _lines(ink, Color("e7f5ff"))
		# Derive from the intact topology. Removing paths invalidates signed
		# boundary indices and can create spurious faces at unlevelled ends.
		var faces := Areas._snapshot(doc)
		var mesh := AreaFill._surface_mesh(doc, faces, fallback_z)
		for face in faces:
			face.free()
		if mesh:
			# Compute face normals once in sketch-local metres. Differences
			# of adjacent fragment positions lose precision at cave scale.
			var surface := SurfaceTool.new()
			surface.create_from(mesh, 0)
			surface.generate_normals()
			$Areas.mesh = surface.commit()
	var bounds := AABB()
	if _leg_points.size():
		bounds = AABB(_leg_points[0], Vector3.ZERO)
		for p in _leg_points:
			bounds = bounds.expand(p)
	if ink.size():
		bounds = bounds.merge($Paths.mesh.get_aabb()) if _leg_points.size() else $Paths.mesh.get_aabb()
	_bounds = AABB(bounds.position + offset, bounds.size)

# Prefer the mapped fontcolours label ink. Survey subsets often have no
# colour rule at all, so derive a repeatable hue from their name.
func _ink(path: Sketch.OnePath, styles, colour: Color) -> Color:
	var tags: Array = styles._attributes(path)
	if tags:
		if colour != Color.BLACK:
			return colour
		return Color(styles._area_colour(tags.back()), 1.0)
	if path._subsets.is_empty():
		return Color.WHITE if colour == Color.BLACK else colour
	var tag := path._subsets[-1]
	if AreaFill._SUBSETS.has(tag):
		return Color(AreaFill._SUBSETS[tag])
	return Color.from_hsv((tag.hash() % 360) / 360.0, 0.57, 1.0)

# Refresh takes a snapshot. Rendering never needs a live editor or path.
func _annotations(styles, floor_y: float) -> void:
	var doc: Sketch = _source._state.doc
	var labels := preload("../rendering/plan_labels.gd").new()
	labels._styles = styles
	labels._load_labels(doc)
	for id in labels._items:
		var path := doc.paths[id]
		var item: Dictionary = labels._items[id]
		var height: float = doc.heights.get(path.start, floor_y * 10.0)
		var anchor := path.points[0]
		var lines := PackedStringArray()
		for line in item.lines:
			lines.append(line.text)
		var area: Dictionary = styles._lookup(path, "labels", "area")
		var em: float = item.factor * labels._EM
		_notes.append({"id": path.get_instance_id(), "text": "\n".join(lines), "font": item.font,
				"colour": _ink(path, styles, item.colour), "point": Vector3(anchor.x, height, anchor.y) * 0.1,
				"align": Vector2(path._label.x + 1, 1 - path._label.y) * 0.5,
				"extent": item.rect.size / em, "metres": em * 0.1,
				"major": path._label.style == "area" or em >= float(area.get("size", labels._SIZES.area))})
	labels.free()
	var symbols := preload("../rendering/plan_symbols.gd").new()
	symbols._styles = styles
	symbols._load_symbols(doc)
	var ink := PackedVector3Array()
	for id in symbols._items:
		var path := doc.paths[id]
		var height: float = doc.heights.get(path.start, floor_y * 10.0) * 0.1
		for part in symbols._items[id]:
			var line: PackedVector2Array = part.points
			for i in range(0 if part.filled else 1, line.size()):
				ink.append(Vector3(line[i - 1].x * 0.1, height, line[i - 1].y * 0.1))
				ink.append(Vector3(line[i].x * 0.1, height, line[i].y * 0.1))
	symbols.free()
	$Symbols.mesh = _lines(ink, Color("ffe496"))

func _mask(covered: Dictionary) -> void:
	_stations.clear()
	var points := PackedVector3Array()
	for i in _leg_ids.size():
		if not covered.has(_leg_ids[i]):
			for end in range(2 * i, 2 * i + 2):
				points.append(_leg_points[end])
				if _labels.has(end):
					_stations[_labels[end]] = _leg_points[end]
	# Claim after drawing so every segment of the same shot survives together.
	for id in _leg_ids:
		if id >= 0:
			covered[id] = true
	_drawn = points.size() / 2
	$Centreline.mesh = _lines(points, _colour)
