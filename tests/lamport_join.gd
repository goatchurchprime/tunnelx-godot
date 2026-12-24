extends "lamport.gd"

func _run() -> void:
	for first in [1, 2]:
		await _exercise(first)
		scene.queue_free()
		await process_frame
	print("Both join orders and multiple Lamport drawings passed")
	quit()

func _select(i: int, route) -> void:
	var editor = scene._editors[i]
	var sketches = editor.get_node("%sketches")
	for row in sketches._list.get_root().get_children():
		if row.get_metadata(0).doc == route.peers[i]._doc:
			editor._switch_sketch(row)
			return
	assert(false, "Missing sketch row")

func _exercise(first: int) -> void:
	var last := 3 - first
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	var a = scene._editors[0]
	var b = scene._editors[first]
	var c = scene._editors[last]
	var original = scene._routes[0]
	assert(scene._joined == [true, false, false])
	var n: int = a.document.paths.size()
	var path := _draw(a, Vector2(11, 33), Vector2(69, 93))
	scene._tick()
	_reflect(a, n)
	scene._forms[first].get_node("Buttons/Connect").pressed.emit()
	assert(scene._joined[first] and not scene._joined[last])
	assert(original.peers[first]._timeline.size() == 2)
	assert(a.document != b.document and Writer._encode(a.document) == Writer._encode(b.document))

	# Both edits are in flight, so neither author yet has the complete log.
	_reflect(a, n)
	b._selected.assign([n])
	b._delete_selected()
	scene._tick()
	assert(original.peers[0]._timeline.size() == 3 and original.peers[first]._timeline.size() == 3)
	var hold = scene._panels[first].get_node("Controls/Hold")
	hold.button_pressed = true
	var private_edit := _draw(b, Vector2(91, 32), Vector2(110, 68))
	# Open a different XML from the non-starting participant before the last join.
	b._request_file("res://tests/relative_z.xml")
	await process_frame
	await process_frame
	assert(scene._routes.size() == 2)
	var other = scene._routes[1]
	assert(scene._peers[first] == other.peers[first] and scene._peers[0] == other.peers[0])
	_draw(a, Vector2(12, 11), Vector2(16, 13))
	scene._tick()
	var form = scene._forms[last]
	var field: LineEdit = form.get_node("Path")
	assert(form.get_node("Sketch").item_count == 2)
	# A wrong second base must not consume the first base's queued edits.
	field.text = original.source
	field.text_changed.emit(field.text)
	form.get_node("Buttons/Connect").pressed.emit()
	assert(not scene._joined[last] and not original.peers[last] and not other.peers[last])
	assert("different starting XML" in form.get_node("Info").text)
	form.get_node("Buttons/Original").pressed.emit()
	form.get_node("Buttons/Connect").pressed.emit()
	assert(scene._joined[last] and scene._peers[last] == other.peers[last])
	assert(original.peers[last]._timeline.size() == 4)
	assert(original.peers[last]._timeline.back().reason == "Path changed")
	assert(original.peers[last]._doc._paths_by_id.has(path._path_id))
	assert(not original.peers[last]._doc._paths_by_id.has(private_edit._path_id))
	_drain()
	assert(other.peers[last]._timeline.size() == 1)
	hold.button_pressed = false
	_select(last, original)
	await process_frame
	for tick in 8:
		scene._tick()
	assert(original.peers[last]._doc._paths_by_id.has(private_edit._path_id))
	assert(original.peers[0]._timeline.size() == 3)
	_select(0, original)
	_select(first, original)
	await process_frame
	_drain()
	assert(original.peers[0]._timeline.size() == 5)
	scene._panels[last].get_node("Controls/Shared").button_pressed = true
	c._back()
	_drain()
	assert(not a.document._paths_by_id.has(private_edit._path_id))
	assert(session._log.back().reverses >= 0)
	# Open identical XML under a new name. Its base matches the second
	# drawing but edits, queues and undo must stay on the third route.
	var url := "https://example.invalid/lamport/extra.xml"
	var target := TunnelXFilesystem._target(url)
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	assert(DirAccess.copy_absolute("res://tests/relative_z.xml", target) == OK)
	c._request_file(url)
	await process_frame
	await process_frame
	assert(scene._routes.size() == 3)
	var extra = scene._routes[2]
	assert(extra.base == other.base)
	for i in 3:
		assert(scene._peers[i] == extra.peers[i] and not extra.peers[i]._timeline)
	_draw(c, Vector2(3, 11), Vector2(13, 12))
	_drain()
	assert(extra.peers[0]._log[0].player == last and other.peers[0]._log[0].player == 0)
	for i in 3:
		_select(i, other)
	await process_frame
	_drain()
	assert(session._log[0].player == 0 and scene._routes.size() == 3)
	print("P1 then P%d then P%d passed, including failed join retry and equal XML bases" % [first + 1, last + 1])
