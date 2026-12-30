extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Topology = preload("topology.gd")
const _REACH := 80.0 # eight metres in drawing units
const _SNAP := 1.0
var _rocks := preload("boulder_links.gd").new()
var _hits := []
var _grid := {}
var _skipped := 0

# Use the first boundary on each normal. A rock, pitch or invisible
# boundary in front of the wall blocks that side of the station.
func _plan(doc: Sketch) -> void:
	var directions := {}
	var walls := {}
	var links := {}
	for p in doc.paths:
		if p.style == "centreline" and not p._elevation_centreline:
			var d := p.points[0].direction_to(p.points[-1])
			if d != Vector2.ZERO:
				directions.get_or_add(p.start,[]).append(d)
				directions.get_or_add(p.finish,[]).append(-d)
		elif p.style in ["wall","estwall"]:
			walls[p.start] = true
			walls[p.finish] = true
		elif p.style == "connective":
			links.get_or_add(p.start,[]).append(p.finish)
			links.get_or_add(p.finish,[]).append(p.start)
	if walls.is_empty():
		return
	for p in doc.paths:
		if p.style in ["centreline","connective"] or p._elevation_path:
			continue
		var curve := p._curve()
		for i in range(1,curve.size()):
			var a := curve[i-1]
			var b := curve[i]
			var segment := [a,b,p,i]
			var lo := Vector2i((a.min(b)/_REACH).floor())
			var hi := Vector2i((a.max(b)/_REACH).floor())
			for x in range(lo.x,hi.x+1):
				for y in range(lo.y,hi.y+1):
					_grid.get_or_add(Vector2i(x,y),[]).append(segment)
	for node in directions:
		var rays: Array = directions[node]
		if rays.size()>2 or walls.has(node):
			_skipped += 2
			continue
		var axis: Vector2 = rays[0] if rays.size()==1 else (rays[0]-rays[1]).normalized()
		if axis.is_zero_approx():
			_skipped += 2
			continue
		var start: Vector2 = doc.positions[node]
		for normal in [axis.orthogonal(),-axis.orthogonal()]:
			var tied := false
			for end in links.get(node,[]):
				if walls.has(end) and normal.dot(doc.positions[end]-start)>0:
					tied = true
			if tied:
				continue
			var hit := _cast(start,normal)
			# At an open end the perpendicular can miss the wall entirely.
			# Search a narrow fan only when that ray met no obstacle.
			if hit.is_empty():
				for angle in [15,30]:
					for sign_value in [-1,1]:
						var option := _cast(start,normal.rotated(deg_to_rad(angle*sign_value)))
						if option.has("point") and (not hit or start.distance_to(option.point)<start.distance_to(hit.point)):
							hit = option
					if hit:
						break
			if not hit.has("point"):
				_skipped += 1
				continue
			hit.station = node
			_hits.append(hit)

func _cast(start: Vector2, normal: Vector2) -> Dictionary:
	var cell := Vector2i((start/_REACH).floor())
	var nearest := INF
	var best := []
	var point := Vector2.ZERO
	for x in range(cell.x-1,cell.x+2):
		for y in range(cell.y-1,cell.y+2):
			for segment in _grid.get(Vector2i(x,y),[]):
				var q = Geometry2D.segment_intersects_segment(start,start+normal*_REACH,segment[0],segment[1])
				if q == null:
					continue
				var d := start.distance_to(q)
				if d < nearest:
					best = segment
					point = q
					nearest = d
	if not best:
		return {}
	var p: Sketch.OnePath = best[2]
	if nearest < 0.05 or p.style not in ["wall","estwall"]:
		return {"blocked":true}
	for k in [0,-1]:
		if point.distance_to(p.points[k]) <= _SNAP:
			return {"wall":p,"point":p.points[k],"end":p.start if k==0 else p.finish}
	var hit := Topology._split_hit(p,point,0.05)
	if hit:
		hit.wall = p
		hit.order = best[3]+best[0].distance_to(point)/maxf(best[0].distance_to(best[1]),0.00001)
	return hit

func _edit(doc: Sketch) -> Topology:
	var edit := Topology.new()
	var cuts := {}
	for hit in _hits:
		if not hit.has("end"):
			cuts.get_or_add(hit.wall,[]).append(hit)
	var next := doc._reserve_nodes(_hits.size()) if _hits else 0
	# Rebuild each wall once even if several stations touch the same span.
	for wall in cuts:
		var points: Array = cuts[wall]
		points.sort_custom(func(a,b):return a.order<b.order)
		var start: int = wall.start
		var cursor := 1
		var previous: Vector2 = wall.points[0]
		for hit in points:
			if previous.distance_to(hit.point)<0.05:
				hit.end = start
				hit.point = previous
				continue
			var part := Topology._copy(doc,wall)
			part.start = start
			part.finish = next
			part.points = PackedVector2Array([previous])
			part.points.append_array(wall.points.slice(cursor,hit.left))
			part.points.append(hit.point)
			if start == wall.start:
				edit._replace(doc,wall._index,part)
			else:
				edit._added.append(part)
			edit._node(next,hit.point,doc.heights.get(wall.start))
			hit.end = next
			start = next
			next += 1
			cursor = hit.right
			previous = hit.point
		var last := Topology._copy(doc,wall)
		last.start = start
		last.points = wall.points.slice(cursor)
		last.points.insert(0,previous)
		edit._added.append(last)
	for hit in _hits:
		var tie := doc._new_path()
		tie.style = "connective"
		tie.start = hit.station
		tie.finish = hit.end
		tie.points = PackedVector2Array([doc.positions[tie.start],hit.point])
		tie._subsets = hit.wall._subsets.duplicate()
		edit._result.append(doc.paths.size()+edit._added.size())
		edit._added.append(tie)
	_rocks._attach(doc, edit)
	return edit
