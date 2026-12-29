extends RefCounted

const Sketch = preload("../document/sketch.gd")

# Signed, one-based path numbers describe a walk. Positive goes from start
# to finish. At a junction, -edge is the outgoing ray back along that edge.
static func _derive(doc: Sketch) -> Array:
	for face in doc._areas:
		_link(face, doc._before_paths if doc._before_paths else doc.paths, false)
		face.free()
	doc._areas = _snapshot(doc)
	for face in doc._areas:
		_link(face, doc.paths, true)
	doc._areas_ready = true
	doc._area_changes.clear()
	doc._before_paths.clear()
	doc._area_shifted = false
	return doc._areas

# Temporary geometry for a separate 3D render or a symbol footprint. The
# caller frees these faces. Neither operation may overwrite editor links.
static func _snapshot(doc: Sketch, exterior := false) -> Array:
	var seen := {}
	var faces := []
	for i in doc.paths.size():
		_scan_path(doc, i, seen, faces, exterior)
	faces.sort_custom(_earlier)
	return faces

static func _scan_path(doc: Sketch, i: int, seen: Dictionary, faces: Array, exterior: bool) -> void:
	if doc.paths[i].style in ["centreline", "connective"]:
		return
	for seed in [i + 1, -i - 1]:
		if not seen.has(seed):
			var face := _walk(doc, seed, seen, exterior)
			if face:
				faces.append(face)

static func _earlier(a: Sketch.OneArea, b: Sketch.OneArea) -> bool:
	if a.z != b.z:
		return a.z < b.z
	return _rank(a.walk[0]) < _rank(b.walk[0])

static func _rank(edge: int) -> int:
	return absi(edge) * 2 + int(edge < 0)

# A boundary arrives at the angle. A Connective root departs from it.
static func _link(face: Sketch.OneArea, paths: Array, attach: bool) -> void:
	for edge in face.walk:
		_side(paths[absi(edge) - 1], edge > 0, face if attach else null)
	for edge in face.roots:
		_side(paths[absi(edge) - 1], edge < 0, face if attach else null)
	for path in face._centrelines:
		if attach and (not path.karight or _earlier(path.karight, face)):
			path.karight = face
			path.kaleft = face
		elif not attach and path.karight == face:
			path.karight = null
			path.kaleft = null

static func _side(path: Sketch.OnePath, right: bool, face: Sketch.OneArea) -> void:
	if right:
		path.karight = face
	else:
		path.kaleft = face

static func _remap(steps: Array[int], old: Array) -> void:
	for i in steps.size():
		var edge := steps[i]
		var path: Sketch.OnePath = old[absi(edge) - 1]
		assert(path._index >= 0)
		steps[i] = signi(edge) * (path._index + 1)

# Every changed walk arrives at an edited junction. Include previously
# unfilled sides too, since closing a loop or removing Rock can create a face.
static func _repair(doc: Sketch, levels := {}) -> bool:
	if not doc._area_changes:
		return false
	var nodes := {}
	var obsolete := {}
	var seeds := {}
	for path: Sketch.OnePath in doc._area_changes:
		nodes[path.pnstart] = true
		nodes[path.pnend] = true
		for face in [path.kaleft, path.karight]:
			if face:
				obsolete[face] = true
	for node: Sketch.OnePathNode in nodes:
		var p := node.opconn
		var fore := node._fore
		for i in node.pathcount:
			if p.style not in ["centreline", "connective"]:
				seeds[p._index + 1 if fore else -p._index - 1] = true
				var face := p.karight if fore else p.kaleft
				if face:
					obsolete[face] = true
			var next := p.apforeright if fore else p.aptailleft
			fore = p.bapfrfore if fore else p.baptlfore
			p = next
	# Z can propagate past the junctions whose geometry changed.
	var reheight := {}
	for node: Sketch.OnePathNode in levels:
		for id in node._indices():
			var p := doc.paths[id]
			doc._changed_paths[p._path_id] = true
			for face in [p.kaleft, p.karight]:
				if face and face not in obsolete:
					reheight[face] = true
	var old := doc._before_paths
	var kept := []
	for face: Sketch.OneArea in doc._areas:
		if face in obsolete:
			var id: int = face.get_instance_id()
			doc._changed_faces.erase(id)
			doc._removed_faces[id] = true
			_link(face, old if old else doc.paths, false)
			face.free()
		else:
			if doc._area_shifted:
				_remap(face.walk, old)
				_remap(face.boundary, old)
				_remap(face.roots, old)
			# A Connective component can change away from the boundary.
			face._members.clear()
			kept.append(face)
	doc._before_paths.clear()
	doc._area_shifted = false
	doc._area_changes.clear()
	var seen := {}
	var changed := not obsolete.is_empty()
	for seed in seeds:
		if seed in seen:
			continue
		var face := _walk(doc, seed, seen, false)
		if face:
			_link(face, doc.paths, true)
			kept.append(face)
			doc._changed_faces[face.get_instance_id()] = true
			changed = true
	for face in reheight:
		# The slope can change while the mean height stays the same.
		doc._changed_faces[face.get_instance_id()] = true
		if _set_height(doc, face):
			changed = true
	if changed:
		doc._areas = kept
		_order(doc)
	return changed

static func _order(doc: Sketch) -> void:
	doc._areas.sort_custom(_earlier)
	# An unchanged neighbour can inherit a shared Centreline. As in
	# SetCentrelineThisArea, the highest incident area owns both sides.
	for face in doc._areas:
		for path in face._centrelines:
			path.kaleft = face
			path.karight = face

static func _height(doc: Sketch, face: Sketch.OneArea) -> float:
	var total := 0.0
	var low := INF
	var high := -INF
	for step in face.boundary:
		var path := doc.paths[absi(step) - 1]
		var z = doc.heights.get(path.finish if step > 0 else path.start)
		if z == null:
			low = -INF
			high = INF
		else:
			total += z
			low = minf(low, z)
			high = maxf(high, z)
	face._z_span = Vector2(low, high)
	return total / face.boundary.size()

# Updating Node Z alone leaves outlines and symbol clipping references valid.
static func _reheight(doc: Sketch) -> void:
	for face: Sketch.OneArea in doc._areas:
		_set_height(doc, face)
	_order(doc)

static func _set_height(doc: Sketch, face: Sketch.OneArea) -> bool:
	var old_span := face._z_span
	var z := _height(doc, face)
	if face.z == z:
		return old_span != face._z_span
	face.z = z
	face._colour = null
	for i in face._vertices.size():
		face._vertices[i].y = z * 0.1
	return true

static func _walk(doc: Sketch, seed: int, seen: Dictionary, exterior: bool) -> Sketch.OneArea:
	var boundary: Array[int] = []
	var roots: Array[int] = []
	var walk: Array[int] = []
	var centres: Array[Sketch.OnePath] = []
	var first := 0
	var first_root := 0
	var effect := 0
	var edge := seed
	while not seen.has(edge):
		seen[edge] = true
		# Match the starting end a full file-order traversal would choose.
		if _rank(edge) < _rank(seed):
			first = walk.size()
			first_root = roots.size()
			seed = edge
		walk.append(edge)
		# Advance around the arrival node. Reverse the next incoming
		# end to depart along it, skipping the rays inside this angle.
		var path := doc.paths[absi(edge) - 1]
		var fore := edge > 0
		while true:
			var next := path.apforeright if fore else path.aptailleft
			fore = path.bapfrfore if fore else path.baptlfore
			path = next
			edge = -path._index - 1 if fore else path._index + 1
			if path.style == "connective":
				roots.append(edge)
				match path._area_signal:
					"hole": effect = maxi(effect, 2)
					"rock": effect = maxi(effect, 3)
					"frame": effect = 55
			elif path.style == "centreline":
				centres.append(path)
			else:
				break
	if first:
		walk = walk.slice(first) + walk.slice(0, first)
		roots = roots.slice(first_root) + roots.slice(0, first_root)
	for step in walk:
		# A trip down a dead end and back contributes no contour.
		if boundary and boundary.back() == -step:
			boundary.pop_back()
		else:
			boundary.append(step)
	var trim := 0
	while 2 * trim < boundary.size() and boundary[trim] == -boundary[-1 - trim]:
		trim += 1
	if trim:
		boundary = boundary.slice(trim, boundary.size() - trim)
	if not boundary or effect == 3:
		return null
	# Decide topology from the authored knots, independently of display resolution.
	var knots := _outline(doc.paths, boundary, 0.0)
	if knots.size() < 3 or _interior(knots) == exterior:
		return null
	var points := _outline(doc.paths, boundary, Sketch.OnePath._FLATNESS)
	var subsets := doc.paths[absi(boundary[0]) - 1]._subsets.duplicate()
	for step in boundary:
		if subsets.is_empty():
			break
		var path := doc.paths[absi(step) - 1]
		for i in range(subsets.size() - 1, -1, -1):
			if subsets[i] not in path._subsets:
				subsets.remove_at(i)
	var bounds := Rect2(points[0], Vector2.ZERO)
	for p in points:
		bounds = bounds.expand(p)
	var face := Sketch.OneArea.new()
	face.walk = walk
	face.boundary = boundary
	face.roots = roots
	face._centrelines = centres
	face.points = points
	face.bounds = bounds
	face.z = _height(doc, face)
	face.effect = effect
	face.subsets = subsets
	return face

static func _outline(paths: Array, boundary: Array, tolerance: float) -> PackedVector2Array:
	var outline := PackedVector2Array()
	for step in boundary:
		var path: Sketch.OnePath = paths[absi(step) - 1]
		var points := path._curve(tolerance)
		for k in points.size() - 1:
			outline.append(points[k if step > 0 else -1 - k])
	return outline

# OneSArea.FindOrientationReliable checks turns at the four extrema. The
# final occurrence of a tied extremum wins, with the start visited last.
static func _interior(points: PackedVector2Array) -> bool:
	if points.size() < 3:
		return false
	var left := 1
	var right := 1
	var top := 1
	var bottom := 1
	for k in range(2, points.size() + 1):
		var i := k % points.size()
		var p := points[i]
		if p.x <= points[left].x: left = i
		if p.x >= points[right].x: right = i
		if p.y <= points[top].y: top = i
		if p.y >= points[bottom].y: bottom = i
	var positive := false
	for i in [left, right, top, bottom]:
		var cross := (points[i - 1] - points[i]).cross(points[(i + 1) % points.size()] - points[i])
		if cross < 0:
			return false
		positive = positive or cross > 0
	return positive
