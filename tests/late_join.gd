extends "reconciliation.gd"

func _run() -> void:
	scene = load("res://tests/TwoEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	var a = scene._editors[0]
	var b = scene._editors[1]
	session = scene._current().host
	var form = scene._join.get_node("Form")
	var path: LineEdit = form.get_node("Path")
	var join: Button = form.get_node("Buttons/Connect")
	var original := path.text
	assert(not scene._current().guest and not b.visible and form.is_visible_in_tree())
	var first_row = a.get_node("%sketches")._editing
	a._request_file("res://tests/relative_z.xml")
	await process_frame
	assert(path.text == "res://tests/relative_z.xml" and not scene._current().guest)
	var earlier = scene._current()
	_draw(a, Vector2(72, 44), Vector2(76, 49))
	scene._tick()
	a._switch_sketch(first_row)
	await process_frame
	await process_frame
	assert(path.text == original and scene._current().host == session)
	var first := _draw(a, Vector2(14, 22), Vector2(44, 33))
	scene._tick()
	_reflect(a, first._index)
	scene._tick()
	a._back()
	scene._tick()
	assert(session._log.size() == 3 and session._log.back().reverses == 1)
	var saved := "user://intermediate-join.xml"
	assert(a._write_copy(saved) == OK)
	scene._tick()
	assert(session._log.size() == 5)
	var count: int = scene._current().to_guest.size()
	path.text = saved
	join.pressed.emit()
	assert(not scene._current().guest and not session._error and session._ready_for_edits)
	assert("Different starting sketch" in form.get_node("Info").text)
	assert(scene._current().to_guest.size() == count and not b.visible)
	print("Intermediate save refused at revision 5, retained ", count, " replies")
	# An edit between join attempts is still pending when P2 retries.
	var next := _draw(a, first.points[-1], Vector2(51, 49), first.finish)
	assert(session._pending.size() == 1)
	form.get_node("Buttons/Original").pressed.emit()
	assert(path.text == original)
	join.pressed.emit()
	guest = scene._current().guest
	assert(guest and b.visible and not form.is_visible_in_tree() and not scene._current().to_guest)
	assert(guest._log.size() == 6 and guest._doc != session._doc and _check())
	assert(guest._doc._paths_by_id[next._path_id].start == first.finish)
	assert(guest._target(false) == -1 and b.get_node("%Back").disabled)
	# Exercise the normal transport and reverse an edit made before joining.
	var panel = b.get_node("%TransferMonitor")
	b.get_node("%Panels").current_tab = panel.get_index()
	panel.get_node("Controls/Shared").button_pressed = true
	b._back()
	scene._tick()
	assert(_check() and guest._log.back().reverses == 5)
	assert(not session._doc._paths_by_id.has(next._path_id))
	b._redo()
	scene._tick()
	assert(_check() and session._doc._paths_by_id.has(next._path_id))
	_draw(b, Vector2(52, 34), Vector2(61, 77))
	_draw(a, Vector2(74, 38), Vector2(82, 91))
	scene._tick()
	assert(_check() and guest._log.size() == 10)
	print("Late first join, retry, shared undo/redo and live editing passed")
	assert(earlier.guest and earlier.host._log == earlier.guest._log and earlier.guest._log.size() == 1)
	await _open_more(a, b)
	quit()

func _open_more(a, b) -> void:
	var first = scene._current()
	var rows := [a.get_node("%sketches")._editing, b.get_node("%sketches")._editing]
	var delay = b.get_node("%TransferMonitor/Controls/Delay")
	delay.select(1)
	_draw(b, Vector2(44, 67), Vector2(39, 70))
	scene._tick()
	assert(first.to_host.size() == 1)
	delay.select(0)
	for player in 2:
		var source := "user://player-%d.xml" % player
		var target := source
		if player == 1:
			source = "https://example.invalid/sketches/guest.xml"
			target = TunnelXFilesystem._target(source)
			DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		assert(DirAccess.copy_absolute("res://tests/relative_z.xml", target) == OK)
		scene._editors[player]._request_file(source)
		await process_frame
		await process_frame
		var link = scene._current()
		assert(link and link != first and link.source == source)
		assert(a._current_file == source and b._current_file == source)
		session = link.host
		guest = link.guest
		assert(a.document == session._doc and b.document == guest._doc and a.document != b.document)
		assert(a._shared_history == session and b._shared_history == guest and _check())
		_draw(scene._editors[player], Vector2(11, 37), Vector2(22, 48))
		scene._tick()
		assert(_check() and session._log.size() == 1 and session._log[0].player == player)
		assert(first.to_host.size() == 1)
	a._switch_sketch(rows[0])
	await process_frame
	scene._tick()
	assert(first.to_host.size() == 1)
	b._switch_sketch(rows[1])
	await process_frame
	await process_frame
	session = first.host
	guest = first.guest
	scene._tick()
	assert(first.to_host.is_empty() and session._log.size() == 11 and _check())
	assert(a._shared_history == session and b._shared_history == guest)
	b._back()
	scene._tick()
	assert(session._log.back().reverses == 10 and _check())
	print("Both open directions, earlier drawings, delayed edits and restored undo passed")
