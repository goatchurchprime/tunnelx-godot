extends SceneTree

const Batch = preload("../addons/tunnelx/editing/edit_batch.gd")
const Edit = preload("../addons/tunnelx/editing/topology.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Verify = preload("../addons/tunnelx/editor/verification.gd")

var packets := []
var source: Batch
var peer: Batch

func _initialize() -> void:
	call_deferred("_run")

func _commit(scene) -> void:
	assert(scene._history._log.size() == packets.size() + 1)
	var bytes := var_to_bytes(scene._history._history_batch(packets.size()))
	packets.append(bytes)
	var batch: Dictionary = bytes_to_var(bytes)
	assert(peer._replay(batch))
	assert(not peer._replay(batch))
	var a := source._doc
	var b := peer._doc
	assert(source._ids() == peer._ids())
	assert(a.positions.keys() == b.positions.keys() and a.positions == b.positions)
	assert(a.surveyed == b.surveyed and a.heights == b.heights)
	assert(a._areas.size() == b._areas.size())
	assert(Writer._encode(a) == Writer._encode(b))
	print("Batch ", packets.size(), " · ", bytes.size(), " bytes · ", batch.before.paths.keys(), " -> ", batch.after.paths.keys())

func _verify() -> void:
	var check := Verify.new()
	print(check._check(peer._doc, true, true))
	assert(check._issues.is_empty())

func _independent_changes() -> void:
	# Same legacy drawing with different byte offsets and no generation label.
	var filename := "res://tests/network.xml"
	var variant := "user://batch-crlf.xml"
	var file := FileAccess.open(variant, FileAccess.WRITE)
	file.store_string(FileAccess.get_file_as_string(filename).replace("\n", "\r\n"))
	file.close()
	var sessions := []
	for name in [filename, variant]:
		var doc := Reader.new().read(name)
		Batch.Elevation.derive(doc)
		Batch.Areas._derive(doc)
		sessions.append(Batch.new(doc))
	var first: Batch = sessions[0]
	var second: Batch = sessions[1]
	assert(first._base == second._base)
	var packets_by_peer := []
	for i in 2:
		var d = sessions[i]._doc
		var edit := Edit.new()
		edit._reflect(d, 2 if i == 0 else 4)
		edit._apply(d)
		Batch.Areas._repair(d, Batch.Elevation._repair(d))
		packets_by_peer.append(bytes_to_var(var_to_bytes(sessions[i]._capture())))
	assert(first._replay(packets_by_peer[1]))
	assert(second._replay(packets_by_peer[0]))
	assert(first._records == second._records)
	var xml := Writer._encode(second._doc).get_string_from_utf8()
	assert(xml.replace("\r\n", "\n") == Writer._encode(first._doc).get_string_from_utf8())

func _run() -> void:
	_independent_changes()
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var filename := OS.get_cmdline_user_args()[0]
	source = scene._history._batch
	var a := source._doc
	var b := Reader.new().read(filename)
	Batch.Elevation.derive(b)
	Batch.Areas._derive(b)
	peer = Batch.new(b)
	assert(a != b and source._base == peer._base)
	var original := Writer._encode(b)
	assert(original == FileAccess.get_file_as_bytes(filename))
	for i in a.paths.size():
		assert(a.paths[i]._path_id == i + 1 and b.paths[i]._path_id == i + 1)
	var wall := -1
	var pitch := -1
	var label := -1
	for p in a.paths:
		if p.style == "wall" and p.points[0] != p.points[1]:
			wall = p._index
		if p.style == "pitchbound":
			pitch = p._index
		if p._label:
			label = p._index
	assert(wall >= 0)
	if filename.get_file() == "fishfacerazor3.xml":
		var left: Dictionary = source._records[902].duplicate()
		left.source = 1014
		assert(left == source._records[1014])
		var duplicate := Edit.new()
		duplicate._reflect(a, 901)
		scene._commit_topology("Reflect", duplicate)
		_commit(scene)
		assert(peer._records[1014] == left)
	if label >= 0:
		var value := a.paths[label]._label.duplicate()
		value.text += " test"
		scene._edit_label(label, value)
		_commit(scene)
	var split := Edit.new()
	var p := a.paths[wall]
	var joint := int(a.positions.keys().max()) + 1
	var mid := p.points[0].lerp(p.points[1], 0.5)
	split._split(a, wall, {"left": 1, "right": 1, "point": mid}, joint)
	scene._commit_topology("Split", split)
	_commit(scene)
	var added := a.paths[-1]._path_id
	assert(added == a.paths.size())
	var packet: Dictionary = bytes_to_var(packets[-1])
	var stale := packet.duplicate(true)
	stale.after.paths[added].style = "detail"
	assert(not peer._replay(stale, false))
	assert(peer._replay(packet, false))
	var bad := packet.duplicate(true)
	bad.after.paths[added].points[0] += Vector2.ONE
	assert(not peer._replay(bad))
	bad = packet.duplicate(true)
	bad.base = PackedByteArray()
	assert(not peer._replay(bad))
	# An actual concurrent edit on the receiving copy. The split
	# cannot add its second half if its first half is stale.
	var competing := Edit.new()
	competing._reflect(b, wall)
	competing._apply(b)
	Batch.Areas._repair(b, Batch.Elevation._repair(b))
	var local := peer._capture()
	var snapshot := Writer._encode(b)
	assert(not peer._replay(packet) and not b._paths_by_id.has(added))
	assert(Writer._encode(b) == snapshot)
	assert(peer._replay(local, false))
	assert(peer._replay(packet))
	scene._back()
	_commit(scene)
	scene._redo()
	_commit(scene)
	assert(a.paths[-1]._path_id == added)
	var join := Edit.new()
	assert(join._join(a, wall, a.paths.size() - 1).is_empty())
	scene._commit_topology("Fuse", join)
	_commit(scene)
	if pitch >= 0:
		var undercut := Edit.new()
		undercut._undercut(a, pitch)
		scene._commit_topology("Pitch Undercut", undercut)
		_commit(scene)
		assert(a.paths[-1]._path_id == pitch + 1 and a._next_path_id > added + 1)
	scene._selected.assign([wall])
	scene._delete_selected()
	_commit(scene)
	assert(not a._paths_by_id.has(wall + 1))
	scene._back()
	_commit(scene)
	assert(a.paths[wall]._path_id == wall + 1)
	var offset := a.offset.duplicate()
	offset[0] += 0.000123
	var view = scene._begin_edit()
	a.offset = offset
	scene._commit_edit("Change origin", view)
	_commit(scene)
	assert(b.offset == offset)
	_verify()
	for i in range(packets.size() - 1, -1, -1):
		assert(peer._replay(bytes_to_var(packets[i]), false))
	assert(Writer._encode(b) == original and b._next_path_id > added)
	_verify()
	print("Reversed ", packets.size(), " batches, restored ", b.paths.size(), " paths")
	# Replay the same sequence as a single delivery, including split,
	# fuse, deletion and restoration. Faces must survive until the end.
	var faces := b._areas
	for bytes in packets:
		assert(peer._apply(bytes_to_var(bytes)))
	assert(b._area_changes and is_same(faces, b._areas))
	peer._finish_geometry()
	assert(not b._area_changes and not b._before_paths)
	assert(a.heights == b.heights and Writer._encode(a) == Writer._encode(b))
	_verify()
	print("Batched replay verified")
	quit()
