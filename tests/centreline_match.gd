extends SceneTree

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const CentrelineMatch = preload("../addons/tunnelx/geometry/centreline_match.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")


func _leg(doc, a, b, tail, head):
	var p: Sketch.OnePath = doc._new_path()
	p.start = a
	p.finish = b
	p.tail = tail
	p.head = head
	p.style = "centreline"
	doc.positions.get_or_add(a, Vector2(a, 0))
	doc.positions.get_or_add(b, Vector2(b, 0))
	p.points = PackedVector2Array([doc.positions[a], doc.positions[b]])
	doc._append_path(p)
	return p


func _initialize():
	var base := Sketch.new()
	var detail := Sketch.new()
	_leg(base, 0, 1, "x", "y").style = "wall"
	_leg(base, 1, 2, "1623.cave.a", "1623.cave.b")
	_leg(base, 2, 3, "1623.cave.b", "1623.cave.c")
	_leg(base, 3, 4, "1623.cave.c", "1623.cave.d")
	_leg(base, 4, 5, "1623.cave.d", "1623.cave.anonymous_station_1")
	_leg(detail, 14, 13, "other.d", "other.c")
	_leg(detail, 13, 12, "other.c", "cave.b")
	_leg(detail, 12, 11, "cave^b", "cave|a")
	_leg(detail, 14, 15, "1623.cave.d", "1623.cave.anonymous_station_1")
	_leg(detail, 11, 12, "cave.a", "cave.b")._elevation_centreline = true
	assert(CentrelineMatch.match_paths(base, detail) == {2: 1, 1: 2, 0: 3})
	assert(CentrelineMatch.match_nodes(base, detail) == {11: 1, 12: 2, 13: 3, 14: 4})
	assert(base.paths.size() == 5 and detail.paths[0].head == "other.c")
	# A second plausible continuation must not depend on iteration order.
	_leg(base, 2, 6, "1623.cave.b", "1623.cave.f")
	base.positions[6] = Vector2(3, 0)
	assert(CentrelineMatch.match_paths(base, detail) == {2: 1})
	_leg(base, 7, 8, "1624.cave.a", "1624.cave.b")
	assert(CentrelineMatch.match_paths(base, detail).is_empty())
	assert(CentrelineMatch.match_nodes(base, detail).is_empty())
	detail.paths[2].head = "1623.cave.a"
	detail.paths[2].tail = "1623.cave.b"
	assert(CentrelineMatch.match_paths(base, detail) == {2: 1})
	_leg(base, 2, 1, "1623.cave.b", "1623.cave.a")
	assert(CentrelineMatch.match_paths(base, detail).is_empty())
	assert(CentrelineMatch.match_nodes(base, detail).is_empty())

	# Equated detail endpoints must agree on a single base junction.
	base = Sketch.new()
	detail = Sketch.new()
	_leg(base, 0, 1, "a", "b")
	_leg(base, 2, 3, "c", "d")
	_leg(detail, 0, 1, "a", "b")
	_leg(detail, 1, 3, "c", "d")
	assert(CentrelineMatch.match_paths(base, detail).is_empty())
	assert(CentrelineMatch.match_nodes(base, detail).is_empty())
	# Repeated detail shots must not claim a single base shot twice.
	detail = Sketch.new()
	_leg(detail, 0, 1, "a", "b")
	_leg(detail, 1, 0, "b", "a")
	assert(CentrelineMatch.match_paths(base, detail).is_empty())
	assert(CentrelineMatch.match_nodes(base, detail).is_empty())

	var files := OS.get_cmdline_user_args()
	if files:
		base = Reader.new().read(files[0])
		assert(base)
		var covered := {}
		for path in files.slice(1):
			detail = Reader.new().read(path)
			assert(detail)
			var matches := CentrelineMatch.match_paths(base, detail)
			var seen := {}
			for i in matches:
				assert(not seen.has(matches[i]))
				seen[matches[i]] = true
				covered[matches[i]] = true
			print(path.get_file(), ": ", matches.size(), " matches, union ", covered.size())
			assert(matches.size() > 0)
	print("Centreline correspondence passed")
	quit()
