extends SceneTree

# Run with fishfacerazor3.xml as the standalone editor's first drawing.
func _initialize() -> void:
	call_deferred("_run")

func _toggle(panel, row: TreeItem) -> void:
	var tree: Tree = panel._list
	var cell := tree.get_item_area_rect(row, 2)
	var before := row.is_checked(2)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = tree.global_position + cell.get_center()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)
	await process_frame
	await process_frame
	assert(row.is_checked(2) != before and row.get_metadata(0).shown != before)

func _image(editor) -> int:
	if DisplayServer.get_name() == "headless":
		return 0
	await RenderingServer.frame_post_draw
	var image: Image = editor.get_node("%Plan").get_texture().get_image()
	return hash(image.get_data())

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var panel = editor.get_node("%sketches")
	var plans = editor.get_node("%Underlays")
	var fish = panel._editing
	var source = fish.get_metadata(0).source_node
	assert(source._state.title == "fishfacerazor3.xml")
	await editor._load_file(OS.get_environment("HOME").path_join("data/cuccexpo/drawings/204/204allupperB-godotclean.xml"))
	var upper = panel._editing
	var active = editor.document
	editor.get_node("%Panels").current_tab = panel.get_index()
	await process_frame
	await process_frame
	while plans._pending:
		await process_frame
	assert(plans._layers.size() == 1 and plans._layers.has(source))
	var layer: MeshInstance3D = plans._layers[source]
	var shift := Vector3(source._state.doc.offset[0] - active.offset[0], 0, active.offset[1] - source._state.doc.offset[1])
	assert(layer.position.is_equal_approx(shift))
	var count := 0
	for path in source._state.doc.paths:
		count += 2 * (path._curve().size() - 1)
	assert(layer.mesh.surface_get_array_len(0) == count)
	editor.camera.frame(editor.world.bounds.merge(layer.transform * layer.get_aabb()))
	await process_frame
	var shown := await _image(editor)
	await _toggle(panel, fish)
	assert(plans._layers.is_empty() and editor.document == active)
	var hidden := await _image(editor)
	assert(not shown or shown != hidden)
	await _toggle(panel, upper)
	assert(editor.document == active and not editor.world.visible and not panel._editing)
	var empty := await _image(editor)
	assert(not hidden or empty != hidden)
	await _toggle(panel, fish)
	while plans._pending:
		await process_frame
	assert(plans._layers.has(source) and not panel._editing)
	assert(not empty or await _image(editor) != empty)
	editor._switch_sketch(fish)
	await process_frame
	await process_frame
	assert(plans._layers.is_empty() and editor.document == source._state.doc)
	print("Show column, aligned underlays, active sketch and switching passed. Render hashes ", shown, " / ", hidden)
	quit()
