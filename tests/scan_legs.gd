extends "downsketch.gd"

const Scan = preload("../addons/tunnelx/editing/scan.gd")

func _run() -> void:
	var detail := Sketch.new()
	detail.positions = {0:Vector2.ZERO, 1:Vector2(1, 2), 2:Vector2(1, 8),
		3:Vector2(9, 8), 4:Vector2(11, 2), 5:Vector2(8, 2),
		6:Vector2(2, 3), 7:Vector2(3, 4)}
	var attached := _stroke(detail, 0, 1, "connective")
	var frame := _stroke(detail, 0, 0, "connective")
	frame._area_signal = "frame"
	frame._frame_xml = '<sketchframe sfsketch="test.jpg" sfscaledown="1" sfrotatedeg="0" sfxtrans="0" sfytrans="0" sfpixwidth="10" sfpixheight="10"></sketchframe>'
	frame.points = PackedVector2Array([Vector2.ZERO,Vector2(10,0),Vector2(10,10),Vector2(6,10),
		Vector2(6,5),Vector2(4,5),Vector2(4,10),Vector2(0,10),Vector2.ZERO])
	var first := _stroke(detail, 1, 2)
	var across := _stroke(detail, 2, 3)
	_stroke(detail, 1, 4)
	_stroke(detail, 4, 5)
	_stroke(detail, 6, 7)
	var bent := _stroke(detail, 1, 5)
	bent.points.insert(1,Vector2(4,-1))
	var scan := Scan.new()
	assert(scan._read(detail, frame))
	var anchors := Scan._anchors(detail, frame)
	assert(anchors == [1])
	assert(scan._coverage(detail, frame, anchors, false).legs == [first._index, across._index])
	assert(scan._coverage(detail, frame, anchors, true).legs == [first._index])
	var base := Sketch.new()
	base.positions = {1:Vector2(20, 0), 2:Vector2(8, 0), 3:Vector2(8,16)}
	_stroke(base, 1, 2)
	_stroke(base, 2, 3)
	var op := Downsketch.new()
	assert(op._match(base, detail))
	op._nodes = {1:1}
	var pair := op._scan_stations(scan, frame)
	assert(pair == [1] and op._registration(pair) * Vector2(1,2) == base.positions[1])
	# If the in-sheet stations have no matches, use the first exit.
	base.positions[4] = Vector2(20, 20)
	op._nodes[4] = 4
	assert(op._scan_stations(scan, frame) == [1,4])
	op._nodes[3] = 3
	assert(op._scan_stations(scan, frame) == [1,3])
	base.positions.erase(4)
	var edit := await op._import(true, false, false)
	var moved = edit._added[1]
	assert(edit._added[0].points[0] == moved.points[0] and attached.points[0] == Vector2.ZERO)
	for i in frame.points.size():
		var expected: Vector2 = base.positions[1] + (frame.points[i]-detail.positions[1]).rotated(PI/2)*2
		assert(expected.distance_to(moved.points[i]) < 0.001)
	edit._apply(base)
	var name := "user://scan-legs-test.xml"
	assert(Writer._save(base, name) == OK)
	var saved := Reader.new().read(name)
	assert(scan._read(saved, saved.paths[3]))
	assert(scan._point_at(Vector2(0.1,0.2)).distance_to(base.positions[1]) < 0.001)
	print("Trim, disconnected, bent and returning legs, translation, rotation, scale and XML passed")
	quit()
