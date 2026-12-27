extends Node2D

const World = preload("../rendering/sketch_world.gd")
const Stations = preload("plan_stations.gd")
const Sketch = preload("../document/sketch.gd")
var _stations := {}
var _station_scale := 1.0
var _font: Font

# Capture the active sketch before yielding. No editor selection masks, scans,
# underlays, draft strokes or multiplayer pointers enter this viewport.
func _prepare(editor, detail: bool, survey: bool, names: bool, factor: float) -> void:
	var doc: Sketch = editor.document
	var camera := $"../Plan/Camera3D" as Camera3D
	camera.transform = editor.camera.transform
	camera.size = editor.camera.size
	camera.near = editor.camera.near
	camera.far = editor.camera.far
	# Station text is 0.9 m high at overview scale, capped at 13 screen pixels.
	_station_scale = minf(13.0 * factor, 0.9 * get_viewport_rect().size.y / camera.size) / 52.0
	_font = editor.get_node("%PlanLabels")._layout_engine._font("default", {})
	var batch := World.Batch.new()
	batch._detail = true
	batch._tolerance = editor.world._tolerance
	var labels = $"../Labels"
	labels._detail = true
	labels._outside = editor.get_node("%PlanLabels")._outside.duplicate()
	if detail:
		var items: Dictionary = editor.get_node("%PlanLabels")._items
		for id in items:
			labels._items[id] = items[id].duplicate()
			labels._items[id].colour = Color.BLACK
		$"../Labels/Symbols"._items = editor.get_node("%PlanSymbols")._items.duplicate()
	labels._process(0)
	var stations := {}
	var included := {}
	for i in doc.paths.size():
		var path := doc.paths[i]
		var leg := path.style == "centreline"
		if leg and survey:
			if path.tail:
				stations[path.start] = path.tail
			if path.head:
				stations[path.finish] = path.head
		if i in labels._outside:
			continue
		if leg:
			if not survey:
				continue
			included[path.start] = true
			included[path.finish] = true
		elif not detail or path.style in ["connective", "invisible"]:
			continue
		# Printed survey legs remain visible even in publication styles
		# that suppress the centreline.
		batch._styles = null if leg else editor.world._styles
		batch.add(path, 0, 0, i)
	batch.colours.fill(Color.BLACK)
	batch.apply($"../Plan/SketchWorld/Paths")
	for id in included:
		var xy: Vector2 = doc.positions[id]
		var point := camera.unproject_position(Vector3(xy.x, 0, xy.y) * 0.1)
		if get_viewport_rect().grow(100 * factor).has_point(point):
			_stations[id] = [point, Stations._short_name(doc, stations, id) if names and stations.has(id) else ""]
	var bar = $"../Scale"
	bar.scale = Vector2.ONE * factor
	bar.position = Vector2(18 * factor, get_viewport_rect().size.y - 52 * factor)
	bar._paper = true
	bar._process(0)
	queue_redraw()

func _draw() -> void:
	for station in _stations.values():
		draw_set_transform(station[0], 0, Vector2.ONE * _station_scale)
		draw_circle(Vector2.ZERO, 10, Color.BLACK, true, -1, true)
		if station[1]:
			var baseline := Vector2(16, -16)
			draw_string_outline(_font, baseline, station[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 52, 8, Color.WHITE)
			draw_string(_font, baseline, station[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 52, Color.BLACK)
