extends "sketch_world.gd"

# Normal plan editing uses one centreline batch and small groups of
# nearby strokes or consecutive fills. Detail and standalone display use SketchWorld.
const Fill = preload("area_fill.gd")
var _faces := {}
var _writes := 0
var _fills := 0
var _doc: Sketch
var _ends := {}
var _legs := {}
var _survey_writes := 0
var _lines := {} # Path ID -> group node
var _cells := {} # Layer -> grid cell -> group nodes
var _parts := {} # Group node -> path ID -> cached stroke batch
var _dirty := {}
var _indices := PackedInt32Array()
var _fill_keys := {}
var _uploads := 0
const _CELL_METRES := 64.0
const _STROKES := 96
const _FACES := 16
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

func _survey(budget = null) -> void:
	var batch := Batch.new()
	batch._tolerance = _tolerance
	_legs.clear()
	for path in _doc.paths:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		if path.style == "centreline":
			_legs[path._path_id] = true
			batch._unknown_z = not _doc.heights.has(path.start) or not _doc.heights.has(path.finish)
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

func _remove_stroke(id: int) -> void:
	var item: MeshInstance3D = _lines.get(id)
	if item:
		_parts[item].erase(id)
		_lines.erase(id)
		_dirty[item] = true

func _stroke(path: Sketch.OnePath) -> void:
	var batch := Batch.new()
	batch._tolerance = _tolerance
	batch._unknown_z = not _doc.heights.has(path.start) or not _doc.heights.has(path.finish)
	batch.add(path, _doc.heights.get(path.start, 0.0), _doc.heights.get(path.finish, 0.0), _slot(path._path_id))
	batch.indices.clear()
	_group_stroke(path, batch)

func _group_stroke(path: Sketch.OnePath, batch: Batch) -> void:
	var id := path._path_id
	var layer := get_node(_layer(path.style)) as MeshInstance3D
	# The cell only chooses neighbours. Godot culls against the actual
	# mesh bounds, including legs extending beyond their starting cell.
	var cell := Vector2i((path.points[0] * (0.1 / _CELL_METRES)).floor())
	var groups: Array = _cells.get_or_add(layer, {}).get_or_add(cell, [])
	var item: MeshInstance3D = _lines.get(id)
	if not item or item not in groups:
		_remove_stroke(id)
		item = null
		for candidate in groups:
			if _parts[candidate].size() < _STROKES:
				item = candidate
				break
		if not item:
			item = _instance(layer)
			item.set_meta("cell", cell)
			groups.append(item)
			_parts[item] = {}
		_lines[id] = item
	_parts[item][id] = batch
	_dirty[item] = true
	_writes += 1

func _flush_strokes(budget = null) -> void:
	var uploaded := 0
	for item: MeshInstance3D in _dirty:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			budget._progress = 40 + 15 * uploaded / _dirty.size()
			if not await budget._next_frame():
				return
		uploaded += 1
		var parts: Dictionary = _parts[item]
		if parts.is_empty():
			var cells: Dictionary = _cells[item.get_parent()]
			var cell: Vector2i = item.get_meta("cell")
			cells[cell].erase(item)
			if cells[cell].is_empty():
				cells.erase(cell)
			_parts.erase(item)
			item.free()
			continue
		var batch := Batch.new()
		for part: Batch in parts.values():
			batch.vertices.append_array(part.vertices)
			batch.colours.append_array(part.colours)
			batch.directions.append_array(part.directions)
			batch.distances.append_array(part.distances)
			batch.styles.append_array(part.styles)
			batch._depths.append_array(part._depths)
		# Every segment has the same quad topology. Keep the original
		# vertex heights and selection slots, rebasing only the indices.
		var count := (batch.vertices.size() >> 2) * 6
		while _indices.size() < count:
			var v := 4 * floori(_indices.size() / 6.0)
			_indices.append_array(PackedInt32Array([v, v+1, v+2, v+2, v+1, v+3]))
		batch.indices = _indices.slice(0, count)
		batch.apply(item)
		bounds = bounds.merge(item.get_aabb())
		_uploads += 1
	_dirty.clear()

# Workers receive sampled points, never paths or the scene. The main thread
# groups each batch in drawing order and reads its arrays only after the join.
class _Stroke:
	var batch := Batch.new()
	var points: PackedVector2Array
	var tick: int
	var key: String
	var start: float
	var finish: float
	var slot: int

static func _prepare_stroke(i: int, jobs: Array[_Stroke]) -> void:
	var job := jobs[i]
	job.batch._polyline(job.points, job.tick, job.key, job.start, job.finish, job.slot)
	job.batch.indices.clear()

func _open_plan(doc: Sketch, budget = null) -> void:
	for item in _parts.keys() + _fill_keys.keys():
		_parts.erase(item)
		_fill_keys.erase(item)
		item.free()
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
	_parts.clear()
	_dirty.clear()
	_cells.clear()
	_fill_keys.clear()
	_lines.clear()
	_faces.clear()
	_ends.clear()
	_slots.clear()
	_free.clear()
	_doc = doc
	var strokes: Array[Sketch.OnePath] = []
	var jobs: Array[_Stroke] = []
	for path in doc.paths:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			budget._progress = 20 * _ends.size() / doc.paths.size()
			if not await budget._next_frame():
				return
		var slot := _slot(path._path_id)
		_ends[path._path_id] = [path.start, path.finish]
		if path.style == "centreline":
			continue
		if doc.paths.size() < 128:
			_stroke(path)
			continue
		var job := _Stroke.new()
		job.points = path._curve(_tolerance)
		job.tick = path._ends[1] if job.points.size() > path.points.size() else 1
		job.key = "elev" if path.style == "connective" and path._elevation_path else path.style
		job.batch._unknown_z = not doc.heights.has(path.start) or not doc.heights.has(path.finish)
		job.start = doc.heights.get(path.start, 0.0)
		job.finish = doc.heights.get(path.finish, 0.0)
		job.slot = slot
		strokes.append(path)
		jobs.append(job)
	if jobs:
		var task := WorkerThreadPool.add_group_task(_prepare_stroke.bind(jobs), jobs.size(), mini(4, jobs.size()))
		if budget:
			budget._group = task
		for i in strokes.size():
			if budget and Time.get_ticks_usec() >= budget._deadline:
				budget._progress = 20 + 20 * i / strokes.size()
				if not await budget._next_frame():
					break
			_group_stroke(strokes[i], jobs[i].batch)
		if budget:
			await budget._wait(task, true)
			if budget._dirty or budget._cancelled:
				return
		else:
			WorkerThreadPool.wait_for_group_task_completion(task)
		if budget:
			while jobs:
				jobs.pop_back()
				if Time.get_ticks_usec() >= budget._deadline:
					if not await budget._next_frame():
						return
	await _flush_strokes(budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	await _survey(budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	_frame_bounds()

func _frame_bounds() -> void:
	bounds = $Centreline.get_aabb() if $Centreline.mesh else AABB()
	for item: MeshInstance3D in _parts:
		bounds = bounds.merge(item.get_aabb()) if bounds.size else item.get_aabb()

func _resample() -> void:
	for path in _doc.paths:
		if path.style != "centreline" and path.splined:
			_stroke(path)
	_flush_strokes()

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
		else:
			_remove_stroke(id)
		if not path and _slots.has(id):
			_free.append(_slots[id])
			_slots.erase(id)
	_flush_strokes()
	if survey_changed:
		_survey()
		if $Centreline.mesh:
			bounds = bounds.merge($Centreline.get_aabb())
	return nodes

func _areas_now(faces: Array, budget = null) -> void:
	# Preserve contiguous runs in paint order. Keep old group boundaries
	# where possible so inserting a low face doesn't repack every higher one.
	var owners := {}
	var keys := {}
	var first := 0
	while first < faces.size():
		if budget and Time.get_ticks_usec() >= budget._deadline:
			budget._progress = 93 + 6 * first / faces.size()
			if not await budget._next_frame():
				return
		var item: MeshInstance3D
		var key := [_tolerance]
		var end := first
		# Allow a few insertions before splitting an existing group.
		while end < faces.size() and end - first < _FACES + 8:
			var face: Sketch.OneArea = faces[end]
			var id := face.get_instance_id()
			var previous: MeshInstance3D = _faces.get(id)
			if end - first >= _FACES and (not item or previous != item):
				break
			if previous and not keys.has(previous):
				if item and previous != item and end - first >= _FACES / 2:
					break
				if not item:
					item = previous
			key.append([id, face._visible, face.z, face._z_span, face._fraction, face._colour, face.effect])
			end += 1
		if not item:
			item = _instance($AreaFill)
			if budget:
				_fill_keys[item] = [] # Owned even if interrupted before publication.
			item.sorting_use_aabb_center = false
		item.sorting_offset = float(first) * 0.01
		if _fill_keys.get(item, []) != key:
			item.mesh = Fill._mesh(faces.slice(first, end), false, _doc.paths, _tolerance)
			_fills += 1
		keys[item] = key
		for i in range(first, end):
			owners[faces[i].get_instance_id()] = item
		first = end
	for item in _fill_keys:
		if not keys.has(item):
			item.free()
	_faces = owners
	_fill_keys = keys

func _show_instances(enabled: bool) -> void:
	for item in _parts:
		item.visible = enabled
	_show_faces(enabled)

func _show_faces(enabled: bool) -> void:
	for item in _fill_keys:
		item.visible = enabled
