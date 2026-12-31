extends RefCounted

# A temporary copy of the elevation graph only. Signed steps are the same
# one-based indices as OneArea.boundary. Positive walks see the left bank
# (the lip), negative walks see the right bank (the whisker side).
const Sketch = preload("../document/sketch.gd")
const Elevation = preload("../geometry/elevation.gd")

var _steps := {} # stable path ID -> step at the time of the solve
var _banks := {} # signed step -> Vector2(start Z, finish Z), in path order
var _drops := {}
var _fallbacks := 0
var _next := -1

# Only the plan inspector needs to follow the solver's predecessor chains.
var _inspect := false
var _graph: Sketch
var _copies := {}
var _originals := {}
var _path_steps := []

func _sectors(node: Sketch.OnePathNode, barriers: Dictionary, ends: Dictionary) -> void:
	# Outward rays in clockwise plan order. The two sides of a barrier
	# belong to consecutive sectors, even at a three-way pitch junction.
	var rays: Array[int] = []
	var breaks: Array[int] = []
	var path := node.opconn
	var fore := node._fore
	for i in node.pathcount:
		var step := path._index + 1
		rays.append(-step if fore else step)
		if barriers.has(step):
			breaks.append(i)
		var next := path.apforeright if fore else path.aptailleft
		fore = path.bapfrfore if fore else path.baptlfore
		path = next
	if breaks.size() < 2:
		return # A free end can be walked around.
	var sector := _next - breaks.size() + 1
	for i in rays.size():
		var j := (breaks[0] + i) % rays.size()
		var before := sector
		if j in breaks:
			sector = _next
			_next -= 1
		var ray := rays[j]
		# Store left/right relative to the authored path, also at its finish.
		ends[ray] = Vector2i(before, sector) if ray > 0 else Vector2i(sector, before)

func _build(doc: Sketch, faces: Array) -> void:
	var sides := {}
	for face in faces:
		if face.effect == 0:
			for step in face.boundary:
				sides[step] = face
	var barriers := {}
	var cuts := {}
	var junctions := {}
	for p in doc.paths:
		var step := p._index + 1
		# A dangling wall removed by the area walk cannot divide that face.
		if p.style in ["wall", "estwall"] and (sides.has(step) or sides.has(-step)):
			barriers[step] = true
		elif p.style == "pitchbound" and sides.has(step) and sides.has(-step) and sides[step] != sides[-step]:
			barriers[step] = true
			cuts[step] = true
			junctions[p.start] = p.pnstart
			junctions[p.finish] = p.pnend
	if not cuts:
		return
	var ends := {}
	for node in junctions.values():
		_sectors(node, barriers, ends)
	var graph := Sketch.new()
	graph.surveyed = doc.surveyed.duplicate()
	var copies := {}
	var originals := {}
	for p in doc.paths:
		if p.style == "centreline":
			continue
		var step := p._index + 1
		_steps[p._path_id] = step
		var a = ends.get(step)
		var b = ends.get(-step)
		# A wall carries routes on its passage side only. If both faces
		# exist keep them separate, just as for a pitch.
		var right := barriers.has(step) and sides.has(-step)
		for side in ([0, 1] if right and sides.has(step) else [int(right)]):
			var edge := graph._new_path()
			edge.start = a[side] if a != null else p.start
			edge.finish = b[side] if b != null else p.finish
			edge.points = p.points
			edge.style = p.style
			edge._area_signal = p._area_signal
			edge._z_relative = p._z_relative
			graph._append_path(edge)
			originals[edge.start] = p.start
			originals[edge.finish] = p.finish
			copies[-step if side else step] = edge
	for id in originals:
		if id < 0 and doc.surveyed.has(originals[id]):
			graph.surveyed[id] = doc.surveyed[originals[id]]
	Elevation.derive(graph)
	if _inspect:
		_graph = graph
		_copies = copies
		_originals = originals
		# Edges were appended in signed step insertion order.
		_path_steps = copies.keys()
	# A sector cut off from all stations keeps its ordinary Z. Never
	# invent a drop from a label or from the missing-height floor.
	for id in originals:
		if not graph.heights.has(id) and doc.heights.has(originals[id]):
			graph.heights[id] = doc.heights[originals[id]]
			_fallbacks += 1
	for key in copies:
		var edge: Sketch.OnePath = copies[key]
		if not graph.heights.has(edge.start) or not graph.heights.has(edge.finish):
			continue
		var z := Vector2(graph.heights[edge.start], graph.heights[edge.finish])
		_banks[key] = z
		if not copies.has(-key):
			_banks[-key] = z
	var lips := {}
	for step in cuts:
		if not _banks.has(step) or not _banks.has(-step):
			continue
		var p := doc.paths[step - 1]
		var lip: Vector2 = _banks[step]
		lips[p.start] = maxf(lip.x, lips.get(p.start, -INF))
		lips[p.finish] = maxf(lip.y, lips.get(p.finish, -INF))
		_drops[step] = lip - _banks[-step]

	# Keep both the label and its leader at the lip. The digits identify
	# pitch/climb notes, never a constraint on the calculated drop.
	for p in doc.paths:
		if p.style != "connective" or not p._label:
			continue
		var text := String(p._label.get("text", "")).strip_edges().to_lower()
		if text.length() < 2 or text[0] not in ["p", "c"] or not text.substr(1, 1).is_valid_int():
			continue
		for node in [p.start, p.finish]:
			if lips.has(node):
				_banks[p._index + 1] = Vector2.ONE * lips[node]
				break
