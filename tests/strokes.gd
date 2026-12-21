extends SceneTree

# Run with a real rendering driver. A headless dummy renderer has no pixels.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var view := preload("res://editor/SketchViewport.tscn").instantiate()
	root.add_child(view)
	var sketch := preload("res://addons/tunnelx/document/sketch.gd").new()
	var wall := preload("res://addons/tunnelx/document/sketch.gd").Stroke.new()
	wall.style = "wall"
	wall.splined = true
	wall.points = PackedVector2Array([Vector2(-100, 0), Vector2(0, -100), Vector2(100, 0)])
	sketch.paths.append(wall)
	var estimated := preload("res://addons/tunnelx/document/sketch.gd").Stroke.new()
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
	# A twofold zoom doubles both the line thickness and the dash period.
	ink.set_shader_parameter("selected_path", -1)
	camera.size *= 0.5
	await RenderingServer.frame_post_draw
	pixels = root.get_texture().get_image()
	assert(pixels.get_pixelv(centre + Vector2i(-200, 103)).is_equal_approx(Color.MAGENTA))
	assert(pixels.get_pixelv(centre + Vector2i(-200, 105)).is_equal_approx(Color.WHITE))
	assert(pixels.get_pixelv(centre + Vector2i(-176, 100)).is_equal_approx(Color.WHITE))
	# Drafts stay solid at Detail width across both fixed and moving segments.
	var preview := preload("res://editor/drawing_preview.gd").new()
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
	var pitch := wall
	pitch.style = "pitchbound"
	pitch.points = PackedVector2Array([Vector2(-40,-10), Vector2(0,-10), Vector2(40,-10)])
	var ceiling := preload("../addons/tunnelx/document/sketch.gd").Stroke.new()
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
	preview._cursor = pitch.points[-1]
	preview._render(pitch.points.slice(0, 2), pitch.style)
	sketch.paths[0] = preload("../addons/tunnelx/document/sketch.gd").Stroke.new()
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
	quit()
