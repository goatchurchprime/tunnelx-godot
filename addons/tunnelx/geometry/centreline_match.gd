extends RefCounted

const Sketch = preload("../document/sketch.gd")
# Signed one-based indices preserve direction. Zero means no candidate.
const _AMBIGUOUS := 2147483647

# Downsketch correspondence for display. Unlike import/warping we can leave
# a gap in the correspondence rather than guessing which branch to replace.
# Both keys and values index the original, unfiltered Sketch.paths arrays.
static func match_paths(base: Sketch, detail: Sketch) -> Dictionary:
	return _match(base, detail, {})


# Only endpoints of retained legs qualify. Ambiguous names, repeated shots
# and conflicting equates must not seed an elevation correction.
static func match_nodes(base: Sketch, detail: Sketch) -> Dictionary:
	var nodes := {}
	var paths := _match(base, detail, nodes)
	var result := {}
	for i in paths:
		var path := detail.paths[i]
		result[path.start] = nodes[path.start]
		result[path.finish] = nodes[path.finish]
	return result


static func _match(base: Sketch, detail: Sketch, nodes: Dictionary) -> Dictionary:
	var names := {}
	var suffixes := {}
	var incident := {}
	for index in base.paths.size():
		var path := base.paths[index]
		if not _eligible(path):
			continue
		incident.get_or_add(path.start, []).append(index)
		incident.get_or_add(path.finish, []).append(index)
		var a := _label(path.tail)
		var b := _label(path.head)
		_index(names, a, b, index)
		# Remove only complete survey blocks shared by BOTH endpoints.
		while a.contains(".") and b.contains(".") and a.get_slice(".", 0) == b.get_slice(".", 0):
			a = a.substr(a.find(".") + 1)
			b = b.substr(b.find(".") + 1)
			if a.contains(".") and b.contains("."):
				_index(suffixes, a, b, index)

	var pending := []
	var result := {}
	var claimed := {}
	for i in detail.paths.size():
		var p := detail.paths[i]
		if not _eligible(p):
			continue
		var key := [_label(p.tail), _label(p.head)]
		var hit: int = names.get(key, suffixes.get(key, 0))
		if hit == 0:
			pending.append(i)
		elif hit != _AMBIGUOUS:
			var j := absi(hit) - 1
			var other := base.paths[j]
			_anchor(nodes, p.start, other.start if hit > 0 else other.finish)
			_anchor(nodes, p.finish, other.finish if hit > 0 else other.start)
			_claim(result, claimed, i, j)

	# A join may have a different name after equating two surveys. Only
	# extend along a unique compatible incident leg, in either direction.
	while not pending.is_empty():
		var remaining := []
		var proposals := {}
		for i in pending:
			var p := detail.paths[i]
			if not nodes.has(p.start) and not nodes.has(p.finish):
				remaining.append(i)
				continue
			var hit := _connected(base, detail, p, nodes, incident)
			if hit != 0 and not claimed.has(absi(hit) - 1):
				proposals[i] = hit
			else:
				remaining.append(i)
		if proposals.is_empty():
			break
		for i in proposals:
			_claim(result, claimed, i, absi(proposals[i]) - 1)
		for i in proposals:
			if not result.has(i):
				continue
			var p := detail.paths[i]
			var other := base.paths[result[i]]
			_anchor(nodes, p.start, other.start if proposals[i] > 0 else other.finish)
			_anchor(nodes, p.finish, other.finish if proposals[i] > 0 else other.start)
		pending = remaining
	# An equate can give a junction several labels. If those labels point
	# to different base nodes, leave the disputed incident paths visible.
	for i in result.keys():
		var p := detail.paths[i]
		if nodes[p.start] == -1 or nodes[p.finish] == -1:
			result.erase(i)
	return result


static func _index(table: Dictionary, a: String, b: String, index: int) -> void:
	table[[a, b]] = _AMBIGUOUS if table.has([a, b]) else index + 1
	table[[b, a]] = _AMBIGUOUS if table.has([b, a]) else -index - 1


static func _label(label: String) -> String:
	return label.replace("|", ".").replace("^", ".")


static func _eligible(p: Sketch.OnePath) -> bool:
	if p.style != "centreline" or p._elevation_centreline or p.start == p.finish:
		return false
	for label in [p.tail, p.head]:
		var station := _label(label).rsplit(".", true, 1)[-1]
		if station.is_empty() or station == "anonymous_station" or station.begins_with("anonymous_station_"):
			return false
	return true


static func _anchor(nodes: Dictionary, source: int, target: int) -> void:
	nodes[source] = target if nodes.get(source, target) == target else -1


static func _claim(result: Dictionary, claimed: Dictionary, i: int, j: int) -> void:
	if claimed.has(j):
		result.erase(claimed[j])
	else:
		result[i] = j
		claimed[j] = i


static func _connected(base: Sketch, detail: Sketch, p: Sketch.OnePath, nodes: Dictionary, incident: Dictionary) -> int:
	var forward := nodes.has(p.start)
	var at: int = nodes[p.start if forward else p.finish]
	var end: int = p.finish if forward else p.start
	var hit := 0
	for j in incident.get(at, []):
		var q := base.paths[j]
		var dest := q.finish if q.start == at else q.start
		if nodes.has(end):
			if nodes[end] != dest:
				continue
		else:
			# MatchSketchCentrelines.CompareDirection penalises mismatched
			# lengths as well as bearings. Include Z for pitches if available.
			var a := _vector(detail, p.start if forward else p.finish, end)
			var b := _vector(base, at, dest)
			var scale := maxf(a.length_squared(), b.length_squared())
			if scale == 0 or a.dot(b) < 0.95 * scale:
				continue
		if hit != 0:
			return 0
		hit = (j + 1) if forward == (q.start == at) else -(j + 1)
	return hit


static func _vector(doc: Sketch, a: int, b: int) -> Vector3:
	var xy: Vector2 = doc.positions[b] - doc.positions[a]
	var dz := 0.0
	if doc.surveyed.has(a) and doc.surveyed.has(b):
		dz = doc.surveyed[b] - doc.surveyed[a]
	return Vector3(xy.x, xy.y, dz)
