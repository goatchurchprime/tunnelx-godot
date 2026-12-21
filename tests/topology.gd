extends SceneTree

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")

var scene
var doc: Sketch

func _initialize() -> void:
	call_deferred("_run")

func _path(a: int, b: int, points: Array, style := "wall") -> Sketch.Stroke:
	var p := Sketch.Stroke.new()
	p.start = a
	p.finish = b
	p.style = style
	p.points = PackedVector2Array(points)
	doc.paths.append(p)
	doc.positions[a] = points[0]
	doc.positions[b] = points[-1]
	return p

func _select(ids: Array) -> void:
	scene._clear_selection()
	scene._selected.assign(ids)
	scene._publish_selection()

func _mouse(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.ctrl_pressed = true
	event.shift_pressed = true
	event.position = scene.camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
	scene._inspect(event)

func _press(name: String) -> void:
	var button = scene.get_node("%" + name)
	assert(not button.disabled)
	var click := InputEventMouseButton.new()
	click.position = button.get_global_rect().get_center()
	click.global_position = click.position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	root.push_input(click)
	click.pressed = false
	root.push_input(click)

func _run() -> void:
	root.size = Vector2i(1280, 800)
	scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	doc = scene.document
	var original := doc.paths[2]
	var old_heights := doc.heights.duplicate()
	_select([2])
	_mouse(Vector2(20, -5), true)
	_mouse(Vector2(27, 8), false)
	assert(doc.paths.size() == 5 and scene._draft == null and doc.positions.size() == 6)
	_mouse(Vector2(20, -5), true)
	_mouse(Vector2(20, -5), false)
	assert(doc.paths.size() == 6 and doc.paths[2].finish == doc.paths[5].start)
	assert(scene._draft._start == 6)
	assert(doc.paths[2].points.size() == 2 and doc.paths[5].points.size() == 2)
	assert(doc.paths[5]._subsets == original._subsets)
	scene._back()
	_select([2, 5])
	_press("Fuse")
	assert(doc.paths.size() == 5 and doc.paths[2].points == original.points)
	assert(doc.heights == old_heights)
	scene._back()
	assert(doc.paths.size() == 6 and doc.positions.has(6))
	scene._back()
	assert(doc.paths[2] == original and doc.positions.size() == 6)
	_select([2])
	_mouse(Vector2(15, -2.5), true)
	_mouse(Vector2(15, -2.5), false)
	assert(doc.positions[6].is_equal_approx(Vector2(15,-2.5)))
	scene._draw_click(Vector2(30,15), -1, true, false)
	assert(doc.paths[6].start == 6)
	_select([2, 5])
	_press("Fuse")
	assert(doc.paths.size() == 7 and doc.positions.has(6))
	assert(Edit._split_hit(doc.paths[0], Vector2.ZERO, 1).is_empty())
	assert(Edit._split_hit(original, original.points[0], 1).is_empty())
	_test_join()
	_test_warp()
	_test_component()
	_test_elevation()
	print("Split, Fuse and Component tests passed")
	quit()

func _test_join() -> void:
	for orientation in 4:
		doc = Sketch.new()
		var left := _path(0,1,[Vector2.ZERO,Vector2(2,3),Vector2(5,0)])
		var right := _path(1,2,[Vector2(5,0),Vector2(6,1),Vector2(10,0)])
		left._subsets = PackedStringArray(["A", "B"])
		right._subsets = PackedStringArray(["B", "C"])
		for i in 2:
			if orientation & (1 << i):
				var path := doc.paths[i]
				var a := path.start
				path.start = path.finish
				path.finish = a
				path.points.reverse()
		var edit := Edit.new()
		assert(edit._fuse(doc, [0,1], -1, false) == "")
		edit._apply(doc, true)
		assert(doc.paths[0].points == PackedVector2Array([Vector2.ZERO,Vector2(2,3),Vector2(5,0),Vector2(6,1),Vector2(10,0)]))
		assert(doc.paths[0]._subsets == PackedStringArray(["A","B","C"]))
		edit._apply(doc, false)
		assert(doc.paths[0] == left and doc.paths[1] == right)
	doc.paths[1].style = "detail"
	assert(not Edit.new()._fuse(doc, [0,1], -1, false).is_empty())

func _test_warp() -> void:
	doc = Sketch.new()
	var wall := _path(0,1,[Vector2.ZERO,Vector2(5,2),Vector2(10,0)])
	_path(1,2,[Vector2(10,0),Vector2(0,10)],"connective")
	_path(1,3,[Vector2(10,0),Vector2(25,0)])
	_path(1,1,[Vector2(10,0),Vector2(12,1),Vector2(12,3),Vector2(10,0)])
	scene._start_document(doc, "Warp")
	doc.heights[1] = 22.0
	doc.heights[2] = 25.0
	_select([1])
	_press("Fuse")
	assert(doc.paths.size() == 3 and not doc.positions.has(1))
	assert(doc.paths[0].finish == 2 and doc.paths[0].points[1] == Vector2(-2,5))
	assert(doc.paths[1].start == 2 and doc.paths[1].points[-1] == Vector2(25,0))
	assert(doc.paths[2].start == 2 and doc.paths[2].finish == 2 and doc.paths[2].points[1] == Vector2(2,11))
	assert(doc.heights[2] == 25.0)
	scene._back()
	assert(doc.paths[0] == wall and doc.heights[1] == 22.0)
	scene._history.redo()
	assert(doc.paths.size() == 3)
	scene._back()
	scene.get_node("%Motion").get_popup().id_pressed.emit(0)
	_press("Fuse")
	assert(doc.paths[0].points[1] == Vector2(0,7))
	scene._back()
	doc.surveyed = {1:22.0, 2:25.0}
	_press("Fuse")
	assert(doc.paths.size() == 4 and doc.paths[0] == wall)

func _test_component() -> void:
	doc = Sketch.new()
	var a := Vector2(10,0)
	var b := Vector2(20,0)
	var v := Vector2(4,3)
	_path(0,1,[Vector2.ZERO,a])
	_path(1,2,[a,b],"connective")
	_path(2,3,[b,Vector2(22,7),Vector2(30,10)])
	_path(1,4,[a,a+v],"detail")
	_path(5,6,[a,Vector2(20,30)])
	scene._start_document(doc, "Move")
	doc.heights[2] = 36.0
	scene.get_node("%ConnectiveVisible").button_pressed = false
	_select([3])
	_press("Component")
	assert(scene._selected.size() == 4 and scene._selected.has(1))
	_press("Component")
	assert(scene._selected == [4])
	_press("Component")
	assert(scene._selected == [0])
	_press("Component")
	assert(scene._selected == [1,2])
	_press("Component")
	assert(scene._selected == [3])
	_press("Component")
	_press("Fuse")
	assert(doc.paths.size() == 4 and not doc.positions.has(4))
	assert(doc.positions[0] == v and doc.positions[1] == a+v and doc.positions[2] == b+v)
	assert(doc.paths[2].points[1] == Vector2(22,7)+v)
	assert(doc.positions[5] == a and doc.heights[2] == 36.0)
	scene._back()
	assert(doc.positions[1] == a and doc.positions[4] == a+v)
	assert(doc.paths[2].points[1] == Vector2(22,7))
	scene._history.redo()
	assert(doc.positions[0] == v)

func _test_elevation() -> void:
	doc = Sketch.new()
	var axis := _path(0,1,[Vector2.ZERO, Vector2(10,0)], "centreline")
	axis._elevation_centreline = true
	var wall := _path(2,3,[Vector2(2,3), Vector2(4,7), Vector2(6,3)])
	var plan := _path(4,5,[Vector2(12,3), Vector2(13,4)], "connective")
	plan._elevation_path = true
	_path(1,6,[Vector2(10,0),Vector2(20,10)], "detail")
	for path in [axis, wall, plan]:
		path._subsets = PackedStringArray(["E1"])
	var edit := Edit.new()
	assert(edit._fuse(doc, [3], -1, false) == "")
	edit._apply(doc, true)
	assert(doc.paths[0].finish == 6)
	assert(doc.paths[1].points == PackedVector2Array([Vector2(4,5),Vector2(8,11),Vector2(12,9)]))
	assert(doc.paths[2] == plan and doc.positions[4] == Vector2(12,3))
	edit._apply(doc, false)
	assert(doc.positions[2] == Vector2(2,3))
	plan._elevation_path = false
	assert(not Edit.new()._fuse(doc, [3], -1, false).is_empty())
	doc.paths[3].style = "ceilingbound"
	assert(Edit.new()._fuse(doc, [3], -1, false) == "")
