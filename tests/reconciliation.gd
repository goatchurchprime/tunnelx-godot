extends SceneTree

const Host = preload("../addons/tunnelx/editing/reconciliation_host.gd")
const Guest = preload("../addons/tunnelx/editing/reconciliation_guest.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")
const Verify = preload("../addons/tunnelx/editor/verification.gd")
const Sketch = preload("../addons/tunnelx/document/sketch.gd")
var scene
var session
var guest

func _initialize() -> void:
	call_deferred("_run")

func _check() -> bool:
	if session._error or guest._error or session._pending or guest._pending:
		print("Delivery failed: ", session._error, guest._error)
		return false
	var server = session._batch
	var doc = server._doc
	var bytes := Writer._encode(doc)
	if is_same(session._log, guest._log) or session._log.size() != guest._log.size():
		return false
	for i in session._log.size():
		var a: Dictionary = session._log[i]
		var b: Dictionary = guest._log[i]
		if is_same(a, b) or a != b:
			print("History mismatch at ", i)
			return false
	var peer = guest._batch
	var copy = peer._doc
	if peer._records != server._records or peer._ids() != server._ids():
		return false
	if copy.positions.keys() != doc.positions.keys() or copy.positions != doc.positions:
		return false
	if copy.heights != doc.heights or copy.surveyed != doc.surveyed or copy._areas.size() != doc._areas.size():
		return false
	if Writer._encode(copy) != bytes:
		return false
	print(session._log.size(), " accepted, ", session._rejected, " rejected", "   ·   ", doc.paths.size(), " paths agree")
	return true

func _draw(editor, a: Vector2, b: Vector2, start := -1) -> Sketch.OnePath:
	editor._draw_click(a, start, false, false)
	editor._draw_click(b, -1, true, false)
	return editor.document.paths[-1]

func _reflect(editor, index: int) -> void:
	var edit := Edit.new()
	edit._reflect(editor.document, index)
	editor._commit_topology("Reflect", edit)

func _key(editor, redo := false) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_Z
	event.ctrl_pressed = true
	event.shift_pressed = redo
	event.pressed = true
	editor.get_viewport().push_input(event, true)

func _prefixes() -> bool:
	var docs := [Sketch.new(), Sketch.new()]
	for i in docs.size():
		docs[i]._set_player(i + 1)
	var used := {}
	for i in 1025:
		for doc: Sketch in docs:
			var path := doc._new_path()
			path.start = doc._reserve_nodes(2)
			path.finish = path.start + 1
			path.points = PackedVector2Array([Vector2.ZERO, Vector2.ONE])
			doc._append_path(path)
			if used.has(path._path_id):
				return false
			used[path._path_id] = true
	return docs[0].paths[-1]._path_id == (1 << 32) + 1025 and docs[1].paths[-1]._path_id == (2 << 32) + 1025

func _layout_stable() -> bool:
	for editor in scene._editors:
		var panel := editor.get_node("Workspace/SidePanel") as Control
		var drawing := editor.get_node("Workspace/Drawing") as Control
		var initial := panel.get_global_rect()
		var plan := drawing.get_global_rect()
		var coords := editor.get_node("%Coordinates") as Label
		for value in ["X 411221.56   Y 5282009.50   Z 1583.78 m   Centreline", "X 0.00   Y 0.00   Z —", ""]:
			coords.text = value
			await process_frame
			await process_frame
			if initial != panel.get_global_rect() or plan != drawing.get_global_rect():
				return false
	return true

func _endpoint(host: bool, shifted := false):
	var doc := Reader.new().read("res://tests/network.xml")
	if shifted:
		doc.offset[0] += 1
	Verify.Elevation.derive(doc)
	Host.Batch.Areas._derive(doc)
	return Host.new(doc, 0) if host else Guest.new(doc, 1)

func _ordering() -> void:
	var h = _endpoint(true)
	var g = _endpoint(false)
	var wrong = _endpoint(false, true)
	assert(not wrong._connect_base(h._hello()))
	assert(h._connect_base(g._hello()) and g._connect_base(h._hello()))
	var packet := var_to_bytes({"seq": 1, "target": 0})
	h._receive(packet)
	h._receive(packet)
	assert(h._error and h._reply().is_empty() and h._log.is_empty())
	h = _endpoint(true)
	assert(h._connect_base(g._hello()))
	h._receive(var_to_bytes({"seq": 2, "target": 0}))
	assert(h._error and h._log.is_empty())
	g._receive(var_to_bytes({"revision": 1, "processed": 0, "accepted": [], "rejected": []}))
	assert(g._error and g._log.is_empty())
	# Missing, regressing, impossible and incomplete acknowledgement boundaries.
	for boundary in [null, -1, 2, 1, 0]:
		g = _endpoint(false)
		assert(g._connect_base(h._hello()))
		g._queue({"target": 0}, "Undo")
		g._requests()
		var invalid := {"revision": 0, "accepted": [], "rejected": []}
		if boundary != null:
			invalid.processed = boundary
		if boundary == 0:
			invalid.rejected.append({"seq": 1, "reason": "premature"})
		g._receive(var_to_bytes(invalid))
		assert(g._error and g._pending.size() == 1 and g._sent_count == 1 and not g._log)
	# A delayed duplicate must stop the receiver before reapplying anything.
	h = _endpoint(true)
	g = _endpoint(false)
	assert(h._connect_base(g._hello()) and g._connect_base(h._hello()))
	var edit := Edit.new()
	edit._reflect(h._doc, 2)
	edit._apply(h._doc, true)
	Host.Batch.Areas._repair(h._doc, Verify.Elevation._repair(h._doc))
	h._submit(0, true)
	var reply: PackedByteArray = h._reply()
	g._receive(reply)
	assert(not g._error and g._log == h._log)
	var xml := Writer._encode(g._doc)
	g._receive(reply)
	assert(g._error and g._log.size() == 1 and Writer._encode(g._doc) == xml)
	print("Independent base and message ordering checks passed")

func _run() -> void:
	_ordering()
	root.size = Vector2i(1280, 800)
	assert(_prefixes())
	scene = load("res://tests/TwoEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	scene._join.get_node("Form/Buttons/Connect").pressed.emit()
	assert(scene._current().guest and scene._current().guest._log.is_empty())
	await process_frame
	await process_frame
	assert(await _layout_stable())
	var monitor = scene._editors[0].get_node("%TransferMonitor")
	var tabs = scene._editors[0].get_node("%Panels")
	assert(tabs.get_tab_title(monitor.get_index()) == "monitor")
	assert(not tabs.get_tab_bar().get_offset_buttons_visible())
	assert(monitor.get_index() == scene._editors[0].get_node("%files").get_index() + 1)
	tabs.current_tab = monitor.get_index()
	session = scene._current().host
	guest = scene._current().guest
	var a = scene._editors[0]
	var b = scene._editors[1]
	assert(monitor.visible and not b.get_node("%TransferMonitor").visible)
	assert(a.get_node("%Update").get_popup().is_item_checked(6))
	assert(a.get_node("%Back").text == "Undo" and b.get_node("%BackAlt").text == "Redo")
	for editor in [a, b]:
		assert(editor.get_node("%Back").disabled and editor.get_node("%BackAlt").disabled)
	a._draw_click(Vector2(2, 5), -1, false, false)
	assert(not a.get_node("%Back").disabled and a.get_node("%BackAlt").disabled)
	a._back()
	assert(a.get_node("%Back").disabled)
	var previous: PopupMenu
	for menu in [a.get_node("%File"), a.get_node("%Display"), b.get_node("%View"), b.get_node("%Action")]:
		menu.show_popup()
		await process_frame
		assert(menu.get_popup().visible and (not previous or not previous.visible))
		previous = menu.get_popup()
	previous.hide()
	var master: Sketch = session._batch._doc
	var n := master.paths.size()
	assert(a.document == master and b.document != master and guest._doc == b.document)
	assert(_check())
	var p := _draw(a, Vector2(10, 30), Vector2(30, 40))
	var q := _draw(b, Vector2(50, 70), Vector2(60, 80))
	assert(p.start != q.start and p.finish != q.finish)
	assert(p.start >> 32 == 1 and q.start >> 32 == 2)
	assert(p._path_id == (1 << 32) + 1 and q._path_id == (2 << 32) + 1)
	var r := _draw(b, q.points[-1], Vector2(90, 90), q.finish)
	assert(master.paths.size() == n + 1 and session._pending.size() == 1 and guest._pending.size() == 2)
	assert(session._log.size() == 1 and guest._log.is_empty())
	assert(monitor._rows.get_root().get_child_count() == 1)
	assert(not guest._doc._paths_by_id.has(p._path_id))
	assert(not master._paths_by_id.has(q._path_id))
	var submitted := 0
	for proposal in guest._pending:
		submitted += proposal.packet.size()
	scene._deliver()
	assert(_check())
	assert(session._log.size() == 3)
	assert(monitor._replayed == submitted and monitor._queued.is_empty())
	assert(monitor._sent > session._log[0].size)
	assert(monitor._rows.get_root().get_child_count() == 3)
	monitor._rows.get_root().get_first_child().select(0)
	assert("Added path P1:1" in monitor._details.text)
	assert(not monitor.get_node("Bar/Follow").button_pressed)
	var left: Sketch.OnePath = master._paths_by_id[p._path_id]
	var right: Sketch.OnePath = master._paths_by_id[q._path_id]
	var tail: Sketch.OnePath = master._paths_by_id[r._path_id]
	assert(left.start != right.start and left.finish != right.finish and right.finish == tail.start)
	assert(tail.finish != right.start and tail.finish != right.finish)
	assert(q.start == right.start and q.finish == right.finish and r.finish == tail.finish)
	print("Player 2 kept ", right.start, " -> ", right.finish, " -> ", tail.finish)
	# Reverse arrival order. Both players deliberately join the same node.
	var shared := right.finish
	var u := _draw(b, master.positions[shared], Vector2(130, 120), shared)
	var v := _draw(a, master.positions[shared], Vector2(110, 80), shared)
	assert(v._path_id == p._path_id + 1 and u._path_id == q._path_id + 2)
	scene._deliver()
	assert(_check())
	assert(master._nodes[shared].pathcount == 4)
	assert(monitor._dirty and "Added path P1:1" in monitor._details.text)
	monitor.get_node("Bar/Follow").button_pressed = true
	assert(monitor._rows.get_root().get_child_count() == 5)
	monitor.get_node("Bar/Traffic").button_pressed = true
	# P2's pending deletion loses to a local host edit, even when
	# P2 clicked first. A different stroke still applies.
	b._selected.assign([n])
	b._delete_selected()
	_reflect(a, n)
	_reflect(b, n)
	scene._deliver()
	assert(_check())
	assert(session._log.size() == 7 and session._rejected == 1)
	var notes := []
	for row in monitor._rows.get_root().get_children():
		notes.append(row.get_text(3))
	assert("Rejected · Intervening edit" in notes)
	monitor.get_node("Bar/History").button_pressed = true
	assert(monitor._rows.get_root().get_child_count() == 7)
	assert(master.paths[n].start == left.finish)
	# Local undo before delivery is itself an edit, never a rollback echo.
	_reflect(a, n)
	a._history.undo()
	scene._tick()
	assert(_check())
	assert(session._log.size() == 9 and session._rejected == 1)
	assert(master.paths[n].start == left.finish)
	# The pre-delivery undo went onto redo, not the player's undo stack.
	assert(a._shared_history._target(true) == 8 and session._log[8].reverses == 7)
	assert(a._shared_history._target(false) == 5)
	# Both draw independently and retain their IDs. A later append makes B's stroke non-terminal.
	var first := _draw(a, Vector2(240, 230), Vector2(300, 300))
	var second := _draw(b, Vector2(350, 350), Vector2(380, 380))
	scene._deliver()
	assert(a._shared_history._target(true) == -1)
	var id := second._path_id
	var endpoint: int = master._paths_by_id[id].start
	assert(endpoint == second.start)
	var extra := _draw(a, Vector2(410, 410), Vector2(470, 470))
	scene._deliver()
	var saved := Writer._encode(master)
	b.get_node("%Back").pressed.emit()
	assert(guest._pending.size() == 1 and master._paths_by_id.has(id))
	scene._deliver()
	assert(_check() and not master._paths_by_id.has(id))
	assert(master._paths_by_id.has(first._path_id) and master._paths_by_id.has(extra._path_id))
	# B's stroke now precedes A's extra stroke. Keep this correction in
	# both directions without modifying the original end-of-drawing anchor.
	var undo_index: int = session._log.size() - 1
	var initial: int = session._log[undo_index].root
	assert(session._history_batch(initial).after.order[id] == 0)
	assert(session._history_batch(undo_index).before.order[id] == extra._path_id)
	b.get_node("%BackAlt").pressed.emit()
	scene._deliver()
	assert(_check() and Writer._encode(master) == saved)
	assert(master._paths_by_id[id].start == endpoint)
	assert(session._history_batch(undo_index + 1).after.order[id] == extra._path_id)
	assert(session._history_batch(initial).after.order[id] == 0)
	# A remote change invalidates undo. Refusal must leave the stroke and
	# history intact, including the ability to retry once A undoes Reflect.
	_reflect(a, master._paths_by_id[id]._index)
	scene._deliver()
	var conflict := Writer._encode(master)
	var count: int = b._shared_history._target(false)
	_key(b)
	scene._deliver()
	assert(session._conflict and session._rejected == 2)
	assert(b._shared_history._target(false) == count and b._shared_history._target(true) == -1)
	assert(_check() and Writer._encode(master) == conflict)
	_key(a)
	scene._deliver()
	assert(Writer._encode(master) == saved)
	# Even without a change to the stroke, a new join protects its endpoint.
	_draw(a, master.positions[endpoint], Vector2(500, 500), endpoint)
	scene._deliver()
	_key(b)
	scene._deliver()
	assert(session._conflict and session._rejected == 3)
	assert(master._nodes[endpoint].pathcount == 2 and _check())
	_key(a)
	scene._deliver()
	_key(b)
	scene._deliver()
	assert(not master._paths_by_id.has(id) and not session._conflict)
	_key(b, true)
	scene._deliver()
	assert(_check() and Writer._encode(master) == saved)
	# Identical concurrent changes: the losing player also pressed Undo
	# before delivery. That inverse cannot cancel the winning player's edit.
	count = b._shared_history._target(false)
	_reflect(a, n)
	_reflect(b, n)
	_key(b)
	scene._deliver()
	assert(session._rejected == 5 and b._shared_history._target(false) == count)
	assert(Writer._encode(master) != saved and _check())
	_key(a)
	scene._deliver()
	assert(_check() and Writer._encode(master) == saved)
	# One shared target. Concurrent undo requests cannot undo two
	# different edits, and personal history follows the original author.
	var last := _draw(b, Vector2(530, 520), Vector2(550, 570))
	scene._deliver()
	var index: int = session._log.size() - 1
	var personal: int = a._shared_history._target(false)
	assert(personal != index and b._shared_history._target(false) == index)
	monitor.get_node("Controls/Shared").button_pressed = true
	assert(session._shared and not guest._shared)
	_key(a)
	_key(b)
	scene._deliver()
	assert(session._log.size() == index + 2 and session._rejected == 6)
	assert(session._log[-1].player == 0 and session._log[-1].reverses == index)
	assert(not master._paths_by_id.has(last._path_id) and _check())
	monitor.get_node("Controls/Shared").button_pressed = false
	assert(a._shared_history._target(false) == personal)
	assert(b._shared_history._target(true) == index + 1)
	_key(b, true)
	scene._deliver()
	assert(session._log[-1].reverses == index + 1 and session._log[-1].root == index)
	assert(master._paths_by_id[last._path_id].finish == last.finish and _check())
	_key(b)
	scene._deliver()
	var branch := _draw(b, Vector2(570, 520), Vector2(600, 580))
	scene._deliver()
	assert(branch._path_id > last._path_id and branch.start > last.finish)
	assert(b._shared_history._target(true) == -1)
	# Undo and redo before the first acknowledgement form one chain.
	var root_index: int = session._log.size()
	_reflect(b, master._paths_by_id[branch._path_id]._index)
	_key(b)
	_key(b, true)
	scene._deliver()
	assert(session._log.size() == root_index + 3)
	assert(session._log[-1].root == root_index and session._log[-1].reverses == root_index + 1)
	assert(not session._log[-1].undone and _check())
	# Save through the real editor. A staged receipt must use compact
	# XML numbers and a fresh generation without changing live IDs.
	var live := master.positions.keys()
	var ids: Array = session._batch._ids()
	var target := "user://shared-save.xml"
	assert(a._write_copy(target) == OK)
	scene._deliver()
	assert(_check())
	var reopened := Reader.new().read(target)
	assert(reopened._generation > 0 and master._generation == 0)
	assert(master.positions.keys().slice(0, live.size()) == live)
	assert(session._batch._ids().slice(0, ids.size()) == ids)
	var mapping := Writer._xml_nodes(master.paths)
	for i in master.paths.size():
		var original := master.paths[i]
		var copy := reopened.paths[i]
		assert(copy._path_id == i + 1 and copy.points == original.points)
		assert(copy.start == mapping.get(original.start, original.start))
		assert(copy.finish == mapping.get(original.finish, original.finish))
	assert(reopened.positions.size() == master.positions.size())
	assert(reopened.positions.keys().max() < Sketch._ID_SPACE)
	Verify.Elevation.derive(reopened)
	for node in master.positions:
		assert(master.heights.get(node) == reopened.heights.get(mapping.get(node, node)))
	assert("Saved file" not in reopened.paths[-1]._label.text and "Saved file" in master.paths[-1]._label.text)
	print("Shared undo, redo, fresh branch and compact save passed. Highest XML node ", reopened.positions.keys().max())
	for doc in [a.document, b.document]:
		var check := Verify.new()
		print(check._check(doc, true, true))
		assert(check._issues.is_empty())
	tabs.current_tab = 0
	assert(not monitor.is_processing() and not monitor._traffic and not monitor._queued)
	_reflect(a, n)
	scene._deliver()
	assert(not monitor._traffic)
	tabs.current_tab = monitor.get_index()
	assert(monitor._rows.get_root().get_child_count() == session._log.size())
	assert(not monitor._sent and not monitor._replayed)
	# A restored path still has intervening history. Check the individual
	# monitors with independent visibility and traffic totals.
	tabs.current_tab = 0
	var left_panel = a.get_node("%TransferMonitor")
	var right_panel = b.get_node("%TransferMonitor")
	for editor in [a, b]:
		editor.get_node("%Update").get_popup().id_pressed.emit(6)
	assert(left_panel.visible and right_panel.visible)
	right_panel.get_node("Bar/Traffic").button_pressed = true
	assert(left_panel.get_node("Bar/History").button_pressed)
	var previous_rejections: int = session._rejected
	var initial_xml := Writer._encode(master)
	_reflect(a, n)
	a._back()
	b._selected.assign([n])
	b._delete_selected()
	var deletion: Dictionary = bytes_to_var(guest._pending[-1].packet)
	assert(bytes_to_var(deletion.edit).ids.size() == 1 and not bytes_to_var(deletion.edit).after.paths and not bytes_to_var(deletion.edit).has("before"))
	scene._deliver()
	assert(_check() and session._rejected == previous_rejections + 1 and Writer._encode(master) == initial_xml)
	assert("Intervening edit" in guest._conflict)
	assert(left_panel._replayed == var_to_bytes(deletion).size() and left_panel._sent > session._log[-2].size + session._log[-1].size)
	assert("Private rollback" in right_panel._traffic.map(func(event): return event.note))
	assert(right_panel._sent == left_panel._replayed and right_panel._replayed == left_panel._sent)
	for editor in [a, b]:
		editor.get_node("%Update").get_popup().id_pressed.emit(6)
	assert(not left_panel.visible and not right_panel.visible)
	assert(not left_panel.is_processing() and not right_panel.is_processing() and not left_panel._traffic and not right_panel._traffic)
	# Deleting a different path still conflicts when another player
	# has just made an attachment to the endpoint being removed.
	var isolated := _draw(a, Vector2(700, 710), Vector2(800, 850))
	scene._deliver()
	var joint := isolated.finish
	_draw(a, master.positions[joint], Vector2(820, 900), joint)
	b._selected.assign([b.document._paths_by_id[isolated._path_id]._index])
	b._delete_selected()
	scene._deliver()
	assert(_check() and session._rejected == previous_rejections + 2)
	assert(master._paths_by_id.has(isolated._path_id))
	for entry in session._log:
		assert(entry.has("packet") == (entry.reverses < 0))
	_holds(a, b, left_panel, right_panel)
	_crossing(a, b, left_panel, right_panel)
	print("Two-editor reconciliation passed")
	quit()

func _holds(a, b, left, right) -> void:
	for editor in [a, b]:
		editor.get_node("%Update").get_popup().id_pressed.emit(6)
	var host_hold = left.get_node("Controls/Hold")
	var guest_hold = right.get_node("Controls/Hold")
	host_hold.button_pressed = true
	var drawn := _draw(b, Vector2(17, 84), Vector2(19, 99))
	scene._tick()
	assert(session._doc._paths_by_id.has(drawn._path_id))
	assert(session._log.size() == guest._log.size() + 1 and not left._sent and right._sent)
	assert("1 queued" in left.get_node("Summary").text)
	assert(not b.get_node("%Back").disabled)
	guest_hold.button_pressed = true
	_draw(a, Vector2(150, 84), Vector2(151, 99))
	b._back()
	assert(not b.get_node("%BackAlt").disabled)
	host_hold.button_pressed = false
	assert(guest._pending.size() == 1 and not guest._doc._paths_by_id.has(drawn._path_id))
	guest_hold.button_pressed = false
	assert(_check() and not session._doc._paths_by_id.has(drawn._path_id))
	assert(not b.get_node("%BackAlt").disabled)
	b._redo()
	assert(b.get_node("%BackAlt").disabled and b.get_node("%Back").disabled)
	scene._tick()
	assert(_check() and session._doc._paths_by_id.has(drawn._path_id))
	guest_hold.button_pressed = true
	var local := _draw(b, Vector2(32, 5), Vector2(34, 9))
	var remote := _draw(a, Vector2(41, 5), Vector2(46, 9))
	scene._tick()
	assert(guest._doc._paths_by_id.has(remote._path_id) and guest._doc._paths_by_id.has(local._path_id))
	assert(not session._doc._paths_by_id.has(local._path_id))
	guest_hold.button_pressed = false
	assert(_check())
	guest_hold.button_pressed = true
	b._selected.assign([b.document._paths_by_id[local._path_id]._index])
	b._delete_selected()
	_reflect(a, a.document._paths_by_id[local._path_id]._index)
	scene._tick()
	assert(guest._doc._paths_by_id.has(local._path_id) and guest._pending.size() == 1)
	var rejected: int = session._rejected
	guest_hold.button_pressed = false
	assert(_check() and session._rejected == rejected + 1)
	host_hold.button_pressed = true
	guest_hold.button_pressed = true
	_draw(a, Vector2(410, 5), Vector2(460, 9))
	_draw(b, Vector2(510, 5), Vector2(560, 9))
	guest_hold.button_pressed = false
	_draw(a, Vector2(610, 5), Vector2(660, 9))
	_draw(b, Vector2(710, 5), Vector2(760, 9))
	scene._tick()
	assert(session._log.size() == guest._log.size() + 4)
	host_hold.button_pressed = false
	assert(_check() and left._sent == right._replayed and right._sent == left._replayed)
	print("Independent holds, delayed undo, rebase, conflicts and traffic totals passed")

func _crossing(a, b, left, right) -> void:
	var replies = left.get_node("Controls/Delay")
	var requests = right.get_node("Controls/Delay")
	replies.select(2)
	requests.select(1)
	var base: int = guest._processed
	var sent: int = right._sent
	var first := _draw(b, Vector2(910, 20), Vector2(920, 30))
	scene._tick()
	assert(right._sent > sent and left._replayed == sent and scene._current().to_host.size() == 1)
	scene._tick()
	assert(session._doc._paths_by_id.has(first._path_id) and scene._current().to_guest.size() == 1)
	assert(bytes_to_var(scene._current().to_guest.front().bytes).processed == base + 1)
	# The second request is already sent when the first reply arrives.
	var second := _draw(b, Vector2(930, 20), Vector2(940, 30))
	scene._tick()
	assert(guest._sent_count == 2 and scene._current().to_host and scene._current().to_guest)
	scene._tick()
	assert(guest._processed == base + 1 and guest._sent_count == 1)
	assert(guest._pending.size() == 1 and guest._doc._paths_by_id.has(second._path_id))
	assert(not guest._requests() and not guest._error)
	scene._tick()
	scene._tick()
	assert(guest._processed == base + 2 and _check())

	# A host update crosses a deletion, then the rejection crosses a new stroke.
	requests.select(2)
	replies.select(1)
	b._selected.assign([b.document._paths_by_id[first._path_id]._index])
	b._delete_selected()
	_reflect(a, a.document._paths_by_id[first._path_id]._index)
	scene._tick()
	scene._tick()
	assert(guest._processed == base + 2 and guest._sent_count == 1)
	assert(guest._doc._paths_by_id.has(first._path_id))
	var rejected: int = guest._rejected
	scene._tick()
	_draw(b, Vector2(950, 20), Vector2(960, 30))
	scene._tick()
	assert(guest._rejected == rejected + 1 and guest._processed == base + 3)
	assert(guest._sent_count == 1 and not guest._requests())
	for i in 4:
		scene._tick()
	assert(_check() and guest._processed == base + 4)

	# Reducing delay cannot let a reversal overtake the original request.
	var undone := _draw(b, Vector2(970, 20), Vector2(980, 30))
	scene._tick()
	requests.select(0)
	b._back()
	scene._tick()
	assert(scene._current().to_host.size() == 2 and guest._sent_count == 2)
	for i in 2:
		scene._tick()
	assert(guest._processed == base + 6 and not session._doc._paths_by_id.has(undone._path_id))
	# Change delay on the reply link too, with an undo already in flight.
	replies.select(3)
	_draw(b, Vector2(990, 20), Vector2(1000, 30))
	scene._tick()
	b._back()
	scene._tick()
	replies.select(0)
	_draw(a, Vector2(1010, 20), Vector2(1020, 30))
	scene._tick()
	assert(scene._current().to_guest.size() == 3 and guest._sent_count == 2)
	for i in 4:
		scene._tick()
	assert(_check() and not scene._current().to_host and not scene._current().to_guest)
	assert(left._sent == right._replayed and right._sent == left._replayed)
	print("Crossing messages passed through guest request ", guest._processed)
