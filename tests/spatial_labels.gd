extends SceneTree

# Standalone Fishface snapshot like the XR host, without an editor or a Window.
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Elevation = preload("../addons/tunnelx/geometry/elevation.gd")
const OpenSketch = preload("../addons/tunnelx/editor/open_sketch.gd")
const View = preload("../addons/tunnelx/spatial/SpatialView.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var doc := Reader.new().read(OS.get_cmdline_user_args()[0])
	Elevation.derive(doc)
	var source := OpenSketch.new(doc, "Fishface")
	root.add_child(source)
	var view := View.instantiate()
	root.add_child(view)
	view._rebuild([source], null)
	view.position = Vector3(-190, 71, 525)
	var layer = view._layers[0]
	_check_layout(layer)
	var pool = view.get_node("Labels")
	var camera := Camera3D.new()
	camera.far = 5000
	root.add_child(camera)
	camera.current = true
	await process_frame
	var notes: Array = layer._notes
	var colours := {}
	var major := {}
	var focus := Vector3.ZERO
	for note in notes:
		colours[note.colour] = true
		if note.major:
			major[note.id] = true
		if "Daddy Will" in note.text:
			focus = layer.to_global(note.point)
	assert(notes.size() == 438 and major.size() == 4 and colours.size() > 5)
	assert(focus != Vector3.ZERO)
	print(notes.size(), " labels, ", colours.size(), " colours, ", major.size(), " Area or larger")
	camera.rotation.x = -PI / 2
	var peak := 0
	for distance in [25, 75, 150, 400, 2200]:
		camera.position = focus + Vector3.UP * distance
		pool._sync()
		print("Perspective ", distance, " m, ", pool._eligible, " eligible, ", pool._active.size(), " shown")
		peak = maxi(peak, pool._active.size())
		if distance == 2200:
			assert(not pool._active.is_empty())
			for id in pool._active:
				assert(major.has(id))
	assert(peak > 5)
	camera.position = focus + Vector3.UP * 50
	pool._sync()
	_check_palette(layer, pool, view)
	var first: Dictionary = pool._active.duplicate()
	var start := Time.get_ticks_usec()
	for i in 120:
		camera.position.x += 0.01
		pool._process(1.0 / 90)
	print("Moving camera CPU selection and assignment, ", (Time.get_ticks_usec() - start) / 120.0, " us per step")
	var reused := 0
	for id in pool._active:
		if first.has(id):
			assert(first[id] == pool._active[id])
			reused += 1
	assert(reused > 0 and pool._slots.size() <= pool._LIMIT)
	for note in notes:
		if note.id in pool._active:
			var label: Label3D = pool._active[note.id]
			assert(label.global_position.is_equal_approx(layer.to_global(note.point)))
			assert(label.modulate == note.colour and label.text == note.text and not label.fixed_size)
	print("Peak ", peak, " visible, ", pool._slots.size(), " slots allocated, ", reused, " retained during pan")
	_test_stations(view, layer, pool, camera, focus)
	# A dense synthetic field can exceed the cap even when Fishface does not.
	var sample: Dictionary = notes[0]
	notes.clear()
	for i in 100:
		var note := sample.duplicate()
		note.id = i
		note.text = str(i)
		note.extent = Vector2(1.5, 1)
		note.align = Vector2(0.5, 0.5)
		note.metres = 1.5
		note.point = layer.to_local(focus + Vector3(i % 10 - 4.5, 0, floori(i / 10.0) - 4.5) * 6)
		notes.append(note)
	camera.position = focus + Vector3.UP * 50
	pool._sync()
	assert(pool._eligible == 100 and pool._active.size() == 64 and pool._slots.size() == 64)
	layer.hide()
	pool._sync()
	assert(pool._active.is_empty())
	view._rebuild([], null)
	assert(pool._slots.all(func(label): return not label.visible))
	print("100 eligible synthetic labels capped at 64. Hiding and clearing passed.")
	quit()

func _test_stations(view, layer, pool, camera: Camera3D, focus: Vector3) -> void:
	var name := "1623.290.claw_crane.3"
	var point: Vector3 = layer.to_global(layer._stations[name])
	var id := str(layer.get_instance_id(), "/", name)
	camera.position = point + Vector3.UP * 5
	pool._sync()
	assert(pool._active.has(id))
	var label: Label3D = pool._active[id]
	assert(label.text == name and label.global_position.is_equal_approx(point))
	assert(label.modulate == layer._station_colours[name])
	_check_palette(layer, pool, view)
	var start := Time.get_ticks_usec()
	for i in 120:
		camera.position.x += 0.001
		pool._process(1.0 / 90)
	assert(pool._active[id] == label)
	print(name, " at 5 m, ", pool._active.size(), " labels. Near-camera selection ",
			(Time.get_ticks_usec() - start) / 120.0, " us per step")
	# A distant, oversized sketch label must not evict the nearby station.
	var saved: Array = layer._notes
	var far: Dictionary = saved[0].duplicate()
	far.point = layer.to_local(point - Vector3.UP * 10)
	far.align = Vector2(0.5, 1.1)
	far.extent = Vector2(4, 1)
	far.metres = 10
	layer._notes = [far]
	pool._reset()
	camera.position = point + Vector3.UP * 0.35
	pool._sync()
	assert(pool._active.has(id) and not pool._active.has(far.id))
	label = pool._active[id]
	assert(label.font.generate_mipmaps and label.font != ThemeDB.fallback_font)
	assert(is_equal_approx(label.pixel_size * label.font_size, 0.06))
	camera.position = point + Vector3.UP * 0.1
	pool._sync()
	assert(pool._active[id] == label and is_equal_approx(label.pixel_size * label.font_size, 0.06))
	layer._notes = saved
	camera.position = point + Vector3.UP * 5
	layer.get_node("Centreline").hide()
	pool._sync()
	assert(not pool._active.has(id))
	layer.get_node("Centreline").show()
	pool._sync()
	assert(pool._active.has(id))
	camera.position = point + Vector3.UP * 16
	pool._sync()
	assert(pool._active.has(id))
	camera.position = point + Vector3.UP * 17.1
	pool._sync()
	assert(not pool._active.has(id))
	camera.position = point + Vector3.UP * 16
	pool._sync()
	assert(not pool._active.has(id))
	camera.position = point + Vector3.UP * 5
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	pool._sync()
	assert(not pool._active.has(id))
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	# A style change at the same camera pose must update existing slots.
	pool._sync()
	assert(pool._active.has(id))
	var styles = layer._styles
	styles._groups["test"] = {"mapped": {"variables": {}, "labels": {
			"default": {"labelcolour": "#ff387abc"}}}}
	styles._active = "test"
	styles._mapping = {"coconutshy": "mapped"}
	layer._survey({})
	view._mask()
	pool._sync()
	assert(pool._active[id].modulate.is_equal_approx(Color("387abc")))
	# Suppress every shot as if another drawing had claimed the survey.
	layer._leg_ids.fill(0)
	layer._mask({0: true})
	pool._reset()
	pool._sync()
	assert(not layer._stations and not pool._active.has(id))
	assert(pool._slots.size() <= 64)
	camera.position = focus + Vector3.UP * 50
	print("Station range, reuse, visibility and mapped subset colour passed")

# Initial layout runs on workers. Rebuild the same annotations in small
# inline batches and compare by path, independent of mesh packing order.
func _check_layout(layer) -> void:
	var notes := {}
	var strokes := {}
	for note in layer._notes:
		notes[note.path_id] = _fields(note)
	for id in layer._symbols._by_id:
		strokes[id] = layer._symbols._by_id[id].parts[id].points
	assert(notes.size() == 438 and strokes.size() == 800)
	for path in layer._doc.paths:
		if path._symbols or (path.style == "connective" and path._label):
			layer._pending[path._path_id] = true
			if layer._pending.size() == 16:
				layer._update_paths()
	if layer._pending:
		layer._update_paths()
	assert(layer._notes.size() == notes.size() and layer._symbols._by_id.size() == strokes.size())
	for note in layer._notes:
		assert(notes[note.path_id] == _fields(note))
	for id in strokes:
		assert(layer._symbols._by_id[id].parts[id].points == strokes[id])
	print("Parallel and inline Fishface labels and symbol strokes agree")

func _fields(note: Dictionary) -> Dictionary:
	var fields := note.duplicate()
	var font: SystemFont = note.font
	fields.font = [font.font_names, font.font_weight, font.font_italic]
	return fields

# A stationary camera must recolour already assigned slots without losing
# the style colour or confusing the host's transform with survey altitude.
func _check_palette(layer, pool, view) -> void:
	var surface: ShaderMaterial = layer.get_node("Areas").material_override
	assert(not surface.get_shader_parameter("by_depth") and not pool._active.is_empty())
	var original := {}
	for id in pool._active:
		original[id] = pool._active[id].modulate
	surface.set_shader_parameter("by_depth", true)
	pool._sync()
	var changed := 0
	for id in pool._active:
		var label: Label3D = pool._active[id]
		var level: float = (view.to_local(label.global_position).y - view._low) / view._span
		var expected: Color = preload("../addons/tunnelx/spatial/depth.tres").gradient.sample(clampf(level, 0, 1))
		assert(label.modulate.is_equal_approx(expected))
		if original.has(id) and original[id] != label.modulate:
			changed += 1
	assert(changed > 0)
	surface.set_shader_parameter("by_depth", false)
	pool._sync()
	for id in original:
		if pool._active.has(id):
			assert(pool._active[id].modulate == original[id])
	print("Recoloured ", changed, " retained labels by altitude and restored subset colours")
