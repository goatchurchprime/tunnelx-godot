extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Verify = preload("../addons/tunnelx/editor/verification.gd")

func _initialize() -> void:
	call_deferred("_run")

# The monitor observes the very same history before, during and after
# inspection. Exercise a large deletion without starting any transport.
func _run() -> void:
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var original := Writer._encode(doc)
	var menu = editor.get_node("%Update").get_popup()
	var monitor = editor.get_node("%TransferMonitor")
	var history = editor._history
	var tabs = editor.get_node("%Panels")
	assert(editor.get_node("%Back").disabled and editor.get_node("%BackAlt").disabled)
	for i in doc.paths.size():
		if editor._deletable(doc.paths[i]):
			editor._selected.append(i)
	var count: int = editor._selected.size()
	var start := Time.get_ticks_msec()
	editor._delete_selected()
	var elapsed := Time.get_ticks_msec() - start
	assert(not editor.get_node("%Back").disabled and editor.get_node("%BackAlt").disabled)
	assert(history._timeline.size() == 1 and history._outbox.is_empty())
	var deletion: Dictionary = history._timeline[0]
	assert(bytes_to_var(deletion.packet).ids.size() == count)
	assert(history._unsaved.size() == 1)
	tabs.current_tab = monitor.get_index()
	editor._node_info()
	assert(not monitor.get_node("Controls").visible and menu.is_item_checked(6))
	var rows: Tree = monitor.get_node("Timeline/Rows")
	assert(rows.get_root().get_child_count() == 1)
	rows.get_root().get_first_child().select(0)
	assert("Deleted path" in monitor.get_node("Timeline/Details").text)
	start = Time.get_ticks_msec()
	editor._back()
	var reversed := Time.get_ticks_msec() - start
	assert(editor.get_node("%Back").disabled and not editor.get_node("%BackAlt").disabled)
	assert(history._unsaved.is_empty() and Writer._encode(doc) == original)
	assert(bytes_to_var(history._timeline[1].packet).target == deletion.id)
	assert(rows.get_root().get_child_count() == 2)
	tabs.current_tab = editor.get_node("%files").get_index()
	assert(not rows.get_root() and not menu.is_item_checked(6))
	editor._redo()
	assert(bytes_to_var(history._timeline[2].packet).target == history._timeline[1].id)
	assert(history._log[2].root == 0 and not history._log[2].has("packet"))
	editor._back()
	assert(Writer._encode(doc) == original and history._outbox.is_empty())
	var check := Verify.new()
	print(check._check(doc, true, true))
	assert(check._issues.is_empty(), "\n".join(check._issues))
	menu.id_pressed.emit(6)
	assert(rows.get_root().get_child_count() == 4)
	editor._start_document(Reader.new().read("res://tests/network.xml"), "Other")
	assert(not monitor.visible and not menu.is_item_checked(6))
	print("Local Lamport history passed. Deleted ", count, " in ", elapsed,
		" ms, undo ", reversed, " ms. Edit bytes ", deletion.packet.size(),
		", inverse bytes ", history._timeline[1].packet.size())
	quit()
