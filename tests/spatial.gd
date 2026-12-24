extends SceneTree

# Local integration test with the Expo drawings. Run in an isolated user profile.
const Writer = preload("../addons/tunnelx/xml/writer.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	# Another open drawing must not contribute to the preset or its clipping range.
	editor._request_file("res://tests/network.xml")
	var unrelated = editor.document
	await editor._spatial(3)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	assert(window.visible and view._layers.size() == 3)
	assert(is_finite(window.get_node("%Camera").size))
	var zoom := InputEventMouseButton.new()
	zoom.button_index = MOUSE_BUTTON_WHEEL_UP
	zoom.pressed = true
	var camera3d = window.get_node("%Camera")
	var initial: float = camera3d.size
	window.get_node("%Canvas").gui_input.emit(zoom)
	assert(camera3d.size < initial)
	var drag := InputEventMouseMotion.new()
	drag.relative = Vector2(10, 20)
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	var rotation: Basis = camera3d.basis
	window.get_node("%Canvas").gui_input.emit(drag)
	assert(camera3d.basis != rotation)
	window.get_node("%Plan").pressed.emit()
	assert(camera3d.basis.z.is_equal_approx(Vector3.UP))
	var fish = view._layers[0]
	var upper = view._layers[1]
	var master = view._layers[2]
	assert(window._master == master._source and upper.position == Vector3.ZERO)
	assert(fish.position.is_equal_approx(Vector3(12.56, 16.7821, -54.5)))
	assert(fish.get_node("Areas").mesh and upper.get_node("Areas").mesh)
	assert(fish._notes.size() > 100 and fish._stations.size() > 1000)
	var symbols = fish.get_node("Symbols")
	assert(not symbols.visible)
	if editor.get_node("%PlanSymbols")._styles._choices:
		assert(symbols.mesh and symbols.mesh.surface_get_array_len(0) > 0)
	window.get_node("%Symbols").button_pressed = true
	assert(symbols.visible)
	assert(unrelated != fish._source._state.doc and unrelated != upper._source._state.doc)
	assert(not fish._leg_ids.has(-1))
	var count: int = master._leg_ids.size()
	var reduced: int = master._drawn
	assert(reduced < count and upper._drawn < upper._leg_ids.size())
	var snapshots := []
	for layer in view._layers:
		var state: Dictionary = layer._source._state
		assert(Writer._encode(state.doc) == state.doc._source)
		snapshots.append([state.doc.surveyed.duplicate(), state.doc.heights.duplicate(), state.history._timeline.size()])
	fish.hide()
	view._mask()
	assert(upper._drawn == upper._leg_ids.size() and master._drawn > reduced and master._drawn < count)
	upper.hide()
	view._mask()
	assert(master._drawn == count)
	print("Restored all ", count, " master segments from ", reduced)
	fish.show()
	upper.show()
	var active = editor.document
	var selection = editor._selected.duplicate()
	var camera = editor.camera.transform
	window._refresh()
	assert(view._layers[2]._drawn == reduced)
	assert(editor.document == active and editor._selected == selection and editor.camera.transform == camera)
	for i in view._layers.size():
		var state: Dictionary = view._layers[i]._source._state
		assert(Writer._encode(state.doc) == state.doc._source)
		assert(snapshots[i] == [state.doc.surveyed, state.doc.heights, state.history._timeline.size()])
	var missing: int = view._layers[0]._without_z
	var old_count: int = active.paths.size()
	editor._draw_click(Vector2(40, 10), -1, false, false)
	editor._draw_click(Vector2(50, 10), -1, true, false)
	assert(active.paths.size() == old_count + 1)
	var unaffected = view._layers[1].get_node("Areas").mesh
	await process_frame
	await process_frame
	assert(view._layers[0]._without_z == missing + 1)
	assert(view._layers[1].get_node("Areas").mesh == unaffected)
	window._refresh()
	assert(view._layers[0]._without_z == missing + 1)
	editor._back()
	assert(active.paths.size() == old_count)
	# Exercise the same double-click used by the window at two different
	# depths. Hidden foreground surfaces and masked lines cannot win.
	_test_pick(window, view)
	# Closing the two details must restore all covered master shots.
	for layer in view._layers:
		layer.show()
	var parent = editor.get_node("%OpenSketches")
	var detail = view._layers[0]._source
	var second = view._layers[1]._source
	parent.remove_child(detail)
	parent.remove_child(second)
	await process_frame
	await process_frame
	assert(view._layers.size() == 1 and view._layers[0]._drawn == count)
	parent.add_child(second)
	parent.add_child(detail)
	window.hide()
	print("Spatial placement, visibility, document preservation and unsaved refresh passed")
	quit()

func _test_pick(window, view) -> void:
	for layer in view._layers:
		layer.hide()
	var layer = view._layers.front()
	layer.show()
	layer.position = Vector3(5, 10, 4)
	layer._bounds = AABB(Vector3(-10, 0, -10), Vector3(30, 40, 30))
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-10, 6, -10), Vector3(10, 6, -10), Vector3(0, 6, 10)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	var extra = MeshInstance3D.new()
	extra.mesh = mesh
	layer.get_node("Areas").add_child(extra)
	layer.get_node("Paths").hide()
	layer.get_node("Centreline").mesh = layer._lines(PackedVector3Array([Vector3(-3, 2, 0), Vector3(3, 2, 0)]), Color.RED)
	window._centre = Vector3(5, 0, 4)
	window.get_node("%Plan").pressed.emit()
	var canvas = window.get_node("%Canvas")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.double_click = true
	click.position = canvas.size * 0.5
	canvas.gui_input.emit(click)
	assert(window._centre.is_equal_approx(Vector3(5, 16, 4)))
	extra.free()
	layer.get_node("Areas").hide()
	canvas.gui_input.emit(click)
	assert(window._centre.is_equal_approx(Vector3(5, 12, 4)))
