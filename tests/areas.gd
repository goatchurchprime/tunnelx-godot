extends SceneTree

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Areas = preload("../addons/tunnelx/geometry/areas.gd")
const Fill = preload("../addons/tunnelx/rendering/area_fill.gd")

func _initialize() -> void:
	call_deferred("_run")

func _path(doc: Sketch, a: int, b: int, style := "wall", effect := "") -> void:
	var p := doc._new_path()
	p.start = a
	p.finish = b
	p.style = style
	p._area_signal = effect
	p.points = PackedVector2Array([doc.positions[a], doc.positions[b]])
	doc._append_path(p)

func _coverage(points: PackedVector2Array) -> float:
	return _triangle_area(Fill._triangles(points))

func _triangle_area(triangles: PackedVector2Array) -> float:
	var total := 0.0
	for i in range(0, triangles.size(), 3):
		var a := triangles[i]
		var b := triangles[i + 1]
		var c := triangles[i + 2]
		total += absf((b - a).cross(c - a)) / 2
	return total

func _pick(scene, point: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	click.shift_pressed = true
	click.position = scene.camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
	scene._inspect(click)

func _slopes() -> void:
	var doc := Sketch.new()
	for point in [Vector2.ZERO, Vector2(10, 10), Vector2(10, 0), Vector2(0, 10)]:
		doc.positions[doc.positions.size()] = point
	doc.heights = {0: 0.0, 1: 30.0, 2: 5.0, 3: 20.0}
	_path(doc, 0, 1)
	doc._detach(doc.paths[0])
	doc.paths[0].points.insert(1, Vector2(0, 2))
	doc._attach(doc.paths[0], 0)
	doc._finish_edit()
	_path(doc, 1, 2)
	_path(doc, 2, 0)
	_path(doc, 0, 3)
	_path(doc, 3, 1)
	var forward := Fill._contour(doc, [1, 2, 3])
	var reverse := Fill._contour(doc, [-1, 4, 5])
	assert(forward[1] == reverse[1])
	assert(is_equal_approx(forward[1].y, 30.0 * 2 / (2 + sqrt(164))))
	assert(Fill.sloping_mesh(doc, []) == null)
	for boundary in [[1, 2, 3], [-1, 4, 5]]:
		var face := Sketch.OneArea.new()
		face.boundary.assign(boundary)
		var mesh := Fill.sloping_mesh(doc, [face])
		var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		assert(vertices.has(forward[1] * 0.1))
		assert(face.triangles.is_empty())
		face.free()


func _run() -> void:
	_slopes()
	# An inner square attached by a two-way bridge, with a rock signal.
	var doc := Sketch.new()
	var points := [Vector2(0,0), Vector2(0,10), Vector2(10,10), Vector2(10,0),
		Vector2(2,2), Vector2(2,8), Vector2(8,8), Vector2(8,2), Vector2(5,5), Vector2(4,1)]
	for i in points.size():
		doc.positions[i] = points[i]
		doc.heights[i] = 10.0
	for i in 4:
		_path(doc, i, (i + 1) % 4)
		_path(doc, i + 4, (i + 1) % 4 + 4)
	_path(doc, 0, 4, "invisible")
	_path(doc, 4, 8, "connective", "rock")
	_path(doc, 0, 9, "detail")
	doc.heights[9] = 999
	var faces := Areas._derive(doc)
	assert(faces.size() == 1 and faces[0].z == 10)
	assert(faces[0].boundary.size() == 10 and faces[0].roots.is_empty())
	assert(_coverage(faces[0].points) == 64)
	assert(Fill._plan_triangles(faces[0].points) == Fill._triangles(faces[0].points))
	# A sloped plane with a hole. Band cuts must follow the same plane
	# and the world mesh must not change the cached plan geometry.
	for i in 8:
		doc.heights[i] = points[i].x + 2 * points[i].y
	var plan: PackedVector3Array = Fill._mesh(faces).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var vertices: PackedVector3Array = Fill.sloping_mesh(doc, faces).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var area := 0.0
	for i in range(0, vertices.size(), 3):
		area += absf((vertices[i+1] - vertices[i]).cross(vertices[i+2] - vertices[i]).y) / 2
	for v in vertices:
		assert(is_equal_approx(v.y, v.x + 2 * v.z))
	assert(is_equal_approx(area, 0.64))
	assert(plan == Fill._mesh(faces).surface_get_arrays(0)[Mesh.ARRAY_VERTEX])
	doc.paths[9]._area_signal = "hole"
	faces = Areas._derive(doc)
	assert(faces.size() == 2)
	assert(faces.any(func(f): return f.effect == 2 and f.roots == [10]))
	var crossing := PackedVector2Array([points[0], points[2], points[1], points[3]])
	assert(_coverage(crossing) == 50)
	assert(Fill._plan_triangles(crossing) == Fill._triangles(crossing))
	# No interior node at this crossing. Only the departure angle matters.
	doc._detach(doc.paths[9])
	doc.paths[9].points.insert(1, Vector2(12,12))
	doc._attach(doc.paths[9], 9)
	doc._finish_edit()
	assert(Areas._derive(doc).any(func(f): return f.effect == 2 and f.roots == [10]))
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var args := OS.get_cmdline_user_args()
	if args and FileAccess.get_sha256(args[0]) == "e6365001d324aec33b07a7de3856163523609c7b00917105be5bbb5b74aed654":
		scene.get_node("%Update").get_popup().id_pressed.emit(1)
		_check_fishface(scene._areas)
		_check_fills(scene._areas)
		_check_links(scene.document)
		assert(absf(scene.document.heights[5645] + 3271.52788) < 0.001)
	_edit_areas(scene)
	_remote_heights(scene)
	scene._start_document(doc, "Test")
	var layer = scene.world.get_node("AreaFill")
	assert(layer.get_child_count() == 1 and scene._areas.size() == 2)
	Areas._reheight(doc)
	var previous = doc.heights.get(0)
	doc.heights[0] = 30
	scene.get_node("%Update").get_popup().id_pressed.emit(1)
	assert(layer.get_child_count() == 1 and layer.visible and scene._areas.size() == 2)
	assert(doc.heights[0] == 30 and scene._history._target(false) < 0)
	assert("user://diagnostics/" in scene.get_node("%Status").text)
	if previous == null:
		doc.heights.erase(0)
	else:
		doc.heights[0] = previous
	scene.get_node("%Display").get_popup().id_pressed.emit(5)
	assert(not layer.visible and not scene.get_node("%AreaKey").visible)
	scene.get_node("%Update").get_popup().id_pressed.emit(1)
	assert(not layer.visible and layer.get_child_count() == 1 and not scene.get_node("%AreaKey").visible)
	assert("No discrepancies" in scene.get_node("%Status").text)
	scene.get_node("%Display").get_popup().id_pressed.emit(5)
	scene.get_node("%Colour").item_selected.emit(1)
	assert(scene.get_node("%AreaKey").visible)
	scene.get_node("%Colour").item_selected.emit(0)
	assert(not scene.get_node("%AreaKey").visible)
	assert(Fill._subset_colour(["red", "blue"]) == Color("5555ff88"))
	var grid = scene.get_node("%DisplayIcons")
	assert(grid.get_node("Areas").button_pressed)
	for name in ["Nodes", "Splines", "Whiskers", "Background"]:
		var button = grid.get_node(name)
		var before: bool = button.button_pressed
		button.pressed.emit()
		assert(button.button_pressed != before)
		button.pressed.emit()
		assert(button.button_pressed == before)
	grid.get_node("Stripe").pressed.emit()
	assert(scene._fill.get_shader_parameter("stripes"))
	assert(layer.mesh and not layer.get_child(0).visible)
	var preview = weakref(layer.mesh)
	await create_timer(1.35).timeout
	assert(scene._fill.get_shader_parameter("stripes"))
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(3, 1)
	scene._inspect(motion)
	await process_frame
	assert(scene._fill.get_shader_parameter("stripes") and layer.mesh == preview.get_ref())
	scene.camera.focus += Vector3.RIGHT
	scene.camera._update_pose()
	await process_frame
	await process_frame
	assert(not scene._fill.get_shader_parameter("stripes"))
	assert(not layer.mesh and not preview.get_ref() and layer.get_child(0).visible)
	scene._fit()
	# Choose the destination first. Both faces are outside the subset.
	var panel = scene.get_node("%subs")
	panel._items.red.select(0)
	scene._subset_selection()
	assert(panel._direct == PackedStringArray(["red"]))
	assert(scene._areas.all(func(face): return not face._visible))
	assert(not layer.get_child(0).mesh)
	_pick(scene, Vector2(5,5))
	assert(scene._selected_area >= 0)
	var target: Sketch.OneArea = scene._areas[scene._selected_area]
	assert(target.effect == 2 and scene._mask.get_pixel(9, 0).r == 1)
	assert(not scene.get_node("%AddSubset").disabled)
	grid.get_node("Stripe").pressed.emit()
	assert(scene._fill.get_shader_parameter("stripes"))
	scene.get_node("%AddSubset").pressed.emit()
	assert(not scene._fill.get_shader_parameter("stripes"))
	assert(target._visible and "red" in doc.paths[9]._subsets)
	assert(layer.get_child(0).mesh.surface_get_array_len(0) == target.triangles.size())
	assert(panel._direct == PackedStringArray(["red"]))
	scene._back()
	assert(not target._visible and "red" not in doc.paths[9]._subsets)
	scene._clear_subset_selection()
	_pick(scene, Vector2(5,5))
	assert(scene._selected_area >= 0 and scene._areas[scene._selected_area].effect == 2)
	assert(scene._selected.is_empty() and scene.get_node("%Delete").disabled)
	assert(scene._mask.get_pixel(9, 0).r == 1)
	_pick(scene, Vector2(1,5))
	assert(scene._areas[scene._selected_area].effect == 0)
	assert(scene._mask.get_pixel(9, 0).r == 0)
	scene._clear_selection()
	var original_mesh = layer.get_child(0).mesh
	scene._draw_click(Vector2(15,12), -1, false, false)
	scene._draw_click(Vector2(18,17), -1, true, false)
	assert(layer.get_child(0).mesh == original_mesh and scene._areas.size() == 2)
	scene._back()
	assert(layer.get_child(0).mesh == original_mesh)
	scene._clear_selection()
	scene._selected.assign([0])
	scene._publish_selection()
	scene._reflect()
	assert(layer.get_child_count() == 1 and scene._areas.size() == 2 and scene._areas.any(func(f): return f.effect == 2))
	# Two overlapping loops with separate node IDs. Remove the earlier
	# one and reselect the survivor after its path indices have changed.
	var loops := Sketch.new()
	for i in 8:
		loops.positions[i] = points[i]
	for i in 4:
		_path(loops, i, (i + 1) % 4)
	for i in 4:
		_path(loops, 4 + i, 4 + (i + 1) % 4)
	scene._start_document(loops, "Overlap")
	scene.get_node("%Update").get_popup().id_pressed.emit(1)
	_pick(scene, Vector2(5,5))
	var first = scene._selected_area
	_pick(scene, Vector2(5,5))
	assert(first >= 0 and scene._selected_area >= 0 and first != scene._selected_area)
	_pick(scene, Vector2(5,5))
	assert(scene._selected_area == first)
	scene._clear_selection()
	var survivor: Sketch.OneArea = scene._areas[1]
	var cached := survivor.triangles
	var survivor_group = scene.world._faces[survivor.get_instance_id()]
	scene._selected.assign([0])
	scene._delete_selected()
	assert(scene._areas[0] == survivor and survivor.triangles == cached)
	assert(scene.world._faces[survivor.get_instance_id()] == survivor_group)
	assert(survivor_group.mesh.surface_get_array_len(0) == cached.size())
	_check_links(loops)
	_pick(scene, Vector2(5,5))
	assert(scene._areas.size() == 1 and scene._selected_area == 0)
	assert(scene._mask.get_pixel(3,0).r == 1 and scene._mask.get_pixel(2,0).r == 0)
	_pick(scene, Vector2(12,12))
	assert(scene._selected_area == -1)
	scene._back()
	assert(scene._areas.size() == 2 and survivor in scene._areas)
	_check_links(loops)
	print("Area traversal, holes, crossings and editor tests passed")
	quit()

# Reference from TunnelX OneSketch.MakeAutoAreas on fishfacerazor3.xml.
# Rotate each refpathsub to its lowest signed path, retain direction, and
# include iareapressig and every Connective in connpathrootscen (with repeats).
func _check_fishface(faces: Array) -> void:
	assert(faces.size() == 893)
	var lines := PackedStringArray()
	for face in faces:
		var edges: Array = face.boundary
		var start := edges.find(edges.min())
		var ring := edges.slice(start) + edges.slice(0, start)
		var roots: Array = face.roots.map(func(id): return absi(id))
		roots.sort()
		lines.append("%s|%d|%s" % [",".join(ring), face.effect, ",".join(roots)])
	lines.sort()
	assert("\n".join(lines).sha256_text() == "d22a405354be75f1db33c337ae5c5229c7a3e3c8fa6b8d44baaabe3bceeaca59")
	print("All 893 Fishface boundaries, area signals and Connective lists match Java")

# Cancelling triangle interiors must leave exactly the original outline.
# Bands split boundary edges, so compare those to the original sweep directly.
func _edge(edges: Dictionary, a: Vector2, b: Vector2) -> void:
	var key := Vector4(a.x, a.y, b.x, b.y) if a < b else Vector4(b.x, b.y, a.x, a.y)
	if not edges.erase(key):
		edges[key] = true

func _check_fills(faces: Array) -> void:
	var native := 0
	var count := 0
	for face in faces:
		var points: PackedVector2Array = face._plan_points
		var tris: PackedVector2Array = face.triangles
		assert(points == face.points)
		count += tris.size() / 3
		var reference := Fill._triangles(points)
		if tris == reference:
			continue
		assert(not Fill._crosses(points))
		var edges := {}
		var perimeter := 0.0
		for i in points.size():
			_edge(edges, points[i - 1], points[i])
			perimeter += points[i - 1].distance_to(points[i])
		for i in range(0, tris.size(), 3):
			_edge(edges, tris[i], tris[i + 1])
			_edge(edges, tris[i + 1], tris[i + 2])
			_edge(edges, tris[i + 2], tris[i])
		assert(edges.is_empty())
		# The sweep rounds interpolated edge cuts to float32 sketch coordinates.
		assert(absf(_triangle_area(tris) - _triangle_area(reference)) <= 0.0005 * perimeter)
		native += 1
	assert(native > 750)
	print("Fishface plan coverage passed, ", native, " native faces, ", count, " triangles")

func _check_links(doc: Sketch) -> void:
	var fresh := Areas._snapshot(doc)
	assert(doc._areas.size() == fresh.size())
	for i in fresh.size():
		var a: Sketch.OneArea = doc._areas[i]
		var b: Sketch.OneArea = fresh[i]
		assert(a.walk == b.walk and a.boundary == b.boundary and a.roots == b.roots)
		assert(a.points == b.points and a.effect == b.effect and a.z == b.z)
		for edge in a.walk:
			var p := doc.paths[absi(edge) - 1]
			assert((p.karight if edge > 0 else p.kaleft) == a)
		for edge in a.roots:
			var p := doc.paths[absi(edge) - 1]
			assert((p.kaleft if edge > 0 else p.karight) == a)
		b.free()
	for path in doc.paths:
		for side in [path.kaleft, path.karight]:
			assert(side == null or (is_instance_valid(side) and side in doc._areas))

func _edit_areas(scene) -> void:
	var doc := Sketch.new()
	doc.positions = {0: Vector2.ZERO, 1: Vector2(0, 10), 2: Vector2(10, 10), 3: Vector2(10, 0)}
	for i in 3:
		_path(doc, i, i + 1)
	scene._start_document(doc, "Live areas")
	assert(scene._areas.is_empty())
	scene._select_style(1)
	scene._draw_click(doc.positions[3], 3, false, false)
	scene._draw_click(doc.positions[0], 0, true, false)
	assert(scene._areas.size() == 1)
	_check_links(doc)
	scene._draw_click(doc.positions[0], 0, false, false)
	scene._draw_click(doc.positions[2], 2, true, false)
	var diagonal := doc.paths[-1]
	assert(scene._areas.size() == 2 and diagonal.kaleft and diagonal.karight)
	assert(diagonal.kaleft != diagonal.karight)
	var menu = scene.get_node("%Update").get_popup()
	var left := diagonal.kaleft
	left.boundary.push_back(left.boundary.pop_front())
	menu.id_pressed.emit(1)
	assert("No discrepancies" in scene.get_node("%Status").text)
	left.boundary.push_front(left.boundary.pop_back())
	diagonal.kaleft = null
	menu.id_pressed.emit(1)
	assert("1 discrepancy" in scene.get_node("%Status").text and not diagonal.kaleft)
	diagonal.kaleft = left
	_check_links(doc)
	scene._back()
	assert(scene._areas.size() == 1 and not diagonal.kaleft and not diagonal.karight)
	scene._redo()
	_check_links(doc)
	scene._change_style(7)
	assert(diagonal.style == "connective" and scene._areas.size() == 1)
	_check_links(doc)
	scene._clear_selection()
	scene._selected_area = 0
	scene._publish_selection()
	scene._apply_signal(4, "rock", 0.0, "")
	assert(scene._selected_area == -1)
	assert(scene._areas.is_empty() and not diagonal.kaleft and not diagonal.karight)
	scene._apply_signal(4, "hole", 0.0, "")
	assert(scene._areas.size() == 1 and scene._areas[0].effect == 2)
	_check_links(doc)
	scene.get_node("%Update").get_popup().id_pressed.emit(0)
	_check_links(doc)

# Alter a remote Connective. The ring stays intact while its height changes.
func _remote_heights(scene) -> void:
	var doc := Sketch.new()
	doc.positions = {0: Vector2.ZERO, 1: Vector2(0, 100), 2: Vector2(100, 100),
		3: Vector2(100, 0), 4: Vector2(-10, 0), 5: Vector2(-20, 0)}
	for i in 4:
		_path(doc, i, (i + 1) % 4)
	_path(doc, 4, 0, "connective")
	_path(doc, 5, 4, "connective")
	doc.surveyed[5] = 100.0
	scene._start_document(doc, "Remote Z")
	scene.camera.size = 12.0
	var face: Sketch.OneArea = doc._areas[0]
	var coords = scene.get_node("%Coordinates")
	var point := Vector2(50,50)
	assert(coords._sample(doc, point)[0] == "Area mean")
	assert(is_equal_approx(face.z, 100.0))
	scene._apply_signal(5, "zsetrelative", 30.0, "")
	assert(doc._areas[0] == face and is_equal_approx(face.z, 130.0))
	assert(is_equal_approx(coords._sample(doc, point)[1], 130.0))
	_check_links(doc)
	scene._apply_signal(5, "dropdown", 0.0, "")
	assert(not doc.heights.has(0) and coords._sample(doc, point)[1] == null)
	_check_links(doc)
