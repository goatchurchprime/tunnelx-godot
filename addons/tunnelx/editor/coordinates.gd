extends Label

const Sketch = preload("../document/sketch.gd")
const CELL := 250.0 # 25 m in drawing units
var _cells := {}
var _long_paths := []
var _pixel := Vector2.INF
var _last := Vector2.INF
var _height = null

func _ready() -> void:
	%Plan.get_parent().gui_input.connect(func(event):
		if event is InputEventMouse:
			_pixel = event.position
			_last = Vector2.INF)
	%Plan.get_parent().mouse_exited.connect(func():
		_pixel = Vector2.INF
		text = "")

func _reset() -> void:
	_cells.clear()
	_long_paths.clear()
	_last = Vector2.INF

func _process(_delta: float) -> void:
	if _pixel == Vector2.INF or not is_visible_in_tree() or not owner.document:
		return
	_height_at(owner._point(_pixel))

# The host can poll before the footer processes this frame.
func _height_at(point: Vector2):
	if point != _last:
		_last = point
		_read(point)
	return _height

# Limit mouse motion work to nearby paths. Large frames stay out of the grid.
func _index(doc: Sketch) -> void:
	for path in doc.paths:
		var box := Rect2(path.points[0], Vector2.ZERO)
		for point in path._curve(owner.world._tolerance):
			box = box.expand(point)
		var start := Vector2i((box.position / CELL).floor())
		var end := Vector2i((box.end / CELL).floor())
		if (end.x - start.x + 1) * (end.y - start.y + 1) > 64:
			_long_paths.append(path)
			continue
		for x in range(start.x, end.x + 1):
			for y in range(start.y, end.y + 1):
				_cells.get_or_add(Vector2i(x, y), []).append(path)

func _nearby(doc: Sketch, point: Vector2, margin: float) -> Array:
	if margin > CELL:
		return doc.paths
	if not _cells and not _long_paths:
		_index(doc)
	var paths := _long_paths.duplicate()
	var a := Vector2i(((point - Vector2.ONE * margin) / CELL).floor())
	var b := Vector2i(((point + Vector2.ONE * margin) / CELL).floor())
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			paths.append_array(_cells.get(Vector2i(x, y), []))
	return paths

func _read(point: Vector2) -> void:
	var doc: Sketch = owner.document
	var offset := doc.offset
	var x := point.x * 0.1
	var y := -point.y * 0.1
	var z0 := 0.0
	if offset.size() == 3:
		x += offset[0]
		y += offset[1]
		z0 = offset[2]
	var sample := _sample(doc, point) if %sketches._editing else ["", null]
	_height = sample[1]
	if _height != null:
		%Z._cursor = _height
	var altitude := "—" if sample[1] == null else "%.2f m" % (z0 + sample[1] * 0.1)
	text = "X %.2f   Y %.2f   Z %s   %s" % [x, y, altitude, sample[0]]

func _sample(doc: Sketch, point: Vector2) -> Array:
	var nodes = %PlanNodes
	var margin: float = 50.0 * owner.camera.size / %Plan.size.y
	if nodes.visible and nodes._active in nodes._visible_ids and nodes._last_scale > 0 and nodes._hit(nodes._active, point):
		return ["Node", doc.heights.get(nodes._active)]
	var best_node := -1
	var best_path: Sketch.OnePath
	var along := 0.0
	var total := 0.0
	var nearest := INF
	var node_distance: float = (margin + nodes._width * 2.0) ** 2
	for path: Sketch.OnePath in _nearby(doc, point, margin + nodes._width * 2.0):
		if not owner._visible_path(path) or not %subs._matches(path):
			continue
		if nodes.visible:
			for id in [path.start, path.finish]:
				if not %Z._node(id):
					continue
				var d := point.distance_squared_to(doc.positions[id])
				if d < node_distance or (d == node_distance and (best_node < 0 or id < best_node)):
					node_distance = d
					best_node = id
		if best_node >= 0:
			continue
		var length := 0.0
		var curve := path._curve(owner.world._tolerance)
		if %Z._enabled:
			curve = %Z._clip(path, curve)
		for i in range(1, curve.size()):
			var a := curve[i - 1]
			var b := curve[i]
			var hit := Geometry2D.get_closest_point_to_segment(point, a, b)
			var d := point.distance_squared_to(hit)
			if d < nearest and d <= (margin + nodes._width) ** 2:
				nearest = d
				best_path = path
				along = length + a.distance_to(hit)
			length += a.distance_to(b)
		if best_path == path:
			total = length
	if best_node >= 0:
		return ["Node", doc.heights.get(best_node)]
	if best_path:
		if not total or not doc.heights.has(best_path.start) or not doc.heights.has(best_path.finish):
			return ["Path", null]
		var span: Vector2 = %Z._span(best_path)
		return ["Path", lerpf(doc.heights[best_path.start], doc.heights[best_path.finish], lerpf(span.x, span.y, along / total))]
	if owner.world.get_node("AreaFill").visible:
		# A picked area disambiguates overlapping passage levels.
		var area := []
		for i in range(doc._areas.size(), -1, -1):
			var index: int = owner._selected_area if i == doc._areas.size() else i
			if index < 0 or index >= doc._areas.size():
				continue
			var face: Sketch.OneArea = doc._areas[index]
			if not %Z._area(face) or not face._visible or face.effect != 0 or not face.bounds.grow(Sketch.OnePath._FLATNESS).has_point(point):
				continue
			if Geometry2D.is_point_in_polygon(point, face._plan_points):
				if area:
					return ["Overlapping areas", null]
				for step in face.boundary:
					var p := doc.paths[absi(step) - 1]
					if not doc.heights.has(p.finish if step > 0 else p.start):
						return ["Area mean", null]
				area = ["Area mean", face.z]
				if index == owner._selected_area:
					return area
		if area:
			return area
	return ["", null]
