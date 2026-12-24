extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Topology = preload("../editing/topology.gd")
const Metadata = preload("metadata.gd")

var _error := ""
var _origin := PackedFloat64Array()
var _duplicates := 0
var _anonymous := 0

# MakeConnectiveLineForData draws the survey S as two three-quarter circles.
static func _survey(doc: Sketch, text: String, corner: Vector2) -> Topology:
	var edit := Topology.new()
	var path := doc._new_path()
	path.style = "connective"
	path._label = {"style": "survey", "text": text, "x": -1.0, "y": -1.0, "box": false, "arrow": false}
	path.start = 0 if doc.positions.is_empty() else int(doc.positions.keys().max()) + 1
	path.finish = path.start + 1
	for i in 25:
		var angle := (i % 12) * PI / 8.0
		if i == 24:
			angle = 1.5 * PI
		var point := Vector2(cos(angle), -sin(angle)) if i < 12 else Vector2(sin(angle), 2 - cos(angle))
		path.points.append(corner + 50 * point)
	edit._node(doc, path.start, path.points[0])
	edit._node(doc, path.finish, path.points[-1])
	edit._added.append(path)
	edit._result.append(doc.paths.size())
	return edit

func _prepare(doc: Sketch, text: String, image, titles: bool, dates: bool, splays: bool) -> Topology:
	var metadata := Metadata.new()
	metadata._parse(text, image)
	var ids := {}
	var labels := {}
	var existing := {}
	for path in doc.paths:
		if path.style != "centreline" or path._elevation_centreline:
			continue
		for node in [path.start, path.finish]:
			var label := path.tail if node == path.start else path.head
			if not label or label == "anonymous_station":
				continue
			var name := metadata._root(label)
			if name in ids and ids[name] != node:
				_error = "Station names refer to different drawing nodes: " + name
				return null
			ids[name] = node
			labels[name] = label
		existing[Vector2i(mini(path.start, path.finish), maxi(path.start, path.finish))] = true

	var pending := []
	var anchors := {}
	var fresh := {}
	var anon_index := 0
	for leg in image._legs:
		var entry := metadata._resolve(image, leg)
		if not entry:
			_error = metadata._error
			return null
		if not entry[0] or not entry[1]:
			if not splays:
				_anonymous += 1
				continue
			for end in 2:
				if not entry[end]:
					anon_index += 1
					var name := "%s.anonymous_station_%d" % [leg[2], anon_index]
					if name in image._stations:
						_error = "Anonymous station name collision: " + name
						return null
					image._stations[name] = leg[end]
					entry[end] = name
		var a: String = entry[0]
		var b: String = entry[1]
		if a == b:
			continue
		if a in ids and b in ids and Vector2i(mini(ids[a], ids[b]), maxi(ids[a], ids[b])) in existing:
			_duplicates += 1
			continue
		for key in [a, b]:
			if not image._stations.has(key):
				_error = "Unknown station: " + key
				return null
			if key in ids:
				anchors[key] = ids[key]
			else:
				fresh[key] = image._stations[key]
		pending.append(entry)
	if not pending:
		_error = "No new Centreline legs (%d already present)." % _duplicates
		return null
	if not ids.is_empty() and anchors.is_empty():
		_error = "No shared station on the new legs. Check the *begin hierarchy or import into a new sketch."
		return null

	_origin = doc.offset.duplicate()
	var local := _placement(doc, image, anchors, fresh)
	if _error:
		return null
	var edit := Topology.new()
	var next_id := 0 if doc.positions.is_empty() else int(doc.positions.keys().max()) + 1
	for name in fresh:
		var cm: Vector3i = fresh[name]
		var xy := Vector2((cm.x - local[0] * 100) / 10.0, (local[1] * 100 - cm.y) / 10.0)
		var z := (cm.z - local[2] * 100) / 10.0
		edit._node(doc, next_id, xy, z, z)
		ids[name] = next_id
		next_id += 1
	for entry in pending:
		var path := doc._new_path()
		path.style = "centreline"
		path.start = ids[entry[0]]
		path.finish = ids[entry[1]]
		path.tail = labels.get(entry[0], entry[0])
		path.head = labels.get(entry[1], entry[1])
		for node in [path.start, path.finish]:
			path.points.append(doc.positions[node] if node in doc.positions else edit._new_nodes[node][0])
		if titles and entry[2]:
			path._subsets.append(entry[2])
		if dates and entry[3]:
			path._subsets.append("__date__ " + entry[3])
		edit._added.append(path)
	return edit

# Solve a translation from named joins, never by rounding projected coordinates
# to Vector3. All existing drawing points stay fixed, including surveyed Z.
func _placement(doc: Sketch, image, anchors: Dictionary, fresh: Dictionary) -> PackedFloat64Array:
	var local := PackedFloat64Array()
	for key in anchors:
		var node: int = anchors[key]
		if not doc.surveyed.has(node):
			_error = "Missing surveyed height for " + key
			return local
		var cm: Vector3i = image._stations[key]
		var xy: Vector2 = doc.positions[node]
		var candidate := PackedFloat64Array([cm.x * 0.01 - xy.x * 0.1, cm.y * 0.01 + xy.y * 0.1,
				cm.z * 0.01 - doc.surveyed[node] * 0.1])
		if local.is_empty():
			local = candidate
		for i in 3:
			if absf(candidate[i] - local[i]) > 0.0101:
				_error = "Survey joins disagree at %s by %.3f m. No Centreline changes." % [key, absf(candidate[i] - local[i])]
				return local
	if not local.is_empty():
		return local
	# Imported zero-offset sketches containing only survey labels can
	# still acquire their first world origin after being saved and reopened.
	var blank := doc.paths.all(func(p): return p._label.get("style") == "survey" \
			or preload("../xml/save_info.gd")._number(p) > 0)
	if _origin.size() == 3 and (not blank or _origin != PackedFloat64Array([0, 0, 0])):
		return _origin
	_origin = PackedFloat64Array([0, 0, 0])
	for cm in fresh.values():
		for i in 3:
			_origin[i] += cm[i]
	for i in 3:
		# Whole metre origins also survive Java's float sketchLocOffset.
		_origin[i] = roundf(_origin[i] / (100.0 * fresh.size()))
	return _origin
