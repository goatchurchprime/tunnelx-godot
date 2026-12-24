extends SceneTree

const Check = preload("spatial_check.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")
var editor
var views := []
var notices := 0

func _initialize() -> void:
	call_deferred("_run")

func _line(a, n, b, m):
	editor._draw_click(a, n, false, false)
	editor._draw_click(b, m, true, false)
	return editor.document.paths[-1]

func _move(index: int, knot: Vector2) -> void:
	var doc = editor.document
	var edit := Edit.new()
	var path := Edit._copy(doc, doc.paths[index])
	path.points = PackedVector2Array([path.points[0], knot, path.points[-1]])
	edit._replace(doc, index, path)
	edit._result.append(index)
	editor._commit_topology("Move wall point", edit)

func _counts(layer) -> Vector4i:
	return Vector4i(layer._path_updates, layer._face_builds, layer._paths._writes, layer._surfaces._writes)

func _measure(label: String, action: Callable) -> void:
	var before := _counts(views[0]._layers[0])
	var start := Time.get_ticks_usec()
	action.call()
	var edited := Time.get_ticks_usec()
	for view in views:
		view._process(0.016)
		assert(view._builds == 1)
		assert(not view._layers[0]._faces)
	var end := Time.get_ticks_usec()
	print(label, " editor ms ", (edited-start)/1000.0, " both views ms ", (end-edited)/1000.0,
			" paths/faces/line groups/area groups per view ", _counts(views[0]._layers[0])-before)

func _run() -> void:
	editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var id := -1
	for leg in doc.paths:
		if leg.tail == "1623.290.claw_crane.3":
			id = leg.start
			break
	assert(id >= 0, "Pass fishfacerazor3.xml after --")
	var start := Time.get_ticks_usec()
	views = [Check._attach(editor), Check._attach(editor)]
	print("Initial pair ms ", (Time.get_ticks_usec()-start)/1000.0)
	views[1].position = Vector3(20, 0, 15)
	var layer = views[0]._layers[0]
	var distant = layer.get_node("Paths").mesh
	var material = layer.get_node("Areas").material_override.duplicate()
	layer.get_node("Areas").material_override = material
	doc.geometry_committed.connect(func(_paths, _removed, _changed, _origin): notices += 1)
	var a: Vector2 = doc.positions[id]
	var b := a + Vector2(20, 0)
	var c := a + Vector2(20, 20)
	var d := a + Vector2(0, 20)
	var n: int = doc.paths.size()
	var f: int = doc._areas.size()
	editor._change_style(1)
	var p = _line(a, id, b, -1)
	var q = _line(c, -1, d, -1)
	await process_frame
	await process_frame
	assert(notices == 2)
	for view in views:
		var l = view._layers[0]
		assert(is_equal_approx(l._paths._by_id[q._path_id].parts[q._path_id].points[0].y, l._floor_z * 0.1))
		assert(is_equal_approx(l._paths._by_id[p._path_id].parts[p._path_id].points[0].y, doc.heights[id]*0.1))
	_measure("Bridge", func(): _line(b, p.finish, c, q.start))
	for view in views:
		var l = view._layers[0]
		assert(is_equal_approx(l._paths._by_id[q._path_id].parts[q._path_id].points[0].y, doc.heights[q.start]*0.1))
	_measure("Close", func(): _line(d, q.finish, a, id))
	assert(doc._areas.size() == f+1)
	var knot := a + Vector2(10,-8)
	_measure("Move", func(): _move(n, knot))
	for view in views:
		Check._check(view)
	_measure("Burst", func():
		for i in 5:
			_move(n, knot + Vector2(0, i+1)))
	# Include normal engine processing and frame scheduling in a separate sample.
	await process_frame
	var frame_start := Time.get_ticks_usec()
	_move(n, knot + Vector2(0, 6))
	var committed := Time.get_ticks_usec()
	await process_frame
	var complete := Time.get_ticks_usec()
	for view in views:
		assert(not view._layers[0]._pending and not view._layers[0]._faces)
	print("Live wall frame ms ", (complete-frame_start)/1000.0,
			" from commit to next frame ms ", (complete-committed)/1000.0)
	_measure("Spline", func(): editor.get_node("%Spline").button_pressed = not doc.paths[n].splined)
	var edit := Edit.new()
	edit._split(doc, n, {"point": doc.paths[n].points[1], "left": 1, "right": 2}, doc._reserve_nodes())
	_measure("Split", func(): editor._commit_topology("Split", edit))
	var join := Edit.new()
	var pair: Array[int] = [n, n+4]
	assert(join._fuse(doc, pair, -1, false).is_empty())
	_measure("Fuse", func(): editor._commit_topology("Fuse", join))
	editor._selected.assign([n])
	editor._publish_selection()
	_measure("Delete", editor._delete_selected)
	_measure("Undo", editor._back)
	_measure("Redo", editor._redo)
	_measure("Undo again", editor._back)
	for view in views:
		Check._check(view)
		view._surface_budget_us = 0
	_line(a, id, c, q.start)
	for view in views:
		view._process(0.016)
		assert(view._layers[0]._faces)
	editor._back()
	await process_frame
	await process_frame
	for view in views:
		Check._check(view)
		assert(view._range_scans == 1)
	assert(views[1].position == Vector3(20, 0, 15))
	assert(layer.get_node("Paths").mesh == distant)
	for group in layer.get_node("Areas").get_children():
		assert(group.material_override == material)
	while editor._history._target(false) >= 0:
		editor._back()
	await process_frame
	await process_frame
	assert(doc.paths.size() == n and doc._areas.size() == f)
	for view in views:
		Check._check(view)
	var source = layer._source
	start = Time.get_ticks_usec()
	for view in views:
		view._rebuild([source], null)
	print("Full refresh pair ms ", (Time.get_ticks_usec()-start)/1000.0)
	# Close with unconsumed face work, before the next frame.
	for view in views:
		view._surface_budget_us = 0
	_line(a, id, b, -1)
	var last = doc.paths[-1]
	_line(b, last.finish, c, -1)
	_line(c, doc.paths[-1].finish, a, id)
	assert(views[0]._layers[0]._faces)
	var parent = source.get_parent()
	parent.remove_child(source)
	await process_frame
	await process_frame
	for view in views:
		assert(view._layers.is_empty())
	parent.add_child(source)
	print("Two-view Fishface checks passed")
	quit()
