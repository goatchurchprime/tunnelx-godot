extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Topology = preload("topology.gd")

var _name := ""
var _origin := Vector2.ZERO
var _angle := 0.0
var _down := 1.0
var _pixels := Vector2.ZERO

# Java reads sketchLocOffset as floats, but keeps the frame translation
# in doubles. Subtract before converting local coordinates to Vector2.
static func _offset(doc: Sketch) -> Vector2:
	return Vector2(doc.offset[0], -doc.offset[1]) if doc.offset.size() >= 2 else Vector2.ZERO

func _read(doc: Sketch, path: Sketch.Stroke) -> bool:
	var xml := XMLParser.new()
	if path.style != "connective" or path._area_signal != "frame" or not path._frame_xml:
		return false
	if xml.open_buffer(path._frame_xml.to_utf8_buffer()) != OK or xml.read() != OK:
		return false
	_name = xml.get_named_attribute_value_safe("sfsketch").replace("&space;", " ").replace("&apostrophe;", "'").replace("&backslash;", "/").replace("\\", "/")
	if _name.get_extension().to_lower() not in ["jpg", "jpeg", "png", "webp", "bmp"] or xml.get_named_attribute_value_safe("sfelevvertplane"):
		return false
	var offset := _offset(doc)
	_origin = Vector2((xml.get_named_attribute_value_safe("sfxtrans").to_float() - offset.x) * 10.0,
			(xml.get_named_attribute_value_safe("sfytrans").to_float() - offset.y) * 10.0)
	_angle = -deg_to_rad(xml.get_named_attribute_value_safe("sfrotatedeg").to_float())
	_down = xml.get_named_attribute_value_safe("sfscaledown").to_float()
	_pixels = Vector2(xml.get_named_attribute_value_safe("sfpixwidth").to_int(),
			xml.get_named_attribute_value_safe("sfpixheight").to_int())
	return _down > 0.0 and is_finite(_down) and is_finite(_angle) and _origin.is_finite()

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

func _corners() -> PackedVector2Array:
	var x := Vector2(_pixels.x / _down, 0).rotated(_angle)
	var y := Vector2(0, _pixels.y / _down).rotated(_angle)
	return PackedVector2Array([_origin, _origin + x, _origin + x + y, _origin + y, _origin])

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
		"sfxtrans": offset.x + _origin.x / 10.0, "sfytrans": offset.y + _origin.y / 10.0,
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
	var moved := Topology._copy(frame)
	moved._frame_xml = _write(doc, frame._frame_xml)
	edit._replace(doc, id, moved)
	var links := Topology._incident(doc)
	if guide >= 0:
		edit._consume(doc, guide)
		for node in [doc.paths[guide].start, doc.paths[guide].finish]:
			if links[node].all(func(i): return i == guide):
				edit._node(doc, node, null)
	# Only a closed image frame owns a rectangular outline. Leave other
	# attached cave geometry in place if it cannot follow the frame.
	if frame.start != frame.finish:
		return
	moved.points = _corners()
	var node := frame.start
	var attached := []
	var detach := doc.surveyed.has(node)
	for other in links[node]:
		if other == id or other == guide:
			continue
		var p := doc.paths[other]
		if p.style != "connective" or p._area_signal not in ["", "plan", "verysteep", "zsetrelative"]:
			detach = true
		attached.append(other)
	if detach:
		node = int(doc.positions.keys().max()) + 1
		moved.start = node
		moved.finish = node
	else:
		var axis := Sketch.Stroke.new()
		axis.start = node
		axis.finish = node
		axis.points = PackedVector2Array([frame.points[0], _origin])
		for other in attached:
			edit._replace(doc, other, Topology._warp(doc.paths[other], axis, shear))
	edit._node(doc, node, _origin, doc.heights.get(frame.start))
