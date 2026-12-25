extends Node2D

const Pointer = preload("../rendering/pointer.gd")
var _samples := {}
var _key := 0
var _pose := Transform3D()
var _size := Vector2.ZERO
var _span := 0.0

func _process(_delta: float) -> void:
	if not _samples:
		return
	var drawing = owner.get_node("Collaboration")._active
	var key: int = drawing.key if drawing else 0
	var camera: Camera3D = owner.camera
	if key != _key or _pose != camera.transform or _span != camera.size or _size != get_viewport_rect().size:
		_key = key
		_pose = camera.transform
		_span = camera.size
		_size = get_viewport_rect().size
		queue_redraw()

func _pixel(point: Vector3) -> Vector2:
	return owner.camera.unproject_position(Vector3(point.x, owner.camera.focus.y, point.z))

func _draw() -> void:
	for player in _samples:
		var sample: Dictionary = _samples[player]
		if sample.drawing != _key or not _key:
			continue
		var colour := Pointer._ink(player)
		var tip := _pixel(sample.position)
		if sample.has("anchor"):
			var start := _pixel(sample.anchor)
			draw_line(start, tip, Color.BLACK, 5, true)
			draw_line(start, tip, colour, 3, true)
		draw_circle(tip, 8, Color.BLACK, true, -1, true)
		draw_circle(tip, 6, Color.WHITE, true, -1, true)
		draw_circle(tip, 4.5, colour, true, -1, true)
