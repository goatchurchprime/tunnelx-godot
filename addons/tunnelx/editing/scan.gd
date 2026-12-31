extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Elevation = preload("../geometry/elevation.gd")
const Topology = preload("topology.gd")

var _name := ""
var _origin := Vector2.ZERO
var _angle := 0.0
var _down := 1.0
var _pixels := Vector2.ZERO

# Keep projected coordinates as doubles. Only local differences fit Vector2.
static func _offset(doc: Sketch) -> PackedFloat64Array:
	return PackedFloat64Array([doc.offset[0], -doc.offset[1]]) if doc.offset.size() >= 2 else PackedFloat64Array([0, 0])

func _read(doc: Sketch, path: Sketch.OnePath) -> bool:
	var xml := XMLParser.new()
	if path.style != "connective" or path._area_signal != "frame" or not path._frame_xml:
		return false
	if xml.open_buffer(path._frame_xml.to_utf8_buffer()) != OK or xml.read() != OK:
		return false
	_name = xml.get_named_attribute_value_safe("sfsketch").replace("&space;", " ").replace("&apostrophe;", "'").replace("&backslash;", "/").replace("\\", "/")
	if _name.get_extension().to_lower() not in ["jpg", "jpeg", "png", "webp", "bmp"] or xml.get_named_attribute_value_safe("sfelevvertplane"):
		return false
	var offset := _offset(doc)
	_origin = Vector2((xml.get_named_attribute_value_safe("sfxtrans").to_float() - offset[0]) * 10.0,
			(xml.get_named_attribute_value_safe("sfytrans").to_float() - offset[1]) * 10.0)
	_angle = -deg_to_rad(xml.get_named_attribute_value_safe("sfrotatedeg").to_float())
	_down = xml.get_named_attribute_value_safe("sfscaledown").to_float()
	_pixels = Vector2(xml.get_named_attribute_value_safe("sfpixwidth").to_int(),
			xml.get_named_attribute_value_safe("sfpixheight").to_int())
	return _down > 0.0 and is_finite(_down) and is_finite(_angle) and _origin.is_finite()

# Only a shared node or a single Connective identifies a scan's survey.
# A crossing on the page says nothing about which level it belongs to.
static func _anchors(doc: Sketch, frame: Sketch.OnePath) -> Array[int]:
	var nodes: Array[int] = [frame.start]
	for index in doc._nodes[frame.start]._indices():
		var link := doc.paths[index]
		if link != frame and link.style == "connective":
			nodes.append(link.finish if link.start == frame.start else link.start)
	var anchors: Array[int] = []
	for node in nodes:
		for index in doc._nodes[node]._indices():
			var leg := doc.paths[index]
			if leg.style == "centreline" and not leg._elevation_centreline:
				if node not in anchors:
					anchors.append(node)
				break
	return anchors

# Shortest survey routes on the page. Keep the first stations beyond its
# edges separately for registration, never for selection or further traversal.
func _coverage(doc: Sketch, frame: Sketch.OnePath, roots: Array[int], trim: bool) -> Dictionary:
	var outline := trim or _pixels.x <= 0 or _pixels.y <= 0
	var polygon := frame.points if outline else _corners()
	var distance := {}
	var outside := {}
	var legs := {}
	var queue: Array[Array] = []
	for node in roots:
		distance[node] = 0.0
		Elevation._push(queue, [0.0, node])
	while queue:
		var item := Elevation._pop(queue)
		var node: int = item[1]
		if item[0] > distance[node]:
			continue
		for index in doc._nodes[node]._indices():
			var leg := doc.paths[index]
			if leg.style != "centreline" or leg._elevation_centreline:
				continue
			var other := leg.finish if leg.start == node else leg.start
			var length := 0.0
			var inside := true
			for i in leg.points.size():
				if not Geometry2D.is_point_in_polygon(leg.points[i], polygon):
					inside = false
				if i:
					length += leg.points[i-1].distance_to(leg.points[i])
			var route: float = item[0] + length
			# A straight shot can leave and re-enter a concave trim.
			if inside and outline and length > 0:
				inside = Geometry2D.clip_polyline_with_polygon(leg.points, polygon).is_empty()
			if not inside:
				outside[other] = minf(route, outside.get(other, INF))
				continue
			legs[index] = true
			if route < distance.get(other, INF):
				distance[other] = route
				Elevation._push(queue, [route, other])
	return {"legs": legs.keys(), "distance": distance, "outside": outside}

func _resolve(directory: String) -> String:
	if _name.is_absolute_path() and FileAccess.file_exists(_name):
		return _name
	# TunnelX stores paths relative to different ancestors of the drawing.
	# Keep the wallet directory. A basename like plan.jpg is ambiguous.
	var candidates := PackedStringArray()
	if not _name.is_absolute_path():
		candidates.append(_name)
	for marker in ["surveyscans/", "drawings/"]:
		var pos := _name.find(marker)
		if pos > 0:
			candidates.append(_name.substr(pos))
	if _name.get_slice("/", 0).is_valid_int():
		candidates.append("surveyscans/" + _name)
	# Older 290-scans paths embed the wallet and year in the filename.
	var wallet := RegEx.create_from_string("^wallet([0-9]+)-([0-9]{4})-").search(_name.get_file())
	if wallet:
		var year := wallet.get_string(2)
		candidates.append("surveyscans/%s/%s#%s/%s" % [year, year, wallet.get_string(1), _name.get_file()])
	while directory and directory != directory.get_base_dir():
		for relative in candidates:
			var filename := directory.path_join(relative).simplify_path()
			if FileAccess.file_exists(filename):
				return filename
		# Some wallets have been converted from PNG to JPEG. Only use
		# the same named plan in the same wallet with matching dimensions.
		for relative in candidates:
			if not relative.begins_with("surveyscans/"):
				continue
			var alt := directory.path_join(relative.get_basename() + ".jpg")
			if relative.get_file().begins_with("drawup-"):
				alt = alt.replace("/drawup-", "/plan-")
			if alt != directory.path_join(relative) and FileAccess.file_exists(alt):
				var image := Image.new()
				if image.load(alt) == OK and Vector2(image.get_size()) == _pixels:
					return alt
		directory = directory.get_base_dir()
	return ""

# Plan and spatial views share the same pixel registration in sketch metres.
func _plane(height: float) -> Transform3D:
	var centre := _origin + (_pixels * 0.5 / _down).rotated(_angle)
	var x := Vector3(cos(_angle), 0, sin(_angle))
	var y := Vector3(-x.z, 0, x.x)
	return Transform3D(Basis(x * _pixels.x, -y * _pixels.y, Vector3.UP).scaled(Vector3.ONE * (0.1 / _down)),
			Vector3(centre.x * 0.1, height, centre.y * 0.1))

func _corners() -> PackedVector2Array:
	var x := Vector2(_pixels.x / _down, 0).rotated(_angle)
	var y := Vector2(0, _pixels.y / _down).rotated(_angle)
	return PackedVector2Array([_origin, _origin + x, _origin + x + y, _origin + y, _origin])

func _uv(point: Vector2) -> Vector2:
	return (point - _origin).rotated(-_angle) * _down / _pixels

func _point_at(uv: Vector2) -> Vector2:
	return _origin + (uv * _pixels / _down).rotated(_angle)

# The saved Frame is the crop unless this viewer explicitly unticked Trim.
# Work in drawing coordinates so lookup also works before the bitmap loads.
static func _trim_indices(frame: Sketch.OnePath, state: Dictionary) -> PackedInt32Array:
	if not state.get("trimmed", {}).get(frame._path_id, true) or frame.start != frame.finish \
			or frame.points.size() < 4 or frame.points[0] != frame.points[-1]:
		return PackedInt32Array()
	var polygon := frame.points.slice(0, -1)
	var twice_area := 0.0
	for i in polygon.size():
		polygon[i] -= frame.points[0]
		if i > 0:
			twice_area += polygon[i - 1].cross(polygon[i])
	# Godot can return triangles even for a collinear outline.
	if is_zero_approx(twice_area):
		return PackedInt32Array()
	return Geometry2D.triangulate_polygon(polygon)

# In sheet coordinates the same mesh fits both views, even after rotation.
# Duplicate triangle vertices so each channel can mark one exterior edge.
func _trim_mesh(frame: Sketch.OnePath, state: Dictionary) -> ArrayMesh:
	var indices := _trim_indices(frame, state)
	if indices.is_empty():
		return null
	var outline := PackedVector2Array()
	for i in frame.points.size() - 1:
		outline.append(_uv(frame.points[i]))
	var positions := PackedVector3Array()
	var uvs := PackedVector2Array()
	var edges := PackedColorArray()
	for i in range(0, indices.size(), 3):
		var border := Color.WHITE
		for j in 3:
			var gap := absi(indices[i + (j + 1) % 3] - indices[i + (j + 2) % 3])
			if gap == 1 or gap == outline.size() - 1:
				border[j] = 0.0
		for j in 3:
			var uv := outline[indices[i + j]]
			positions.append(Vector3(uv.x - 0.5, 0.5 - uv.y, 0))
			uvs.append(uv)
			var weight := border
			weight[j] = 1.0
			edges.append(weight)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = edges
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

# Only offer edge nudges for four-sided frames in the usual corner order.
# Old drawings can have slightly skewed sides from a downsketch warp.
func _rectangle(frame: Sketch.OnePath) -> PackedVector2Array:
	if frame.points.size() != 5 or frame.start != frame.finish:
		return []
	var uv := PackedVector2Array()
	for i in 4:
		uv.append(_uv(frame.points[i]))
	for i in 4:
		var side := uv[(i + 1) % 4] - uv[i]
		if absf(side[1 - i % 2]) > 0.02 or side[i % 2] * (1 if i < 2 else -1) <= 0:
			return []
	return uv

func _move_edge(frame: Sketch.OnePath, edge: int, inward: bool) -> PackedVector2Array:
	var uv := _rectangle(frame)
	if uv.is_empty():
		return []
	var axis := edge >> 1
	var low := edge % 2 == 0
	# Left, right, top, bottom in clockwise corner numbering.
	var sides := [[0, 3], [1, 2], [0, 1], [3, 2]]
	var a: int = sides[edge][0]
	var b: int = sides[edge][1]
	var c: int = sides[edge ^ 1][0]
	var d: int = sides[edge ^ 1][1]
	var limit := minf(uv[c][axis], uv[d][axis]) - 0.01 if low else maxf(uv[c][axis], uv[d][axis]) + 0.01
	if (low and limit < 0) or (not low and limit > 1):
		return []
	var value := (uv[a][axis] + uv[b][axis]) * 0.5
	value += 0.02 if inward == low else -0.02
	value = clampf(value, 0, limit) if low else clampf(value, limit, 1)
	var points := frame.points.duplicate()
	for i in [a, b]:
		uv[i][axis] = value
		points[i] = _point_at(uv[i])
	points[4] = points[0]
	return points

func _centre(view: Rect2, maximize: bool) -> void:
	if maximize:
		var bounds := Rect2(_origin, Vector2.ZERO)
		for corner in _corners():
			bounds = bounds.expand(corner)
		_down *= maxf(bounds.size.x / view.size.x, bounds.size.y / view.size.y)
	_origin = view.get_center() - (_pixels * 0.5 / _down).rotated(_angle)

func _shift(points: PackedVector2Array) -> bool:
	if points.size() == 2:
		_origin += points[1] - points[0]
		return true
	if points.size() != 3:
		return false
	var a := points[1] - points[0]
	var b := points[2] - points[0]
	if a == Vector2.ZERO or b == Vector2.ZERO:
		return false
	var ratio := b.length() / a.length()
	var turn := a.angle_to(b)
	_origin = points[0] + (_origin - points[0]).rotated(turn) * ratio
	_angle += turn
	_down /= ratio
	return true

func _write(doc: Sketch, text: String) -> String:
	var offset := _offset(doc)
	var fields := {
		"sfxtrans": offset[0] + _origin.x / 10.0, "sfytrans": offset[1] + _origin.y / 10.0,
		"sfscaledown": _down, "sfrotatedeg": -rad_to_deg(_angle),
		"sfpixwidth": int(_pixels.x), "sfpixheight": int(_pixels.y),
	}
	for key in fields:
		var attr := RegEx.create_from_string("\\b" + key + """\\s*=\\s*("[^"]*"|'[^']*')""")
		var number := str(fields[key]) if fields[key] is int else String.num(fields[key], 14)
		var value := '%s="%s"' % [key, number]
		if attr.search(text):
			text = attr.sub(text, value)
		else:
			text = text.insert(text.find(">"), " " + value)
	return text

func _position(doc: Sketch, edit: Topology, id: int, guide: int, shear: bool) -> void:
	var frame := doc.paths[id]
	var moved := Topology._copy(doc, frame)
	moved._frame_xml = _write(doc, frame._frame_xml)
	edit._replace(doc, id, moved)
	if guide >= 0:
		edit._consume(guide)
		for node in [doc.paths[guide].start, doc.paths[guide].finish]:
			if doc._nodes[node]._indices().all(func(i): return i == guide):
				edit._node(node, null)
	if frame.start != frame.finish:
		return
	# Carry the existing outline through the change of registration.
	var old = new()
	old._read(doc, frame)
	old._pixels = _pixels
	for i in frame.points.size():
		moved.points[i] = _point_at(old._uv(frame.points[i]))
	_attach_outline(doc, edit, frame, moved, guide, shear)

# In plan coordinates Y increases downwards, so a visual left turn has
# negative cross product. Bound the infinite cut by a box beyond the paper.
static func _left_part(polygon: PackedVector2Array, a: Vector2, b: Vector2) -> PackedVector2Array:
	var result := PackedVector2Array()
	var previous := polygon[-1]
	var d := (b - a).cross(previous - a)
	for point in polygon:
		var e := (b - a).cross(point - a)
		if (d < 0) != (e < 0):
			result.append(previous.lerp(point, d / (d - e)))
		if e < 0:
			result.append(point)
		previous = point
		d = e
	return result

static func _hide_left(points: PackedVector2Array, guide: PackedVector2Array) -> PackedVector2Array:
	if points.size() < 4 or points[0] != points[-1] or guide.size() not in [2, 3]:
		return []
	if guide.size() == 3 and is_zero_approx((guide[1] - guide[0]).cross(guide[2] - guide[1])):
		return []
	var outline := points.slice(0, -1)
	var bounds := Rect2(points[0], Vector2.ZERO)
	for point in outline:
		bounds = bounds.expand(point)
	var box := bounds.grow(1.0)
	var mask := PackedVector2Array([box.position, Vector2(box.end.x, box.position.y),
			box.end, Vector2(box.position.x, box.end.y)])
	# For a bent guide remove only the sector left of BOTH directed lines.
	for i in range(1, guide.size()):
		if guide[i] == guide[i-1]:
			return []
		mask = _left_part(mask, guide[i-1], guide[i])
		if mask.size() < 3:
			return []
	if Geometry2D.intersect_polygons(outline, mask).is_empty():
		return []
	var parts := Geometry2D.clip_polygons(outline, mask)
	if parts.size() != 1 or Geometry2D.triangulate_polygon(parts[0]).is_empty():
		return []
	var cut := parts[0]
	if Geometry2D.is_polygon_clockwise(cut) != Geometry2D.is_polygon_clockwise(outline):
		cut.reverse()
	# Clipping can reorder vertices. Keep the old join if possible, otherwise
	# connect to the nearest surviving corner.
	var first := 0
	for i in cut.size():
		if cut[i].distance_squared_to(points[0]) < cut[first].distance_squared_to(points[0]):
			first = i
	var result := cut.slice(first)
	result.append_array(cut.slice(0, first))
	if result[0].distance_to(points[0]) < 0.0001:
		result[0] = points[0]
	result.append(result[0])
	return result

static func _simple_attachment(doc: Sketch, frame: Sketch.OnePath) -> bool:
	if doc.surveyed.has(frame.start):
		return false
	var joined := false
	for index in doc._nodes[frame.start]._indices():
		var link := doc.paths[index]
		if link == frame:
			continue
		if joined or link.style != "connective" or link.points.size() != 2 or link.start == link.finish \
				or link._symbols or link._label.get("style", "") or link._area_signal not in ["", "plan", "zsetrelative"]:
			return false
		joined = true
	return true

func _outline_edit(doc: Sketch, frame: Sketch.OnePath, points: PackedVector2Array) -> Topology:
	var edit := Topology.new()
	var moved := Topology._copy(doc, frame)
	moved.points = points
	edit._replace(doc, frame._index, moved)
	_attach_outline(doc, edit, frame, moved, -1, false)
	return edit

func _attach_outline(doc: Sketch, edit: Topology, frame: Sketch.OnePath, moved: Sketch.OnePath, guide: int, shear: bool) -> void:
	var id := frame._index
	var anchor := moved.points[0]
	if anchor == frame.points[0]:
		return
	var node := frame.start
	var attached := []
	var detach := doc.surveyed.has(node)
	for other in doc._nodes[node]._indices():
		if other == id or other == guide:
			continue
		var p := doc.paths[other]
		if p.style != "connective" or p._area_signal not in ["", "plan", "verysteep", "zsetrelative"]:
			detach = true
		attached.append(other)
	if detach:
		node = doc._reserve_nodes()
		moved.start = node
		moved.finish = node
	else:
		var axis := Sketch.OnePath.new()
		axis.start = node
		axis.finish = node
		axis.points = PackedVector2Array([frame.points[0], anchor])
		for other in attached:
			edit._replace(doc, other, Topology._warp(doc, doc.paths[other], axis, shear))
		axis.free()
	edit._node(node, anchor, doc.heights.get(frame.start))
