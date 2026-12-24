extends SceneTree

const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")
const Verify = preload("../addons/tunnelx/editor/verification.gd")
const Sketch = preload("../addons/tunnelx/document/sketch.gd")
var scene
var session

func _initialize() -> void:
	call_deferred("_run")

func _check() -> bool:
	if session._error or session._pending:
		print("Delivery failed: ", session._error)
		return false
	var server = session._server
	var doc = server._doc
	var bytes := Writer._encode(doc)
	for peer in session._peers:
		var copy = peer._doc
		if peer._records != server._records or peer._ids() != server._ids():
			return false
		if copy.positions.keys() != doc.positions.keys() or copy.positions != doc.positions:
			return false
		if copy.heights != doc.heights or copy.surveyed != doc.surveyed or copy._areas.size() != doc._areas.size():
			return false
		if Writer._encode(copy) != bytes:
			return false
	print(scene.get_node("Server/Status").text, "   ·   ", doc.paths.size(), " paths agree")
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

func _blocks() -> bool:
	var pool := Sketch._PathRanges.new(1)
	var docs := [Sketch.new(), Sketch.new()]
	for doc in docs:
		doc._reserve_paths(pool)
	var used := {}
	for i in 1025:
		for doc: Sketch in docs:
			var path := doc._new_path()
			path.start = i * 2
			path.finish = path.start + 1
			path.points = PackedVector2Array([Vector2.ZERO, Vector2.ONE])
			doc._append_path(path)
			if used.has(path._path_id):
				return false
			used[path._path_id] = true
	return docs[0].paths[-1]._path_id == 2049 and docs[1].paths[-1]._path_id == 3073

func _layout_stable() -> bool:
	for control in scene.get_node("Server").get_children():
		if control.get_theme_color("font_color").get_luminance() > 0.2:
			return false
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

func _run() -> void:
	root.size = Vector2i(1280, 800)
	assert(_blocks())
	scene = load("res://tests/TwoEditors.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	assert(await _layout_stable())
	scene.get_node("Server/Hold").button_pressed = true
	session = scene._session
	var a = scene._editors[0]
	var b = scene._editors[1]
	var master: Sketch = session._server._doc
	var n := master.paths.size()
	assert(a.document != b.document and a.document != master and b.document != master)
	assert(_check())
	var p := _draw(a, Vector2(10, 30), Vector2(30, 40))
	var q := _draw(b, Vector2(50, 70), Vector2(60, 80))
	assert(p.start == q.start and p.finish == q.finish)
	assert(p._path_id == n + 1 and q._path_id == n + 1025)
	var r := _draw(b, q.points[-1], Vector2(90, 90), q.finish)
	assert(master.paths.size() == n and session._pending.size() == 3)
	scene.get_node("Server/Deliver").pressed.emit()
	assert(_check())
	assert(session._accepted == 3 and session._renumbered == 3)
	var left: Sketch.OnePath = master._paths_by_id[p._path_id]
	var right: Sketch.OnePath = master._paths_by_id[q._path_id]
	var tail: Sketch.OnePath = master._paths_by_id[r._path_id]
	assert(left.start != right.start and left.finish != right.finish and right.finish == tail.start)
	assert(tail.finish != right.start and tail.finish != right.finish)
	print("Local ", q.start, " -> ", q.finish, " -> ", r.finish, " became ", right.start, " -> ", right.finish, " -> ", tail.finish)
	# Reverse arrival order. Both players deliberately join the same node.
	var shared := right.finish
	var u := _draw(b, master.positions[shared], Vector2(130, 120), shared)
	var v := _draw(a, master.positions[shared], Vector2(110, 80), shared)
	assert(v._path_id == n + 2 and u._path_id == n + 1027)
	scene._deliver()
	assert(_check())
	assert(master._nodes[shared].pathcount == 4 and session._renumbered == 4)
	# Both submit against the same before value. First wins exactly once.
	_reflect(b, n)
	a._selected.assign([n])
	a._delete_selected()
	# A different stroke queued behind the rejected delete still applies.
	_reflect(a, n + 1)
	scene._deliver()
	assert(_check())
	assert(session._accepted == 7 and session._rejected == 1)
	assert(master.paths[n].start == left.finish)
	# Local undo before delivery is itself an edit, never a rollback echo.
	_reflect(a, n)
	a._history.undo()
	scene.get_node("Server/Hold").button_pressed = false
	scene._tick()
	assert(_check())
	assert(session._accepted == 9 and session._rejected == 1)
	assert(master.paths[n].start == left.finish)
	# The pre-delivery undo went onto redo, not the player's undo stack.
	assert(a._shared_history._redo.size() == 1)
	assert(a._shared_history._undo.size() == 3)
	scene.get_node("Server/Hold").button_pressed = true
	# Both draw independently. Player B's accepted endpoints differ from
	# the speculative ones. A later append makes B's stroke non-terminal.
	var first := _draw(a, Vector2(240, 230), Vector2(300, 300))
	var second := _draw(b, Vector2(350, 350), Vector2(380, 380))
	scene._deliver()
	assert(a._shared_history._redo.is_empty())
	var id := second._path_id
	var corrected: int = master._paths_by_id[id].start
	assert(corrected != second.start)
	var extra := _draw(a, Vector2(410, 410), Vector2(470, 470))
	scene._deliver()
	var saved := Writer._encode(master)
	b.get_node("%Back").pressed.emit()
	assert(session._pending.size() == 1 and master._paths_by_id.has(id))
	scene._deliver()
	assert(_check() and not master._paths_by_id.has(id))
	assert(master._paths_by_id.has(first._path_id) and master._paths_by_id.has(extra._path_id))
	_key(b, true)
	scene._deliver()
	assert(_check() and Writer._encode(master) == saved)
	assert(master._paths_by_id[id].start == corrected)
	# A remote change invalidates undo. Refusal must leave the stroke and
	# history intact, including the ability to retry once A undoes Reflect.
	_reflect(a, master._paths_by_id[id]._index)
	scene._deliver()
	var conflict := Writer._encode(master)
	var count: int = b._shared_history._undo.size()
	_key(b)
	scene._deliver()
	assert(session._conflict and session._rejected == 2)
	assert(b._shared_history._undo.size() == count and b._shared_history._redo.is_empty())
	assert(_check() and Writer._encode(master) == conflict)
	_key(a)
	scene._deliver()
	assert(Writer._encode(master) == saved)
	# Even without a change to the stroke, a new join protects its endpoint.
	_draw(a, master.positions[corrected], Vector2(500, 500), corrected)
	scene._deliver()
	_key(b)
	scene._deliver()
	assert(session._conflict and session._rejected == 3)
	assert(master._nodes[corrected].pathcount == 2 and _check())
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
	count = b._shared_history._undo.size()
	_reflect(a, n)
	_reflect(b, n)
	_key(b)
	scene._deliver()
	assert(session._rejected == 5 and b._shared_history._undo.size() == count)
	assert(Writer._encode(master) != saved and _check())
	_key(a)
	scene._deliver()
	assert(_check() and Writer._encode(master) == saved)
	for doc in [master, a.document, b.document]:
		var check := Verify.new()
		print(check._check(doc, true, true))
		assert(check._issues.is_empty())
	print("Two-editor reconciliation passed")
	quit()
