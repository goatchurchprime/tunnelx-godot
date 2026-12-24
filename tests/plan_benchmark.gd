# Run with --disable-vsync --script tests/plan_benchmark.gd -- DRAWING.xml
# Edits are in memory only. Use an isolated Godot user profile.
extends "progressive.gd"

func _sample(name: String) -> void:
	var plan = editor.get_node("%Plan")
	for i in 12:
		await process_frame
	var frames := []
	var start := Time.get_ticks_usec()
	for i in 45:
		await process_frame
		var end := Time.get_ticks_usec()
		frames.append((end-start)/1000.0)
		start = end
	frames.sort()
	print(name, " median/p95 ms ", frames[22], " ", frames[42], " calls ", plan.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME), " objects ", plan.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_OBJECTS_IN_FRAME))

func _measure(label: String, action: Callable) -> void:
	var w = editor.world
	var nodes = editor.get_node("%PlanNodes")
	var before := Vector4i(w._writes, w._uploads, w._fills, nodes._reranked)
	var t := Time.get_ticks_usec()
	action.call()
	print(label, " ms ", (Time.get_ticks_usec()-t)/1000.0, " paths/uploads/fills/ranks ", Vector4i(w._writes, w._uploads, w._fills, nodes._reranked)-before)

func _run() -> void:
	var t := Time.get_ticks_usec()
	editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	var doc = editor.document
	var w = editor.world
	assert(w._lines.size() + w._legs.size() == doc.paths.size() and w._faces.size() == doc._areas.size())
	print("stroke groups ", w._parts.size(), " fill groups ", w._fill_keys.size())
	print("ready ms ", (Time.get_ticks_usec()-t)/1000.0, " nodes ",get_node_count(), " faces ", doc._areas.size(), " camera ", editor.camera.size)
	await _sample("overview")
	var id := doc.paths[0].start as int
	for leg in doc.paths:
		if leg.tail == "1623.290.claw_crane.3":
			id = leg.start
			break
	var a: Vector2 = doc.positions[id]
	editor.camera.focus = Vector3(a.x, doc.heights.get(id, 0), a.y)*0.1
	editor.camera.size = 50
	editor.camera._update_pose()
	await _sample("50m")
	print("memory ", OS.get_static_memory_usage(), " video ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))
	var labels = editor.get_node("%PlanLabels")
	var symbols = editor.get_node("%PlanSymbols")
	var n: int = doc.paths.size()
	var note = labels._items.get(9545)
	var symbol = symbols._items.get(10508)
	var b := a + Vector2(20, 0)
	var c := a + Vector2(20, 20)
	editor._change_style(1)
	_measure("append",func(): _line(a,id,b,-1))
	_measure("append",func(): _line(b,doc.paths[-1].finish,c,-1))
	_measure("close",func(): _line(c,doc.paths[-1].finish,a,id))
	for i in 5:
		_measure("move",func(): _move(n,a+Vector2(10,-6-i)))
		await process_frame
	_measure("spline",func(): editor.get_node("%Spline").button_pressed = not doc.paths[n].splined)
	_measure("delete",editor._delete_selected)
	_measure("undo",editor._back)
	_measure("redo",editor._redo)
	# Select a surviving path and a survey leg across the index shift.
	for i in n:
		if doc.paths[i].style == "wall" and editor._deletable(doc.paths[i]):
			var survivor = doc.paths[-1]
			var mesh = w._lines[survivor._path_id].mesh
			var survey = w.get_node("Centreline").mesh
			editor._selected.assign([i])
			editor._publish_selection()
			_measure("delete earlier wall %d" % i, editor._delete_selected)
			assert(w._lines[survivor._path_id].mesh == mesh)
			assert(survivor._index == doc.paths.size()-1)
			assert(w.get_node("Centreline").mesh == survey)
			if note and symbol:
				assert(is_same(labels._items[9544], note))
				assert(is_same(symbols._items[10507], symbol))
			_check_marks([0, i, survivor._index])
			_check_marks([])
			_measure("restore earlier wall", editor._back)
			if note and symbol:
				assert(is_same(labels._items[9545], note))
				assert(is_same(symbols._items[10508], symbol))
			_check_marks([0, i, i+1])
			break
	assert(w._lines.size() + w._legs.size() == doc.paths.size() and w._faces.size() == doc._areas.size())
	var used := {}
	for path in doc.paths:
		var slot: int = w._slots[path._path_id]
		assert(not used.has(slot))
		used[slot] = true
	preload("plan_check.gd")._check(editor)
	print("survey builds ", w._survey_writes)
	print("done")
	quit()

func _check_marks(indices: Array) -> void:
	editor._selected.assign(indices)
	editor._publish_selection()
	var w = editor.world
	for path in editor.document.paths:
		var slot: int = w._slots[path._path_id]
		assert((w._marks.get_pixel(slot % 256, slot >> 8).r > 0.5) == (path._index in indices))
