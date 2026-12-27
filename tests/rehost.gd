extends "lamport.gd"

func _wait_join() -> void:
	while scene._joining >= 0:
		await _step()
	await _settle()

func _edit(i: int, key: int) -> void:
	var editor = scene._editors[i]
	var panel = editor.get_node("%sketches")
	for row in panel._list.get_root().get_children():
		if row.get_metadata(0).get("collaboration") == _collab(i)._routes[key]:
			editor._switch_sketch(row)
			return
	assert(false)

func _agree(key: int, i: int, j: int) -> void:
	session = _collab(i)._routes[key].peer
	guest = _collab(j)._routes[key].peer
	assert(session._timeline == guest._timeline and session._writers == guest._writers)
	assert(_check())

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var upper := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/204/204allupperB-godotclean.xml")
	if a.document.paths.size() < 20:
		upper = "res://tests/relative_z.xml"
	var fish: int = _collab(0)._active.key
	var first = _draw(a, Vector2(23, 7), Vector2(41, 13))
	var original = a._history
	scene._action(0)
	assert(a._history == original and scene._host == 0)
	await b._load_file(upper)
	var old = b.document
	_draw(b, Vector2.ZERO, Vector2(10, 1))
	scene._action(1)
	var prompt = scene.get_child(1).get_node("Discard")
	assert(prompt.visible and scene._joining < 0)
	prompt.hide()
	assert(b.document == old and _collab(0)._routes.size() == 1)
	scene._join_room(1)
	scene._leave(1)
	assert(b.document == old)
	# Mismatch must leave the old project intact.
	var route = _collab(0)._routes[fish]
	var source: String = route.source
	route.source = upper
	scene._join_room(1)
	await _wait_join()
	assert(b.document == old and not scene._online.has(1))
	route.source = source
	# Disconnect in the middle of a worker load, then join an empty host.
	scene._join_room(1)
	while not _collab(1)._preparing and scene._joining == 1:
		scene._tick()
	assert(_collab(1)._preparing)
	scene._leave(0)
	while _collab(1)._preparing:
		await process_frame
	assert(b.document == old)
	scene._action(2)
	scene._join_room(1)
	await _wait_join()
	assert(not b.document and not _collab(1)._routes)
	await c._load_file(upper)
	await _settle()
	assert(b.document and not _collab(1)._active)
	_edit(1, _collab(2)._active.key)
	assert(b.world.visible)
	scene._leave(2)
	# Fresh room for the P1/P2/P3 example after abandoned slot reservations.
	scene.free()
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await process_frame
	a = scene._editors[0]
	b = scene._editors[1]
	c = scene._editors[2]
	first = _draw(a, Vector2(23, 7), Vector2(41, 13))
	scene._action(0)
	scene._action(1)
	_draw(a, Vector2(50, 2), Vector2(55, 4))
	await _wait_join()
	assert(_collab(1)._slot == 2 and not _collab(1)._active)
	_agree(fish, 0, 1)
	_edit(1, fish)
	var second = _draw(b, Vector2(30, 20), Vector2(31, 25))
	await b._load_file(upper)
	var detail: int = _collab(1)._active.key
	_draw(b, Vector2(30, 40), Vector2(70, 50))
	b.get_node("%sketches")._choose_area_colour(true)
	await _settle()
	_agree(detail, 0, 1)
	scene._action(1)
	scene._action(0)
	_edit(1, fish)
	b._back()
	assert(not b.document._paths_by_id.has(second._path_id))
	b._redo()
	var offline = _draw(b, Vector2(72, 23), Vector2(77, 21))
	scene._action(1)
	scene._action(2)
	await _wait_join()
	assert(scene._host == 1 and _collab(1)._slot == 2 and _collab(2)._slot == 3)
	assert(c.get_node("%sketches")._by_subset and not _collab(2)._active)
	_agree(fish, 1, 2)
	_agree(detail, 1, 2)
	assert(c.document._paths_by_id.has(first._path_id) and c.document._paths_by_id.has(offline._path_id))
	_edit(2, fish)
	var third = _draw(c, Vector2(2, 11), Vector2(6, 31))
	b._back()
	await _settle()
	assert(not c.document._paths_by_id.has(offline._path_id))
	assert(b.document._paths_by_id.has(third._path_id))
	# The guest catalogue reaches the returning player before the host
	# snapshot. Its first edit overlaps the snapshot, its next one doesn't.
	for link in scene._links:
		if link.receiver == 0:
			link.delay.select(0 if link.sender == 2 else 6)
		elif link.sender == 2 and link.receiver == 1:
			link.delay.select(6)
	_draw(c, Vector2(88, 90), Vector2(90, 91))
	_collab(2)._process(0)
	var hold = c.get_node("%TransferMonitor/Controls/Hold")
	hold.button_pressed = true
	var held = _draw(c, Vector2(95, 90), Vector2(97, 91))
	scene._join_room(0)
	await _step()
	assert(scene._joining == 0 and not scene._buffer.is_empty())
	await _wait_join()
	assert(not a.document._paths_by_id.has(held._path_id))
	hold.button_pressed = false
	await _settle()
	assert(a.document._paths_by_id.has(held._path_id))
	assert(_collab(0)._slot == 4)
	_edit(0, fish)
	var fourth = _draw(a, Vector2(10, 10), Vector2(60, 60))
	assert(fourth.start >> 32 == 4 and fourth._path_id >> 32 == 4)
	await _settle()
	_agree(fish, 0, 1)
	_agree(fish, 0, 2)
	# Reverse the delays. The host snapshot now arrives first, followed
	# by a guest's new drawing, presentation and live edit on that drawing.
	scene._leave(0)
	for link in scene._links:
		if link.receiver == 0:
			link.delay.select(6 if link.sender == 2 else 0)
	await c._load_file("res://tests/relative_z.xml" if upper != "res://tests/relative_z.xml" else "res://tests/network.xml")
	var extra: int = _collab(2)._active.key
	c.get_node("%sketches")._choose_area_colour(false)
	scene._join_room(0)
	_draw(c, Vector2(12, 18), Vector2(14, 20))
	await _wait_join()
	await _settle()
	assert(not a.get_node("%sketches")._by_subset and not _collab(0)._active)
	_agree(extra, 0, 1)
	_agree(extra, 0, 2)
	_edit(1, fish)
	_edit(2, fish)
	scene._leave(1)
	assert(scene._online.is_empty())
	_draw(c, Vector2(80, 80), Vector2(82, 90))
	assert(c.document.paths.size() == b.document.paths.size() + 1)
	print("P2 rehosted without P1. P3 and returning P1 (author 4) converged.")
	quit()
