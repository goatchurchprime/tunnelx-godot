extends Node2D

const Sketch = preload("../document/sketch.gd")
const _Layout = preload("label_layout.gd")
var _layout_engine := _Layout.new()
var _styles
var _items := {}
var _mask: Image
var _outside := {}
var _detail := false
var _z_filter
@onready var _camera := get_viewport().get_camera_3d()

# Font discovery and shaping can exceed an entire frame on first use.
# The worker owns its font cache and receives no live paths or scene nodes.
static func _shape(inputs: Dictionary, engine: _Layout, styles, results: Dictionary) -> void:
	for id in inputs:
		var path: Dictionary = inputs[id]
		var item := engine._layout(path, path._label, styles)
		if item:
			results[id] = item

func _load_labels(doc: Sketch, budget = null) -> void:
	_items.clear()
	var inputs := {}
	for id in doc.paths.size():
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		var path := doc.paths[id]
		if path.style == "connective" and path._label:
			if budget:
				inputs[id] = {"points": path.points, "_subsets": path._subsets, "_label": path._label.duplicate(true)}
			else:
				_layout(id, path, path._label)
	if inputs:
		var engine := _Layout.new()
		var styles := preload("../xml/symbol_styles.gd").new()
		styles._active = _styles._active
		styles._mapping = _styles._mapping.duplicate()
		styles._groups = _styles._groups.duplicate()
		var results := {}
		var task := WorkerThreadPool.add_task(_shape.bind(inputs, engine, styles, results))
		budget._tasks.append(task)
		await budget._wait(task)
		if budget._dirty or budget._cancelled:
			return
		_layout_engine = engine
		_items = results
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
		if _z_filter and not _z_filter._path(owner.document.paths[id]):
			continue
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
