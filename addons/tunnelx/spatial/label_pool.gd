extends Node3D

# Keep one billboard per visible annotation. The camera controls eligibility,
# never the saved label size. Avatar nameplates belong to their own scene.
const _LIMIT := 64
const _EM := 48
const _MIN_EM := 0.06 # metres in perspective
const _STATION_RANGE := 15.0
const _EXIT_RANGE := 17.0
const _INTERVAL := 0.12
const _GRACE := 0.25
var _clock := 0.0
var _next_check := 0.0
var _overlap := {}
var _station_font: Font
var _slots: Array[Label3D] = []
var _active := {}
var _occupied := {}
var _last_view := []
var _eligible := 0

func _ready() -> void:
	visibility_changed.connect(_reset)

func _reset() -> void:
	for layer in get_parent()._layers:
		layer._clear_links()
	_overlap.clear()
	for label in _slots:
		label.hide()
	_active.clear()
	_occupied.clear()
	_last_view.clear()

func _process(delta: float) -> void:
	_clock += delta
	_sync()

func _sync() -> void:
	if not is_visible_in_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var viewport := get_viewport().get_visible_rect()
	if minf(viewport.size.x, viewport.size.y) <= 12.0:
		return # The spatial window has not laid out its six-pixel margins yet.
	var view := [camera.get_camera_transform(), camera.get_camera_projection(), viewport, global_transform]
	for layer in get_parent()._layers:
		view.append(layer.visible)
		view.append(layer.get_node("Centreline").visible)
		view.append(layer.get_node("Areas").material_override.get_shader_parameter("by_depth"))
	view.append(get_parent()._low)
	view.append(get_parent()._span)
	# Billboards follow the camera in the renderer. Only reconsider membership
	# at intervals during head jitter. Large moves and visibility bypass this.
	if view == _last_view and not _overlap:
		return
	if _clock < _next_check and _last_view and view.slice(1) == _last_view.slice(1):
		var old: Transform3D = _last_view[0]
		var pose: Transform3D = view[0]
		if old.origin.distance_squared_to(pose.origin) < 0.04 \
				and old.basis.get_rotation_quaternion().angle_to(pose.basis.get_rotation_quaternion()) < deg_to_rad(1.5):
			return
	_next_check = _clock + _INTERVAL
	_last_view = view
	_update(camera, viewport)

# The orthographic desktop window already draws pickable station names.
# Index visible endpoints on first perspective use after a survey remask.
func _nearby(layer, eye: Vector3) -> Array:
	var grid: Dictionary = layer._station_cells
	if grid.is_empty():
		for station in layer._stations:
			var point: Vector3 = layer._stations[station]
			var cell := Vector3i((point / _EXIT_RANGE).floor())
			grid.get_or_add(cell, {})[station] = null
	var notes := []
	var centre := Vector3i((eye / _EXIT_RANGE).floor())
	for x in range(centre.x - 1, centre.x + 2):
		for y in range(centre.y - 1, centre.y + 2):
			for z in range(centre.z - 1, centre.z + 2):
				var cell: Dictionary = grid.get(Vector3i(x, y, z), {})
				for station in cell:
					var point: Vector3 = layer._stations[station]
					var distance := eye.distance_to(point)
					if distance > _EXIT_RANGE:
						continue
					# Measure a name only on first approach. The survey mask
					# clears these records when legs or their subsets change.
					if not cell[station]:
						cell[station] = _station_note(layer, station, point)
					cell[station].distance = distance
					notes.append(cell[station])
	return notes

func _station_note(layer, station: String, point: Vector3) -> Dictionary:
	if not _station_font:
		_station_font = ThemeDB.fallback_font.duplicate()
		if _station_font is FontFile or _station_font is SystemFont:
			_station_font.generate_mipmaps = true
	var font := _station_font
	return {"id": str(layer.get_instance_id(), "/", station),
			"text": station, "point": point, "font": font,
			"colour": layer._station_colours[station], "align": Vector2(0.5, 1.1),
			"extent": font.get_string_size(station, HORIZONTAL_ALIGNMENT_LEFT, -1, _EM) / _EM}

func _update(camera: Camera3D, viewport: Rect2) -> void:
	var pose := camera.get_camera_transform()
	var pixels := camera.get_camera_projection().y.y * viewport.size.y * 0.5
	var ortho := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var choices := []
	var nearby := {}
	var leaders := {}
	_eligible = 0
	for layer in get_parent()._layers:
		if not layer.visible:
			continue
		var transform3d: Transform3D = layer.global_transform
		var notes: Array = layer._notes
		if not ortho and layer.get_node("Centreline").visible:
			var stations := _nearby(layer, layer.to_local(pose.origin))
			var nodes := {}
			for station in stations:
				var node: int = layer._station_nodes[station.text]
				if station.distance <= _STATION_RANGE or layer._near_nodes.has(node):
					nodes[node] = true
			nearby[layer] = nodes
			notes = notes + stations
		for note in notes:
			var point: Vector3 = transform3d * note.point
			var depth := (pose.origin - point).dot(pose.basis.z)
			if depth < camera.near or depth > camera.far:
				continue
			var scale := pixels if ortho else pixels / depth
			var station: bool = note.has("distance")
			var projected: float = 16.0 if station else note.metres * scale
			var retained := _active.has(note.id)
			if station and not retained and note.distance > _STATION_RANGE:
				continue
			if not station and projected < (5.5 if retained else 6.5) and not note.major:
				continue
			var anchor := camera.unproject_position(point)
			if not viewport.grow(10 if retained else 0).has_point(anchor):
				continue
			_eligible += 1
			var height := clampf(projected, 13.0, 28.0)
			var close := not ortho and height <= _MIN_EM * scale
			if close:
				height = _MIN_EM * scale
			var extent: Vector2 = note.extent * height
			var box := Rect2(anchor - extent * note.align, extent)
			# In perspective both kinds of name compete by physical distance.
			# A small bias keeps nearly equidistant names from swapping.
			var priority: float = projected if ortho else -pose.origin.distance_to(point)
			if retained:
				priority += absf(priority) * 0.1
			choices.append({"note": note, "box": box, "close": close, "size": _MIN_EM / _EM if close else height / (scale * _EM),
					"priority": priority, "position": point, "layer": layer, "order": choices.size()})
	choices.sort_custom(func(a, b): return a.priority > b.priority if a.priority != b.priority else a.order < b.order)
	_occupied.clear()
	var boxes: Array[Rect2] = []
	var chosen := {}
	var overlap := {}
	for choice in choices:
		if chosen.size() == _LIMIT:
			break
		var id = choice.note.id
		var retained := _active.has(id)
		var box: Rect2 = choice.box
		# At arm's length even one station name can exceed the viewport.
		if not choice.close and not viewport.grow(10 if retained else -6).encloses(box):
			continue
		if _crowded(boxes, box.grow(0 if retained else 4)):
			if not retained:
				continue
			var since: float = _overlap.get(id, _clock)
			if _clock - since >= _GRACE:
				continue
			overlap[id] = since
		boxes.append(box)
		if ortho:
			_mark(_occupied, box)
		chosen[id] = choice
		if choice.note.has("path_id"):
			var limit := _EXIT_RANGE if choice.layer._leaders.has(choice.note.path_id) else _STATION_RANGE
			if ortho or pose.origin.distance_to(choice.position) <= limit:
				# About six pixels per dot in plan. Keep VR dots fixed in cave
				# space so small head movements never rebuild the lines.
				leaders.get_or_add(choice.layer, {})[choice.note.path_id] = 6.0 / pixels if ortho else 0.12
	_overlap = overlap
	for layer in get_parent()._layers:
		layer._show_links(nearby.get(layer, {}), leaders.get(layer, {}))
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
		var tint: Color = choice.layer._label_colour(choice.note.point, choice.note.colour)
		if label.modulate != tint:
			label.modulate = tint
		if label.global_position != choice.position:
			label.global_position = choice.position
		# Changing pixel_size rebuilds glyph geometry. Ignore tiny changes
		# from head motion, keeping the visual error below one pixel.
		if choice.close or absf(label.pixel_size - choice.size) > choice.size * 0.025:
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
	label.offset = Vector2(-note.align.x, note.align.y) * note.extent * _EM
	label.show()
	return label

# At most 64 boxes. Exact tests avoid changing winners when two
# separated labels happen to straddle a 16-pixel grid boundary.
func _crowded(boxes: Array[Rect2], rect: Rect2) -> bool:
	for other in boxes:
		if rect.intersects(other):
			return true
	return false

# Preserve the grid used by the desktop station overlay.
static func _reserve(occupied: Dictionary, rect: Rect2, viewport: Rect2) -> bool:
	if not viewport.encloses(rect):
		return false
	var a := Vector2i((rect.position / 16).floor())
	var b := Vector2i((rect.end / 16).floor())
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if occupied.has(Vector2i(x, y)):
				return false
	_mark(occupied, rect)
	return true

static func _mark(occupied: Dictionary, rect: Rect2) -> void:
	var a := Vector2i((rect.position / 16).floor())
	var b := Vector2i((rect.end / 16).floor())
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			occupied[Vector2i(x, y)] = true
