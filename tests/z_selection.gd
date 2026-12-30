extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _meshes(world) -> Array:
	var ids := [world._uploads, world._survey_writes, world._fills, world._writes]
	for layer in world.find_children("*", "MeshInstance3D", true, false):
		if layer.mesh:
			ids.append(layer.mesh.get_rid())
	return ids

func _stats(label: String, times: Array) -> void:
	times.sort()
	print(label, " median %.3f ms, p95 %.3f ms" % [times[times.size()/2] / 1000.0, times[int(times.size()*0.95)] / 1000.0])

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	for i in 5:
		await process_frame
	var doc = editor.document
	var panel = editor.get_node("%Z")
	var popup = editor.get_node("%Display").get_popup()
	var plan = editor.get_node("%Plan")
	var before := _meshes(editor.world)
	var xml: PackedByteArray = editor.Writer._encode(doc)
	var path = doc.paths[0]
	editor._selected.assign([0])
	editor._publish_selection()
	assert(popup.get_item_index(13) == -1)
	editor.get_node("%Panels").current_tab = panel.get_index()
	panel.get_node("Enabled").button_pressed = true
	assert(panel.visible and panel._enabled)
	assert(editor.get_node("%ZRange").visible)
	var limits: Vector2 = panel._limits
	print("Selection ",limits," offsets ",doc.offset, " plan ",plan.size)
	panel.get_node("Actions/Widen").pressed.emit()
	panel.get_node("Actions/Narrow").pressed.emit()
	assert(panel._limits.is_equal_approx(limits))
	panel.get_node("Actions/Up").pressed.emit()
	assert(panel._limits.is_equal_approx(limits + Vector2(50, 50)))
	panel.get_node("Actions/Down").pressed.emit()
	assert(panel._limits.is_equal_approx(limits))
	if doc.paths.size() == 5:
		assert(limits == Vector2(0, 100))
		panel._set_band(Vector2(25, 75))
		assert(not panel._node(0) and not panel._node(1))
		assert(panel._node(4) and panel._path(doc.paths[4]))
		assert(panel._span(path) == Vector2(0.25, 0.75))
		var clipped: PackedVector2Array = panel._clip(path, PackedVector2Array([Vector2.ZERO, Vector2(1,0), Vector2(10,0)]))
		assert(clipped == PackedVector2Array([Vector2(2.5,0),Vector2(7.5,0)]))
		var nodes = editor.get_node("%PlanNodes")
		var pixel: Vector2 = editor.camera.unproject_position(Vector3.ZERO)
		nodes._press(pixel)
		assert(nodes._active == -1)
		panel._set_band(Vector2(90, 110))
		nodes._press(pixel)
		assert(nodes._active == 1 and nodes._shown_rank(1) == 0)
		nodes._reset()
		panel._set_band(Vector2(25, 45))
		var wall = doc.paths[2]
		var curve: PackedVector2Array = wall._curve(editor.world._tolerance)
		var part: PackedVector2Array = panel._clip(wall, curve)
		var shown := part[0].lerp(part[1], 0.5)
		var hidden := curve[0].lerp(curve[1], 0.5)
		var inside: Vector2 = editor.camera.unproject_position(Vector3(shown.x, 0, shown.y) * 0.1)
		var outside: Vector2 = editor.camera.unproject_position(Vector3(hidden.x, 0, hidden.y) * 0.1)
		editor._pick_path(outside, false)
		assert(2 not in editor._selected)
		editor._pick_path(inside, false)
		assert(2 in editor._selected)
		editor._press_split(outside)
		assert(not editor._split_hit)
		editor._press_split(inside)
		assert(editor._split_hit)
		editor._cancel_split()
		var sample = editor.get_node("%Coordinates")._sample(doc, shown)
		assert(sample[0] == "Path" and sample[1] >= 25 and sample[1] <= 45)
		print("Clipped picking, split, cursor and overlapping station selection passed")
	else:
		var heights: Array = doc.heights.values()
		heights.sort()
		var mid: float = heights[heights.size()/2]
		panel._cursor = mid
		panel.get_node("Actions/Cursor").pressed.emit()
		assert(is_equal_approx((panel._limits.x + panel._limits.y)/2, mid))
		panel._set_band(Vector2(mid - 50, mid + 50))
		print("Fishface ",doc.paths.size()," paths ",doc._areas.size()," faces ",before.size()-4," meshes. Midpoint ",mid)
		await _sweep(panel, plan)
		assert(before == _meshes(editor.world))
		for leg in doc.paths:
			if leg.tail != "1623.290.claw_crane.3":
				continue
			var point: Vector2 = doc.positions[leg.start]
			mid = doc.heights[leg.start]
			editor.camera.focus = Vector3(point.x, mid, point.y) * 0.1
			editor.camera.size = 50
			editor.camera._update_pose()
			panel._set_band(Vector2(mid - 50, mid + 50))
			await create_timer(0.5).timeout
			await process_frame
			before = _meshes(editor.world)
			print("50 m view at ",leg.tail)
			await _sweep(panel, plan)
			break
	assert(before == _meshes(editor.world))
	panel.get_node("Enabled").button_pressed = false
	assert(not panel._enabled and not editor.get_node("%ZRange").visible)
	assert(xml == editor.Writer._encode(doc))
	print("Z selection passed, no mesh changes or XML changes")
	_stacked(editor, panel)
	quit()

func _sweep(panel, plan) -> void:
	var frames := []
	var moves := []
	var idle := []
	var graphics := DisplayServer.get_name() != "headless"
	var pictures := []
	for i in 60:
		var start := Time.get_ticks_usec()
		if i >= 12:
			panel._move(1 if i % 12 < 6 else -1)
			moves.append(Time.get_ticks_usec() - start)
		if graphics:
			await RenderingServer.frame_post_draw
		else:
			await process_frame
		if i >= 12:
			frames.append(Time.get_ticks_usec() - start)
		elif i > 1:
			idle.append(Time.get_ticks_usec() - start)
		if graphics and i in [11,17,23]:
			var image: Image = plan.get_texture().get_image()
			pictures.append(image.get_data())
			if i == 11:
				root.get_texture().get_image().save_png("user://z-%d.png" % panel.owner.camera.size)
				print(ProjectSettings.globalize_path("user://z-%d.png" % panel.owner.camera.size))
	if graphics:
		assert(pictures[0] != pictures[1] and pictures[0] == pictures[2])
	_stats("Interval update",moves)
	_stats("Stationary frame",idle)
	_stats("Moving frame",frames)
	print("Renderer ", DisplayServer.get_name())

func _stacked(editor, panel) -> void:
	var original = editor.get_node("%sketches")._editing
	panel._set_band(Vector2(12, 34))
	var doc := preload("../addons/tunnelx/document/sketch.gd").new()
	for layer in 2:
		var corners := [Vector2.ZERO, Vector2(0, 20), Vector2(20, 20), Vector2(20, 0)]
		for i in 4:
			var path := doc._new_path()
			path.style = "wall"
			path.start = layer * 4 + i
			path.finish = layer * 4 + (i + 1) % 4
			doc.positions[path.start] = corners[i]
			doc.surveyed[path.start] = float(layer * 100)
			path.points = PackedVector2Array([corners[i], corners[(i + 1) % 4]])
			doc._append_path(path)
	editor._start_document(doc, "Two levels")
	assert(not panel._enabled and doc._areas.size() == 2)
	editor._fit()
	var centre: Vector2 = editor.camera.unproject_position(Vector3(1, 0, 1))
	for level in [0, 100]:
		panel._set_band(Vector2(level - 5, level + 5))
		for i in 2:
			editor._pick_area(centre)
			assert(editor._selected_area >= 0 and doc._areas[editor._selected_area].z == level)
	editor._select_style(1)
	editor._draw_click(doc.positions[4], 4, false, false)
	editor._draw_click(doc.positions[6], 6, true, false)
	assert(doc._areas.size() == 3 and panel._enabled)
	editor._back()
	assert(doc._areas.size() == 2 and panel._enabled)
	editor._switch_sketch(original)
	assert(panel._enabled and panel._limits == Vector2(12, 34))
	print("Stacked area selection, drawing, undo and per-sketch limits passed")
