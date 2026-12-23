extends Control

@onready var camera := get_viewport().get_camera_3d()
var metres_per_pixel := 0.0

func _process(_delta: float) -> void:
	var scale_now := camera.size / get_viewport_rect().size.y
	if scale_now != metres_per_pixel:
		metres_per_pixel = scale_now
		queue_redraw()

func _draw() -> void:
	if metres_per_pixel <= 0:
		return
	var target := 150 * metres_per_pixel
	var unit := pow(10, floorf(log(target) / log(10)))
	var metres := unit * (5 if target >= unit * 5 else (2 if target >= unit * 2 else 1))
	var width := metres / metres_per_pixel
	var ink := Color("394556")
	draw_polyline(PackedVector2Array([Vector2(0, 23), Vector2(0, 29),
			Vector2(width, 29), Vector2(width, 23)]), ink, 2)
	draw_string(get_theme_default_font(), Vector2(0, 17), str(metres) + " m",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ink)
