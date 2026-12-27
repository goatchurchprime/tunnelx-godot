extends SceneTree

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
	if session._error or guest._error:
		print("Delivery failed: ", session._error, guest._error)
		return false
	var source = session._batch
	var doc = source._doc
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
	for batch in [source, peer]:
		if batch._order != batch._ids() or batch._node_order != batch._doc.positions.keys():
			return false
		for i in batch._doc.paths.size():
			if batch._doc.paths[i]._index != i:
				return false
	if peer._records != source._records or peer._order != source._order:
		return false
	if copy.positions.keys() != doc.positions.keys() or copy.positions != doc.positions:
		return false
	if copy.heights != doc.heights or copy.surveyed != doc.surveyed or copy._areas.size() != doc._areas.size():
		return false
	if Writer._encode(copy) != bytes:
		return false
	print(session._log.size(), " applied", "   ·   ", doc.paths.size(), " paths agree")
	return true

func _draw(editor, a: Vector2, b: Vector2, start := -1) -> Sketch.OnePath:
	editor._draw_click(a, start, false, false)
	editor._draw_click(b, -1, true, false)
	return editor.document.paths[-1]

func _reflect(editor, index: int) -> void:
	var edit := Edit.new()
	edit._reflect(editor.document, index)
	editor._commit_topology("Reflect", edit)

func _collab(i: int):
	return scene._editors[i].get_node("Collaboration")

func _peers() -> Array:
	return scene._editors.map(func(editor): return editor._history)

func _step() -> void:
	await process_frame
	scene._tick()
	await process_frame

func _settle() -> void:
	for tick in 8:
		await _step()
	for i in 3:
		while _collab(i)._mirrors:
			await process_frame

func _connect(i: int) -> void:
	scene.get_child(i).get_node("Connect").pressed.emit()
	await _settle()
	assert(not _collab(i)._button.disabled)

func _join(i: int) -> void:
	_collab(i)._button.pressed.emit()
	while _collab(i)._loading:
		await process_frame
	assert(not _collab(i).visible)

func _drain() -> void:
	for tick in 8:
		await _step()
	for link in scene._links:
		assert(link.queue.is_empty())
	for peer in _peers():
		assert(not peer._error and not peer._outbox)
		assert(peer._timeline == _peers()[0]._timeline)
		assert(peer._writers == _peers()[0]._writers)
		assert(peer._clock == _peers()[0]._clock)
	session = _peers()[0]
	for i in [1, 2]:
		guest = _peers()[i]
		assert(_check())
	print("Converged at ", session._timeline.size(), " edits, ", session._timeline.size() - session._log.size(), " skipped")

func _run() -> void:
	scene = _fixed_scene()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await _connect(1)
	await _join(1)
	await _connect(2)
	await _join(2)
	await process_frame
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var peers = _peers()
	var spatial = preload("spatial_check.gd")
	var views = [spatial._attach(a), spatial._attach(c)]
	assert(scene._links.map(func(link): return link.delay.selected) == [1,2,3,4,5,6])
	var n: int = a.document.paths.size()
	var first := _draw(a, Vector2(12, 22), Vector2(23, 26))
	var second := _draw(b, Vector2(31, 20), Vector2(41, 52))
	_draw(c, Vector2(85, 44), Vector2(113, 71))
	await _step()
	assert(scene._links.all(func(link): return link.queue.size() == 1))
	await _drain()
	assert(a.document.paths[n]._path_id == first._path_id and a.document.paths[n + 1]._path_id == second._path_id)

	# A stroke joining two existing endpoints changes no marker positions.
	# Undo it after another author appends, then redo before that later path.
	var markers: Array = a.document.positions.keys()
	a._draw_click(first.points[-1], first.finish, false, false)
	a._draw_click(second.points[0], second.start, true, false)
	var bridge: int = a.document.paths.back()._path_id
	assert(a.document.positions.keys() == markers)
	await _drain()
	var later := _draw(b, Vector2(150, 10), Vector2(175, 20))
	await _drain()
	var joined := Writer._encode(a.document)
	a._back()
	await _drain()
	assert(not a.document._paths_by_id.has(bridge) and a.document.paths.back()._path_id == later._path_id)
	a._redo()
	await _drain()
	assert(Writer._encode(a.document) == joined and a.document.paths[n + 3]._path_id == bridge)
	a._back()
	b._back()
	await _drain()
	assert(a.document.positions.keys() == markers and a.document.paths.size() == n + 3)

	# B removes both paths before C hears A's earlier Reflect. C's own
	# change is initially skipped, then becomes valid again when B fails.
	for i in 6:
		scene._links[i].delay.select([2, 6, 3, 1, 5, 4][i])
	_reflect(a, n)
	b._selected.assign([n, n + 1])
	b._delete_selected()
	_reflect(c, n + 1)
	await _step()
	await _step()
	assert(peers[2]._timeline[-1].reason == "Path changed")
	await _drain()
	assert(peers[2]._timeline[-1].reason == "" and peers[2]._timeline[-2].reason == "Path changed")
	for view in views:
		while view._layers[0]._faces or view._layers[0]._pending:
			await process_frame
		spatial._check(view)
	assert(a.document.paths.size() == n + 3)
	for pane in scene._editors:
		preload("plan_check.gd")._check(pane)
	print("Previously skipped edit revived after a late conflict")

	# Reversals name the original edit even if another entry slots in ahead.
	_draw(a, Vector2(50, 70), Vector2(65, 82))
	_draw(b, Vector2(88, 71), Vector2(98, 82))
	b._back()
	_draw(c, Vector2(103, 85), Vector2(115, 99))
	await _drain()
	assert(b.get_node("%BackAlt").disabled == false)
	b._redo()
	await _drain()
	assert(a.document.paths.size() == n + 6)

	# All three reverse the very same edit. Exactly one succeeds.
	for panel in scene._editors.map(func(editor): return editor.get_node("%TransferMonitor")):
		panel.get_node("Controls/Shared").button_pressed = true
	for editor in scene._editors:
		editor._back()
	await _drain()
	assert(a.document.paths.size() == n + 5)
	assert(session._timeline[-1].reason and session._timeline[-2].reason)
	# A new attachment protects an otherwise unmodified deleted path.
	var joint := first._path_id
	var path = a.document._paths_by_id[joint]
	_draw(a, path.points[-1], Vector2(195, 81), path.finish)
	b._selected.assign([b.document._paths_by_id[joint]._index])
	b._delete_selected()
	await _drain()
	assert(session._timeline[-1].reason == "Joins changed")
	# A causal child can arrive before the parent via a shorter direct link.
	for i in 6:
		scene._links[i].delay.select([1, 6, 3, 2, 5, 4][i])
	var parent := _draw(a, Vector2(210, 82), Vector2(235, 99))
	await _step()
	await _step()
	assert(b.document._paths_by_id.has(parent._path_id) and not c.document._paths_by_id.has(parent._path_id))
	_reflect(b, b.document._paths_by_id[parent._path_id]._index)
	await _step()
	await _step()
	await _step()
	assert(peers[2]._timeline.back().reason)
	await _drain()
	assert(not peers[2]._timeline.back().reason)
	# Race a real XML wall against a multi-path deletion. The first writer
	# wins, the whole deletion skips, and undo restores the pre-race XML.
	var original := Writer._encode(a.document)
	var wall := -1
	for i in n:
		if a.document.paths[i].style == "wall" and a._deletable(a.document.paths[i]):
			wall = i
			break
	assert(wall >= 0)
	_reflect(a, wall)
	for i in n:
		if b._deletable(b.document.paths[i]):
			b._selected.append(i)
		if b._selected.size() >= 32 and wall in b._selected:
			break
	var count: int = b._selected.size()
	b._delete_selected()
	assert(b.document.paths.size() == a.document.paths.size() - count)
	await _drain()
	assert(session._timeline.back().reason == "Path changed")
	c._back()
	await _drain()
	assert(Writer._encode(a.document) == original)
	print("Restored XML after conflict on original wall ", wall, " against ", count, " deletions")
	a._clear_selection()
	a._selected.append(wall)
	a._publish_selection()
	var was_splined: bool = a.document.paths[wall].splined
	a.get_node("%Spline").button_pressed = not was_splined
	await _drain()
	assert(c.document.paths[wall].splined != was_splined)
	a._back()
	await _drain()
	assert(Writer._encode(c.document) == original)
	for view in views:
		while view._layers[0]._faces or view._layers[0]._pending:
			await process_frame
		spatial._check(view)
	for peer in peers:
		var size: int = peer._timeline.size()
		var duplicate: Array[PackedByteArray] = [peer._timeline[0].packet]
		peer._receive(duplicate)
		assert(not peer._error and peer._timeline.size() == size)
		var check := Verify.new()
		print(check._check(peer._doc, true, true))
		assert(check._issues.is_empty())
	print("Three-peer convergence passed. Rollbacks ", peers.map(func(peer): return peer._rollbacks))
	for pane in scene._editors:
		preload("plan_check.gd")._check(pane)
	quit()


# Exercise the original fixed-slot transport contract independently of hosting.
func _fixed_scene():
	var simulator = load("res://tests/ThreeEditors.tscn").instantiate()
	simulator._fixed_slots = true
	return simulator
