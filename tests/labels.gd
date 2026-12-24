extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const TEXT := "Climber's & <bypass> \"A\"\nÖsterreich 23° \\ &space;"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	assert(Reader._decode_text("&#55357;&#56832;") == "😀")
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var dialog = scene.get_node("%WriteTextDialog")
	var labels = scene.get_node("%PlanLabels")
	var write = scene.get_node("%WriteText")
	assert(write.disabled)
	var doc = scene.document
	var id := 1
	if doc.paths.size() == 11212:
		assert(labels._items.size() == 438)
		id = 9545
		var item = labels._items[id]
		assert(item.lines[0].text == "God Loves" and item.lines[1].text == "A Drunk")
		assert(is_equal_approx(item.lines[0].baseline.x + item.lines[0].width, item.lines[1].baseline.x + item.lines[1].width))
		assert(item.arrow[1] == doc.paths[id].points[-1])
		scene.camera.focus = Vector3(187, 0, -407)
		scene.camera.size = 34
		scene.camera._update_pose()
		var pos: Vector2 = item.rect.get_center()
		scene._pick_path(scene.camera.unproject_position(Vector3(pos.x, 0, pos.y) * 0.1), false)
		assert(scene._selected == [id])
		assert(dialog.visible and dialog._text.text == doc.paths[id]._label.text)
	else:
		scene._selected.assign([id])
		scene._publish_selection()
	assert(not write.disabled)
	var p = doc.paths[id]
	var original = p._label
	var before := Writer._encode(doc)
	if not dialog.visible:
		write.pressed.emit()
	assert(dialog.visible and not scene.get_node("%NonConnective").visible)
	assert(dialog.get_parent() == scene.get_node("%NonConnective").get_parent())
	dialog._text.grab_focus()
	dialog._text.set_caret_line(dialog._text.get_line_count() - 1)
	dialog._text.set_caret_column(dialog._text.get_line(dialog._text.get_caret_line()).length())
	dialog._text.insert_text_at_caret("word")
	await process_frame
	assert(p._label == original)
	for boundary in [" ", "\n", "%"]:
		dialog._text.insert_text_at_caret(boundary)
		await process_frame
		assert(p._label.text == dialog._text.text)
	dialog._text.insert_text_at_caret("last")
	await process_frame
	assert(not p._label.text.ends_with("last"))
	scene._clear_selection()
	assert(not dialog.visible and p._label.text.ends_with("last"))
	assert(scene.get_node("%NonConnective").visible)
	scene._selected.assign([id])
	scene._publish_selection()
	assert(dialog.visible and dialog._text.text == p._label.text)
	dialog._text.text = TEXT
	dialog._text.text_changed.emit()
	dialog._arrow.button_pressed = true
	dialog._box.button_pressed = true
	for i in 9:
		dialog._grid.get_child(i).pressed.emit()
		var rect: Rect2 = labels._items[id].rect
		var offset := rect.size * Vector2(i % 3, floori(i / 3.0)) / 2
		assert((rect.position + offset).is_equal_approx(p.points[0]))
	dialog._x.value = -0.25
	dialog._y.value = 0.75
	dialog._style.select(5)
	dialog._style.item_selected.emit(5)
	assert(dialog.visible and p._label.style == "note" and p._label.text == TEXT)
	assert(labels._items[id].box and labels._items[id].arrow.size() == 5)
	var output := "user://labels-%d.xml" % doc.paths.size()
	scene._save_copy(output)
	scene._history.undo() # remove the in-memory receipt
	var copy = Reader.new().read(output)
	assert(copy.paths[id]._label == p._label)
	assert(copy.paths[id]._subsets == p._subsets)
	assert(copy.paths.size() == doc.paths.size())
	for i in doc.paths.size():
		assert(copy.paths[i]._label == doc.paths[i]._label)
	while scene._history.has_undo():
		scene._history.undo()
	assert(Writer._encode(doc) == before)
	while scene._history.has_redo():
		scene._history.redo()
	assert(p._label.text == TEXT)
	dialog.get_node("Fields/Options/Clear").pressed.emit()
	assert(not labels._items.has(id) and p._label.is_empty())
	scene._history.undo()
	assert(labels._items.has(id))
	scene._new_sketch()
	scene._select_style(7)
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(25, 10), -1, true, false)
	write.pressed.emit()
	dialog._text.text = "NewLabel"
	dialog._text.text_changed.emit()
	scene._save_copy("user://new-label.xml")
	var reloaded := Reader.new().read("user://new-label.xml")
	assert(reloaded.paths[0]._label.text == "NewLabel")
	print("Write Text, anchors, word boundaries, closing, undo, save and reload passed ", ProjectSettings.globalize_path(output))
	quit()
