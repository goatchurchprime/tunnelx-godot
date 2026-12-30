@tool
extends Button

# Draw in logical pixels so the small survey marks stay sharp on scaled panels.
func _draw() -> void:
	var centre := (size * 0.5).floor()
	if toggle_mode and button_pressed:
		draw_rect(Rect2(centre.x - 10, size.y - 3, 20, 2), Color("387ba7"))
	draw_set_transform(centre)
	var blue := Color("2251b5")
	var ink := Color("344856")
	match name:
		"Centrelines":
			draw_polyline(PackedVector2Array([Vector2(-10, 4), Vector2(-2, -5), Vector2(10, 3)]), Color("ce3036"), 1.7, true)
			for point in [Vector2(-10, 4), Vector2(-2, -5), Vector2(10, 3)]:
				draw_circle(point, 2, Color("ce3036"), true, -1, true)
		"Connectives":
			draw_dashed_line(Vector2(-11, 5), Vector2(11, -6), Color("638612"), 2.5, 3.6, true, true)
		"Nodes":
			for point in [Vector2(-10, -1), Vector2(3, -7)]:
				draw_rect(Rect2(point, Vector2(7, 7)), blue, false, 2)
		"Stations":
			draw_string(get_theme_font("font"), Vector2(-11, 5), "a.1", HORIZONTAL_ALIGNMENT_CENTER, 22, 14, ink)
		"Areas", "Stripe":
			var shape := PackedVector2Array([Vector2(-10, -4), Vector2(2, -7), Vector2(10, -2), Vector2(8, 6), Vector2(-7, 6)])
			draw_colored_polygon(shape, Color("92c9ad") if name == "Areas" else Color("eef5f9"))
			if name == "Stripe":
				for i in 4:
					draw_line(Vector2(-9 + 4*i, -4), Vector2(-3 + 4*i, 6), blue, 1.4, true)
			shape.append(shape[0])
			draw_polyline(shape, ink, 1.4, true)
		"Splines":
			var curve := PackedVector2Array()
			for i in 25:
				curve.append(Vector2(-11, 5).bezier_interpolate(Vector2(2, 6), Vector2(-2, -7), Vector2(11, -6), i / 24.0))
			draw_polyline(curve, blue, 2, true)
		"Whiskers":
			var pitch := Color("9225bc")
			draw_line(Vector2(-11, 1), Vector2(10, -6), pitch, 2, true)
			for i in 4:
				var foot := Vector2(-9 + 5*i, 0.333 - 5*i/3.0)
				draw_line(foot, foot + Vector2(2, 6), pitch, 1.8, true)
		"Background":
			draw_rect(Rect2(-10, -7, 20, 14), ink, false, 1.5, true)
			draw_circle(Vector2(5, -3), 1.8, Color("b7760e"), true, -1, true)
			draw_polyline(PackedVector2Array([Vector2(-9, 4), Vector2(-4, -2), Vector2(2, 4), Vector2(5, 1), Vector2(9, 5)]), ink, 1.6, true)
