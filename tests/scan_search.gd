extends SceneTree

# Run with -- res://tests/network.xml. Serve two versions of the same scan
# on loopback so the test can add a nearer file after caching the farther one.
var _server := TCPServer.new()
var _peer: StreamPeerTCP
var _request := ""
var _hits: Array[String] = []
var _images := {}

func _initialize() -> void:
	call_deferred("_run")

func _process(_delta: float) -> bool:
	if not _peer and _server.is_connection_available():
		_peer = _server.take_connection()
	if not _peer:
		return false
	_peer.poll()
	_request += _peer.get_utf8_string(_peer.get_available_bytes())
	if not "\r\n\r\n" in _request:
		return false
	var path := _request.get_slice(" ", 1)
	_hits.append(path)
	var body: PackedByteArray = _images.get(path, PackedByteArray())
	var status := "404 Not Found" if body.is_empty() else "200 OK"
	_peer.put_data(("HTTP/1.1 %s\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [status, body.size()]).to_ascii_buffer())
	_peer.put_data(body)
	_peer.disconnect_from_host()
	_peer = null
	_request = ""
	return false

func _run() -> void:
	assert(_server.listen(0, "127.0.0.1") == OK)
	var base := "http://127.0.0.1:%d/%d" % [_server.get_local_port(), Time.get_ticks_usec()]
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var panel = editor.get_node("%img")
	var fs = editor.get_node("%TunnelXFilesystem")
	var image := Image.create(128, 64, false, Image.FORMAT_RGB8)
	var file := ProjectSettings.globalize_path("user://search-test.png")
	assert(image.save_png(file) == OK)
	editor.get_node("%OpenScan").file_selected.emit(file)
	var frame = panel._active
	panel._frames[frame]._name = "plan.png"
	panel._directory = base + "/a/b"
	editor.get_node("%files")._roots[base + "/"] = "Test"
	var prefix := base.substr(base.find("/", 8))
	var nearest := prefix + "/a/b/plan.png"
	var middle := prefix + "/a/plan.png"
	var farthest := prefix + "/plan.png"
	_images[farthest] = image.save_png_to_buffer()
	await editor._select_image(frame)
	assert(panel._loaded and _hits == [nearest, middle, farthest])
	_hits.clear()
	_images[middle] = Image.create(32, 16, false, Image.FORMAT_RGB8).save_png_to_buffer()
	await editor._select_image(frame)
	assert(_hits == [nearest, middle])
	assert(panel._loaded and panel._size == Vector2(32, 16))
	assert(fs._events[2].message == "HTTP 404" and fs._events[1].source == "Web")
	_hits.clear()
	await editor._select_image(frame)
	assert(_hits == [nearest] and fs._events.front().source == "Cache")
	await _test_fuse(editor, base + "/a")
	_server.stop()
	print("Scan search respects nearest match, including after caching a farther image")
	quit()

func _test_fuse(editor, directory: String) -> void:
	var xml := FileAccess.get_file_as_string("res://tests/network.xml")
	var file := FileAccess.open("user://fuse.xml", FileAccess.WRITE)
	file.store_string(xml.replace('from="4" to="5"', 'from="2" to="5"'))
	file.close()
	editor._load_file("user://fuse.xml")
	var doc = editor.document
	var panel = editor.get_node("%img")
	var frame = doc.paths[1]
	frame._area_signal = "frame"
	frame._frame_xml = '<sketchframe sfsketch="plan.png" sfxtrans="411221.56" sfytrans="-5282009.5" sfscaledown="1"></sketchframe>'
	panel._directory = directory
	panel._index(doc)
	editor.get_node("%ShowBackground").button_pressed = true
	# The cached web scan still calls _image_commands synchronously.
	assert(await panel._display(frame))
	var observed := []
	panel._page.visibility_changed.connect(func():
		observed.append(editor._selected.duplicate()))
	var original: Array = doc.paths.duplicate()
	for id in [4, 3]:
		editor._selected.assign([id])
		editor._publish_selection()
		editor._fuse()
		var result := [] if id == 4 else [2]
		assert(doc.paths.size() == 4 and editor._selected == result)
		editor._history.undo()
		assert(doc.paths == original and editor._selected == [id])
		editor._history.redo()
		assert(doc.paths.size() == 4 and editor._selected == result)
		editor._history.undo()
		assert(doc.paths == original and editor._selected == [id])
	editor._delete_selected()
	assert(doc.paths.size() == 4 and editor._selected.is_empty())
	editor._history.undo()
	assert(doc.paths == original and editor._selected == [3])
	assert(observed and observed.all(func(ids): return ids.is_empty()))
	panel._active = null
	editor._fuse()
	assert(doc.paths.size() == 4 and editor._selected == [2])
	print("Fuse, non-tail removal, Delete and history preserve selection across scan refresh")
