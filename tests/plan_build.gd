extends "lamport.gd"

var _watch := false
var _worst := 0
var _stage := 0
var _frames := 0
var _previous := 0
var _gap := 0
var _deliver := false
var _restarted := false

func _sample(editor) -> void:
	if not _watch:
		return
	var start := Time.get_ticks_usec()
	if start - _previous > 20000:
		print("Long gap ", editor._plan_build._progress if editor._plan_build else 100, " ", (start - _previous)*0.001)
	_gap = maxi(_gap, start - _previous)
	_previous = start
	_frames += 1
	var stage: int = editor._plan_build._progress if editor._plan_build else 100
	if editor._plan_build and stage >= 85 and _deliver:
		print("Delivering remote edit at ", stage, "%")
		_deliver = false
		for tick in 8:
			scene._tick()
	elif not _deliver and stage < 20 and editor._history._log:
		_restarted = true
	_end.call_deferred(start, stage)

func _end(start: int, stage: int) -> void:
	if not _watch:
		return
	var elapsed := Time.get_ticks_usec() - start
	if elapsed > _worst:
		_worst = elapsed
		_stage = stage
	if elapsed > 6000:
		print("Slow slice ", stage, " ", elapsed * 0.001)

func _timed(i: int) -> void:
	var editor = scene._editors[i]
	editor.hide()
	await _connect(i)
	await _join(i)
	assert(editor._plan_pending)
	var sample := _sample.bind(editor)
	process_frame.connect(sample)
	var host = scene._editors[0]
	var spatial = preload("spatial_check.gd")
	var view
	if i == 2:
		view = spatial._attach(editor)
		host._change_style(1)
		_draw(host, Vector2.ZERO, Vector2(25, 15))
		await process_frame
		_deliver = true
	await process_frame
	_frames = 0
	_worst = 0
	_gap = 0
	_watch = true
	var start := Time.get_ticks_usec()
	_previous = start
	_sample(editor)
	assert(await editor.prepare_plan_progressive())
	var ready := Time.get_ticks_usec()
	editor.show()
	var shown := Time.get_ticks_usec()
	for frame in 4:
		await process_frame
	_watch = false
	process_frame.disconnect(sample)
	print("P", i+1, " total ms ", (ready-start)*0.001, " frames ", _frames, " worst busy ms ", _worst*0.001, " stage ", _stage, " gap ms ", _gap*0.001, " show ms ", (shown-ready)*0.001)
	assert(not editor._plan_pending and not editor._plan_build)
	if i == 2:
		assert(_restarted and editor._history._log.size() == 1)
		while view._layers[0]._faces or view._layers[0]._pending:
			await process_frame
		spatial._check(view)
		view.free()
	session = host._history
	guest = editor._history
	assert(_check())
	preload("plan_check.gd")._check(editor)

func _interrupt(editor, switch: bool) -> void:
	await process_frame
	assert(editor._plan_build and not await editor.prepare_plan_progressive())
	if switch:
		editor._switch_sketch(editor.get_node("%sketches")._list.get_root().get_first_child())
	else:
		editor.show()

func _cancel(editor) -> void:
	var sketches = editor.get_node("%sketches")
	var fish = sketches._editing
	var blank = sketches._list.get_root().get_first_child()
	editor.hide()
	editor._switch_sketch(blank)
	editor._switch_sketch(fish)
	_interrupt(editor, true)
	assert(not await editor.prepare_plan_progressive())
	assert(sketches._editing == blank and editor.world._doc == editor.document)
	editor._switch_sketch(fish)
	_interrupt(editor, false)
	assert(not await editor.prepare_plan_progressive())
	assert(editor.visible and not editor._plan_pending)
	preload("plan_check.gd")._check(editor)
	print("Duplicate request, sketch switch and early show passed")

func _progress_button() -> void:
	var pane := scene.get_child(1) as Control
	var button: Button = pane.get_node("Prepare")
	var bar: ProgressBar = pane.get_node("Progress")
	await _connect(1)
	assert(button.visible)
	button.pressed.emit()
	assert(button.disabled and bar.visible and bar.indeterminate)
	button.pressed.emit()
	var seen := false
	while button.disabled:
		seen = seen or (bar.value > 0 and bar.value < 100 and not bar.indeterminate)
		await process_frame
	assert(seen and not bar.visible and not button.visible and scene._editors[1].visible)
	assert(not scene._editors[1]._plan_pending)
	print("Progress bar and repeat-click guard passed")

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await _timed(1)
	await _timed(2)
	await _cancel(scene._editors[1])
	scene.free()
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	await _progress_button()
	scene.queue_free()
	await process_frame
	quit()
