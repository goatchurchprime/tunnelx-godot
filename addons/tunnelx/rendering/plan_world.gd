extends "sketch_world.gd"

# Normal plan editing uses one centreline batch and one instance per
# remaining stroke or area. Detail and standalone display use SketchWorld.
const Fill = preload("area_fill.gd")
var _faces := {}
var _writes := 0
var _fills := 0
var _doc: Sketch
var _ends := {}
var _legs := {}
var _survey_writes := 0
var _lines := {}
# CUSTOM0.w addresses a texel local to this view, never a path array index
# or a (potentially 64-bit) Lamport ID. Recycle it when the stroke retires.
var _slots := {}
var _free: Array[int] = []
var _marks: Image
var _texture: ImageTexture

func _slot(id: int) -> int:
	if not _slots.has(id):
		_slots[id] = _free.pop_back() if _free else _slots.size()
	return _slots[id]

func _selection(mask: Image, selected: Array, include_all: bool) -> void:
	# PlanLabels still uses the editor's array-ordered mask. Translate only
	# selected entries unless a subset or area has also coloured the mask.
	var ink: ShaderMaterial = $Paths.material_override
	if _detail:
		return
	var rows := maxi(1, ceili(maxi(_doc.paths.size(), _slots.size() + _free.size()) / 256.0))
	if not _marks or rows > _marks.get_height():
		_marks = Image.create(256, rows, false, Image.FORMAT_RGBA8)
		_texture = ImageTexture.create_from_image(_marks)
	_marks.fill(Color.BLACK)
	for index in (range(_doc.paths.size()) if include_all else selected):
		var slot := _slot(_doc.paths[index]._path_id)
		_marks.set_pixel(slot % 256, slot >> 8, mask.get_pixel(index % 256, index >> 8))
	_texture.update(_marks)
	ink.set_shader_parameter("selection_mask", _texture)
	ink.set_shader_parameter("selected_path", _slot(_doc.paths[selected.back()]._path_id) if selected else -1)

func _survey() -> void:
	var batch := Batch.new()
	batch._tolerance = _tolerance
	_legs.clear()
	for path in _doc.paths:
		if path.style == "centreline":
			_legs[path._path_id] = true
			batch.add(path, _doc.heights.get(path.start, 0.0), _doc.heights.get(path.finish, 0.0), _slot(path._path_id))
	batch.apply($Centreline)
	_survey_writes += 1

func _instance(layer: MeshInstance3D) -> MeshInstance3D:
	var item := MeshInstance3D.new()
	item.material_override = layer.material_override
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	item.extra_cull_margin = 0.5
	layer.add_child(item)
	return item

func _stroke(path: Sketch.OnePath) -> void:
	var layer := get_node(_layer(path.style)) as MeshInstance3D
	var item: MeshInstance3D = _lines.get(path._path_id)
	if not item:
		item = _instance(layer)
		_lines[path._path_id] = item
	elif item.get_parent() != layer:
		item.reparent(layer, false)
	var batch := Batch.new()
	batch._tolerance = _tolerance
	batch.add(path, _doc.heights.get(path.start, 0.0), _doc.heights.get(path.finish, 0.0), _slot(path._path_id))
	batch.apply(item)
	_writes += 1

func _open_plan(doc: Sketch) -> void:
	for item in _lines.values() + _faces.values():
		item.free()
	_lines.clear()
	_faces.clear()
	_ends.clear()
	_slots.clear()
	_free.clear()
	_doc = doc
	for path in doc.paths:
		_slot(path._path_id)
		_ends[path._path_id] = [path.start, path.finish]
		if path.style != "centreline":
			_stroke(path)
	_survey()
	_frame_bounds()

func _frame_bounds() -> void:
	bounds = $Centreline.get_aabb() if $Centreline.mesh else AABB()
	for item: MeshInstance3D in _lines.values():
		bounds = bounds.merge(item.get_aabb()) if bounds.size else item.get_aabb()

func _resample() -> void:
	for path in _doc.paths:
		if path.style != "centreline" and path.splined:
			_stroke(path)

func _update_plan(ids: PackedInt64Array) -> Dictionary:
	var nodes := {}
	var survey_changed := false
	for id in ids:
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		for node in _ends.get(id, []):
			nodes[node] = true
		if path:
			_ends[id] = [path.start, path.finish]
			nodes[path.start] = true
			nodes[path.finish] = true
		else:
			_ends.erase(id)
		var leg := path != null and path.style == "centreline"
		if leg or _legs.has(id):
			survey_changed = true
		if path and not leg:
			_stroke(path)
			bounds = bounds.merge(_lines[id].get_aabb())
		elif _lines.has(id):
			_lines[id].free()
			_lines.erase(id)
		if not path and _slots.has(id):
			_free.append(_slots[id])
			_slots.erase(id)
	if survey_changed:
		_survey()
		if $Centreline.mesh:
			bounds = bounds.merge($Centreline.get_aabb())
	return nodes

func _areas_now(faces: Array) -> void:
	# A boundary edit usually replaces one face. Reuse its scene node
	# without moving siblings or retaining a retired face's mesh.
	var retired: Array[MeshInstance3D] = []
	for id in _faces.keys():
		if not is_instance_id_valid(id):
			retired.append(_faces[id])
			_faces[id].mesh = null
			_faces[id].remove_meta("key")
			_faces.erase(id)
	for i in faces.size():
		var face: Sketch.OneArea = faces[i]
		var id := face.get_instance_id()
		var item: MeshInstance3D = _faces.get(id)
		if not item:
			item = _instance($AreaFill) if retired.is_empty() else retired.pop_back()
			_faces[id] = item
		item.visible = face._visible
		if not item.visible:
			continue
		# Height order affects blending. Only Stripe Areas needs the rank
		# in the vertex data, so a rank shift never repacks a normal fill.
		item.sorting_use_aabb_center = false
		item.sorting_offset = float(i) * 0.01
		var key := [face.z, face._fraction, face._colour, _tolerance]
		if item.get_meta("key", []) != key:
			item.set_meta("key", key)
			item.mesh = Fill._mesh([face], false, _doc.paths, _tolerance)
			_fills += 1
	for item in retired:
		item.free()

func _show_instances(enabled: bool) -> void:
	for item in _lines.values():
		item.visible = enabled
	_show_faces(enabled)

func _show_faces(enabled: bool) -> void:
	for face in _doc._areas:
		var item = _faces.get(face.get_instance_id())
		if item:
			item.visible = enabled and face._visible
