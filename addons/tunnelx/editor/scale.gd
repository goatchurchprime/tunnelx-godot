extends Control

@onready var camera := get_viewport().get_camera_3d()
var _paper := false
var metres_per_pixel := 0.0

func _process(_delta: float) -> void:
	var scale_now := camera.size * scale.x / get_viewport_rect().size.y
	if scale_now != metres_per_pixel:
		metres_per_pixel = scale_now
		queue_redraw()

func _draw() -> void:
	if metres_per_pixel <= 0:
		return
	var target := clampf(get_viewport_rect().size.x / scale.x - 36, 1, 150) * metres_per_pixel
	var unit := pow(10, floorf(log(target) / log(10)))
	var metres := unit * (5 if target >= unit * 5 else (2 if target >= unit * 2 else 1))
	var width := metres / metres_per_pixel
	var ink := Color.BLACK if _paper else Color("394556")
	if _paper:
		draw_rect(Rect2(-6, -3, maxf(width, 80) + 12, 39), Color.WHITE)
	draw_polyline(PackedVector2Array([Vector2(0, 23), Vector2(0, 29),
			Vector2(width, 29), Vector2(width, 23)]), ink, 2)
	draw_string(get_theme_default_font(), Vector2(0, 17), str(metres) + " m",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ink)
