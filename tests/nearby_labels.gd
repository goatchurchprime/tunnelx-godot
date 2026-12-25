extends "spatial_labels.gd"

const Areas = preload("../addons/tunnelx/geometry/areas.gd")
const History = preload("../addons/tunnelx/editing/lamport_peer.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")
const Colours = preload("../addons/tunnelx/editor/plan_colours.gd")
const Subsets = preload("../addons/tunnelx/editor/subsets.gd")
const STATION := "1623.290.claw_crane.3"

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var doc := Reader.new().read(OS.get_cmdline_user_args()[0])
	Elevation.derive(doc)
	Areas._derive(doc)
	var source := OpenSketch.new(doc, "Fishface")
	root.add_child(source)
	var view := View.instantiate()
	root.add_child(view)
	view._rebuild([source], null)
	var layer = view._layers[0]
	var pool = view.get_node("Labels")
	var camera := Camera3D.new()
	camera.fov = 75
	camera.far = 5000
	root.add_child(camera)
	camera.current = true
	await process_frame
	var point: Vector3 = layer.to_global(layer._stations[STATION])
	for offset in [Vector3(0,1.5,-4.77), Vector3(2,3,-3.46)]:
		pool._reset()
		camera.position = point + offset
		camera.look_at(point)
		_track(pool, camera)
		print("Nearby nodes ", layer._near_nodes.size(), ", text ", layer._leaders.size(), ", Connectives ", layer._link_ids.size())
		assert(layer._link_ids and layer.get_node("Connectives").mesh)
		if DisplayServer.get_name() != "headless" and offset.x == 0:
			await _capture(pool)
	var history := History.new(doc)
	_check_edits(view, layer, pool, history)
	_check_mapping(view, layer)
	_check_leaders(history, view, layer, pool, camera)
	_check_overlap(layer, pool, camera)
	var copy := OpenSketch.new(doc, "Coincident master")
	root.add_child(copy)
	view._rebuild([source, copy], copy)
	camera.position = point + Vector3(0,1.5,-4.77)
	camera.look_at(point)
	pool._sync()
	assert(view._layers[0]._near_nodes and not view._layers[1]._near_nodes)
	view._layers[0].hide()
	view._mask()
	pool._sync()
	assert(not view._layers[0]._link_ids and view._layers[1]._near_nodes)
	pool.hide()
	assert(not view._layers[1].get_node("Connectives").mesh and not pool._active)
	print("Remasking two overlapping drawings and hiding labels passed")
	quit()

func _track(pool, camera: Camera3D) -> void:
	var base := camera.basis
	var previous := {}
	var changes := 0
	var station_frames := 0
	var costs := []
	for i in 81:
		camera.basis = base * Basis(Vector3.UP, deg_to_rad(0.5 * sin(i * PI / 20)))
		var start := Time.get_ticks_usec()
		pool._process(1.0 / 90)
		costs.append(Time.get_ticks_usec() - start)
		var current := {}
		for id in pool._active:
			var label: Label3D = pool._active[id]
			current[id] = true
			if label.text == STATION:
				station_frames += 1
			if i and not previous.has(id):
				changes += 1
		for id in previous:
			if not current.has(id):
				changes += 1
		previous = current
	costs.sort()
	print("Membership changes ", changes, ", median us ", costs[40], ", p95 us ", costs[76], ", mean us ", float(costs.reduce(func(a,b): return a+b)) / costs.size())
	assert(changes == 0 and station_frames == 81 and pool._slots.size() <= 64)

func _capture(pool) -> void:
	for depth in [true, false]:
		for label in pool._active.values():
			label.no_depth_test = not depth
		await process_frame
		await RenderingServer.frame_post_draw
		var path := "user://claw-depth.png" if depth else "user://claw-unclipped.png"
		root.get_texture().get_image().save_png(path)
		print(ProjectSettings.globalize_path(path))
	for label in pool._active.values():
		label.no_depth_test = false

func _check_edits(view, layer, pool, history) -> void:
	var doc = layer._doc
	var mesh = layer.get_node("Connectives")
	var old: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var id = layer._link_ids.keys().front()
	var path = doc._paths_by_id[id]
	var moved := Edit._copy(doc, path)
	moved.points.insert(1, (path.points[0] + path.points[1]) * 0.5 + Vector2(1, 2))
	var edit := Edit.new()
	edit._replace(doc, path._index, moved)
	edit._apply(doc)
	Areas._repair(doc, Elevation._repair(doc))
	history._commit("Bend Connective", {}, {})
	view._process(0)
	pool._sync()
	assert(mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] != old)
	history._reverse(false)
	view._process(0)
	pool._sync()
	assert(mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] == old)
	layer.get_node("Centreline").hide()
	pool._sync()
	assert(not layer._near_nodes and not mesh.mesh)
	layer.get_node("Centreline").show()
	pool._sync()
	assert(mesh.mesh)
	print("Nearby Connective edit, undo and hiding survey passed")

func _check_mapping(view, layer) -> void:
	var panel := Subsets.new()
	panel._styles = layer._styles
	var colours := Colours.new()
	var doc = layer._doc
	var face
	for item in doc._areas:
		if item.boundary and Array(item.boundary).all(func(i): return "coconutshy" in doc.paths[absi(i)-1]._subsets):
			face = item
			break
	assert(face)
	for key in ["red", "blue"]:
		layer._styles._mapping = {"coconutshy": key}
		colours._face(face, doc.paths, 0, panel)
		layer._survey({})
		view._mask()
		print(key, " fill ", face._colour.to_html(), ", station ", layer._station_colours[STATION].to_html())
		assert(face._colour.to_html() == ("e5334488" if key == "red" else "5555ff88"))
		assert(layer._station_colours[STATION].to_html() == ("b50023ff" if key == "red" else "0033ffff"))
	panel.free()

func _check_leaders(history, view, layer, pool, camera: Camera3D) -> void:
	layer.get_node("Centreline").hide()
	for note in layer._notes:
		if not note.text.contains("Daddy Will"):
			continue
		camera.position = layer.to_global(note.point) + Vector3(0, 6, 5)
		camera.look_at(layer.to_global(note.point))
		pool._sync()
		assert(pool._active.has(note.id) and layer._link_ids.has(note.path_id))
		for id in layer._link_ids:
			assert(pool._active.has(layer._doc._paths_by_id[id].get_instance_id()))
		var doc = layer._doc
		var node: int = doc._paths_by_id[note.path_id].start
		var pos: Vector2 = doc.positions[node] + Vector2(0.3, 0.1)
		var mesh = layer.get_node("Connectives")
		var old: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var edit := Edit.new()
		for i in doc._nodes[node]._indices():
			var moved := Edit._copy(doc, doc.paths[i])
			if moved.start == node:
				moved.points[0] = pos
			if moved.finish == node:
				moved.points[-1] = pos
			edit._replace(doc, i, moved)
		edit._node(node, pos, doc.heights.get(node), doc.surveyed.get(node))
		edit._apply(doc)
		Areas._repair(doc, Elevation._repair(doc))
		history._commit("Move text endpoint", {}, {})
		for undo in [false, true]:
			if undo:
				history._reverse(false)
			view._process(0)
			pool._sync()
			var id = doc._paths_by_id[note.path_id].get_instance_id()
			var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			assert(layer._link_ids.size() == 1 and pool._active.has(id))
			assert(pool._active[id].global_position.is_equal_approx(layer.to_global(vertices[0])))
			assert((vertices == old) == undo)
		print("Moved text and leader, then restored both with undo")
		return
	assert(false)

func _check_overlap(layer, pool, camera: Camera3D) -> void:
	# Two previously separated billboards collide after a move. The loser
	# should remain briefly, then leave even if the camera stops completely.
	var a: Dictionary = layer._notes[0].duplicate()
	a.erase("path_id")
	a.major = false
	a.metres = 0.3
	a.point = Vector3(0,0,-10)
	a.align = Vector2(0.5,0.5)
	a.extent = Vector2(4,1)
	var b := a.duplicate()
	b.id = -1
	b.point = Vector3(4,0,-20)
	layer._notes = [a,b]
	pool._reset()
	camera.transform = Transform3D.IDENTITY
	pool._process(0.13)
	assert(pool._active.size() == 2)
	camera.position.x = -4
	pool._process(0.13)
	assert(pool._active.size() == 2 and pool._overlap.has(b.id))
	pool._process(0.13)
	assert(pool._active.size() == 2)
	pool._process(0.13)
	assert(pool._active.size() == 1 and pool._active.has(a.id))
	print("Temporary overlap and stationary expiry passed")
