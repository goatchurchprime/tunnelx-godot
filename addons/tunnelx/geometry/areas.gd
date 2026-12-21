extends RefCounted

const Sketch = preload("../document/sketch.gd")

# Signed, one-based path numbers describe a walk. Positive goes from start
# to finish. At a junction, -edge is the outgoing ray back along that edge.
static func _derive(doc: Sketch, exterior := false) -> Array:
	var rings := {}
	var angles := {}
	for i in doc.paths.size():
		var path := doc.paths[i]
		var points := path.points
		for edge in [i + 1, -i - 1]:
			var node := path.start if edge > 0 else path.finish
			var ray := points[1] - points[0] if edge > 0 else points[-2] - points[-1]
			angles[edge] = fposmod(ray.angle(), TAU) if ray != Vector2.ZERO else PI / 2
			if not rings.has(node):
				rings[node] = []
			_insert(rings[node], edge, angles)
	var turn := {}
	for ring in rings.values():
		for k in ring.size():
			turn[ring[k - 1]] = ring[k]
	var seen := {}
	var faces := []
	for i in doc.paths.size():
		if doc.paths[i].style in ["centreline", "connective"]:
			continue
		for seed in [i + 1, -i - 1]:
			if not seen.has(seed):
				var face := _walk(doc, seed, turn, seen, exterior)
				if face:
					faces.append(face)
	faces.sort_custom(func(a, b): return a.z < b.z)
	return faces

# Match OnePathNode.InsertOnNode, including coincident rays. Search from
# the most recently added end and take the first inclusive angular gap.
static func _insert(ring: Array, edge: int, angles: Dictionary) -> void:
	var angle: float = angles[edge]
	for i in ring.size():
		var a: float = angles[ring[i]]
		var b: float = angles[ring[(i + 1) % ring.size()]]
		if (a < b and a <= angle and angle <= b) or (a > b and (angle >= a or angle <= b)):
			ring.insert(i + 1, edge)
			# The next insertion starts here.
			ring.assign(ring.slice(i + 1) + ring.slice(0, i + 1))
			return
	ring.push_front(edge)

static func _walk(doc: Sketch, seed: int, turn: Dictionary, seen: Dictionary, exterior: bool) -> Dictionary:
	var boundary: Array[int] = []
	var roots: Array[int] = []
	var walk: Array[int] = []
	var effect := 0
	var edge := seed
	while not seen.has(edge):
		seen[edge] = true
		walk.append(edge)
		# A trip down a dead end and back contributes no contour.
		if boundary and boundary.back() == -edge:
			boundary.pop_back()
		else:
			boundary.append(edge)
		edge = turn[-edge]
		while true:
			var path := doc.paths[absi(edge) - 1]
			if path.style == "connective":
				roots.append(edge)
				match path._area_signal:
					"hole": effect = maxi(effect, 2)
					"rock": effect = maxi(effect, 3)
					"frame": effect = 55
			elif path.style != "centreline":
				break
			edge = turn[edge]
	var trim := 0
	while 2 * trim < boundary.size() and boundary[trim] == -boundary[-1 - trim]:
		trim += 1
	if trim:
		boundary = boundary.slice(trim, boundary.size() - trim)
	if not boundary or effect == 3:
		return {}
	var points := PackedVector2Array()
	var total := 0.0
	for step in boundary:
		var path := doc.paths[absi(step) - 1]
		total += doc.heights.get(path.finish if step > 0 else path.start, 0.0)
		for k in path.points.size() - 1:
			points.append(path.points[k if step > 0 else -1 - k])
	if points.size() < 3 or _interior(points) == exterior:
		return {}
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
	return {"boundary": boundary, "walk": walk, "roots": roots, "points": points, "bounds": bounds,
		"z": total / boundary.size(), "effect": effect, "subsets": subsets}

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
