extends "lamport.gd"

# Run with res://tests/network.xml. Only the public byte transport drives joins.
var fragments := 0
var sent := 0

func _inspect_frame(_peer: int, bytes: PackedByteArray) -> void:
	assert(not bytes.is_empty() and bytes.size() <= 12288)
	sent += bytes.size()
	if bytes.size() == 12288:
		fragments += 1

func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var link = a.get_node("SketchLink")
	link.send_message.connect(_inspect_frame)
	var base: String = link.trusted_base
	var sources = link._sources
	assert(sources._allowed(base + "204/foo.xml?id=" + "a".repeat(40)))
	for path in ["../x.xml", "%2E%2E/a.xml", "foo%2Fbar.xml", "%252f.xml", "a.xml?id=bad", ".git/a.xml", "test.xml?x"]:
		assert(not sources._allowed(base + path))
	assert(not sources._allowed("file:///home/test.xml"))
	assert(not sources._allowed("res://tests/../project.xml"))
	assert(not sources._publish("/tmp/private.xml"))
	# A long survey label forces fragmentation through the simulator.
	a._edit_label(1, {"style":"survey","x":0.0,"y":0.0,"arrow":false,"box":false,"text":"*begin example\n*end example\n".repeat(1500)})
	await process_frame
	await process_frame
	scene._action(0)
	b.hide()
	scene._action(1)
	scene._action(2)
	for tick in 120:
		await _step()
		if b.document and c.document and not link._busy:
			break
	assert(fragments >= 6 and b.document and c.document)
	assert(a.get_node("%TransferMonitor")._bytes[0] == sent)
	await _settle()
	assert(not b.visible and not _collab(1)._active and not _collab(2)._active)
	session = a._history
	for editor in [b, c]:
		guest = editor._history
		assert(_check())
	assert(_collab(1)._slot != _collab(2)._slot)
	print("Concurrent joins, stowed clean client, ", fragments, " full frames, ", sent, " bytes")
	scene._leave(0)
	var old = b.document
	# Verify malformed data and source failures retain the old project.
	var client = b.get_node("SketchLink")
	b.show()
	for test in ["size", "source", "digest", "partial"]:
		client.join(91, 17)
		var dialog = client.get_node("Discard")
		if dialog.visible:
			dialog.get_ok_button().pressed.emit()
		client.peer_connected(17)
		_packet(client, {"kind":"assignment","authors":{17:1,91:2},"last":2})
		if test == "size" or test == "partial":
			var header := PackedByteArray([0,0,0,0,1])
			header.encode_u32(0, 40000000 if test == "size" else 1000)
			client.receive_message(17, header)
			client.peer_disconnected(17)
		else:
			var offer := {"key":257,"base":a._history._hello(),"events":[],
				"source":"res://tests/relative_z.xml" if test == "digest" else "/tmp/private.xml"}
			_packet(client, {"kind":"snapshot","author":2,"offers":[offer],"settings":[]})
		for tick in 60:
			await process_frame
			if not client._joining:
				break
		assert(not client._joining and not client._local and b.document == old)
	print("Oversize, disallowed source, mismatched XML and interrupted fragment retained project")
	quit()

func _packet(client, msg: Dictionary) -> void:
	var bytes := var_to_bytes(msg)
	var head := PackedByteArray([0,0,0,0])
	head.encode_u32(0, bytes.size())
	head.append_array(bytes)
	client.receive_message(17, head)
