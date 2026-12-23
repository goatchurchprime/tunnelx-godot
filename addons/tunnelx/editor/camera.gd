extends Camera3D

var focus := Vector3.ZERO
var extent := 100.0
var yaw := 0.0
var tilt := 0.0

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

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			focus += _hit(event.position - event.relative) - _hit(event.position)
			_update_pose()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var anchor := _hit(event.position)
			var factor := 0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25
			size = clampf(size * factor, 0.05, extent * 5)
			focus += anchor - _hit(event.position)
			_update_pose()
