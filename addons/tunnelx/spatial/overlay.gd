extends Control

const _RAMP = preload("depth.tres")
const _DARK := Color(0.025, 0.045, 0.08, 0.89)
var _picks: Array[Dictionary] = []
var _press := Vector2.INF

func _reset() -> void:
	_press = Vector2.INF
	_picks.clear()
	%Readout.visible = %Measure.button_pressed
	%Readout.text = "Click two centreline stations to measure. Drag to orbit as usual."
	queue_redraw()

func _height() -> float:
	var origin: PackedFloat64Array = %SpatialView._origin
	return origin[2] if origin.size() == 3 else 0.0

func _click(event: InputEventMouseButton) -> void:
	if event.pressed:
		_press = event.position
	elif _press.distance_to(event.position) < 4.0:
		_station(event.position)
		_press = Vector2.INF

func _station(pixel: Vector2) -> void:
	# Orthographic projection. Rank stations by distance on screen, then
	# favour the nearer end of a shot seen end-on. No per-station nodes.
	var camera: Camera3D = %Camera
	var axes := camera.basis
	var scale := camera.size / maxf(1.0, size.y)
	var delta := pixel - size * 0.5
	var focus: Vector3 = owner._centre + (axes.x * delta.x - axes.y * delta.y) * scale
	var best := 9.0 * 9.0
	var depth := -INF
	var selected := {}
	for layer in %SpatialView._layers:
		if not layer.visible or not layer.get_node("Centreline").visible:
			continue
		var local: Vector3 = focus - layer.position
		for station in layer._stations:
			var point: Vector3 = layer._stations[station]
			var offset := point - local
			var d := offset.slide(axes.z).length_squared() / (scale * scale)
			var z := offset.dot(axes.z)
			if d < best - 0.001 or (absf(d - best) < 0.001 and z > depth):
				best = d
				depth = z
				selected = {"name": station, "point": point + layer.position, "source": layer._source._state.title}
	if selected.is_empty():
		%Readout.text = "No station near the pointer. Zoom in or show centrelines."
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
	%Readout.text = text
	queue_redraw()

func _draw() -> void:
	if not is_node_ready():
		return
	if %SpatialView._has_heights and (%Areas.button_pressed or (%Lines.button_pressed and %Depth.button_pressed)):
		_key()
	var previous := Vector2.ZERO
	for i in _picks.size():
		var p: Vector2 = %Camera.unproject_position(_picks[i].point)
		if i:
			draw_line(previous, p, Color.BLACK, 3.5, true)
			draw_line(previous, p, Color.WHITE, 1.5, true)
		draw_circle(p, 6, Color.BLACK)
		draw_circle(p, 4, Color.YELLOW)
		var label := "A" if i == 0 else "B"
		draw_string_outline(get_theme_default_font(), p + Vector2(8, -6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color.BLACK)
		draw_string(get_theme_default_font(), p + Vector2(8, -6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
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
