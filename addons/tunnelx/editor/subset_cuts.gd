extends RefCounted

# Only path membership is saved. Never retain OneAreas across a graph repair.
const _TAG := "_SubsetCut_"
const _CROSS := ["invisible", "detail", "pitchbound", "ceilingbound"]
var _focus := 0
var _open := {}
var _regions := 0
var _steps := 0
var _parallel := 0
var _ink: Image

# Distance in area crossings. Keeping each edge (including parallel paths)
# makes it possible to see which second edge would close a short loop.
static func _distances(graph: Dictionary, start) -> Dictionary:
	var distances := {start: 0}
	var queue := [start]
	var i := 0
	while i < queue.size():
		var face = queue[i]
		i += 1
		for other in graph[face]:
			if not distances.has(other):
				distances[other] = distances[face] + 1
				queue.append(other)
	return distances

func _paint(doc, faces: Array, rows: int) -> void:
	var graph := {}
	for face in faces:
		if face.effect == 0:
			graph[face] = []
	var cuts := []
	for p in doc.paths:
		if _TAG in p._subsets:
			cuts.append(p)
		elif p.style in _CROSS and p.kaleft != p.karight and graph.has(p.kaleft) and graph.has(p.karight):
			graph[p.kaleft].append(p.karight)
			graph[p.karight].append(p.kaleft)

	_regions = 0
	var component := {}
	for face in graph:
		if component.has(face):
			continue
		var members := _distances(graph, face)
		# A split leaves the colour with the side that kept the first edge.
		var seed := 9223372036854775807
		for member in members:
			for edge in member.boundary:
				var id: int = doc.paths[absi(edge) - 1]._path_id
				seed = mini(seed, 2 * id + int(edge < 0))
		var hue := float(posmod(hash(seed), 10007)) / 10007.0
		var colour := Color.from_hsv(hue, 0.55, 0.96, 0.68)
		for member in members:
			component[member] = _regions
			member._colour = colour
		_regions += 1

	_open.clear()
	_steps = 0
	_parallel = 0
	var focus = null
	for p in cuts:
		if p.kaleft != p.karight and component.has(p.kaleft) and component.get(p.karight) == component[p.kaleft]:
			_open[p._path_id] = true
			if not focus or p._path_id == _focus:
				focus = p
	_focus = focus._path_id if focus else 0
	if focus:
		var left := _distances(graph, focus.kaleft)
		var right := _distances(graph, focus.karight)
		_steps = left[focus.karight]
		for face in left:
			var total: int = left[face] + right[face]
			var fraction := float(left[face]) / total
			var on_route := total == _steps
			face._colour = Color.from_hsv(0.66 * fraction, 0.90 if on_route else 0.42, 0.97, 0.82 if on_route else 0.52)

	_ink = Image.create(256, rows, false, Image.FORMAT_RGBA8)
	_ink.fill(Color.BLACK)
	for p in doc.paths:
		if p.style in ["connective", "centreline"]:
			continue
		var a = p.kaleft
		var b = p.karight
		var colour: Color
		var emphasis := true
		if _TAG in p._subsets:
			colour = Color("9229c2") if _open.has(p._path_id) and p != focus else Color.BLACK
		elif focus and p.style in _CROSS and ((a == focus.kaleft and b == focus.karight) or (a == focus.karight and b == focus.kaleft)):
			colour = Color("ff7200")
			_parallel += 1
		elif graph.has(a) or graph.has(b):
			emphasis = false
			colour = a._colour if graph.has(a) else b._colour
			if graph.has(a) and graph.has(b):
				colour = colour.lerp(b._colour, 0.5)
			colour = colour.darkened(0.46)
		else:
			continue
		_ink.set_pixel(p._index % 256, p._index >> 8, Color(0.32 if emphasis else 0.25, colour.r, colour.g, colour.b))

func _summary() -> String:
	var text := "%d regions · %d incomplete cut%s" % [_regions, _open.size(), "" if _open.size() == 1 else "s"]
	if _parallel:
		text += " · %d parallel edge%s in orange" % [_parallel, "" if _parallel == 1 else "s"]
	elif _steps:
		text += " · shortest route crosses %d edges" % _steps
	return text
