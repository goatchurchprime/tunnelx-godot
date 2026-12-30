extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Scan = preload("../addons/tunnelx/editing/scan.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var panel = scene.get_node("%img")
	_check_web_paths(scene, panel)
	var menu = scene.get_node("%Images")
	var shift = scene.get_node("%ShiftGround")
	scene.get_node("%Panels").current_tab = 1
	var fish: bool = doc.paths.size() == 11212
	if fish:
		assert(panel._frames.size() == 96)
		var found := 0
		for frame in panel._frames:
			if panel._frames[frame]._resolve(panel._directory):
				found += 1
		print("Local image references resolved ", found, " / ", panel._frames.size())
		var frame = panel._frames.keys()[0]
		var scan: Scan = panel._frames[frame]
		# Subtract the XML doubles before narrowing to local coordinates.
		assert(scan._origin.distance_to(Vector2(1630.50677, -1437.74434)) < 0.001)
		assert(scan._name.ends_with("2007#40/plan2.JPG"))
		if not scan._resolve(panel._directory):
			print("Fishface scan unavailable locally")
			quit(1)
			return
		scene._selected.assign([doc.paths.find(frame)])
		scene._publish_selection()
		assert(menu.get_selected().get_metadata(0) == frame and not menu.get_selected().is_checked(0))
		assert(not panel._loaded and panel._requests.is_empty())
		scene.get_node("%SelectImage").pressed.emit()
		assert(panel._active == frame and panel._loaded)
		scene._list_images()
		assert(not panel.get_node("SelectLegs").disabled)
		panel.get_node("SelectLegs").pressed.emit()
		print("Fishface plan2.JPG selected legs ", scene._selected.size())
		assert(scene._selected.size() == 19)
		var corners := scan._corners()
		for id in scene._selected:
			assert(doc.paths[id].style == "centreline")
			for point in doc.paths[id].points:
				assert(Geometry2D.is_point_in_polygon(point, corners))
		scene._clear_selection()
	else:
		var image := Image.create(128, 64, false, Image.FORMAT_RGB8)
		image.fill(Color.GRAY)
		var file := ProjectSettings.globalize_path("user://test plan.png")
		assert(image.save_png(file) == OK)
		var original := Writer._encode(doc)
		scene.get_node("%OpenScan").file_selected.emit(file)
		assert(panel._loaded and panel._frames.size() == 1)
		scene._back()
		assert(Writer._encode(doc) == original and not panel._page.visible)
		scene._redo()
		assert(panel._loaded and panel._page.visible)
	scene._list_images()
	assert(menu.get_selected().is_checked(0))
	assert(menu.get_selected().get_metadata(0) == panel._active)
	assert(panel._page.visible)
	scene.get_node("%Display").get_popup().id_pressed.emit(7)
	assert(not panel._page.visible)
	scene.get_node("%ShowBackground").button_pressed = true
	assert(panel._page.visible)
	var before := Writer._encode(doc)
	var texture = panel._texture
	var grey = panel.get_node("GreyTracing")
	assert(not grey.button_pressed)
	for enabled in [true, false]:
		grey.button_pressed = enabled
		assert(panel._page.material_override.get_shader_parameter("grey_tracing") == enabled)
		assert(panel._texture == texture and panel._page.visible)
		assert(Writer._encode(doc) == before)
	var count: int = doc.paths.size()
	var positions: Dictionary = doc.positions.duplicate()
	var original_scan: Scan = panel._frames[panel._active]
	var start := original_scan._origin
	var outline: PackedVector2Array = panel._active.points.duplicate()
	scene._select_style(5)
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(20, -10), -1, true, false)
	assert(not shift.disabled)
	shift.pressed.emit()
	assert(doc.paths.size() == count and doc.positions.size() == positions.size())
	var shifted: Scan = panel._frames[panel._active]
	assert(shifted._origin.distance_to(start + Vector2(20, -10)) < 0.001)
	for i in outline.size():
		assert((outline[i] + Vector2(20, -10)).distance_to(panel._active.points[i]) < 0.002)
	scene._back()
	assert(doc.paths.size() == count + 1 and panel._page.visible)
	scene._back()
	assert(Writer._encode(doc) == before and positions == doc.positions)
	var pivot := start + Vector2(25, 10)
	scene._draw_click(pivot, -1, false, false)
	scene._draw_click(pivot + Vector2(10, 0), -1, false, false)
	scene._draw_click(pivot + Vector2(0, 20), -1, true, false)
	scene.get_node("%Action").get_popup().id_pressed.emit(7)
	assert(doc.paths.size() == count)
	var turned: Scan = panel._frames[panel._active]
	assert(turned._origin.distance_to(pivot + Vector2(20, -50)) < 0.001)
	assert(is_equal_approx(turned._down * 2.0, original_scan._down))
	assert(is_equal_approx(turned._angle, original_scan._angle + PI / 2))
	for i in outline.size():
		var expected := pivot + (outline[i] - pivot).rotated(PI / 2) * 2.0
		assert(expected.distance_to(panel._active.points[i]) < 0.003)
	var file := "user://scan-copy.xml"
	scene._save_copy(file)
	var copy = Reader.new().read(file)
	var reloaded := Scan.new()
	assert(reloaded._read(copy, copy.paths[doc.paths.find(panel._active)]))
	assert(reloaded._origin.distance_to(turned._origin) < 0.001)
	assert(reloaded._name == original_scan._name)
	assert(scene.get_node("%AreaPanel")._parse_frame(panel._active._frame_xml).has("z"))
	print("Scan positioning, undo and save passed ", ProjectSettings.globalize_path(file))
	quit()

func _check_web_paths(scene, panel) -> void:
	var browser = scene.get_node("%files")
	var roots = browser._roots
	var directory = panel._directory
	var base := "https://example.invalid/svn/NorthernEngland/"
	var area := base + "NC3/LeckFell/"
	var data := area + "tunneldata/"
	var name := "Ireby/WhirlpoolCrawl-drawnup-p2.jpg"
	var relative := "rawscans/" + name
	panel._directory = data + "Ireby"
	browser._roots = {data: "Drawing folder", base + "NC3/Leck/": "Unrelated"}
	assert(panel._scan_urls(relative) == [data + "Ireby/" + relative, data + relative])
	browser._roots[base] = "Northern England"
	assert(panel._scan_urls(relative) == [data + "Ireby/" + relative, data + relative,
		area + relative, base + "NC3/" + relative, base + relative])
	assert(panel._scan_urls(name)[3] == area + relative)
	assert(panel._scan_urls("Ireby/a #1.jpg")[3] == area + "rawscans/Ireby/a%20%231.jpg")
	assert(panel._scan_urls("../outside.jpg").is_empty())
	assert(panel._scan_urls("2007#19/plan1.jpg") == ["https://expo.survex.com/expofiles/surveyscans/2007/2007%2319/plan1.jpg"])
	browser._roots = roots
	panel._directory = directory
