extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var args := OS.get_cmdline_user_args()
	var target := args[1] if args.size() > 1 else "user://roundtrip.xml"
	scene.get_node("%File").get_popup().id_pressed.emit(2)
	var dialog = scene.get_node("%SaveFile")
	assert(dialog.visible and dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE)
	assert(dialog.current_file.ends_with("-copy.xml"))
	dialog.hide()
	dialog.file_selected.emit(target)
	assert(FileAccess.get_file_as_bytes(target) == FileAccess.get_file_as_bytes(args[0]))
	# Short whitespace gaps and adjacent elements are both legal.
	var compact := "<tunnelxml><sketch>"
	var stroke := '<skpath from="0" to="1" linestyle="wall"><pt X="0" Y="0"/><pt X="1" Y="1"/></skpath>'
	compact += stroke + "\n\t" + stroke + stroke + "</sketch></tunnelxml>"
	var sample := FileAccess.open("user://compact.xml", FileAccess.WRITE)
	sample.store_string(compact)
	sample.close()
	var parsed = Reader.new().read("user://compact.xml")
	assert(scene.Writer._encode(parsed) == compact.to_utf8_buffer())
	var reflect = scene.get_node("%Reflect")
	scene._selected.assign([0])
	scene._publish_selection()
	assert(reflect.disabled)
	var id := 0
	while doc.paths[id].style != "wall":
		id += 1
	scene._selected.assign([0, id])
	scene._publish_selection()
	assert(reflect.disabled)
	scene._selected.assign([id])
	scene._publish_selection()
	var original = doc.paths[id]
	assert(not reflect.disabled)
	reflect.pressed.emit()
	assert(scene._selected == [id])
	assert(doc.paths[id].start == original.finish and doc.paths[id].finish == original.start)
	assert(doc.paths[id].points[0] == original.points[-1])
	assert(scene.get_node("%Title").text.ends_with("*"))
	var source = scene._source_file
	scene._source_file = ProjectSettings.globalize_path(target)
	scene._save_copy(target)
	scene._source_file = source
	assert(scene.get_node("%Status").text.contains("another filename"))
	scene._save_copy(target.path_join("missing.xml"))
	assert(scene.get_node("%Title").text.ends_with("*"))
	scene._save_copy(target)
	var copy = Reader.new().read(target)
	assert(copy.paths.size() == doc.paths.size() and copy.positions == doc.positions)
	assert(copy.surveyed == doc.surveyed and copy.offset == doc.offset)
	for i in doc.paths.size():
		var a = doc.paths[i]
		var b = copy.paths[i]
		assert(a.start == b.start and a.finish == b.finish and a.points == b.points)
		assert(a.style == b.style and a.splined == b.splined and a._subsets == b._subsets)
		assert(a.tail == b.tail and a.head == b.head)
	scene._history.undo()
	assert(doc.paths[id] == original and scene.get_node("%Title").text.ends_with("*"))
	scene._history.redo()
	assert(not scene.get_node("%Title").text.ends_with("*"))
	scene._history.undo()
	scene._change_style(5)
	assert(scene.get_node("%Title").text.ends_with("*"))
	scene._new_sketch()
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(10, 0), -1, true, false)
	scene._draw_click(Vector2(15, 5), -1, false, false)
	scene._draw_click(Vector2(10, 0), 1, true, false)
	assert(scene._selected == [1])
	reflect.pressed.emit()
	scene.get_node("%Fuse").pressed.emit()
	assert(scene.document.paths.size() == 1)
	assert(scene.document.paths[0].points[-1] == Vector2(15, 5))
	scene._save_copy(target.get_basename() + "-new.xml")
	var fresh = Reader.new().read(target.get_basename() + "-new.xml")
	assert(fresh.paths.size() == 1 and fresh.paths[0].points[-1] == Vector2(15, 5))
	print("Reflect, Fuse and Save As passed for ", args[0])
	quit()
