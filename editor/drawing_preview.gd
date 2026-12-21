extends MeshInstance3D

const World = preload("../addons/tunnelx/rendering/sketch_world.gd")
const Sketch = preload("../addons/tunnelx/document/sketch.gd")

var _cursor := Vector2.ZERO

func _render(points: PackedVector2Array, _style: String) -> void:
	if points.is_empty():
		mesh = null
		return
	var path := Sketch.Stroke.new()
	path.points = points.duplicate()
	if path.points[-1] != _cursor:
		path.points.append(_cursor)
	# Use Java's rubber-band ink for the entire unfinished path.
	path.style = "detail"
	var batch := World.Batch.new()
	# A draft has no document index and shares the active stroke shader.
	batch.add(path, 0.0, 0.0, -1)
	batch.apply(self)
