extends SceneTree

const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

func _initialize() -> void:
	call_deferred("_run")

func _click(button: Button) -> void:
	await process_frame
	await process_frame
	await _press(button.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)

func _press(pixel: Vector2, index: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.position = pixel
	event.global_position = event.position
	event.pressed = true
	root.push_input(event)
	event.pressed = false
	root.push_input(event)
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var plan = scene.get_node("%PlanSymbols")
	var panel = scene.get_node("%SymbolPanel")
	var dialog = scene.get_node("%WriteTextDialog")
	var original := Writer._encode(doc)
	var id := 1
	if doc.paths.size() == 11212:
		var count := 0
		for path in doc.paths:
			count += path._symbols.size()
		assert(count == 886)
		assert(plan._items.size() == 800 and plan._missing.size() == 8)
		assert(plan._missing[2029] == ["100boulder", "100boulder"])
		scene._selected.assign([9545])
		scene._publish_selection()
		assert(dialog.visible)
		id = 10508
		var point: Vector2 = plan._items[id][0].points[0]
		scene.camera.focus = Vector3(point.x, 0, point.y) * 0.1
		scene.camera.size = 10
		scene.camera._update_pose()
		await process_frame
		var center: Vector2 = scene.get_node("%Plan").get_parent().get_global_rect().get_center()
		for attempt in 10:
			await _press(center, MOUSE_BUTTON_RIGHT)
			if scene._selected == [id]:
				break
		assert(scene._selected == [id])
	else:
		scene._selected.assign([id])
		scene._publish_selection()
	assert(not dialog.visible)
	if doc.paths[id]._symbols:
		assert(panel.visible)
		assert(scene.get_node("%PlanLabels")._items[9545].lines[0].text == "God Loves")
	else:
		scene.get_node("%Conversions/AddSymbols").pressed.emit()
	assert(panel.visible and panel._rules.boulders.parts.size() == 2)
	assert(panel._grid.columns == 3 and not scene.get_node("%NonConnective").visible)
	for key in ["slope2", "boulders"]:
		var target: Button
		for button in panel._grid.get_children():
			if button.text == key:
				target = button
				break
		assert(target and not target.disabled)
		await process_frame
		await process_frame
		panel.get_node("Scroll").ensure_control_visible(target)
		await _click(target)
		if key == "slope2":
			assert(doc.paths[id]._symbols == PackedStringArray(["slope2"]))
			var line: PackedVector2Array = plan._items[id][0].points
			assert(line[0].distance_to(doc.paths[id].points[-1]) < 0.001)
			assert(plan._hit(id, line[1], 0.01))
			var index = plan._styles._choices.find("base500")
			panel._group.select(index)
			panel._group.item_selected.emit(index)
			var larger: PackedVector2Array = plan._items[id][0].points
			assert(absf(larger[0].distance_to(larger[1]) / line[0].distance_to(line[1]) - 1.8) < 0.001)
	assert(doc.paths[id]._symbols == PackedStringArray(["slope2", "boulders"]))
	assert(panel._assigned.text == "slope2+boulders")
	await _click(panel.get_node("Commands/Clear"))
	assert(panel.visible and panel._assigned.text == "")
	assert(not doc.paths[id]._symbols and not plan._items.has(id))
	await _click(panel.get_node("Commands/Cancel"))
	assert(not panel.visible and scene.get_node("%Conversions").visible)
	scene._back()
	assert(panel.visible and doc.paths[id]._symbols.size() == 2)
	await _click(panel.get_node("Commands/Cancel"))
	assert(not doc.paths[id]._symbols and scene.get_node("%Conversions").visible)
	scene._back()
	var output := "user://symbols-%d.xml" % doc.paths.size()
	scene._save_copy(output)
	scene._back() # remove the in-memory receipt
	var copy = Reader.new().read(output)
	assert(copy.paths.size() == doc.paths.size())
	for i in doc.paths.size():
		assert(copy.paths[i]._symbols == doc.paths[i]._symbols)
		assert(copy.paths[i]._label == doc.paths[i]._label)
		assert(copy.paths[i]._area_signal == doc.paths[i]._area_signal)
	scene._back() # remove the save information path
	scene._back()
	scene._back()
	assert(Writer._encode(doc) == original)
	scene._redo()
	assert(doc.paths[id]._symbols == PackedStringArray(["slope2"]))
	print("Symbol preview, scale choice, editing and round trip passed ", ProjectSettings.globalize_path(output))
	quit()
