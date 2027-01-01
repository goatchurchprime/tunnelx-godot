extends SceneTree

var editor
var tools
var viewport: Viewport

func _initialize() -> void:
	call_deferred("_run")

func _move(at: Vector2, delta := Vector2.ZERO, mask := MOUSE_BUTTON_MASK_LEFT) -> void:
	var m := InputEventMouseMotion.new()
	m.position = at
	m.global_position = at
	m.relative = delta
	m.button_mask = 0 if delta == Vector2.ZERO else mask
	viewport.push_input(m, true)

func _click(at: Vector2, drag := Vector2.ZERO, hover := true, button := MOUSE_BUTTON_LEFT) -> void:
	if hover:
		_move(at)
	for down in [true, false]:
		var b := InputEventMouseButton.new()
		b.button_index = button
		b.pressed = down
		b.button_mask = (1 << (button - 1)) if down else 0
		b.position = at if down else at + drag
		b.global_position = b.position
		viewport.push_input(b, true)
		if down and drag != Vector2.ZERO:
			_move(at + drag, drag, b.button_mask)

func _tap(tool: String) -> void:
	_click(tools.get_node(tool).get_global_rect().get_center())

func _run() -> void:
	root.size = Vector2i(1280, 800)
	viewport = root
	if "--embedded" in OS.get_cmdline_user_args():
		viewport = SubViewport.new()
		viewport.size = root.size
		viewport.gui_embed_subwindows = true
		root.add_child(viewport)
		viewport.notify_mouse_entered()
	editor = load("res://addons/tunnelx/editor/Editor.tscn").instantiate()
	viewport.add_child(editor)
	tools = editor.get_node("%ClickTools")
	var menu: PopupMenu = editor.get_node("%View").get_popup()
	assert(not tools.visible)
	menu.id_pressed.emit(4)
	await process_frame
	await process_frame
	assert(tools.visible)
	var paper: Control = editor.get_node("%Plan").get_parent()
	var p := paper.get_global_rect().get_center()
	var size: float = editor.camera.size
	var focus: Vector3 = editor.camera.focus
	for path in ["%Display", "%LineStyle"]:
		var control = editor.get_node(path)
		for button in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			_click(control.get_global_rect().get_center())
			await process_frame
			assert(control.get_popup().visible)
			_click(p, Vector2.ZERO, true, button)
			await process_frame
			assert(not control.get_popup().visible and not editor._draft)
			assert(editor.camera.focus == focus and editor._selected.is_empty())
			_click(p, Vector2(18, 9), true, MOUSE_BUTTON_MIDDLE)
			assert(editor.camera.focus != focus and not editor._draft)
			focus = editor.camera.focus
	print("Middle and right dismissals leave the next middle drag available")
	_tap("Pan")
	_click(p, Vector2(42, 22))
	assert(editor.camera.focus != focus and not editor._draft)
	focus = editor.camera.focus
	for i in 4:
		_tap("ZoomIn")
		assert(is_equal_approx(editor.camera.size, size * pow(0.8, i + 1)))
		assert(editor.camera.focus.is_equal_approx(focus))
	for i in 4:
		_tap("ZoomOut")
		assert(editor.camera.focus.is_equal_approx(focus))
	assert(is_equal_approx(editor.camera.size, size) and not editor._draft)
	var start := p + Vector2(120, 40)
	var local := start - paper.global_position
	var anchor: Vector3 = editor.camera._hit(local)
	_tap("ZoomDrag")
	_click(start, Vector2(20, -120))
	assert(is_equal_approx(editor.camera.size, size * 0.5))
	assert(editor.camera._hit(local).distance_to(anchor) < 0.001)
	assert(not editor._draft and not tools.get_node("ZoomDrag").button_pressed)
	_tap("Shift")
	_tap("Pan")
	_click(start, Vector2(0, 120))
	assert(is_equal_approx(editor.camera.size, size))
	assert(editor.camera.focus.distance_to(focus) < 0.001)
	print("Centred zoom, anchored drag zoom and pan passed")
	editor._change_style(1)
	_click(p)
	assert(editor._draft)
	_tap("Shift")
	_click(p + Vector2(80,0), Vector2.ZERO, false)
	assert(not editor._draft and editor.document.paths.size() == 1)
	editor._clear_selection()
	_tap("Right")
	_click(p + Vector2(40,0))
	assert(editor._selected == [0])
	_tap("Ctrl")
	_tap("Right")
	_click(p + Vector2(40,0))
	assert(editor._selected.is_empty())
	_click(p + Vector2(0,70))
	_tap("Double")
	_click(p + Vector2(80,70))
	assert(not editor._draft and editor.document.paths.size() == 2)
	assert(editor.document.paths[-1].points.size() == 2)
	print("Shift, Right, Ctrl + Right and Double passed")
	await process_frame
	_tap("Ctrl")
	_click(p)
	assert(editor._draft and editor._draft._start == editor.document.paths[0].start)
	_tap("Shift")
	_tap("Esc")
	assert(editor._draft and not tools.get_node("Shift").button_pressed)
	_tap("Esc")
	assert(not editor._draft)
	_click(p + Vector2(0, 140))
	_tap("Ctrl")
	_tap("Shift")
	_click(p + Vector2(80, 140))
	assert(editor._draft and editor.document.paths.size() == 3)
	_tap("Esc")
	assert(not editor._draft)
	_tap("Shift")
	_tap("Right")
	_click(p)
	assert(editor.get_node("%Status").text == "No enclosed areas.")
	_tap("Pan")
	_tap("ZoomIn")
	assert(tools.get_node("Pan").button_pressed)
	tools.get_window().focus_exited.emit()
	assert(not tools.get_node("Pan").button_pressed)
	var sketches = editor.get_node("%sketches")
	var first = sketches._editing
	editor._new_sketch()
	editor.get_node("%Panels").current_tab = sketches.get_index()
	await process_frame
	await process_frame
	var tree: Tree = sketches._list
	_tap("Double")
	_click(tree.get_global_rect().position + tree.get_item_area_rect(first, 0).get_center(), Vector2.ZERO, false)
	assert(sketches._editing == first)
	_tap("Right")
	menu.id_pressed.emit(4)
	assert(not tools.visible and not tools.get_node("Right").button_pressed)
	print("Ctrl join, Esc, sketch activation and hiding passed")
	quit()
