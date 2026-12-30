extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Match = preload("../geometry/centreline_match.gd")
const Topology = preload("topology.gd")
const Scan = preload("scan.gd")
const Warp = preload("downsketch_warp.gd")
const _CUT := "_CentrelineCut_"

var _base: Sketch
var _detail: Sketch
var _matches := {}
var _nodes := {}
var _error := ""
var _cuts := 0

func _match(base: Sketch, detail: Sketch) -> bool:
	if not detail or base == detail:
		_error = "Single-click another source in the sketches tab."
		return false
	_base = base
	_detail = detail
	_matches = Match.match_paths(base, detail)
	if not _matches:
		_error = "No corresponding centreline legs."
		return false
	return true

# Return editable detail paths. Connectivity is determined on the master,
# where equated stations can have several labels but share one node.
func _joins() -> Array[int]:
	var matched := {}
	for id in _matches.values():
		matched[id] = true
	var nodes := {}
	for i in _base.paths.size():
		var p := _base.paths[i]
		if i not in matched and p.style == "centreline" and not p._elevation_centreline:
			nodes[p.start] = true
			nodes[p.finish] = true
	var joins: Array[int] = []
	for i in _matches:
		var p := _base.paths[_matches[i]]
		if p.start in nodes or p.finish in nodes:
			joins.append(i)
	return joins

# Java SelectCentrelineDownsketch selects the surplus for deletion. Keep
# the cut legs themselves, but stop the traversal at them. Only centreline
# paths participate, so the survey S and unrelated artwork are safe.
func _outside() -> Array[int]:
	var cut := {}
	var keep := {}
	var links := {}
	var pending: Array[int] = []
	for i in _detail.paths.size():
		var path := _detail.paths[i]
		if path.style != "centreline" or path._elevation_centreline or _CUT not in path._subsets:
			continue
		if not _matches.has(i):
			_error = "Unmatched _CentrelineCut_ leg: %s → %s" % [path.tail, path.head]
			return []
		cut[_matches[i]] = true
	_cuts = cut.size()
	for id in _matches.values():
		if not cut.has(id):
			pending.append(_base.paths[id].start)
	if not pending:
		_error = "No matched centreline inside the cuts."
		return []
	for i in _base.paths.size():
		var path := _base.paths[i]
		if path.style == "centreline" and not path._elevation_centreline and not cut.has(i):
			links.get_or_add(path.start, []).append(i)
			links.get_or_add(path.finish, []).append(i)
	while pending:
		var node: int = pending.pop_back()
		for id in links.get(node, []):
			if not keep.has(id):
				keep[id] = true
				var p := _base.paths[id]
				pending.append(p.finish if p.start == node else p.start)
	var outside: Array[int] = []
	for i in _base.paths.size():
		var p := _base.paths[i]
		if p.style == "centreline" and not p._elevation_centreline and not keep.has(i) and not cut.has(i):
			outside.append(i)
	return outside

# PtrelLn.CalcAvgTransform uses leg-length-weighted centres of gravity,
# then averages the change of scale and bearing of the leg midpoints.
func _average() -> Transform2D:
	# One midpoint alone cannot determine scale or orientation.
	if _matches.size() == 1:
		var leg := _detail.paths[_matches.keys()[0]]
		var ends := _nodes if _nodes else Match.match_nodes(_base, _detail)
		var from := leg.points[0]
		var to: Vector2 = _base.positions[ends[leg.start]]
		var a := leg.points[-1] - from
		var b: Vector2 = _base.positions[ends[leg.finish]] - to
		if a.length() and b.length():
			var single := Transform2D(a.angle_to(b), Vector2.ZERO).scaled(Vector2.ONE * (b.length() / a.length()))
			single.origin = to - single * from
			return single
	# Keep sums in doubles for large survey coordinates.
	var sx := 0.0
	var sy := 0.0
	var tx := 0.0
	var ty := 0.0
	var source_length := 0.0
	var target_length := 0.0
	var mids := []
	for i in _matches:
		var p := _detail.paths[i]
		var q := _base.paths[_matches[i]]
		var a := (p.points[0] + p.points[-1]) * 0.5
		var b := (q.points[0] + q.points[-1]) * 0.5
		var src := p.points[0].distance_to(p.points[-1])
		var dst := q.points[0].distance_to(q.points[-1])
		sx += src * a.x
		sy += src * a.y
		tx += dst * b.x
		ty += dst * b.y
		source_length += src
		target_length += dst
		mids.append([a, b, (src + dst) * 0.5])
	if source_length == 0 or target_length == 0:
		return Transform2D(0, mids[0][1] - mids[0][0])
	var centre := Vector2(sx / source_length, sy / source_length)
	var target := Vector2(tx / target_length, ty / target_length)
	var scale := 0.0
	var turn := 0.0
	var total := 0.0
	for pair in mids:
		var a: Vector2 = pair[0] - centre
		var b: Vector2 = pair[1] - target
		var weight: float = pair[2]
		scale += weight * (b.length() / a.length() if a.length() > 0.001 else 1.0)
		if a.dot(b) != 0:
			turn += weight * atan(a.cross(b) / a.dot(b))
		total += weight
	var t := Transform2D(turn / total, Vector2.ZERO).scaled(Vector2.ONE * (scale / total))
	t.origin = target - t * centre
	return t

func _import(exclude: bool, copy_tags: bool, clear_tags: bool) -> Topology:
	_nodes = Match.match_nodes(_base, _detail)
	var edit := Topology.new()
	for i in _matches:
		var id: int = _matches[i]
		var p := _base.paths[id]
		var tags := PackedStringArray() if clear_tags else p._subsets.duplicate()
		if copy_tags:
			for tag in _detail.paths[i]._subsets:
				if tag not in tags:
					tags.append(tag)
		if tags != p._subsets:
			var changed := Topology._copy(_base, p)
			changed._subsets = tags
			edit._replace(_base, id, changed)
	var paths: Array[Sketch.OnePath] = []
	var imported_stations := {}
	for i in _detail.paths.size():
		var p := _detail.paths[i]
		if p.style == "centreline":
			if exclude or p._elevation_centreline or i in _matches:
				continue
			imported_stations[p.start] = true
			imported_stations[p.finish] = true
		if p.style == "connective" and p._label.get("style") == "survey":
			continue
		paths.append(p)
	if paths.is_empty():
		return edit
	var warp := Warp.new()
	warp._prepare(_base, _detail, _matches, _nodes, paths, _average())
	var registered := _register_scans(paths, warp)
	var next_id := _base._reserve_nodes(_detail.positions.size())
	var dz := 0.0
	if _base.offset.size() == 3 and _detail.offset.size() == 3:
		dz = (_detail.offset[2] - _base.offset[2]) * 10
	for p in paths:
		for node in [p.start, p.finish]:
			if _nodes.has(node):
				continue
			# Excluded survey shots must not leave old fixed heights on artwork.
			# Update Node Z will derive them from the new master centreline.
			var measured = null
			if node in imported_stations and _detail.surveyed.has(node):
				measured = _detail.surveyed[node] + dz
			edit._node(next_id, warp._node(node), measured, measured)
			_nodes[node] = next_id
			next_id += 1
		var moved := Topology._copy(_base, p)
		# XML byte ranges refer to the source file, never the destination.
		moved._xml = {}
		moved._label = p._label.duplicate()
		moved.start = _nodes[p.start]
		moved.finish = _nodes[p.finish]
		if registered.has(p):
			moved.points = registered[p].points
			moved._frame_xml = registered[p].xml
		else:
			moved.points = warp._path(p)
			if moved._area_signal == "frame":
				_move_scan(p, moved)
		edit._added.append(moved)
	return edit

func _register_scans(paths: Array[Sketch.OnePath], warp: Warp) -> Dictionary:
	# Fix the frame corner before copying any incident Connectives, regardless
	# of their order in the file. Do not move a matched survey node.
	var registered := {}
	for p in paths:
		if p._area_signal != "frame" or p.start != p.finish:
			continue
		var scan := Scan.new()
		if not scan._read(_detail, p):
			continue
		var pair := _scan_stations(scan, p)
		if not pair:
			continue
		var transform := _registration(pair)
		var corner := transform * p.points[0]
		if warp._fixed.has(p.start) and not corner.is_equal_approx(warp._fixed[p.start]):
			continue
		var points := transform * p.points
		points[0] = warp._fixed.get_or_add(p.start, corner)
		points[-1] = points[0]
		scan._origin = transform * scan._origin
		scan._angle += transform.get_rotation()
		scan._down /= transform.x.length()
		registered[p] = {"points": points, "xml": scan._write(_base, p._frame_xml)}
	return registered

func _scan_stations(scan: Scan, frame: Sketch.OnePath) -> Array[int]:
	var pair: Array[int] = []
	for node in Scan._anchors(_detail, frame):
		if _nodes.has(node):
			pair.append(node)
			break
	if not pair:
		return pair
	var a := pair[0]
	var coverage := scan._coverage(_detail, frame, pair, false)
	for inside in [true, false]:
		var routes: Dictionary = coverage.distance if inside else coverage.outside
		var best := 0.0
		for b in routes:
			if not _nodes.has(b) or b == a:
				continue
			var span: float = _detail.positions[a].distance_to(_detail.positions[b])
			var target: float = _base.positions[_nodes[a]].distance_to(_base.positions[_nodes[b]])
			if minf(span, target) < 0.001:
				continue
			# Prefer a long baseline reached without a long detour. Outside
			# the paper prefer the nearest usable exit instead.
			var score: float = span * span / routes[b] if inside else 1.0 / routes[b]
			if score > best:
				best = score
				pair.resize(2)
				pair[1] = b
		if pair.size() == 2:
			break
	return pair

# Composing this similarity with the old scan transform preserves the
# pixel coordinates of both stations without loading the image.
func _registration(pair: Array[int]) -> Transform2D:
	var a: Vector2 = _detail.positions[pair[0]]
	var target: Vector2 = _base.positions[_nodes[pair[0]]]
	var result := Transform2D.IDENTITY
	if pair.size() == 2:
		var old_axis: Vector2 = _detail.positions[pair[1]] - a
		var new_axis: Vector2 = _base.positions[_nodes[pair[1]]] - target
		result = Transform2D(old_axis.angle_to(new_axis), Vector2.ZERO)
		result = result.scaled(Vector2.ONE * (new_axis.length() / old_axis.length()))
	result.origin = target - result * a
	return result

func _move_scan(p: Sketch.OnePath, moved: Sketch.OnePath) -> void:
	var scan := Scan.new()
	if not scan._read(_detail, p):
		return
	var end := 1 if p.start == p.finish else p.points.size() - 1
	var a := p.points[end] - p.points[0]
	var b := moved.points[end] - moved.points[0]
	var ratio := b.length() / a.length() if a.length() and b.length() else 1.0
	var turn := a.angle_to(b)
	scan._origin = moved.points[0] + (scan._origin - p.points[0]).rotated(turn) * ratio
	scan._angle += turn
	scan._down /= ratio
	moved._frame_xml = scan._write(_base, p._frame_xml)
