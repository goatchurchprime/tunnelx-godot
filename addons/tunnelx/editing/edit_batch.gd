extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Elevation = preload("../geometry/elevation.gd")
const Areas = preload("../geometry/areas.gd")

# One recorder per independently loaded sketch. Start before the first edit.
# The recorder tracks changed paths between completed editor commands.
var _doc: Sketch
var _base: PackedByteArray
# Reuse sketch-owned paths when reversing a deletion or a topology edit.
# Their endpoint links and identity are also used by the scan and label UI.
var _instances := {}
var _original := {}
var _sources := {}
var _records := {}
var _order := []
var _node_order := []
var _origin: PackedFloat64Array
# Accumulate display invalidation across a single rollback/replay delivery.
var _membership_changed := {}
var _frames_changed := false
var _rebuild := false
var _subsets_changed := false

func _init(doc: Sketch) -> void:
	assert(doc._dirty_paths == null and doc._areas_ready)
	_doc = doc
	_origin = doc.offset.duplicate()
	_node_order = doc.positions.keys()
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes([doc._generation, _origin]))
	for p in doc.paths:
		var id := p._path_id
		if p._xml:
			_sources[p._xml.begin] = id
			_original[id] = p._xml
		_instances[id] = [p]
		_order.append(id)
		_records[id] = _record(p)
		digest.update(var_to_bytes([id, _records[id]]))
	_base = digest.finish()
	doc._dirty_paths = {}

# Source ordinals refer to the receiving copy's own XML ranges. A split
# can leave two different path IDs backed by the same original element.
const FIELDS := {
	"start": TYPE_INT, "finish": TYPE_INT, "points": TYPE_PACKED_VECTOR2_ARRAY,
	"style": TYPE_STRING, "splined": TYPE_BOOL, "tail": TYPE_STRING, "head": TYPE_STRING,
	"_label": TYPE_DICTIONARY, "_symbols": TYPE_PACKED_STRING_ARRAY,
	"_frame_xml": TYPE_STRING, "_area_signal": TYPE_STRING, "_z_relative": TYPE_FLOAT,
	"_elevation_path": TYPE_BOOL, "_elevation_centreline": TYPE_BOOL,
	"_subsets": TYPE_PACKED_STRING_ARRAY,
}

func _record(p: Sketch.OnePath) -> Dictionary:
	var values := {
		"source": _sources[p._xml.begin] if p._xml else 0,
		"z0": _doc.surveyed.get(p.start), "z1": _doc.surveyed.get(p.finish),
	}
	for key in FIELDS:
		values[key] = p.get(key)
	return values.duplicate(true)

func _path(id: int, record: Dictionary) -> Sketch.OnePath:
	var p: Sketch.OnePath
	for candidate in _instances.get(id, []):
		if candidate.start == record.start and candidate.finish == record.finish and candidate.points == record.points:
			p = candidate
			break
	if not p:
		p = _doc._new_path()
	p._path_id = id
	p._xml = _original.get(record.source, {})
	var values := record.duplicate(true)
	for key in FIELDS:
		p.set(key, values[key])
	return p

func _ids() -> Array:
	var result := []
	for p in _doc.paths:
		result.append(p._path_id)
	return result

# Each moved or inserted path precedes an unaffected neighbour (0 = end).
# Keeping the entries in drawing order also handles a run of deletions.
func _anchors(order: Array, moved: Dictionary) -> Dictionary:
	var result := {}
	var pending := []
	for id in order:
		if moved.has(id):
			pending.append(id)
		elif pending:
			for item in pending:
				result[item] = id
			pending.clear()
	for item in pending:
		result[item] = 0
	return result

func _capture(appended_nodes = null) -> Dictionary:
	var dirty: Dictionary = _doc._dirty_paths
	var before := {"paths": {}, "order": {}, "exclusive": {}}
	var after := {"paths": {}, "order": {}, "exclusive": {}}
	var moved := {}
	# A surveyed height lives at a shared endpoint. Include unchanged
	# strokes incident there if a Fuse transferred a station to it.
	for id in dirty.keys():
		if not _records.has(id):
			continue
		var old: Dictionary = _records[id]
		for end in [[old.start, old.z0], [old.finish, old.z1]]:
			if _doc.surveyed.get(end[0]) != end[1] and _doc._nodes.has(end[0]):
				for index in _doc._nodes[end[0]]._indices():
					_doc._changed(_doc.paths[index])
	for id in dirty:
		var old = _records.get(id)
		var current = _record(_doc._paths_by_id[id]) if _doc._paths_by_id.has(id) else null
		if dirty[id]:
			moved[id] = true
		elif old == current:
			continue
		if old != null:
			before.paths[id] = old
		if current != null:
			after.paths[id] = current
	# Draw supplies the new endpoints in insertion order. An empty list
	# means both ends were joined. Other commands can reorder either list.
	if appended_nodes != null:
		var id: int = _doc.paths.back()._path_id
		assert(moved.size() == 1 and moved.has(id) and not before.paths and _order.size() + 1 == _doc.paths.size())
		assert(_node_order.size() + appended_nodes.size() == _doc.positions.size())
		after.order[id] = 0
		_order.append(id)
		for node in appended_nodes:
			after.exclusive[node] = _node_order.size()
			_node_order.append(node)
	else:
		if moved:
			before.order = _anchors(_order, moved)
			_order = _ids()
			after.order = _anchors(_order, moved)
		# Only endpoints created or retired by this edit require exclusive
		# ownership. Record their marker order, never independent node geometry.
		var nodes := _doc.positions.keys()
		if nodes != _node_order:
			var previous := {}
			for node in _node_order:
				previous[node] = true
			for i in _node_order.size():
				if not _doc.positions.has(_node_order[i]):
					before.exclusive[_node_order[i]] = i
			for i in nodes.size():
				if not previous.has(nodes[i]):
					after.exclusive[nodes[i]] = i
			_node_order = nodes
	if _origin != _doc.offset:
		before.origin = _origin
		_origin = _doc.offset.duplicate()
		after.origin = _origin
	_remember(before, after)
	return {"base": _base, "before": before, "after": after}

func _expand(message: Dictionary) -> Dictionary:
	if message.base != _base:
		return {}
	var before := {"paths": {}, "order": {}, "exclusive": {}}
	var after: Dictionary = message.after
	var moved := {}
	var retired := {}
	for id in message.ids:
		if not _records.has(id) or before.paths.has(id):
			return {}
		var path: Dictionary = _records[id]
		before.paths[id] = path
		retired[path.start] = true
		retired[path.finish] = true
		if not after.paths.has(id) or after.order.has(id):
			moved[id] = true
	if moved:
		before.order = _anchors(_order, moved)
	for path in after.paths.values():
		retired.erase(path.start)
		retired.erase(path.finish)
	# An endpoint disappears only if all its incident paths are replaced
	# or removed and none of the new paths retain it.
	for node in retired.keys():
		for index in _doc._nodes[node]._indices():
			if not before.paths.has(_doc.paths[index]._path_id):
				retired.erase(node)
				break
	if retired:
		for i in _node_order.size():
			if retired.has(_node_order[i]):
				before.exclusive[_node_order[i]] = i
	if after.has("origin"):
		before.origin = _origin
	return {"base": _base, "before": before, "after": after}

func _remember(before: Dictionary, after: Dictionary) -> void:
	# _remember runs for local capture, retraction and replay. Accumulate
	# the union here, but publish only when the whole operation is over.
	if after.has("origin"):
		_doc._origin_changed = true
	for id in before.paths:
		_doc._changed_paths[id] = true
		_records.erase(id)
	for id in after.paths:
		_doc._changed_paths[id] = true
		var path: Sketch.OnePath = _doc._paths_by_id[id]
		var instances: Array = _instances.get_or_add(id, [])
		if path not in instances:
			instances.append(path)
	_records.merge(after.paths.duplicate(true), true)
	_doc._dirty_paths.clear()

func _endpoints(paths: Dictionary, result: Dictionary) -> bool:
	for r in paths.values():
		for key in FIELDS:
			if typeof(r.get(key)) != FIELDS[key]:
				return false
		if r.size() != FIELDS.size() + 3 or not r.has_all(["source", "z0", "z1"]):
			return false
		for z in [r.z0, r.z1]:
			if z != null and (typeof(z) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(z)):
				return false
		for point in r.points:
			if not point.is_finite():
				return false
		if r.points.size() < 2 or (r.source and not _original.has(r.source)):
			return false
		for end in [[r.start, r.points[0], r.z0], [r.finish, r.points[-1], r.z1]]:
			if result.has(end[0]) and result[end[0]] != end:
				return false
			result[end[0]] = end
	return true

func _consistent(before: Dictionary, after: Dictionary, endpoints: Dictionary) -> bool:
	var old := {}
	if not _endpoints(before.paths, old) or not _endpoints(after.paths, endpoints):
		return false
	for node in before.exclusive:
		if not old.has(node) or endpoints.has(node):
			return false
	for node in after.exclusive:
		if not endpoints.has(node) or _doc._nodes.has(node):
			return false
	old.merge(endpoints)
	for node in old:
		var outside := false
		if _doc._nodes.has(node):
			for i in _doc._nodes[node]._indices():
				if not before.paths.has(_doc.paths[i]._path_id):
					outside = true
					break
		elif not after.exclusive.has(node):
			return false
		if outside and endpoints.has(node):
			var end: Array = endpoints[node]
			if _doc.positions[node] != end[1] or _doc.surveyed.get(node) != end[2]:
				return false
		if before.exclusive.has(node) != (not outside and not endpoints.has(node)):
			return false
	return true

# Standalone replay is one delivery. Reconciliation applies all its
# rollbacks and accepted edits first, then finishes each changed sketch.
func _replay(batch: Dictionary, forward := true) -> bool:
	if not _apply(batch, forward):
		return false
	_finish_geometry()
	return true

func _finish_geometry() -> void:
	if _doc._area_changes:
		Areas._repair(_doc, Elevation._repair(_doc))
	_doc._publish_geometry()

func _apply(batch: Dictionary, forward := true) -> bool:
	if batch.base != _base or _doc._dirty_paths or _doc.offset != _origin:
		return false
	var before: Dictionary = batch.before if forward else batch.after
	var after: Dictionary = batch.after if forward else batch.before
	if before.has("origin") != after.has("origin"):
		return false
	if before.has("origin") and (before.origin != _doc.offset or after.origin.size() not in [0, 3]):
		return false
	for id in before.paths:
		if not _doc._paths_by_id.has(id) or _record(_doc._paths_by_id[id]) != before.paths[id]:
			return false
		if not after.paths.has(id) and not before.order.has(id):
			return false
	for id in after.paths:
		if id <= 0 or _doc._paths_by_id.has(id) != before.paths.has(id):
			return false
		if not before.paths.has(id) and not after.order.has(id):
			return false
	var endpoints := {}
	if not _consistent(before, after, endpoints):
		return false
	var moved: Dictionary = before.order.merged(after.order)
	var insertions := {}
	if moved:
		# New IDs have no previous neighbours to validate.
		if before.order:
			var actual := _anchors(_order, moved)
			if actual != before.order or actual.keys() != before.order.keys():
				return false
		for id in moved:
			if before.paths.has(id) != before.order.has(id) or after.paths.has(id) != after.order.has(id):
				return false
		for id in after.order:
			var anchor: int = after.order[id]
			if anchor and (moved.has(anchor) or not _doc._paths_by_id.has(anchor)):
				return false
			insertions.get_or_add(anchor, []).append(id)

	# No graph mutation until all before values and joins have passed.
	if moved or after.has("origin"):
		_rebuild = true
	if after.has("origin"):
		_frames_changed = true
	for side in [before, after]:
		for id in side.order:
			var record: Dictionary = side.paths[id]
			if record._area_signal == "frame":
				_frames_changed = true
			if record._subsets or record._elevation_centreline or record._frame_xml:
				_subsets_changed = true
	for id in after.paths:
		if moved.has(id):
			continue
		var old: Dictionary = before.paths[id]
		var current: Dictionary = after.paths[id]
		# Labels, symbols and subset membership leave the face graph intact.
		var path: Sketch.OnePath = _doc._paths_by_id[id]
		var replacement := _path(id, current)
		if path != replacement or old.style != current.style or old.splined != current.splined or old.z0 != current.z0 or old.z1 != current.z1 \
				or old._area_signal != current._area_signal or old._z_relative != current._z_relative \
				or old._frame_xml != current._frame_xml:
			_doc._replace_path(path._index, replacement)
			_rebuild = true
		if old._area_signal == "frame" or current._area_signal == "frame":
			_frames_changed = true
		if old._subsets != current._subsets:
			_membership_changed[id] = true
		if old._subsets != current._subsets or old._frame_xml != current._frame_xml \
				or old._elevation_centreline != current._elevation_centreline \
				or (current._elevation_centreline and old.source != current.source):
			_subsets_changed = true
			_rebuild = true
	# Appending leaves every existing index and angular insertion order intact.
	var append_only: bool = not before.order and insertions.size() == 1 and insertions.has(0)
	if append_only:
		for id in insertions[0]:
			_doc._append_path(_path(id, after.paths[id]))
			_order.append(id)
	elif moved:
		var removals: Array = before.order.keys()
		removals.reverse()
		for id in removals:
			_doc._remove_path(_doc._paths_by_id[id]._index)
		var index := 0
		for anchor in _order + [0]:
			if moved.has(anchor):
				continue
			for id in insertions.get(anchor, []):
				_doc._insert_path(index, _path(id, after.paths[id]))
				index += 1
			index += 1
		_order = _ids()
	_doc._finish_edit(0 if moved and not append_only else -1)
	for node in before.exclusive:
		_doc.positions.erase(node)
		_doc.heights.erase(node)
		_doc.surveyed.erase(node)
	if before.exclusive:
		var kept := []
		for node in _node_order:
			if not before.exclusive.has(node):
				kept.append(node)
		_node_order = kept
	# Insert new keys in marker order, which can differ from path order.
	# Only a marker inserted before another one needs a dictionary rebuild.
	var reorder_nodes := false
	for node in after.exclusive:
		var index := mini(after.exclusive[node], _node_order.size())
		if index < _node_order.size():
			reorder_nodes = true
		_node_order.insert(index, node)
		_doc.positions[node] = endpoints[node][1]
	for end in endpoints.values():
		_doc.positions[end[0]] = end[1]
		if end[2] == null:
			_doc.surveyed.erase(end[0])
		else:
			_doc.surveyed[end[0]] = end[2]
	if reorder_nodes:
		var ordered := {}
		for node in _node_order:
			ordered[node] = _doc.positions[node]
		_doc.positions = ordered
	if after.has("origin"):
		_doc.offset = after.origin.duplicate()
		_origin = _doc.offset.duplicate()
	_remember(before, after)
	return true
