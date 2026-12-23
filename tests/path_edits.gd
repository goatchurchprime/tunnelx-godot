extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _check_heights(doc) -> void:
	var file := "user://z-check.xml"
	assert(preload("../addons/tunnelx/xml/writer.gd")._save(doc, file) == OK)
	var copy := preload("../addons/tunnelx/xml/reader.gd").new().read(file)
	preload("../addons/tunnelx/geometry/elevation.gd").derive(copy)
	assert(doc.heights == copy.heights)

func _run() -> void:
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var original: Array = doc.paths.duplicate()
	var positions: Dictionary = doc.positions.duplicate()
	var heights: Dictionary = doc.heights.duplicate()
	var button = scene.get_node("%Delete")
	assert(button.disabled)
	scene._selected.assign([2, 4])
	scene._publish_selection()
	assert(not button.disabled)
	var survey = scene.world.get_node("Centreline").mesh
	scene.get_node("%Connective").pressed.emit()
	assert(doc.paths[2].style == "connective" and doc.paths[4].style == "connective")
	assert(scene.world.get_node("Centreline").mesh == survey)
	scene._back()
	assert(doc.paths[2].style == "wall" and doc.paths[4].style == "detail")
	scene.get_node("%LineStyle").item_selected.emit(6)
	assert(doc.paths[2].style == "invisible" and doc.paths[4].style == "invisible")
	assert(scene.world.get_node("Invisible").visible)
	assert(scene._selected.size() == 2)
	scene._history.undo()
	scene._history.redo()
	scene._history.undo()
	assert(doc.paths[2].style == "wall" and doc.paths[4].style == "detail")
	button.pressed.emit()
	assert(doc.paths.size() == 3 and doc.paths[2] == original[3])
	assert(doc.positions.has(2) and doc.positions.has(3))
	assert(not doc.positions.has(4) and not doc.positions.has(5))
	assert(button.disabled)
	_check_heights(doc)
	scene._back()
	assert(doc.paths == original and doc.positions.keys() == positions.keys())
	_check_heights(doc)
	scene._history.redo()
	assert(doc.paths.size() == 3)
	scene._history.undo()
	scene._selected.assign([0, 1, 2])
	scene._publish_selection()
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_DELETE
	key.ctrl_pressed = true
	scene._unhandled_key_input(key)
	assert(doc.paths.size() == 3 and doc.paths[0] == original[0])
	assert(not doc.positions.has(2) and doc.positions.has(3))
	_check_heights(doc)
	scene._back()
	assert(doc.paths == original)
	scene._selected.assign([0])
	scene._publish_selection()
	assert(button.disabled)
	scene._selected.assign([1, 3])
	scene._publish_selection()
	button.pressed.emit()
	_check_heights(doc)
	scene._back()
	_check_heights(doc)
	assert(doc.paths == original)
	# Check the opposite direction too, with the new start snapped at the end.
	scene._draw_click(Vector2(70, 30), -1, false, false)
	scene._draw_click(doc.positions[1], 1, true, false)
	var new_node: int = doc.paths[-1].start
	assert(doc.heights[new_node] < 100)
	_check_heights(doc)
	scene._back()
	assert(not doc.heights.has(new_node))
	scene._draw_click(Vector2(55, 40), -1, false, false)
	scene._draw_click(Vector2(80, 10), -1, true, false)
	assert(doc.heights == heights)
	scene._back()
	# Joining a disconnected component updates even the far end immediately.
	scene._draw_click(doc.positions[1], 1, false, false)
	scene._draw_click(doc.positions[4], 4, true, false)
	_check_heights(doc)
	# Station 0 is also reachable via the wall and both Connectives.
	# The vertical Centreline between 0 and 1 cannot shorten this route.
	var between := 40.0 + sqrt(500.0)
	for id in [4, 5]:
		var d := 10.0 if id == 4 else 20.0
		assert(is_equal_approx(doc.heights[id], 100.0 / (1.0 + (d / (between + d)) ** 2)))
	var updated: Dictionary = doc.heights.duplicate()
	scene.get_node("%Update").get_popup().id_pressed.emit(0)
	assert("No discrepancies" in scene.get_node("%Status").text)
	assert(doc.heights == updated)
	scene._back()
	assert(doc.heights == heights)
	scene._history.redo()
	assert(doc.heights == updated)
	scene._load_file("res://tests/relative_z.xml")
	assert(scene.document.heights[0] == 100 and scene.document.heights[1] == 300)
	assert(scene.document.heights[2] == 125 and scene.document.heights[3] == 85)
	print("Path edit tests passed")
	quit()
