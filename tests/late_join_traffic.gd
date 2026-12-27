extends "rehost.gd"

func _panel(i: int):
	return scene._editors[i].get_node("%TransferMonitor")

func _measure(phase: String) -> void:
	print(phase)
	for i in 3:
		var panel = _panel(i)
		print("P", i + 1, " bytes ", panel._bytes, " fragments ", panel._fragments,
			" categories ", panel._by_kind, " links ", panel._by_peer,
			" duplicates ", panel._duplicates, " / ", panel._duplicate_bytes, " B",
			" replay/geometry peak us ", panel._replay_peak, "/", panel._geometry_peak)
		for side in 2:
			var sum := 0
			for pair in panel._by_kind.values():
				sum += pair[side]
			assert(sum == panel._bytes[side])
		for j in 3:
			if j != i:
				var pair = panel._by_peer.get(scene._ids[j], [0, 0])
				assert(pair[0] == _panel(j)._by_peer.get(scene._ids[i], [0, 0])[1])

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
	scene._action(0)
	scene._action(1)
	await _wait_join()
	_edit(1, fish)
	for i in 5:
		_draw(a, Vector2(20, i), Vector2(30, i))
		_draw(b, Vector2(40, i), Vector2(50, i))
	await _settle()
	await b._load_file(upper)
	var detail: int = _collab(1)._active.key
	for i in 5:
		_draw(b, Vector2(60, i), Vector2(70, i))
	b._back()
	b._redo()
	b.get_node("%sketches")._choose_area_colour(true)
	await _wait_join()
	_agree(fish, 0, 1)
	_agree(detail, 0, 1)
	_measure("Two editors before join")
	assert(_panel(1)._by_kind["Undo / redo"][0] > 0)
	for i in 3:
		_panel(i)._reset()
	scene._action(2)
	await _wait_join()
	_measure("P3 joining settled project")
	_agree(fish, 0, 2)
	_agree(detail, 0, 2)
	var panel = _panel(2)
	assert(panel._duplicates == 12 and panel._duplicate_bytes > 0)
	assert(panel._by_kind["Catch-up"][1] and panel._by_kind["Snapshot"][1])
	c.get_node("%Panels").current_tab = panel.get_index()
	var mode = panel.get_node("Pages/Mode")
	for page in [1, 2]:
		mode.select(page)
		mode.item_selected.emit(page)
		assert(not panel.get_node("Refresh").is_stopped())
		print(panel.get_node("Report").text)
	assert("12 duplicate events" in panel.get_node("Report").text)
	c.get_node("%Panels").current_tab = c.get_node("%sketches").get_index()
	assert(panel.get_node("Refresh").is_stopped())
	for i in 3:
		_panel(i)._reset()
	_draw(a, Vector2(80, 1), Vector2(90, 2))
	await _settle()
	_measure("One live edit to both peers")
	assert(_panel(0)._messages == [2, 0] and panel._duplicates == 0)
	_agree(fish, 0, 2)
	# P2 releases another Upper B edit before the host learns of it.
	# P3 needs this edit from the catalogue even though the rest repeats.
	scene._leave(2)
	await _settle()
	for link in scene._links:
		link.delay.select(6 if link.sender == 1 and link.receiver == 0 else 0)
	for i in 3:
		_panel(i)._reset()
	var crossing = _draw(b, Vector2(9, 9), Vector2(24, 24))
	await process_frame
	await process_frame
	_join_pane(2)
	await _wait_join()
	_measure("P3 rejoining with one P2 edit in flight")
	assert(panel._duplicates == 12)
	assert(not panel._by_kind.has("Live edit"))
	assert(_collab(2)._routes[detail].peer._doc._paths_by_id.has(crossing._path_id))
	_agree(detail, 0, 2)
	_agree(fish, 0, 2)
	quit()
