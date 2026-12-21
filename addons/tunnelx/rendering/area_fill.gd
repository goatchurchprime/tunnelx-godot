extends RefCounted

# Tessellate the even-odd path in horizontal bands. An edge spans [low, high).
# Opposite traversals of a bridge cancel in pairs, leaving inner rings open.
static func _triangles(points: PackedVector2Array) -> PackedVector2Array:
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

static func _mesh(faces: Array, detail := false) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	var depths := PackedVector2Array()
	var stripes := PackedVector2Array()
	for index in faces.size():
		var face: Dictionary = faces[index]
		if not face.get("_visible", true) or (detail and face.effect != 0):
			continue
		var fraction := inverse_lerp(faces.front().z, faces.back().z, face.z) if faces.front().z != faces.back().z else 0.0
		var colour: Color = face._colour if face.has("_colour") else _subset_colour(face.subsets)
		# Keep depth ordering independent of the display ramp. The two
		# ranges [0,1] and [2,3] distinguish alternating stripe colours.
		var ramp: float = face.get("_fraction", fraction) + 2.0 * (index % 2)
		var normal := _stripe_normal(index)
		var centre: Vector2 = (face.bounds.position.floor() + face.bounds.end.ceil()) * 0.5
		if not face.has("triangles"):
			face.triangles = _triangles(face.points)
		# Java paints a translucent mask immediately before each quality fill.
		# Use the area rank for depth so even equal-height crossings are ordered.
		var depth := (index + 1.0) / (faces.size() + 1.0) if detail else fraction
		var mask: Color = face.get("_mask_colour", Color.TRANSPARENT)
		for undercoat in [true, false]:
			if undercoat and (not detail or not mask.a):
				continue
			for point in face.triangles:
				vertices.append(Vector3(point.x, face.z, point.y) * 0.1)
				colours.append(mask if undercoat else colour)
				depths.append(Vector2(depth, ramp))
				stripes.append(Vector2(normal.dot(point - centre), -1 if undercoat else face.effect))
	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = depths
	arrays[Mesh.ARRAY_TEX_UV2] = stripes
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
