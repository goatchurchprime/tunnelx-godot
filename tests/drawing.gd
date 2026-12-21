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
	scene._history.redo()
	assert(scene.document.paths[-1] == added)
	scene._new_sketch()
	await process_frame
	await process_frame
	assert(scene.document.paths.is_empty())
	assert(not scene._history.has_undo())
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
	print("Drawing tests passed")
	quit()
