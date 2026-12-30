extends SceneTree

# Run on 161-master.xml with the local 2009 wallets 14, 10 and 16.
func _initialize() -> void:
	call_deferred("_run")

func _right_click(plan: Control, point: Vector2, shift := true) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = plan.global_position + point
		event.button_index = MOUSE_BUTTON_RIGHT
		event.pressed = pressed
		event.shift_pressed = shift
		root.push_input(event, true)
	await process_frame
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var panel = editor.get_node("%img")
	var tabs = editor.get_node("%Panels")
	var plan = editor.get_node("%Plan").get_parent()
	var doc = editor.document
	var original = editor.Writer._encode(doc)
	var frames := []
	for frame in panel._frames:
		var scan = panel._frames[frame]
		if scan._name.get_base_dir().get_file() in ["2009#14", "2009#10", "2009#16"]:
			assert(scan._resolve(panel._directory))
			frames.append(frame)
			await editor._select_image(frame)
			assert(panel._loaded)
	assert(frames.size() == 3)
	var point := Vector2(2817.312, -17.17526)
	editor.camera.focus = Vector3(point.x, 0, point.y) * 0.1
	editor.camera.size = 85
	editor.camera._update_pose()
	await process_frame
	var pixel = plan.size / 2
	var requests = panel._request_id
	var material = panel._page.material_override
	assert(not material.get_shader_parameter("selected_sheet"))
	tabs.current_tab = panel.get_index()
	await process_frame
	# Two points in the same three sheets, on opposite sides of the passage wall.
	var inside = editor.camera.unproject_position(Vector3(280.5948, 0, -1.717526))
	await _right_click(plan, inside)
	assert(editor._selected_area >= 0 and editor._selected.is_empty())
	tabs.current_tab = panel.get_index()
	await process_frame
	await _right_click(plan, pixel, false)
	for frame in frames:
		assert(frame._index not in editor._selected)
	editor._clear_selection()
	for index in [2, 0, 1, 2]:
		await _right_click(plan, pixel)
		var frame = frames[index]
		assert(editor._selected == [frame._index] and panel._active == frame)
		assert(panel._images.get_selected().get_metadata(0) == frame)
		assert(editor.get_node("%SignalText").text == frame._frame_xml)
		assert(material.get_shader_parameter("selected_sheet"))
		for other in panel._others:
			assert(not other.material_override.get_shader_parameter("selected_sheet"))
		print("Selected ", panel._frames[frame]._name)
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("user://scan-pick-%d.png" % index)
	editor._clear_selection()
	assert(not material.get_shader_parameter("selected_sheet"))
	tabs.current_tab = 0
	await _right_click(plan, pixel)
	for frame in frames:
		assert(frame._index not in editor._selected)
	assert(panel._request_id == requests)
	editor.get_node("%ShowBackground").button_pressed = false
	assert(panel._pick_scan(point, -1) == -1)
	editor.get_node("%ShowBackground").button_pressed = true
	panel._hide_scans(panel._state, [frames[2]._path_id])
	assert(panel._pick_scan(point, -1) == frames[1]._index)
	assert(editor.Writer._encode(doc) == original)
	print("Overlapping scan selection, tab scope, highlight and visibility passed")
	quit()
