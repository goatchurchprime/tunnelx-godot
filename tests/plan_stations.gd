extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var stations = editor.get_node("%PlanStations")
	var menu: PopupMenu = editor.get_node("%Display").get_popup()
	assert(not stations.visible and stations._names.is_empty())
	var toggle := 11
	assert(menu.get_item_text(menu.get_item_index(toggle)) == "Station Names")
	menu.id_pressed.emit(toggle)
	await process_frame
	assert(stations.visible and menu.is_item_checked(menu.get_item_index(toggle)))
	var first := -1
	var count := 0
	for path in editor.document.paths:
		if path.style == "centreline" and path.tail:
			if first < 0:
				first = path._index
			count += 1
	assert(first >= 0 and stations._names.size() > 0)
	var id: int = editor.document.paths[first].start
	var full: String = stations._names[id]
	print(stations._names.size(), " stations on ", count, " legs. ", full, " displayed as ", stations._short(id))
	if full == "bleadatbest.0":
		assert(stations._names.size() == 5 and stations._short(id) == "0")
		var next: int = editor.document.paths[first].finish
		stations._names[next] = "other.1"
		assert(stations._short(id) == full)
		stations._names[next] = "bleadatbest.1"
	editor.get_node("%PlanNodes")._active = id
	editor.get_node("%PlanNodes").queue_redraw()
	editor._node_info()
	await process_frame
	assert(full in editor.get_node("%PathInfo").text)
	menu.id_pressed.emit(3)
	menu.id_pressed.emit(0)
	assert(stations.visible and stations._names[id] == full)
	menu.id_pressed.emit(0)
	menu.id_pressed.emit(3)
	editor._detail_preview(true)
	assert(not stations.visible)
	editor._detail_preview(false)
	assert(stations.visible)
	editor.get_node("%Action").get_popup().id_pressed.emit(6)
	editor._selected.assign([first])
	editor._publish_selection()
	var before: Dictionary = stations._names.duplicate()
	editor._delete_selected()
	if full == "bleadatbest.0" or count == 1:
		assert(not stations._names.has(id))
	editor._back()
	assert(before == stations._names)
	menu.id_pressed.emit(toggle)
	assert(not stations.visible and stations._names.is_empty())
	print("Plan station names, node info, visibility, deletion and undo passed")
	quit()
