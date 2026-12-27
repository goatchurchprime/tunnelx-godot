extends "lamport.gd"

# Expo integration. Three independent copies, one live spatial observer.
func _fish(panel):
	for row in panel._list.get_root().get_children():
		if row.get_metadata(0).title == "fishfacerazor3.xml":
			return row
	return null

# Check the material and actual ArrayMesh colours, not just the face cache.
func _uploaded(layer) -> Dictionary:
	var colours := {}
	for group in layer._surfaces._groups:
		if not group.node.mesh:
			continue
		assert(group.node.material_override.get_shader_parameter("by_depth") == false)
		var vertices: PackedColorArray = group.node.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var start := 0
		for id in group.parts:
			var part: Dictionary = group.parts[id]
			var rgb := vertices[start].to_html(false)
			assert(rgb == part.colour.to_html(false))
			colours[id] = rgb
			start += part.points.size()
		assert(start == vertices.size())
	return colours

func _run() -> void:
	root.size = Vector2i(1600, 900)
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	var a = scene._editors[0]
	var panel = a.get_node("%sketches")
	var fish = panel._editing
	var state: Dictionary = fish.get_metadata(0)
	print("Fishface mappings ", state.mapping.size())
	assert(state.mapping.size() == 67)
	var frame: int = state.frames.keys()[0]
	panel.get_node("Mapping").item_selected.emit(2)
	assert(state.frame == frame)
	await _connect(1)
	await _join(1)
	var b = scene._editors[1]
	var second = b.get_node("%sketches")
	var other = second._editing
	assert(other.get_metadata(0).frame == frame)
	var upper := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/204/204allupperB-godotclean.xml")
	await a._load_file(upper)
	await _settle()
	assert(second._editing != other)
	var upper_state: Dictionary = panel._editing.get_metadata(0)
	print("Upper B mappings ", upper_state.mapping.size())
	panel._choose_master(upper_state.source_node)
	fish.select(0)
	panel.get_node("Mapping").item_selected.emit(1)
	await _settle()
	assert(other.get_metadata(0).mapping.is_empty())
	assert(second._master._state.doc == b.document)
	# P3 receives the project mode and a false visibility value before XML.
	panel._choose_shown(state.source_node, false)
	second.get_node("AreaColour").item_selected.emit(1)
	await _settle()
	assert(not other.is_checked(2) and panel._by_subset)
	await _connect(2)
	var third = scene._editors[2].get_node("%sketches")
	assert(third._by_subset and third.get_node("AreaColour").selected == 1)
	await _join(2)
	assert(not _fish(third).is_checked(2))
	assert(third._master._state.title == upper.get_file())
	assert(_fish(third).get_metadata(0).frame == -1)
	scene._observe(1)
	var window = scene.get_node("Observer")
	var view = window.get_node("%SpatialView")
	assert(view._layers.size() == 2)
	var layer = view._layers[0]
	assert(layer._source == other.get_metadata(0).source_node)
	assert(not layer.visible and window.get_node("%BySubset").button_pressed)
	third._choose_shown(_fish(third).get_metadata(0).source_node, true)
	window.get_node("%BySubset").button_pressed = false
	await _settle()
	assert(layer.visible and state.shown and other.is_checked(2))
	assert(not third._by_subset and not panel._by_subset)
	assert(second.get_node("AreaColour").selected == 0)
	var previous_builds: int = view._builds
	panel.get_node("AreaColour").item_selected.emit(1)
	await _settle()
	assert(window.get_node("%BySubset").button_pressed and view._builds == previous_builds)
	assert(second._by_subset and third._by_subset)
	var upper_layer = view._layers[1]
	assert(upper_layer._styles._mapping.size() == 208)
	b._set_area_colour(2)
	var unmapped := _uploaded(layer)
	var upper_colours := _uploaded(upper_layer)
	var upper_count := 0
	for face in b.document._areas:
		var id: int = face.get_instance_id()
		var group = upper_layer._surfaces._by_id.get(id)
		if group:
			assert(group.parts[id].colour == face._colour)
			if face._colour != upper_layer._styles._area_colour("default"):
				upper_count += 1
	print("Upper B mapped surfaces ", upper_count)
	assert(upper_count > 0)
	assert(not layer.get_node("Areas").material_override.get_shader_parameter("by_depth"))
	var builds: int = view._builds
	var triangles: int = layer._face_builds
	var old := {}
	for note in layer._notes:
		old[note.path_id] = note.colour
	var stations: Dictionary = layer._station_colours.duplicate()
	# Simultaneous choices. P2 breaks the tie by slot.
	other.select(0)
	panel.get_node("Mapping").item_selected.emit(2)
	second.get_node("Mapping").item_selected.emit(0)
	await _settle()
	for editor in scene._editors:
		var row = _fish(editor.get_node("%sketches"))
		assert(row.get_metadata(0).frame == 0 and row.get_metadata(0).mapping.size() == 67)
		assert(editor._history._timeline.is_empty())
	var mapped := _uploaded(layer)
	assert(mapped != unmapped and _uploaded(upper_layer) == upper_colours)
	var changed := 0
	for note in layer._notes:
		if old[note.path_id] != note.colour:
			changed += 1
	var names := 0
	for station in stations:
		if stations[station] != layer._station_colours[station]:
			names += 1
	var areas := 0
	b._switch_sketch(other)
	b._set_area_colour(2)
	for face in b.document._areas:
		var id: int = face.get_instance_id()
		var group = layer._surfaces._by_id.get(id)
		if group:
			assert(group.parts[id].colour == face._colour)
			if face._colour != layer._styles._area_colour("default"):
				areas += 1
	print("Mapped surfaces ", areas, ", changed labels ", changed, ", stations ", names)
	assert(areas > 100 and changed > 100 and names > 100)
	# A remote mapping change should also repaint the active drawing.
	panel.get_node("Mapping").item_selected.emit(1)
	await _settle()
	assert(_uploaded(layer) == unmapped)
	panel.get_node("Mapping").item_selected.emit(0)
	await _settle()
	assert(_uploaded(layer) == mapped)
	assert(view._builds == builds and layer._face_builds == triangles)
	scene._editors[2].hide()
	second._choose_shown(layer._source, false)
	await _settle()
	assert(not layer.visible and not state.shown and not _fish(third).is_checked(2))
	assert(b.document == layer._doc and not b.world.visible and not second._editing)
	second._choose_shown(layer._source, true)
	assert(not second._editing)
	b._switch_sketch(other)
	var styles = b.get_node("%PlanSymbols")._styles
	b.get_node("%SubsetStyle").item_selected.emit(styles._choices.find("base500"))
	await _settle()
	assert(_fish(third).get_metadata(0).style == "base500")
	scene._editors[2].show()
	await process_frame
	assert(state.style == "base500" and layer._styles._active == "base500")
	assert(a.document == upper_state.doc and upper_state.style == "base250")
	assert(layer.visible and view._builds == builds)
	# Both project choices use key zero. Clearing the master preserves colour.
	panel._choose_master(null)
	await _settle()
	for sketches in [panel, second, third]:
		assert(sketches._master == null and sketches._by_subset)
		assert(sketches.get_node("AreaColour").selected == 1)
	for peer in _peers():
		assert(peer._timeline.is_empty() and peer._unsaved.is_empty())
	assert(window.get_node("%BySubset").button_pressed)
	# A newly opened master inherits the current project colour mode even
	# when the observing player's plan is stowed.
	b.hide()
	scene._editors[2].hide()
	await a._load_file(upper.get_base_dir().get_base_dir().path_join("1623-sketch.xml"))
	panel._choose_master(panel._editing.get_metadata(0).source_node)
	await _settle()
	await process_frame
	await process_frame
	assert(view._layers.size() == 3 and window._master == second._master)
	var master = view._layers[2]
	assert(master._source == second._master)
	var reduced: int = master._drawn
	assert(reduced < master._leg_ids.size())
	assert(not master.get_node("Areas").material_override.get_shader_parameter("by_depth"))
	panel._choose_shown(state.source_node, false)
	await _settle()
	assert(master._drawn > reduced and master._drawn < master._leg_ids.size())
	panel._choose_shown(upper_state.source_node, false)
	await _settle()
	assert(master._drawn == master._leg_ids.size())
	print("Master legs restored from ", reduced, " to ", master._drawn)
	panel._choose_shown(state.source_node, true)
	panel._choose_shown(upper_state.source_node, true)
	await _settle()
	assert(master._drawn == reduced)
	window._refresh()
	assert(view._layers[2]._drawn == reduced and window.get_node("%BySubset").button_pressed)
	print("ThreeEditors presentation, late join, shared visibility and 3D colours passed")
	quit()
