extends RefCounted

const Elevation = preload("../geometry/elevation.gd")
const Sketch = preload("../document/sketch.gd")

# Each endpoint is warped once. Interior points interpolate the graph
# proximity of their endpoints by distance along the drawn stroke.
var _index := {}
var _edges: Array[Array] = []
var _points := PackedVector2Array()
var _start := PackedInt32Array()
var _finish := PackedInt32Array()
var _fraction := PackedFloat64Array()
var _sum_x := PackedFloat64Array()
var _sum_y := PackedFloat64Array()
var _weights := PackedFloat64Array()
var _interior := {}
var _fixed := {}
var _fallback: Transform2D

func _graph(doc: Sketch) -> void:
	for node in doc.positions:
		_index[node] = _edges.size()
		_edges.append([])
		_points.append(doc.positions[node])
		_start.append(_index[node])
		_finish.append(_index[node])
		_fraction.append(0)
	for path in doc.paths:
		var a: int = _index[path.start]
		var b: int = _index[path.finish]
		if a == b:
			continue
		var length := 0.0
		for i in range(1, path.points.size()):
			length += path.points[i].distance_to(path.points[i - 1])
		if path.style == "centreline":
			length *= 10.0
		elif path.style == "connective" and path._area_signal == "dropdown":
			length = 0.0
		_edges[a].append([b, length])
		_edges[b].append([a, length])

# The graph is undirected. Solve from each matched station instead of
# repeatedly searching from every wall node and every path endpoint.
func _distances(source: int) -> PackedFloat64Array:
	var dist := PackedFloat64Array()
	dist.resize(_edges.size())
	dist.fill(INF)
	dist[source] = 0
	var queue: Array[Array] = [[0.0, source]]
	while queue:
		var top := Elevation._pop(queue)
		var node: int = top[1]
		if top[0] > dist[node]:
			continue
		for edge in _edges[node]:
			var dest: int = edge[0]
			var d: float = dist[node] + edge[1]
			if d < dist[dest]:
				dist[dest] = d
				Elevation._push(queue, [d, dest])
	return dist

func _prepare(base: Sketch, doc: Sketch, matches: Dictionary, nodes: Dictionary,
		paths: Array[Sketch.OnePath], fallback: Transform2D) -> void:
	_fallback = fallback
	_graph(doc)
	for node in nodes:
		_fixed[node] = base.positions[nodes[node]]
	for path in paths:
		if path.points.size() <= 2:
			continue
		_interior[path] = _points.size()
		var length := 0.0
		for i in range(1, path.points.size()):
			length += path.points[i].distance_to(path.points[i - 1])
			if i < path.points.size() - 1:
				_points.append(path.points[i])
				_start.append(_index[path.start])
				_finish.append(_index[path.finish])
				_fraction.append(length)
		if length > 0:
			for i in range(_interior[path], _points.size()):
				_fraction[i] /= length
	_sum_x.resize(_points.size())
	_sum_y.resize(_points.size())
	_weights.resize(_points.size())
	# Keep distance fields only until the last incident leg uses them.
	var remaining := {}
	for id in matches:
		var p := doc.paths[id]
		for node in [p.start, p.finish]:
			remaining[node] = remaining.get(node, 0) + 1
	var fields := {}
	for id in matches:
		var p := doc.paths[id]
		for node in [p.start, p.finish]:
			if not fields.has(node):
				fields[node] = _distances(_index[node])
		_accumulate(doc.positions[p.start], doc.positions[p.finish], _fixed[p.start], _fixed[p.finish],
			fields[p.start], fields[p.finish])
		for node in [p.start, p.finish]:
			remaining[node] -= 1
			if not remaining[node]:
				fields.erase(node)

# PtrelLn.WarpOver. Stretch along each leg, preserve perpendicular distance,
# and combine its influence with graph distance so crossing passages stay apart.
func _accumulate(a: Vector2, b: Vector2, c: Vector2, d: Vector2,
		da: PackedFloat64Array, db: PackedFloat64Array) -> void:
	var length := a.distance_to(b)
	var target := c.distance_to(d)
	if not length or not target:
		return
	var axis := (b - a) / length
	var dest := (d - c) / target
	var ratio := target / length
	for i in _points.size():
		var u := _start[i]
		var v := _finish[i]
		if is_inf(da[u]) or is_inf(da[v]):
			continue
		var prox := lerpf(da[u] * db[u], da[v] * db[v], _fraction[i])
		var offset := _points[i] - a
		var along := axis.dot(offset)
		var across := axis.cross(offset)
		var beyond := along - clampf(along, 0, length)
		var weight := length / ((10.0 + across * across + beyond * beyond) * (1.0 + prox * prox))
		_sum_x[i] += weight * (c.x + along * ratio * dest.x - across * dest.y)
		_sum_y[i] += weight * (c.y + along * ratio * dest.y + across * dest.x)
		_weights[i] += weight

func _point(i: int) -> Vector2:
	if not _weights[i]:
		return _fallback * _points[i]
	return Vector2(_sum_x[i] / _weights[i], _sum_y[i] / _weights[i])

func _node(id: int) -> Vector2:
	return _fixed[id] if id in _fixed else _point(_index[id])

func _path(p: Sketch.OnePath) -> PackedVector2Array:
	var result := PackedVector2Array([_node(p.start)])
	for i in p.points.size() - 2:
		result.append(_point(_interior[p] + i))
	result.append(_node(p.finish))
	return result
