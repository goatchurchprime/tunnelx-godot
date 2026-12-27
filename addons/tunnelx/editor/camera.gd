extends Camera3D

var focus := Vector3.ZERO
var extent := 100.0
var yaw := 0.0
var tilt := 0.0
var _zoom_start := Vector2.INF
var _start_size := 0.0

func frame(box: AABB) -> void:
	focus = box.get_center()
	extent = maxf(box.size.length(), 10.0)
	var viewport := get_viewport().get_visible_rect().size
	var projected := Vector3.ZERO
	for i in 8:
		projected = projected.max((basis.inverse() * (box.get_endpoint(i) - focus)).abs())
	size = maxf(1.0, 2.46 * maxf(projected.y, projected.x * viewport.y / viewport.x))
	_update_pose()

func plan() -> void:
	yaw = 0
	tilt = 0
	_update_pose()

func oblique() -> void:
	tilt = deg_to_rad(52)
	_update_pose()

func _update_pose() -> void:
	basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt - PI / 2)
	position = focus + basis.z * (extent + 1.0)
	far = extent * 3.0 + 10.0

func _hit(pixel: Vector2) -> Vector3:
	var plane := Plane(basis.z, focus)
	return plane.intersects_ray(project_ray_origin(pixel), project_ray_normal(pixel))

func _zoom(zoom_in: bool, pixel := Vector2.INF) -> void:
	if pixel == Vector2.INF:
		pixel = get_viewport().get_visible_rect().size * 0.5
	_zoom_at(pixel, size * (0.8 if zoom_in else 1.25))

func _zoom_at(pixel: Vector2, new_size: float) -> void:
	var anchor := _hit(pixel)
	size = clampf(new_size, 0.05, extent * 5)
	focus += anchor - _hit(pixel)
	_update_pose()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			if _zoom_start != Vector2.INF:
				# A 120-pixel upward drag doubles magnification. Use total
				# travel so reversing the drag also works at the zoom limits.
				_zoom_at(_zoom_start, _start_size * pow(2.0, (event.position.y - _zoom_start.y) / 120.0))
			else:
				focus += _hit(event.position - event.relative) - _hit(event.position)
				_update_pose()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			_zoom_start = event.position if event.pressed and event.shift_pressed else Vector2.INF
			_start_size = size
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom(event.button_index == MOUSE_BUTTON_WHEEL_UP, event.position)
