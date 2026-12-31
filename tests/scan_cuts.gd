extends SceneTree

# Run with 161-master.xml and the local 2009 wallet 16.
const Scan = preload("../addons/tunnelx/editing/scan.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

func _initialize() -> void:
	call_deferred("_run")

func _shot(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("user://scan-" + name + ".png")

func _check_geometry() -> void:
	var square := PackedVector2Array([Vector2.ZERO, Vector2(10,0), Vector2(10,10), Vector2(0,10), Vector2.ZERO])
	var line := PackedVector2Array([Vector2(2,5),Vector2(7,5)])
	var half := Scan._hide_left(square, line)
	assert(Geometry2D.is_point_in_polygon(Vector2(6,8), half))
	assert(not Geometry2D.is_point_in_polygon(Vector2(6,3), half))
	line.reverse()
	assert(Scan._hide_left(square, line)[0] == Vector2.ZERO)
	var notch := Scan._hide_left(square, PackedVector2Array([Vector2(3,1),Vector2(5,8),Vector2(7,1)]))
	assert(not notch.is_empty())
	assert(Scan._hide_left(notch, line).is_empty()) # two pieces
	for y in [-1, 11]:
		assert(Scan._hide_left(square, PackedVector2Array([Vector2(0,y), Vector2(2,y)])).is_empty())
	var doc := preload("../addons/tunnelx/document/sketch.gd").new()
	doc.positions = {0:Vector2.ZERO, 1:Vector2(7,8)}
	var frame := doc._new_path()
	frame.start = 0
	frame.finish = 0
	frame.style = "connective"
	frame._area_signal = "frame"
	frame.points = square
	assert(Scan._trim_indices(frame, {}).size() == 6)
	frame.finish = 1
	assert(Scan._trim_indices(frame, {}).is_empty())
	frame.finish = 0
	frame.points = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.RIGHT * 2, Vector2.ZERO])
	assert(Scan._trim_indices(frame, {}).is_empty())
	frame.points = square
	doc._append_path(frame)
	var link := doc._new_path()
	link.start = 1
	link.finish = 0
	link.style = "connective"
	link._area_signal = "zsetrelative"
	link._z_relative = -15.5
	link.points = PackedVector2Array([doc.positions[1], doc.positions[0]])
	doc._append_path(link)
	assert(Scan._simple_attachment(doc, frame))
	var edit := Scan.new()._outline_edit(doc, frame, half)
	edit._apply(doc)
	var moved = doc.paths[1]
	assert(moved.finish == doc.paths[0].start and moved.points[-1] == half[0])
	assert(moved._area_signal == "zsetrelative" and moved._z_relative == -15.5)
	moved.points.insert(1, Vector2(4,4))
	assert(not Scan._simple_attachment(doc, doc.paths[0]))
	moved.points.remove_at(1)
	doc._append_path(Scan.Topology._copy(doc, moved))
	assert(not Scan._simple_attachment(doc, doc.paths[0]))

func _click(plan: Control, pixel: Vector2, finish: bool) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = plan.global_position + pixel
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.shift_pressed = finish
		root.push_input(event, true)
	await process_frame
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	_check_geometry()
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var original = editor.Writer._encode(doc)
	var panel = editor.get_node("%img")
	var preview = editor.get_node("%ScanPreview")
	var find = panel.get_node("Lookup/FindScans")
	var cut = panel.get_node("Lookup/HideHalfLeft")
	editor.get_node("%Panels").current_tab = panel.get_index()
	await process_frame
	var frame = doc.paths[5836]
	var scan: Scan = panel._frames[frame]
	assert(scan._name.ends_with("2009#16/plan.png"))
	var centre := scan._point_at(Vector2(0.5, 0.5))
	editor.camera.focus = Vector3(centre.x, 0, centre.y) * 0.1
	editor.camera.size = maxf(scan._pixels.x, scan._pixels.y) * 0.13 / scan._down
	editor.camera._update_pose()
	var anchors := Scan._anchors(doc, frame)
	var legs: Array = scan._coverage(doc, frame, anchors, false).legs
	editor._selected.assign(legs)
	editor._publish_selection()
	assert(not find.disabled)
	var start := Time.get_ticks_usec()
	find.pressed.emit()
	print(editor.get_node("%Status").text, " in ", (Time.get_ticks_usec() - start) / 1000.0, " ms")
	assert(editor._selected == [frame._index] and panel._request_id == 0)
	assert(preview.visible and panel.get_node("Filename").text.begins_with("Not loaded") and not panel._loaded)
	assert(preview.material_override.get_shader_parameter("preview_sheet"))
	assert(preview.transform == scan._plane(0.0))
	await _shot("lookup")
	var under: float = preview.material_override.get_shader_parameter("plan_depth")
	await editor._select_image(doc.paths[panel._frames.keys()[0]._index])
	panel._select_frame(frame)
	assert(preview.visible and panel._others.size() == 1)
	assert(under < panel._others[0].material_override.get_shader_parameter("plan_depth"))
	await _shot("overlap")
	panel._hide_scans(panel._state, panel._state.scans.keys())
	editor.get_node("%SelectImage").pressed.emit()
	assert(panel._loaded and not preview.visible)
	var count: int = doc.paths.size()
	var link := -1
	for index in doc._nodes[frame.start]._indices():
		if doc.paths[index] != frame:
			link = index
	assert(link >= 0)
	var node: int = frame.start
	var old: Vector2 = frame.points[0]
	var registration: String = frame._frame_xml
	await process_frame
	await process_frame
	# Use the inherited Frame tool, exactly as after selecting an image.
	assert(editor.get_node("%LineStyle").text == "Frame")
	for line in [[Vector2(.18,.8),Vector2(.18,.2)], [Vector2(.45,.1),Vector2(.6,.38),Vector2(.75,.1)]]:
		for i in line.size():
			var point := scan._point_at(line[i])
			var pixel: Vector2 = editor.camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
			await _click(editor.get_node("%Plan").get_parent(), pixel, i == line.size()-1)
		assert(not cut.disabled and doc.paths.size() == count+1)
		assert(doc.paths[-1]._area_signal == "frame")
		if line.size() == 2:
			var field = editor.get_node("%SignalText")
			var template: String = field.text
			field.text = template.replace('sfsketch=""', 'sfsketch="do-not-consume.jpg"')
			cut.pressed.emit()
			assert(doc.paths.size() == count + 1 and field.text != template)
			field.text = template
		await _click(cut, cut.size / 2, false)
		frame = panel._active
		assert(editor._selected == [frame._index] and panel._images.get_selected().get_metadata(0) == frame)
		assert(panel._page.material_override.get_shader_parameter("selected_sheet"))
		assert(editor.get_node("%SignalText").text == registration)
		print("Cut ", line.size(), " points: ", frame.points.size(), " outline vertices, ", editor.get_node("%Status").text)
		assert(doc.paths.size() == count and frame.start == node and frame.points[0] != old)
		assert(frame.points[0] == doc.positions[node] and frame.points[0] in doc.paths[link].points)
		assert(frame._frame_xml == registration and Scan._anchors(doc, frame) == anchors)
		assert(panel._page.mesh is ArrayMesh and frame.points[0] == frame.points[-1])
		assert(panel._pick_scan(scan._point_at(Vector2(.08,.5)), -1) == -1)
		assert(panel._pick_scan(centre, -1) == frame._index)
	assert(panel._pick_scan(scan._point_at(Vector2(.6,.15)), -1) == -1)
	await _shot("cut")
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	for i in 4:
		await process_frame
	var pages = window.get_node("%SpatialView")._layers[0].get_node("Scans")
	assert(pages.get_child_count() == 1)
	var spatial = pages.get_child(0)
	assert(spatial.mesh is ArrayMesh and spatial.mesh.get_faces() == panel._page.mesh.get_faces())
	var face_count = spatial.mesh.get_faces().size()
	window.hide()
	var file := "user://test-scan-cut.xml"
	assert(editor.Writer._save(doc, file) == OK)
	var copy = Reader.new().read(file)
	var saved = copy.paths[frame._index]
	assert(saved.points.size() == frame.points.size() and saved.points[0] in copy.paths[link].points)
	for i in saved.points.size():
		assert(saved.points[i].distance_to(frame.points[i]) < 0.001)
	assert(Scan._anchors(copy, saved) == anchors)
	for i in 4:
		editor._back()
		assert(doc.paths.size() == count + 1 - i % 2)
	assert(editor.Writer._encode(doc) == original)
	# A missing local image must remain inspectable, without a fake loaded scan.
	panel._hide_scans(panel._state, [doc.paths[5836]._path_id])
	panel._select_frame(doc.paths[5836])
	var xml = editor.get_node("%SignalText")
	xml.text = xml.text.replace(scan._name, "missing-local-fixture.png")
	editor.get_node("%AreaPanel/FrameCommands/Copy").pressed.emit()
	assert(preview.visible and panel.get_node("Filename").text.begins_with("Not loaded"))
	editor.get_node("%SelectImage").pressed.emit()
	assert(preview.visible and panel.get_node("Filename").text.begins_with("Not found") and not panel._loaded)
	assert(panel._state.scans.is_empty() and not panel._images.get_selected().is_checked(0))
	editor._back()
	assert(editor.Writer._encode(doc) == original)
	# The XML copy is in user://. Resolve its relative scan name from the source directory.
	var directory = panel._directory
	editor._load_file(file)
	panel._directory = directory
	await editor._select_image(editor.document.paths[5836])
	assert(panel._loaded and panel.get_node("Crop/Trim").button_pressed)
	assert(panel._page.mesh is ArrayMesh and panel._page.mesh.get_faces().size() == face_count)
	editor.camera.focus = Vector3(centre.x, 0, centre.y) * 0.1
	editor.camera.size = maxf(scan._pixels.x, scan._pixels.y) * 0.13 / scan._down
	editor.camera._update_pose()
	await _shot("reopened")
	editor._spatial(2)
	for i in 4:
		await process_frame
	var matched := false
	for layer in window.get_node("%SpatialView")._layers:
		if layer._doc != editor.document:
			continue
		var page = layer.get_node("Scans").get_child(0)
		assert(page.mesh is ArrayMesh and page.mesh.get_faces() == panel._page.mesh.get_faces())
		matched = true
		window._fit(page.transform * page.get_aabb())
	assert(matched)
	if DisplayServer.get_name() != "headless":
		for i in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		window.get_texture().get_image().save_png("user://scan-reopened-spatial.png")
	print("Scan lookup, cuts, selection, plan and 3D meshes, join, save, reload and undo passed")
	quit()
