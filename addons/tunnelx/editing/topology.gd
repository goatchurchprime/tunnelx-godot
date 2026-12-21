extends RefCounted

const Sketch = preload("../document/sketch.gd")

# A topology edit replaces strokes at their original indices and either
# appends paths or consumes one path. Keep untouched strokes shared.
var _before := {}
var _after := {}
var _removed_id := -1
var _removed: Sketch.Stroke
var _added: Array[Sketch.Stroke] = []
var _old_nodes := {}
var _new_nodes := {}
var _node_order := []
var _result: Array[int] = []

static func _copy(path: Sketch.Stroke) -> Sketch.Stroke:
	var copy := Sketch.Stroke.new()
	copy._xml = path._xml
	copy._label = path._label
	copy._symbols = path._symbols
	copy.start = path.start
	copy.finish = path.finish
	copy.style = path.style
	copy.points = path.points.duplicate()
	copy.splined = path.splined
	copy.head = path.head
	copy.tail = path.tail
	copy._subsets = path._subsets.duplicate()
	copy._frame_xml = path._frame_xml
	copy._area_signal = path._area_signal
	copy._z_relative = path._z_relative
	copy._elevation_path = path._elevation_path
	copy._elevation_centreline = path._elevation_centreline
	return copy

func _replace(doc: Sketch, id: int, path: Sketch.Stroke) -> void:
	_before[id] = doc.paths[id]
	_after[id] = path

func _consume(doc: Sketch, id: int) -> void:
	_removed_id = id
	_removed = doc.paths[id]

func _node(doc: Sketch, id: int, position, height = null, survey = null) -> void:
	_old_nodes[id] = [doc.positions.get(id), doc.heights.get(id), doc.surveyed.get(id)]
	_new_nodes[id] = [position, height, survey]
	if position == null:
		_node_order = doc.positions.keys()

func _apply(doc: Sketch, forward: bool) -> void:
	if not forward:
		for path in _added:
			doc.paths.pop_back()
		if _removed:
			doc.paths.insert(_removed_id, _removed)
	var replacements := _after if forward else _before
	for id in replacements:
		doc.paths[id] = replacements[id]
	if forward:
		if _removed:
			doc.paths.remove_at(_removed_id)
		doc.paths.append_array(_added)
	var nodes := _new_nodes if forward else _old_nodes
	var tables := [doc.positions, doc.heights, doc.surveyed]
	for id in nodes:
		for i in tables.size():
			if nodes[id][i] == null:
				tables[i].erase(id)
			else:
				tables[i][id] = nodes[id][i]
	# The marker used for coincident nodes depends on insertion order.
	if not forward and not _node_order.is_empty():
		var ordered := {}
		for id in _node_order:
			ordered[id] = doc.positions[id]
		doc.positions = ordered

static func _incident(doc: Sketch) -> Dictionary:
	var links := {}
	for i in doc.paths.size():
		var p := doc.paths[i]
		for node in [p.start, p.finish]:
			if not links.has(node):
				links[node] = []
			links[node].append(i)
	return links

# Removing the selected paths and stopping at their endpoints separates
# branches. Cycle whole, complement, each branch, then the original selection.
static func _components(doc: Sketch, seed: Array[int]) -> Array:
	var links := _incident(doc)
	var boundary := {}
	var seen := {}
	var whole := seed.duplicate()
	for id in seed:
		seen[id] = true
		boundary[doc.paths[id].start] = true
		boundary[doc.paths[id].finish] = true
	var branches := []
	var visited := boundary.duplicate()
	for node in boundary:
		for id in links[node]:
			if seen.has(id):
				continue
			var branch: Array[int] = []
			var stack: Array[int] = [id]
			while stack:
				var current: int = stack.pop_back()
				if seen.has(current):
					continue
				seen[current] = true
				branch.append(current)
				var p := doc.paths[current]
				for end in [p.start, p.finish]:
					if not visited.has(end):
						visited[end] = true
						stack.append_array(links[end])
			whole.append_array(branch)
			branches.append(branch)
	var rest: Array[int] = []
	for id in doc.paths.size():
		if not seen.has(id):
			rest.append(id)
	var groups := [whole]
	if rest:
		groups.append(rest)
	groups.append_array(branches)
	groups.append(seed.duplicate())
	return groups

# Prefer a clicked vertex to an adjacent segment, as OnePath.ClosestPoint does.
static func _split_hit(path: Sketch.Stroke, point: Vector2, tolerance: float) -> Dictionary:
	if path.style == "centreline":
		return {}
	var points := path.points
	var best := tolerance * tolerance
	var vertex := -1
	for i in points.size():
		var distance := point.distance_squared_to(points[i])
		if distance < best:
			best = distance
			vertex = i
	if vertex >= 0:
		if vertex == 0 or vertex == points.size() - 1:
			return {}
		return {"point": points[vertex], "left": vertex, "right": vertex + 1}
	var hit := {}
	for i in range(1, points.size()):
		var q := Geometry2D.get_closest_point_to_segment(point, points[i - 1], points[i])
		var distance := point.distance_squared_to(q)
		if distance < best and q != points[i - 1] and q != points[i]:
			best = distance
			hit = {"point": q, "left": i, "right": i}
	return hit

func _split(doc: Sketch, id: int, hit: Dictionary, node: int) -> void:
	var p := doc.paths[id]
	var first := _copy(p)
	first.finish = node
	first.points = p.points.slice(0, hit.left)
	first.points.append(hit.point)
	var extra := _copy(p)
	_added.append(extra)
	extra.start = node
	extra.points = p.points.slice(hit.right)
	extra.points.insert(0, hit.point)
	_replace(doc, id, first)
	var lengths := Vector2.ZERO
	for i in range(1, first.points.size()):
		lengths.x += first.points[i - 1].distance_to(first.points[i])
	for i in range(1, extra.points.size()):
		lengths.y += extra.points[i - 1].distance_to(extra.points[i])
	var near := p.start if lengths.x <= lengths.y else p.finish
	var far_end := p.finish if near == p.start else p.start
	_node(doc, node, hit.point, doc.heights.get(near, doc.heights.get(far_end)))

func _reflect(doc: Sketch, id: int) -> void:
	var path := doc.paths[id]
	var reversed := _copy(path)
	reversed.start = path.finish
	reversed.finish = path.start
	reversed.points.reverse()
	_replace(doc, id, reversed)
	_result.append(id)

func _fuse(doc: Sketch, ids: Array[int], guide: int, shear: bool) -> String:
	var links := _incident(doc)
	if guide >= 0:
		return _translate(doc, ids, guide, links)
	if ids.size() == 2:
		return _join(doc, ids[0], ids[1], links)
	if ids.size() != 1:
		return "Fuse needs one straight path or two paths sharing a node."
	var axis := doc.paths[ids[0]]
	if axis.style == "centreline" or axis.points.size() != 2 or axis.start == axis.finish:
		return "Select a straight non-centreline path between distinct nodes."
	if links[axis.start].size() == 1:
		return "The start of the path has no other connections to move."
	if doc.surveyed.has(axis.start) and doc.surveyed.has(axis.finish):
		return "Cannot fuse two survey stations."
	var elevation := false
	for id in links[axis.start]:
		var path := doc.paths[id]
		if path.style == "centreline" and path._elevation_centreline and axis.style != "ceilingbound":
			elevation = true
	if elevation:
		var reason := _warp_elevation(doc, ids[0], links)
		if not reason.is_empty():
			return reason
	else:
		for id in links[axis.start]:
			if id != ids[0] and not _after.has(id):
				_replace(doc, id, _warp(doc.paths[id], axis, shear))
	_consume(doc, ids[0])
	_node(doc, axis.start, null)
	if doc.surveyed.has(axis.start):
		var z: float = doc.surveyed[axis.start]
		_node(doc, axis.finish, doc.positions[axis.finish], z, z)
	if _after.size() == 1:
		var id: int = _after.keys()[0]
		_result.append(id - int(id > ids[0]))
	return ""

static func _warp(path: Sketch.Stroke, axis: Sketch.Stroke, shear: bool) -> Sketch.Stroke:
	var out := _copy(path)
	var delta := axis.points[-1] - axis.points[0]
	if path.start == axis.start:
		out.start = axis.finish
		out.points[0] = axis.points[-1]
	if path.finish == axis.start:
		out.finish = axis.finish
		out.points[-1] = axis.points[-1]
	var old := path.points[-1] - path.points[0]
	var new_axis := out.points[-1] - out.points[0]
	for i in range(1, path.points.size() - 1):
		if old == Vector2.ZERO or new_axis == Vector2.ZERO:
			out.points[i] += delta
			continue
		var offset := path.points[i] - path.points[0]
		var t := offset.dot(old) / old.length_squared()
		if shear:
			out.points[i] += t * delta
		else:
			var perpendicular := old.cross(offset) / old.length_squared()
			out.points[i] = out.points[0] + t * new_axis + perpendicular * Vector2(-new_axis.y, new_axis.x)
	return out

func _join(doc: Sketch, a: int, b: int, links: Dictionary) -> String:
	var p := doc.paths[a]
	var q := doc.paths[b]
	var joint := p.finish if p.finish in [q.start, q.finish] else p.start
	if joint not in [q.start, q.finish]:
		return "The paths must share a node."
	if links[joint].size() != 2 or p.style != q.style or p.style == "centreline":
		return "Join two matching non-centreline paths at a two-way node."
	var joined := _copy(p)
	if p.start == joint:
		joined.points.reverse()
		joined.start = p.finish
	var tail := q.points.duplicate()
	if q.finish == joint:
		tail.reverse()
	joined.finish = q.finish if q.start == joint else q.start
	joined.points.append_array(tail.slice(1))
	for subset in q._subsets:
		if subset not in joined._subsets:
			joined._subsets.append(subset)
	_replace(doc, a, joined)
	_consume(doc, b)
	_node(doc, joint, null)
	_result.append(a - int(b < a))
	return ""

func _translate(doc: Sketch, ids: Array[int], guide: int, links: Dictionary) -> String:
	var axis := doc.paths[guide]
	if axis.style == "centreline" or axis.points.size() != 2 or links[axis.finish].size() != 1 or links[axis.start].size() <= 1:
		return "Draw one straight guide from an attached node to a free end, then choose Component and Fuse."
	var delta := axis.points[-1] - axis.points[0]
	for id in ids:
		if id == guide:
			continue
		var moved := _copy(doc.paths[id])
		for i in moved.points.size():
			moved.points[i] += delta
		for node in [moved.start, moved.finish]:
			if not _new_nodes.has(node):
				_node(doc, node, doc.positions[node] + delta, doc.heights.get(node), doc.surveyed.get(node))
		_replace(doc, id, moved)
	_consume(doc, guide)
	_node(doc, axis.finish, null)
	return ""

# An elevation subset has a single centreline and a directed, unbranched
# sequence of elevation Connectives. Those Connectives remain in the plan.
static func _is_chain(paths: Array) -> bool:
	var outgoing := {}
	var ends := {}
	for p in paths:
		if outgoing.has(p.start):
			return false
		outgoing[p.start] = p.finish
		ends[p.finish] = true
	var first := -1
	for id in outgoing:
		if not ends.has(id):
			if first != -1:
				return false
			first = id
	while outgoing.has(first):
		var next: int = outgoing[first]
		outgoing.erase(first)
		first = next
	return first != -1 and outgoing.is_empty()

static func _elevation_point(point: Vector2, a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> Vector2:
	var axis := b - a
	if axis == Vector2.ZERO or c == d:
		return point
	var offset := point - a
	var t := offset.x / axis.x if axis.x != 0 else offset.dot(axis) / axis.length_squared()
	return c.lerp(d, t) + Vector2(0, offset.y - t * axis.y)

func _warp_elevation(doc: Sketch, guide: int, links: Dictionary) -> String:
	var axis := doc.paths[guide]
	var stack: Array[int] = [axis.start]
	var centres := {}
	var subsets := {}
	while stack:
		var node: int = stack.pop_back()
		for id in links[node]:
			var path := doc.paths[id]
			if centres.has(id) or path.style != "centreline" or not path._elevation_centreline:
				continue
			centres[id] = true
			stack.append(path.finish if path.start == node else path.start)
			for name in path._subsets:
				subsets[name] = {"centres": [], "chain": [], "paths": []}
	for id in doc.paths.size():
		var path := doc.paths[id]
		for name in path._subsets:
			if not subsets.has(name):
				continue
			if path.style == "connective" and path._elevation_path:
				subsets[name].chain.append(path)
			else:
				subsets[name].paths.append(id)
				if path.style == "centreline":
					subsets[name].centres.append(id)
	var axes := {}
	var targets := {}
	var fixed := {axis.start: axis.points[-1], axis.finish: axis.points[-1]}
	for name in subsets:
		var group: Dictionary = subsets[name]
		if group.centres.size() != 1 or not _is_chain(group.chain):
			continue
		var id: int = group.centres[0]
		centres.erase(id)
		for target in group.paths:
			targets[target] = true
		var centre := doc.paths[id]
		if axis.start in [centre.start, centre.finish]:
			axes[name] = centre
			for node in [centre.start, centre.finish]:
				if node != axis.start:
					fixed[node] = doc.positions[node]
	if centres:
		return "Incomplete elevation subsets. Use a Ceiling Bound guide for ordinary Fuse."
	targets.erase(guide)
	# Average the transforms of all participating subsets at a shared node.
	var moved := fixed.duplicate()
	for id in targets:
		var path := doc.paths[id]
		for node in [path.start, path.finish]:
			if moved.has(node):
				continue
			var memberships := {}
			for edge in links[node]:
				for name in doc.paths[edge]._subsets:
					if axes.has(name):
						memberships[name] = true
			if memberships.is_empty():
				continue
			var sum := Vector2.ZERO
			for name in memberships:
				var centre: Sketch.Stroke = axes[name]
				sum += _elevation_point(doc.positions[node], centre.points[0], centre.points[-1],
						fixed[centre.start], fixed[centre.finish])
			moved[node] = sum / memberships.size()
			_node(doc, node, moved[node], doc.heights.get(node), doc.surveyed.get(node))
	# Carry any other edges at moved junctions so their endpoints stay shared.
	for node in moved:
		if node != axis.start and moved[node] == doc.positions[node]:
			continue
		for id in links[node]:
			if id == guide or _after.has(id):
				continue
			var path := doc.paths[id]
			var out := _copy(path)
			out.points[0] = moved.get(path.start, path.points[0])
			out.points[-1] = moved.get(path.finish, path.points[-1])
			if path.start == axis.start:
				out.start = axis.finish
			if path.finish == axis.start:
				out.finish = axis.finish
			for i in range(1, path.points.size() - 1):
				out.points[i] = _elevation_point(path.points[i], path.points[0], path.points[-1],
						out.points[0], out.points[-1])
			_replace(doc, id, out)
	return ""

# Java places the original pitch last so it wins picking over the Invisible.
func _undercut(doc: Sketch, id: int) -> void:
	var pitch := doc.paths[id]
	var lower := Sketch.Stroke.new()
	lower.style = "invisible"
	lower.points = pitch.points.duplicate()
	lower.splined = pitch.splined
	lower._subsets = pitch._subsets.duplicate()
	var next := int(doc.positions.keys().max()) + 1
	var ends := []
	for node in [pitch.start, pitch.finish]:
		var target := -1
		for path in doc.paths:
			if path.start == node and path.style == "connective" and path._area_signal == "dropdown":
				target = path.finish
				break
		if target == -1:
			target = next
			next += 1
			var drop := Sketch.Stroke.new()
			drop.style = "connective"
			drop._area_signal = "dropdown"
			drop._subsets = pitch._subsets.duplicate()
			drop.start = node
			drop.finish = target
			drop.points = PackedVector2Array([doc.positions[node], doc.positions[node]])
			_node(doc, target, doc.positions[node], doc.heights.get(node))
			_added.append(drop)
		ends.append(target)
	lower.start = ends[0]
	lower.finish = ends[1]
	_consume(doc, id)
	_added.append(lower)
	_added.append(pitch)
	_result.append(doc.paths.size() + _added.size() - 2)
