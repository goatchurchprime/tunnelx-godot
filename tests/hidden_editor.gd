extends "lamport.gd"

# Three independent Fishface editors. P3 keeps rendering the cave while
# its editor Control is hidden, as on a stowed VR display.
const Spatial = preload("spatial_check.gd")
const Plan = preload("plan_check.gd")

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	for i in [1, 2]:
		await _connect(i)
		await _join(i)
	await _settle()
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var live = Spatial._attach(c)
	var plan = c.get_node("%Plan")
	var panel = c.get_node("%subs")
	var previous = panel._tree.get_root()
	c.get_node("%TransferMonitor/Controls/Shared").button_pressed = true
	assert(c.get_node("%Back").disabled)
	var writes: int = c.world._writes
	var fills: int = c.world._fills
	var n: int = a.document.paths.size()
	var id := -1
	for leg in a.document.paths:
		if leg.tail == "1623.290.claw_crane.3":
			id = leg.start
			break
	assert(id >= 0, "Pass fishfacerazor3.xml after --")
	var start: Vector2 = a.document.positions[id]
	c.hide()
	assert(plan.render_target_update_mode == SubViewport.UPDATE_DISABLED)
	a._change_style(1)
	var wall = _draw(a, start, start + Vector2(20, 0), id)
	var next = _draw(a, wall.points[-1], start + Vector2(20, 20), wall.finish)
	a._draw_click(next.points[-1], next.finish, false, false)
	a._draw_click(start, id, true, false)
	await _drain()
	assert(c.document._areas.size() == c.world._faces.size() + 1)
	var before = b._begin_edit()
	b._apply_membership({b.document.paths[n+1]: PackedStringArray(["Hidden test"])})
	b._commit_edit("Add to Subset", before)
	await _drain()
	assert(c._panels_pending and c._history._batch._subsets_changed)
	assert(not panel._items.has("Hidden test") and panel._tree.get_root() == previous)
	assert(c.world._writes > writes and c.world._fills == fills)
	assert(c.world._lines.has(wall._path_id))
	assert(c.get_node("%Back").disabled)
	# Time the same deliveries on the visible and hidden recipients.
	var visible_root = b.get_node("%subs")._tree.get_root()
	var timings := [[], []]
	for i in 11:
		var edit := Edit.new()
		var moved := Edit._copy(a.document, a.document.paths[n])
		moved.points = PackedVector2Array([start, start + Vector2(10, -5-i%2), start + Vector2(20, 0)])
		edit._replace(a.document, n, moved)
		a._commit_topology("Move wall", edit)
		_collab(0)._process(0)
		for tick in 8:
			scene._tick()
		for player in [1, 2]:
			var endpoint = _collab(player)
			assert(endpoint._active.inbox.size() == 1)
			var begin := Time.get_ticks_usec()
			endpoint._process(0)
			if i:
				timings[player-1].append((Time.get_ticks_usec()-begin)/1000.0)
		await process_frame
	await _drain()
	for i in timings.size():
		var samples: Array = timings[i]
		samples.sort()
		print(["Visible P2", "Hidden P3"][i], " median receive and editor refresh ms ", (samples[4]+samples[5])/2)
	assert(c.world._fills == fills and panel._tree.get_root() == previous)
	assert(is_instance_valid(visible_root) and visible_root == b.get_node("%subs")._tree.get_root())
	Spatial._check(live)
	var t := Time.get_ticks_usec()
	c.show()
	print("P3 show ms ", (Time.get_ticks_usec()-t)/1000.0)
	assert(not c.get_node("%Back").disabled)
	assert(not c._panels_pending and plan.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	assert(panel._items.has("Hidden test") and c.world._fills > fills)
	Plan._check(c)
	previous = panel._tree.get_root()
	c.hide()
	_reflect(a, n)
	await _drain()
	t = Time.get_ticks_usec()
	c.show()
	print("P3 wall-only show ms ", (Time.get_ticks_usec()-t)/1000.0)
	assert(is_instance_valid(previous) and previous == panel._tree.get_root())
	Plan._check(c)
	# Repeated hide/show, including a reversal and remote annotations.
	c.hide()
	b._back()
	await _drain()
	a._selected.assign([9545])
	a._publish_selection()
	a._write_text()
	var dialog = a.get_node("%WriteTextDialog")
	dialog._text.text = "Remote label "
	dialog._text.text_changed.emit()
	a._clear_selection()
	await _drain()
	assert(live._layers[0]._notes.any(func(note): return note.text.strip_edges() == "Remote label"))
	assert(panel._items.has("Hidden test"))
	c.show()
	assert(not panel._items.has("Hidden test"))
	Plan._check(c)
	# Annotation-only replay has no geometry rebuild flag.
	c.hide()
	a._back()
	await _drain()
	assert(c._panels_pending and not c._history._batch._rebuild)
	assert(not live._layers[0]._notes.any(func(note): return note.text.strip_edges() == "Remote label"))
	c.show()
	assert(not c._panels_pending)
	Plan._check(c)
	# Switching replaces the pending panel work with the new sketch's layout.
	var original = c.get_node("%sketches")._editing
	c.hide()
	_reflect(a, n)
	await _drain()
	var saved := Writer._encode(a.document)
	assert(c._panels_pending)
	b._request_file("res://tests/relative_z.xml")
	await _settle()
	assert(not c._panels_pending and c.document.paths.size() == 4)
	c.show()
	Plan._check(c)
	c._switch_sketch(original)
	assert(Writer._encode(c.document) == saved)
	Plan._check(c)
	print("Hidden P3 replay, 3D geometry, panels, undo, annotations and sketch switches passed")
	quit()
