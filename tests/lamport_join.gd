extends "lamport.gd"

func _run() -> void:
	for first in [1, 2]:
		await _exercise(first)
		scene.queue_free()
		await process_frame
	print("Both join orders and multiple Lamport drawings passed")
	quit()

func _peer(i: int, route):
	return _collab(i)._routes[route.key].peer

func _select(i: int, route) -> void:
	var editor = scene._editors[i]
	var sketches = editor.get_node("%sketches")
	for row in sketches._list.get_root().get_children():
		if row.get_metadata(0).doc == _peer(i, route)._doc:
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
	var original = _collab(0)._active
	var spatial = preload("spatial_check.gd")
	var live = spatial._attach(a)
	assert(not _collab(0).visible and _collab(1).visible and _collab(2).visible)
	var n: int = a.document.paths.size()
	var path := _draw(a, Vector2(11, 33), Vector2(69, 93))
	await _step()
	_reflect(a, n)
	await _connect(first)
	await _join(first)
	assert(not _collab(first).visible and _collab(last).visible)
	assert(_peer(first, original)._timeline.size() == 2)
	assert(b.get_node("%TransferMonitor/Timeline/Rows").get_root().get_child_count() == 2)
	assert(a.document != b.document and Writer._encode(a.document) == Writer._encode(b.document))

	# Both edits are in flight, so neither author yet has the complete log.
	_reflect(a, n)
	b._selected.assign([n])
	b._delete_selected()
	await _step()
	assert(_peer(0, original)._timeline.size() == 3 and _peer(first, original)._timeline.size() == 3)
	var hold = b.get_node("%TransferMonitor").get_node("Controls/Hold")
	hold.button_pressed = true
	var private_edit := _draw(b, Vector2(91, 32), Vector2(110, 68))
	# Open a different XML from the non-starting participant before the last join.
	b._request_file("res://tests/relative_z.xml")
	await process_frame
	await process_frame
	await _settle()
	assert(_collab(0)._routes.size() == 2)
	var other = _collab(first)._active
	var second = spatial._attach(a)
	assert(_peers()[first] == _peer(first, other) and _peers()[0] == _peer(0, other))
	_draw(a, Vector2(12, 11), Vector2(16, 13))
	await _step()
	await _connect(last)
	var form = _collab(last).get_node("Form")
	var field: LineEdit = form.get_node("Path")
	assert(form.get_node("Sketch").item_count == 2)
	# A wrong second base must not consume the first base's queued edits.
	field.text = original.source
	field.text_changed.emit(field.text)
	form.get_node("Buttons/Connect").pressed.emit()
	while _collab(last)._loading:
		await process_frame
	assert(_collab(last).visible and not _peer(last, original) and not _peer(last, other))
	assert("different starting XML" in form.get_node("Info").text)
	form.get_node("Buttons/Original").pressed.emit()
	form.get_node("Buttons/Connect").pressed.emit()
	while _collab(last)._loading:
		await process_frame
	assert(not _collab(last).visible and _peers()[last] == _peer(last, other))
	assert(_peer(last, original)._timeline.size() == 4)
	assert(_peer(last, original)._timeline.back().reason == "Path changed")
	assert(_peer(last, original)._doc._paths_by_id.has(path._path_id))
	assert(not _peer(last, original)._doc._paths_by_id.has(private_edit._path_id))
	await _drain()
	assert(_peer(last, other)._timeline.size() == 1)
	hold.button_pressed = false
	_select(last, original)
	await process_frame
	for tick in 8:
		await _step()
	assert(_peer(last, original)._doc._paths_by_id.has(private_edit._path_id))
	assert(_peer(0, original)._timeline.size() == 4)
	_select(0, original)
	_select(first, original)
	await process_frame
	await _drain()
	assert(_peer(0, original)._timeline.size() == 5)
	c.get_node("%TransferMonitor").get_node("Controls/Shared").button_pressed = true
	c._back()
	await _drain()
	assert(not a.document._paths_by_id.has(private_edit._path_id))
	assert(session._log.back().reverses >= 0)
	# Open identical XML under a new name. Its base matches the second
	# drawing but edits, queues and undo must stay on the third route.
	var url := "https://example.invalid/lamport/extra.xml"
	var target := TunnelXFilesystem._target(url)
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	assert(DirAccess.copy_absolute("res://tests/relative_z.xml", target) == OK)
	# P1 sees the open first. Its edit reaches the remaining peer before
	# the opener's own slower announcement.
	for link in scene._links:
		link.delay.select(6 if link.sender == last and link.receiver == first else 0)
	c._request_file(url)
	await _step()
	while _collab(0)._mirrors:
		await process_frame
	var early = _collab(last)._active
	_draw(a, Vector2(42, 11), Vector2(52, 12))
	await _step()
	assert(_collab(first)._routes[early.key].inbox.size() == 1)
	assert(not _peer(first, early))
	await _settle()
	assert(_collab(0)._routes.size() == 3)
	var extra = _collab(last)._active
	assert(extra.base == other.base)
	for i in 3:
		assert(_peers()[i] == _peer(i, extra) and _peer(i, extra)._timeline.size() == 1)
	_draw(c, Vector2(3, 11), Vector2(13, 12))
	await _drain()
	assert(_peer(0, extra)._log[1].player == last and _peer(0, other)._log[0].player == 0)
	for i in 3:
		_select(i, other)
	await process_frame
	await _drain()
	assert(session._log[0].player == 0 and _collab(0)._routes.size() == 3)
	for view in [live, second]:
		while view._layers[0]._faces or view._layers[0]._pending:
			await process_frame
		spatial._check(view)
	print("P1 then P%d then P%d passed, including failed join retry and equal XML bases" % [first + 1, last + 1])
