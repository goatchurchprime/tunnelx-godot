extends Node3D

const Sketch = preload("../document/sketch.gd")
const Areas = preload("../geometry/areas.gd")
const AreaFill = preload("../rendering/area_fill.gd")

const Budget = preload("build_budget.gd")
var _budget: Budget
var _bounds := AABB()
var _leg_points := PackedVector3Array()
var _leg_ids := PackedInt32Array()
# Only real endpoints are survey stations. Bends are rendering vertices.
var _labels := {}
var _stations := {}
var _station_colours := {}
var _station_cells := {}
var _station_nodes := {}
var _near_nodes := {}
var _leaders := {}
var _link_ids := {}
var _links_dirty := false
var _notes := []
var _colour: Color
var _without_z := 0
var _drawn := 0
var _source: Node
var _highlight_ids := {}
var _highlight := false

# Use the same layer-local elevation and gradient as the passage shader.
func _label_colour(point: Vector3, subset: Color) -> Color:
	var material: ShaderMaterial = $Areas.material_override
	if not material.get_shader_parameter("by_depth"):
		return subset
	var ramp: GradientTexture1D = material.get_shader_parameter("ramp")
	var low: float = material.get_shader_parameter("low")
	var span: float = material.get_shader_parameter("span")
	return ramp.gradient.sample(clampf((point.y - low) / span, 0.0, 1.0) if span > 0 else 0.5)

static func _lines(points: PackedVector3Array, colour: Color) -> ArrayMesh:
	if points.is_empty():
		return null
	var colours := PackedColorArray()
	colours.resize(points.size())
	colours.fill(colour)
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, data)
	return mesh

# Interpolate along the path exactly as for a sloping area boundary.
static func _append(points: PackedVector3Array, stroke: Sketch.OnePath, a: float, b: float) -> void:
	var curve := stroke._curve()
	var length := 0.0
	for i in range(1, curve.size()):
		length += curve[i - 1].distance_to(curve[i])
	var previous := Vector3(curve[0].x, a, curve[0].y) * 0.1
	var distance := 0.0
	for i in range(1, curve.size()):
		var p := curve[i]
		distance += curve[i - 1].distance_to(p)
		# A vertical pitch can have zero length in plan.
		var t := distance / length if length else float(i) / (curve.size() - 1)
		var next := Vector3(p.x, lerpf(a, b, t), p.y) * 0.1
		points.append(previous)
		points.append(next)
		previous = next

# Keep ordinary edit batches inline. A full drawing has hundreds of each.
const _PARALLEL_LAYOUT := 32
const LabelLayout = preload("../rendering/label_layout.gd")
const SymbolInk = preload("../rendering/symbol_ink.gd")
const Groups = preload("mesh_groups.gd")
var _paths: Groups
var _surfaces: Groups
var _symbols: Groups
var _doc: Sketch
var _styles
var _appearance := 0
var _floor_z: float
var _missing := {}
var _floor_paths := {}
var _floor_faces := {}
var _ends := {}
var _levels := {}
var _legs := {}
var _pending := {}
var _retired := {}
var _faces := {}
var _origin_dirty := false
var _note_index := {}
const PitchLevels = preload("pitch_levels.gd")
var _pitch: PitchLevels
var _pitch_dirty := false
var _face_builds := 0
var _path_updates := 0

func _build(source: Node, offset: Vector3, matches: Dictionary, colour: Color, fallback_z: float, styles) -> void:
	_source = source
	position = offset
	_colour = colour
	_doc = source._state.doc
	_styles = styles
	_appearance = source._state.get("appearance", 0)
	_floor_z = fallback_z
	_levels = _doc.heights.duplicate()
	_paths = Groups.new($Paths, 128)
	_surfaces = Groups.new($Areas, 16, true)
	_symbols = Groups.new($Symbols, 128)
	for path in _doc.paths:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		_pending[path._path_id] = true
	# Snapshot contours on the main thread. Workers never touch a sketch,
	# its curve caches, or the scene. Each owns one fixed array slot at a time.
	var faces := _doc._areas
	if not _doc._areas_ready:
		if _budget:
			faces = []
			_budget._snapshots.append(faces)
			var seen := {}
			for i in _doc.paths.size():
				if Time.get_ticks_usec() >= _budget._deadline:
					if not await _budget._next_frame():
						return
				Areas._scan_path(_doc, i, seen, faces, false)
			faces.sort_custom(Areas._earlier)
		else:
			faces = Areas._snapshot(_doc)
	if _pitch:
		_pitch._build(_doc, faces)
	var surfaces: Array[PackedVector3Array] = []
	for face in faces:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		if face.effect == 0:
			surfaces.append(_surface_contour(face))
	var task := -1
	if surfaces:
		task = WorkerThreadPool.add_group_task(_triangulate_at.bind(surfaces), surfaces.size(), mini(4, surfaces.size()))
		if _budget:
			_budget._group = task
	await _update_paths()
	if not _budget or not (_budget._dirty or _budget._cancelled):
		await _survey(matches)
	if task != -1:
		if _budget:
			await _budget._wait(task, true)
		else:
			WorkerThreadPool.wait_for_group_task_completion(task)
	if _budget and (_budget._dirty or _budget._cancelled):
		return
	# Preserve drawing order, group membership and synchronous publication.
	var index := 0
	for face in faces:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		if face.effect == 0:
			if _pitch:
				_curtains(face, surfaces[index])
			_surfaces._put(face.get_instance_id(), surfaces[index], _tint(face))
			index += 1
		if not _budget and not _doc._areas_ready:
			face.free()
	await _surfaces._upload(_budget)
	_bounds_now()
	_doc.geometry_committed.connect(_queue_changes)

func _queue_changes(paths: PackedInt64Array, removed: PackedInt64Array,
		changed: PackedInt64Array, moved: bool) -> void:
	if _pitch:
		_pitch_dirty = true
	for id in paths:
		_pending[id] = true
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		if _indexed_scans and (moved or _scan_links.has(id) or (path and path.style == "connective")):
			_indexed_scans = false
		if path:
			for face in [path.kaleft, path.karight]:
				if face:
					_recolour(face)
		if _highlight and is_visible_in_tree() and $Paths.visible:
			_highlight_ids[id] = true
	for id in removed:
		_faces.erase(id)
		_retired[id] = true
	for id in changed:
		_retired[id] = true
		_faces[id] = true
	_origin_dirty = _origin_dirty or moved

func _survey(matches: Dictionary) -> void:
	_leg_points.clear()
	_leg_ids.clear()
	_labels.clear()
	_legs.clear()
	var inks := {}
	for path in _doc.paths:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		if path.style != "centreline" or path._elevation_centreline:
			continue
		_legs[path._path_id] = true
		var known := _doc.heights.has(path.start) and _doc.heights.has(path.finish)
		# A station inherits its visible leg's subset, independently of
		# the depth ramp. Most legs in a survey share the same subset list.
		if known and not inks.has(path._subsets):
			var rule: Dictionary = _styles._lookup(path, "labels", "default")
			var colour: Color = _styles._colour(rule.get("labelcolour", ""), Color.BLACK)
			inks[path._subsets] = _ink(path, _styles, colour)
		if known and path.tail:
			_labels[_leg_points.size()] = [path.tail, inks[path._subsets], path.start]
		_stroke(_leg_points, path, known)
		if known and path.head:
			_labels[_leg_points.size() - 1] = [path.head, inks[path._subsets], path.finish]
		for segment in path.points.size() - 1:
			_leg_ids.append(matches.get(path._index, -1) if known else -1)

func _stroke(out: PackedVector3Array, path: Sketch.OnePath, known: bool) -> void:
	var a: float = _doc.heights[path.start] if known else _floor_z
	var b: float = _doc.heights[path.finish] if known else _floor_z
	var step := path._index + 1
	if _pitch and _pitch._banks.has(step):
		var z: Vector2 = _pitch._banks[step]
		a = z.x
		b = z.y
	var start := out.size()
	_append(out, path, a, b)
	if _pitch and path.style == "pitchbound":
		# Short horizontal whiskers point to the authored downhill side.
		var along := 0.125
		for i in range(start, out.size(), 2):
			var v := out[i + 1] - out[i]
			var length := Vector2(v.x, v.z).length()
			if length == 0:
				continue
			while along < length:
				var at := out[i] + v * (along / length)
				out.append(at)
				out.append(at + Vector3(-v.z, 0, v.x) * (0.25 / length))
				along += 0.5
			along -= length

# Append the ribbon to the lower face after plan triangulation. It then
# shares that face's subset, visibility, depth shader and picking mesh.
func _curtains(face: Sketch.OneArea, triangles: PackedVector3Array) -> void:
	for edge in face.boundary:
		if edge >= 0 or not _pitch._drops.has(-edge):
			continue
		var path := _doc.paths[-edge - 1]
		var upper: Vector2 = _pitch._banks[-edge]
		var lower: Vector2 = _pitch._banks[edge]
		var top := PackedVector3Array()
		var bottom := PackedVector3Array()
		_append(top, path, upper.x, upper.y)
		_append(bottom, path, lower.x, lower.y)
		for i in range(0, top.size(), 2):
			var a := top[i].y - bottom[i].y
			var b := top[i + 1].y - bottom[i + 1].y
			# Inconsistent station evidence can invert part of a drop.
			# Meet at the crossing instead of drawing overlapping triangles.
			if a * b < 0:
				var cross := top[i].lerp(top[i + 1], a / (a - b))
				triangles.append_array(PackedVector3Array([top[i], bottom[i], cross,
						cross, bottom[i + 1], top[i + 1]]))
				continue
			if a != 0:
				triangles.append_array(PackedVector3Array([top[i], bottom[i], top[i + 1]]))
			if b != 0:
				triangles.append_array(PackedVector3Array([top[i + 1], bottom[i], bottom[i + 1]]))

func _bounds_now() -> void:
	var bounds := AABB()
	var first := true
	for root in [$Centreline, $Paths, $Areas, $Symbols]:
		for item in [root] + root.get_children():
			if item.mesh:
				bounds = item.mesh.get_aabb() if first else bounds.merge(item.mesh.get_aabb())
				first = false
	_bounds = AABB(bounds.position + position, bounds.size)

# Use the same contour and tessellator as AreaFill._surface_mesh. The
# editor's subset visibility, stripe and detail caches are view-local.
func _surface_contour(face: Sketch.OneArea) -> PackedVector3Array:
	_face_builds += 1
	var id := face.get_instance_id()
	_floor_faces.erase(id)
	var contour := AreaFill._contour_levels(_doc, face.boundary, _pitch._banks if _pitch else {})
	if not contour:
		_floor_faces[id] = true
		for point in face.points:
			contour.append(Vector3(point.x, _floor_z, point.y))
	return contour

static func _triangulate_at(index: int, surfaces: Array[PackedVector3Array]) -> void:
	surfaces[index] = _triangulate(surfaces[index])

static func _triangulate(contour: PackedVector3Array) -> PackedVector3Array:
	var points := PackedVector3Array()
	if contour.size() >= 3:
		AreaFill._append_surface(points, contour)
	for i in points.size():
		points[i] *= 0.1
	return points

func _tint(face: Sketch.OneArea) -> Color:
	return _styles._area_colour(_styles._area_key(face, _doc.paths))

func _recolour(face: Sketch.OneArea) -> void:
	var id := face.get_instance_id()
	var group = _surfaces._by_id.get(id)
	if group:
		var tint := _tint(face)
		if group.parts[id].colour != tint:
			group.parts[id].colour = tint
			_surfaces._dirty[group] = true

# Reuse the contours and normals. Only annotations need fresh layout.
func _restyle() -> void:
	var state: Dictionary = _source._state
	_appearance = state.appearance
	_styles._active = state.style
	_styles._mapping = state.mapping
	for face in _doc._areas:
		_recolour(face)
	for path in _doc.paths:
		if path._symbols or path._label:
			_pending[path._path_id] = true

# The experimental solve is still global within one drawing. Compare by
# stable IDs so inserting a path need not rebuild all later mesh groups.
func _update_pitch() -> void:
	_pitch_dirty = false
	var previous := _pitch
	_pitch = PitchLevels.new()
	_pitch._build(_doc, _doc._areas)
	for path in _doc.paths:
		if path.style == "centreline":
			continue
		var id := path._path_id
		var old: int = previous._steps.get(id, 0)
		var step := path._index + 1
		if previous._banks.get(old) == _pitch._banks.get(step) and previous._banks.get(-old) == _pitch._banks.get(-step) \
				and previous._drops.has(old) == _pitch._drops.has(step):
			continue
		_pending[id] = true
		for face in [path.kaleft, path.karight]:
			if face and face.effect == 0:
				_faces[face.get_instance_id()] = true

func _surface(face: Sketch.OneArea) -> void:
	if face.effect == 0:
		var triangles := _triangulate(_surface_contour(face))
		if _pitch:
			_curtains(face, triangles)
		_surfaces._put(face.get_instance_id(), triangles, _tint(face))

func _set_floor(z: float) -> void:
	if z == _floor_z:
		return
	_floor_z = z
	_links_dirty = true
	_pending.merge(_floor_paths)
	for id in _floor_faces:
		if _doc._areas_ready:
			if not _retired.has(id):
				_retired[id] = true
				_faces[id] = true
		elif _surfaces._by_id.has(id):
			# An unedited source has no live face objects.
			var part: Dictionary = _surfaces._by_id[id].parts[id]
			for i in part.points.size():
				part.points[i].y = z * 0.1
			_surfaces._dirty[_surfaces._by_id[id]] = true

func _update_surfaces(deadline: int) -> void:
	# Drop stale picking geometry once, even when replacement takes several frames.
	for id in _retired:
		_surfaces._remove(id)
		_floor_faces.erase(id)
	_retired.clear()
	var finished := PackedInt64Array()
	for id in _faces:
		var face := instance_from_id(id) as Sketch.OneArea
		if face:
			_surface(face)
		finished.append(id)
		if Time.get_ticks_usec() >= deadline:
			break
	for id in finished:
		_faces.erase(id)
	_surfaces._flush()

# Compare only committed IDs with their last rendered positions. Initial builds
# and fallback-plane changes also populate _pending, but never _highlight_ids.
func _update_paths() -> bool:
	var previous := {}
	for id in _highlight_ids:
		var group = _paths._by_id.get(id)
		if group:
			previous[id] = group.parts[id].points
	# Snapshot only annotation inputs. The layer owns its style library.
	# Both tasks read the style definitions, only the symbol task populates
	# the sketch cache. Each task writes to its own result dictionary.
	var annotations: Array[Sketch.OnePath] = []
	var texts := {}
	var symbol_parts := {}
	for id in _pending:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return false
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		if not path or not (path._symbols or (path.style == "connective" and path._label)):
			continue
		annotations.append(path)
		var input := {"points": path.points, "_subsets": path._subsets,
				"_symbols": path._symbols, "_label": path._label}
		if path._symbols:
			symbol_parts[id] = input
		if path.style == "connective" and path._label:
			texts[id] = input
	var tasks := PackedInt64Array()
	if texts.size() >= _PARALLEL_LAYOUT:
		tasks.append(WorkerThreadPool.add_task(_layout_texts.bind(texts, _styles), true))
	else:
		_layout_texts(texts, _styles)
	if symbol_parts.size() >= _PARALLEL_LAYOUT:
		tasks.append(WorkerThreadPool.add_task(_layout_symbols.bind(symbol_parts, _styles), true))
	else:
		_layout_symbols(symbol_parts, _styles)
	if _budget:
		_budget._tasks.append_array(tasks)
	var notes_changed := await _update_strokes()
	for task in tasks:
		if _budget:
			await _budget._wait(task)
		else:
			WorkerThreadPool.wait_for_task_completion(task)
	if _budget and (_budget._dirty or _budget._cancelled):
		return false
	for path in annotations:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return false
		var id := path._path_id
		if not _doc.heights.has(path.start):
			_floor_paths[id] = true
		if _annotation(path, texts.get(id, {}), symbol_parts.get(id, [])):
			notes_changed = true
	_pending.clear()
	if _links_dirty and not notes_changed:
		_show_links(_near_nodes, _leaders)
	await _paths._upload(_budget)
	if _highlight and is_visible_in_tree() and $Paths.visible:
		for id in _highlight_ids:
			var group = _paths._by_id.get(id)
			var old: PackedVector3Array = previous.get(id, PackedVector3Array())
			var points: PackedVector3Array = group.parts[id].points if group else PackedVector3Array()
			if points != old and not _reversed(points, old):
				$Gold._flash(id, points if points else old)
	_highlight_ids.clear()
	await _symbols._upload(_budget)
	return notes_changed

func _update_strokes() -> bool:
	var notes_changed := false
	_path_updates += _pending.size()
	for id in _pending:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return false
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		if _link_ids.has(id) or (path and path.style == "connective" and
				(_near_nodes.has(path.start) or _near_nodes.has(path.finish))):
			_links_dirty = true
		_missing.erase(id)
		_floor_paths.erase(id)
		_ends.erase(id)
		_symbols._remove(id)
		if _note_index.has(id):
			var index: int = _note_index[id]
			_note_index.erase(id)
			var last: Dictionary = _notes.pop_back()
			if index < _notes.size():
				_notes[index] = last
				_note_index[last.path_id] = index
			notes_changed = true
		if not path:
			_paths._remove(id)
			continue
		_ends[id] = [path.start, path.finish]
		if path.style in ["connective", "invisible"] or path._elevation_centreline:
			_paths._remove(id)
			continue
		var known := _doc.heights.has(path.start) and _doc.heights.has(path.finish)
		if not known:
			_missing[id] = true
			_floor_paths[id] = true
		if path.style == "centreline":
			_paths._remove(id)
		else:
			var points := PackedVector3Array()
			_stroke(points, path, known)
			_paths._put(id, points, Color("e7f5ff"))
	_without_z = _missing.size()
	return notes_changed

# Prefer the mapped fontcolours label ink. Survey subsets often have no
# colour rule at all, so derive a repeatable hue from their name.
func _ink(path: Sketch.OnePath, styles, colour: Color) -> Color:
	var tags: Array = styles._attributes(path)
	if tags:
		if colour != Color.BLACK:
			return colour
		return Color(styles._area_colour(tags.back()), 1.0)
	if path._subsets.is_empty():
		return Color.WHITE if colour == Color.BLACK else colour
	var tag := path._subsets[-1]
	if AreaFill._SUBSETS.has(tag):
		return Color(AreaFill._SUBSETS[tag])
	return Color.from_hsv((tag.hash() % 360) / 360.0, 0.57, 1.0)

static func _layout_texts(texts: Dictionary, styles) -> void:
	if texts.is_empty():
		return
	var layout := LabelLayout.new()
	for id in texts:
		texts[id] = layout._layout(texts[id], texts[id]._label, styles)

static func _layout_symbols(symbol_parts: Dictionary, styles) -> void:
	for id in symbol_parts:
		symbol_parts[id] = SymbolInk._preview(id, symbol_parts[id], styles, [])

func _annotation(path: Sketch.OnePath, item: Dictionary, parts: Array) -> bool:
	var id := path._path_id
	var height: float = _doc.heights.get(path.start, _floor_z)
	if _pitch and _pitch._banks.has(path._index + 1):
		height = _pitch._banks[path._index + 1].x
	height *= 0.1
	if path._symbols:
		var ink := PackedVector3Array()
		for part in parts:
			var line: PackedVector2Array = part.points
			for i in range(0 if part.filled else 1, line.size()):
				ink.append(Vector3(line[i - 1].x * 0.1, height, line[i - 1].y * 0.1))
				ink.append(Vector3(line[i].x * 0.1, height, line[i].y * 0.1))
		_symbols._put(id, ink, Color("ffe496"))
	if not item:
		return false
	var anchor := path.points[0]
	var lines := PackedStringArray()
	for line in item.lines:
		# A camera-facing, size-clamped billboard cannot represent a plan
		# scale or north direction. Keep the diagram and its captions together.
		if line.has("parts"):
			return false
		lines.append(line.text)
	var area: Dictionary = _styles._lookup(path, "labels", "area")
	var em: float = item.factor * LabelLayout._EM
	_note_index[id] = _notes.size()
	_notes.append({"id": path.get_instance_id(), "path_id": id, "text": "\n".join(lines), "font": item.font,
			"colour": _ink(path, _styles, item.colour), "point": Vector3(anchor.x * 0.1, height, anchor.y * 0.1),
			"align": Vector2(path._label.x + 1, 1 - path._label.y) * 0.5,
			"extent": item.rect.size / em, "metres": em * 0.1,
			"major": path._label.style == "area" or em >= float(area.get("size", LabelLayout._SIZES.area))})
	return true

func _mask(covered: Dictionary) -> void:
	_indexed_scans = false
	_stations.clear()
	_station_colours.clear()
	_station_cells.clear()
	_station_nodes.clear()
	var points := PackedVector3Array()
	for i in _leg_ids.size():
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		if not covered.has(_leg_ids[i]):
			for end in range(2 * i, 2 * i + 2):
				points.append(_leg_points[end])
				if _labels.has(end):
					var station: String = _labels[end][0]
					_stations[station] = _leg_points[end]
					_station_colours[station] = _labels[end][1]
					_station_nodes[station] = _labels[end][2]
	# Claim after drawing so every segment of the same shot survives together.
	for id in _leg_ids:
		if _budget and Time.get_ticks_usec() >= _budget._deadline:
			if not await _budget._next_frame():
				return
		if id >= 0:
			covered[id] = true
	_drawn = points.size() / 2
	$Centreline.mesh = _lines(points, _colour)

# Deleting or moving a path can remove an old extreme. Only rescan the
# height range when a changed endpoint could actually change that range.
func _range_changed(low: float, high: float) -> bool:
	var nodes := {}
	for id in _pending:
		for node in _ends.get(id, []):
			nodes[node] = true
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		if path:
			nodes[path.start] = true
			nodes[path.finish] = true
	var rescan := false
	for node in nodes:
		var old = _levels.get(node)
		var next = _doc.heights.get(node)
		if old == next:
			continue
		if old != null:
			var z: float = old * 0.1 + position.y
			if z <= low + 0.0001 or z >= high - 0.0001:
				rescan = true
		if next != null:
			var z: float = next * 0.1 + position.y
			if z < low or z > high or _levels.is_empty():
				rescan = true
			_levels[node] = next
		else:
			_levels.erase(node)
	return rescan

static func _reversed(points: PackedVector3Array, old: PackedVector3Array) -> bool:
	if points.size() != old.size():
		return false
	for i in points.size():
		if not points[i].is_equal_approx(old[-1-i]):
			return false
	return true

# Only inspect the incidence rings of nearby, unmasked stations. A text
# Connective is drawn with its visible note even when neither end is surveyed.
func _clear_links() -> void:
	_links_dirty = false
	_near_nodes = {}
	_leaders = {}
	_link_ids.clear()
	$Connectives.mesh = null

func _show_links(nodes: Dictionary, leaders: Dictionary) -> void:
	if not _links_dirty and nodes == _near_nodes and leaders == _leaders:
		return
	_links_dirty = false
	_near_nodes = nodes
	_leaders = leaders
	_link_ids.clear()
	var ids := leaders.duplicate()
	for node in nodes:
		if not _doc._nodes.has(node):
			continue
		for index in _doc._nodes[node]._indices():
			var path: Sketch.OnePath = _doc.paths[index]
			if path.style == "connective" and not path._label.get("text", ""):
				ids[path._path_id] = true
	var points := PackedVector3Array()
	for id in ids:
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		if not path or path.style != "connective" or path._symbols or path._frame_xml \
				or path._area_signal or path._elevation_path or path._elevation_centreline:
			continue
		_link_ids[id] = true
		var known := _doc.heights.has(path.start) and _doc.heights.has(path.finish)
		if leaders.has(id):
			var line := PackedVector3Array()
			_stroke(line, path, known)
			_dotted(points, line, leaders[id])
		else:
			_stroke(points, path, known)
	$Connectives.mesh = _lines(points, Color("89c954"))

# Carry the dot spacing through bends. Centre dots on both endpoints and
# cap the work for long label paths that extend far outside the viewport.
static func _dotted(out: PackedVector3Array, line: PackedVector3Array, spacing: float) -> void:
	var total := 0.0
	for i in range(0, line.size(), 2):
		total += line[i].distance_to(line[i + 1])
	if total <= spacing:
		out.append_array(line)
		return
	var interval := total / clampi(roundi(total / spacing), 2, 256)
	var radius := interval * 0.18
	var centre := 0.0
	for i in range(0, line.size(), 2):
		var a := line[i]
		var b := line[i + 1]
		var length := a.distance_to(b)
		if length == 0:
			continue
		while centre - radius < length:
			out.append(a.lerp(b, maxf(0, centre - radius) / length))
			out.append(a.lerp(b, minf(length, centre + radius) / length))
			if centre + radius > length:
				break
			centre += interval
		centre -= length

const Scan = preload("../editing/scan.gd")
const _SCAN_SHADER = preload("../editor/scan.gdshader")
var _scan_sheet := QuadMesh.new()
var _scan_revision := -1
var _scan_grey := false

func _sync_scans(geometry_changed: bool) -> void:
	var state: Dictionary = _source._state
	var revision: int = state.get("scan_revision", 0)
	$Scans.visible = state.get("scan_visible", true)
	var grey: bool = state.get("scan_grey", false)
	if _scan_revision == revision and grey == _scan_grey and not geometry_changed:
		return
	_scan_revision = revision
	_scan_grey = grey
	var scans: Dictionary = state.get("scans", {})
	var count := 0
	for id in scans:
		var path: Sketch.OnePath = _doc._paths_by_id.get(id)
		var scan := Scan.new()
		if not path or not scan._read(_doc, path) or scan._name != scans[id].name:
			continue
		var page: MeshInstance3D
		if count < $Scans.get_child_count():
			page = $Scans.get_child(count)
		else:
			page = MeshInstance3D.new()
			page.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			page.material_override = ShaderMaterial.new()
			page.material_override.shader = _SCAN_SHADER
			page.material_override.set_shader_parameter("plan_depth", 0.0)
			$Scans.add_child(page)
		var texture: Texture2D = scans[id].texture
		page.material_override.set_shader_parameter("scan", texture)
		page.material_override.set_shader_parameter("grey_tracing", grey)
		scan._pixels = texture.get_size()
		var cut := scan._trim_mesh(path, state)
		page.mesh = cut if cut else _scan_sheet
		# Display paper 2 m below its frame, separating coincident sheets by up to 1 cm.
		var height: float = _doc.heights.get(path.start, _floor_z) * 0.1
		page.transform = scan._plane(height - 2.0 + 0.01 * count / scans.size())
		count += 1
	while $Scans.get_child_count() > count:
		$Scans.get_child(-1).free()

# Only build the reverse index when the observer asks for nearby sheets.
# The XML registration is sufficient. No image lookup or decode here.
var _coverage := {}
var _sheets := {}
var _indexed_scans := false
var _scan_links := {}

func _index_scans() -> void:
	_coverage.clear()
	_sheets.clear()
	_scan_links.clear()
	_indexed_scans = true
	var stations := {}
	for name in _station_nodes:
		stations[_station_nodes[name]] = name
	for frame in _doc.paths:
		if frame._area_signal != "frame":
			continue
		var scan := Scan.new()
		if not scan._read(_doc, frame) or frame.start != frame.finish:
			continue
		var id := frame._path_id
		_scan_links[id] = true
		var roots := {}
		if stations.has(frame.start):
			roots[frame.start] = null
		for index in _doc._nodes[frame.start]._indices():
			var link := _doc.paths[index]
			if link == frame or link.style != "connective":
				continue
			_scan_links[link._path_id] = true
			var end := link.start if link.finish == frame.start else link.finish
			if stations.has(end):
				roots[end] = link
		if roots.is_empty():
			continue
		_sheets[id] = {"name": scan._name, "scan": scan, "roots": roots, "anchor": stations[roots.keys()[0]]}
		for node in roots:
			_coverage.get_or_add(node, {})[id] = true
		if scan._pixels.x <= 0 or scan._pixels.y <= 0:
			continue
		# Walk from the anchor, allowing short detours off the paper.
		# Only stations inside the actual sheet count towards coverage.
		var sheet := Rect2(Vector2.ZERO, scan._pixels / scan._down)
		var margin := sheet.grow(50.0) # 5 m in sketch units
		var queue := roots.keys()
		var visited := {}
		while queue:
			var node: int = queue.pop_back()
			if visited.has(node):
				continue
			visited[node] = true
			var point: Vector2 = (_doc.positions[node] - scan._origin).rotated(-scan._angle)
			if not margin.has_point(point):
				continue
			if stations.has(node) and sheet.has_point(point):
				_coverage.get_or_add(node, {})[id] = true
			for index in _doc._nodes[node]._indices():
				var leg := _doc.paths[index]
				if leg.style != "centreline" or leg._elevation_centreline:
					continue
				var other := leg.finish if leg.start == node else leg.start
				if visited.has(other):
					continue
				var inside := true
				for bend in leg.points:
					if not margin.has_point((bend - scan._origin).rotated(-scan._angle)):
						inside = false
						break
				if inside:
					queue.append(other)

func _nearby_scans(focus: Vector3) -> Dictionary:
	if not _indexed_scans:
		_index_scans()
	var distances := {}
	for node in _coverage:
		var point: Vector2 = _doc.positions[node]
		var centre := Vector3(point.x, _doc.heights.get(node, _floor_z), point.y) * 0.1
		var d := centre.distance_to(focus)
		if d <= 30.0:
			for id in _coverage[node]:
				distances[id] = minf(d, distances.get(id, INF))
	return distances

func _scan_outline(id: int) -> PackedVector3Array:
	var frame: Sketch.OnePath = _doc._paths_by_id.get(id)
	var points := PackedVector3Array()
	if not frame:
		return points
	var sheet: Dictionary = _sheets[id]
	var scan: Scan = sheet.scan
	var y: float = _doc.heights.get(frame.start, _floor_z) * 0.1 - 2.0
	var corners := frame.points
	if Scan._trim_indices(frame, _source._state).is_empty() and scan._pixels.x > 0 and scan._pixels.y > 0:
		corners = scan._corners()
	for i in range(1, corners.size()):
		for p in [corners[i - 1], corners[i]]:
			points.append(Vector3(p.x * 0.1, y, p.y * 0.1))
	for node in sheet.roots:
		var link: Sketch.OnePath = sheet.roots[node]
		if link:
			_stroke(points, link, _doc.heights.has(link.start) and _doc.heights.has(link.finish))
		var anchor: Vector2 = _doc.positions[node]
		var centre := Vector3(anchor.x, _doc.heights.get(node, _floor_z), anchor.y) * 0.1
		for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
			points.append(centre - axis * 0.8)
			points.append(centre + axis * 0.8)
	points.append(Vector3(frame.points[0].x * 0.1, y + 2.0, frame.points[0].y * 0.1))
	points.append(points[0])
	return points
