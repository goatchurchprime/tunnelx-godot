extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var doc = scene.document
	assert(doc != null)
	assert(doc.paths.size() == 5)
	assert(doc.positions.size() == 6)
	assert(doc.paths[0].head == "b")
	assert(doc.heights[0] == 0 and doc.heights[1] == 100)
	var distance := 30 + sqrt(500)
	assert(is_equal_approx(doc.heights[2], 100.0 / (1 + distance * distance / 100)))
	assert(not doc.heights.has(4))
	assert(_vertices(scene.world) > 6)
	assert(scene.world.get_node("Centreline").get_aabb().size.y == 10)
	var display: PopupMenu = scene.get_node("%Display").get_popup()
	var panels: TabContainer = scene.get_node("%Panels")
	assert(not panels.has_node("view") and display.is_item_checked(1))
	panels.current_tab = scene.get_node("%sketches").get_index()
	assert(scene.world.get_node("Connective").visible)
	assert(not scene.world.get_node("Paths").material_override.get_shader_parameter("not_dotted"))
	display.id_pressed.emit(1)
	var camera = scene.camera
	var viewport = scene.get_node("%Plan")
	var coords = scene.get_node("%Coordinates")
	var move := InputEventMouseMotion.new()
	move.position = camera.unproject_position(Vector3.ZERO)
	viewport.get_parent().gui_input.emit(move)
	await process_frame
	await process_frame
	assert(coords.text == "X 411221.56   Y 5282009.50   Z 1583.78 m   Node", coords.text)
	coords._read(Vector2(20, -5))
	var mid: float = (doc.heights[2] + doc.heights[3]) * 0.05 + doc.offset[2]
	assert(coords.text == "X 411223.56   Y 5282010.00   Z %.2f m   Path" % mid, coords.text)
	coords._read(Vector2(20, 0))
	assert("Z —" in coords.text)
	viewport.get_parent().mouse_exited.emit()
	assert(coords.text.is_empty())
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	click.position = viewport.get_parent().global_position + camera.unproject_position(Vector3(1, 0, 0))
	click.global_position = click.position
	root.push_input(click)
	assert(scene.get_node("%PathInfo").text.contains("test wall"))
	assert(panels.current_tab == scene.get_node("%sketches").get_index())
	assert(scene.get_node("%LineStyle").text == "Wall")
	assert(scene.get_node("%Spline").button_pressed)
	assert(doc.paths[2].splined)
	assert(_vertices(scene.world) > 12)
	var ink = scene.world.get_node("Paths").material_override
	assert(ink.get_shader_parameter("selected_path") == 2)
	var nodes = scene.get_node("%PlanNodes")
	assert(nodes._ranks[0] == 0 and nodes._ranks[1] == 1)
	assert(nodes._shapes[0][0] == Vector2(-2, -2))
	assert(nodes._shapes[1][0] == Vector2(0, -3))
	# The wall and a separate detail share the same projected starting point.
	scene._inspect(_button(camera.unproject_position(Vector3(1, 0, 0)), MOUSE_BUTTON_RIGHT))
	assert(scene._selected == [4])
	scene._inspect(_button(camera.unproject_position(Vector3(2, 0, -0.5)), MOUSE_BUTTON_RIGHT, true))
	assert(scene._selected == [4, 2])
	assert(scene._mask.get_pixel(4, 0).r == 1 and scene._mask.get_pixel(2, 0).r == 1)
	scene._inspect(_button(camera.unproject_position(Vector3(2, 0, -0.5)), MOUSE_BUTTON_RIGHT, true))
	assert(scene._selected == [4])
	# Hold a candidate, drag off and back, then release off to cycle.
	var station: Vector2 = camera.unproject_position(Vector3.ZERO)
	scene._inspect(_button(station, MOUSE_BUTTON_LEFT, true))
	assert(nodes._active == 0)
	var motion := InputEventMouseMotion.new()
	motion.position = station + Vector2(0, 120)
	scene._inspect(motion)
	assert(nodes._active == -1)
	motion.position = station
	scene._inspect(motion)
	assert(nodes._active == 0)
	scene._inspect(_button(station + Vector2(0, 120), MOUSE_BUTTON_LEFT, true, false))
	assert(nodes._active == -1 and nodes._held == -1)
	scene._inspect(_button(station, MOUSE_BUTTON_LEFT, true))
	scene._inspect(_button(station, MOUSE_BUTTON_LEFT, true, false))
	assert(scene._draft._start == 1 and nodes._held == -1)
	assert(scene._selected.is_empty())
	scene._back()
	display.id_pressed.emit(3)
	assert(not nodes.visible and nodes._active == -1)
	display.id_pressed.emit(3)
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	scene._unhandled_key_input(escape)
	assert(ink.get_shader_parameter("selected_path") == -1)
	display.id_pressed.emit(1)
	assert(scene.world.get_node("Connective").visible)
	assert(scene.world.get_node("Invisible").visible)
	assert(display.is_item_checked(2))
	assert(scene.get_node("%Display").get_popup().is_item_disabled(2))
	scene.get_node("%Display").get_popup().id_pressed.emit(4)
	assert(ink.get_shader_parameter("not_dotted"))
	var editor_mesh = scene.world._lines[doc.paths[2]._path_id].mesh
	assert(not scene.get_node("%DetailRender").toggle_mode)
	assert(not scene.get_node("%Update").get_popup().is_item_checkable(3))
	scene.get_node("%Update").get_popup().id_pressed.emit(3)
	assert(not ink.get_shader_parameter("not_dotted"))
	assert(not scene.world.get_node("Invisible").visible and not nodes.visible)
	assert(not scene.world.get_node("Connective").visible)
	scene.get_node("%DetailRender").pressed.emit()
	assert(scene.world._detail)
	var zoom := InputEventMouseButton.new()
	zoom.button_index = MOUSE_BUTTON_WHEEL_UP
	zoom.pressed = true
	scene._inspect(zoom)
	assert(not scene.world._detail and scene.world._lines[doc.paths[2]._path_id].mesh == editor_mesh)
	assert(scene.get_node("%Plan").render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	assert(ink.get_shader_parameter("not_dotted"))
	assert(scene.world.get_node("Invisible").visible and nodes.visible)
	assert(scene.world.get_node("Connective").visible)
	scene.get_node("%Thicker").pressed.emit()
	assert(scene.world.get_node("Paths").material_override.get_shader_parameter("width_m") == 0.125)
	var heights: Dictionary = doc.heights.duplicate()
	doc.heights.clear()
	scene.get_node("%Update").get_popup().id_pressed.emit(0)
	assert(doc.heights.is_empty() and "discrepancies" in scene.get_node("%Status").text)
	doc.heights.merge(heights)
	var wheel := InputEventMouseButton.new()
	wheel.position = Vector2(410, 370)
	wheel.pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	var anchor: Vector3 = camera._hit(wheel.position)
	var previous: float = camera.size
	camera._unhandled_input(wheel)
	assert(camera.size < previous)
	assert(anchor.distance_to(camera._hit(wheel.position)) < 0.001)
	camera.oblique()
	assert(camera.basis.z.y < 0.9)
	camera.plan()
	assert(camera.basis.z.is_equal_approx(Vector3.UP))
	display.id_pressed.emit(0)
	assert(not scene.world.get_node("Centreline").visible)
	scene._clear_selection()
	scene._selected.append(2)
	scene._publish_selection()
	var spline = scene.get_node("%Spline")
	spline.button_pressed = false
	assert(not doc.paths[2].splined and _vertices(scene.world) == 12)
	assert(scene.Writer._save(doc, "user://straight.xml") == OK)
	var loaded = scene.Reader.new().read("user://straight.xml")
	assert(not loaded.paths[2].splined and loaded.paths[2].points == doc.paths[2].points)
	scene._back()
	assert(doc.paths[2].splined and spline.button_pressed)
	assert(scene.Writer._encode(doc) == doc._source)
	scene._stop_editing()
	assert(panels.current_tab == scene.get_node("%sketches").get_index())
	assert(not panels.is_tab_disabled(panels.current_tab))
	print("Viewer tests passed")
	quit()


func _button(pixel: Vector2, button: MouseButton, ctrl := false, down := true) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.position = pixel
	event.button_index = button
	event.ctrl_pressed = ctrl
	event.pressed = down
	return event


func _vertices(world) -> int:
	var count := 0
	for item in world.get_node("Paths").get_children():
		count += item.mesh.surface_get_array_len(0)
	return count
