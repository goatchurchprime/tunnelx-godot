extends RefCounted

const Sketch = preload("../document/sketch.gd")
const SUBSET := "_TunnelXInfo_"
const VERSION := "0.1-dev"

# A real text Connective, including in the Java editor. The generation
# belongs to the saved copy. Only loading a file sets Sketch._generation.
static func _number(path: Sketch.OnePath) -> int:
	if path.style != "connective" or SUBSET not in path._subsets:
		return 0
	var text: String = path._label.get("text", "")
	if not text.begins_with("TunnelX Godot v"):
		return 0
	var line := text.get_slice("\n", 1)
	if not line.begins_with("Generation "):
		return 0
	var digits := line.trim_prefix("Generation ")
	var value := digits.to_int()
	return value if value > 0 and str(value) == digits else 0

static func _find(doc: Sketch) -> int:
	# Prefer the last marker if several older drawings have been combined.
	for i in range(doc.paths.size() - 1, -1, -1):
		if _number(doc.paths[i]):
			return i
	return -1

static func _new_path(owner: Sketch, doc: Sketch) -> Sketch.OnePath:
	var corner := doc.paths[0].points[0]
	for path in doc.paths:
		for point in path.points:
			corner = corner.min(point)
	var p := owner._new_path()
	p.style = "connective"
	p.start = int(doc.positions.keys().max()) + 1
	p.finish = p.start + 1
	p.points = PackedVector2Array([corner - Vector2(0, 20), corner - Vector2(10, 20)])
	p._subsets.append(SUBSET)
	p._label = {"style": "default", "x": -1.0, "y": -1.0, "arrow": false, "box": false}
	return p

static func _receipt(filename: String) -> String:
	var user := OS.get_environment("USERNAME" if OS.has_feature("windows") else "USER")
	if user.is_empty():
		user = OS.get_environment("LOGNAME")
	var parent := filename.get_base_dir().get_file()
	var destination := parent.path_join(filename.get_file()) if parent else filename.get_file()
	return "\n\nSaved file by %s\nLocal: %s" % [user if user else "unknown", destination]

static func _stamp(doc: Sketch, p: Sketch.OnePath) -> Dictionary:
	var generation := 0
	while generation == 0 or generation == doc._generation or generation == _number(p):
		generation = (int(randi() & 0x7fffffff) << 32) | randi()
	var label := p._label.duplicate()
	label.text = "TunnelX Godot v%s\nGeneration %d\nSaved %sZ" % [
		VERSION, generation, Time.get_datetime_string_from_system(true)]
	return label
