extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Topology = preload("topology.gd")
const _EPS := 0.001
const _CELL := 8.0

var _joined := 0
var _remaining := 0
var _grid := {}
var _groups := {}
var _cuts := {}
var _chosen := []

# Grow a forest outwards from the walls. Only an already attached rock can
# serve as a target, so a little island of rocks cannot close up on itself.
func _attach(doc: Sketch, edit: Topology) -> void:
	var paths := []
	var added := {}
	for p in doc.paths:
		paths.append(edit._after.get(p._index, p))
	for i in edit._added.size():
		added[edit._added[i]] = i
		paths.append(edit._added[i])
	var walls := []
	var rocks := []
	var neighbours := {}
	for p in paths:
		if p._elevation_path or p._elevation_centreline:
			continue
		if p.style in ["wall", "estwall"]:
			walls.append(p)
		elif p.style == "detail" and ("Therion-boulders" in p._subsets or p.start == p.finish):
			rocks.append(p)
		elif p.style != "invisible":
			continue
		neighbours.get_or_add(p.start, []).append(p.finish)
		neighbours.get_or_add(p.finish, []).append(p.start)
	if not rocks:
		return
	for p in paths:
		var curve: PackedVector2Array = p._curve()
		for i in range(1, curve.size()):
			_index(curve[i-1], curve[i])
	var components := {}
	for node in neighbours:
		if components.has(node):
			continue
		var todo := [node]
		components[node] = node
		while todo:
			for other in neighbours[todo.pop_back()]:
				if not components.has(other):
					components[other] = node
					todo.append(other)
	var attached := {}
	for wall in walls:
		attached[components[wall.start]] = true
	for rock in rocks:
		_groups.get_or_add(components[rock.start], []).append(rock)
	var roots := walls.duplicate()
	for key in attached:
		roots.append_array(_groups.get(key, []))
		_groups.erase(key)
	var best := {}
	var fresh := roots.duplicate()
	# Search short gaps first. Widen only after every visible pair within
	# this distance has been used, without imposing a maximum link length.
	var radius2 := 25.0
	var bounds := Rect2(rocks[0].points[0], Vector2.ZERO)
	for p in walls + rocks:
		for point in p.points:
			bounds = bounds.expand(point)
	while _groups and fresh:
		var shortest := INF
		var selected = null
		for key in _groups:
			# A newly added link can obstruct an earlier candidate.
			var pick: Dictionary = best.get(key, {})
			var targets := fresh
			if pick and _blocked(pick.a, pick.b, _chosen[-1].a, _chosen[-1].b):
				pick = {}
				targets = roots
			_offer(_groups[key], targets, pick, radius2)
			best[key] = pick
			if pick and pick.d < shortest:
				shortest = pick.d
				selected = key
		if selected == null:
			if radius2 > bounds.size.length_squared():
				break
			radius2 *= 4.0
			fresh = roots.duplicate()
			continue
		var link: Dictionary = best[selected]
		_chosen.append(link)
		_index(link.a, link.b)
		fresh = _groups[selected]
		roots.append_array(fresh)
		_groups.erase(selected)
	_remaining = _groups.size()
	_joined = _chosen.size()
	if _joined:
		_write(doc, edit, added)

func _offer(group: Array, targets: Array, best: Dictionary, radius2: float) -> void:
	var limit: float = best.get("d", radius2)
	for rock in group:
		for i in rock.points.size():
			if rock.splined and i != 0 and i != rock.points.size()-1:
				continue
			var a: Vector2 = rock.points[i]
			for target in targets:
				var wall: bool = target.style in ["wall", "estwall"]
				var pts: PackedVector2Array = target.points
				for j in pts.size():
					var b := pts[j]
					if target.splined and j != 0 and j != pts.size()-1:
						continue
					if wall and not target.splined and j+1 < pts.size():
						b = Geometry2D.get_closest_point_to_segment(a, b, pts[j+1])
					var d := a.distance_squared_to(b)
					if d >= limit or d <= _EPS*_EPS or not _clear(a,b):
						continue
					limit = d
					best.merge({"a":a, "b":b, "d":d, "rock":rock, "target":target, "i":i, "j":j}, true)

func _index(a: Vector2, b: Vector2) -> void:
	var lo := Vector2i(((a.min(b)-Vector2.ONE*_EPS)/_CELL).floor())
	var hi := Vector2i(((a.max(b)+Vector2.ONE*_EPS)/_CELL).floor())
	var segment := [a,b]
	for x in range(lo.x, hi.x+1):
		for y in range(lo.y, hi.y+1):
			_grid.get_or_add(Vector2i(x,y), []).append(segment)

# Closed contact at an attachment point is allowed. Reject crossings,
# touches in the open span, and collinear overlap (including a longer edge).
func _clear(a: Vector2, b: Vector2) -> bool:
	var lo := Vector2i((a.min(b)/_CELL).floor())
	var hi := Vector2i((a.max(b)/_CELL).floor())
	for x in range(lo.x, hi.x+1):
		for y in range(lo.y, hi.y+1):
			for edge in _grid.get(Vector2i(x,y), []):
				if _blocked(a,b,edge[0],edge[1]):
					return false
	return true

func _blocked(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> bool:
	if maxf(c.x,d.x) < minf(a.x,b.x)-_EPS or minf(c.x,d.x) > maxf(a.x,b.x)+_EPS:
		return false
	if maxf(c.y,d.y) < minf(a.y,b.y)-_EPS or minf(c.y,d.y) > maxf(a.y,b.y)+_EPS:
		return false
	var axis := a.direction_to(b)
	var length := a.distance_to(b)
	var u := c-a
	var v := d-a
	var left := axis.cross(u)
	var right := axis.cross(v)
	if minf(left,right) > _EPS or maxf(left,right) < -_EPS:
		return false
	var s := axis.dot(u)
	var t := axis.dot(v)
	if maxf(s,t) <= _EPS or minf(s,t) >= length-_EPS:
		return false
	if absf(left) <= _EPS and absf(right) <= _EPS:
		return true
	var hit := lerpf(s,t,clampf(left/(left-right),0,1))
	return hit > _EPS and hit < length-_EPS

func _endpoint(p: Sketch.OnePath, i: int, point: Vector2) -> Dictionary:
	if point.distance_to(p.points[0]) <= _EPS:
		return {"id":p.start,"point":p.points[0]}
	if point.distance_to(p.points[-1]) <= _EPS:
		return {"id":p.finish,"point":p.points[-1]}
	var list: Array = _cuts.get_or_add(p, [])
	for cut in list:
		if point.distance_to(cut.point) <= _EPS:
			return cut
	if i+1 < p.points.size() and point.distance_to(p.points[i+1]) <= _EPS:
		i += 1
	var vertex := point.distance_to(p.points[i]) <= _EPS
	var item := {"point":point, "order":i+point.distance_to(p.points[i])/maxf(_EPS,p.points[i].distance_to(p.points[i+1])),
		"left":i+1, "right":i+1}
	if vertex:
		item.left = i
		item.point = p.points[i]
	list.append(item)
	return item

# Split only chosen corners and wall landings. Work on the post-station
# paths in the same Topology so the editor can undo the entire operation.
func _write(doc: Sketch, edit: Topology, added: Dictionary) -> void:
	var count := 0
	for link in _chosen:
		link.first = _endpoint(link.rock,link.i,link.a)
		link.last = _endpoint(link.target,link.j,link.b)
	for list in _cuts.values():
		count += list.size()
	var next := doc._reserve_nodes(count) if count else 0
	if not doc._prefix and edit._new_nodes:
		next = maxi(next,edit._new_nodes.keys().max()+1)
	for path in _cuts:
		var list: Array = _cuts[path]
		list.sort_custom(func(a,b):return a.order < b.order)
		var start: int = path.start
		var previous: Vector2 = path.points[0]
		var cursor := 1
		for cut in list:
			var part := Topology._copy(doc,path)
			part.start = start
			part.finish = next
			part.points = PackedVector2Array([previous])
			part.points.append_array(path.points.slice(cursor,cut.left))
			part.points.append(cut.point)
			if cursor != 1 or start != path.start:
				edit._added.append(part)
			elif added.has(path):
				edit._added[added[path]] = part
			else:
				var index: int = path._index if path._index >= 0 else edit._after.find_key(path)
				edit._replace(doc,index,part)
			edit._node(next,cut.point)
			cut.id = next
			start = next
			next += 1
			previous = cut.point
			cursor = cut.right
		var last := Topology._copy(doc,path)
		last.start = start
		last.points = path.points.slice(cursor)
		last.points.insert(0,previous)
		edit._added.append(last)
	for link in _chosen:
		var p := doc._new_path()
		p.style = "invisible"
		p.start = link.first.id
		p.finish = link.last.id
		p.points = PackedVector2Array([link.first.point,link.last.point])
		p._subsets = link.rock._subsets.duplicate()
		edit._result.append(doc.paths.size()+edit._added.size())
		edit._added.append(p)
