extends RefCounted

const _Sketch = preload("../document/sketch.gd")
const _LIMIT := 1800
const _CELL := 8.0
const _MAX_CELLS := 131072

var _bins := {}
var _dependencies := {}

var _attempts := 0
var _placed := 0
var _limited := 0

# At a wall node the angle of each Connective determines its area. Only
# continue through a junction if all its paths are Connectives or survey legs.
static func _components(doc: _Sketch, faces: Array) -> Array:
	var blocked := {}
	var links := {}
	var roots := {}
	for i in faces.size():
		for edge in faces[i].roots:
			roots.get_or_add(absi(edge) - 1, []).append(i)
	for id in doc.paths.size():
		var path := doc.paths[id]
		if path.style == "centreline":
			continue
		for node in [path.start, path.finish]:
			if path.style != "connective":
				blocked[node] = true
			elif path._area_signal != "dropdown":
				links.get_or_add(node, []).append(id)
	var seen := {}
	var groups := []
	for id in doc.paths.size():
		var seed := doc.paths[id]
		if not seed._symbols or id in seen or seed.style != "connective" or seed._area_signal == "dropdown":
			continue
		var stack := [id]
		var ids := []
		var areas := {}
		var nodes := {}
		while stack:
			var current: int = stack.pop_back()
			if current in seen:
				continue
			seen[current] = true
			var path := doc.paths[current]
			if path._symbols:
				ids.append(current)
			for index in roots.get(current, []):
				if faces[index].effect == 0:
					areas[index] = faces[index]
			for node in [path.start, path.finish]:
				nodes[node] = true
				if node not in blocked and node in links:
					stack.append_array(links[node])
					links.erase(node)
		groups.append({"ids": ids, "areas": areas, "nodes": nodes})
	return groups

# A batch contains components that share at least one face, transitively.
# Keep the same order and random stream whether updating one view or all.
static func _batches(groups: Array, view: Rect2, doc: _Sketch) -> Array:
	var by_face := {}
	for group in groups:
		for index in group.areas:
			by_face.get_or_add(index, []).append(group)
	var result := []
	var seen := {}
	for seed in groups:
		if seed.ids[0] in seen:
			continue
		var todo := [seed]
		var batch := []
		var visible := not view.has_area()
		while todo:
			var group: Dictionary = todo.pop_back()
			if group.ids[0] in seen:
				continue
			seen[group.ids[0]] = true
			batch.append(group)
			for id in group.ids:
				visible = visible or view.intersects(_bounds(doc.paths[id].points), true)
			for index in group.areas:
				visible = visible or view.intersects(group.areas[index].bounds)
				if index in by_face:
					todo.append_array(by_face[index])
					by_face.erase(index)
		if visible:
			result.append(batch)
	return result

static func _bounds(points: PackedVector2Array) -> Rect2:
	var box := Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	return box

# Rasterise directly in symbol-lattice coordinates. Each row is an even-odd
# scanline plus boundary cells so that edge tiles can be trimmed. This avoids
# testing the entire bounding box of a long diagonal passage.
static func _targets(areas: Dictionary, basis: Transform2D, pattern: bool) -> PackedVector2Array:
	var cells := {}
	var border := {}
	var inverse := basis.affine_inverse()
	for face in areas.values():
		var outline: PackedVector2Array = inverse * face.points
		var rows := {}
		for i in outline.size():
			var a := outline[i - 1]
			var b := outline[i]
			if a.y > b.y:
				var swap := a
				a = b
				b = swap
			var delta := b - a
			var steps := clampi(ceili(2 * maxf(absf(delta.x), absf(delta.y))), 1, _MAX_CELLS)
			for j in steps:
				var cell := Vector2i((a + delta * (float(j) / steps)).round())
				if pattern:
					border[cell] = true
				cells[cell] = true
				if cells.size() >= _MAX_CELLS:
					break
			if cells.size() >= _MAX_CELLS:
				break
			for y in range(ceili(a.y), mini(ceili(b.y), ceili(a.y) + _MAX_CELLS)):
				rows.get_or_add(y, []).append(a.x + (y - a.y) * delta.x / delta.y)
		if cells.size() >= _MAX_CELLS:
			break
		for y in rows:
			var cuts: Array = rows[y]
			cuts.sort()
			for i in range(1, cuts.size(), 2):
				for x in range(ceili(cuts[i - 1]), floori(cuts[i]) + 1):
					cells[Vector2i(x, y)] = true
					if cells.size() >= _MAX_CELLS:
						break
			if cells.size() >= _MAX_CELLS:
				break
	# A tiled sketch can have its axis at the edge of its footprint. Test
	# one neighbour ring to include tiles with their anchor outside the face.
	if pattern:
		for cell in border:
			for x in range(-1, 2):
				for y in range(-1, 2):
					cells[cell + Vector2i(x,y)] = true
			if cells.size() >= _MAX_CELLS:
				break
	var targets := PackedVector2Array()
	for cell in cells:
		targets.append(basis * Vector2(cell))
	return targets

# Subtract the union one face at a time. A bridge walked in both directions
# gives Clipper an even-odd hole in the same contour.
static func _inside(poly: PackedVector2Array, areas: Dictionary) -> bool:
	var outside := [poly]
	for face in areas.values():
		var remaining := []
		for fragment in outside:
			remaining.append_array(Geometry2D.clip_polygons(fragment, face.points))
		outside = remaining
		if not outside:
			return true
	return false

static func _touches(poly: PackedVector2Array, areas: Dictionary) -> bool:
	for face in areas.values():
		if Geometry2D.intersect_polygons(poly, face.points):
			return true
	return false

# Shared areas compete for space. Unrelated passages at the same XY do not.
func _accept(poly: PackedVector2Array, areas: Dictionary, mode: String) -> bool:
	if not poly:
		return true
	var box := _bounds(poly)
	var lo := Vector2i((box.position / _CELL).floor())
	var hi := Vector2i((box.end / _CELL).floor())
	var bins := []
	for index in areas:
		for x in range(lo.x, hi.x + 1):
			for y in range(lo.y, hi.y + 1):
				var key := Vector3i(x, y, index)
				bins.append(key)
				if mode == "allowed-outside":
					continue
				for other in _bins.get(key, []):
					if box.intersects(other.box) and Geometry2D.intersect_polygons(poly, other.poly):
						return false
	if mode == "no-overlap" and not _inside(poly, areas):
		return false
	if mode == "trim" and not _touches(poly, areas):
		return false
	var entry := {"poly": poly, "box": box}
	for key in bins:
		_bins.get_or_add(key, []).append(entry)
	return true

func _job(id: int, points: PackedVector2Array, areas: Dictionary, attrs: Dictionary, sketch: Dictionary, preview := false) -> Dictionary:
	var factor := float(attrs.get("picscale", "1"))
	var anchor: Vector2 = sketch.axis[-1] if factor > 0 else sketch.axis[0]
	var axis: Vector2 = anchor - (sketch.axis[0] if factor > 0 else sketch.axis[-1])
	var mode: String = attrs.get("scale", "alongaxis")
	var delta := points[-1] - points[-2]
	var size := absf(factor)
	if mode not in ["fixed", "andhalf"]:
		size = delta.length() / axis.length() if axis.length() else 0.0
	var step := axis * absf(factor)
	var position: String = attrs.get("position", "endpath")
	var count: String = attrs.get("multiplicity", "1")
	var pattern := position in ["lattice", "latticef"]
	var chain := position.begins_with("alongpath")
	var scatter := count == "fill" and not pattern and not chain
	var targets := PackedVector2Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([points[-1], attrs.name])
	if not preview and (pattern or scatter) and step.length() > 0.001:
		var phase := points[-1] if position == "lattice" and count != "fill" else Vector2.ZERO
		targets = _targets(areas, Transform2D(step, step.orthogonal(), phase), pattern)
		if scatter:
			for i in range(targets.size() - 1, 0, -1):
				var j := rng.randi_range(0, i)
				var swap := targets[i]
				targets[i] = targets[j]
				targets[j] = swap
	return {"id": id, "preview": preview, "points": points, "areas": areas, "attrs": attrs, "sketch": sketch,
		"axis": axis, "anchor": anchor, "size": size, "mode": mode, "position": position,
		"angle": attrs.get("orientation", "alongaxis"), "interaction": attrs.get("area-interaction", "no-overlap"),
		"step": step.length() * float(attrs.get("axisscale", "1")), "chain": chain,
		"pattern": pattern, "scatter": scatter, "targets": targets, "rng": rng,
		"left": -1 if count == "fill" else count.to_int(), "index": 0, "segment": 1, "start": 0.0}

static func _closest(points: PackedVector2Array, origin: Vector2, along: bool) -> Vector2:
	var best := INF
	var direction := Vector2.RIGHT
	for i in range(1, points.size()):
		var nearest := Geometry2D.get_closest_point_to_segment(origin, points[i-1], points[i])
		var distance := nearest.distance_squared_to(origin)
		if distance < best:
			best = distance
			direction = points[i] - points[i-1] if along else origin - nearest
	return direction.orthogonal()

func _next(job: Dictionary, output: Array) -> bool:
	var points: PackedVector2Array = job.points
	var rng: RandomNumberGenerator = job.rng
	var failures := 0
	while job.index < _LIMIT and job.left != 0 and job.size > 0:
		var i: int = job.index
		job.index += 1
		var origin := points[-1]
		var direction := points[-1] - points[-2]
		if job.chain:
			if job.step <= 0:
				return false
			var distance: float = i * job.step
			while job.segment < points.size():
				direction = points[job.segment] - points[job.segment - 1]
				if distance <= job.start + direction.length() and direction.length() > 0:
					break
				job.start += direction.length()
				job.segment += 1
			if job.segment >= points.size():
				return false
			origin = points[job.segment - 1] + direction.normalized() * (distance - job.start)
		elif job.preview:
			if i and job.position != "endpath":
				origin += Vector2.from_angle(rng.randf() * TAU) * job.step
		elif job.pattern or job.scatter:
			if not job.targets or (job.pattern and i >= job.targets.size()):
				return false
			origin = job.targets[i % job.targets.size()]
			if job.scatter:
				origin += Vector2(rng.randfn(), rng.randfn()) * job.step
		elif i:
			if job.position == "endpath":
				return false
			origin += Vector2(rng.randfn(), rng.randfn()) * job.step
		if job.angle in ["closestalongaxis", "closestfromaxis"]:
			direction = _closest(points, origin, job.angle == "closestalongaxis")
		var angle: float = 0.0 if job.angle == "fixed" else job.axis.angle_to(direction)
		if job.angle == "alongaxisperp":
			angle -= PI / 2
		elif job.angle == "random" and i:
			angle = rng.randf() * TAU
		elif job.angle == "nearaxis" and i:
			angle += rng.randfn(0.0, 0.1)
		var zoom: float = job.size * (rng.randf_range(0.5, 1.0) if job.mode == "andhalf" else 1.0)
		var transform := Transform2D(angle, origin).scaled_local(Vector2.ONE * zoom).translated_local(-job.anchor)
		var tries := 1
		var offset := Vector2.ZERO
		if job.position == "alongpath_random_pullback" and i:
			tries = 20
			offset = direction.normalized().orthogonal() * job.step * 0.1 * float(job.attrs.get("axisscaleperp", "1")) * (-1 if rng.randi() % 2 else 1)
		for k in tries:
			var candidate := transform.translated(offset * (float(k) / tries))
			_attempts += 1
			if job.preview or _accept(candidate * job.sketch.footprint, job.areas, job.interaction):
				output.append({"transform": candidate, "sketch": job.sketch,
					"filled": job.attrs.get("drawstyle", "") == "filled",
					"trim": job.areas if job.interaction == "trim" else {}})
				_placed += 1
				job.left -= 1
				return true
		failures += 1
		if failures >= 20 and not job.pattern and not job.chain:
			return false
	if job.index >= _LIMIT:
		_limited += 1
	return false

func _run(doc: _Sketch, faces: Array, styles, view: Rect2) -> Dictionary:
	var output := {}
	for batch in _batches(_components(doc, faces), view, doc):
		_bins.clear()
		_batch(batch, doc, styles, output)
		# Placements compete within a batch. Retire the whole batch if a
		# contributing face disappears or its Connective network changes.
		var dependencies := {"nodes": {}, "faces": {}}
		for group in batch:
			dependencies.nodes.merge(group.nodes)
			for face in group.areas.values():
				dependencies.faces[face.get_instance_id()] = true
			for index in group.ids:
				_dependencies[doc.paths[index]._path_id] = dependencies
	return output

func _batch(batch: Array, doc: _Sketch, styles, output: Dictionary) -> void:
	var fills := []
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for group in batch:
		for id in group.ids:
			var path := doc.paths[id]
			var rules: Dictionary = styles._rules(path)
			for key in path._symbols:
				for attrs in rules.get(key, {}).get("parts", []):
					var sketch: Dictionary = styles._sketch(attrs.name)
					if not sketch:
						continue
					var job := _job(id, path.points, group.areas, attrs, sketch)
					output.get_or_add(id, [])
					if job.chain or (not job.scatter and not job.pattern):
						while _next(job, output[id]):
							pass
					else:
						fills.append(job)
	# Interleave competing fill recipes so the first cannot occupy all space.
	while fills:
		var index := rng.randi_range(0, fills.size() - 1)
		var job: Dictionary = fills[index]
		if not _next(job, output[job.id]):
			fills[index] = fills.back()
			fills.pop_back()
