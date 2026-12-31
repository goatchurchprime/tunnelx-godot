extends RefCounted

const Areas = preload("../geometry/areas.gd")
const Sketch = preload("../document/sketch.gd")

# Tessellate the even-odd path in horizontal bands. An edge spans [low, high).
# Opposite traversals of a bridge cancel in pairs, leaving inner rings open.
static func _triangles(points: PackedVector2Array, heights := {}) -> PackedVector2Array:
	var events := {}
	for i in points.size():
		var a := points[i - 1]
		var b := points[i]
		if a.y == b.y:
			continue
		if a.y > b.y:
			var swap := a
			a = b
			b = swap
		if not events.has(a.y):
			events[a.y] = []
		if not events.has(b.y):
			events[b.y] = []
		events[a.y].append([a, b])
	var levels := events.keys()
	levels.sort()
	var active := []
	var result := PackedVector2Array()
	for i in range(1, levels.size()):
		var y0: float = levels[i - 1]
		var y1: float = levels[i]
		for j in range(active.size() - 1, -1, -1):
			if active[j][1].y <= y0:
				active.remove_at(j)
		active.append_array(events[y0])
		var spans := []
		for edge in active:
			var a: Vector2 = edge[0]
			var b: Vector2 = edge[1]
			var slope := (b.x - a.x) / (b.y - a.y)
			var x0 := a.x + (y0 - a.y) * slope
			var x1 := b.x if y1 == b.y else a.x + (y1 - a.y) * slope
			spans.append([x0, x1])
			# For sloping surfaces the sweep already knows which segment
			# intersects this row. Only new self-intersections need a search.
			if heights:
				heights.get_or_add(Vector2(x1, y1), lerpf(heights[a], heights[b], inverse_lerp(a.y, b.y, y1)))
		_band(result, spans, y0, y1)
	return result

# A self-intersection changes the left-to-right ordering inside a band.
# Subdivide there before pairing adjacent intersections into filled spans.
static func _band(out: PackedVector2Array, spans: Array, y0: float, y1: float) -> void:
	spans.sort_custom(func(a, b): return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
	var cuts := [0.0, 1.0]
	for i in spans.size():
		var a: Array = spans[i]
		for j in range(i + 1, spans.size()):
			var b: Array = spans[j]
			if a[1] > b[1]:
				var gap: float = b[0] - a[0]
				cuts.append(gap / (gap + (a[1] - b[1])))
	if cuts.size() > 2:
		cuts.sort()
	for k in range(1, cuts.size()):
		var start: float = cuts[k - 1]
		var end: float = cuts[k]
		if start == end:
			continue
		if cuts.size() > 2:
			var mid := (start + end) / 2
			spans.sort_custom(func(a, b): return lerpf(a[0], a[1], mid) < lerpf(b[0], b[1], mid))
		var top := lerpf(y0, y1, start)
		var bottom := lerpf(y0, y1, end)
		for i in range(0, spans.size(), 2):
			var l: Array = spans[i]
			var r: Array = spans[i + 1]
			var a := Vector2(lerpf(l[0], l[1], start), top)
			var b := Vector2(lerpf(r[0], r[1], start), top)
			var c := Vector2(lerpf(l[0], l[1], end), bottom)
			var d := Vector2(lerpf(r[0], r[1], end), bottom)
			if a != b:
				out.append(a)
				out.append(b)
				out.append(c)
			if c != d:
				out.append(c)
				out.append(b)
				out.append(d)

# The standard planecolours group in TunnelX symbols/fontcolours.xml.
const _SUBSETS := {
	"red": "e53344", "orange": "ff9900", "yellow": "bbde00", "cyan": "50ffff",
	"green": "29cf3d", "blue": "5555ff", "purple": "a900e5", "magenta": "ff00ff",
	"green2": "19ff2d", "blue2": "0033ff", "purple2": "a900e5", "red2": "e50033",
	"yellow2": "ccff00", "strongrey": "808080", "brightgrey": "ffffff",
}

static func _subset_colour(names: PackedStringArray) -> Color:
	for i in range(names.size() - 1, -1, -1):
		if _SUBSETS.has(names[i]):
			return Color(_SUBSETS[names[i]] + "88")
	return Color(0.8, 0.9, 0.9, 0.4)

# GraphicsAbstraction.revangle distributes successive areas across half a turn.
static func _stripe_normal(index: int) -> Vector2:
	var angle := 0.12345
	var step := PI / 2
	while index:
		if index & 1:
			angle += step
		index >>= 1
		step *= 0.5
	return Vector2(sin(angle), -cos(angle))

# A bridge to an inner ring visits a vertex twice. Keep the even-odd
# sweep for these outlines and for polygons the ear clipper cannot handle.
static func _simple_indices(points: PackedVector2Array) -> PackedInt32Array:
	var seen := {}
	for p in points:
		if seen.has(p):
			return PackedInt32Array()
		seen[p] = true
	if points.size() < 3:
		return PackedInt32Array()
	var indices := Geometry2D.triangulate_polygon(points)
	if indices and _crosses(points):
		return PackedInt32Array()
	return indices

# Ear clipping can succeed on a self-intersection (including on Fishface).
# Sweep the edge bounds, testing only non-neighbours that overlap in both axes.
static func _crosses(points: PackedVector2Array) -> bool:
	var bounds: Array[Rect2] = []
	var order: Array[Vector2] = []
	for i in points.size():
		bounds.append(Rect2(points[i - 1], points[i] - points[i - 1]).abs())
		order.append(Vector2(bounds[i].position.x, i))
	order.sort()
	for k in order.size():
		var i := int(order[k].y)
		var a := points[i - 1]
		var b := points[i]
		var box := bounds[i]
		for l in range(k + 1, order.size()):
			var j := int(order[l].y)
			if bounds[j].position.x > box.end.x:
				break
			if absi(j - i) == 1 or absi(j - i) == points.size() - 1 or not box.intersects(bounds[j], true):
				continue
			var c := points[j - 1]
			var d := points[j]
			if (b - a).cross(c - a) * (b - a).cross(d - a) <= 0 and (d - c).cross(a - c) * (d - c).cross(b - c) <= 0:
				return true
	return false

static func _plan_triangles(points: PackedVector2Array) -> PackedVector2Array:
	var indices := _simple_indices(points)
	if indices.is_empty():
		return _triangles(points)
	var result := PackedVector2Array()
	result.resize(indices.size())
	for i in indices.size():
		result[i] = points[indices[i]]
	return result

class _PlanFill:
	var points: PackedVector2Array
	var height: float
	var triangles: PackedVector2Array
	var vertices := PackedVector3Array()

	func _init(face: Sketch.OneArea, paths: Array, tolerance: float) -> void:
		points = face.points if tolerance == Sketch.OnePath._FLATNESS else Areas._outline(paths, face.boundary, tolerance)
		height = face.z

	func _build(tris: PackedVector2Array) -> void:
		triangles = tris
		vertices.resize(triangles.size())
		for i in triangles.size():
			var point := triangles[i]
			vertices[i] = Vector3(point.x, height, point.y) * 0.1

	func _install(face: Sketch.OneArea, tolerance: float) -> void:
		face._plan_points = points
		face.triangles = triangles
		face._vertices = vertices
		face._plan_tolerance = tolerance

static func _prepare_at(i: int, jobs: Array[_PlanFill]) -> void:
	jobs[i]._build(_plan_triangles(jobs[i].points))

# Keep the live faces on the main thread. While the worker pool processes
# the snapshots, the editor can lay out labels, symbols and node markers.
class _PendingFills:
	var targets: Array[Sketch.OneArea] = []
	var jobs: Array[_PlanFill] = []
	var task := -1
	var tolerance: float

	func _finish(budget = null) -> void:
		if task != -1:
			if budget:
				budget._group = task
				await budget._wait(task, true)
				if budget._dirty or budget._cancelled:
					return
			else:
				WorkerThreadPool.wait_for_group_task_completion(task)
			for i in jobs.size():
				jobs[i]._install(targets[i], tolerance)

static func _prepare_plan(faces: Array, paths: Array, tolerance: float, budget = null) -> _PendingFills:
	var work := _PendingFills.new()
	work.tolerance = tolerance
	if faces.size() >= 16:
		for face in faces:
			if budget and Time.get_ticks_usec() >= budget._deadline:
				if not await budget._next_frame():
					return work
			if face._visible and face._plan_tolerance != tolerance:
				work.targets.append(face)
				work.jobs.append(_PlanFill.new(face, paths, tolerance))
	if work.jobs:
		work.task = WorkerThreadPool.add_group_task(_prepare_at.bind(work.jobs), work.jobs.size(), mini(4, work.jobs.size()))
	return work

static func _mesh(faces: Array, detail := false, paths := [], tolerance := Sketch.OnePath._FLATNESS) -> ArrayMesh:
	return _build_fill(faces, paths, tolerance, detail, false)

static func _build_fill(faces: Array, paths: Array, tolerance: float, detail: bool, striped: bool) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	var depths := PackedVector2Array()
	var effects := PackedVector2Array()
	var ranges := PackedVector2Array()
	for index in faces.size():
		var face: Sketch.OneArea = faces[index]
		if not face._visible or (detail and face.effect != 0):
			continue
		var fraction := inverse_lerp(faces.front().z, faces.back().z, face.z) if faces.front().z != faces.back().z else 0.0
		var colour: Color = face._colour if face._colour != null else _subset_colour(face.subsets)
		# Keep depth ordering independent of the display ramp. The two
		# ranges [0,1] and [2,3] distinguish alternating stripe colours.
		var ramp: float = (face._fraction if face._fraction != null else fraction) + (2.0 * (index % 2) if striped else 0.0)
		if face._plan_tolerance != tolerance:
			var job := _PlanFill.new(face, paths, tolerance)
			job._build(_plan_triangles(job.points))
			job._install(face, tolerance)
		# Java paints a translucent mask immediately before each quality fill.
		# Use the area rank for depth so even equal-height crossings are ordered.
		var depth := (index + 1.0) / (faces.size() + 1.0) if detail else fraction
		var mask: Color = face._mask_colour
		var tint := PackedColorArray()
		var uv := PackedVector2Array()
		tint.resize(face._vertices.size())
		uv.resize(face._vertices.size())
		uv.fill(Vector2(depth, ramp))
		var limits := PackedVector2Array()
		limits.resize(face._vertices.size())
		limits.fill(face._z_span * 0.1)
		ranges.append_array(limits)
		if detail and mask.a:
			ranges.append_array(limits)
			vertices.append_array(face._vertices)
			tint.fill(mask)
			colours.append_array(tint)
			depths.append_array(uv)
			uv.fill(Vector2(0, -1))
			effects.append_array(uv)
			uv.fill(Vector2(depth, ramp))
		vertices.append_array(face._vertices)
		tint.fill(colour)
		colours.append_array(tint)
		depths.append_array(uv)
		# The preview owns all stripe coordinates. Neither the ordinary
		# area meshes nor OneArea retain a copy after the preview ends.
		if striped:
			var normal := _stripe_normal(index)
			var centre: Vector2 = (face.bounds.position.floor() + face.bounds.end.ceil()) * 0.5
			for point in face.triangles:
				effects.append(Vector2(normal.dot(point - centre), face.effect))
		else:
			uv.fill(Vector2(0, face.effect))
			effects.append_array(uv)
	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = depths
	arrays[Mesh.ARRAY_TEX_UV2] = effects
	arrays[Mesh.ARRAY_CUSTOM0] = ranges.to_byte_array().to_float32_array()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh

# World-space fill in sketch-local metres. Keep the plan mesh and its cached
# paint order independent of this geometry.
static func sloping_mesh(doc: Sketch, faces: Array) -> ArrayMesh:
	return _surface_mesh(doc, faces, NAN)

static func _surface_mesh(doc: Sketch, faces: Array, fallback_z: float) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	for face in faces:
		if not face._visible or face.effect != 0:
			continue
		var contour := _contour(doc, face.boundary)
		if contour.is_empty() and is_finite(fallback_z):
			for point in face.points:
				contour.append(Vector3(point.x, fallback_z, point.y))
		if contour.size() < 3:
			continue
		var colour: Color = face._colour if face._colour != null else _subset_colour(face.subsets)
		var start := vertices.size()
		_append_surface(vertices, contour)
		for i in range(start, vertices.size()):
			vertices[i] *= 0.1
			colours.append(colour)
	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Compute in the stroke's original direction, including on reversed walks,
# so a shared edge has the same rounding and arc-length parameter both ways.
static func _contour(doc: Sketch, boundary: Array) -> PackedVector3Array:
	return _contour_levels(doc, boundary, {})

static func _contour_levels(doc: Sketch, boundary: Array, banks: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for step in boundary:
		var path := doc.paths[absi(step) - 1]
		if not doc.heights.has(path.start) or not doc.heights.has(path.finish):
			return PackedVector3Array()
		var points := path._curve()
		var lengths := PackedFloat64Array([0.0])
		for i in range(1, points.size()):
			lengths.append(lengths[i - 1] + points[i].distance_to(points[i - 1]))
		var a: float = doc.heights[path.start]
		var b: float = doc.heights[path.finish]
		if banks.has(step):
			a = banks[step].x
			b = banks[step].y
		for k in points.size() - 1:
			var i := k if step > 0 else points.size() - 1 - k
			var h := lerpf(a, b, lengths[i] / lengths[-1]) if lengths[-1] else a
			out.append(Vector3(points[i].x, h, points[i].y))
	return out


static func _append_surface(out: PackedVector3Array, contour: PackedVector3Array) -> void:
	var points := PackedVector2Array()
	for p in contour:
		points.append(Vector2(p.x, p.z))
	var indices := _simple_indices(points)
	if indices:
		for i in indices:
			out.append(contour[i])
		return
	var heights := {}
	for i in points.size():
		heights[points[i]] = contour[i].y
	_append_bands(out, points, heights)


# A cut through a path takes its height from that segment. At a split or
# merge the opposite band must include the same intermediate corner(s)
# along its horizontal edge, otherwise the two surfaces open up in 3D.
static func _append_bands(out: PackedVector3Array, points: PackedVector2Array, heights: Dictionary) -> void:
	var rows := {}
	for p in points:
		rows.get_or_add(p.y, {})[p.x] = true
	for y in rows:
		var xs: Array = rows[y].keys()
		xs.sort()
		rows[y] = xs
	var tris := _triangles(points, heights)
	for p in tris:
		if heights.has(p):
			continue
		# The 2D tessellator emits float32 coordinates, so select the
		# closest intersection at the cut rather than testing collinearity.
		var best := INF
		for i in points.size():
			var a := points[i - 1]
			var b := points[i]
			if a.y == b.y or p.y < minf(a.y, b.y) or p.y > maxf(a.y, b.y):
				continue
			var t := inverse_lerp(a.y, b.y, p.y)
			var error := absf(lerpf(a.x, b.x, t) - p.x)
			if error < best:
				best = error
				heights[p] = lerpf(heights[a], heights[b], t)
	for i in range(0, tris.size(), 3):
		var first := tris[i].y == tris[i + 1].y
		var a := tris[i]
		var b := tris[i + 1 if first else i + 2]
		var apex := tris[i + 2 if first else i + 1]
		var top := Vector3(apex.x, heights[apex], apex.y)
		var previous := Vector3(a.x, heights[a], a.y)
		for x in rows.get(a.y, []):
			if x > a.x and x < b.x:
				var next := Vector3(x, heights[Vector2(x, a.y)], a.y)
				out.append(previous if first else next)
				out.append(next if first else previous)
				out.append(top)
				previous = next
		var end := Vector3(b.x, heights[b], b.y)
		out.append(previous if first else end)
		out.append(end if first else previous)
		out.append(top)
