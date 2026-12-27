extends SceneTree

# Optional argument: 1626-359/alreadyimported2024/bleadatbest-sketch.xml
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const View = preload("../addons/tunnelx/spatial/SpatialView.tscn")
const EXPO := "res://tests/network.xml"

func _initialize() -> void:
	call_deferred("_run")

func _fixture(z_attribute: String, local := false) -> String:
	var xml := FileAccess.get_file_as_string(EXPO).replace('locoffsetz="1583.7821"', z_attribute)
	if local:
		xml = xml.replace("411221.56", "2.6266668").replace("5282009.5", "3.8683333")
	var path := "user://grid-%d.xml" % xml.hash()
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(xml)
	file.close()
	return path

func _run() -> void:
	var a := Reader.new().read(EXPO)
	var b := Reader.new().read(EXPO)
	b.offset[0] += 12000.0
	b.offset[1] += 16000.0
	assert(a._can_overlay(b))
	b.offset[1] += 0.001
	assert(not a._can_overlay(b))
	for z in ["", 'locoffsetz="bad"']:
		var file := _fixture(z)
		var incomplete := Reader.new().read(file)
		assert(not a._can_overlay(incomplete) and incomplete._can_overlay(incomplete))
		assert(Writer._encode(incomplete) == FileAccess.get_file_as_bytes(file))
		incomplete.offset = a.offset.duplicate()
		assert(a._can_overlay(incomplete))
		incomplete.offset[2] = 0
		assert(not a._can_overlay(incomplete))
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	if not OS.get_cmdline_user_args():
		await editor._load_file(_fixture('locoffsetz="-2.2066667"', true))
	var panel = editor.get_node("%sketches")
	var local = panel._editing.get_metadata(0).source_node
	var doc = local._state.doc
	assert(not doc._has_grid() and not doc._can_overlay(Reader.new().read(local._state.file)))
	assert(Writer._encode(doc) == FileAccess.get_file_as_bytes(local._state.file))
	await editor._load_file(EXPO)
	var expo = panel._editing.get_metadata(0).source_node
	await process_frame
	await process_frame
	var underlays = editor.get_node("%Underlays")
	assert(underlays._layers.is_empty())
	editor._spatial(2)
	var window = editor.get_node("SpatialWindow")
	var view = window.get_node("%SpatialView")
	assert(view._layers.size() == 1 and view._layers[0]._source == local)
	assert(view._layers[0].position == Vector3.ZERO and view._bounds().size.length() < 100)
	assert(window.get_node("%Master").item_count == 3)
	panel._choose_master(expo)
	await process_frame
	await process_frame
	assert(view._layers.size() == 1 and view._layers[0]._source == expo)
	assert(window._centre.length() < 100 and view._origin == a.offset)
	editor._switch_sketch(panel._find_file(local._state.file))
	await process_frame
	await process_frame
	assert(editor.document == doc and underlays._layers.is_empty() and view._origin == a.offset)
	panel._choose_master(local)
	await process_frame
	await process_frame
	assert(window._centre.length() < 100 and view._origin == doc.offset)
	var staged = View.instantiate()
	root.add_child(staged)
	assert(await staged.rebuild_progressive([expo, local], local))
	assert(staged._layers.size() == 1 and staged._layers[0]._source == local)
	assert(staged._bounds().is_equal_approx(view._bounds()))
	print("Local anchor ", local._state.title, " offset ", doc.offset, " bounds ", view._bounds())
	# A survey import can invalidate a previously admitted neighbour.
	var neighbour = preload("../addons/tunnelx/editor/open_sketch.gd").new(a, "Detail")
	root.add_child(neighbour)
	staged._rebuild([expo, neighbour], expo)
	assert(staged._layers.size() == 2)
	a.offset[0] += 20001
	a._origin_changed = true
	a._publish_geometry()
	await process_frame
	await process_frame
	assert(staged._layers.size() == 1 and staged._layers[0]._source == expo)
	print("20 km boundary, XML, isolated plans, master switching and progressive build passed")
	quit()
