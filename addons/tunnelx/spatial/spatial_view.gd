extends Node3D

const Presentation = preload("Presentation.tscn")
const Match = preload("../geometry/centreline_match.gd")
const Sketch = preload("../document/sketch.gd")
const _COLOURS := [Color("ffbf54"), Color("51e1db"), Color("ff8bb8"), Color("b59aff")]

var _origin := PackedFloat64Array()
var _layers := []
var _pitch_preview := false
var _has_heights := false
var _low := 0.0
var _span := 0.0
var _master: Node
var _revision := 0
var _station_revision := 0
var _builds := 0
var _range_scans := 0
var _surface_budget_us := 2000

var highlight_changes: bool = false:
	set(value):
		highlight_changes = value
		for layer in _layers:
			layer._highlight = value
			if not value:
				layer._highlight_ids.clear()
				layer.get_node("Gold")._clear()

var _cursors := {}
var _cursors_dirty := false
var _draft_eye_y := INF

func set_remote_cursor(player: int, sample: Dictionary) -> void:
	if not sample:
		clear_remote_cursor(player)
	elif _cursors.get(player) != sample:
		_cursors[player] = sample.duplicate()
		_cursors_dirty = true

func clear_remote_cursor(player: int) -> void:
	if _cursors.erase(player):
		_cursors_dirty = true

func _draw_cursors() -> void:
	_cursors_dirty = false
	for layer in _layers:
		var drawing = layer._source._state.get("collaboration")
		if drawing:
			layer.get_node("Cursors")._cursors(_cursors, drawing.key, layer._floor_z * 0.1)

# The import matcher requires one-to-one correspondence. For display only,
# collapse repeated straight shots between the same named nodes. Keep every
# original index so coverage applies to all copies in either direction.
static func _survey(doc: Sketch) -> Dictionary:
	var survey := Sketch.new()
	survey.positions = doc.positions
	survey.surveyed = doc.surveyed
	var ids := {}
	var seen := {}
	for i in doc.paths.size():
		var p := doc.paths[i]
		if p.style != "centreline" or p._elevation_centreline:
			continue
		if p.points.size() == 2:
			var key := [p.start, p.finish, p.tail, p.head] if p.start < p.finish else [p.finish, p.start, p.head, p.tail]
			if seen.has(key):
				ids[i] = seen[key]
				continue
			seen[key] = survey.paths.size()
		ids[i] = survey.paths.size()
		survey.paths.append(p)
	return {"doc": survey, "ids": ids}

# A changed equate at a junction can leave a terminal shot unmatched.
# Only accept a unique full station name on both sides and a directed
# displacement agreeing within 5 cm. Never change either survey.
static func _ends(survey: Sketch) -> Dictionary:
	var ends := {}
	for i in survey.paths.size():
		var p := survey.paths[i]
		if not Match._eligible(p):
			continue
		for label in [p.tail, p.head]:
			ends[label] = -1 if ends.has(label) else i
	return ends

static func _terminal_matches(base: Sketch, ends: Dictionary, detail: Sketch, hits: Dictionary) -> void:
	var used := {}
	for id in hits.values():
		used[id] = true
	var tips := _ends(detail)
	for label in tips:
		var i: int = tips[label]
		var j: int = ends.get(label, -1)
		if i < 0 or j < 0 or hits.has(i) or used.has(j) or "." not in label:
			continue
		var a := detail.paths[i]
		var b := base.paths[j]
		var u := Match._vector(detail, a.start, a.finish)
		var v := Match._vector(base, b.start, b.finish)
		if (a.tail == label) != (b.tail == label):
			v = -v
		if u.distance_to(v) <= 0.5 and u.dot(v) > 0.95 * maxf(u.length_squared(), v.length_squared()):
			hits[i] = j
			used[j] = true

const Budget = preload("build_budget.gd")
var _building: Budget
var _budget: Budget # Only set on the private staging view.

## Await a complete replacement. The existing view stays live until publication.
## A newer request or a departing source cancels this one. Edits restart it.
func rebuild_progressive(sources: Array, master: Node) -> bool:
	if _building:
		_building._cancel()
	var inputs := sources.duplicate()
	if master and not inputs.has(master):
		inputs.append(master)
	while is_inside_tree():
		for source in inputs:
			if not is_instance_valid(source) or not source.is_inside_tree():
				return false
		var budget := Budget.new(get_tree(), inputs)
		_building = budget
		var stage = get_script().new()
		stage._budget = budget
		stage._pitch_preview = _pitch_preview
		stage.process_mode = Node.PROCESS_MODE_DISABLED
		stage.hide()
		add_child(stage)
		var hidden := {}
		for layer in _layers:
			if not layer.visible:
				hidden[layer._source] = true
		await stage._construct(inputs, master, hidden)
		if _building == budget:
			_building = null
		if budget._cancelled or not is_inside_tree():
			stage.free()
			return false
		for layer in _layers:
			var was_visible := not hidden.has(layer._source)
			if layer.visible != was_visible:
				budget._dirty = true
		if budget._dirty:
			stage.free()
			continue
		$Labels._reset()
		_retire(_layers)
		_master = master
		_origin = stage._origin
		_low = stage._low
		_span = stage._span
		_has_heights = stage._has_heights
		_range_scans += stage._range_scans
		_layers = stage._layers
		for layer in _layers:
			layer._highlight = highlight_changes
			layer.reparent(self, false)
		stage.free()
		_cursors_dirty = true
		_builds += 1
		return true
	return false

# Retiring thousands of cached strokes and mesh instances in the swap
# frame can cost as much as a headset frame in its own right.
func _retire(layers: Array) -> void:
	if not layers:
		return
	for layer in layers:
		layer.hide()
		layer.process_mode = Node.PROCESS_MODE_DISABLED
		layer._doc.geometry_committed.disconnect(layer._queue_changes)
	await get_tree().process_frame
	var deadline := Time.get_ticks_usec() + Budget._SLICE_US
	for layer in layers:
		for groups in [layer._paths, layer._surfaces, layer._symbols]:
			groups._by_id.clear()
			while groups._groups:
				var group = groups._groups.pop_back()
				if group.node != groups._root:
					group.node.free()
				if Time.get_ticks_usec() >= deadline:
					await get_tree().process_frame
					deadline = Time.get_ticks_usec() + Budget._SLICE_US
		# These per-path tables can be larger than the meshes themselves.
		for cache in [layer._ends, layer._levels, layer._labels, layer._notes,
				layer._stations, layer._station_nodes, layer._station_colours, layer._legs]:
			cache.clear()
			if Time.get_ticks_usec() >= deadline:
				await get_tree().process_frame
				deadline = Time.get_ticks_usec() + Budget._SLICE_US
		layer.free()

func _rebuild(sources: Array, master: Node) -> void:
	if _building:
		_building._cancel()
	_builds += 1
	$Labels._reset()
	var hidden := {}
	for layer in _layers:
		if not layer.visible:
			hidden[layer._source] = true
		layer.free()
	_layers.clear()
	_construct(sources, master, hidden)

func _construct(sources: Array, master: Node, hidden: Dictionary) -> void:
	_master = master
	_has_heights = false
	_low = 0.0
	_span = 0.0
	_origin = PackedFloat64Array()
	if sources.is_empty():
		return
	var anchor: Node = master
	if not anchor:
		for source in sources:
			if not source._state.doc.paths.is_empty():
				anchor = source
				break
	if not anchor:
		return
	var reference: Sketch = anchor._state.doc
	_origin = reference.offset.duplicate()
	# Filter before range, matching and mesh work in both build paths.
	sources = sources.filter(func(source): return reference._can_overlay(source._state.doc))
	_range(sources)
	# More recently opened detail drawings get first claim on shared shots.
	var order := sources.duplicate()
	order.reverse()
	if master:
		order.erase(master)
		order.append(master)
	var base := _survey(master._state.doc) if master else {}
	var ends := _ends(base.doc) if master else {}
	# In the standalone editor use its current library and per-sketch style.
	# An independent OpenSketch (e.g. XR) also works without the editor or XML styles.
	var directory := ProjectSettings.globalize_path("res://").path_join("../tunnelx/symbols").simplify_path()
	for source in order:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		var parent: Node = source.get_parent()
		var editor := parent.owner if parent and parent.name == "OpenSketches" else null
		var plan = editor.get_node_or_null("%PlanSymbols") if editor else null
		var styles := preload("../xml/symbol_styles.gd").new()
		var library_path: String = plan._styles._directory if plan else directory
		if styles._directory != library_path:
			if _budget:
				var task := WorkerThreadPool.add_task(styles._load_directory.bind(library_path))
				_budget._tasks.append(task)
				await _budget._wait(task)
				if _budget._dirty or _budget._cancelled:
					return
			else:
				styles._load_directory(library_path)
		var active: bool = plan != null and editor.get_node("%sketches")._editing != null and source._state.doc == editor.document
		styles._active = plan._styles._active if active else source._state.get("style", "base250")
		styles._mapping = source._state.get("mapping", plan._styles._mapping if active else {})
		var doc: Sketch = source._state.doc
		var offset := _offset(doc)
		var matches := _matches(source, base, ends)
		var layer := Presentation.instantiate()
		add_child(layer, true)
		var colour: Color = Color("7296bf") if source == master else _COLOURS[_layers.size() % _COLOURS.size()]
		layer._budget = _budget
		if _pitch_preview:
			layer._pitch = preload("pitch_levels.gd").new()
		await layer._build(source, offset, matches, colour, (_low - 1.0 - offset.y) * 10.0, styles)
		if _budget and (_budget._dirty or _budget._cancelled):
			return
		layer.visible = not hidden.has(source)
		layer._highlight = highlight_changes
		_layers.append(layer)
	_cursors_dirty = true
	_materials()
	await _mask()
	for layer in _layers:
		layer._budget = null

func _matches(source: Node, base: Dictionary, ends: Dictionary) -> Dictionary:
	var doc: Sketch = source._state.doc
	var matches := {}
	if _master == source:
		matches = base.ids
	elif _master:
		var detail := _survey(doc)
		var hits := Match.match_paths(base.doc, detail.doc)
		_terminal_matches(base.doc, ends, detail.doc, hits)
		for i in detail.ids:
			if hits.has(detail.ids[i]):
				matches[i] = hits[detail.ids[i]]
	return matches

func _range(sources: Array) -> void:
	_range_scans += 1
	_has_heights = false
	_low = 0
	_span = 0
	# Compare metres in the common frame before narrowing offsets to Vector3.
	# Keep the diagnostic plane out of the survey depth scale.
	var low := INF
	var high := -INF
	for source in sources:
		var doc: Sketch = source._state.doc
		var dz := doc.offset[2] - _origin[2] if _origin.size() == 3 and doc.offset.size() == 3 else 0.0
		for height in doc.heights.values():
			var z: float = dz + height * 0.1
			low = minf(low, z)
			high = maxf(high, z)
	if is_finite(low):
		_has_heights = true
		_low = low
		_span = high - low

func _materials() -> void:
	for layer in _layers:
		if layer._pitch:
			var offset: PackedFloat64Array = layer._doc.offset
			var phase := fposmod(offset[2], 2.0) if offset.size() == 3 else 0.0
			layer.get_node("Areas").material_override.set_shader_parameter("pitch_phase", phase)
		for child in ["Areas", "Centreline"]:
			var material: ShaderMaterial = layer.get_node(child).material_override
			material.set_shader_parameter("low", _low - layer.position.y)
			material.set_shader_parameter("span", _span)

func _mask() -> void:
	if not _budget:
		$Labels._reset()
	var covered := {}
	for layer in _layers:
		if layer.visible:
			await layer._mask(covered)
			if _budget and (_budget._dirty or _budget._cancelled):
				return
		layer._bounds_now()

func _bounds(visible_only := true, except: Node = null) -> AABB:
	var result := AABB()
	for layer in _layers:
		if layer._source == except or (visible_only and not layer.visible) or layer._bounds.size == Vector3.ZERO:
			continue
		result = result.merge(layer._bounds) if result.size != Vector3.ZERO else layer._bounds
	return result

# The editor may deliver many settled operations between rendered frames.
# Each SpatialView drains its own ID sets and only reads the latest document.
func _process(_delta: float) -> void:
	var rematch := false
	var range_changed := false
	var changed := false
	var annotations := false
	for layer in _layers.duplicate():
		# An import can move an already drawn sketch out of this fixed frame.
		# As with opening a new source, Refresh admits newly compatible layers.
		var outside: bool = layer._origin_dirty and layer._doc.offset != _origin and (
				not layer._doc._has_grid() or not layer._doc._within_range(_origin))
		if outside or not is_instance_valid(layer._source) or not layer._source.is_inside_tree():
			if layer._source == _master:
				_master = null
			_layers.erase(layer)
			layer.free()
			annotations = true
			range_changed = true
			rematch = true
			continue
		if layer._pitch_dirty:
			layer._update_pitch()
		if layer._appearance != layer._source._state.get("appearance", 0):
			layer._restyle()
			rematch = true
			annotations = true
		layer._surfaces._sync_material()
		layer._paths._sync_material()
		layer._symbols._sync_material()
		if layer._origin_dirty:
			layer._origin_dirty = false
			layer.position = _offset(layer._doc)
			range_changed = true
			annotations = true
			rematch = true
		if layer._pending:
			if layer._range_changed(_low, _low + _span):
				range_changed = true
	if range_changed:
		_range(_layers.map(func(layer): return layer._source))
		_materials()
		for layer in _layers:
			layer._set_floor((_low - 1.0 - layer.position.y) * 10.0)
	for layer in _layers:
		layer._sync_scans(range_changed or not layer._pending.is_empty())
		if layer._pending:
			for id in layer._pending:
				var path: Sketch.OnePath = layer._doc._paths_by_id.get(id)
				if layer._legs.has(id) or (path and path.style == "centreline"):
					rematch = true
					break
			if layer._update_paths():
				annotations = true
			layer._bounds_now()
			changed = true
	if rematch:
		if not is_instance_valid(_master) or not _master.is_inside_tree():
			_master = null
		var base := _survey(_master._state.doc) if _master else {}
		var ends := _ends(base.doc) if _master else {}
		for layer in _layers:
			layer._survey(_matches(layer._source, base, ends))
		_mask()
		_station_revision += 1
		changed = true
	# A stationary remote draft follows this viewer as they change height.
	if _cursors:
		var camera := get_viewport().get_camera_3d()
		var eye_y := INF
		if camera and camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
			eye_y = to_local(camera.get_camera_transform().origin).y
		if eye_y != _draft_eye_y:
			_draft_eye_y = eye_y
			for sample in _cursors.values():
				if sample.has("anchor"):
					_cursors_dirty = true
					break
	if _cursors_dirty or (range_changed and _cursors):
		_draw_cursors()
	if annotations:
		$Labels._reset()
	var deadline := Time.get_ticks_usec() + _surface_budget_us
	for layer in _layers:
		if layer._retired or layer._faces or layer._surfaces._dirty:
			layer._update_surfaces(deadline)
			layer._bounds_now()
			changed = true
	if changed:
		_revision += 1

func _offset(doc: Sketch) -> Vector3:
	if _origin.size() != 3 or doc.offset.size() != 3:
		return Vector3.ZERO
	return Vector3(doc.offset[0] - _origin[0], doc.offset[2] - _origin[2], _origin[1] - doc.offset[1])
