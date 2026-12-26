extends SceneTree

const Layout = preload("../addons/tunnelx/geometry/symbol_layout.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Fill = preload("../addons/tunnelx/rendering/area_fill.gd")

func _initialize() -> void:
	call_deferred("_run")

func _square(x: float, y: float, side: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x,y), Vector2(x,y+side), Vector2(x+side,y+side), Vector2(x+side,y)])

func _coverage(parts: Array) -> float:
	var total := 0.0
	for part in parts:
		var triangles := Fill._triangles(part.points)
		for i in range(0, triangles.size(), 3):
			total += absf((triangles[i+1] - triangles[i]).cross(triangles[i+2] - triangles[i])) / 2
	return total

func _geometry(plan) -> void:
	var ring := _square(0, 0, 10)
	ring.append(Vector2.ZERO)
	var hole := _square(3, 3, 4)
	hole.reverse()
	ring.append_array(hole)
	ring.append(hole[0])
	var areas := {0: {"points": ring}}
	assert(Layout._inside(_square(1,1,1), areas))
	assert(not Layout._inside(_square(2,2,6), areas))
	assert(not Layout._touches(_square(4,4,2), areas))
	var tiles := {0: {"points": _square(0,0,10)}, 1: {"points": _square(10,0,10)}}
	assert(Layout._inside(_square(9,1,2), tiles))
	var layout := Layout.new()
	var rock := _square(1,1,1)
	assert(layout._accept(rock, areas, "no-overlap"))
	assert(not layout._accept(rock, areas, "no-overlap"))
	assert(layout._accept(rock, {2: areas[0]}, "no-overlap"))
	assert(layout._accept(rock, areas, "allowed-outside"))
	assert(not layout._accept(rock, areas, "allowed-outside-no-overlap"))
	assert(layout._accept(_square(-3,0,1), areas, "allowed-outside-no-overlap"))
	assert(not layout._accept(_square(-3,1,1), areas, "no-overlap"))
	assert(layout._accept(_square(-1,4,2), areas, "trim"))
	assert(not layout._accept(_square(4,4,1), areas, "trim"))
	var parts := []
	plan._Ink._append(parts, Transform2D.IDENTITY, {"strokes": [_square(-1,-1,12)]}, true, areas)
	assert(is_equal_approx(_coverage(parts), 84.0))
	parts.clear()
	var stroke := PackedVector2Array([Vector2(-2,5), Vector2(12,5)])
	plan._Ink._append(parts, Transform2D.IDENTITY, {"strokes": [stroke]}, false, areas, plan._width)
	assert(absf(_coverage(parts) - plan._width * 6) < 0.001)
	# A necklace follows distance along a bent polyline, including the final node.
	var points := PackedVector2Array([Vector2(0,0), Vector2(3,0), Vector2(3,5)])
	var sketch := {"axis": PackedVector2Array([Vector2.ZERO, Vector2.RIGHT]), "footprint": PackedVector2Array()}
	var attrs := {"name": "test", "position": "alongpath_even", "multiplicity": "fill", "scale": "fixed", "axisscale": "2"}
	var job := layout._job(0, points, {}, attrs, sketch)
	var copies := []
	while layout._next(job, copies):
		pass
	assert(copies.size() == 5)
	assert((copies[2].transform * Vector2.RIGHT).is_equal_approx(Vector2(3,1)))
	assert((copies[4].transform * Vector2.RIGHT).is_equal_approx(Vector2(3,5)))

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var plan = scene.get_node("%PlanSymbols")
	_geometry(plan)
	var before := Writer._encode(doc)
	var heights: Dictionary = doc.heights.duplicate()
	var button = scene.get_node("%Symbols")
	assert(not button.disabled)
	assert(doc._areas_ready and scene._areas == doc._areas)
	scene.get_node("%Update").get_popup().id_pressed.emit(1)
	assert(not plan._laid_out)
	if doc.paths.size() == 11212:
		scene.camera.focus = Vector3(94.8,0,-183)
		scene.camera.size = 6
		scene.camera._update_pose()
		button.pressed.emit()
		print("View ", scene.get_node("%Status").text)
		assert(plan._laid_out[2839] > 20 and not plan._laid_out.has(10508))
		var local: Array = plan._items[2839].duplicate()
		scene.get_node("%Update").get_popup().id_pressed.emit(4)
		print("All ", scene.get_node("%Status").text)
		assert(plan._items[2839] == local)
		assert(plan._laid_out[2547] > 4 and plan._laid_out[10508] > 100)
		assert(plan._laid_out[11208] > 100 and plan._laid_out.size() > 750)
		var sample: Vector2 = plan._items[10508][0].points[0]
		assert(plan._hit(10508, sample, 0.1))
		assert(not plan._hit(10508, sample + Vector2(10000,0), 0.1))
		await process_frame
		scene._stroke(1)
		assert(plan._items[2839] != local)
		scene._stroke(-1)
		assert(plan._items[2839] == local)
		scene.get_node("%Update").get_popup().id_pressed.emit(1)
		assert(plan._items[2839] == local and plan._laid_out.size() > 750)
	assert(heights == doc.heights and before == Writer._encode(doc))
	assert(scene._history._target(false) < 0)
	if doc.paths.size() == 11212:
		var kept = plan._items[2839]
		var placed: int = plan._laid_out.size()
		scene._change_style(1)
		scene._draw_click(Vector2(100000,100000), -1, false, false)
		scene._draw_click(Vector2(100010,100000), -1, true, false)
		scene._back()
		assert(plan._laid_out.size() == placed and is_same(plan._items[2839], kept))
		scene._selected.assign([10508])
		scene._publish_selection()
		scene._reflect()
		assert(not plan._laid_out.has(10508) and plan._laid_out.size() > 0)
		scene._stroke(1)
	print("Symbol layout, overlaps, chains, area union and hole clipping passed")
	quit()
