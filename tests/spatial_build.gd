extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Elevation = preload("../addons/tunnelx/geometry/elevation.gd")
const Areas = preload("../addons/tunnelx/geometry/areas.gd")
const OpenSketch = preload("../addons/tunnelx/editor/open_sketch.gd")
const View = preload("../addons/tunnelx/spatial/SpatialView.tscn")

var _ticks := PackedInt64Array()
var _done := []
var _busy := PackedInt64Array()
var _watch := false

func _initialize() -> void:
	call_deferred("_run")
	process_frame.connect(func():
		if _watch:
			_tick())

func _tick() -> void:
	_ticks.append(Time.get_ticks_usec())
	_end_slice.call_deferred(_ticks[-1])

func _end_slice(start: int) -> void:
	if _watch:
		_busy.append(Time.get_ticks_usec() - start)

func _timed(view, source) -> void:
	await process_frame
	_ticks.clear()
	_busy.clear()
	_watch = true
	_tick()
	assert(await view.rebuild_progressive([source], null))
	var elapsed := Time.get_ticks_usec() - _ticks[0]
	var frames := _ticks.size()
	# Include cleanup after the swap in the worst frame measurement.
	for i in 10:
		await process_frame
	_watch = false
	var gaps := 0
	var worst := 0
	for i in range(1, _ticks.size()):
		var gap := _ticks[i] - _ticks[i-1]
		if gap > worst:
			worst = gap
		gaps += int(gap >= 50000)
	_busy.sort()
	print("Main thread ms p95 ",_busy[int(_busy.size()*0.95)]/1000.0," max ", _busy[-1]/1000.0)
	print("Progressive ms ", elapsed/1000.0, " frames ", frames,
			" worst frame ms ", worst/1000.0, " gaps >=50ms ", gaps)

func _compare(a, b) -> void:
	assert(a._bounds() == b._bounds() and a._low == b._low and a._span == b._span)
	assert(a._layers.size() == b._layers.size())
	for i in a._layers.size():
		var x = a._layers[i]
		var y = b._layers[i]
		assert(x._source == y._source and x.position == y.position and x.visible == y.visible)
		assert(x._stations == y._stations and x._leg_points == y._leg_points)
		assert(x._notes.size() == y._notes.size())
		for j in x._notes.size():
			var left: Dictionary = x._notes[j].duplicate()
			var right: Dictionary = y._notes[j].duplicate()
			left.erase("font")
			right.erase("font")
			assert(left == right)
		for part in ["Paths", "Areas", "Centreline", "Symbols"]:
			var first = x.get_node(part)
			var second = y.get_node(part)
			assert(first.get_child_count() == second.get_child_count())
			for j in range(-1, first.get_child_count()):
				var lm = (first if j < 0 else first.get_child(j)).mesh
				var rm = (second if j < 0 else second.get_child(j)).mesh
				assert((lm == null) == (rm == null))
				if lm:
					assert(lm.surface_get_arrays(0) == rm.surface_get_arrays(0))

func _start(view, sources) -> void:
	_done.append(await view.rebuild_progressive(sources, null))

func _run() -> void:
	var doc := Reader.new().read(OS.get_cmdline_user_args()[0])
	Elevation.derive(doc)
	Areas._derive(doc)
	var source := OpenSketch.new(doc, "Fishface")
	root.add_child(source)
	var view = View.instantiate()
	var reference = View.instantiate()
	root.add_child(view)
	root.add_child(reference)
	await _timed(view, source)
	var start := Time.get_ticks_usec()
	reference._rebuild([source], null)
	print("Synchronous ms ", (Time.get_ticks_usec()-start)/1000.0)
	_compare(view, reference)
	await _timed(view, source)
	_compare(view, reference)
	# Changing a label during a build must leave the live layer responsive
	# and the replacement must contain the new label at publication.
	var batch = preload("../addons/tunnelx/editing/edit_batch.gd").new(doc)
	var old = view._layers[0]
	_start(view, [source])
	for i in 65:
		await process_frame
	var edit = preload("../addons/tunnelx/editing/topology.gd").new()
	var path = edit._copy(doc, doc.paths[9545])
	path._label = path._label.duplicate()
	path._label.text = "Edited during build"
	edit._replace(doc, 9545, path)
	edit._apply(doc)
	batch._capture()
	batch._finish_geometry()
	await process_frame
	await process_frame
	assert(view._layers[0] == old and old._notes.any(func(note): return note.text == "Edited during build"))
	while not _done:
		await process_frame
	assert(_done.pop_back())
	reference._rebuild([source], null)
	_compare(view, reference)
	print("Live edit, restart and replacement passed")
	old = view._layers[0]
	var builds: int = view._builds
	_start(view, [source])
	for i in 12:
		await process_frame
		assert(view._layers[0] == old and view._builds == builds)
	view._rebuild([source], null)
	while not _done:
		await process_frame
	assert(not _done.pop_back() and view._builds == builds+1)
	_start(view, [source])
	await process_frame
	root.remove_child(source)
	while not _done:
		await process_frame
	assert(not _done.pop_back())
	source.free()
	# OpenSketch also supports a source without an editor or linked areas.
	var bare := Reader.new().read(OS.get_cmdline_user_args()[0])
	Elevation.derive(bare)
	var other := OpenSketch.new(bare, "Bare")
	root.add_child(other)
	await _timed(view, other)
	assert(not bare._areas_ready)
	reference._rebuild([other], null)
	_compare(view, reference)
	_start(view, [other])
	await process_frame
	assert(await view.rebuild_progressive([], null))
	while not _done:
		await process_frame
	assert(not _done.pop_back() and view._layers.is_empty())
	# Shared deadline and suppression with two coincident surveys.
	var first := OpenSketch.new(Reader.new().read("res://tests/network.xml"), "Detail")
	var second := OpenSketch.new(Reader.new().read("res://tests/network.xml"), "Master")
	for input in [first, second]:
		Elevation.derive(input._state.doc)
		root.add_child(input)
	assert(await view.rebuild_progressive([first, second], second))
	reference._rebuild([first, second], second)
	_compare(view, reference)
	assert(view._layers[1]._drawn == 0)
	# Closing the host during triangulation must release outstanding jobs.
	_start(view, [other])
	while view._building._group == -1:
		await process_frame
	view.free()
	for i in 4:
		await process_frame
	print("Spatial build, refresh, cancellation and shutdown passed")
	quit()
