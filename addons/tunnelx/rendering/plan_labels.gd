extends Node2D

const Sketch = preload("../document/sketch.gd")
const _Layout = preload("label_layout.gd")
var _layout_engine := _Layout.new()
var _styles
var _items := {}
var _mask: Image
var _outside := {}
var _detail := false
@onready var _camera := get_viewport().get_camera_3d()

func _load_labels(doc: Sketch) -> void:
	_items.clear()
	for id in doc.paths.size():
		var path := doc.paths[id]
		if path.style == "connective" and path._label:
			_layout(id, path, path._label)
	queue_redraw()

func _layout(id: int, path: Sketch.OnePath, label: Dictionary) -> void:
	_items.erase(id)
	var item := _layout_engine._layout(path, label, _styles)
	if item:
		_items[id] = item
	queue_redraw()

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
			draw_rect(item.frame, ink, false, item.stroke, true)
		if item.arrow:
			draw_polyline(item.arrow, ink, item.stroke, true)
		for line in item.lines:
			if line.has("parts"):
				draw_set_transform(item.frame.position + Vector2(0, line.y))
				for part in line.parts:
					draw_colored_polygon(part, ink)
				continue
			if line.text.is_empty() or line.magnify == 0:
				continue
			draw_set_transform(line.baseline, 0, Vector2.ONE * item.factor * line.magnify)
			draw_string(item.font, Vector2.ZERO, line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _Layout._EM, ink)
		draw_set_transform(Vector2.ZERO)
