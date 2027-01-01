extends SceneTree

# Run against network.xml or 161-master.xml with the sibling tunnelx/symbols library.
func _initialize() -> void:
	call_deferred("_run")

func _select(editor, index: int) -> void:
	editor._selected.assign([index])
	editor._publish_selection()

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var original: PackedByteArray = editor.Writer._encode(doc)
	var picker: OptionButton = editor.get_node("%LineStyle")
	var buttons = editor.get_node("%Conversions")
	var arrow: MenuButton = editor.get_node("%ConnectiveTypes")
	var menu := arrow.get_popup()
	var input: TextEdit = editor.get_node("%WriteTextDialog")._text
	var wall := -1
	var protected := {}
	for i in doc.paths.size():
		var path = doc.paths[i]
		if path.style == "wall" and wall < 0:
			wall = i
		if path.tail or path.head:
			protected.leg = i
		if path._label.get("style") == "survey":
			protected.survey = i
	assert(wall >= 0 and protected.has("leg"))
	for id in protected.values():
		_select(editor, id)
		var previous := picker.selected
		picker.item_selected.emit(11)
		assert(previous == picker.selected)
	assert(editor.Writer._encode(doc) == original)
	_select(editor, wall)
	picker.item_selected.emit(9)
	assert(input.is_visible_in_tree() and picker.text == "Text")
	picker.item_selected.emit(10)
	assert(editor.get_node("%SymbolPanel").visible)
	editor.get_node("%SymbolPanel/Commands/Cancel").pressed.emit()
	assert(doc.paths[wall].style == "wall" and not editor.get_node("%SymbolPanel").visible)
	editor._clear_selection()
	assert(editor.Writer._encode(doc) == original and editor._history._target(false) < 0)

	_select(editor, wall)
	assert(not arrow.disabled)
	menu.id_pressed.emit(16)
	var xml: TextEdit = editor.get_node("%SignalText")
	assert(xml.is_visible_in_tree() and picker.text == "Frame")
	var frame: String = doc.paths[wall]._frame_xml
	xml.text += " "
	picker.item_selected.emit(16)
	assert(xml.text == frame + " ")
	picker.item_selected.emit(9)
	assert(doc.paths[wall]._area_signal == "frame")
	input.text = "Passage note"
	editor._commit_label()
	assert(doc.paths[wall]._label.text == input.text and not doc.paths[wall]._frame_xml)
	picker.item_selected.emit(10)
	editor._change_symbols("slope2")
	assert(not doc.paths[wall]._label and doc.paths[wall]._symbols.size() == 1)
	editor._back()
	assert(doc.paths[wall]._label.text == "Passage note")
	editor._back()
	assert(doc.paths[wall]._frame_xml == frame)
	editor._back()
	assert(editor.Writer._encode(doc) == original)

	var action = editor.get_node("%Action").get_popup()
	assert(action.is_item_checkable(10) and not action.is_item_checked(10))
	var joint = doc.paths[wall].start
	var free = doc.positions[joint] + Vector2(21, 15)
	editor._clear_selection()
	editor._change_style(7)
	editor._draw_click(doc.positions[joint], joint, false, false)
	editor._draw_click(free, -1, true, false)
	var write = buttons.get_node("WriteText")
	write.pressed.emit()
	assert(doc.paths[-1].start == joint)
	editor.get_node("%WriteTextDialog/Fields/Options/Clear").pressed.emit()
	action.id_pressed.emit(10)
	menu.id_pressed.emit(9)
	assert(doc.paths[-1].start == joint)
	editor.get_node("%WriteTextDialog/Fields/Options/Clear").pressed.emit()
	write.pressed.emit()
	assert(input.is_visible_in_tree() and doc.paths[-1].finish == joint and doc.paths[-1].points[0] == free)
	editor.get_node("%WriteTextDialog/Fields/Options/Clear").pressed.emit()
	write.pressed.emit()
	assert(doc.paths[-1].finish == joint)
	input.text = "Free end"
	editor._commit_label()
	var rect: Rect2 = editor.get_node("%PlanLabels")._items[doc.paths.size() - 1].rect
	assert(Vector2(rect.position.x, rect.end.y).is_equal_approx(free))
	editor._back()
	editor._back()
	assert(doc.paths[-1].start == joint)
	editor._back()
	assert(editor.Writer._encode(doc) == original)
	for tool in range(9, picker.item_count):
		editor._clear_selection()
		assert(arrow.disabled and picker.is_item_disabled(tool))
		assert(menu.get_item_index(tool) >= 0)
		editor.get_node("%Connective").pressed.emit()
		editor._draw_click(Vector2.ZERO, -1, false, false)
		editor._draw_click(Vector2(12, 16), -1, true, false)
		assert(buttons.is_visible_in_tree() and editor._path_type(doc.paths[-1]) == 7)
		var signals = editor.get_node("%SignalChoices")
		var options = signals.get_node("Options")
		if tool < 11:
			buttons.get_node("WriteText" if tool == 9 else "AddSymbols").pressed.emit()
		else:
			buttons.get_node("AreaSignal").pressed.emit()
			assert(signals.visible and not buttons.visible and editor._path_type(doc.paths[-1]) == 7)
			options.get_node("Clear").pressed.emit()
			assert(buttons.visible and not signals.visible)
			buttons.get_node("AreaSignal").pressed.emit()
			options.get_child(tool - 11).pressed.emit()
			if tool not in [15,16]:
				assert(signals.visible and options.get_child(tool - 11).button_pressed)
		assert(picker.selected == tool and editor._draw_style == 7 and not arrow.disabled)
		if tool >= 11:
			var cancel = editor.get_node("%AreaPanel/Cancel") if tool in [15, 16] else options.get_node("Clear")
			cancel.pressed.emit()
			assert(buttons.visible and picker.selected == 7 and editor._path_type(doc.paths[-1]) == 7)
			editor._back()
			assert(editor._path_type(doc.paths[-1]) == tool)
		editor._clear_selection()
		assert(picker.selected == 7 and arrow.disabled)
		_select(editor, doc.paths.size() - 1)
		if tool < 11:
			menu.id_pressed.emit(tool)
		if tool >= 11:
			assert(editor._path_type(doc.paths[-1]) == tool)
		else:
			assert(input.is_visible_in_tree() if tool == 9 else editor.get_node("%SymbolPanel").visible)
		editor._draw_click(Vector2(1, 1), -1, false, false)
		assert(picker.selected == 7 and arrow.disabled and not buttons.visible)
		editor._draw_click(Vector2(8, 8), -1, true, false)
		assert(editor._path_type(doc.paths[-1]) == 7 and buttons.visible)
		editor._back()
		if tool >= 11:
			editor._back()
		editor._back()
	assert(editor.Writer._encode(doc) == original)
	print("Connective picker, staged changes, protected paths, drawing and exact undo passed")
	quit()
