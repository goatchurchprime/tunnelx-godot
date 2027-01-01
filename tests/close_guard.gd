extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	await process_frame
	var guard = root.get_node("ConfirmQuit")
	assert(not auto_accept_quit and not guard._has_work())
	editor._draw_click(Vector2.ZERO, -1, false, false)
	assert(guard._has_work())
	root.close_requested.emit()
	await process_frame
	assert(guard.visible and guard.get_cancel_button().has_focus())
	root.close_requested.emit()
	guard.get_cancel_button().pressed.emit()
	await process_frame
	assert(not guard.visible and editor._draft)
	editor._cancel_draft()
	assert(not guard._has_work())
	editor._draw_click(Vector2.ZERO, -1, false, false)
	editor._draw_click(Vector2(10, 10), -1, true, false)
	assert(guard._has_work())
	editor._back()
	assert(not guard._has_work())
	editor._redo()
	editor._save_copy("user://guard-test.xml")
	assert(not guard._has_work())
	editor._draw_click(Vector2(12, 5), -1, false, false)
	editor._draw_click(Vector2(21, 9), -1, true, false)
	var first = editor.get_node("%OpenSketches").get_child(0)
	editor._new_sketch()
	editor.get_node("%sketches")._choose_shown(first, false)
	editor._stop_editing()
	assert(guard._has_work())
	root.close_requested.emit()
	await process_frame
	assert(guard.visible)
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape, true)
	await process_frame
	assert(not guard.visible)
	editor.free()
	await process_frame
	assert(auto_accept_quit and not root.has_node("ConfirmQuit"))
	print("PASS close guard, Cancel, draft, undo, inactive drawing, viewing only and cleanup")
	quit()
