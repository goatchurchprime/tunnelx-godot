extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _click(canvas: Control, pixel: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = pixel
	for down in [true, false]:
		event.pressed = down
		canvas.gui_input.emit(event)

func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	editor._request_file("res://tests/network.xml")
	var doc = editor.document
	# 3 m east, 4 m north, 12 m up. The bend is not a station.
	doc.paths[0].points = PackedVector2Array([Vector2.ZERO, Vector2(15, -20), Vector2(30, -40)])
	doc.heights[1] = 120.0
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	var layer = view._layers.front()
	var overlay = window.get_node("%Overlay")
	var canvas = window.get_node("%Canvas")
	var camera = window.get_node("%Camera")
	var material = layer.get_node("Centreline").material_override
	assert(layer._stations.size() == 2)
	assert(material.get_shader_parameter("span") == 12.0)
	assert(material.get_shader_parameter("ramp") == layer.get_node("Areas").material_override.get_shader_parameter("ramp"))
	window.get_node("%Depth").button_pressed = false
	assert(not material.get_shader_parameter("by_depth"))
	window.get_node("%Stations").button_pressed = true
	window.get_node("%Plan").pressed.emit()
	await process_frame
	await process_frame
	# An unshared plan drives its own second window without publishing a pose.
	var plan = editor.get_node("%Plan").get_parent()
	var mouse := InputEventMouseMotion.new()
	mouse.position = editor.camera.unproject_position(Vector3.ZERO)
	plan.gui_input.emit(mouse)
	window._process(0)
	assert(not editor.cursor_sample())
	var cursors = layer.get_node("Cursors")
	var vertices = cursors.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert(vertices.size() == 12 and vertices[6].y < 0 and vertices[7].y > 12)
	assert(vertices[6].x == vertices[7].x and vertices[6].z == vertices[7].z)
	plan.mouse_exited.emit()
	window._process(0)
	assert(not cursors.mesh.get_surface_count())
	print("Local plan pointer spans both levels and clears on exit")
	var first: Vector2 = camera.unproject_position(Vector3.ZERO)
	var move := InputEventMouseMotion.new()
	move.position = first
	canvas.gui_input.emit(move)
	assert("1583.78" in window.get_node("%Readout").text)
	_click(canvas, first)
	assert(overlay._picks.size() == 1 and overlay._picks[0].name == "a")
	window.get_node("%Stations").button_pressed = false
	window.get_node("%Measure").button_pressed = true
	await process_frame
	await process_frame
	window.get_node("%Plan").pressed.emit()
	assert(overlay.size.y > 0)
	_click(canvas, camera.unproject_position(Vector3(1.5, 6, -2)))
	assert(overlay._picks.is_empty())
	_click(canvas, camera.unproject_position(Vector3.ZERO))
	_click(canvas, camera.unproject_position(Vector3(3, 12, -4)))
	var text = window.get_node("%Readout").text
	print(text)
	assert(overlay._picks.size() == 2)
	for field in ["1583.78", "1595.78", "Distance 13.00", "Horizontal 5.00", "ΔZ +12.00", "36.9°"]:
		assert(field in text)
	window.get_node("%Lines").button_pressed = false
	_click(canvas, camera.unproject_position(Vector3.ZERO))
	assert(overlay._picks.is_empty())
	# The disconnected detail is visible below the measured range.
	var ink = layer.get_node("Paths").mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert(ink[-1].y == -1.0 and ink[-2].y == -1.0 and not doc.heights.has(4))
	_check_floor(view, layer._source)
	window.hide()
	quit()

func _check_floor(view, anchor) -> void:
	var doc := preload("../addons/tunnelx/document/sketch.gd").new()
	doc.offset = anchor._state.doc.offset.duplicate()
	doc.offset[2] += 25.0
	doc.positions = {0: Vector2.ZERO, 1: Vector2(0,10), 2: Vector2(10,0)}
	for i in 3:
		var p := doc._new_path()
		p.start = i
		p.finish = (i + 1) % 3
		p.style = "wall"
		p.points = PackedVector2Array([doc.positions[p.start], doc.positions[p.finish]])
		doc._append_path(p)
	var source := preload("../addons/tunnelx/editor/open_sketch.gd").new(doc, "Unknown Z")
	for sources in [[anchor, source], [source]]:
		view._rebuild(sources, null)
		var layer = view._layers.front()
		assert(layer._without_z == 3 and doc.heights.is_empty() and doc.surveyed.is_empty())
		assert(view._has_heights == (sources.size() == 2))
		for child in ["Paths", "Areas"]:
			var vertices = layer.get_node(child).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			assert(vertices.size() >= 3)
			for v in vertices:
				assert(is_equal_approx(v.y + layer.position.y, -1.0))
	view._rebuild([], null)
	source.free()
