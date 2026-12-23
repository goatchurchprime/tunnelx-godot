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
	var fish := count == 11212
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
	assert(second != first and not _scene._history.has_undo())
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
	assert(doc.paths.size() == count and not first.get_text(0).begins_with("* "))
	_scene._history.redo()
	assert(doc.paths.size() == count + 1)
	await _click(second)
	await _click(second, true)
	assert(_scene.document == other and _scene.camera.size == other_size)
	_scene._back()
	assert(other.paths.is_empty() and doc.paths.size() == count + 1)
	_scene._history.redo()
	_scene._save_copy(ProjectSettings.globalize_path(start))
	assert("another open sketch" in _scene.get_node("%Status").text)
	var copy := "user://second-sketch.xml"
	_scene._save_copy(copy)
	assert(second.get_text(0) == "second-sketch.xml")
	_scene._draw_click(Vector2(2, 2), -1, false, false)
	_scene._request_file(start)
	assert(_scene.document == doc and not _scene._draft)
	_scene._request_file(copy)
	assert(_scene.document == other and _scene._draft and _scene._draft._points[0] == Vector2(2, 2))
	assert(_list.get_root().get_child_count() == 2)
	_scene._draw_click(Vector2(3, 3), -1, true, false)
	assert(other.paths.size() == 2 and second.get_text(0).begins_with("* "))
	# Close while editing the first row, before the second history is freed.
	_scene._request_file(start)
	assert(_scene.document == doc)
	print("Sketch selection, activation, undo, views, Save As and draft restoration passed")
	quit()
