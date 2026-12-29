extends VBoxContainer

# Limits are local drawing units. Only the controls and footer use survey metres.
const Sketch = preload("../document/sketch.gd")
var _limits := Vector2(-50, 50)
var _enabled := false
var _offset := 0.0
var _cursor = null
var _heights := {}
const _EPS := 0.001 # Drawing units. Allow for float32 GPU endpoint rounding.

func _ready() -> void:
	$Enabled.toggled.connect(_toggle)
	$Actions/Selection.pressed.connect(func():
		if not _from_selection():
			%Status.text = "Select a path, node or area with a known height first.")
	$Actions/Cursor.pressed.connect(_from_cursor)
	$Actions/Up.pressed.connect(_move.bind(1))
	$Actions/Down.pressed.connect(_move.bind(-1))
	$Actions/Widen.pressed.connect(_resize.bind(2.0))
	$Actions/Narrow.pressed.connect(_resize.bind(0.5))
	$Fields/Lower.value_changed.connect(func(value):
		var low: float = (value - _offset) * 10
		_set_band(Vector2(low, maxf(low, _limits.y))))
	$Fields/Upper.value_changed.connect(func(value):
		var high: float = (value - _offset) * 10
		_set_band(Vector2(minf(high, _limits.x), high)))

func _restore(state: Dictionary) -> void:
	var doc: Sketch = state.doc
	_heights = doc.heights
	_offset = doc.offset[2] if doc.offset.size() == 3 else 0.0
	_cursor = null
	_enabled = state.get("thin_z", false)
	_limits = state.get("z_limits", Vector2(-50, 50))
	$Fields/Step.value = state.get("z_step", 5.0)
	_publish()

func _toggle(on: bool) -> void:
	if on and _from_selection():
		return
	_enabled = on
	_apply()

func _from_selection() -> bool:
	var doc: Sketch = owner.document
	var paths: Array = owner._membership_targets()
	var low := INF
	var high := -INF
	for path in paths:
		for id in [path.start, path.finish]:
			if doc.heights.has(id):
				low = minf(low, doc.heights[id])
				high = maxf(high, doc.heights[id])
	var node: int = %PlanNodes._active
	if low == INF and doc.heights.has(node):
		low = doc.heights[node]
		high = low
	if low == INF:
		return false
	if high == low:
		low -= 5 * $Fields/Step.value
		high += 5 * $Fields/Step.value
	_set_band(Vector2(low, high))
	return true

func _from_cursor() -> void:
	if _cursor == null:
		%Status.text = "Point at a station, path or area with a known height first."
		return
	var half := (_limits.y - _limits.x) * 0.5
	_set_band(Vector2(_cursor - half, _cursor + half))

func _move(direction: int) -> void:
	_set_band(_limits + Vector2.ONE * direction * $Fields/Step.value * 10.0)

func _resize(factor: float) -> void:
	var middle := (_limits.x + _limits.y) * 0.5
	var half := maxf(0.05, (_limits.y - _limits.x) * 0.5 * factor)
	_set_band(Vector2(middle - half, middle + half))

func _set_band(limits: Vector2) -> void:
	_limits = limits
	_enabled = true
	_apply()

func _apply() -> void:
	owner._detail_preview(false)
	_publish()
	%Coordinates._last = Vector2.INF
	%PlanNodes._reset()
	var outside: bool = owner._selected_area >= 0 and not _area(owner._areas[owner._selected_area])
	for id in owner._selected:
		if not _path(owner.document.paths[id]):
			outside = true
			break
	if outside or owner._split_hit:
		owner._clear_selection()
	for layer in [%PlanLabels, %PlanSymbols, %PlanStations]:
		layer.queue_redraw()

func _publish() -> void:
	var low := _offset + _limits.x * 0.1
	var high := _offset + _limits.y * 0.1
	$Enabled.set_pressed_no_signal(_enabled)
	owner._display.set_item_checked(13, _enabled)
	$Fields/Lower.set_value_no_signal(low)
	$Fields/Upper.set_value_no_signal(high)
	$Thickness.text = "Thickness   %.2f m" % (high - low)
	%ZRange.text = "Z  %.2f – %.2f m" % [low, high]
	%ZRange.visible = _enabled
	%PlanLabels._z_filter = self if _enabled else null
	var band := (_limits + Vector2(-_EPS, _EPS)) * 0.1 if _enabled else Vector2(1, -1)
	for layer in ["Paths", "AreaFill"]:
		owner.world.get_node(layer).material_override.set_shader_parameter("z_band", band)

func _node(id: int) -> bool:
	if not _enabled:
		return true
	var z = _heights.get(id)
	return z == null or (z >= _limits.x - _EPS and z <= _limits.y + _EPS)

func _area(face: Sketch.OneArea) -> bool:
	return not _enabled or (face._z_span.y >= _limits.x - _EPS and face._z_span.x <= _limits.y + _EPS)

# Return the retained interval as fractions of the sampled path length.
func _span(path: Sketch.OnePath) -> Vector2:
	if not _enabled:
		return Vector2(0, 1)
	var a = _heights.get(path.start)
	var b = _heights.get(path.finish)
	if a == null or b == null:
		return Vector2(0, 1)
	if maxf(a, b) < _limits.x - _EPS or minf(a, b) > _limits.y + _EPS:
		return Vector2(1, 0)
	if a == b:
		return Vector2(0, 1)
	var t := Vector2(inverse_lerp(a, b, _limits.x), inverse_lerp(a, b, _limits.y))
	return Vector2(minf(t.x, t.y), maxf(t.x, t.y)).clampf(0, 1)

func _path(path: Sketch.OnePath) -> bool:
	var span := _span(path)
	return span.x <= span.y

func _clip(path: Sketch.OnePath, curve: PackedVector2Array) -> PackedVector2Array:
	var span := _span(path)
	if span == Vector2(0, 1):
		return curve
	var result := PackedVector2Array()
	if span.x > span.y:
		return result
	var total := 0.0
	for i in range(1, curve.size()):
		total += curve[i - 1].distance_to(curve[i])
	var start := span.x * total
	var end := span.y * total
	var distance := 0.0
	for i in range(1, curve.size()):
		var a := curve[i - 1]
		var b := curve[i]
		var length := a.distance_to(b)
		if length > 0 and distance + length >= start:
			if result.is_empty():
				result.append(a.lerp(b, (start - distance) / length))
			result.append(a.lerp(b, clampf((end - distance) / length, 0, 1)))
			if distance + length >= end:
				break
		distance += length
	return result
