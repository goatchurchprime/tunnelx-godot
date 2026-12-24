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
	assert(editor.get_node("%Back").disabled and editor.get_node("%BackAlt").disabled)
	editor._selected.assign([2])
	editor._delete_selected()
	assert(not editor.get_node("%Back").disabled and editor.get_node("%BackAlt").disabled)
	assert(doc._dirty_paths == null)
	var tabs = editor.get_node("%Panels")
	tabs.current_tab = monitor.get_index()
	editor._node_info()
	assert(not monitor.get_node("Controls").visible)
	assert(tabs.get_current_tab_control() == monitor and menu.is_item_checked(6))
	editor._back()
	assert(editor.get_node("%Back").disabled and not editor.get_node("%BackAlt").disabled)
	assert(monitor._sent > 0 and monitor._traffic.size() == 1)
	tabs.current_tab = editor.get_node("%files").get_index()
	assert(doc._dirty_paths == null and not monitor._traffic and not menu.is_item_checked(6))
	menu.id_pressed.emit(6)
	editor._history.redo()
	assert(monitor._traffic.size() == 1)
	editor._start_document(Reader.new().read("res://tests/network.xml"), "Other")
	assert(doc._dirty_paths == null and not monitor.visible and not menu.is_item_checked(6))
	editor.queue_free()
	await process_frame

	var scene = load("res://tests/TwoEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	scene._join.get_node("Form/Buttons/Connect").pressed.emit()
	assert(scene._current().guest and scene._current().guest._log.is_empty())
	await process_frame
	var session = scene._current().host
	var guest = scene._current().guest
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
	var proposal: Dictionary = guest._pending[0]
	var count: int = proposal.local.before.paths.size()
	var payload: int = proposal.packet.size()
	assert(bytes_to_var(bytes_to_var(proposal.packet).edit).ids.size() == count)
	scene._deliver()
	assert(not guest._error and not session._error and session._log.size() == 1)
	assert(outbox._sent == payload and inbox._replayed == payload)
	assert(outbox._replayed == inbox._sent and inbox._sent > 0)
	var response: Dictionary = bytes_to_var(inbox._traffic[1].packet)
	assert(not response.accepted[0].has("edit") and response.accepted[0].seq == proposal.seq)
	assert(int(inbox._rows.get_selected().get_text(4)) == session._log[0].size)
	print("Deleted ", count, ", remaining paths ", sender.document.paths.size(),
		", nodes ", sender.document.positions.size(), ", full bytes ", session._log[0].packet.size(),
		", request bytes ", payload, ", ack bytes ", inbox._sent)
	assert(guest._batch._records == session._batch._records and guest._batch._ids() == session._batch._ids())
	var deleted := Writer._encode(sender.document)
	sender._back()
	var undo_size: int = guest._pending[0].packet.size()
	scene._deliver()
	assert(not guest._error and not session._error and session._log.size() == 2)
	assert(outbox._sent == payload + undo_size and session._log[1].size == var_to_bytes({"target": 0}).size())
	for peer in [session._batch, guest._batch]:
		assert(Writer._encode(peer._doc) == original)
	print("Restored identical XML on both editors, undo request bytes ", undo_size)
	assert(session._log == guest._log)
	assert("Reference to #1" in inbox._details.text and "Added path" in inbox._details.text)
	sender._shared_history._request(true)
	scene._deliver()
	assert(not guest._error and not session._error and session._log.size() == 3)
	for i in [1, 2]:
		assert(session._log[i].root == 0 and not session._log[i].has("packet"))
		assert(session._log[i].corrections.is_empty())
	for peer in [session._batch, guest._batch]:
		assert(Writer._encode(peer._doc) == deleted)
	assert(session._log == guest._log)
	print("Serialized history entry sizes ", var_to_bytes(session._log[0]).size(), " / ",
		var_to_bytes(session._log[1]).size(), " / ", var_to_bytes(session._log[2]).size())
	quit()
