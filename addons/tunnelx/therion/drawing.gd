extends RefCounted

const Sketch = preload("../document/sketch.gd")
const _SYMBOLS := {"gradient":"slope", "air-draught":"breeze_a", "water-flow":"stream",
	"clay":"mud", "sand":"sand", "debris":"pebbles"}
var _key := ""
var _lines := []
var _points := []
var _ids := {}
var _doc := Sketch.new()
var _ready_plan := false
var _stations := {}
var _walls := {}
var _ends := {}
var _rock_corners := {}
var _fit := Transform2D.IDENTITY

static func _opt(w: Array, key: String, fallback := "") -> String:
	var i := w.find(key)
	return w[i+1] if i >= 0 and i+1 < w.size() else fallback

static func _xy(w: Array, i: int) -> Vector2:
	return Vector2(float(w[i]), -float(w[i+1]))

func _node(v: Vector2) -> int:
	var id := _doc.positions.size()
	_doc.positions[id] = v
	return id

func _path(a: int, b: int, style: String):
	var p := _doc._new_path()
	p.start = a
	p.finish = b
	p.style = style
	p.points = PackedVector2Array([_doc.positions[a],_doc.positions[b]])
	p._subsets.append(_key.get_file())
	_doc._append_path(p)
	return p

func _build(project) -> bool:
	var master: Sketch = project._master
	_doc.offset = master.offset.duplicate()
	var controls := {}
	for w in _points:
		if w[3] == "station":
			var name := _opt(w,"-name")
			var id: int = project._station(_key.get_base_dir(),name)
			if id < 0:
				project._warnings.append(_key+": missing station "+name)
			else:
				controls[id] = _xy(w,1)
	if controls.size() < 2:
		return false
	# One similarity per scrap. Keep the drawn deviations for DownSketch.
	var a := Vector2.ZERO
	var b := Vector2.ZERO
	for id in controls:
		a += controls[id]
		b += master.positions[id]
	a /= controls.size()
	b /= controls.size()
	var axis := Vector2.ZERO
	var total := 0.0
	for id in controls:
		var x: Vector2 = controls[id]-a
		var y: Vector2 = master.positions[id]-b
		axis += Vector2(x.dot(y),x.cross(y))
		total += x.length_squared()
	if total == 0 or axis.is_zero_approx():
		return false
	axis /= total
	_fit = Transform2D(axis,-axis.orthogonal(),Vector2.ZERO)
	_fit.origin = b-_fit*a
	for id in controls:
		controls[id] = _fit*controls[id]
	_network(project,controls)
	# Therion often ends a rock edge on an interior corner of a border.
	# Give the coincident vertices one node before finding connected rocks.
	for line in _lines:
		if line[0][1] not in ["rock-edge", "rock-border"]:
			continue
		var used := {}
		for i in range(1,line.size()):
			var corner := _fit * _xy(line[i],line[i].size()-2)
			used[corner] = true
		for corner in used:
			_rock_corners[corner] = _rock_corners.get(corner,0)+1
	for line in _lines:
		_stroke(line)
	for w in _points:
		if w[3] != "station":
			_annotation(w)
	_doc._finish_edit()
	_ready_plan = true
	return true

# Grow a connected subgraph along actual survey shots. Missing intermediate
# stations inherit interpolated offsets from the two drawn controls.
func _network(project, controls: Dictionary) -> void:
	var master: Sketch = project._master
	var todo := controls.duplicate()
	var positions := {}
	var legs := {}
	while todo:
		var queue := positions.keys()
		var prev := {}
		var found := -1
		var i := 0
		while i < queue.size() and found < 0:
			var u: int = queue[i]
			i += 1
			for leg in project._links[u]:
				var v: int = leg.finish if leg.start == u else leg.start
				if positions.has(v) or prev.has(v):
					continue
				prev[v] = [u,leg]
				if todo.has(v):
					found = v
					break
				queue.append(v)
		if found < 0:
			found = todo.keys()[0]
			if positions:
				project._warnings.append(_key+": disconnected controls")
		else:
			var chain := []
			var distance := 0.0
			var k := found
			while prev.has(k):
				var step: Array = prev[k]
				legs[step[1]] = true
				distance += master.positions[k].distance_to(master.positions[step[0]])
				k = step[0]
				chain.append([k,distance])
			var start: Vector2 = todo[found]-master.positions[found]
			var end: Vector2 = positions[k]-master.positions[k]
			for item in chain:
				if item[0] != k:
					positions[item[0]] = master.positions[item[0]]+start.lerp(end,item[1]/maxf(distance,0.001))
		positions[found] = todo[found]
		todo.erase(found)
	for id in positions:
		var node := _node(positions[id])
		_stations[id] = node
		_doc.surveyed[node] = master.surveyed[id]
		_doc.heights[node] = master.surveyed[id]
		for leg in project._links[id]:
			if controls.has(leg.start) and controls.has(leg.finish):
				legs[leg] = true
	for leg in legs:
		var p = _path(_stations[leg.start],_stations[leg.finish],"centreline")
		p.tail = leg.tail
		p.head = leg.head

func _stroke(line: Array) -> void:
	var w: Array = line[0]
	var style: String = {"wall":"wall","pit":"pitchbound","ceiling-step":"ceilingbound",
		"border":"invisible","floor-step":"pitchbound"}.get(w[1],"detail")
	if style == "wall":
		match _opt(w,"-subtype"):
			"invisible": style = "invisible"
			"presumed","unsurveyed": style = "estwall"
	var pts := PackedVector2Array()
	for j in range(1,line.size()):
		var row: Array = line[j]
		var target := _fit*_xy(row,row.size()-2)
		if row.size() == 6 and pts:
			var a := pts[-1]
			var b := _fit*_xy(row,0)
			var c := _fit*_xy(row,2)
			var bend := maxf((a-2*b+c).length(),(b-2*c+target).length())
			var count := clampi(ceili(sqrt(3.75*bend)),3,256)
			for i in range(1,count):
				pts.append(a.bezier_interpolate(b,c,target,float(i)/count))
		if not pts or pts[-1] != target:
			pts.append(target)
	if pts.size() < 2:
		return
	if _opt(w,"-close") == "on" and pts[-1] != pts[0]:
		pts.append(pts[0])
	if _opt(w,"-reverse") == "on":
		pts.reverse()
	if w[1] in ["rock-border","rock-edge"]:
		var first := 0
		for i in range(1,pts.size()):
			if i == pts.size()-1 or _rock_corners.get(pts[i],0)>1:
				var rock = _part(pts.slice(first,i+1),"detail",w)
				rock._subsets.append("Therion-boulders")
				first = i
	else:
		_part(pts,style,w)

func _part(pts: PackedVector2Array, style: String, w: Array):
	for point in [pts[0],pts[-1]]:
		if not _ends.has(point):
			_ends[point] = _node(point)
		if style in ["wall","estwall"]:
			var id: int = _ends[point]
			_walls[id] = _walls.get(id,0)+1
	var p = _path(_ends[pts[0]],_ends[pts[-1]],style)
	p.points = pts
	if w.has("-id"):
		_ids[_opt(w,"-id")] = p
	return p

func _label(a: int, b: int, text: String, arrow: bool, style := "default") -> void:
	var p = _path(a,b,"connective")
	p._label = {"style":style,"text":text,"x":0.0,"y":0.0,"arrow":arrow,"box":false}
	p._subsets.append("Therion-neighbours" if arrow else "Therion-labels")

func _annotation(w: Array) -> void:
	var point := _fit*_xy(w,1)
	var near := -1
	var best := INF
	for node in _stations.values():
		var d := point.distance_squared_to(_doc.positions[node])
		if d < best:
			near = node
			best = d
	var id := _node(point)
	if _SYMBOLS.has(w[3]):
		var angle := deg_to_rad(float(_opt(w,"-orientation","0")))+_fit.get_rotation()
		var tail := _node(point-Vector2.UP.rotated(angle)*5)
		var p = _path(tail,id,"connective")
		p._symbols.append(_SYMBOLS[w[3]])
		p._subsets.append("Therion-symbols")
		if best > 0:
			_path(near,id,"connective")
	else:
		var text := _opt(w,"-text",w[3]).replace("<br>","\n").replace("<centre>","").replace("<center>","")
		var style: String = {"xl":"area","l":"passage","s":"note","xs":"note"}.get(_opt(w,"-scale"),"default")
		_label(id,near,text,false,style)

func _neighbour(other, here, there) -> void:
	var nearest := INF
	var exit := -1
	var toward := Vector2.ZERO
	for a in ([here] if here != null else _walls.keys()):
		if here == null and _walls[a] != 1:
			continue
		for b in ([there] if there != null else other._walls.keys()):
			if there == null and other._walls[b] != 1:
				continue
			var delta: Vector2 = other._doc.positions[b]-_doc.positions[a]
			if delta.length() < nearest:
				nearest = delta.length()
				exit = a
				toward = delta.normalized()
	var uncertain := exit < 0 or nearest > 50 or here == null
	if exit < 0:
		exit = _stations.values()[0]
	if toward.is_zero_approx():
		toward = Vector2.UP
	var start := _node(_doc.positions[exit]-toward*20)
	_label(start,exit,("To? " if uncertain else "To ")+other._key.get_file(),true)
	_doc._finish_edit()

# Copy only a registered background, never the other drawing's geometry.
func _reference(folder: String) -> bool:
	var file := folder.path_join(_key.get_file()+".xml")
	if not FileAccess.file_exists(file):
		return false
	var source = preload("../xml/reader.gd").new().read(file)
	if not source:
		return false
	for p in source.paths:
		var scan := preload("../editing/scan.gd").new()
		if not scan._read(source,p):
			continue
		var filename := scan._resolve(folder)
		if not filename or not scan._read(_doc,p):
			continue
		var anchor: int = _stations.values()[0]
		for station in _stations.values():
			if scan._origin.distance_to(_doc.positions[station]) < scan._origin.distance_to(_doc.positions[anchor]):
				anchor = station
		var id := _node(scan._origin)
		var frame = _path(id,id,"connective")
		frame._area_signal = "frame"
		frame.points = scan._corners()
		_path(id,anchor,"connective")
		var name := filename.xml_escape(true).replace(" ","&space;")
		frame._frame_xml = scan._write(_doc,'<sketchframe sfsketch="%s"></sketchframe>' % name)
		_doc._finish_edit()
		return true
	return false
