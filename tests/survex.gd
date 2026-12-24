extends SceneTree

# Needs the standard cavern command on PATH. No survey checkout is needed.
const Cavern = preload("../addons/tunnelx/survex/cavern.gd")
const Source = preload("../addons/tunnelx/survex/source.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Scan = preload("../addons/tunnelx/editing/scan.gd")

func _initialize() -> void:
	call_deferred("_run")

func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert(file and file.store_string(text))
	file.close()

func _check_passages() -> void:
	# Two separate tubes meet at b. 400 m forces 32-bit dimensions.
	var solver := Cavern.new()
	var image := solver._solve("""*title "Tube test"
*begin passage
*date 2020.01.01-2020.01.02
*data cartesian from to dx dy dz
a b 10 0 0
b c 10 0 0
*data passage station left right up down
a 0 - 3.12 1
b 400 2 - 0
*data passage station left right up down
b 3 1 5 1
c 2 2 3 3
*end passage
""", "cavern", false)
	assert(image != null, solver._error)
	assert(image._title == "Tube test" and image._tubes.size() == 2)
	var sections := {}
	for tube in image._tubes:
		assert(tube.size() == 2)
		var first: String = tube[0][1]
		sections[first] = tube
		for section in tube:
			assert(section[1] in image._stations)
			assert(section[3] == Vector2i(43829, 43830))
	assert(sections["passage.a"][0][2] == Vector4i(0, -1, 312, 100))
	assert(sections["passage.a"][1][2] == Vector4i(40000, 200, -1, 0))
	assert(sections["passage.b"][0][2] == Vector4i(300, 100, 500, 100))
	assert(sections["passage.b"][1][1] == "passage.c")
	assert(image._records.count(["XSECT_END"]) == 2)
	assert(image._legs.size() == 2)
	# Remove the end of the last section and the terminating style bytes.
	var truncated := image._data.slice(0, image._data.size() - 4)
	assert(not Cavern.SurveyImage.new()._read(truncated, false))

func _run() -> void:
	_check_passages()
	var folder := ProjectSettings.globalize_path("user://survey test")
	DirAccess.make_dir_recursive_absolute(folder.path_join("parts"))
	var root_file := folder.path_join("main.svx")
	var part := folder.path_join("parts/first series.svx")
	var legs := folder.path_join("legs.svx")
	_write(root_file, '*cs out UTM33N\n*cs UTM33N\n*begin cave\n* include "parts/first series" ; a comment\n*end cave\n')
	_write(part, '*title "A & Böhle\t2026"\n*date 2026.01.14\n*fix a 411221.56 5282009.53 1500.11\n*include ../legs.svx\n')
	_write(legs, '*data cartesian from to dx dy dz\na b 1 2 3\nb c 0 0 -2\n*equate alias c\nalias d 2 0 0\n')
	var source := Source.new()
	var text := source._expand(root_file)
	assert(not source._error and source._files == 3)
	var input := source._input(text)
	assert("*cs out UTM33N" in input and "*file_" not in input and "include" not in input)
	assert(Source.new()._input("* include outside.svx").is_empty())
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	scene._new_sketch()
	var menu = scene.get_node("%Import")
	menu.get_node("Open").file_selected.emit(root_file)
	assert(scene.document.paths.size() == 1 and scene.document.paths[0]._label.text == text)
	var panel = scene.get_node("%WriteTextDialog")
	assert(panel.is_visible_in_tree() and panel._text.text == text)
	assert(panel._style.get_item_text(panel._style.selected) == "survey")
	assert(not scene.get_node("%WriteText").disabled)
	assert(not panel.get_node("Fields/Position").visible)
	panel._text.insert_text_at_caret("; edited in Write Text\n")
	text = "; edited in Write Text\n" + text
	await process_frame
	scene._clear_selection()
	assert(scene.document.paths[0]._label.text == text)
	scene._history.undo()
	assert(scene.document.paths[0]._label.text == text.trim_prefix("; edited in Write Text\n"))
	scene._history.redo()
	# The embedded survey must work with no remaining access to the source tree.
	_write(legs, "*include main\n")
	var cycle := Source.new()
	assert(cycle._expand(root_file).is_empty() and "Recursive" in cycle._error)
	var saved := folder.path_join("survey.xml")
	scene._save_copy(saved)
	scene._load_file(saved)
	var doc = scene.document
	assert(doc.paths[0]._label.text == text)
	scene._selected.assign([0])
	scene._publish_selection()
	assert(panel.is_visible_in_tree() and panel._text.text == text)
	var before := Writer._encode(doc)
	menu.get_popup().set_item_checked(4, true)
	menu.get_popup().id_pressed.emit(1)
	print(scene.get_node("%Status").text)
	assert(doc.paths.size() == 5 and doc.surveyed.size() == 4)
	assert(doc.paths[2]._subsets == PackedStringArray(["A & Böhle\t2026", "__date__ 2026"]))
	var stations := {}
	for path in doc.paths.slice(2):
		stations[path.tail] = path.start
		stations[path.head] = path.finish
	var node: int = stations["cave.a"]
	assert(absf(doc.offset[0] + doc.positions[node].x * 0.1 - 411221.56) < 0.00001)
	assert(absf(doc.offset[1] - doc.positions[node].y * 0.1 - 5282009.53) < 0.00001)
	assert(absf(doc.offset[2] + doc.surveyed[node] * 0.1 - 1500.11) < 0.00001)
	var copy := folder.path_join("with-centreline.xml")
	scene._save_copy(copy)
	var reopened = Reader.new().read(copy)
	assert(reopened.offset == doc.offset and reopened.positions == doc.positions)
	assert(reopened.paths[2].tail == doc.paths[2].tail and reopened.paths[2]._subsets == doc.paths[2]._subsets)
	scene._history.undo()
	scene._history.undo()
	scene._history.undo()
	assert(Writer._encode(doc) == before and doc.surveyed.is_empty())
	scene._history.redo()
	menu._import_centreline()
	assert(doc.paths.size() == 5 and "already present" in scene.get_node("%Status").text)
	menu.get_node("Report").hide()

	# Join at a named station with an unrelated local origin. Keep old XY/Z.
	var positions: Dictionary = doc.positions.duplicate()
	_write(legs, "*begin cave\n*data cartesian from to dx dy dz\nd e 0 3 -5\n*end cave\n")
	menu._load_survey(legs)
	menu._import_centreline()
	assert(doc.paths.size() == 7 and doc.surveyed.size() == 5)
	var leg = doc.paths.back()
	assert(leg.start == stations["cave.d"] and leg.head == "cave.e")
	assert(leg.points[1].is_equal_approx(leg.points[0] + Vector2(0, -30)))
	assert(absf(doc.surveyed[leg.finish] - doc.surveyed[leg.start] + 50) < 0.001)
	for id in positions:
		assert(doc.positions[id] == positions[id])
	_write(legs, "*begin cave\n*data cartesian from to dx dy dz\na z 0 1 0\nz b 0 1 0\n*end cave\n")
	menu._load_survey(legs)
	before = Writer._encode(doc)
	menu._import_centreline()
	assert("disagree" in scene.get_node("%Status").text and Writer._encode(doc) == before)
	# World coordinates should never pass through a single precision vector.
	doc.offset = PackedFloat64Array([411221.563, 5282009.247, 1500])
	var frame = doc._new_path()
	frame.style = "connective"
	frame._area_signal = "frame"
	frame._frame_xml = '<sketchframe sfsketch="paper.png" sfxtrans="411221.564" sfytrans="-5282009.246" sfscaledown="1"></sketchframe>'
	var scan := Scan.new()
	assert(scan._read(doc, frame) and scan._origin.distance_to(Vector2(0.01, 0.01)) < 0.000001)
	# File > Open Survex replaces the sketch only after processing succeeds.
	menu.get_node("Report").hide()
	scene.get_node("%File").get_popup().id_pressed.emit(3)
	var chooser = scene.get_node("%OpenSurvex")
	assert(chooser.visible)
	chooser.hide()
	var list = scene.get_node("%sketches/List")
	var previous = list.get_selected()
	_write(legs, "*invalid-command\n")
	chooser.file_selected.emit(root_file)
	assert(menu.get_node("Report").visible and scene.document == doc)
	assert(list.get_selected() == previous)
	menu.get_node("Report").hide()
	_write(legs, "*data cartesian from to dx dy dz\na b 1 2 3\nb c 0 0 -2\n")
	chooser.file_selected.emit(root_file)
	assert(previous.get_metadata(0).doc == doc and list.get_selected() != previous)
	assert(scene.document != doc and scene.document.paths.size() == 3)
	assert(scene.document.paths[0]._label.style == "survey")
	assert("a b 1 2 3" in scene.document.paths[0]._label.text)
	assert(scene.document.surveyed.size() == 3 and scene.world.get_node("Centreline").mesh)
	var marker = scene.document.paths[0]
	var view: Rect2 = scene._image_view()
	var corner := Vector2.INF
	for station in scene.document.surveyed:
		corner = corner.min(scene.document.positions[station])
	for point in marker.points:
		assert(view.has_point(point) and point.x < corner.x)
	assert(is_equal_approx(marker.points[4].y, corner.y))
	assert(marker.points[0] == scene.document.positions[marker.start])
	assert(marker.points[-1] == scene.document.positions[marker.finish])
	var top: Vector2 = marker.points[4]
	scene._pick_path(scene.camera.unproject_position(Vector3(top.x, 0, top.y) * 0.1), false)
	assert(scene._selected == [0] and panel.visible and panel._text.text == marker._label.text)
	scene._clear_selection()
	assert(scene._title == "main-sketch.xml" and scene._current_file.is_empty())
	scene._save_as()
	assert(scene.get_node("%SaveFile").current_file == "main-sketch.xml")
	scene.get_node("%SaveFile").hide()
	scene._history.undo()
	assert(scene.document.paths.size() == 1 and scene.get_node("%Title").text.ends_with("*"))
	scene._history.redo()
	assert(scene.document.paths.size() == 3 and scene.document.surveyed.size() == 3)
	print("Survex open, includes, embedded reimport, precision, merge, conflicts and undo passed")
	quit()
