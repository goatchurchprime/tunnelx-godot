extends Node3D

# Keep one billboard per visible annotation. The camera controls eligibility,
# never the saved label size. Avatar nameplates belong to their own scene.
const _LIMIT := 64
const _EM := 48
var _slots: Array[Label3D] = []
var _active := {}
var _occupied := {}
var _last_view := []
var _eligible := 0

func _reset() -> void:
	for label in _slots:
		label.hide()
	_active.clear()
	_occupied.clear()
	_last_view.clear()

func _process(_delta: float) -> void:
	_sync()

func _sync() -> void:
	if not is_visible_in_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var viewport := get_viewport().get_visible_rect()
	var view := [camera.get_camera_transform(), camera.get_camera_projection(), viewport, global_transform]
	for layer in get_parent()._layers:
		view.append(layer.visible)
	if view == _last_view:
		return
	_last_view = view
	_update(camera, viewport)

func _update(camera: Camera3D, viewport: Rect2) -> void:
	var pose := camera.get_camera_transform()
	var pixels := camera.get_camera_projection().y.y * viewport.size.y * 0.5
	var ortho := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var choices := []
	_eligible = 0
	for layer in get_parent()._layers:
		if not layer.visible:
			continue
		var transform3d: Transform3D = layer.global_transform
		for note in layer._notes:
			var point: Vector3 = transform3d * note.point
			var depth := (pose.origin - point).dot(pose.basis.z)
			if depth < camera.near or depth > camera.far:
				continue
			var scale := pixels if ortho else pixels / depth
			var projected: float = note.metres * scale
			if projected < 6.0 and not note.major:
				continue
			var anchor := camera.unproject_position(point)
			if not viewport.has_point(anchor):
				continue
			_eligible += 1
			var height := clampf(projected, 13.0, 28.0)
			var extent: Vector2 = note.extent * height
			var box := Rect2(anchor - extent * note.align, extent)
			choices.append({"note": note, "box": box, "size": height / (scale * _EM),
					"priority": projected, "position": point})
	choices.sort_custom(func(a, b): return a.priority > b.priority)
	_occupied.clear()
	var chosen := {}
	for choice in choices:
		if chosen.size() == _LIMIT:
			break
		if _reserve(_occupied, choice.box, viewport):
			chosen[choice.note.id] = choice
	# Keep assignments stable through pans and rotations. Replacing the text
	# and font of an existing Label3D would rebuild its glyph geometry.
	for id in _active.keys():
		if not chosen.has(id):
			_active[id].hide()
			_active.erase(id)
	for id in chosen:
		var choice: Dictionary = chosen[id]
		var label: Label3D = _active.get(id)
		if not label:
			label = _take(choice.note)
			label.global_position = choice.position
			_active[id] = label
		# Changing pixel_size rebuilds glyph geometry. Ignore tiny changes
		# from head motion, keeping the visual error below one pixel.
		if absf(label.pixel_size - choice.size) > choice.size * 0.025:
			label.pixel_size = choice.size

func _take(note: Dictionary) -> Label3D:
	var label: Label3D
	for slot in _slots:
		if not slot.visible:
			label = slot
			break
	if not label:
		label = $Template.duplicate()
		add_child(label)
		_slots.append(label)
	label.font = note.font
	label.text = note.text
	label.modulate = note.colour
	label.offset = Vector2(-note.align.x, note.align.y) * note.extent * _EM
	label.show()
	return label

static func _reserve(occupied: Dictionary, rect: Rect2, viewport: Rect2) -> bool:
	if not viewport.encloses(rect):
		return false
	var a := Vector2i((rect.position / 16).floor())
	var b := Vector2i((rect.end / 16).floor())
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if occupied.has(Vector2i(x, y)):
				return false
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			occupied[Vector2i(x, y)] = true
	return true
