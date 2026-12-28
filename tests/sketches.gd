extends SceneTree

var _scene
var _list: Tree

func _initialize() -> void:
	call_deferred("_run")

func _click(row: TreeItem, double := false) -> void:
	var point := _list.global_position + _list.get_item_area_rect(row, 0).get_center()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.double_click = double and pressed
		root.push_input(event, true)
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	_scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(_scene)
	await process_frame
	var tabs = _scene.get_node("%Panels")
	var sketches = _scene.get_node("%sketches")
	_list = sketches.get_node("List")
	tabs.current_tab = sketches.get_index()
	await process_frame
	await process_frame
	assert(_list.is_visible_in_tree())
	var first := _list.get_selected()
	var doc = _scene.document
	var start := "user://first-sketch.xml"
	_scene._save_copy(start)
	var count: int = doc.paths.size()
	_scene.get_node("%Update").get_popup().id_pressed.emit(1)
	var areas: int = _scene._areas.size()
	var subs = _scene.get_node("%subs")
	var symbols = _scene.get_node("%PlanSymbols")
	var fish := count == 11213
	if fish:
		_scene.camera.focus = Vector3(94.8, 0, -183)
		_scene.camera.size = 6
		_scene.camera._update_pose()
		_scene._update_symbols()
		assert(symbols._laid_out[2839] > 20)
	var layout: Dictionary = symbols._laid_out.duplicate()
	var tag := "farrazor" if fish else "test wall"
	subs._items[tag].select(0)
	_scene._subset_selection()
	_scene._set_area_colour(1)
	var low: float = _scene._colours._low
	_scene._draw_click(Vector2(11, 10), -1, false, false)
	_scene._draw_click(Vector2(14, 13), -1, true, false)
	assert(first.get_text(0).begins_with("* "))
	_scene.camera.focus = Vector3(8, 0, 12)
	_scene.camera.size = 42.0
	_scene.camera._update_pose()
	var history = _scene._history
	_scene._request_file("")
	var second := _list.get_selected()
	assert(second != first and _scene._history._target(false) < 0)
	assert(subs._direct.is_empty() and symbols._laid_out.is_empty() and _scene._areas.is_empty())
	_scene._draw_click(Vector2.ZERO, -1, false, false)
	_scene._draw_click(Vector2(10, 10), -1, true, false)
	var other = _scene.document
	var other_size: float = _scene.camera.size
	await process_frame
	await _click(first)
	assert(_list.get_selected() == first and _scene.document == other)
	assert(second.get_text(1) == "Editing" and first.get_text(1).is_empty())
	assert(_list.get_selected().get_metadata(0).doc == doc)
	await _click(first, true)
	assert(_scene.document == doc and _scene._history == history)
	assert(subs._direct == PackedStringArray([tag]))
	assert(symbols._laid_out == layout and _scene._area_colour == 1 and _scene._colours._low == low)
	assert(first.get_text(1) == "Editing" and _scene._areas.size() == areas)
	assert(_scene.camera.focus == Vector3(8, 0, 12) and _scene.camera.size == 42.0)
	assert(doc.paths.size() == count + 1 and tabs.current_tab == sketches.get_index())
	_scene._back()
	assert(doc.paths.size() == count and first.get_text(0).begins_with("* "))
	_scene._redo()
	assert(doc.paths.size() == count + 1)
	await _click(second)
	await _click(second, true)
	assert(_scene.document == other and _scene.camera.size == other_size)
	_scene._back()
	assert(other.paths.is_empty() and doc.paths.size() == count + 1)
	_scene._redo()
	_scene._save_copy(ProjectSettings.globalize_path(start))
	assert("another open sketch" in _scene.get_node("%Status").text)
	var copy := "user://second-sketch.xml"
	_scene._save_copy(copy)
	assert(second.get_text(0) == "* second-sketch.xml")
	_scene._draw_click(Vector2(2, 2), -1, false, false)
	_scene._request_file(start)
	assert(_scene.document == doc and not _scene._draft)
	_scene._request_file(copy)
	assert(_scene.document == other and _scene._draft and _scene._draft._points[0] == Vector2(2, 2))
	assert(_list.get_root().get_child_count() == 2)
	_scene._draw_click(Vector2(3, 3), -1, true, false)
	assert(other.paths.size() == 3 and second.get_text(0).begins_with("* "))
	# Close while editing the first row, before the second history is freed.
	_scene._request_file(start)
	assert(_scene.document == doc)
	await _check_unload(sketches, first, second)
	print("Sketch selection, activation, undo, views, Save As, draft restoration and unload passed")
	quit()

func _check_unload(panel, first: TreeItem, second: TreeItem) -> void:
	var unload: Button = panel.get_node("Targets/Unload")
	var confirm: ConfirmationDialog = panel.get_node("ConfirmUnload")
	var active = _scene.document
	var other = second.get_metadata(0).source_node
	panel._set_master(other)
	second.select(0)
	unload.pressed.emit()
	assert(confirm.visible and confirm.dialog_text.contains(second.get_metadata(0).title))
	confirm.get_cancel_button().pressed.emit()
	await process_frame
	assert(not confirm.visible and _list.get_root().get_child_count() == 2)
	assert(_scene.document == active and panel._master == other)
	unload.pressed.emit()
	confirm.get_ok_button().pressed.emit()
	await process_frame
	await process_frame
	assert(not is_instance_valid(other) and not panel._master)
	assert(_scene.document == active and panel._editing == first and _list.get_selected() == first)
	assert(_scene.get_node("%Underlays")._layers.is_empty())
	# An unfinished path is unsaved even when the undo history is clean.
	_scene._new_sketch()
	_scene._draw_click(Vector2(1, 2), -1, false, false)
	unload.pressed.emit()
	assert(confirm.visible and _scene._draft)
	confirm.get_cancel_button().pressed.emit()
	assert(_scene._draft)
	unload.pressed.emit()
	confirm.get_ok_button().pressed.emit()
	assert(_scene.document == active and not _scene._draft)
	# Save adds a local receipt after writing the file. Respect its dirty flag.
	var copy := "user://unload-test.xml"
	_scene._save_copy(copy)
	assert(_scene._history._unsaved)
	unload.pressed.emit()
	assert(confirm.visible)
	confirm.get_ok_button().pressed.emit()
	await process_frame
	assert(not confirm.visible and not _scene.document and not panel._editing)
	assert(_list.get_root().get_child_count() == 0 and unload.disabled)
	assert(FileAccess.file_exists(copy))
	_scene._request_file(copy)
	assert(panel._editing and not unload.disabled and _scene.document)
	var loaded: WeakRef = weakref(_scene.document)
	var spatial = _scene.get_node("SpatialWindow")
	spatial._open(_scene.get_node("%OpenSketches"), [_scene.document])
	assert(spatial.get_node("%Master").item_count == 2)
	_scene._stop_editing()
	unload.pressed.emit()
	await process_frame
	await process_frame
	assert(spatial.get_node("%Master").item_count == 1)
	spatial.hide()
	assert(not confirm.visible and not _scene.document and not loaded.get_ref())
