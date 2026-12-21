extends RefCounted

const Sketch = preload("../document/sketch.gd")

# Multi-source Dijkstra. Survey stations keep their measured Z, but other
# stations can reach the far side of the junction along drawing paths.
static func derive(doc: Sketch) -> void:
	var edges := {}
	for id in doc.positions:
		edges[id] = []
	for path in doc.paths:
		if path.style == "centreline" or (path.style == "connective" and path._area_signal == "dropdown"):
			continue
		var dz := path._z_relative if path.style == "connective" else 0.0
		var length := 0.0
		for i in range(1, path.points.size()):
			length += path.points[i].distance_to(path.points[i - 1])
		edges[path.start].append([path.finish, length, dz])
		edges[path.finish].append([path.start, length, -dz])
	var heap: Array[Array] = []
	var nearest := {}
	for id in doc.surveyed:
		_push(heap, [0.0, id, id, doc.surveyed[id]])
	while not heap.is_empty():
		var entry := _pop(heap)
		var id: int = entry[1]
		var source: int = entry[2]
		if not nearest.has(id):
			nearest[id] = {}
		var distances: Dictionary = nearest[id]
		if distances.size() >= 4 or distances.has(source):
			continue
		distances[source] = entry
		for edge in edges[id]:
			_push(heap, [entry[0] + edge[1], edge[0], source, entry[3] + edge[2]])
	doc.heights.clear()
	doc.heights.merge(doc.surveyed)
	for id in nearest:
		if doc.surveyed.has(id):
			continue
		var total := 0.0
		var sum := 0.0
		for source in nearest[id]:
			var distance: float = nearest[id][source][0]
			var height: float = nearest[id][source][3]
			if distance == 0:
				sum = height
				total = 1.0
				break
			var weight := 1.0 / (distance * distance)
			sum += weight * height
			total += weight
		doc.heights[id] = sum / total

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
