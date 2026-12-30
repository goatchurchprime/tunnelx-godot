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
	var menu: PopupMenu = editor.get_node("%ConnectiveTypes").get_popup()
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
		menu.id_pressed.emit(11)
		assert(previous == picker.selected)
	assert(editor.Writer._encode(doc) == original)
	_select(editor, wall)
	menu.id_pressed.emit(9)
	assert(input.is_visible_in_tree() and picker.text == "Text")
	menu.id_pressed.emit(10)
	assert(editor.get_node("%SymbolPanel").visible)
	editor._clear_selection()
	assert(editor.Writer._encode(doc) == original and editor._history._target(false) < 0)

	_select(editor, wall)
	menu.id_pressed.emit(16)
	var xml: TextEdit = editor.get_node("%SignalText")
	assert(xml.is_visible_in_tree() and picker.text == "Frame")
	var frame: String = doc.paths[wall]._frame_xml
	xml.text += " "
	menu.id_pressed.emit(16)
	assert(xml.text == frame + " ")
	menu.id_pressed.emit(9)
	assert(doc.paths[wall]._area_signal == "frame")
	input.text = "Passage note"
	editor._commit_label()
	assert(doc.paths[wall]._label.text == input.text and not doc.paths[wall]._frame_xml)
	menu.id_pressed.emit(10)
	editor._change_symbols("slope2")
	assert(not doc.paths[wall]._label and doc.paths[wall]._symbols.size() == 1)
	editor._back()
	assert(doc.paths[wall]._label.text == "Passage note")
	editor._back()
	assert(doc.paths[wall]._frame_xml == frame)
	editor._back()
	assert(editor.Writer._encode(doc) == original)

	for tool in range(9, picker.item_count):
		editor._clear_selection()
		menu.id_pressed.emit(tool)
		editor._draw_click(Vector2.ZERO, -1, false, false)
		editor._draw_click(Vector2(12, 16), -1, true, false)
		assert(picker.selected == tool and doc.paths[-1].style == "connective")
		if tool >= 11:
			assert(editor._path_type(doc.paths[-1]) == tool)
		editor._back()
	assert(editor.Writer._encode(doc) == original)
	print("Connective picker, staged changes, protected paths, drawing and exact undo passed")
	quit()
