extends SceneTree

# Run with either fishfacerazor3.xml or 161-master.xml.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var xml = editor.Writer._encode(doc)
	var heights = doc.heights.duplicate()
	var panel = editor.get_node("%Z")
	var overlay = editor.get_node("%PitchInspection")
	var tabs = editor.get_node("%Panels")
	tabs.current_tab = panel.get_index()
	await process_frame
	assert(not overlay.visible and not overlay._levels)
	var start := Time.get_ticks_msec()
	panel.get_node("Inspect").button_pressed = true
	await process_frame
	await process_frame
	print("Inspection solve ", Time.get_ticks_msec()-start, " ms. ",overlay._summary)
	assert(overlay.visible and overlay._cases.size() > 500)
	var best := -1
	var score := 0.0
	var box := Rect2()
	var traced := 0
	var graph = overlay._levels._graph
	var name: String = OS.get_cmdline_user_args()[0].get_file().get_basename()
	start = Time.get_ticks_usec()
	for step in overlay._cases:
		overlay._focus(step)
		for side in 2:
			for node in overlay._stations[side]:
				assert(doc.surveyed.has(node))
			for key in overlay._routes[side]:
				assert(doc.paths[key-1].style != "centreline")
		if not overlay._stations[0] or not overlay._stations[1]:
			continue
		traced += 1
		var info = overlay._cases[step]
		if not info.notes or info.kind not in ["Drop","Label differs"]:
			continue
		var bounds := Rect2(doc.paths[step-1].points[0], Vector2.ZERO)
		for side in 2:
			for key in overlay._routes[side]:
				for p in doc.paths[key-1].points:
					bounds = bounds.expand(p)
		var width := maxf(bounds.size.y, bounds.size.x * 0.8)
		if width < 65 or width > 420:
			continue
		var path = doc.paths[step-1]
		var merit: float = path.points[0].distance_to(path.points[-1]) / width
		if merit > score and overlay._stations[0].size() >= 2 and overlay._stations[1].size() >= 2:
			best = step
			score = merit
			box = bounds
	print("Traced both sides ",traced," in ",(Time.get_ticks_usec()-start)*0.001," ms. Example ",best)
	assert(best > 0 and traced > 150)
	editor.camera.focus = Vector3(box.get_center().x,0,box.get_center().y)*0.1
	editor.camera.size = maxf(box.size.y,box.size.x * 0.8)*0.13
	editor.camera._update_pose()
	await process_frame
	var curve = doc.paths[best-1]._curve(editor.world._tolerance)
	var point: Vector2 = (curve[0]+curve[1])*0.5
	var event := InputEventMouseMotion.new()
	event.position = editor.camera.unproject_position(Vector3(point.x,0,point.y)*0.1)
	editor.get_node("%Plan").get_parent().gui_input.emit(event)
	await process_frame
	await process_frame
	print(panel.get_node("Report").text)
	assert(overlay._step == best and overlay._levels._graph == graph)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("user://"+name+"-inspection.png")
	assert(doc.heights == heights and editor.Writer._encode(doc) == xml)
	if DisplayServer.get_name() == "headless":
		editor._draw_click(Vector2(40, 10), -1, false, false)
		editor._draw_click(Vector2(50, 10), -1, true, false)
		await process_frame
		await process_frame
		assert(overlay._levels._graph != graph)
		editor._back()
		await process_frame
		await process_frame
		assert(editor.Writer._encode(doc) == xml and overlay._cases.has(best))
	tabs.current_tab = 0
	await process_frame
	await process_frame
	assert(not overlay.visible and not overlay._levels)
	print("Pitch inspection passed")
	quit()
