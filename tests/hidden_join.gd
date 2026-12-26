extends "lamport.gd"

# A stowed editor must be safe to use as a 3D source before any plan exists.
func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	var host = scene._editors[0]
	var editor = scene._editors[1]
	editor.hide()
	await _connect(1)
	var endpoint = _collab(1)
	host._change_style(1)
	_draw(host, Vector2.ZERO, Vector2(25, 15))
	await process_frame # Host publishes, but delivery is held until loading.
	var start := Time.get_ticks_usec()
	var previous := start
	var longest := 0
	var gaps := 0
	var frames := 0
	endpoint._button.pressed.emit()
	assert(endpoint._loading)
	for tick in 8:
		scene._tick()
	assert(endpoint._selected().inbox.size() == 1)
	while endpoint._loading:
		assert(not endpoint._active and not endpoint._selected().peer)
		await process_frame
		var now := Time.get_ticks_usec()
		longest = maxi(longest, now - previous)
		gaps += int(now - previous >= 50000)
		previous = now
		frames += 1
	print("Hidden join ms ", (previous-start)*0.001, " frames ", frames,
			" longest ms ", longest*0.001, " gaps >=50ms ", gaps)
	assert(frames > 0 and not endpoint.visible and editor._history._log.size() == 1)
	assert(editor._plan_pending and editor.world._doc.paths.is_empty())
	session = host._history
	guest = editor._history
	assert(_check())
	await process_frame
	start = Time.get_ticks_usec()
	var spatial = preload("spatial_check.gd")
	var view = spatial._attach(editor)
	print("Initial spatial build ms ", (Time.get_ticks_usec()-start)*0.001)
	host._back()
	await _settle()
	assert(_check() and editor._plan_pending and editor.world._doc.paths.is_empty())
	while view._layers[0]._faces or view._layers[0]._pending:
		await process_frame
	spatial._check(view)
	editor.camera.size = 10
	start = Time.get_ticks_usec()
	editor.show()
	print("First plan show ms ", (Time.get_ticks_usec()-start)*0.001)
	assert(not editor._plan_pending and editor.camera.size == 10)
	preload("plan_check.gd")._check(editor)
	# Two announcements with an edit between them arrive in one frame.
	editor.hide()
	host._request_file("res://tests/relative_z.xml")
	var first = _collab(0)._active
	_draw(host, Vector2.ZERO, Vector2(23, 17))
	_collab(0)._process(0)
	host._request_file("res://tests/network.xml")
	for tick in 8:
		scene._tick()
	assert(endpoint._mirrors.size() == 2)
	await _settle()
	assert(endpoint._active.key == _collab(0)._active.key)
	assert(endpoint._routes[first.key].peer._timeline.size() == 1)
	assert(editor._plan_pending and editor.world._doc == guest._doc)
	editor.show()
	assert(editor.world._doc == editor.document)
	preload("plan_check.gd")._check(editor)
	# Tear down the editor with a second guest still preparing its copy.
	await _connect(2)
	_collab(2)._button.pressed.emit()
	assert(_collab(2)._worker.is_started())
	scene.free()
	await process_frame
	print("Hidden join, edit during load, undo, first show and shutdown passed")
	quit()
