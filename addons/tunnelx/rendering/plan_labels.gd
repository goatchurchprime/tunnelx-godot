extends Node2D

const Sketch = preload("../document/sketch.gd")
# Font sizes are in drawing units. Use the CUCC plane styles for steps,
# question marks and cave names, and TunnelX base sizes for the others.
const _SIZES := {"default": 10, "qm": 14, "step": 17, "note": 4, "passage": 23,
	"area": 34, "entrance": 30, "cave": 50, "label": 50}
const _EM := 64
var _styles
var _fonts := {}
var _items := {}
var _mask: Image
var _outside := {}
var _detail := false
@onready var _camera := get_viewport().get_camera_3d()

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

func _load_labels(doc: Sketch) -> void:
	_items.clear()
	for id in doc.paths.size():
		var path := doc.paths[id]
		if path.style == "connective" and path._label:
			_layout(id, path, path._label)
	queue_redraw()

func _layout(id: int, path: Sketch.OnePath, label: Dictionary) -> void:
	_items.erase(id)
	queue_redraw()
	if not label or label.style in ["", "survey"] or label.text.strip_edges().is_empty():
		return
	var attrs: Dictionary = _styles._lookup(path, "labels", label.style) if _styles else {}
	if _styles and not attrs:
		attrs = _styles._lookup(path, "labels", "default")
	var font := _font(label.style, attrs)
	var size := float(attrs.get("size", _SIZES.get(label.style, 10)))
	var colour: Color = _styles._colour(attrs.get("labelcolour", ""), Color.BLACK) if _styles else Color.BLACK
	if size <= 0:
		return
	var factor := size / _EM
	# Java's line advance is ascent alone. Anchor the entire rectangle at
	# the first node, with positive relative Y at the top of the rectangle.
	var advance := ceilf(font.get_ascent(_EM) * factor)
	var descent := ceilf(font.get_descent(_EM) * factor)
	var width := 0.0
	var justify := 0.0
	var lines := []
	for raw in label.text.strip_edges().split("\n"):
		var text: String = raw.replace("\t", "    ").strip_edges()
		for tag in ["%left%", "%centre%", "%center%", "%right%"]:
			if text.begins_with(tag):
				justify = 0.0 if tag == "%left%" else (1.0 if tag == "%right%" else 0.5)
				text = text.trim_prefix(tag).strip_edges()
				break
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _EM).x * factor
		width = maxf(width, w)
		lines.append({"text": text, "width": w, "align": justify})
	var height := advance * lines.size()
	var start := path.points[0]
	var end := path.points[-1]
	var origin := start + Vector2(-width * (label.x + 1) / 2, height * (label.y - 1) / 2)
	var rect := Rect2(origin, Vector2(width, height))
	var arrow := PackedVector2Array()
	if label.arrow and start.distance_to(end) > 1.5:
		var along := start.direction_to(end)
		var tip := end - 5 * along
		var wing := 3 * along.orthogonal()
		arrow = PackedVector2Array([start + along * 1.5, end, tip + wing, end, tip - wing])
	for i in lines.size():
		var line: Dictionary = lines[i]
		line.baseline = origin + Vector2(line.align * (width - line.width), (i + 1) * advance - descent)
	_items[id] = {"rect": rect, "lines": lines, "factor": factor, "font": font, "arrow": arrow,
		"box": label.box, "colour": colour, "stroke": size * 0.08}

func _process(_delta: float) -> void:
	scale = Vector2.ONE * get_viewport_rect().size.y / (_camera.size * 10.0)
	position = _camera.unproject_position(Vector3.ZERO)

func _draw() -> void:
	for id in _items:
		var item: Dictionary = _items[id]
		var active := _mask != null and _mask.get_pixel(id % 256, id >> 8).r > 0.5
		var ink: Color = item.colour if _detail else (Color.MAGENTA if active else Color("548500"))
		if id in _outside and not active:
			if _detail:
				continue
			ink = Color(0.6, 0.6, 0.9)
		if item.box:
			draw_rect(item.rect, ink, false, item.stroke, true)
		if item.arrow:
			draw_polyline(item.arrow, ink, item.stroke, true)
		for line in item.lines:
			draw_set_transform(line.baseline, 0, Vector2.ONE * item.factor)
			draw_string(item.font, Vector2.ZERO, line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _EM, ink)
		draw_set_transform(Vector2.ZERO)
