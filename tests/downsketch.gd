extends SceneTree

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Downsketch = preload("../addons/tunnelx/editing/downsketch.gd")

func _initialize() -> void:
	call_deferred("_run")

func _stroke(doc: Sketch, a: int, b: int, style := "centreline") -> Sketch.OnePath:
	var p := doc._new_path()
	p.start = a
	p.finish = b
	p.points = PackedVector2Array([doc.positions[a], doc.positions[b]])
	p.style = style
	if style == "centreline":
		p.tail = "cave." + str(a)
		p.head = "cave." + str(b)
		doc.surveyed[a] = 0.0
		doc.surveyed[b] = 0.0
	doc._append_path(p)
	return p

func _run() -> void:
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var detail := Sketch.new()
	detail.positions = {0:Vector2.ZERO, 1:Vector2(10, 0), 2:Vector2(20, 0),
		3:Vector2(0, 5), 4:Vector2(10, 5), 5:Vector2(8, 8), 6:Vector2(9, 9)}
	_stroke(detail, 0, 1)._subsets = PackedStringArray(["source"])
	var cut := _stroke(detail, 1, 2)
	_stroke(detail, 0, 3, "connective")
	var wall := _stroke(detail, 3, 4, "wall")
	wall.points.insert(1, Vector2(5, 5))
	_stroke(detail, 4, 1, "connective")
	var text := _stroke(detail, 3, 4, "connective")
	text._label = {"style":"default", "text":"note", "x":0.0, "y":0.0, "box":false, "arrow":false}
	_stroke(detail, 5, 6, "connective")._label = {"style":"survey", "text":"omit", "x":-1.0, "y":-1.0, "box":false, "arrow":false}
	scene._start_document(detail, "Detail")
	var source = scene.get_node("%sketches")._editing
	scene._selected.assign([1])
	scene._publish_selection()
	scene.get_node("%subs")._items["_CentrelineCut_"].select(0)
	scene._subset_selection()
	scene._change_membership(true)
	assert("_CentrelineCut_" in cut._subsets)
	# A wall still touches a station on an obsolete, excluded shot.
	_stroke(detail, 4, 6)
	detail.surveyed[4] = 460.0
	var before := Writer._encode(detail)
	var master := Sketch.new()
	master.positions = {0:Vector2(50, 10), 1:Vector2(65, 10), 2:Vector2(75, 10),
		3:Vector2(90, 10), 4:Vector2(55, 20), 5:Vector2.ZERO, 6:Vector2.ONE}
	_stroke(master, 1, 0)._subsets = PackedStringArray(["master"])
	_stroke(master, 1, 2)
	_stroke(master, 2, 3)
	_stroke(master, 0, 4)
	_stroke(master, 5, 6, "connective")._label = {"style":"survey", "text":"keep", "x":-1.0, "y":-1.0, "box":false, "arrow":false}
	scene._start_document(master, "Master")
	var menu: PopupMenu = scene.get_node("%Import").get_popup()
	menu.id_pressed.emit(11)
	assert(master.paths.size() == 5 and scene._history._target(false) < 0)
	source.select(0)
	menu.id_pressed.emit(6)
	assert(scene._selected == [2] and scene.get_node("%Delete").disabled)
	scene._action(6)
	scene._delete_selected()
	assert(master.paths.size() == 4 and master.paths[3]._label.text == "keep")
	var trimmed := Writer._encode(master)
	menu.id_pressed.emit(7)
	var preview = scene.get_node("%Downsketch")
	assert(preview._lines.size() > 0 and Writer._encode(master) == trimmed)
	await process_frame
	var hover := InputEventMouseMotion.new()
	hover.relative = Vector2(5, 1)
	scene._inspect(hover)
	await process_frame
	assert(not preview._lines.is_empty())
	menu.id_pressed.emit(6)
	assert(not preview._lines.is_empty())
	scene.camera.focus.x += 1
	scene.camera._update_pose()
	await process_frame
	await process_frame
	assert(preview._lines.is_empty())
	menu.id_pressed.emit(7)
	assert(not preview._lines.is_empty())
	menu.id_pressed.emit(11)
	assert(preview._lines.is_empty())
	assert(master.paths.size() == 8 and master.paths[0]._subsets == PackedStringArray(["source"]))
	assert(master.paths[4].start == 0 and master.paths[6].finish == 1)
	assert(master.paths[4].finish == master.paths[5].start)
	assert(master.paths[5].start != master.paths[5].finish and master.positions.size() == 8)
	assert(master.paths[5].finish == master.paths[6].start)
	assert(not master.surveyed.has(master.paths[5].finish))
	assert(master.heights[master.paths[5].finish] == 0.0)
	# Both legs influence the wall. The adjacent leg pulls its first point slightly east.
	assert(absf(master.paths[5].points[0].x - 50.00245) < 0.0001 and master.paths[5].points[0].y == 15)
	assert(master.paths[5].points[-1].is_equal_approx(Vector2(65,15)))
	assert(master.paths[5].points[1].x > 55 and master.paths[5].points[1].x < 60)
	assert(master.paths[7]._label.text == "note" and Writer._encode(detail) == before)
	scene._back()
	assert(Writer._encode(master) == trimmed)
	scene._redo()
	var name := "user://downsketch-test.xml"
	scene._save_copy(name)
	var back := Reader.new().read(name)
	assert(back.positions == master.positions and back.paths[7]._label.text == "note")
	assert(back.paths[1]._subsets == cut._subsets)
	scene._back()
	scene._back()
	# Disable all three defaults. Keep the master tags and bring in the
	# unmatched shot with its measured heights, leaving matched legs unique.
	scene._back()
	for id in [8, 9, 10]:
		menu.id_pressed.emit(id)
	menu.id_pressed.emit(11)
	assert(master.paths.size() == 9 and master.paths[0]._subsets == PackedStringArray(["master"]))
	assert(master.paths[-1].style == "centreline" and master.paths[-1].start == master.paths[5].finish)
	assert(master.surveyed[master.paths[-1].start] == 460.0)
	scene._back()
	var missing := Downsketch.new()
	cut.head = "elsewhere"
	detail.positions[2] = Vector2(1000, 1000)
	assert(missing._match(master, detail))
	assert(missing._outside().is_empty() and not missing._error.is_empty())
	var avg := missing._average()
	assert((avg * detail.positions[0]).is_equal_approx(master.positions[0]))
	assert((avg * detail.positions[1]).is_equal_approx(master.positions[1]))
	_check_joins(scene, menu)
	print("Downsketch joins, cut selection, preview, warp, subset copy, undo and reload passed")
	quit()

func _check_joins(scene, menu: PopupMenu) -> void:
	var upper := Sketch.new()
	var lower := Sketch.new()
	for i in 7:
		upper.positions[i] = Vector2(i * 10, 0)
		lower.positions[i] = Vector2(i * 10, 5)
	_stroke(upper, 1, 0)
	_stroke(upper, 1, 2)
	_stroke(upper, 2, 3)
	_stroke(upper, 1, 4) # Both legs touching station 1 should be selected.
	_stroke(upper, 3, 5, "wall")
	_stroke(upper, 3, 6)._elevation_centreline = true
	_stroke(lower, 3, 5, "wall") # Lower path indices differ from the master.
	_stroke(lower, 0, 1)._subsets = PackedStringArray(["_CentrelineCut_"])
	_stroke(lower, 1, 2)
	_stroke(lower, 2, 3)
	scene._start_document(upper, "Upper")
	var row: TreeItem = scene.get_node("%sketches")._editing
	scene._start_document(lower, "Lower")
	row.select(0)
	var preview = scene.get_node("%Downsketch")
	var before := Writer._encode(lower)
	assert(menu.get_item_text(menu.get_item_index(12)) == "Find Centreline Joins")
	for order in [[7, 12], [12, 7]]:
		preview._clear()
		scene._clear_selection()
		for id in order:
			menu.id_pressed.emit(id)
		assert(scene.document == lower and scene._selected == [1, 2])
		assert(preview._lines.size() == 12)
		assert(Writer._encode(lower) == before)
	# Old sketches often omit the master's survey prefix. Preview still
	# draws the upper sketch, transformed back into the lower sketch's view.
	for p in upper.paths:
		if p.style == "centreline":
			p.tail = "1623." + p.tail
			p.head = "1623." + p.head
	menu.id_pressed.emit(12)
	menu.id_pressed.emit(7)
	assert(scene._selected == [1, 2] and preview._lines.size() == 12)
	var pixels: Vector2 = preview.get_viewport_rect().size / preview._view.size
	var expected: Vector2 = (lower.positions[1] - preview._view.position) * pixels
	assert(preview._lines[0].is_equal_approx(expected))
	assert(Writer._encode(lower) == before)
