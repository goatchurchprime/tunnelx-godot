extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var editor = load("res://addons/tunnelx/editor/Editor.tscn").instantiate()
	root.add_child(editor)
	var doc := Reader.new().read("res://tests/network.xml")
	editor._start_document(doc, "Local")
	var menu = editor.get_node("%Update").get_popup()
	var monitor = editor.get_node("%TransferMonitor")
	editor._selected.assign([2])
	editor._delete_selected()
	assert(doc._dirty_paths == null)
	menu.id_pressed.emit(6)
	editor._back()
	assert(monitor._sent > 0 and monitor._traffic.size() == 1)
	menu.id_pressed.emit(6)
	assert(doc._dirty_paths == null and not monitor._traffic)
	menu.id_pressed.emit(6)
	editor._history.redo()
	assert(monitor._traffic.size() == 1)
	editor._start_document(Reader.new().read("res://tests/network.xml"), "Other")
	assert(doc._dirty_paths == null and not monitor.visible and not menu.is_item_checked(6))
	editor.queue_free()
	await process_frame

	var scene = load("res://tests/TwoEditors.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	scene.get_node("Server/Hold").button_pressed = true
	var session = scene._session
	var sender = scene._editors[1]
	var outbox = sender.get_node("%TransferMonitor")
	var inbox = scene._editors[0].get_node("%TransferMonitor")
	for pane in scene._editors:
		pane.get_node("%Update").get_popup().id_pressed.emit(6)
	await process_frame
	var original := Writer._encode(sender.document)
	for i in sender.document.paths.size():
		var path = sender.document.paths[i]
		if sender.document.heights.has(path.start) and sender.document.heights.has(path.finish):
			sender._selected.append(i)
	sender._delete_selected()
	var proposal: Dictionary = session._pending[0]
	var count: int = proposal.local.before.paths.size()
	var payload: int = proposal.packet.size()
	assert(bytes_to_var(proposal.packet).ids.size() == count)
	scene._deliver()
	assert(not session._error and session._log.size() == 1)
	assert(outbox._sent == payload and inbox._replayed == payload)
	assert(not outbox._replayed and not inbox._sent)
	assert(int(inbox._rows.get_selected().get_text(4)) == payload)
	print("Deleted ", count, ", remaining paths ", sender.document.paths.size(),
		", nodes ", sender.document.positions.size(), ", full bytes ", session._log[0].packet.size(),
		", compact bytes ", payload)
	for peer in session._peers:
		assert(peer._records == session._server._records and peer._ids() == session._server._ids())
	var deleted := Writer._encode(sender.document)
	sender._back()
	scene._deliver()
	assert(not session._error and session._log.size() == 2)
	assert(outbox._sent == payload + session._log[1].size and session._log[1].size == var_to_bytes({"target": 0}).size())
	for peer in session._peers:
		assert(Writer._encode(peer._doc) == original)
	print("Restored identical XML on all three copies, undo bytes ", session._log[1].size)
	assert("Reference to #1" in inbox._details.text and "Added path" in inbox._details.text)
	sender._shared_history._request(true)
	scene._deliver()
	assert(not session._error and session._log.size() == 3)
	for i in [1, 2]:
		assert(session._log[i].root == 0 and not session._log[i].has("packet"))
		assert(session._log[i].corrections.is_empty())
	for peer in session._peers:
		assert(Writer._encode(peer._doc) == deleted)
	print("Serialized history entry sizes ", var_to_bytes(session._log[0]).size(), " / ",
		var_to_bytes(session._log[1]).size(), " / ", var_to_bytes(session._log[2]).size())
	quit()
