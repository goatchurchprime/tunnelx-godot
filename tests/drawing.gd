extends SceneTree

var scene
var camera
var nodes

func _initialize() -> void:
	call_deferred("_run")

func _click(point: Vector2, ctrl := false, shift := false, double := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
	event.button_index = MOUSE_BUTTON_LEFT
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.double_click = double
	event.pressed = true
	scene._inspect(event)
	event.pressed = false
	scene._inspect(event)

func _run() -> void:
	root.size = Vector2i(1280, 800)
	scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	camera = scene.camera
	nodes = scene.get_node("%PlanNodes")
	var original: int = scene.document.paths.size()
	var origin: Vector2 = scene.document.positions[0]
	var last: Vector2 = scene.document.positions[3]
	scene.get_node("%Wall").pressed.emit()
	_click(origin, true)
	assert(scene._draft._start == 0)
	_click(Vector2(15, 7))
	_click(Vector2(19, 6))
	scene.get_node("%Back").pressed.emit()
	_click(last, true)
	var added = scene.document.paths[-1]
	assert(added.style == "wall" and added.start == 0 and added.finish == 3)
	assert(added.points.size() == 3 and added.points[0] == origin and added.points[-1] == last)
	assert(scene.document.positions.size() == 6)
	scene._back()
	assert(scene.document.paths.size() == original and scene.document.positions.size() == 6)
	scene._redo()
	assert(scene.document.paths[-1] == added)
	scene._new_sketch()
	await process_frame
	await process_frame
	assert(scene.document.paths.is_empty())
	assert(scene._history._target(false) < 0)
	scene.get_node("%Connective").pressed.emit()
	_click(Vector2.ZERO)
	_click(Vector2(30, 0))
	_click(Vector2(30, 40))
	_click(Vector2.ZERO, true)
	var loop = scene.document.paths[0]
	assert(loop.start == loop.finish and loop.points.size() == 4)
	assert(loop.style == "connective" and scene.document.positions.size() == 1)
	_click(Vector2(1, 0))
	_click(Vector2(10, 30), true, true)
	assert(scene._draft._start == scene.document.paths[1].finish)
	_click(Vector2(15, 20), false, true)
	assert(scene.document.paths[1].finish == scene.document.paths[2].start)
	assert(nodes._ranks[1] == 0)
	scene._stroke(1)
	assert(nodes._ranks[1] == 1 and scene.document.positions.size() == 4)
	scene._stroke(-1)
	assert(nodes._ranks[1] == 0)
	_click(Vector2(60, 30))
	_click(Vector2(70, 50))
	_click(Vector2(70, 50), false, false, true)
	assert(scene.document.paths[-1].points.size() == 2)
	scene._back()
	assert(scene.document.positions.size() == 4)
	_click(Vector2(10, 0))
	scene._back()
	assert(scene._draft == null and nodes._positions.size() == 4)
	var menu = scene.get_node("%Display").get_popup()
	menu.id_pressed.emit(4)
	assert(scene.world.get_node("Paths").material_override.get_shader_parameter("not_dotted"))
	menu.id_pressed.emit(4)
	assert(not scene.world.get_node("Paths").material_override.get_shader_parameter("not_dotted"))
	_test_group_moves()
	_test_spline()
	print("Drawing tests passed")
	quit()

func _test_group_moves() -> void:
	# Reflect moves the starting point into a different spatial cell.
	scene._new_sketch()
	scene._change_style(1)
	for end in [Vector2(800, 0), Vector2(20, 20)]:
		scene._draw_click(Vector2.ZERO, -1, false, false)
		scene._draw_click(end, -1, true, false)
	var w = scene.world
	assert(w._parts.size() == 1)
	scene._selected.assign([0])
	scene._publish_selection()
	scene._reflect()
	assert(w._parts.size() == 2)
	preload("plan_check.gd")._check(scene)
	scene._selected.assign([0])
	scene._publish_selection()
	scene._change_style(7)
	assert(w.get_node("Connective").get_child_count() == 1)
	assert(w.get_node("Paths").get_child_count() == 1)
	scene._back()
	scene._back()
	assert(w._parts.size() == 1 and w.get_node("Connective").get_child_count() == 0)
	preload("plan_check.gd")._check(scene)

func _test_spline() -> void:
	scene._new_sketch()
	var button: Button = scene.get_node("%Spline")
	var motion: PopupMenu = scene.get_node("%Motion").get_popup()
	assert(motion.is_item_checked(1) and button.button_pressed)
	for index in 9:
		scene.get_node("%LineStyle").item_selected.emit(index)
		assert(button.button_pressed == (index not in [0, 7]))
	motion.id_pressed.emit(1)
	scene.get_node("%Connective").pressed.emit()
	assert(button.button_pressed)
	button.button_pressed = false
	scene.get_node("%Wall").pressed.emit()
	assert(not button.button_pressed)
	motion.id_pressed.emit(1)
	scene.get_node("%Wall").pressed.emit()
	assert(button.button_pressed)
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(0, 30), -1, false, false)
	scene._draw_click(Vector2(30, 30), -1, false, false)
	scene._draw_click(Vector2(30, 0), -1, false, false)
	scene._draw_click(Vector2.ZERO, scene._draft._start, true, false)
	var wall = scene.document.paths[0]
	assert(wall.splined and wall.points.size() == 5)
	var curve: PackedVector2Array = wall._curve()
	assert(curve.size() > 5 and curve[0] == curve[-1] and curve[1].x < 0)
	assert(scene._areas.size() == 1 and scene._areas[0].points.size() == curve.size() - 1)
	var heights: Dictionary = scene.document.heights.duplicate()
	camera.size = 1
	nodes._width = 0.04
	scene._process(0.3)
	var fine: PackedVector2Array = wall._curve(scene.world._tolerance)
	assert(fine.size() > curve.size() and scene._areas[0]._plan_points.size() == fine.size() - 1)
	assert(scene.document.heights == heights and wall.points.size() == 5)
	var point := fine[wall._ends[1] / 2]
	var display: PopupMenu = scene.get_node("%Display").get_popup()
	var before: PackedByteArray = scene.Writer._encode(scene.document)
	var edits: int = scene._history._timeline.size()
	display.id_pressed.emit(10)
	scene._process(0.5)
	assert(display.is_item_checked(10) and scene.world._tolerance == 0.0)
	assert(scene._areas[0]._plan_points.size() == 4 and wall.splined and button.button_pressed)
	assert(scene.world._parts[scene.world._lines[wall._path_id]][wall._path_id].vertices.size() == 16)
	scene._pick_path(camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1), false)
	assert(scene._selected.is_empty())
	scene._pick_path(camera.unproject_position(Vector3(0, 0, 1.5)), false)
	assert(scene._selected == [0])
	scene._clear_selection()
	assert(scene.Writer._encode(scene.document) == before and scene._history._timeline.size() == edits)
	display.id_pressed.emit(10)
	scene._process(0.5)
	assert(scene._areas[0]._plan_points.size() == fine.size() - 1)
	scene._pick_path(camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1), false)
	assert(scene._selected == [0])
	button.button_pressed = false
	assert(not wall.splined and scene._areas[0].points.size() == 4)
	scene._back()
	assert(wall.splined and scene._areas[0].points.size() == curve.size() - 1)
	scene._redo()
	assert(not wall.splined and not button.button_pressed)
	scene._back()
	assert(scene.Writer._save(scene.document, "user://curve.xml") == OK)
	var loaded = scene.Reader.new().read("user://curve.xml")
	assert(loaded.paths[0].splined and loaded.paths[0].points == wall.points)
