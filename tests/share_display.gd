extends "rehost.gd"

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var fish: int = _collab(0)._active.key
	a._display.about_to_popup.emit()
	assert(a._display.is_item_disabled(a._display.get_item_index(14)))
	scene._action(0)
	scene._action(1)
	await _wait_join()
	_edit(1, fish)
	a._display.about_to_popup.emit()
	assert(not a._display.is_item_disabled(a._display.get_item_index(14)))
	var focus = b.camera.focus
	var size = b.camera.size
	var original := Writer._encode(b.document)
	var flags := [0, 1, 3, 4, 5, 7, 10, 11]
	for index in flags:
		a._display.id_pressed.emit(index)
	a.get_node("%img/GreyTracing").button_pressed = true
	a.get_node("%Z")._set_band(Vector2(-15.5, 28.25))
	a._display.id_pressed.emit(14)
	await _settle()
	for index in flags:
		assert(a._display.is_item_checked(a._display.get_item_index(index)) == b._display.is_item_checked(b._display.get_item_index(index)))
	assert(b.get_node("%img/GreyTracing").button_pressed)
	var grid = b.get_node("%DisplayIcons")
	for button in grid.get_children():
		if button.has_meta("display_id") and button.toggle_mode:
			var id: int = button.get_meta("display_id")
			assert(button.button_pressed == (b._display.is_item_checked(b._display.get_item_index(id)) != (id == 10)))
	assert(b.get_node("%Z")._enabled and b.get_node("%Z")._limits == Vector2(-15.5, 28.25))
	assert(b.camera.focus == focus and b.camera.size == size)
	assert(Writer._encode(b.document) == original and b._history._timeline.is_empty())
	assert(b.get_node("%Status").text.contains("Applied display"))
	scene._action(2)
	await _wait_join()
	_edit(2, fish)
	assert(not c.get_node("%Z")._enabled and not c.get_node("%img/GreyTracing").button_pressed)
	b._draw_click(Vector2(23, 7), -1, false, false)
	assert(b._draft)
	a.get_node("%Z")._set_band(Vector2(40, 60))
	a._display.id_pressed.emit(14)
	await _settle()
	assert(b._draft and b.get_node("%Z")._limits.y == 28.25)
	assert(c.get_node("%Z")._limits.y == 60)
	b._cancel_draft()
	# A guest can turn the interval back off for both other players.
	c.get_node("%Z")._toggle(false)
	c._display.id_pressed.emit(14)
	await _settle()
	assert(not a.get_node("%Z")._enabled and not b.get_node("%Z")._enabled)
	assert(b.get_node("%Z")._limits.y == 60)
	await a._load_file("res://tests/relative_z.xml")
	await _settle()
	_edit(1, fish)
	a.get_node("%Z")._set_band(Vector2(100, 110))
	a._display.id_pressed.emit(14)
	await _settle()
	assert(not b.get_node("%Z")._enabled and b.get_node("%Z")._limits.y == 60)
	print("Share display passed via SketchLink, including late join, draft and other sketch")
	scene.free()
	quit()
