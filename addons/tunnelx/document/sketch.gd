extends RefCounted

# Emitted once after a local command or an entire Lamport delivery settles.
# Path IDs belong to the session. Face instance IDs belong to this process
# only. Consumers must resolve IDs again before doing deferred work.
signal geometry_committed(path_ids: PackedInt64Array, removed_face_ids: PackedInt64Array,
		changed_face_ids: PackedInt64Array, origin_changed: bool)

var _changed_paths := {}
var _removed_faces := {}
var _changed_faces := {}
var _origin_changed := false

func _publish_geometry() -> void:
	if not (_changed_paths or _removed_faces or _changed_faces or _origin_changed):
		return
	var paths_out := PackedInt64Array(_changed_paths.keys())
	var removed := PackedInt64Array(_removed_faces.keys())
	var faces := PackedInt64Array(_changed_faces.keys())
	var moved := _origin_changed
	_changed_paths.clear()
	_removed_faces.clear()
	_changed_faces.clear()
	_origin_changed = false
	geometry_committed.emit(paths_out, removed, faces, moved)

# Drawing coordinates stay in TunnelX units. Only the renderer converts to metres.
class OnePath extends Object:
	# Each link points to another end arriving at the SAME node. Fore
	# means pnend. Both orientations can occur in a single ring for loops.
	var kaleft: OneArea
	var karight: OneArea
	var pnstart: OnePathNode
	var pnend: OnePathNode
	var aptailleft: OnePath
	var baptlfore: bool
	var apforeright: OnePath
	var bapfrfore: bool
	# Current drawing order, only for selection and signed area snapshots.
	var _index := -1
	var _path_id := 0 # Session identity, independent of drawing order.
	var _z_length := INF

	# Immutable source ranges shared by topology edits and undo.
	var _xml := {}
	var start: int
	var finish: int
	var style: String
	var splined: bool
	var points := PackedVector2Array()
	var tail: String
	var head: String
	var _label := {}
	var _symbols := PackedStringArray()
	var _frame_xml := ""
	var _area_signal := ""
	var _z_relative := 0.0
	var _elevation_path := false
	var _elevation_centreline := false
	var _subsets := PackedStringArray()

	# Java OnePath.BuildSplineContolPoints. Keep the editable knots separate
	# from the polyline and remember which knot ends each run for Split.
	const _FLATNESS := 0.0625
	var _knots := PackedVector2Array()
	var _samples := PackedVector2Array()
	var _ends := PackedInt32Array()
	var _flatness := 0.0
	var _closed := false

	func _curve(tolerance := _FLATNESS) -> PackedVector2Array:
		if tolerance == 0.0 or not splined or style == "centreline" or points.size() < 3:
			return points
		var loop := start == finish and points[0] == points[-1]
		if _flatness == tolerance and _closed == loop and _knots == points:
			return _samples
		_knots = points.duplicate()
		_closed = loop
		_flatness = tolerance
		_samples = PackedVector2Array([points[0]])
		_ends = PackedInt32Array([0])
		var tangent := Vector2.ZERO
		for i in points.size():
			var p := points[i]
			var prev := points[i - 1] if i else (points[-2] if loop else p)
			var next := points[i + 1] if i + 1 < points.size() else (points[1] if loop else p)
			var direction := prev.direction_to(p) + p.direction_to(next)
			if i:
				var scale := minf(5.0, prev.distance_to(p) * 0.25)
				_flatten(prev, prev + tangent * scale, p - direction * scale, p, 0)
				_ends.append(_samples.size() - 1)
			tangent = direction
		return _samples

	# The Bezier lies in its control hull. Split at the midpoint until both
	# control points are close to the chord, even at an inflection.
	func _flatten(a: Vector2, b: Vector2, c: Vector2, d: Vector2, depth: int) -> void:
		if depth >= 10 or (b.distance_to(Geometry2D.get_closest_point_to_segment(b, a, d)) <= _flatness
				and c.distance_to(Geometry2D.get_closest_point_to_segment(c, a, d)) <= _flatness):
			_samples.append(d)
			return
		var ab := a.lerp(b, 0.5)
		var bc := b.lerp(c, 0.5)
		var cd := c.lerp(d, 0.5)
		var left := ab.lerp(bc, 0.5)
		var right := bc.lerp(cd, 0.5)
		var middle := left.lerp(right, 0.5)
		_flatten(a, ab, left, middle, depth + 1)
		_flatten(middle, right, cd, d, depth + 1)

	func _link(fore: bool, path: OnePath, next_fore: bool) -> void:
		if fore:
			apforeright = path
			bapfrfore = next_fore
		else:
			aptailleft = path
			baptlfore = next_fore

	func _angle(fore: bool) -> float:
		var ray := points[-2] - points[-1] if fore else points[1] - points[0]
		return fposmod(ray.angle(), TAU) if ray != Vector2.ZERO else PI / 2


# A derived face lives until its walk is invalidated. Edited paths and
# nodes survive undo, but history never stores a derived area.
class OneArea extends Object:
	var walk: Array[int] = []
	var boundary: Array[int] = []
	var roots: Array[int] = []
	var _centrelines: Array[OnePath] = []
	var points := PackedVector2Array()
	var bounds: Rect2
	var z: float
	var _z_span := Vector2(-INF, INF)
	var effect: int
	var subsets := PackedStringArray()
	var triangles := PackedVector2Array()
	var _vertices := PackedVector3Array()
	var _plan_tolerance := -1.0 # Zero means Hide Splines.
	var _plan_points := PackedVector2Array()
	var _members := {}
	var _visible := true
	var _colour = null
	var _mask_colour := Color.TRANSPARENT
	var _fraction = null


class OnePathNode extends Object:
	var id: int
	var opconn: OnePath
	var _fore: bool
	var pathcount := 0
	var _routes := {}
	var _z_limit := INF
	var _fixed_z = null

	func _insert(path: OnePath, fore: bool) -> void:
		if not opconn:
			path._link(fore, path, fore)
		else:
			# OnePathNode.InsertOnNode starts at the newest end. Take the
			# first inclusive angular gap, or the last pair if all coincide.
			var angle := path._angle(fore)
			var prev := opconn
			var end := _fore
			var a := prev._angle(end)
			for i in pathcount:
				var next := prev.apforeright if end else prev.aptailleft
				var next_end := prev.bapfrfore if end else prev.baptlfore
				var b := next._angle(next_end)
				var gap := (a <= angle and angle <= b) if a < b else (angle >= a or angle <= b)
				if i == pathcount - 1 or (a != b and gap):
					path._link(fore, next, next_end)
					prev._link(end, path, fore)
					break
				prev = next
				end = next_end
				a = b
		opconn = path
		_fore = fore
		pathcount += 1

	func _remove(path: OnePath, fore: bool) -> void:
		var next := path.apforeright if fore else path.aptailleft
		var next_end := path.bapfrfore if fore else path.baptlfore
		assert(next != null)
		if pathcount == 1:
			opconn = null
		else:
			var prev := next
			var end := next_end
			for i in pathcount - 1:
				var p := prev.apforeright if end else prev.aptailleft
				var f := prev.bapfrfore if end else prev.baptlfore
				if p == path and f == fore:
					prev._link(end, next, next_end)
					break
				prev = p
				end = f
			if opconn == path and _fore == fore:
				opconn = next
				_fore = next_end
		path._link(fore, null, false)
		pathcount -= 1

	func _indices() -> Array[int]:
		var ids: Array[int] = []
		var path := opconn
		var fore := _fore
		for i in pathcount:
			ids.append(path._index)
			var next := path.apforeright if fore else path.aptailleft
			fore = path.bapfrfore if fore else path.baptlfore
			path = next
		# Component cycling and Fuse use drawing order.
		ids.sort()
		return ids

	# Inserting out of file order (e.g. undoing Delete) can change which
	# angle contains a Connective on a coincident ray. Only those junctions
	# need the original insertion sequence replayed.
	func _restore_order(paths: Array[OnePath]) -> void:
		var path := opconn
		var fore := _fore
		var tied := false
		for i in pathcount:
			if path._index > opconn._index or (path == opconn and fore):
				opconn = path
				_fore = fore
			var next := path.apforeright if fore else path.aptailleft
			var next_end := path.bapfrfore if fore else path.baptlfore
			if path._angle(fore) == next._angle(next_end):
				tied = true
			path = next
			fore = next_end
		if not tied:
			return
		var ids := _indices()
		opconn = null
		pathcount = 0
		var last := -1
		for index in ids:
			if index == last:
				continue
			last = index
			path = paths[index]
			if path.pnstart == self:
				_insert(path, false)
			if path.pnend == self:
				_insert(path, true)


# The loaded XML occupies prefix zero. A session assigns each author a
# positive prefix. Path and endpoint counters are independent and never
# rewind when a proposal is rejected or an undo branch is abandoned.
const _ID_SPACE := 1 << 32
var paths: Array[OnePath] = []
var _prefix := 0
var _next_node_id := 0
var _next_path_id := 1
var _paths_by_id := {}
# Only an active batch recorder needs to remember edits between commits.
var _dirty_paths = null

var _areas := []
var _areas_ready := false
var _area_changes := {}
# Signed walks need the previous path order only for replacements and
# deletions. Renumber surviving walks once per batch of middle edits.
var _before_paths: Array[OnePath] = []
var _area_shifted := false
var _nodes := {}
var _touched := {}
var _owned_paths: Array[OnePath] = []
var _owned_nodes: Array[OnePathNode] = []
var positions := {}
var surveyed := {}
var heights := {}
var offset := PackedFloat64Array()
# Preserve legacy numeric offsets for XML, imports and edit digests. A missing
# attribute read as zero is not evidence of registration. A later survey
# import can supply a new origin, and undo can restore the incomplete one.
var _incomplete_offset := PackedFloat64Array()

var _source := PackedByteArray()
var _header_end := 0
var _footer_start := 0
var _original_z := {}
var _generation := 0 # From the loaded XML, unchanged by Save As.

const _GRID_LIMIT_SQUARED := 20000.0 * 20000.0

func _has_grid() -> bool:
	if offset.size() != 3 or offset == _incomplete_offset:
		return false
	for value in offset:
		if not is_finite(value):
			return false
	# Near-zero surveys are usually local. This is not a CRS identification.
	return offset[0] * offset[0] + offset[1] * offset[1] > _GRID_LIMIT_SQUARED

func _can_overlay(other: RefCounted) -> bool:
	if self == other:
		return true
	return _has_grid() and other._has_grid() and _within_range(other.offset)

func _within_range(origin: PackedFloat64Array) -> bool:
	if origin.size() != 3 or offset.size() != 3:
		return false
	# Subtract and compare in doubles, before narrowing to a Godot vector.
	var dx: float = offset[0] - origin[0]
	var dy: float = offset[1] - origin[1]
	return dx * dx + dy * dy <= _GRID_LIMIT_SQUARED

# The document owns even detached undo records and incomplete imports. No
# strong back-reference to the RefCounted document from either Object.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for face in _areas:
			face.free()
		for path in _owned_paths:
			path.free()
		for node in _owned_nodes:
			node.free()

func _new_path() -> OnePath:
	var path := OnePath.new()
	_owned_paths.append(path)
	return path

func _endpoint(id: int, previous: OnePathNode) -> OnePathNode:
	if id in _nodes:
		return _nodes[id]
	# Undo restores the detached node. A fresh edit can reuse its XML
	# number without resurrecting a discarded undo branch.
	if previous == null:
		previous = OnePathNode.new()
		previous.id = id
		_owned_nodes.append(previous)
	assert(previous.id == id)
	_nodes[id] = previous
	return previous

func _changed(path: OnePath, reordered := false) -> void:
	if _dirty_paths != null:
		_dirty_paths[path._path_id] = reordered or _dirty_paths.get(path._path_id, false)

func _set_player(player: int) -> void:
	assert(_prefix == 0 and player > 0 and player < 0x80000000)
	_prefix = player << 32
	_next_path_id = _prefix + 1
	_next_node_id = _prefix + 1

func _reserve_nodes(count := 1) -> int:
	if not _prefix:
		return 0 if positions.is_empty() else int(positions.keys().max()) + 1
	var first := _next_node_id
	_next_node_id += count
	assert(_next_node_id - _prefix <= _ID_SPACE)
	return first

func _attach(path: OnePath, index: int) -> void:
	assert(path._index == -1)
	if not path._path_id:
		assert(_next_path_id - _prefix < _ID_SPACE)
		path._path_id = _next_path_id
		_next_path_id += 1
	elif not _prefix and path._path_id < _ID_SPACE:
		_next_path_id = maxi(_next_path_id, path._path_id + 1)
	assert(not _paths_by_id.has(path._path_id))
	_paths_by_id[path._path_id] = path
	if _areas_ready:
		_area_changes[path] = true
	path._index = index
	path.pnstart = _endpoint(path.start, path.pnstart)
	path.pnend = _endpoint(path.finish, path.pnend)
	path.pnstart._insert(path, false)
	path.pnend._insert(path, true)

func _detach(path: OnePath) -> void:
	if _areas_ready:
		_area_changes[path] = true
	_paths_by_id.erase(path._path_id)
	path.pnstart._remove(path, false)
	path.pnend._remove(path, true)
	_touched[path.pnstart] = true
	_touched[path.pnend] = true
	path._index = -1

func _append_path(path: OnePath) -> void:
	_attach(path, paths.size())
	paths.append(path)
	_changed(path, true)

func _replace_path(index: int, path: OnePath) -> void:
	if _areas_ready and not _before_paths:
		_before_paths = paths.duplicate()
	assert(path._path_id in [0, paths[index]._path_id])
	path._path_id = paths[index]._path_id
	_changed(path)
	_detach(paths[index])
	_attach(path, index)
	_touched[path.pnstart] = true
	_touched[path.pnend] = true
	paths[index] = path

func _remove_path(index: int) -> void:
	if _areas_ready and not _before_paths:
		_before_paths = paths.duplicate()
	if _areas_ready and index < paths.size() - 1:
		_area_shifted = true
	_changed(paths[index], true)
	_detach(paths[index])
	paths.remove_at(index)

func _insert_path(index: int, path: OnePath) -> void:
	if _areas_ready and not _before_paths:
		_before_paths = paths.duplicate()
	if _areas_ready and index < paths.size():
		_area_shifted = true
	_attach(path, index)
	paths.insert(index, path)
	_changed(path, true)
	_touched[path.pnstart] = true
	_touched[path.pnend] = true

# Keep nodes registered through an entire edit. Splitting a path can
# temporarily leave its far endpoint with no incident paths.
func _finish_edit(first_shifted := -1) -> void:
	if first_shifted >= 0:
		for i in range(first_shifted, paths.size()):
			paths[i]._index = i
	for node: OnePathNode in _touched:
		if node.pathcount == 0:
			_nodes.erase(node.id)
		elif node.pathcount > 1:
			node._restore_order(paths)
	_touched.clear()
