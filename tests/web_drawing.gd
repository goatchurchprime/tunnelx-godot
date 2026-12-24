extends SceneTree

# Optional integration test. Use an isolated Godot user directory. Run with
# -- res://tests/network.xml so the main scene starts with a local drawing.
const _UPPER := "https://expo.survex.com/repositories/drawings/.git/plain/204/204allupperB-godotclean.xml"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var recent: PopupMenu = editor.get_node("%RecentFiles")
	var menu: PopupMenu = editor.get_node("%File").get_popup()
	assert(menu.get_node(menu.get_item_submenu(menu.get_item_index(4))) == recent)
	var found := false
	for i in recent.item_count:
		if recent.get_item_metadata(i) == _UPPER:
			recent.index_pressed.emit(i)
			found = true
			break
	assert(found)
	var deadline := Time.get_ticks_msec() + 130000
	while editor._current_file != _UPPER and Time.get_ticks_msec() < deadline:
		await process_frame
	assert(editor._current_file == _UPPER and recent.get_item_metadata(0) == _UPPER)
	var panel = editor.get_node("%img")
	assert(panel._directory.begins_with("https://"))
	assert(panel._frames.size() > 0)
	var opened = editor.document
	var count := 0
	for path in panel._frames:
		var scan = panel._frames[path]
		await editor._select_image(path)
		if not panel._loaded:
			print("Unavailable: ", scan._name)
			assert(scan._name == "204description/7-11chamber.jpg")
			continue
		assert(panel._file.begins_with("user://tunnelx-filesystem/"))
		assert(panel._active == path and panel._texture != null)
		count += 1
	print("Web scans displayed: ", count, " / ", panel._frames.size())
	assert(count > 0)
	editor._request_file("res://tests/network.xml")
	editor._request_file(_UPPER)
	assert(editor.document == opened)
	var copy := "user://web-drawing-copy.xml"
	editor._save_copy(copy)
	editor._history.undo()
	assert(FileAccess.get_file_as_bytes(copy) == editor.Writer._encode(opened))
	editor._history.undo()
	assert(editor.Writer._encode(opened) == opened._source)
	print("Recent Files, web sketch switching and Save As and undo passed")
	quit()
