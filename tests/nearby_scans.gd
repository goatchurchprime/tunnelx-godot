extends SceneTree

# Run with fishfacerazor3.xml and wallet 2007#40 on disk.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	editor.get_node("%Panels").current_tab = 1
	await process_frame
	var panel = editor.get_node("%img")
	var fs = editor.get_node("%TunnelXFilesystem")
	assert(panel._frames.size() == 96)
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	var layer = view._layers[0]
	var camera = window.get_node("%Camera")
	var before: int = fs._events.size()
	var palette = window.get_node("%BySubset")
	var overlay = window.get_node("%Overlay")
	assert(palette.button_pressed and editor.get_node("%sketches")._by_subset)
	window._centre = layer.position + layer._stations["1623.204.deepsouth.crouching.2"]
	camera.size = 100
	window._pose()
	for subset in [true, false, true]:
		palette.button_pressed = subset
		overlay._project()
		var station: Dictionary = overlay._cells.values()[0][0]
		var level: float = (station.point.y - view._low) / view._span
		var expected: Color = layer._station_colours[station.name] if subset else overlay._RAMP.gradient.sample(level)
		assert(station.colour.is_equal_approx(expected))
	window.get_node("%Areas").button_pressed = false
	assert(not layer.get_node("Paths").visible and not layer.get_node("Areas").visible)
	assert(layer.get_node("Centreline").visible and not view.get_node("Labels").visible)
	var start := Time.get_ticks_usec()
	window.get_node("%Nearby").button_pressed = true
	print("Index in us ", Time.get_ticks_usec() - start, " linked ", layer._sheets.size(), " stations ", layer._coverage.size())
	assert(layer._sheets.size() == 50)
	var peak := ""
	var count := 0
	var histogram := {}
	for name in layer._stations:
		var n: int = layer._nearby_scans(layer._stations[name]).size()
		histogram[n] = histogram.get(n, 0) + 1
		if n > count:
			count = n
			peak = name
	print("All stations at 30m ", histogram, " peak ", peak)
	var anchor := "1623.204.deepsouth.crouching.2"
	for name in [peak, anchor]:
		window._centre = layer.position + layer._stations[name]
		camera.size = 185.0 if name == peak else 115.0
		window._pose()
		for i in 4:
			await process_frame
		print(name, " candidates ", window._candidates.size())
		assert(layer.get_node("ScanOutlines").get_child_count() == window._candidates.size())
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var file := "user://nearby-%s.png" % ("peak" if name == peak else "anchor")
			window.get_texture().get_image().save_png(file)
			print(ProjectSettings.globalize_path(file))
	window.get_node("%Stations").button_pressed = true
	window.get_node("%Overlay")._station(camera.unproject_position(layer.position + layer._stations[anchor]))
	assert(window.get_node("%Overlay")._picks.size() == 1)
	window._centre = layer.position + layer._stations[peak]
	window._update_nearby()
	assert(window._candidates.size() == 2)
	window._centre = layer.position + layer._stations[anchor]
	window.get_node("%Stations").button_pressed = false
	var candidate = window._candidates.filter(func(c): return c.label.contains("2007#40/plan2.JPG"))[0]
	var at: Vector3 = (candidate.lines[0] + candidate.lines[1]) / 2.0 + layer.position
	window._hover_sheet(camera.unproject_position(at))
	assert(window._candidates[window.get_node("%Sheet").selected] == candidate)
	assert(fs._events.size() == before and not panel._loaded)
	window.get_node("%ShowScan").pressed.emit()
	await process_frame
	await process_frame
	assert(panel._loaded and panel._file.ends_with("plan2.JPG"))
	var toggle = window.get_node("%ShowScan")
	var clear = window.get_node("%HideAllScans")
	var sheet = window.get_node("%Sheet")
	var first: int = panel._active._path_id
	assert(toggle.text == "Hide scan" and not clear.disabled and sheet.item_count == 2)
	toggle.pressed.emit()
	await process_frame
	await process_frame
	assert(toggle.text == "Show scan" and not panel._rows[first].is_checked(0))
	assert(not panel._page.visible and layer.get_node("Scans").get_child_count() == 0)
	toggle.pressed.emit()
	var second_index: int = 1 - sheet.selected
	sheet.select(second_index)
	sheet.item_selected.emit(second_index)
	assert(toggle.text == "Show scan")
	toggle.pressed.emit()
	var second: int = panel._active._path_id
	assert(first != second and toggle.text == "Hide scan")
	var events: int = fs._events.size()
	window._centre = layer.position + layer._stations[peak]
	window._pose()
	for i in 4:
		await process_frame
	assert(sheet.item_count == count + 2)
	assert(window._candidates[sheet.selected].id == second and toggle.text == "Hide scan")
	assert(layer.get_node("Scans").get_child_count() == 2)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		window.get_texture().get_image().save_png("user://loaded-away.png")
	toggle.pressed.emit()
	await process_frame
	await process_frame
	assert(sheet.item_count == count + 1 and panel._rows[first].is_checked(0))
	assert(not panel._rows[second].is_checked(0))
	assert(layer.get_node("Scans").get_child_count() == 1)
	assert(fs._events.size() == events)
	window.get_node("%Nearby").button_pressed = false
	assert(sheet.item_count == 1 and window.get_node("%ScanBar").visible)
	assert(toggle.text == "Hide scan")
	clear.pressed.emit()
	await process_frame
	await process_frame
	assert(not window.get_node("%ScanBar").visible)
	assert(not panel._rows[first].is_checked(0) and layer.get_node("Scans").get_child_count() == 0)
	assert(fs._events.size() == events)
	print("Two distant sheets retained, individual hide and hide all passed")
	window._centre = layer.position + layer._stations[anchor]
	window.get_node("%Nearby").button_pressed = true
	toggle.pressed.emit()
	await process_frame
	await process_frame
	window.get_node("%Nearby").button_pressed = false
	window.get_node("%Areas").button_pressed = true
	assert(layer.get_node("Paths").visible and layer.get_node("Areas").visible)
	assert(not layer.get_node("ScanOutlines").get_child_count())
	assert(layer.get_node("Scans").get_child_count() == 1)
	editor.camera.focus.x = layer._stations[anchor].x
	editor.camera.focus.z = layer._stations[anchor].z
	editor.camera.size = 65
	editor.camera._update_pose()
	panel.get_node("InView").button_pressed = true
	await process_frame
	await process_frame
	var shown := 0
	for row in panel._rows.values():
		if row.visible:
			shown += 1
	print("Plan rows in view ", shown)
	assert(shown > 0 and shown < 96)
	assert(panel._rows[panel._active._path_id].visible)
	panel.get_node("InView").button_pressed = false
	assert(panel._rows.values().all(func(row): return row.visible))
	editor._select_image(panel._frames.keys()[1] if panel._active == panel._frames.keys()[0] else panel._frames.keys()[0])
	await process_frame
	await process_frame
	assert(sheet.item_count == 2)
	clear.pressed.emit()
	await process_frame
	await process_frame
	assert(not panel._page.visible and panel._others.is_empty())
	assert(not panel._rows[first].is_checked(0) and not panel._rows[second].is_checked(0))
	assert(layer.get_node("Scans").get_child_count() == 0)
	print("Nearby scans passed")
	quit()
