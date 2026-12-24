extends SceneTree

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Z = preload("../addons/tunnelx/geometry/elevation.gd")

func _link(doc: Sketch, a: int, b: int, dz := 0.0) -> Sketch.OnePath:
	var path := doc._new_path()
	path.start = a
	path.finish = b
	path.style = "connective"
	path._z_relative = dz
	path.points = PackedVector2Array([doc.positions[a], doc.positions[b]])
	doc._append_path(path)
	return path

func _initialize() -> void:
	_tied_stations()
	_equal_routes()
	_parallel_paths()
	print("Progressive node heights and tie ordering passed")
	quit()

func _tied_stations() -> void:
	for order in [[1,2,3,4,5], [5,4,3,2,1], [2,3,4,5,1]]:
		var doc := Sketch.new()
		doc.positions = {0: Vector2.ZERO, 1: Vector2(5,0), 2: Vector2(-5,0),
			3: Vector2(0,5), 4: Vector2(0,-5), 5: Vector2(3,4)}
		for i in order:
			doc.surveyed[i] = 100.0 * i
			_link(doc, i, 0)
		Z.derive(doc)
		assert(is_equal_approx(doc.heights[0], 300.0))

func _equal_routes() -> void:
	var doc := Sketch.new()
	doc.positions = {0: Vector2.ZERO, 1: Vector2(1,0), 2: Vector2(1,0),
		3: Vector2(2,0), 4: Vector2(3,0)}
	doc.surveyed[0] = 100.0
	_link(doc, 0, 2)
	_link(doc, 2, 3, 20)
	_link(doc, 0, 1)
	_link(doc, 1, 2) # zero length
	_link(doc, 1, 3, 30)
	var reverse := _link(doc, 3, 1, 5)
	var direct := _link(doc, 0, 3, 40)
	_link(doc, 3, 4)
	Z.derive(doc)
	assert(doc.heights[4] == 140.0) # fewest hops
	direct._area_signal = "dropdown"
	doc._area_changes[direct] = true
	Z._repair(doc)
	assert(doc.heights[4] == 95.0) # predecessor 1, lower signed offset
	doc._area_changes.clear()
	reverse._z_relative = -50.0
	doc._area_changes[reverse] = true
	Z._repair(doc)
	assert(doc.heights[4] == 130.0)
	var incremental := doc.heights.duplicate()
	Z.derive(doc)
	assert(doc.heights == incremental)

func _parallel_paths() -> void:
	var doc := Sketch.new()
	doc.positions = {0: Vector2.ZERO, 1: Vector2.RIGHT}
	doc.surveyed[0] = 100.0
	var first := _link(doc, 0, 1)
	var second := _link(doc, 1, 0)
	Z.derive(doc)
	assert(doc._nodes[1]._routes[0].via == first)
	first._area_signal = "dropdown"
	doc._area_changes[first] = true
	Z._repair(doc)
	assert(doc._nodes[1]._routes[0].via == second)
	first._area_signal = ""
	Z._repair(doc)
	assert(doc._nodes[1]._routes[0].via == first and doc.heights[1] == 100.0)
