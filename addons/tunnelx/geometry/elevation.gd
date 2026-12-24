extends RefCounted

const Sketch = preload("../document/sketch.gd")

# One first step per station. Following via at the other endpoint reduces
# hops even across a zero-length Connective. No route owns its predecessor.
class _Route:
	var distance: float
	var hops: int
	var predecessor: int
	var via: Sketch.OnePath
	var step: float
	var offset: float

static func _measure(path: Sketch.OnePath) -> void:
	path._z_length = INF
	if path.style == "centreline" or (path.style == "connective" and path._area_signal == "dropdown"):
		return
	var length := 0.0
	for i in range(1, path.points.size()):
		length += path.points[i].distance_to(path.points[i - 1])
	path._z_length = length

# Keep all ties at the fourth shortest distance. A new shortcut can
# displace several formerly tied stations at once.
static func _trim(node: Sketch.OnePathNode) -> void:
	node._z_limit = INF
	if node._routes.size() < 4:
		return
	var lengths := PackedFloat64Array()
	for route in node._routes.values():
		lengths.append(route.distance)
	lengths.sort()
	node._z_limit = lengths[3]
	if lengths[-1] > node._z_limit:
		for source in node._routes.keys():
			if node._routes[source].distance > node._z_limit:
				node._routes.erase(source)

static func _seed(queue: Array[Array], node: Sketch.OnePathNode) -> void:
	var route := _Route.new()
	route.predecessor = node.id
	node._routes[node.id] = route
	_trim(node)
	_push(queue, [0.0, node, node.id, route])

static func _offer(queue: Array[Array], node: Sketch.OnePathNode, source: int,
		parent: _Route, path: Sketch.OnePath) -> void:
	var distance := parent.distance + path._z_length
	if distance > node._z_limit:
		return
	var forward := node == path.pnend
	var previous := path.start if forward else path.finish
	var step := path._z_relative if path.style == "connective" else 0.0
	if not forward:
		step = -step
	var hops := parent.hops + 1
	var old: _Route = node._routes.get(source)
	if old:
		if distance != old.distance:
			if distance > old.distance: return
		elif hops != old.hops:
			if hops > old.hops: return
		elif previous != old.predecessor:
			if previous > old.predecessor: return
		elif step != old.step:
			if step > old.step: return
		elif parent.offset + step == old.offset:
			# Parallel paths can represent the identical route. Repair visits
			# them from the opposite end to derive(). Keep the same dependency
			# pointer in both caches without propagating an unchanged value.
			if path._index < old.via._index:
				old.via = path
			return
		# The same first step can carry a better route further upstream.
	var route := _Route.new()
	route.distance = distance
	route.hops = hops
	route.predecessor = previous
	route.via = path
	route.step = step
	route.offset = parent.offset + step
	node._routes[source] = route
	if not old or distance != old.distance:
		_trim(node)
	_push(queue, [distance, node, source, route])

static func _propagate(queue: Array[Array], touched: Dictionary) -> void:
	while queue:
		var entry := _pop(queue)
		var node: Sketch.OnePathNode = entry[1]
		var source: int = entry[2]
		var route: _Route = entry[3]
		if node._routes.get(source) != route:
			continue
		touched[node] = true
		var path := node.opconn
		var fore := node._fore
		for i in node.pathcount:
			var other := path.pnstart if fore else path.pnend
			if path != route.via and is_finite(path._z_length) and other != node:
				_offer(queue, other, source, route, path)
			var next := path.apforeright if fore else path.aptailleft
			fore = path.bapfrfore if fore else path.baptlfore
			path = next

static func _height(doc: Sketch, node: Sketch.OnePathNode) -> void:
	if doc.surveyed.has(node.id):
		doc.heights[node.id] = doc.surveyed[node.id]
		return
	if not node._routes:
		doc.heights.erase(node.id)
		return
	# Fixed addition order makes the result independent of arrival order.
	var sources := node._routes.keys()
	sources.sort()
	var sum := 0.0
	var total := 0.0
	for source in sources:
		var route: _Route = node._routes[source]
		var z: float = doc.surveyed[source] + route.offset
		if route.distance == 0:
			doc.heights[node.id] = z
			return
		var weight := 1.0 / (route.distance * route.distance)
		sum += weight * z
		total += weight
	doc.heights[node.id] = sum / total

static func derive(doc: Sketch) -> void:
	var queue: Array[Array] = []
	doc.heights.clear()
	doc.heights.merge(doc.surveyed)
	for node: Sketch.OnePathNode in doc._nodes.values():
		node._routes.clear()
		node._z_limit = INF
		node._fixed_z = doc.surveyed.get(node.id)
	# A centreline-only station already has a measured height. Seed it
	# when the first traversable path is attached, including in _repair.
	for path in doc.paths:
		_measure(path)
		if is_finite(path._z_length):
			for node: Sketch.OnePathNode in [path.pnstart, path.pnend]:
				if node._fixed_z != null and not node._routes:
					_seed(queue, node)
	var touched := {}
	_propagate(queue, touched)
	for node in touched:
		_height(doc, node)

# Walk the reverse dependency tree only where the first step points back
# to the removed route. Detached edges are handled at both ends up front.
static func _invalidate(pending: Array, touched: Dictionary) -> void:
	while pending:
		var pair: Array = pending.pop_back()
		var node: Sketch.OnePathNode = pair[0]
		var source: int = pair[1]
		if not node._routes.erase(source):
			continue
		touched[node] = true
		var path := node.opconn
		var fore := node._fore
		for i in node.pathcount:
			var other := path.pnstart if fore else path.pnend
			var route: _Route = other._routes.get(source)
			if route and route.via == path:
				pending.append([other, source])
			var next := path.apforeright if fore else path.aptailleft
			fore = path.bapfrfore if fore else path.baptlfore
			path = next

# Consume the same edit batch as Areas, before it clears the changed paths.
# No propagation until every broken dependency has been removed.
static func _repair(doc: Sketch) -> Dictionary:
	var touched := {}
	var pending := []
	for path: Sketch.OnePath in doc._area_changes:
		_measure(path)
		for node in [path.pnstart, path.pnend]:
			touched[node] = true
			for source in node._routes:
				if node._routes[source].via == path:
					pending.append([node, source])
	for node: Sketch.OnePathNode in touched:
		var fixed = doc.surveyed.get(node.id) if node.pathcount else null
		if fixed != node._fixed_z:
			pending.append([node, node.id])
			node._fixed_z = fixed
	_invalidate(pending, touched)
	var queue: Array[Array] = []
	for node: Sketch.OnePathNode in touched:
		_trim(node)
		if node._fixed_z == null:
			continue
		# Match derive(): isolated stations have Z but no route cache.
		var connected := false
		for id in node._indices():
			if is_finite(doc.paths[id]._z_length):
				connected = true
				break
		if not connected:
			node._routes.erase(node.id)
		elif not node._routes.has(node.id):
			_seed(queue, node)
	# Refill from surviving neighbours, including across newly added links.
	for node: Sketch.OnePathNode in touched:
		var path := node.opconn
		var fore := node._fore
		for i in node.pathcount:
			var other := path.pnstart if fore else path.pnend
			if is_finite(path._z_length) and other != node:
				for source in other._routes:
					var route: _Route = other._routes[source]
					if route.via != path:
						_offer(queue, node, source, route, path)
			var next := path.apforeright if fore else path.aptailleft
			fore = path.bapfrfore if fore else path.baptlfore
			path = next
	_propagate(queue, touched)
	var changed := {}
	for node: Sketch.OnePathNode in touched:
		if not node.pathcount:
			continue
		var old = doc.heights.get(node.id)
		_height(doc, node)
		if old != doc.heights.get(node.id):
			changed[node] = true
	return changed

static func _push(heap: Array[Array], item: Array) -> void:
	var i := heap.size()
	heap.append(item)
	while i > 0:
		var parent := (i - 1) >> 1
		if heap[parent][0] <= item[0]:
			break
		heap[i] = heap[parent]
		i = parent
	heap[i] = item

static func _pop(heap: Array[Array]) -> Array:
	var first := heap[0]
	var last: Array = heap.pop_back()
	if heap.is_empty():
		return first
	var i := 0
	while 2 * i + 1 < heap.size():
		var child := 2 * i + 1
		if child + 1 < heap.size() and heap[child + 1][0] < heap[child][0]:
			child += 1
		if last[0] <= heap[child][0]:
			break
		heap[i] = heap[child]
		i = child
	heap[i] = last
	return first
