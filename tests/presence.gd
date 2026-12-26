extends "lamport.gd"

const Spatial = preload("spatial_check.gd")
var window
var view
var layer
var gold
var a
var b
var c
var start: Vector2
var node: int

func _point(editor, point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = editor.camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
	editor.get_node("%Plan").get_parent().gui_input.emit(motion)

func _capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	window.get_node("%Camera").get_viewport().get_texture().get_image().save_png("user://%s.png" % name)
	c.get_node("%Plan").get_texture().get_image().save_png("user://%s-plan.png" % name)
	print(ProjectSettings.globalize_path("user://%s.png" % name))

func _move_wall(index: int, bend: float) -> void:
	var edit := Edit.new()
	var moved := Edit._copy(a.document, a.document.paths[index])
	moved.points = PackedVector2Array([start, start + Vector2(35, bend), start + Vector2(54, -34)])
	edit._replace(a.document, index, moved)
	a._commit_topology("Move wall", edit)

func _receive() -> void:
	_collab(0)._process(0)
	for tick in 8:
		scene._tick()
	_collab(1)._process(0)
	_collab(2)._process(0)
	view._process(0)
	if gold.is_processing():
		gold._process(0)

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	root.gui_disable_input = true
	scene.get_node("Delay").stop()
	a = scene._editors[0]
	b = scene._editors[1]
	c = scene._editors[2]
	await _connect(1)
	await _join(1)
	a._change_style(1)
	_draw(a, Vector2.ZERO, Vector2(1,1))
	await _settle()
	await _connect(2)
	await _join(2)
	await _drain()
	for editor in [a,b,c]:
		scene._focus_claw(editor)
	scene._observe(2)
	window = scene.get_node("Observer")
	view = window.get_node("%SpatialView")
	layer = view._layers[0]
	gold = layer.get_node("Gold")
	for i in 6:
		await process_frame
	assert(not gold._flashes and view.highlight_changes)
	var n: int = a.document.paths.size()
	for leg in a.document.paths:
		if leg.tail == scene.STATION:
			node = leg.start
			start = leg.points[0]
			_point(b, leg.points[-1])
			break
	_point(a, start)
	var sample: Dictionary = a.cursor_sample()
	assert(sample.height_known and sample.position.distance_to(layer._stations[scene.STATION]) < 0.001)
	print("Claw ", sample)
	var pos: Vector3 = sample.position
	a.camera.size *= 0.9
	a.camera.focus.x += 1.0
	a.camera.plan()
	_point(a, start)
	assert(a.cursor_sample().position.distance_to(pos) < 0.001)
	a._draw_click(start, node, false, false)
	var tip := start + Vector2(54,-34)
	_point(a, tip)
	var preview: Dictionary = a.cursor_sample()
	assert(preview.anchor.distance_to(pos) < 0.001)
	for i in 3:
		await process_frame
	assert(view._cursors.size() == 2 and c.get_node("%RemoteCursors")._samples.size() == 2)
	assert(view._cursors[1] == preview and not view._cursors[2].has("anchor"))
	assert(layer.get_node("Cursors").mesh.get_surface_count() == 1)
	assert(a.document.paths.size() == n and a._history._timeline.size() == 1 and not gold._flashes)
	await _capture("preview")
	a._cancel_draft()
	assert(not a.cursor_sample().has("anchor"))
	a._draw_click(start, node, false, false)
	assert(a.cursor_sample().stroke != preview.stroke)
	a._draw_click(tip, -1, true, false)
	a.get_node("%Plan").get_parent().mouse_exited.emit()
	assert(not a.cursor_sample())
	assert(c.document.paths.size() == n)
	_receive()
	var id: int = a.document.paths[n]._path_id
	assert(c.world._lines.has(id) and gold._flashes.has(id))
	assert(gold._flashes[id].points == layer._paths._by_id[id].parts[id].points)
	assert(gold._flashes.size() == 1)
	await process_frame
	await _capture("gold")
	gold._clear()
	_reflect(a, n)
	_receive()
	assert(not gold._flashes and c.document.paths[n].finish == node)
	_reflect(a, n)
	_receive()
	assert(not gold._flashes)
	_move_wall(n,-5)
	_receive()
	assert(gold._flashes.has(id))
	var previous: PackedVector3Array = gold._flashes[id].points
	gold._clear()
	a._selected.assign([n])
	a._delete_selected()
	_receive()
	assert(gold._flashes[id].points == previous and not c.world._lines.has(id))
	a._back()
	_receive()
	assert(gold._flashes.has(id) and c.world._lines.has(id))
	a._redo()
	_receive()
	assert(gold._flashes.has(id) and not c.world._lines.has(id))
	a._back()
	_receive()
	b.get_node("%Plan").get_parent().mouse_exited.emit()
	var end := Time.get_ticks_msec() + 1100
	while Time.get_ticks_msec() < end:
		await process_frame
	print("Expired marks ", gold._flashes.size(), " surfaces ", gold.mesh.get_surface_count(), " pointers ", view._cursors)
	assert(not gold._flashes and not gold.mesh.get_surface_count())
	assert(not view._cursors)
	Spatial._check(view)
	await _benchmark(n)
	# The last timed change can still be gold. Start a fresh observation
	# interval before competing, visually identical reversals.
	view.highlight_changes = false
	view.highlight_changes = true
	_reflect(a, n)
	_reflect(b, n)
	await _drain()
	assert(session._timeline.back().reason and not gold._flashes)
	Spatial._check(view)
	await _check_routes()
	view.clear_remote_cursor(1)
	window._refresh()
	assert(not view._layers[0].get_node("Gold")._flashes)
	print("Presence, independent pointers, late join, reflect, deletion, undo, redo and Refresh passed")
	quit()

func _benchmark(index: int) -> void:
	scene.set_process(false)
	for enabled in [false,true]:
		view.highlight_changes = enabled
		var frames := []
		var costs := []
		var readout := []
		var wall := []
		var last := Time.get_ticks_usec()
		for i in 65:
			var t := Time.get_ticks_usec()
			_point(a, start + Vector2(i, -30))
			a.get_node("%Coordinates")._process(0)
			var ready := Time.get_ticks_usec()
			if enabled:
				scene._process(0)
			view._process(0)
			if i >= 5:
				costs.append(Time.get_ticks_usec()-ready)
				readout.append(ready-t)
			await process_frame
			var now := Time.get_ticks_usec()
			if i >= 5:
				frames.append(now-last)
			last = now
		for i in 12:
			_move_wall(index, -10-i%2)
			_collab(0)._process(0)
			for tick in 8:
				scene._tick()
			_collab(1)._process(0)
			var t := Time.get_ticks_usec()
			_collab(2)._process(0)
			view._process(0)
			if gold.is_processing():
				gold._process(0)
			if i >= 2:
				wall.append(Time.get_ticks_usec()-t)
			await process_frame
		costs.sort()
		readout.sort()
		frames.sort()
		wall.sort()
		print("Effects ", enabled, " median readout us ", readout[30], " display us ", costs[30], " frame ms ", frames[30]*0.001,
				" p95 ms ", frames[56]*0.001, " observer wall ms ", wall[5]*0.001)

func _check_routes() -> void:
	# One stale or out-of-order pose cannot change a drawing or its history.
	var old: Dictionary = a.cursor_sample()
	var cursor = layer.get_node("Cursors")
	var other := old.duplicate()
	other.drawing += 256
	view.set_remote_cursor(1, other)
	view._process(0)
	assert(not cursor.mesh.get_surface_count())
	other.drawing = old.drawing
	other.height_known = false
	view.set_remote_cursor(1, other)
	view._process(0)
	assert(is_equal_approx(cursor.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX][0].y, layer._floor_z * 0.1))
	var camera = window.get_node("%Camera")
	var saved: Transform3D = camera.transform
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	other.anchor = other.position + Vector3(2, 5, 3)
	other.stroke = 1
	view.set_remote_cursor(1, other)
	for dy in [0.0, 1.5]:
		camera.position.y += dy
		view._process(0)
		var vertices = cursor.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		assert(vertices.size() == 18)
		for i in 12:
			assert(is_equal_approx(vertices[i].y, layer.to_local(camera.global_position).y - 0.6))
		assert(vertices[12].y < vertices[0].y and vertices[13].y > vertices[0].y)
	camera.transform = saved
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	layer.hide()
	assert(not cursor.is_visible_in_tree())
	layer.show()
	view.clear_remote_cursor(1)
	view._process(0)
	assert(not cursor.mesh.get_surface_count())
	a._request_file("res://tests/relative_z.xml")
	await _settle()
	assert(not a.cursor_sample())
	a.camera.size = 3
	a.camera.plan()
	_point(a, Vector2(5,0))
	var sample: Dictionary = a.cursor_sample()
	assert(sample.drawing != old.drawing and is_equal_approx(sample.position.y, 15.0))
	assert(not gold._flashes)
