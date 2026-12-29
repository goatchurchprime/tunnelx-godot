extends "rehost.gd"

func _flags(window) -> Array:
	var flags := []
	for control in ["Lines", "Areas", "Depth", "Labels", "Symbols", "Stations", "Nearby"]:
		flags.append(window.get_node("%" + control).button_pressed)
	return flags

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	scene._observe(0)
	var a = scene._observers[0]
	var defaults := _flags(a)
	assert(a.get_node("%ShareDisplay").disabled)
	scene._action(0)
	scene._action(1)
	await _wait_join()
	assert(not _collab(1)._active)
	scene._observe(1)
	var b = scene._observers[1]
	b._centre += Vector3(8, 0, 2)
	b._pose()
	var pose = b.get_node("%Camera").transform
	var size = b.get_node("%Camera").size
	var layer = b.get_node("%SpatialView")._layers[0]
	var state = layer._source._state
	var scan_count = state.get("scans", {}).size()
	var settings = _collab(1)._settings.duplicate(true)
	for control in ["Stations", "Lines", "Areas", "Depth", "Labels", "Symbols", "Nearby"]:
		var button = a.get_node("%" + control)
		button.button_pressed = not button.button_pressed
	assert(_flags(b) == defaults and not a.get_node("%ShareDisplay").disabled)
	assert(layer.get_node("Centreline").material_override.get_shader_parameter("by_depth"))
	a.get_node("%ShareDisplay").pressed.emit()
	scene._tick()
	assert(_flags(b) == defaults)
	await _settle()
	assert(_flags(a) == _flags(b) and _flags(b) == [false,false,false,false,true,true,true])
	assert(not layer.get_node("Centreline").material_override.get_shader_parameter("by_depth"))
	for part in ["Centreline", "Areas", "Paths", "Connectives", "Symbols"]:
		assert(not layer.get_node(part).visible)
	assert(b.get_node("%Status").text.contains("Applied 3D"))
	assert(b.get_node("%Camera").transform == pose and b.get_node("%Camera").size == size)
	assert(_collab(1)._settings == settings and not state.history._timeline)
	assert(state.get("scans", {}).size() == scan_count)
	print("Delayed settings applied to a viewing-only peer. Nearby candidates ", b._candidates.size())
	scene._action(2)
	await _wait_join()
	scene._observe(2)
	var c = scene._observers[2]
	assert(_flags(c) == defaults)
	assert(a != b and b != c and a != c)
	b.get_node("%Measure").button_pressed = true
	var measuring := _flags(b)
	a.hide()
	c.get_node("%ShareDisplay").pressed.emit()
	await _settle()
	assert(_flags(b) == measuring and not a.get_node("%Areas").button_pressed)
	b.get_node("%Measure").button_pressed = false
	a.show()
	assert(not a.get_node("%Areas").button_pressed)
	c.get_node("%Symbols").button_pressed = true
	c.get_node("%ShareDisplay").pressed.emit()
	await _settle()
	assert(_flags(a) == _flags(c) and _flags(b) == _flags(c))
	assert(layer.get_node("Symbols").visible and layer.get_node("Paths").visible)
	assert(b.get_node("%SpatialView/Labels").visible)
	assert(b.get_node("%Camera").transform == pose)
	assert(state.get("scans", {}).size() == scan_count)
	_collab(2)._broadcast({"kind":"display_3d", "flags":{"areas":false}})
	await _settle()
	assert(_flags(b) == _flags(c))
	print("Three independent observers passed late join, hidden window, measurement and guest broadcast")
	scene.free()
	quit()
