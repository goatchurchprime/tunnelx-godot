extends HBoxContainer

# Translate one left gesture before GUI dispatch. The plan, its camera and
# host observers all receive the same mouse events as with a physical mouse.
var _down: InputEventMouseButton
var _sending := false

func _ready() -> void:
	$ZoomIn.pressed.connect(_zoom.bind(true))
	$ZoomOut.pressed.connect(_zoom.bind(false))
	$Esc.pressed.connect(_escape)
	get_window().focus_exited.connect(_cancel)
	visibility_changed.connect(_visibility)
	_visibility()

func _visibility() -> void:
	set_process_input(is_visible_in_tree())
	if not is_visible_in_tree():
		_cancel()

func _clear() -> bool:
	var armed := false
	for button in get_children():
		if button.toggle_mode and button.button_pressed:
			button.button_pressed = false
			armed = true
	return armed

func _zoom(zoom_in: bool) -> void:
	owner._detail_preview(false)
	owner._end_stripes()
	owner.camera._zoom(zoom_in)

func _escape() -> void:
	if _clear():
		return
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	owner._unhandled_key_input(key)

func _cancel() -> void:
	_clear()
	if _down:
		# Release outside the plan so losing focus cannot complete a join.
		_release(%Plan.get_parent().get_global_rect().end + Vector2.ONE)

func _release(at: Vector2) -> void:
	var up := _down.duplicate() as InputEventMouseButton
	_down = null
	up.position = at
	up.global_position = at
	up.pressed = false
	up.double_click = false
	up.button_mask = 0
	_send(up)
	_clear()

func _send(event: InputEvent) -> void:
	_sending = true
	get_viewport().push_input(event, true)
	_sending = false

func _input(event: InputEvent) -> void:
	if _sending or owner._embedded_modal:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and _clear():
		get_viewport().set_input_as_handled()
		return
	if _down and event is InputEventMouseMotion:
		var motion := event.duplicate() as InputEventMouseMotion
		motion.button_mask = _down.button_mask
		motion.ctrl_pressed = _down.ctrl_pressed
		motion.shift_pressed = _down.shift_pressed
		_send(motion)
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		if _down:
			_release(event.position)
			get_viewport().set_input_as_handled()
		return
	var action := $Right.button_group.get_pressed_button() as Button
	if not action and not $Ctrl.button_pressed and not $Shift.button_pressed:
		return
	if not owner.get_node("Workspace").get_global_rect().has_point(event.position):
		return
	var target := get_viewport().gui_get_hovered_control()
	if not target or not target.get_global_rect().has_point(event.position):
		# Touch can arrive without hover. Ask Godot to hit-test first,
		# including any floating controls drawn over the editor.
		var hover := InputEventMouseMotion.new()
		hover.position = event.position
		hover.global_position = event.global_position
		_send(hover)
		target = get_viewport().gui_get_hovered_control()
	if action == $ZoomDrag and target != %Plan.get_parent():
		return
	if target != %Plan.get_parent() and not (target is Tree and owner.is_ancestor_of(target)):
		return
	var button := event.duplicate() as InputEventMouseButton
	button.ctrl_pressed = event.ctrl_pressed or $Ctrl.button_pressed
	button.shift_pressed = event.shift_pressed or $Shift.button_pressed or action == $ZoomDrag
	button.double_click = action == $Double
	match action.name if action else &"":
		&"Right": button.button_index = MOUSE_BUTTON_RIGHT
		&"Pan", &"ZoomDrag": button.button_index = MOUSE_BUTTON_MIDDLE
	button.button_mask = 1 << (button.button_index - 1)
	# A Tree activates its selected row. Select it first, but never insert
	# an extra vertex on the drawing or toggle a checkbox twice.
	if button.double_click and target is Tree:
		var local: Vector2 = target.get_global_transform_with_canvas().affine_inverse() * event.position
		var row: TreeItem = target.get_item_at_position(local)
		var column: int = target.get_column_at_position(local)
		if row and column >= 0 and row.get_cell_mode(column) == TreeItem.CELL_MODE_STRING:
			var first := button.duplicate() as InputEventMouseButton
			first.double_click = false
			_send(first)
			var release := first.duplicate() as InputEventMouseButton
			release.pressed = false
			release.button_mask = 0
			_send(release)
	_down = button
	_send(button)
	get_viewport().set_input_as_handled()
