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
	var picker = scene.get_node("%LineStyle")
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
	var p = doc.paths[id]
	var original = p._label
	var before := Writer._encode(doc)
	if not dialog.visible:
		picker.item_selected.emit(9)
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
	scene._back() # remove the in-memory receipt
	var copy = Reader.new().read(output)
	assert(copy.paths[id]._label == p._label)
	assert(copy.paths[id]._subsets == p._subsets)
	assert(copy.paths.size() == doc.paths.size())
	for i in doc.paths.size():
		assert(copy.paths[i]._label == doc.paths[i]._label)
	while scene._history._target(false) >= 0:
		scene._back()
	assert(Writer._encode(doc) == before)
	while scene._history._target(true) >= 0:
		scene._redo()
	assert(p._label.text == TEXT)
	dialog.get_node("Fields/Options/Clear").pressed.emit()
	assert(not labels._items.has(id) and p._label.is_empty())
	assert(not dialog.visible and scene.get_node("%Conversions").visible)
	scene._back()
	assert(labels._items.has(id))
	# Inspecting a printed label picks up its style for the next label.
	var expected_style := "note"
	if doc.paths.size() == 11212:
		var other: int = doc.paths.find_custom(func(path): return path._label.get("style") == "passage")
		assert(other >= 0)
		scene._selected.assign([other])
		scene._publish_selection()
		expected_style = "passage"
		assert(dialog._style.text == expected_style)
		var survey: int = doc.paths.find_custom(func(path): return path._label.get("style") == "survey")
		if survey >= 0:
			scene._selected.assign([survey])
			scene._publish_selection()
			assert(dialog._style.disabled)
	scene._new_sketch()
	scene._select_style(7)
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(25, 10), -1, true, false)
	picker.item_selected.emit(9)
	assert(dialog._style.text == expected_style)
	dialog._text.text = "NewLabel"
	dialog._text.text_changed.emit()
	scene._save_copy("user://new-label.xml")
	var reloaded := Reader.new().read("user://new-label.xml")
	assert(reloaded.paths[0]._label.text == "NewLabel" and reloaded.paths[0]._label.style == expected_style)
	_check_diagrams(scene, labels)
	print("Write Text, anchors, word boundaries, closing, undo, save and reload passed ", ProjectSettings.globalize_path(output))
	quit()

# Gruffalo's scale bar and north arrow, as typed in Write Text.
func _check_diagrams(scene, labels) -> void:
	var bar := "%1/1%%whiterect%\n;%1/%%blackrect%"
	bar += "\n;%1/%%whiterect%\n;%1/%%blackrect%".repeat(4)
	bar += "\n%v1/5%\n%5/1%0m\n;%5/%5m\n;%5/%10m"
	var label: Dictionary = scene.document.paths[0]._label.duplicate()
	label.text = bar
	label.style = "note"
	scene._edit_label(0, label)
	var cells: Array = labels._items[0].lines
	assert(cells.size() == 14)
	for i in 10:
		assert(cells[i].x == i * 10 and cells[i].y == 0 and cells[i].width == 10)
		assert(cells[i].parts.size() == (4 if i % 2 == 0 else 1))
		for part in cells[i].parts:
			var centre := Vector2(i * 10 + 5, cells[i].height / 2)
			assert(Geometry2D.is_point_in_polygon(centre, part) == (i % 2 == 1))
	assert(cells[10].height == 2)
	for i in 3:
		var tick: Dictionary = cells[i + 11]
		assert(tick.text == str(i * 5) + "m" and tick.x == 50 * i)
		assert(tick.y == cells[0].height + 2)
	var arrow := "%t1/1%%v0/%%h0/%\n;%v3/%%t0/%%h2/%%whiterect%"
	arrow += "\n%t1/%%v0/%%h0/%\n;%v3/%%t0/%%h1/%%blackrect%"
	label = label.duplicate()
	label.text = arrow
	scene._edit_label(0, label)
	var item: Dictionary = labels._items[0]
	assert(item.frame.size == Vector2(20, 0) and item.rect.size.is_equal_approx(Vector2(20, 30)))
	assert(item.lines[1].parts.size() == 3)
	assert(item.lines[3].parts[0] == PackedVector2Array([Vector2(10,0), Vector2(10,30), Vector2(0,30)]))
	scene._back()
	assert(scene.document.paths[0]._label.text == bar)
	scene._save_copy("user://scale-bar.xml")
	var copy := Reader.new().read("user://scale-bar.xml")
	assert(copy.paths[0]._label.text == bar)
	var state := {"align": 0.0, "den": -1.0}
	var cell = labels._Layout._cell("%center%%f3/2%%h5 /%%v0.5/1%Title", state)
	assert(cell.text == "Title" and cell.magnify == 1.5 and cell.width == 25 and cell.height == 5)
	assert(labels._Layout._cell(";%2/%next", state).align == 0.5)
	for literal in ["%1/0%bad", "%v-1/1%", "%unfinished", "%other%", "100%"]:
		assert(labels._Layout._cell(literal, state).text == literal)
	print("Scale bar, north arrow, font magnification, undo and XML round trip passed")
