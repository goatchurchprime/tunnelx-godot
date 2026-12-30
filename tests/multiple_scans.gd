extends SceneTree

# Run with fishfacerazor3.xml and the two local 2007 wallet 40 scans.
func _initialize() -> void:
	call_deferred("_run")

func _click(tree: Tree, index: int, column: int) -> void:
	var row := tree.get_root().get_child(index)
	var cell := tree.get_item_area_rect(row, column)
	var at := tree.global_position + Vector2(cell.position.x + 15, cell.get_center().y)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)
	await process_frame
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	editor.get_node("%Panels").current_tab = 1
	for i in 4:
		await process_frame
	var panel = editor.get_node("%img")
	var tree: Tree = editor.get_node("%Images")
	var doc = editor.document
	var row = editor.get_node("%sketches")._editing
	var original = editor.Writer._encode(doc)
	assert(tree.get_root().get_child_count() == 96)
	assert(tree.get_root().get_child(0).get_tooltip_text(3) == "1623.204.deepsouth.crouching.2")
	# Inspecting a hidden frame or editing its transform must not request the image.
	var first_frame = tree.get_root().get_child(0).get_metadata(0)
	var request = panel._request_id
	await _click(tree, 0, 1)
	assert(editor._selected == [first_frame._index] and editor.get_node("%AreaPanel").visible)
	var xml = editor.get_node("%SignalText")
	assert(xml.text == first_frame._frame_xml and not tree.get_selected().is_checked(0))
	var translation := RegEx.create_from_string('sfxtrans="[^"]+"')
	xml.text = translation.sub(xml.text, 'sfxtrans="1.25"')
	editor.get_node("%AreaPanel/FrameCommands/Copy").pressed.emit()
	assert(first_frame._frame_xml == xml.text and original != editor.Writer._encode(doc))
	assert(panel._request_id == request and not tree.get_selected().is_checked(0))
	editor._back()
	assert(original == editor.Writer._encode(doc))
	editor._clear_selection()
	await process_frame
	await process_frame
	await _click(tree, 0, 0)
	assert(panel._loaded and panel._file.ends_with("plan2.JPG"))
	await _click(tree, 1, 0)
	assert(panel._loaded and panel._file.ends_with("plan1.JPG"))
	assert(panel._others.size() == 1)
	var first = panel._others[0].material_override.get_shader_parameter("scan")
	var second = panel._texture
	assert(first != second)
	var bounds: AABB = panel._page.transform * panel._page.get_aabb()
	bounds = bounds.merge(panel._others[0].transform * panel._others[0].get_aabb())
	var crop = panel.get_node("Crop")
	var registration: String = panel._active._frame_xml
	var full := panel._page.transform as Transform3D
	assert(not crop.get_node("Trim").disabled and not crop.get_node("Trim").button_pressed)
	crop.get_node("Trim").button_pressed = true
	assert(panel._page.mesh is ArrayMesh and panel._others[0].mesh is QuadMesh)
	assert(original == editor.Writer._encode(doc))
	for edge in [0, 1, 2, 3]:
		crop.get_node("Edge").select(edge)
		assert(not crop.get_node("In").disabled)
		crop.get_node("In").pressed.emit()
	assert(panel._page.get_aabb().size.x < 0.97 and panel._page.get_aabb().size.y < 0.97)
	assert(panel._page.transform == full and panel._active._frame_xml == registration)
	assert(doc.positions[panel._active.start] == panel._active.points[0])
	# The mesh has shrunk, but its underlying pixel registration has not.
	var scan = panel._frames[panel._active]
	var margin = scan._point_at(Vector2(0.01, 0.5))
	assert(panel._pick_scan(margin, -1) != panel._active._index)
	assert(panel._pick_scan(scan._point_at(Vector2(0.5, 0.5)), -1) == panel._active._index)
	crop.get_node("Trim").button_pressed = false
	assert(panel._pick_scan(margin, -1) == panel._active._index)
	crop.get_node("Trim").button_pressed = true
	var cut: PackedVector2Array = panel._active.points.duplicate()
	crop.get_node("Out").pressed.emit()
	assert(panel._active.points[2].distance_to(cut[2]) > 1.0)
	editor._back()
	assert(panel._active.points == cut)
	editor.camera.focus.x = bounds.get_center().x
	editor.camera.focus.z = bounds.get_center().z
	editor.camera.size = bounds.size.z * 1.1
	editor.camera._update_pose()
	for i in 4:
		await process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		print("Screenshots in ", ProjectSettings.globalize_path("user://"))
		root.get_texture().get_image().save_png("user://scans-plan.png")
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	for i in 4:
		await process_frame
	var pages = view._layers[0].get_node("Scans")
	assert(pages.get_child_count() == 2)
	var box := AABB()
	for i in 2:
		var mesh = pages.get_child(i)
		var frame = tree.get_root().get_child(i).get_metadata(0)
		assert(mesh.material_override.get_shader_parameter("scan") == [first, second][i])
		assert(absf(mesh.position.y - (doc.heights[frame.start] / 10.0 - 2.0)) < 0.01)
		var plan = panel._others[0] if i == 0 else panel._page
		assert(mesh.transform.basis.is_equal_approx(plan.transform.basis))
		assert(mesh.position.x == plan.position.x and mesh.position.z == plan.position.z)
		var sheet: AABB = mesh.transform * mesh.get_aabb()
		box = box.merge(sheet) if i else sheet
	assert(pages.get_child(1).mesh is ArrayMesh)
	assert(pages.get_child(1).mesh.get_aabb() == panel._page.mesh.get_aabb())
	window._fit(box)
	for i in 4:
		await process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		window.get_texture().get_image().save_png("user://scans-spatial.png")
	crop.get_node("Trim").button_pressed = false
	await process_frame
	await process_frame
	assert(panel._page.mesh is QuadMesh and pages.get_child(1).mesh is QuadMesh)
	crop.get_node("Trim").button_pressed = true
	crop.get_node("Reset").pressed.emit()
	await process_frame
	await process_frame
	assert(panel._active.points == panel._frames[panel._active]._corners())
	assert(pages.get_child(1).mesh.get_aabb().size.distance_to(Vector3(1, 1, 0)) < 0.0001)
	editor._back()
	assert(panel._active.points == cut)
	for i in 4:
		editor._back()
	assert(original == editor.Writer._encode(doc))
	window.hide()
	await process_frame
	await _click(tree, 0, 1)
	assert(panel._texture == first and panel._others.size() == 1)
	assert(pages.get_child(1).material_override.get_shader_parameter("scan") == first)
	crop.get_node("Edge").select(0)
	crop.get_node("In").pressed.emit()
	await process_frame
	await process_frame
	var trimmed: AABB = pages.get_child(1).mesh.get_aabb()
	var start: Vector3 = pages.get_child(1).position
	var other: Transform3D = pages.get_child(0).transform
	editor._select_style(5)
	var ink = panel._page.material_override
	editor._draw_click(Vector2.ZERO, -1, false, false)
	assert(ink.get_shader_parameter("selected_sheet"))
	editor._draw_click(Vector2(20, -10), -1, true, false)
	assert(ink.get_shader_parameter("selected_sheet"))
	assert(not panel._others[0].material_override.get_shader_parameter("selected_sheet"))
	assert("plan2.JPG" in editor.get_node("%ShiftGround").tooltip_text)
	editor.get_node("%Panels").current_tab = 0
	assert(not ink.get_shader_parameter("selected_sheet"))
	editor.get_node("%Panels").current_tab = 1
	assert(ink.get_shader_parameter("selected_sheet"))
	editor.get_node("%ShiftGround").pressed.emit()
	await process_frame
	await process_frame
	assert(pages.get_child_count() == 2 and pages.get_child(0).transform == other)
	assert(pages.get_child(1).position.is_equal_approx(start + Vector3(2, 0, -1)))
	assert(pages.get_child(1).mesh.get_aabb().is_equal_approx(trimmed))
	editor._back()
	editor._back()
	editor._back()
	await process_frame
	await process_frame
	assert(pages.get_child(1).position.is_equal_approx(start))
	panel.get_node("GreyTracing").button_pressed = true
	editor.get_node("%ShowBackground").button_pressed = false
	await process_frame
	assert(not pages.visible and not panel._page.visible and not panel._others[0].visible)
	assert(pages.get_child(0).material_override.get_shader_parameter("grey_tracing"))
	editor.get_node("%ShowBackground").button_pressed = true
	editor._load_file("res://tests/network.xml")
	assert(not panel._loaded and panel._others.is_empty())
	editor._switch_sketch(row)
	await process_frame
	assert(panel._texture == first and panel._others.size() == 1)
	await _click(tree, 1, 0)
	assert(panel._others.is_empty() and panel._page.visible and pages.get_child_count() == 1)
	await _click(tree, 0, 0)
	assert(not panel._page.visible and pages.get_child_count() == 0)
	assert(original == editor.Writer._encode(doc))
	print("Multiple scans passed in plan and spatial view")
	quit()
