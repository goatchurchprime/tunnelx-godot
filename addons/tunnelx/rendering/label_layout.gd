extends RefCounted

# Font sizes are in drawing units. Use the CUCC plane styles for steps,
# question marks and cave names, and TunnelX base sizes for the others.
const _SIZES := {"default": 10, "qm": 14, "step": 17, "note": 4, "passage": 23,
	"area": 34, "entrance": 30, "cave": 50, "label": 50}
const _EM := 64
var _fonts := {}

func _font(style: String, attrs: Dictionary) -> Font:
	var key := style + str(attrs.get("fontname", "")) + str(attrs.get("fontstyle", ""))
	if not _fonts.has(key):
		var font := SystemFont.new()
		if attrs.get("fontname", "") == "Serif" or (not attrs and style in ["step", "qm", "default"]):
			font.font_names = ["Times New Roman", "Liberation Serif", "DejaVu Serif"]
		else:
			font.font_names = ["Arial", "Liberation Sans", "DejaVu Sans"]
		if attrs.get("fontname", "") not in ["", "Serif"]:
			font.font_names = PackedStringArray([attrs.fontname]) + font.font_names
		font.font_weight = 700 if "BOLD" in attrs.get("fontstyle", "") else 400
		font.font_italic = "ITALIC" in attrs.get("fontstyle", "")
		font.generate_mipmaps = true
		_fonts[key] = font
	return _fonts[key]

# Java PathLabelElement. Justification and the last denominator persist
# across cells. Width, top width, height and font scale apply to one cell.
static func _cell(raw: String, state: Dictionary) -> Dictionary:
	var text := raw.trim_prefix(";").replace("\t", "    ").strip_edges()
	var cell := {"magnify": 1.0, "continued": raw.begins_with(";")}
	while text.begins_with("%"):
		var end := text.find("%", 1)
		if end < 0:
			break
		var tag := text.substr(1, end - 1)
		match tag:
			"left": state.align = 0.0
			"centre", "center": state.align = 0.5
			"right": state.align = 1.0
			_:
				var slash := tag.find("/")
				if slash <= 0:
					break
				var kind := tag.left(1)
				var num := tag.left(slash)
				if kind in ["h", "t", "v", "f"]:
					num = num.substr(1)
				num = num.strip_edges()
				var den := tag.substr(slash + 1).strip_edges()
				if not num.is_valid_float() or (den and not den.is_valid_float()):
					break
				var divisor: float = state.den if den.is_empty() else den.to_float()
				if divisor <= 0 or num.to_float() < 0:
					break
				var value := num.to_float() / divisor
				if not is_finite(value * 10.0):
					break
				state.den = divisor
				match kind:
					"f": cell.magnify = value
					"t": cell.top_width = value * 10.0
					"v": cell.height = value * 10.0
					_: cell.width = value * 10.0
		text = text.substr(end + 1).strip_edges()
	cell.align = state.align
	cell.text = text
	return cell

# The two edges advance independently. A zero width at one end makes
# a triangle. Java clips its centred outline to the inside of the cell.
static func _shape(cell: Dictionary, stroke: float) -> Array[PackedVector2Array]:
	var parts: Array[PackedVector2Array] = []
	if cell.height <= 0 or (cell.width == 0 and cell.top_width == 0):
		return parts
	var poly := PackedVector2Array([Vector2(cell.top_x, 0)])
	if cell.top_width > 0:
		poly.append(Vector2(cell.top_x + cell.top_width, 0))
	poly.append(Vector2(cell.x + cell.width, cell.height))
	if cell.width > 0:
		poly.append(Vector2(cell.x, cell.height))
	if cell.text == "%blackrect%":
		parts.append(poly)
	else:
		for i in poly.size():
			var a := poly[i-1]
			var b := poly[i]
			var inward := -a.direction_to(b).orthogonal() * stroke * 0.5
			var strip := PackedVector2Array([a, b, b + inward, a + inward])
			parts.append_array(Geometry2D.intersect_polygons(poly, strip))
	return parts

func _layout(path, label: Dictionary, styles) -> Dictionary:
	if not label or label.style in ["", "survey"] or label.text.strip_edges().is_empty():
		return {}
	var attrs: Dictionary = styles._lookup(path, "labels", label.style) if styles else {}
	if styles and not attrs:
		attrs = styles._lookup(path, "labels", "default")
	var font := _font(label.style, attrs)
	var size := float(attrs.get("size", _SIZES.get(label.style, 10)))
	var colour: Color = styles._colour(attrs.get("labelcolour", ""), Color.BLACK) if styles else Color.BLACK
	if size <= 0:
		return {}
	var factor := size / _EM
	# Java's line advance is ascent alone. Anchor the entire rectangle at
	# the first node, with positive relative Y at the top of the rectangle.
	var advance := ceilf(font.get_ascent(_EM) * factor)
	var descent := ceilf(font.get_descent(_EM) * factor)
	var width := 0.0
	var state := {"align": 0.0, "den": -1.0}
	var height := 0.0
	var stroke := size * 0.08
	var lines := []
	for raw in label.text.strip_edges().split("\n"):
		var line := _cell(raw, state)
		if not line.has("width"):
			line.width = font.get_string_size(line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _EM).x * factor
		line.top_width = line.get("top_width", line.width)
		line.height = line.get("height", advance * line.magnify)
		if line.continued and lines:
			var previous: Dictionary = lines.back()
			line.x = previous.x + previous.width
			line.top_x = previous.top_x + previous.top_width
			line.y = previous.y
		else:
			line.x = 0.0
			line.top_x = 0.0
			line.y = height
			# Only the first cell advances the row, even for a zero-height
			# spacer followed by a tall arrow on the same row.
			height += line.height
		width = maxf(width, line.x + line.width)
		lines.append(line)
	var start: Vector2 = path.points[0]
	var end: Vector2 = path.points[-1]
	var origin := start + Vector2(-width * (label.x + 1) / 2, height * (label.y - 1) / 2)
	var rect := Rect2(origin, Vector2(width, height))
	var arrow := PackedVector2Array()
	if label.arrow and start.distance_to(end) > 1.5:
		var along := start.direction_to(end)
		var tip := end - 5 * along
		var wing := 3 * along.orthogonal()
		arrow = PackedVector2Array([start + along * 1.5, end, tip + wing, end, tip - wing])
	var bounds := rect
	for line in lines:
		line.baseline = origin + Vector2(line.x + line.align * (width - line.width), line.y + line.height - descent)
		if line.text in ["%blackrect%", "%whiterect%"]:
			line.parts = _shape(line, stroke)
			line.text = ""
			for part in line.parts:
				for point in part:
					bounds = bounds.expand(origin + Vector2(0, line.y) + point)
	return {"rect": bounds, "frame": rect, "lines": lines, "factor": factor, "font": font, "arrow": arrow,
		"box": label.box, "colour": colour, "stroke": stroke}
