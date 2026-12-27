extends "lamport.gd"

# Start with Fishface. P2 stops, P3 stows the tablet, P1 opens Upper B.
func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	for i in [1, 2]:
		await _connect(i)
		await _join(i)
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var panel = b.get_node("%sketches")
	var fish = panel._editing
	var original = fish.get_metadata(0).collaboration
	var key: int = original.key
	var path = _draw(a, Vector2(701, 800), Vector2(704, 804))
	await _settle()
	b._draw_click(path.points[0], path.start, false, false)
	var draft = b._draft
	c.hide()
	a.get_node("%sketches")._choose_shown(a.get_node("%sketches")._editing.get_metadata(0).source_node, false)
	await _settle()
	for editor in scene._editors:
		assert(not editor.get_node("%sketches")._editing and not editor.world.visible)
		assert(editor.cursor_sample().is_empty() and editor.get_node("%Back").disabled)
		assert(editor.get_node("%Underlays")._layers.is_empty())
	panel._choose_shown(fish.get_metadata(0).source_node, true)
	await _settle()
	assert(not panel._editing and not b._draft and not _collab(1)._active)
	var wheel := InputEventMouseButton.new()
	wheel.position = Vector2(20, 20)
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	var size: float = b.camera.size
	b.camera._unhandled_input(wheel)
	assert(b.camera.size < size)
	var pan := InputEventMouseMotion.new()
	pan.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	pan.relative = Vector2(10, 20)
	var previous: Vector3 = b.camera.focus
	b.camera._unhandled_input(pan)
	var focus: Vector3 = b.camera.focus
	assert(previous != focus)
	b._inspect(wheel)
	b._back()
	assert(b._history._timeline.size() == 1)
	var host = a.get_node("%sketches")
	host.get_node("Targets/Edit").pressed.emit()
	a._back()
	await _settle()
	assert(not original.peer._doc.positions.has(path.start))
	await a._load_file(OS.get_environment("HOME").path_join("data/cuccexpo/drawings/204/204allupperB-godotclean.xml"))
	await _settle()
	var upper: int = _collab(0)._active.key
	assert(upper != key and not panel._editing)
	_draw(a, Vector2(220, 180), Vector2(225, 190))
	await _settle()
	for drawing in [key, upper]:
		session = _collab(0)._routes[drawing].peer
		for i in [1, 2]:
			guest = _collab(i)._routes[drawing].peer
			assert(_check())
	c.show()
	await process_frame
	await process_frame
	for editor in [b,c]:
		var plans = editor.get_node("%Underlays")
		while plans._pending:
			await process_frame
		assert(plans._layers.size() == 2 and not editor.world.visible)
	assert(b.camera.focus == focus)
	fish.select(0)
	panel.get_node("Targets/Edit").pressed.emit()
	assert(panel._editing == fish and b._draft == draft and draft._start != path.start)
	assert(b.camera.focus == focus and b.world.visible)
	b._draw_click(Vector2(709, 801), -1, true, false)
	await _settle()
	assert(_collab(0)._routes[key].peer._timeline.size() == 3)
	var panel_a = a.get_node("%sketches")
	var text = a.get_node("%WriteTextDialog")
	for p in a.document.paths:
		if p.style == "connective":
			text._open(p._index, p)
			break
	text._text.text = "Unfinished"
	panel_a.get_node("Targets/Stop").pressed.emit()
	assert(not panel_a._editing and "Unfinished" in panel_a.get_node("Recovery").text)
	assert(a._history._timeline.size() == 1)
	print("Viewing, hidden editor, two live underlays, remote undo and detached draft passed")
	quit()
