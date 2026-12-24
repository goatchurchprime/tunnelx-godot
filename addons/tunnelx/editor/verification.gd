extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Elevation = preload("../geometry/elevation.gd")
const Areas = preload("../geometry/areas.gd")
const Writer = preload("../xml/writer.gd")
const DIRECTORY := "user://diagnostics"

var _issues := PackedStringArray()
var _result := ""

# Rebuild angular links from paths in file order. Round-tripping through
# XML here could change coordinate precision or lose unsaved information.
func _check(doc: Sketch, check_z: bool, check_areas: bool) -> String:
	var counts := PackedStringArray()
	var start := Time.get_ticks_msec()
	var fresh := Sketch.new()
	fresh.positions = doc.positions.duplicate()
	fresh.surveyed = doc.surveyed.duplicate()
	for original in doc.paths:
		var p := fresh._new_path()
		p.start = original.start
		p.finish = original.finish
		p.style = original.style
		p.splined = original.splined
		p.points = original.points
		p._area_signal = original._area_signal
		p._z_relative = original._z_relative
		p._subsets = original._subsets
		fresh._append_path(p)
	if check_z:
		Elevation.derive(fresh)
		_nodes(doc, fresh)
		counts.append("%d nodes" % fresh._nodes.size())
	if check_areas:
		if not check_z:
			fresh.heights = doc.heights.duplicate()
		Areas._derive(fresh)
		_faces(doc, fresh)
		counts.append("%d areas" % fresh._areas.size())
	_result = "No discrepancies"
	if _issues:
		_result = "1 discrepancy" if _issues.size() == 1 else "%d discrepancies" % _issues.size()
	return "%s verified · %s · %d ms" % [", ".join(counts), _result, Time.get_ticks_msec() - start]

func _via(route) -> int:
	if not route.via:
		return 0
	return route.via._index + 1 if route.via._index >= 0 else -1

func _same_routes(a, b) -> bool:
	if a._fixed_z != b._fixed_z or a._z_limit != b._z_limit or a._routes.size() != b._routes.size():
		return false
	for id in a._routes:
		var old = a._routes[id]
		var new = b._routes.get(id)
		if not new or old.distance != new.distance or old.hops != new.hops \
				or old.predecessor != new.predecessor or old.step != new.step \
				or old.offset != new.offset or _via(old) != _via(new):
			return false
	return true

func _metres(value) -> String:
	return "unknown" if value == null else "%.12f" % (value * 0.1)

func _routes(doc: Sketch, node) -> String:
	if not node:
		return "missing node"
	var lines := PackedStringArray(["fixed=%s limit=%s" % [_metres(node._fixed_z), _metres(node._z_limit)]])
	var ids: Array = node._routes.keys()
	ids.sort()
	for id in ids:
		var r = node._routes[id]
		lines.append("    station %d Z=%s distance=%s hops=%d predecessor=%d path=%d step=%s offset=%s" % [
			id, _metres(doc.surveyed.get(id)), _metres(r.distance), r.hops, r.predecessor,
			_via(r), _metres(r.step), _metres(r.offset)])
	return "\n".join(lines)

func _nodes(doc: Sketch, fresh: Sketch) -> void:
	var ids := fresh._nodes.duplicate()
	ids.merge(doc._nodes)
	ids.merge(doc.heights)
	for id in ids:
		var a = doc._nodes.get(id)
		var b = fresh._nodes.get(id)
		var old = doc.heights.get(id)
		var new = fresh.heights.get(id)
		if a and b and old == new and _same_routes(a, b):
			continue
		var xyz := "unknown location"
		var datum := 0.0
		if doc.positions.has(id):
			var p: Vector2 = doc.positions[id]
			var offset := doc.offset
			var x := p.x * 0.1
			var y := -p.y * 0.1
			if offset.size() == 3:
				x += offset[0]
				y += offset[1]
				datum = offset[2]
			xyz = "X %.3f Y %.3f" % [x, y]
		var delta = null if old == null or new == null else new - old
		_issues.append("Node %d %s datum=%.6f delta=%s\n  Live Z=%s %s\n  Rebuilt Z=%s %s" % [
			id, xyz, datum, _metres(delta), _metres(old), _routes(doc, a), _metres(new), _routes(fresh, b)])
	for i in doc.paths.size():
		if doc.paths[i]._z_length != fresh.paths[i]._z_length:
			_issues.append("Path %d length %s -> %s" % [i + 1,
				_metres(doc.paths[i]._z_length), _metres(fresh.paths[i]._z_length)])

# Each directed edge belongs to at most one walk. Its minimum gives a
# stable key while retaining direction and ignoring the starting vertex.
func _ring(edges: Array[int]) -> Array:
	if not edges:
		return []
	var start := edges.find(edges.min())
	return edges.slice(start) + edges.slice(0, start)

func _key(face) -> String:
	if face == null:
		return "none"
	if not is_instance_valid(face) or not face.walk:
		return "invalid"
	return str(face.walk.min())

func _describe(face: Sketch.OneArea) -> Dictionary:
	var centres := []
	for path in face._centrelines:
		centres.append(path._index + 1)
	centres.sort()
	return {"walk": _ring(face.walk), "boundary": _ring(face.boundary), "Connectives": _ring(face.roots),
		"centrelines": centres, "signal": face.effect, "Z": face.z * 0.1}

func _faces(doc: Sketch, fresh: Sketch) -> void:
	var expected := {}
	var keys := {}
	for face in fresh._areas:
		keys[face] = _key(face)
		expected[keys[face]] = face
	var live := {}
	for i in doc._areas.size():
		var face: Sketch.OneArea = doc._areas[i]
		var key := _key(face)
		live[face] = key
		if not expected.has(key):
			_issues.append("Extra area %s %s" % [key, _describe(face)])
			continue
		var rebuilt: Sketch.OneArea = expected[key]
		expected.erase(key)
		var a := _describe(face)
		var b := _describe(rebuilt)
		for field in a:
			if a[field] != b[field]:
				_issues.append("Area %s %s %s -> %s" % [key, field, a[field], b[field]])
		if i < fresh._areas.size() and key != keys[fresh._areas[i]]:
			_issues.append("Drawing order %d area %s -> %s" % [i, key, keys[fresh._areas[i]]])
	for key in expected:
		_issues.append("Missing area %s %s" % [key, _describe(expected[key])])
	for i in doc.paths.size():
		for side in ["kaleft", "karight"]:
			var face = doc.paths[i][side]
			var a = "none" if face == null else live.get(face, "unregistered")
			var b: String = keys.get(fresh.paths[i][side], "none")
			if a != b:
				var p := doc.paths[i]
				_issues.append("Path %d (%d to %d) %s area %s -> %s" % [i + 1, p.start, p.finish, side, a, b])

func _save(doc: Sketch, header: String) -> String:
	var err := DirAccess.make_dir_recursive_absolute(DIRECTORY)
	if err != OK:
		return "Cannot create diagnostics directory: " + error_string(err)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	var base := DIRECTORY.path_join("%s-%d-%d" % [stamp, OS.get_process_id(), Time.get_ticks_usec()])
	var report := FileAccess.open(base + ".txt", FileAccess.WRITE)
	if not report:
		return "Cannot open report: " + error_string(FileAccess.get_open_error())
	var saved := report.store_string(header + "\nDistances and local Z in metres. Add datum for altitude.\n" +
		"Paths are one-based in XML order. Negative edges run backwards. Area IDs are the minimum signed edge of each walk.\nRoute path 0 is the station itself, -1 is detached.\n\n" +
		"\n\n".join(_issues) + "\n")
	report.close()
	if not saved:
		return "Cannot write report " + base + ".txt"
	err = Writer._save(doc, base + ".xml")
	if err != OK:
		return base + ".txt · XML save failed: " + error_string(err)
	return base + ".txt"
