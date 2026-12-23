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
	window.hide()
	quit()
