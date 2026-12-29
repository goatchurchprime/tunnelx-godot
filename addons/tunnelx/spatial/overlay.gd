extends Control

const _RAMP = preload("depth.tres")
const _DARK := Color(0.025, 0.045, 0.08, 0.89)
var _picks: Array[Dictionary] = []
var _press := Vector2.INF

var _cells := {}
var _names := []
var _occupied := {}
var _dirty := true
var _hint := ""

func _ready() -> void:
	resized.connect(_invalidate)

func _invalidate() -> void:
	_dirty = true
	_names.clear()
	queue_redraw()

func _reset() -> void:
	_press = Vector2.INF
	_picks.clear()
	%Readout.visible = %Measure.button_pressed or %Stations.button_pressed
	_hint = "Click two centreline stations to measure. Drag to orbit as usual." if %Measure.button_pressed else "Hover or click a station or its name."
	if not %Lines.button_pressed:
		_hint = "Show centrelines to pick stations."
	%Readout.text = _hint
	_invalidate()

func _height() -> float:
	var origin: PackedFloat64Array = %SpatialView._origin
	return origin[2] if origin.size() == 3 else 0.0

func _click(event: InputEventMouseButton) -> void:
	if event.pressed:
		_press = event.position
	elif _press.distance_to(event.position) < 4.0:
		_station(event.position)
		_press = Vector2.INF

# Build the pick grid once per camera pose. Hidden names remain pickable
# at their actual endpoints, including when Measure is used on its own.
func _project() -> void:
	if not _dirty:
		return
	_dirty = false
	_cells.clear()
	var axes: Basis = %Camera.basis
	var scale: float = size.y / %Camera.size
	var visible_rect := Rect2(Vector2.ZERO, size).grow(9)
	for layer in %SpatialView._layers:
		if not layer.visible or not layer.get_node("Centreline").visible:
			continue
		var local: Vector3 = owner._centre - layer.position
		for station in layer._stations:
			var point: Vector3 = layer._stations[station]
			var offset := point - local
			var pixel := size * 0.5 + Vector2(offset.dot(axes.x), -offset.dot(axes.y)) * scale
			if not visible_rect.has_point(pixel):
				continue
			var cell := Vector2i((pixel / 20.0).floor())
			_cells.get_or_add(cell, []).append({"name": station, "pixel": pixel, "colour": layer._label_colour(point, layer._station_colours[station]),
				"point": point + layer.position, "depth": offset.dot(axes.z), "source": layer._source._state.title})

func _nearest(pixel: Vector2) -> Dictionary:
	_project()
	var best := 81.0
	var selected := {}
	var cell := Vector2i((pixel / 20.0).floor())
	for x in range(cell.x - 1, cell.x + 2):
		for y in range(cell.y - 1, cell.y + 2):
			for item in _cells.get(Vector2i(x, y), []):
				var d := pixel.distance_squared_to(item.pixel)
				if d < best or (is_equal_approx(d, best) and selected and item.depth > selected.depth):
					best = d
					selected = item
	# A visible name wins over a nearby leg, except directly on its dot.
	if best > 6.25:
		for name_hit in _names:
			if name_hit.rect.has_point(pixel):
				return name_hit.station
	return selected

func _describe(item: Dictionary) -> String:
	return "%s    ·    %.2f m    ·    %s" % [item.name, item.point.y + _height(), item.source]

func _hover(pixel: Vector2) -> void:
	if not %Stations.button_pressed:
		return
	var hit := _nearest(pixel) if pixel.is_finite() else {}
	%Readout.text = _describe(hit) if hit else _hint

func _station(pixel: Vector2) -> void:
	var selected := _nearest(pixel)
	if selected.is_empty():
		%Readout.text = "No station near the pointer. Zoom in or show centrelines."
		return
	if not %Measure.button_pressed:
		_picks.assign([selected])
		_hint = _describe(selected)
		%Readout.text = _hint
		queue_redraw()
		return
	if _picks.size() == 2:
		_picks.clear()
	_picks.append(selected)
	var a: Vector3 = _picks[0].point
	var text := "A  %s  ·  %.2f m" % [_picks[0].name, a.y + _height()]
	if _picks.size() == 1:
		text += "    %s    ·    Click the second station" % selected.source
	else:
		var b: Vector3 = selected.point
		var v := b - a
		var horizontal := Vector2(v.x, v.z).length()
		var bearing := "%.1f°" % fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0) if horizontal > 0.001 else "—"
		text += "     B  %s  ·  %.2f m" % [selected.name, b.y + _height()]
		text += "\nDistance %.2f m     Horizontal %.2f m     ΔZ %+.2f m     Grid bearing %s" % [v.length(), horizontal, v.y, bearing]
	_hint = text
	%Readout.text = text
	queue_redraw()

func _reserve(rect: Rect2) -> bool:
	return preload("label_pool.gd")._reserve(_occupied, rect, Rect2(Vector2.ZERO, size))

func _text(font: Font, at: Vector2, text: String, pixels: int, colour: Color) -> void:
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels, 4, Color.BLACK)
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels, colour)

func _station_names() -> void:
	_project()
	var font := get_theme_default_font()
	for group in _cells.values():
		var station: Dictionary = group[0]
		for other in group:
			if other.depth > station.depth:
				station = other
		var at: Vector2 = station.pixel
		if not %Measure.button_pressed and _picks and _picks[0].point == station.point:
			continue
		draw_circle(at, 2.5, Color.BLACK)
		draw_circle(at, 1.5, station.colour)
		var name_size := font.get_string_size(station.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
		var rect := Rect2(at + Vector2(5, -name_size.y), name_size)
		if not _reserve(rect):
			continue
		_names.append({"rect": rect, "station": station})
		_text(font, at + Vector2(5, -3), station.name, 12, station.colour)

func _draw() -> void:
	if not is_node_ready():
		return
	var pool = %SpatialView.get_node("Labels")
	pool._sync()
	_occupied = pool._occupied.duplicate() if pool.visible else {}
	_names.clear()
	var show_key: bool = %SpatialView._has_heights and ((%Areas.button_pressed and not %BySubset.button_pressed) or (%Lines.button_pressed and %Depth.button_pressed))
	if show_key:
		_reserve(Rect2(size.x - 106, 0, 106, minf(size.y, 342)))
	if %Stations.button_pressed:
		_station_names()
	if show_key:
		_key()
	var previous := Vector2.ZERO
	for i in _picks.size():
		var p: Vector2 = %Camera.unproject_position(_picks[i].point)
		if i:
			draw_line(previous, p, Color.BLACK, 3.5, true)
			draw_line(previous, p, Color.WHITE, 1.5, true)
		draw_circle(p, 6, Color.BLACK)
		draw_circle(p, 4, Color.YELLOW)
		var label: String = ("A" if i == 0 else "B") if %Measure.button_pressed else _picks[i].name
		var font := get_theme_default_font()
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		if Rect2(Vector2.ZERO, size).has_point(p):
			var x := p.x + 8 if p.x + width + 10 < size.x else p.x - width - 8
			_text(font, Vector2(maxf(2, x), maxf(16, p.y - 6)), label, 15, Color.YELLOW)
		previous = p

func _key() -> void:
	var low: float = %SpatialView._low + _height()
	var span: float = %SpatialView._span
	var steps := clampi(int((size.y - 72) / 32), 2, 10) if span > 0 else 0
	var height := maxi(10, steps * 28)
	var x := size.x - 96.0
	draw_rect(Rect2(x - 10, 10, 98, height + 52), _DARK)
	var font := get_theme_default_font()
	draw_string(font, Vector2(x, 29), "Elevation (m)", HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	for i in height:
		var level := 1.0 - float(i) / (height - 1) if steps else 0.5
		draw_rect(Rect2(x, 41 + i, 15, 1), _RAMP.gradient.sample(level))
	var digits := clampi(1 - floori(log(maxf(span, 0.001)) / log(10.0)), 0, 3) if span else 2
	for i in steps + 1:
		var y := 41 + i * 28
		var value := low + span * (1.0 - float(i) / maxi(1, steps))
		draw_line(Vector2(x + 15, y), Vector2(x + 20, y), Color.WHITE)
		draw_string(font, Vector2(x + 24, y + 4), "%.*f" % [digits, value], HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
