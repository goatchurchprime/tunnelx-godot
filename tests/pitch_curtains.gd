extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _shot(window, name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	window.get_texture().get_image().save_png("user://" + name + ".png")

func _fixture() -> void:
	# East-going lip with a survey station in each passage. In plan,
	# north is up (-Y) and the whiskers point south (+Y).
	var doc := preload("../addons/tunnelx/document/sketch.gd").new()
	var xy := [Vector2(0,0), Vector2(20,0), Vector2(0,-20), Vector2(20,-20),
			Vector2(0,20), Vector2(20,20), Vector2(5,5)]
	for i in xy.size():
		doc.positions[i] = xy[i]
	for pair in [[0,1],[0,2],[2,3],[3,1],[1,5],[5,4],[4,0],[0,6]]:
		var p := doc._new_path()
		p.start = pair[0]
		p.finish = pair[1]
		p.style = "pitchbound" if not doc.paths else ("connective" if p.finish == 6 else "wall")
		p.points = PackedVector2Array([xy[p.start],xy[p.finish]])
		doc._append_path(p)
	doc.surveyed = {2: 300.0, 5: 0.0}
	preload("../addons/tunnelx/geometry/elevation.gd").derive(doc)
	var faces := preload("../addons/tunnelx/geometry/areas.gd")._derive(doc)
	doc.paths[7]._label = {"text":"p30"}
	var pitch := preload("../addons/tunnelx/spatial/pitch_levels.gd").new()
	pitch._build(doc, faces)
	assert(pitch._banks[1] == Vector2(300,300) and pitch._banks[-1] == Vector2.ZERO)
	assert(pitch._banks[8] == Vector2(300,300))
	var layer = preload("../addons/tunnelx/spatial/Presentation.tscn").instantiate()
	layer._pitch = pitch
	layer._doc = doc
	var dots := PackedVector3Array()
	layer._dotted(dots, PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.RIGHT, Vector3(1,1,0)]), 0.5)
	assert(dots.size() > 4 and dots[0] == Vector3.ZERO and dots[-1].is_equal_approx(Vector3(1,1,0)))
	assert(dots[1].x < dots[2].x and Vector3.RIGHT in dots)
	var triangles := PackedVector3Array()
	for face in faces:
		var contour = layer._surface_contour(face)
		for point in contour:
			assert(point.y == (300 if 1 in face.boundary else 0))
		layer._curtains(face, triangles)
		assert(-1 in face.boundary or triangles.is_empty())
		if -1 in face.boundary:
			assert(triangles.size() == 6)
			triangles.clear()
			pitch._banks[-1] = Vector2(0,600)
			layer._curtains(face, triangles)
			assert(triangles[2] == Vector3(1,30,0) and triangles[2] == triangles[3])
			pitch._banks[-1] = Vector2.ZERO
			triangles.clear()
	layer.free()
	# A station reached through a downhill Connective supplies the lower
	# bank. The same registration can instead specify a relative offset.
	doc.surveyed.erase(5)
	doc.surveyed[6] = 50.0
	doc.paths[7]._label.clear()
	for offset in [0.0, 80.0]:
		doc.paths[7]._area_signal = "zsetrelative" if offset else ""
		doc.paths[7]._z_relative = offset
		preload("../addons/tunnelx/geometry/elevation.gd").derive(doc)
		var adjusted := preload("../addons/tunnelx/spatial/pitch_levels.gd").new()
		adjusted._build(doc, faces)
		assert(adjusted._banks[1] == Vector2(300,300))
		assert(adjusted._banks[-1] == Vector2.ONE * (50 - offset))
	# With only the upper station, an explicit downward step is sufficient.
	doc.surveyed.erase(6)
	var step := doc._new_path()
	step.style = "connective"
	step.start = 2
	step.finish = 4
	step.points = PackedVector2Array([xy[2], xy[4]])
	step._area_signal = "zsetrelative"
	step._z_relative = -80.0
	doc._append_path(step)
	preload("../addons/tunnelx/geometry/elevation.gd").derive(doc)
	var single := preload("../addons/tunnelx/spatial/pitch_levels.gd").new()
	single._build(doc, faces)
	assert(single._banks[1] == Vector2(300,300) and single._banks[-1] == Vector2(220,220))
	print("Synthetic pitch, label, crossing, downhill station and Z-relative offset passed")

func _run() -> void:
	_fixture()
	if OS.get_cmdline_user_args().is_empty():
		quit()
		return
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var doc = editor.document
	var original = doc.heights.duplicate()
	var xml = editor.Writer._encode(doc)
	var start := Time.get_ticks_msec()
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	var toggle = window.get_node("%PitchCurtains")
	await process_frame
	assert(toggle.button_pressed and view._layers[0]._pitch != null)
	assert(editor.get_node("%DisplayIcons/Whiskers").button_pressed)
	assert(editor.world.get_node("Paths").material_override.get_shader_parameter("pitch_whiskers"))
	var layer = view._layers[0]
	var result = layer._pitch
	var elapsed := Time.get_ticks_msec() - start
	assert(doc._areas_ready and doc._areas.size() > 0)
	var seams := 0
	for face in doc._areas:
		if face.effect != 0:
			continue
		for i in face.boundary.size():
			var step = face.boundary[i]
			var prev = face.boundary[i - 1]
			if result._banks.has(step) and result._banks.has(prev):
				var z0: float = result._banks[step][0 if step > 0 else 1]
				var z1: float = result._banks[prev][1 if prev > 0 else 0]
				if z0 != z1:
					seams += 1
	print("Adjacent contour endpoint mismatches ", seams)
	assert(seams == 0)
	var count := 0
	var reversed := 0
	var mixed := 0
	var best := -1
	var score := 0.0
	for step in result._drops:
		var z: Vector2 = result._drops[step] * 0.1
		var path = doc.paths[step - 1]
		if z.x * z.y < -0.01:
			mixed += 1
		if z.x + z.y < -0.2:
			reversed += 1
		if maxf(absf(z.x),absf(z.y)) > 0.1:
			count += 1
		var length: float = path.points[0].distance_to(path.points[-1]) * 0.1
		if minf(z.x,z.y) > 2 and maxf(z.x,z.y) < 20 and length > score:
			score = length
			best = step
	print("Pitch preview ",elapsed," ms. Paired ",result._drops.size()," >10cm ",count," reversed ",reversed," crossing ",mixed," fallback nodes ",result._fallbacks," best ",best)
	assert(best > 0)
	assert(is_equal_approx(layer.get_node("Areas").material_override.get_shader_parameter("pitch_phase"), fposmod(doc.offset[2], 2.0)))
	var p = doc.paths[best-1]
	var a: Vector2 = result._banks[best]
	var b: Vector2 = result._banks[-best]
	var xy: Vector2 = (p.points[0]+p.points[-1]) * 0.05
	print("Path ",best," lip ",a*0.1," foot ",b*0.1," length ",score," at ",xy)
	window._yaw = -(p.points[-1]-p.points[0]).angle()
	window._pitch = 0.38
	window._centre = Vector3(xy.x,(a.x+a.y+b.x+b.y)*0.025,xy.y)
	window.get_node("%Camera").size = maxf(18,score*1.5)
	window._pose()
	var name: String = OS.get_cmdline_user_args()[0].get_file().get_basename()
	await _shot(window,name+"-pitch")
	window.get_node("%SpatialView/Labels")._sync()
	assert(layer._leaders and layer.get_node("Connectives").mesh)
	var centre = window._centre
	if DisplayServer.get_name() == "headless":
		var builds = view._builds
		editor._draw_click(Vector2(40, 10), -1, false, false)
		editor._draw_click(Vector2(50, 10), -1, true, false)
		await process_frame
		await process_frame
		assert(view._builds == builds and layer._pitch != result)
		editor._back()
		await process_frame
		await process_frame
		assert(view._builds == builds and layer._pitch._banks == result._banks)
	toggle.button_pressed = false
	assert(window._centre == centre and view._layers[0]._pitch == null)
	await _shot(window,name+"-smooth")
	# The embedded VR view builds through a temporary SpatialView. Compare
	# its published banks and stripe phase against the observer above.
	var sources := [view._layers[0]._source]
	for enabled in [true, false]:
		view._pitch_preview = enabled
		var published: bool = await view.rebuild_progressive(sources, null)
		assert(published)
		var built = view._layers[0]
		var phase = built.get_node("Areas").material_override.get_shader_parameter("pitch_phase")
		if enabled:
			assert(built._pitch != null, "Progressive build lost pitch preview")
			assert(built._pitch._banks == result._banks and built._pitch._drops == result._drops)
			assert(is_equal_approx(phase, fposmod(doc.offset[2], 2.0)))
		else:
			# Headless rendering may return null for an unset shader uniform.
			assert(built._pitch == null and (phase == null or phase == -1.0))
		print("Progressive pitch preview ", enabled, " phase ", phase)
	assert(doc.heights == original and editor.Writer._encode(doc) == xml)
	print("Pitch comparison passed")
	quit()
