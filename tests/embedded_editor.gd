extends SceneTree

# Also runs in an empty host with just the two addons and tests/network.xml.
const Editor = preload("res://addons/tunnelx/editor/Editor.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _embed() -> Node:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.gui_embed_subwindows = true
	root.add_child(viewport)
	var editor := Editor.instantiate()
	viewport.add_child(editor)
	return editor

func _run() -> void:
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
	first.get_node("%OpenFile").file_selected.emit("res://tests/network.xml")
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
	first._history.redo()
	assert(active.paths.size() == 6)
	first._switch_sketch(first.get_node("%sketches")._list.get_root().get_first_child())
	assert(first.document == blank and first._history == first_history)
	assert(sketches.get_child(1)._state.doc == active)
	assert(other.get_node("%OpenSketches").get_child_count() == 1)
	print("Embedded editor startup, world isolation, file open, drawing, keyboard undo, redo and switch passed")
	quit()
