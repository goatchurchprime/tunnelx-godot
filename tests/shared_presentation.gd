extends "lamport.gd"

# Use res://tests/network.xml as the startup drawing for this small test.
func _run() -> void:
	scene = _fixed_scene()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	for i in [1, 2]:
		await _connect(i)
		await _join(i)
	var panels := []
	for editor in scene._editors:
		panels.append(editor.get_node("%sketches"))
		assert(panels.back()._by_subset and panels.back().get_node("AreaColour").selected == 1)
	var host = scene._editors[0]
	var first = panels[0]._editing.get_metadata(0).source_node
	var key: int = first._state.collaboration.key
	var originals := panels.map(func(panel): return panel._editing)
	var before := Writer._encode(host.document)
	panels[0]._choose_master(first)
	await _settle()
	# Invalid choices cannot advance the clock, clear master or hide a drawing.
	var clock: int = _collab(0)._setting_clock
	for entry in [[0, "shown", false], [key, "shown", 0], [key, "area_colour", "subset"], [0, "area_colour", "blue"]]:
		_collab(0).receive_message(2, var_to_bytes({"kind":"presentation", "id":999938,
				"key":entry[0], "field":entry[1], "value":entry[2]}))
	assert(_collab(0)._setting_clock == clock and panels[0]._master == first)
	# Same Lamport times, different delivery orders. P3 wins both ties.
	for i in 3:
		var source = panels[i]._editing.get_metadata(0).source_node
		panels[i]._choose_shown(source, i == 1)
		panels[i]._choose_area_colour(i != 1)
	await _settle()
	for i in 3:
		assert(_collab(i)._setting_clock == clock + 2)
		assert(panels[i]._master and panels[i]._by_subset and not panels[i]._editing and not originals[i].is_checked(2))
		assert(scene._editors[i]._history._timeline.is_empty())
	for link in scene._links:
		assert(link.queue.is_empty())
	assert(Writer._encode(host.document) == before)
	panels[0]._choose_shown(first, true)
	await _settle()
	for i in 3:
		assert(not panels[i]._editing)
		scene._editors[i]._switch_sketch(originals[i])
	# A mode change during a draft must leave it intact. Undo targets the stroke.
	host._change_style(1)
	host._draw_click(Vector2(150, 110), -1, false, false)
	var draft = host._draft
	panels[1]._choose_area_colour(false)
	await _settle()
	assert(draft and host._draft == draft and not panels[0]._by_subset)
	host._draw_click(Vector2(220, 170), -1, true, false)
	await _settle()
	panels[2]._choose_master(null)
	panels[1]._choose_area_colour(true)
	await _settle()
	host._back()
	await _drain()
	assert(Writer._encode(host.document) == before)
	for panel in panels:
		assert(panel._by_subset and not panel._master and panel._editing.is_checked(2))
	# Publish a second drawing and hide it before either mirror finishes.
	panels[0]._choose_shown(first, false)
	await _settle()
	await host._load_file("res://tests/relative_z.xml")
	var next = panels[0]._editing.get_metadata(0).source_node
	panels[0]._choose_shown(next, false)
	for tick in 8:
		scene._tick()
	assert(_collab(1)._mirrors and _collab(2)._mirrors)
	await _settle()
	for panel in panels:
		assert(not panel._editing and panel._by_subset)
		var last = panel._list.get_root().get_children()[-1]
		assert(last.get_metadata(0).title == "relative_z.xml" and not last.is_checked(2))
	scene._observe(2)
	var window = scene.get_node("Observer")
	var view = window.get_node("%SpatialView")
	for layer in view._layers:
		assert(not layer.visible and not layer.get_node("Areas").material_override.get_shader_parameter("by_depth"))
	# Click in the observer's layer list and check the other two editors.
	await process_frame
	await process_frame
	var tree: Tree = window.get_node("%Layers")
	var row := tree.get_root().get_first_child()
	var source = row.get_metadata(0)._source
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = tree.global_position + Vector2(12, tree.get_item_area_rect(row, 0).get_center().y)
		click.pressed = pressed
		window.push_input(click, true)
	await _settle()
	assert(source._state.shown)
	for panel in panels:
		for item in panel._list.get_root().get_children():
			var state = item.get_metadata(0)
			if state.has("collaboration"):
				assert(item.is_checked(2) == (state.collaboration.key == source._state.collaboration.key))
	print("Presentation validation, concurrent choices, draft, undo, delayed XML and observer toggles passed")
	quit()
