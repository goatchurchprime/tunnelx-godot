extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Downsketch = preload("../addons/tunnelx/editing/downsketch.gd")
const Scan = preload("../addons/tunnelx/editing/scan.gd")
const Match = preload("../addons/tunnelx/geometry/centreline_match.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var drawings := OS.get_environment("HOME").path_join("data/cuccexpo/drawings")
	var detail := Reader.new().read(drawings.path_join("290/fishfacerazor3.xml"))
	var base := Reader.new().read(drawings.path_join("1623-sketch.xml"))
	var op := Downsketch.new()
	assert(op._match(base, detail))
	op._nodes = Match.match_nodes(base, detail)
	var mapped := op._nodes.duplicate()
	var frames := {}
	var counts := [0,0,0]
	var linked := 0
	var legs := 0
	var max_scale := 0.0
	var min_scale := INF
	for p in detail.paths:
		var scan := Scan.new()
		if not scan._read(detail, p):
			continue
		var anchors := Scan._anchors(detail, p)
		var pair := op._scan_stations(scan, p)
		frames[p] = pair
		counts[pair.size()] += 1
		if anchors:
			linked += 1
			legs += scan._coverage(detail, p, anchors, false).legs.size()
		if pair:
			var scale := op._registration(pair).x.length()
			max_scale = maxf(scale, max_scale)
			min_scale = minf(scale, min_scale)
	print("Matched ", op._matches.size(), " legs. Linked ", linked, " frames. Covered legs including repeats ", legs, " fallback/one/two ", counts, " scale ", min_scale, " to ", max_scale)
	var start := Time.get_ticks_msec()
	var edit := await op._import(true, true, false)
	print("Import ms ", Time.get_ticks_msec()-start, " added ", edit._added.size())
	var worst := 0.0
	var index := 0
	for p in detail.paths:
		if p.style == "centreline" or (p.style == "connective" and p._label.get("style") == "survey"):
			continue
		var moved = edit._added[index]
		index += 1
		for node in [moved.start, moved.finish]:
			var point = base.positions[node] if base.positions.has(node) else edit._new_nodes[node][0]
			assert(point == moved.points[0 if node == moved.start else -1])
		if not frames.has(p) or not frames[p]:
			continue
		var old := Scan.new()
		var new_scan := Scan.new()
		assert(old._read(detail, p) and new_scan._read(base, moved))
		for node in frames[p]:
			var before := old._uv(detail.positions[node])
			var after := new_scan._uv(base.positions[mapped[node]])
			worst = maxf(worst, ((after-before)*old._pixels).length())
		for i in p.points.size():
			var delta := old._uv(p.points[i])-new_scan._uv(moved.points[i])
			worst = maxf(worst, (delta*old._pixels).length())
	print("Worst station or trim drift in pixels ", worst)
	assert(worst < 0.1 and counts[2] > 0 and linked == 50 and frames.size() == 96)
	quit()
