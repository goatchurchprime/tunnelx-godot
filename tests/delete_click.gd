extends SceneTree

# Route mouse events through the window so a disabled or obscured button fails.
func _initialize() -> void:
	call_deferred("_run")

func _click(pixel: Vector2, ctrl := false, shift := false, right := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = pixel
	event.global_position = pixel
	event.button_index = MOUSE_BUTTON_RIGHT if right else MOUSE_BUTTON_LEFT
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.pressed = true
	root.push_input(event)
	event.pressed = false
	root.push_input(event)

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var count: int = doc.paths.size()
	var heights: Dictionary = doc.heights.duplicate()
	var start := 3478 if doc.positions.has(3478) else 3
	var p: Vector2 = doc.positions[start]
	scene.camera.focus = Vector3(p.x, 0, p.y) * 0.1
	scene.camera.size = 12
	scene.camera._update_pose()
	await process_frame
	await process_frame
	var centre: Vector2 = scene.get_node("%Plan").get_parent().get_global_rect().get_center()
	var button = scene.get_node("%Delete")
	_click(scene.get_node("%Connective").get_global_rect().get_center())
	var version: int = scene._history._timeline.size()
	for snapped in [false, true]:
		_click(centre, snapped)
		_click(centre + Vector2(55, 100))
		_click(centre + Vector2(35, 160))
		assert(scene._draft._points.size() == 3 and not button.disabled)
		_click(button.get_global_rect().get_center())
		assert(not scene._draft and button.disabled)
		assert(scene.get_node("%PlanNodes")._positions.size() == doc.positions.size())
		assert(doc.paths.size() == count and doc.heights == heights)
		assert(scene._history._timeline.size() == version)
	_click(centre, true)
	_click(centre + Vector2(55, 100))
	_click(centre + Vector2(35, 160), false, true)
	await process_frame
	assert(doc.paths.size() == count + 1)
	var path = doc.paths[-1]
	print("Selected ", path.style, " ", path.start, " -> ", path.finish, " Delete disabled=", button.disabled)
	assert(path.start == start and path.style == "connective")
	var added: Dictionary = doc.heights.duplicate()
	scene.get_node("%Update").get_popup().id_pressed.emit(0)
	assert("No discrepancies" in scene.get_node("%Status").text)
	assert(doc.heights == added)
	for id in heights:
		assert(doc.heights[id] == heights[id])
	assert(not button.disabled)
	_click(centre + Vector2(350, 300), false, false, true)
	assert(button.disabled)
	_click(centre + Vector2(45, 130), false, false, true)
	assert(not button.disabled and scene._selected.has(count))
	_click(button.get_global_rect().get_center())
	await process_frame
	assert(doc.paths.size() == count and not doc.positions.has(path.finish))
	assert(button.disabled)
	assert(doc.heights == heights)
	scene._back()
	assert(doc.paths.back() == path and not button.disabled)
	assert(doc.heights == added)
	print("Delete click passed")
	quit()
