extends RefCounted

# Compare after timing so a full layout cannot affect the benchmark.
static func _check(editor) -> void:
	var doc = editor.document
	var nodes = editor.get_node("%PlanNodes")
	var labels = editor.get_node("%PlanLabels")
	var symbols = editor.get_node("%PlanSymbols")
	var fresh_nodes = nodes.get_script().new()
	fresh_nodes._width = nodes._width
	fresh_nodes._load_nodes(doc.positions)
	assert(fresh_nodes._ranks == nodes._ranks)
	fresh_nodes.free()
	var visible := {}
	for path in doc.paths:
		if editor._visible_path(path) and editor.get_node("%subs")._matches(path):
			visible[path.start] = true
			visible[path.finish] = true
	assert(visible == nodes._visible_ids)
	var w = editor.world
	assert(w._lines.size() + w._legs.size() == doc.paths.size())
	assert(w._faces.size() == doc._areas.size())
	var fills := {}
	for face in doc._areas:
		var group = w._faces[face.get_instance_id()]
		fills.get_or_add(group, []).append(face)
	var rank := -1.0
	for group in fills:
		assert(group.sorting_offset > rank)
		rank = group.sorting_offset
		var expected = w.Fill._mesh(fills[group], false, doc.paths, w._tolerance)
		assert((expected == null) == (group.mesh == null))
		if expected:
			assert(expected.surface_get_arrays(0) == group.mesh.surface_get_arrays(0))
	for path in doc.paths:
		assert(w._slots.has(path._path_id))
		if path.style == "centreline":
			assert(w._legs.has(path._path_id))
		else:
			assert(w._parts[w._lines[path._path_id]].has(path._path_id))
	for item in w._parts:
		var batch = w.Batch.new()
		batch._tolerance = w._tolerance
		for id in w._parts[item]:
			var path = doc._paths_by_id[id]
			assert(item.get_parent().name == w._layer(path.style))
			var first: int = batch.vertices.size()
			batch.add(path, doc.heights.get(path.start, 0), doc.heights.get(path.finish, 0), w._slots[id])
			var part = w._parts[item][id]
			assert(part.colours == batch.colours.slice(first))
			assert(part.directions == batch.directions.slice(first))
			assert(part.distances == batch.distances.slice(first))
		var arrays = item.mesh.surface_get_arrays(0)
		assert(arrays[Mesh.ARRAY_VERTEX] == batch.vertices)
		assert(arrays[Mesh.ARRAY_CUSTOM0] == batch.styles)
		assert(arrays[Mesh.ARRAY_INDEX] == batch.indices)
	var fresh_labels = labels.get_script().new()
	fresh_labels._styles = labels._styles
	fresh_labels._layout_engine._fonts = labels._layout_engine._fonts
	fresh_labels._load_labels(doc)
	assert(fresh_labels._items == labels._items)
	fresh_labels.free()
	var fresh_symbols = symbols.get_script().new()
	fresh_symbols._styles = symbols._styles
	fresh_symbols._load_symbols(doc)
	assert(fresh_symbols._items == symbols._items and fresh_symbols._missing == symbols._missing)
	fresh_symbols.free()
	print("Marker ranks, visibility, labels and symbols match a fresh plan")
