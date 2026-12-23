extends SceneTree

const Writer = preload("../addons/tunnelx/xml/writer.gd")

func _initialize() -> void:
	call_deferred("_run")

func _report(status: Label, doc) -> String:
	var path := status.tooltip_text.get_slice("\n", 3)
	assert(path.ends_with(".txt") and FileAccess.file_exists(path))
	assert(FileAccess.get_file_as_bytes(path.get_basename() + ".xml") == Writer._encode(doc))
	return FileAccess.get_file_as_string(path)

func _run() -> void:
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var menu: PopupMenu = scene.get_node("%Update").get_popup()
	var status: Label = scene.get_node("%Status")
	var doc = scene.document
	assert(not scene.get_node_or_null("%NodeZ") and not scene.get_node_or_null("%Areas"))
	assert(not menu.is_item_checked(5))
	menu.id_pressed.emit(0)
	assert("6 nodes verified · No discrepancies" in status.text)
	# Corrupt a route without changing the resulting height.
	var route = doc._nodes[2]._routes[0]
	route.hops += 1
	var version: int = scene._history.get_version()
	menu.id_pressed.emit(0)
	var report := _report(status, doc)
	assert("Node 2" in report and "station 0" in report and "hops=2" in report)
	assert(scene._history.get_version() == version and route.hops == 2)
	menu.id_pressed.emit(5)
	scene._draw_click(Vector2(80,80), -1, false, false)
	scene._draw_click(Vector2(100,80), -1, true, false)
	assert("Draw path" in _report(status, doc))
	scene._history.undo()
	assert("Undo Draw path" in _report(status, doc))
	route.hops -= 1
	scene._history.redo()
	assert("8 nodes, 0 areas verified · No discrepancies" in status.text)
	menu.id_pressed.emit(5)
	scene._history.undo()
	assert("verified" not in status.text)
	# Removing both Connectives leaves two isolated measured stations.
	scene._selected.assign([1,3])
	scene._publish_selection()
	scene._delete_selected()
	menu.id_pressed.emit(0)
	assert("No discrepancies" in status.text, status.text)
	print("Read-only verification, reports, auto-checks and history passed")
	quit()
