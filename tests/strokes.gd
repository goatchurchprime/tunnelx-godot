extends SceneTree

const Sketch = preload("res://addons/tunnelx/document/sketch.gd")
# Run with a real rendering driver. A headless dummy renderer has no pixels.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var view := preload("res://addons/tunnelx/editor/SketchViewport.tscn").instantiate()
	root.add_child(view)
	var sketch := Sketch.new()
	var wall := sketch._new_path()
	wall.style = "wall"
	wall.points = PackedVector2Array([Vector2(-100, 0), Vector2(0, -100), Vector2(100, 0)])
	sketch.paths.append(wall)
	var estimated := sketch._new_path()
	estimated.style = "estwall"
	estimated.points = PackedVector2Array([Vector2(-100, 50), Vector2(-83, 50), Vector2(100, 50)])
	sketch.paths.append(estimated)
	var camera = view.get_node("Camera3D")
	camera.plan()
	camera.size = root.size.y * 0.1
	var world = view.get_node("SketchWorld")
	world.display(sketch)
	var ink = world.get_node("Paths").material_override
	ink.set_shader_parameter("width_m", 0.2)
	await RenderingServer.frame_post_draw
	var pixels := root.get_texture().get_image()
	var centre := root.size / 2
	for x in range(-100, 101):
		var pixel := pixels.get_pixelv(centre + Vector2i(x, absi(x) - 100))
		assert(pixel.b > 0.9 and pixel.r < 0.1, "Gap at diagonal x = %d" % x)
	# Period is 24 pixels. The second segment starts 17 pixels into the
	# pattern and must continue it without restarting the half dash.
	for x in range(0, 190, 24):
		assert(pixels.get_pixelv(centre + Vector2i(x - 100, 50)).r < 0.1)
		assert(pixels.get_pixelv(centre + Vector2i(x - 88, 50)).r > 0.9)
	ink.set_shader_parameter("selected_path", 0)
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	var selected := pixels.get_pixelv(centre + Vector2i(0, -100))
	assert(selected.r > 0.9 and selected.g < 0.1 and selected.b > 0.9)
	assert(pixels.get_pixelv(centre + Vector2i(-100, 50)).r < 0.1)
	var mask := Image.create(256, 1, false, Image.FORMAT_R8)
	mask.fill(Color.BLACK)
	mask.set_pixel(1, 0, Color.WHITE)
	ink.set_shader_parameter("selection_mask", ImageTexture.create_from_image(mask))
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	assert(pixels.get_pixelv(centre + Vector2i(-100, 50)).is_equal_approx(Color.MAGENTA))
	assert(pixels.get_pixelv(centre + Vector2i(0, -100)).is_equal_approx(Color.MAGENTA))
	wall.splined = true
	world.display(sketch)
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	var d := Vector2(1, -1).normalized() * 5.0
	for i in 101:
		var point := wall.points[0].bezier_interpolate(wall.points[0] + d,
				wall.points[1] - Vector2(2 * d.x, 0), wall.points[1], i / 100.0)
		assert(pixels.get_pixelv(centre + Vector2i(point.floor())).is_equal_approx(Color.MAGENTA))
	# A twofold zoom doubles both the line thickness and the dash period.
	ink.set_shader_parameter("selected_path", -1)
	camera.size *= 0.5
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	assert(pixels.get_pixelv(centre + Vector2i(-200, 103)).is_equal_approx(Color.MAGENTA))
	assert(pixels.get_pixelv(centre + Vector2i(-200, 105)).is_equal_approx(Color.WHITE))
	assert(pixels.get_pixelv(centre + Vector2i(-176, 100)).is_equal_approx(Color.WHITE))
	# Drafts stay solid at Detail width across both fixed and moving segments.
	var preview := preload("res://addons/tunnelx/editor/drawing_preview.gd").new()
	view.add_child(preview)
	preview.material_override = ink
	preview._cursor = estimated.points[-1]
	preview._render(estimated.points.slice(0, 2), estimated.style)
	sketch.paths.pop_back()
	world.display(sketch)
	await RenderingServer.frame_post_draw
	var draft_pixels := root.get_texture().get_image()
	for x in range(-198, 199):
		assert(draft_pixels.get_pixelv(centre + Vector2i(x, 100)).is_equal_approx(Color.MAGENTA))
	assert(draft_pixels.get_pixelv(centre + Vector2i(-180, 103)).is_equal_approx(Color.WHITE))
	preview.mesh = null
	sketch.paths.clear()
	assert(ink.get_shader_parameter("pitch_whiskers"))
	ink.set_shader_parameter("pitch_whiskers", false)
	var pitch := wall
	pitch.style = "pitchbound"
	pitch.points = PackedVector2Array([Vector2(-40,-10), Vector2(0,-10), Vector2(40,-10)])
	var ceiling := sketch._new_path()
	ceiling.style = "ceilingbound"
	ceiling.points = PackedVector2Array([Vector2(40,7), Vector2(0,7), Vector2(-40,7)])
	estimated.points = PackedVector2Array([Vector2(-40,16), Vector2(40,16)])
	sketch.paths.assign([pitch, ceiling, estimated])
	ink.set_shader_parameter("width_m", 0.0625)
	ink.set_shader_parameter("selected_path", 0)
	camera.size = root.size.y / 80.0
	world.display(sketch)
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	# Eight pixels per sketch unit. Both active paths mark the right side
	# of the first segment, even when pointing in opposite directions.
	for y in [-45, 22]:
		assert(pixels.get_pixelv(centre + Vector2i(0, y)).is_equal_approx(Color.MAGENTA))
	for y in [-110, 86]:
		assert(pixels.get_pixelv(centre + Vector2i(0, y)).is_equal_approx(Color.WHITE))
	# Toggle the repeated pitch marks without rebuilding the path mesh.
	ink.set_shader_parameter("pitch_whiskers", true)
	await RenderingServer.frame_post_draw
	var whiskers := root.get_texture().get_image()
	for x in range(-310, 320, 20):
		assert(whiskers.get_pixelv(centre + Vector2i(x, -64)).is_equal_approx(Color.MAGENTA))
		assert(whiskers.get_pixelv(centre + Vector2i(x, -96)).is_equal_approx(Color.WHITE))
		assert(whiskers.get_pixelv(centre + Vector2i(x, 42)) == pixels.get_pixelv(centre + Vector2i(x, 42)))
	ink.set_shader_parameter("pitch_whiskers", false)
	await RenderingServer.frame_post_draw
	assert(root.get_texture().get_image().get_data() == pixels.get_data())
	preview._cursor = pitch.points[-1]
	preview._render(pitch.points.slice(0, 2), pitch.style)
	sketch.paths[0] = sketch._new_path()
	sketch.paths[0].points = PackedVector2Array([Vector2.ZERO])
	world.display(sketch)
	await RenderingServer.frame_post_draw
	draft_pixels = root.get_texture().get_image()
	for x in range(-318, 319):
		assert(draft_pixels.get_pixelv(centre + Vector2i(x, -80)).is_equal_approx(Color.MAGENTA))
	assert(draft_pixels.get_pixelv(centre + Vector2i(0, -45)).is_equal_approx(Color.WHITE))
	for style in ["ceilingbound", "connective", "wall"]:
		preview._render(pitch.points.slice(0, 2), style)
		await RenderingServer.frame_post_draw
		assert(root.get_texture().get_image().get_data() == draft_pixels.get_data())
	preview.mesh = null
	sketch.paths[0] = pitch
	ink.set_shader_parameter("selected_path", -1)
	mask.fill(Color.BLACK)
	ink.set_shader_parameter("selection_mask", ImageTexture.create_from_image(mask))
	world._detail = true
	world.display(sketch)
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	# The pitch tick interval is 2.5. Ceiling dashes are 2.5 on, 1 off.
	# These checks straddle the bend so a pattern restart would fail.
	for x in range(-310, 320, 20):
		assert(pixels.get_pixelv(centre + Vector2i(x, -64)).r < 0.1)
		assert(pixels.get_pixelv(centre + Vector2i(x, -96)).r > 0.9)
	for x in range(306, -310, -28):
		assert(pixels.get_pixelv(centre + Vector2i(x, 47)).r < 0.1)
		assert(pixels.get_pixelv(centre + Vector2i(x + 14, 56)).r > 0.9)
	for x in range(-300, 301, 20):
		assert(pixels.get_pixelv(centre + Vector2i(x, 128)).is_equal_approx(Color.BLACK))
		assert(pixels.get_pixelv(centre + Vector2i(x + 10, 128)).is_equal_approx(Color.WHITE))
	print("Stroke rendering, boundary ticks, dash spacing and solid drawing preview passed")
	await _crossing(world, camera, sketch, centre)
	quit()

func _crossing(world, camera, sketch: Sketch, centre: Vector2i) -> void:
	# Two separate passages cross in plan. The upper wall should erase
	# a narrow strip of lower ink and the upper fill should lighten the rest.
	var styles := preload("../addons/tunnelx/xml/symbol_styles.gd").new()
	styles._groups["test"] = {"default": {"variables": {}, "lines": {"wall": {
		"strokewidth": "7", "shadowstrokewidth": "14", "shadowstrokecolour": "#ffffffff"}}}}
	styles._active = "test"
	world._styles = styles
	camera.size = root.size.y / 20.0
	sketch.paths.clear()
	var faces := []
	for i in 2:
		var wall := sketch._new_path()
		wall.style = "wall"
		wall.start = i * 2
		wall.finish = i * 2 + 1
		var axis := Vector2.RIGHT if i == 0 else Vector2.DOWN
		wall.points = PackedVector2Array([-axis * 80, axis * 80])
		sketch.paths.append(wall)
		var box := Rect2(-80, 0, 160, 80) if i == 0 else Rect2(0, -80, 80, 160)
		var face := Sketch.OneArea.new()
		face.walk.append(i + 1)
		face.bounds = box
		face.z = float(i)
		face.points = PackedVector2Array([box.position, Vector2(box.end.x, box.position.y),
			box.end, Vector2(box.position.x, box.end.y)])
		face._colour = Color(1, 0, 0, 0.5) if i == 0 else Color(0, 0, 1, 0.5)
		face._mask_colour = Color(1, 1, 1, 0.5)
		faces.append(face)
	world._order_layers(faces, sketch.paths)
	world.display(sketch)
	world.get_node("AreaFill").mesh = preload("../addons/tunnelx/rendering/area_fill.gd")._mesh(faces, true)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	assert(image.get_pixelv(centre).is_equal_approx(Color.BLACK))
	assert(image.get_pixelv(centre + Vector2i(-10, 0)).is_equal_approx(Color.WHITE))
	assert(image.get_pixelv(centre + Vector2i(-20, 0)).is_equal_approx(Color.BLACK))
	var lower_ink := image.get_pixelv(centre + Vector2i(20, 0))
	var overlap := image.get_pixelv(centre + Vector2i(20, 20))
	assert(absf(lower_ink.r - 0.25) < 0.02 and absf(lower_ink.b - 0.75) < 0.02)
	assert(absf(overlap.g - 0.375) < 0.02 and absf(overlap.b - 0.875) < 0.02)
	print("Detail area mask, wall outline and crossing order passed")

	# Check both triangle order inside one group and sorting across groups.
	world._detail = false
	world._doc = sketch
	world.get_node("AreaFill").mesh = null
	world.get_node("Paths").hide()
	for separate in [false, true]:
		if separate:
			for j in world._FACES * 2:
				var spacer := Sketch.OneArea.new()
				spacer._visible = false
				faces.insert(1, spacer)
		for i in 2:
			world._areas_now(faces)
			var low = world._faces[faces.front().get_instance_id()]
			var high = world._faces[faces.back().get_instance_id()]
			assert((low != high) == separate)
			await RenderingServer.frame_post_draw
			var pixel := root.get_texture().get_image().get_pixelv(centre + Vector2i(20, 20))
			assert(absf(pixel.b - (0.75 if i == 0 else 0.5)) < 0.02 and absf(pixel.g - 0.25) < 0.02, str(pixel))
			faces.reverse()
	for face in faces:
		face.free()
	print("Grouped area crossing and reordering passed")
