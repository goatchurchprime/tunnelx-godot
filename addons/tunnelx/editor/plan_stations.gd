extends Node2D

# Like Java's Station Names, independent of the Centreline and Show Nodes
# switches. The parent supplies the pan and zoom transform.
const Sketch = preload("../document/sketch.gd")
const Layout = preload("../rendering/label_layout.gd")
var _names := {}
var _shown := {}

func _clear() -> void:
	_names.clear()
	_shown.clear()
	queue_redraw()

func _leg(path: Sketch.OnePath, only := -1) -> void:
	var show: bool = %subs._matches(path)
	if path.tail and (only == -1 or only == path.start):
		_names[path.start] = path.tail
		if show:
			_shown[path.start] = true
	if path.head and (only == -1 or only == path.finish):
		_names[path.finish] = path.head
		if show:
			_shown[path.finish] = true

func _repair(nodes: Dictionary) -> void:
	if not visible:
		return
	var doc: Sketch = owner.document
	var dirty := false
	for id in nodes:
		if _names.erase(id):
			dirty = true
		_shown.erase(id)
		if doc._nodes.has(id):
			for index in doc._nodes[id]._indices():
				var path := doc.paths[index]
				if path.style == "centreline":
					_leg(path, id)
					dirty = true
	if dirty:
		queue_redraw()

# OnePathNode.ShortStationLabel strips only complete dotted prefixes
# shared by every adjacent station. Survey junctions retain context.
func _short(id: int) -> String:
	return _short_name(owner.document, _names, id)

static func _short_name(doc: Sketch, names: Dictionary, id: int) -> String:
	var full: String = names[id]
	var end := full.rfind(".")
	var found := false
	for index in doc._nodes[id]._indices():
		var path := doc.paths[index]
		var other: String = names.get(path.finish if path.start == id else path.start, "")
		if not other:
			continue
		found = true
		while end >= 0 and (other.length() <= end + 1 or not other.begins_with(full.left(end + 1))):
			end = full.rfind(".", end - 1) if end > 0 else -1
		if end < 0:
			break
	return full.substr(end + 1) if found else full

func _draw() -> void:
	if not _names:
		return
	var font: Font = %PlanLabels._layout_engine._font("default", {})
	var width: float = %PlanNodes._width
	var factor := Vector2.ONE * maxi(4, int(width * 15)) / Layout._EM
	for id in _names:
		if _shown.has(id) and %Z._node(id):
			var at: Vector2 = owner.document.positions[id] + Vector2(2, -1) * width
			draw_set_transform(at, 0, factor)
			draw_string(font, Vector2.ZERO, _short(id), HORIZONTAL_ALIGNMENT_LEFT, -1, Layout._EM, Color(0.7, 0.3, 1))
