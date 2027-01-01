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
	assert(dialog.visible and dialog.exclusive and dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE)
	assert(dialog.current_file.ends_with("-copy.xml"))
	dialog.hide()
	var count: int = doc.paths.size()
	var original_bytes := FileAccess.get_file_as_bytes(args[0])
	assert(scene.Writer._encode(doc) == original_bytes and doc._generation == 0)
	dialog.file_selected.emit(target)
	var first := Reader.new().read(target)
	assert(first._generation > 0 and doc._generation == 0)
	assert(first.paths.size() == count + 1 and doc.paths.size() == count + 1)
	var marker = doc.paths[-1]
	assert(marker.style == "connective" and "_TunnelXInfo_" in marker._subsets)
	assert("_TunnelXInfo_" in scene.get_node("%subs")._items)
	var saved_text: String = first.paths[-1]._label.text
	assert(str(first._generation) in saved_text and "Saved file" not in saved_text)
	var absolute := ProjectSettings.globalize_path(target)
	var short_name := absolute.get_base_dir().get_file().path_join(absolute.get_file())
	var user := OS.get_environment("USERNAME" if OS.has_feature("windows") else "USER")
	assert(marker._label.text == saved_text + "\n\nSaved file by " + user + "\nLocal: " + short_name)
	assert(not scene.get_node("%Title").text.ends_with("*"))
	scene._back()
	assert(scene.Writer._encode(doc) == first._source and not scene.get_node("%Title").text.ends_with("*"))
	scene._back()
	assert(scene.Writer._encode(doc) == original_bytes)
	scene._redo()
	scene._redo()
	assert(not scene.get_node("%Title").text.ends_with("*"))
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
	var version: int = scene._history._timeline.size()
	var receipt: String = marker._label.text
	scene._save_copy(target.path_join("missing.xml"))
	assert(scene._history._timeline.size() == version and marker._label.text == receipt)
	assert(scene.get_node("%Title").text.ends_with("*"))
	scene._save_copy(target)
	var copy = Reader.new().read(target)
	assert(copy.paths.size() == count + 1 and copy.positions == doc.positions)
	assert(copy._generation != first._generation and copy._generation > 0 and doc._generation == 0)
	assert(doc.paths[-1] == marker and marker._label.text.count("Saved file") == 1)
	assert("Saved file" not in copy.paths[-1]._label.text)
	scene._back()
	assert(not scene.get_node("%Title").text.ends_with("*"))
	assert(scene.Writer._encode(doc) == copy._source)
	scene._back()
	assert(marker._label.text == receipt and scene.get_node("%Title").text.ends_with("*"))
	assert(copy.surveyed == doc.surveyed and copy.offset == doc.offset)
	for i in doc.paths.size():
		var a = doc.paths[i]
		var b = copy.paths[i]
		assert(a.start == b.start and a.finish == b.finish and a.points == b.points)
		assert(a.style == b.style and a.splined == b.splined and a._subsets == b._subsets)
		assert(a.tail == b.tail and a.head == b.head)
	scene._back()
	assert(doc.paths[id] == original and scene.get_node("%Title").text.ends_with("*"))
	scene._redo()
	assert(scene.get_node("%Title").text.ends_with("*"))
	scene._back()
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
	var menu: PopupMenu = scene.get_node("%File").get_popup()
	assert(menu.get_item_text(menu.get_item_index(5)) == "Save")
	menu.id_pressed.emit(5)
	assert(dialog.visible)
	dialog.hide()
	dialog.file_selected.emit(target.get_basename() + "-new.xml")
	var fresh = Reader.new().read(target.get_basename() + "-new.xml")
	assert(fresh.paths.size() == 2 and fresh.paths[0].points[-1] == Vector2(15, 5))
	_in_place(scene, menu, dialog)
	print("Reflect, Fuse, Save As and in-place Save passed for ", args[0])
	quit()

func _in_place(scene, menu: PopupMenu, dialog: FileDialog) -> void:
	# Never overwrite the source drawing passed to this test.
	var local := "user://save-input.xml"
	var copy := "user://save-output.xml"
	var f := FileAccess.open(local, FileAccess.WRITE)
	f.store_buffer(FileAccess.get_file_as_bytes("res://tests/network.xml"))
	f.close()
	scene._request_file(local)
	var doc = scene.document
	scene._draw_click(Vector2(70, 30), -1, false, false)
	menu.id_pressed.emit(5)
	assert("Finish or cancel" in scene.get_node("%Status").text)
	assert(FileAccess.get_file_as_bytes(local) == doc._source)
	scene._draw_click(Vector2(75, 35), -1, true, false)
	menu.id_pressed.emit(5)
	var saved := Reader.new().read(local)
	assert(not dialog.visible and saved._generation > 0 and doc._generation == 0)
	assert(saved.paths.size() == 7 and saved.paths[5].points == doc.paths[5].points)
	assert(doc.paths.back()._label.text.ends_with("/save-input.xml"))
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_S
	key.ctrl_pressed = true
	key.shift_pressed = true
	scene._unhandled_key_input(key)
	assert(dialog.visible)
	dialog.hide()
	dialog.file_selected.emit(copy)
	var copied := Reader.new().read(copy)
	key.shift_pressed = false
	scene._unhandled_key_input(key)
	var updated := Reader.new().read(copy)
	assert(not scene.get_node("%Title").text.ends_with("*"))
	assert(not dialog.visible and updated._generation != copied._generation)
	assert(updated.paths.size() == saved.paths.size())
	assert(FileAccess.get_file_as_bytes(local) == saved._source)
	assert(doc.paths.back()._label.text.ends_with("/save-output.xml"))
	scene._current_file = "https://example.invalid/drawing.xml"
	scene._unhandled_key_input(key)
	assert(dialog.visible and FileAccess.get_file_as_bytes(copy) == updated._source)
	dialog.hide()
