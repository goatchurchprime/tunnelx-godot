extends Node3D

# Keep one billboard per visible annotation. The camera controls eligibility,
# never the saved label size. Avatar nameplates belong to their own scene.
const _LIMIT := 64
const _EM := 48
const _STATION_RANGE := 15.0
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
		view.append(layer.get_node("Centreline").visible)
	if view == _last_view:
		return
	_last_view = view
	_update(camera, viewport)

# The orthographic desktop window already draws pickable station names.
# Index visible endpoints on first perspective use after a survey remask.
func _nearby(layer, eye: Vector3) -> Array:
	var grid: Dictionary = layer._station_cells
	if grid.is_empty():
		for station in layer._stations:
			var point: Vector3 = layer._stations[station]
			var cell := Vector3i((point / _STATION_RANGE).floor())
			grid.get_or_add(cell, {})[station] = null
	var notes := []
	var centre := Vector3i((eye / _STATION_RANGE).floor())
	for x in range(centre.x - 1, centre.x + 2):
		for y in range(centre.y - 1, centre.y + 2):
			for z in range(centre.z - 1, centre.z + 2):
				var cell: Dictionary = grid.get(Vector3i(x, y, z), {})
				for station in cell:
					var point: Vector3 = layer._stations[station]
					var distance := eye.distance_to(point)
					if distance > _STATION_RANGE:
						continue
					# Measure a name only on first approach. The survey mask
					# clears these records when legs or their subsets change.
					if not cell[station]:
						cell[station] = _station_note(layer, station, point)
					cell[station].distance = distance
					notes.append(cell[station])
	return notes

func _station_note(layer, station: String, point: Vector3) -> Dictionary:
	var font := ThemeDB.fallback_font
	return {"id": str(layer.get_instance_id(), "/", station),
			"text": station, "point": point, "font": font,
			"colour": layer._station_colours[station], "align": Vector2(0.5, 1.1),
			"extent": font.get_string_size(station, HORIZONTAL_ALIGNMENT_LEFT, -1, _EM) / _EM}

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
		var notes: Array = layer._notes
		if not ortho and layer.get_node("Centreline").visible:
			notes = notes + _nearby(layer, layer.to_local(pose.origin))
		for note in notes:
			var point: Vector3 = transform3d * note.point
			var depth := (pose.origin - point).dot(pose.basis.z)
			if depth < camera.near or depth > camera.far:
				continue
			var scale := pixels if ortho else pixels / depth
			var station: bool = note.has("distance")
			var projected: float = 16.0 if station else note.metres * scale
			if not station and projected < 6.0 and not note.major:
				continue
			var anchor := camera.unproject_position(point)
			if not viewport.has_point(anchor):
				continue
			_eligible += 1
			var height := clampf(projected, 13.0, 28.0)
			var extent: Vector2 = note.extent * height
			var box := Rect2(anchor - extent * note.align, extent)
			choices.append({"note": note, "box": box, "size": height / (scale * _EM),
					"priority": -note.distance if station else projected, "position": point})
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
			_active[id] = label
		if label.global_position != choice.position:
			label.global_position = choice.position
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
