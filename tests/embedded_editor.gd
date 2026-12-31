extends SceneTree

# Also runs in an empty host with just the two addons and tests/network.xml.
const Editor = preload("res://addons/tunnelx/editor/Editor.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _embed(linked := false) -> Node:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.gui_embed_subwindows = true
	root.add_child(viewport)
	var editor := Editor.instantiate()
	editor.get_node("SketchLink").enabled = linked
	viewport.add_child(editor)
	return editor

func _click(pixel: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pixel
	root.push_input(move, true)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = pixel
		root.push_input(click, true)

func _dialogs(editor: Node) -> void:
	# Like the communicator, the host must receive events before it can
	# forward them to the embedded editor. Emitting file_selected skips this.
	var viewport := editor.get_viewport()
	var surface := TextureRect.new()
	surface.size = viewport.size
	surface.gui_input.connect(func(event): viewport.push_input(event, true))
	root.add_child(surface)
	viewport.notify_mouse_entered()
	var toggle := editor.get_node("%TabsOnly") as Button
	var panels := editor.get_node("%Panels") as TabContainer
	var tools := editor.get_node("Workspace/SidePanel/SketchLineStyle") as Control
	var tab := panels.current_tab
	var height := panels.size.y
	_click(toggle.get_global_rect().get_center())
	await process_frame
	await process_frame
	assert(not tools.visible and toggle.text == "Tools" and panels.size.y > height)
	assert(panels.current_tab == tab)
	editor._edit_controls(false)
	assert(not toggle.visible and not tools.visible)
	editor._edit_controls(true)
	await process_frame
	await process_frame
	assert(toggle.visible and not tools.visible)
	_click(toggle.get_global_rect().get_center())
	await process_frame
	await process_frame
	assert(tools.visible and toggle.text == "Tabs" and panels.current_tab == tab)
	print("Embedded sidebar Tabs and Tools passed")
	var behind := Button.new()
	behind.toggle_mode = true
	behind.position = Vector2(5, 120)
	behind.size = Vector2(80, 40)
	viewport.add_child(behind)
	var dialog := editor.get_node("%OpenFile") as FileDialog
	editor._browse()
	await process_frame
	assert(dialog.visible and dialog.is_embedded())
	assert(dialog.theme == ThemeDB.get_default_theme())
	var path := dialog.current_dir
	_click(Vector2(15, 130))
	assert(dialog.visible and not behind.button_pressed)
	_click(Vector2(dialog.position) + dialog.get_cancel_button().get_global_rect().get_center())
	await process_frame
	assert(not dialog.visible)
	editor._browse()
	await process_frame
	assert(dialog.current_dir == path)
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	viewport.push_input(esc, true)
	await process_frame
	assert(not dialog.visible)
	_click(Vector2(15, 130))
	assert(behind.button_pressed)
	behind.free()
	editor._browse()
	dialog.current_path = ProjectSettings.globalize_path("res://tests/network.xml")
	await process_frame
	_click(Vector2(dialog.position) + dialog.get_ok_button().get_global_rect().get_center())
	await process_frame
	assert(not dialog.visible)
	# The directory picker uses the same forwarded input as File Open.
	# Only confirm a mount in an isolated profile.
	if OS.get_user_data_dir().begins_with("/tmp/") and not FileAccess.file_exists("user://tunnelx-mounts.cfg"):
		var files := editor.get_node("%files")
		editor.get_node("%Panels").current_tab = files.get_index()
		await process_frame
		await process_frame
		var pick := files.get_node("%PickFolder") as Button
		var folder := files.get_node("%FolderDialog") as FileDialog
		_click(pick.get_global_rect().get_center())
		await process_frame
		assert(folder.visible and folder.is_embedded() and folder.file_mode == FileDialog.FILE_MODE_OPEN_DIR)
		_click(Vector2(folder.position) + folder.get_cancel_button().get_global_rect().get_center())
		await process_frame
		assert(not folder.visible and not FileAccess.file_exists("user://tunnelx-mounts.cfg"))
		_click(pick.get_global_rect().get_center())
		folder.current_dir = ProjectSettings.globalize_path("res://tests")
		await process_frame
		_click(Vector2(folder.position) + folder.get_ok_button().get_global_rect().get_center())
		await process_frame
		var browse := files.get_node("%BrowseRoot") as Button
		assert(not folder.visible and not browse.disabled and not files.get_node("%Location").has_focus())
		assert(files.get_node("%Roots").get_selected().get_metadata(0).trim_suffix("/") == folder.current_dir.trim_suffix("/"))
		_click(browse.get_global_rect().get_center())
		await process_frame
		assert(files.get_node("%Pages").current_tab == 1)
		assert(files.get_node("%Entries").get_root().get_children().any(func(row): return row.get_text(0) == "network.xml"))
		print("Embedded Mount folder, Cancel and Browse passed")
	surface.free()
	print("Embedded File Open receives forwarded clicks, Cancel, Escape and Open")

func _empty_plan_zoom() -> void:
	var editor = _embed(true)
	await process_frame
	await process_frame
	assert(editor.document == null)
	var camera: Camera3D = editor.camera
	var drawing := editor.get_node("%Plan").get_parent() as Control
	var pixel := drawing.size * Vector2(0.7, 0.4)
	var plane := Plane(camera.basis.z, camera.focus)
	var anchor = plane.intersects_ray(camera.project_ray_origin(pixel), camera.project_ray_normal(pixel))
	assert(anchor != null, "The empty plan must be in front of the camera before the first wheel event")
	var initial_size := camera.size
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = drawing.global_position + pixel
	var viewport: Viewport = editor.get_viewport()
	viewport.notify_mouse_entered()
	var motion := InputEventMouseMotion.new()
	motion.position = wheel.position
	viewport.push_input(motion, true)
	viewport.push_input(wheel, true)
	assert(is_equal_approx(camera.size, initial_size * 0.8))
	assert(camera.unproject_position(anchor).distance_to(pixel) < 0.01)
	assert(editor.document == null)
	viewport.free()
	print("Empty SketchLink plan first wheel zoom and cursor anchor passed")

func _run() -> void:
	await _empty_plan_zoom()
	var drops := root.files_dropped.get_connections().size()
	var first = _embed()
	var other = _embed()
	await process_frame
	assert(root.files_dropped.get_connections().size() == drops)
	assert(first.document.paths.is_empty() and other.document.paths.is_empty())
	assert(first.world.get_world_3d() != root.world_3d)
	assert(first.world.get_world_3d() != other.world.get_world_3d())
	assert(first.world.get_node("Paths").material_override != other.world.get_node("Paths").material_override)
	var sketches = first.get_node("%OpenSketches")
	var blank = first.document
	var first_history = first._history
	assert(sketches.get_child_count() == 1 and sketches.get_child(0)._state.doc == blank)
	await _dialogs(first)
	await process_frame
	assert(sketches.get_child_count() == 2 and sketches.get_child(1)._state.doc == first.document)
	assert(first.document.paths.size() == 5 and first._history != first_history)
	assert(first.get_node("%files")._fs == first.get_node("%TunnelXFilesystem"))
	var active = first.document
	first._draw_click(Vector2(40, 10), -1, false, false)
	first._draw_click(Vector2(50, 10), -1, true, false)
	assert(active.paths.size() == 6 and other.document.paths.is_empty())
	var undo := InputEventKey.new()
	undo.pressed = true
	undo.ctrl_pressed = true
	undo.keycode = KEY_Z
	first.get_viewport().push_input(undo, true)
	assert(active.paths.size() == 5)
	first._redo()
	assert(active.paths.size() == 6)
	first._switch_sketch(first.get_node("%sketches")._list.get_root().get_first_child())
	assert(first.document == blank and first._history == first_history)
	assert(sketches.get_child(1)._state.doc == active)
	assert(other.get_node("%OpenSketches").get_child_count() == 1)
	print("Embedded editor startup, world isolation, file open, drawing, keyboard undo, redo and switch passed")
	quit()
