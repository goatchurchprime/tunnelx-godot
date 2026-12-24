extends RefCounted

const View = preload("../addons/tunnelx/spatial/SpatialView.tscn")
const Presentation = preload("../addons/tunnelx/spatial/presentation.gd")

static func _attach(editor):
	var view = View.instantiate()
	editor.add_child(view)
	for source in editor.get_node("%OpenSketches").get_children():
		if source._state.doc == editor.document:
			view._rebuild([source], null)
			return view
	assert(false)
	return null

# Compare primitive multisets, preserving duplicates but ignoring group order.
static func _count(counts: Dictionary, points: PackedVector3Array, stride: int) -> void:
	for i in range(0, points.size(), stride):
		var key := Array(points.slice(i, i + stride))
		key.sort()
		counts[key] = counts.get(key, 0) + 1

static func _check(view) -> void:
	var layer = view._layers[0]
	var doc = layer._doc
	assert(view._builds == 1 and not layer._faces and not layer._pending)
	var floor_z: float = (view._low - 1) * 10
	var lines := PackedVector3Array()
	for p in doc.paths:
		if p.style in ["centreline", "connective", "invisible"] or p._elevation_centreline:
			continue
		var known: bool = doc.heights.has(p.start) and doc.heights.has(p.finish)
		Presentation._append(lines, p, doc.heights[p.start] if known else floor_z,
				doc.heights[p.finish] if known else floor_z)
	var faces := Presentation.Areas._snapshot(doc)
	var mesh := Presentation.AreaFill._surface_mesh(doc, faces, floor_z)
	for face in faces:
		face.free()
	for node in [layer.get_node("Paths"), layer.get_node("Areas")]:
		var stride := 2 if node.name == "Paths" else 3
		var actual := {}
		var expected := {}
		for group in [node] + node.get_children():
			if group.mesh:
				_count(actual, group.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], stride)
		if stride == 2:
			_count(expected, lines, stride)
		elif mesh:
			_count(expected, mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], stride)
		assert(actual == expected, "%s primitives differ, %s vs %s" % [node.name, actual.size(), expected.size()])
