extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# Each open sketch owns one timeline. Only linked sketches publish events.
var _doc: Sketch
var _batch: Batch
var _player := 0
var _linked := false
var _shared := false
var _error := ""
var _log := [] # applied subsequence, indexed by _applied
var _unsaved := {} # original edits toggled since the last successful save
var _saved_receipt := 0 # Only the latest local receipt is optional in the saved state.
var _views := {} # local selection by immutable event ID, never transmitted
# Pack (logical time, participant) into a sortable int. Zero denotes the XML.
var _clock := 0
var _timeline := []
var _writers := {} # path ID -> most recent applied edit, 0 key for origin
var _applied := {} # stable edit ID -> temporary index in _log
var _outbox: Array[PackedByteArray] = []
var _rollbacks := 0
# Last delivery only. No packet copies or extra event decoding for profiling.
var _duplicates := 0
var _duplicate_bytes := 0
var _geometry_us := 0

func _init(doc: Sketch) -> void:
	_doc = doc
	_batch = Batch.new(doc)

func _link(slot: int) -> bool:
	for node in _doc.positions:
		if node >= Sketch._ID_SPACE:
			_error = "Loaded node number overlaps the session ID space"
			return false
	_player = slot - 1
	_doc._set_player(slot)
	_linked = true
	return true

func _hello() -> PackedByteArray:
	return var_to_bytes(_batch._base)

# Applying or retracting an edit or its inverse toggles the same root.
func _toggle(root: int) -> void:
	if root == _saved_receipt:
		return
	if not _unsaved.erase(root):
		_unsaved[root] = true

# The newest entry for an original edit describes its current state.
# A fresh edit closes only that author's earlier redo branch.
func _target(redo: bool) -> int:
	var seen := {}
	var branched := {}
	for i in range(_log.size() - 1, -1, -1):
		var entry: Dictionary = _log[i]
		var author: int = _log[entry.root].player
		if not _shared and author != _player:
			continue
		if not seen.has(entry.root):
			seen[entry.root] = true
			if entry.undone == redo and (not redo or not branched.has(author)):
				return i
		if entry.reverses == -1:
			branched[author] = true
	return -1

static func _name(id: int) -> String:
	return "%d/P%d" % [id >> 8, id & 255]

func _new_message(label: String) -> Dictionary:
	_clock += 1
	return {"base": _batch._base, "id": (_clock << 8) | (_player + 1), "action": label}

func _entry(message: Dictionary, packet: PackedByteArray) -> Dictionary:
	return {"id": message.id, "action": message.action, "packet": packet, "index": -1, "reason": ""}

# The editor already performed the forward operation. Its dirty paths
# supply the single reversible record used by both local and remote undo.
func _commit(label: String, before: Dictionary, after: Dictionary, appended_nodes = null) -> void:
	var edit := _batch._capture(appended_nodes)
	if not edit.before.paths and not edit.after.paths and not edit.before.has("origin"):
		# Even a no-op replacement can retire linked face instances.
		_doc._publish_geometry()
		return
	var message := _new_message(label)
	message.ids = PackedInt64Array(edit.before.paths.keys())
	message.after = edit.after
	message.retired = PackedInt64Array(edit.before.exclusive.keys())
	message.versions = {}
	for id in message.ids:
		if _writers.has(id):
			message.versions[id] = _writers[id]
	if edit.before.has("origin"):
		message.versions[0] = _writers.get(0, 0)
	_views[message.id] = [before, after]
	_accept(_append(message), edit, -1, {})
	_doc._publish_geometry()

func _append(message: Dictionary) -> Dictionary:
	var packet := var_to_bytes(message)
	var event := _entry(message, packet)
	_timeline.append(event)
	if _linked:
		_outbox.append(packet)
	return event

func _reverse(redo: bool) -> Dictionary:
	var index := _target(redo)
	if index < 0 or _error:
		return {}
	var message := _new_message("Redo" if redo else "Undo")
	message.target = _log[index].id
	var event := _append(message)
	_apply_event(event)
	_batch._finish_geometry()
	if event.reason:
		return {}
	var root: int = _log[_log[index].root].id
	return _views[root][int(redo)] if _views.has(root) else {}

func _accept(event: Dictionary, edit: Dictionary, target: int, corrections: Dictionary) -> void:
	event.index = _log.size()
	_applied[event.id] = event.index
	_record((event.id & 255) - 1, edit, target, corrections)
	var entry: Dictionary = _log.back()
	entry.id = event.id
	entry.action = event.action
	entry.previous = {}
	var root: Dictionary = _log[entry.root]
	_toggle(root.id)
	for id in root.ids:
		if _writers.has(id):
			entry.previous[id] = _writers[id]
		_writers[id] = event.id
	if root.origin:
		if _writers.has(0):
			entry.previous[0] = _writers[0]
		_writers[0] = event.id

func _apply_event(event: Dictionary) -> void:
	var message: Dictionary = bytes_to_var(event.packet)
	var edit := {}
	var target := -1
	var corrections := {}
	event.reason = ""
	if message.has("target"):
		target = _applied.get(message.target, -1)
		if target < 0 or not _current(target):
			event.reason = "Target unavailable"
			return
		edit = _inverse(target, corrections)
	else:
		for id in message.ids:
			if _writers.get(id, 0) != message.versions.get(id, 0):
				event.reason = "Path changed"
				return
		if message.versions.has(0) and _writers.get(0, 0) != message.versions[0]:
			event.reason = "Origin changed"
			return
		edit = _batch._expand(message)
		if not edit:
			event.reason = "Path missing"
			return
		# A concurrent join can make a removal unsafe even though the path
		# itself still has the expected version.
		if edit.before.exclusive.size() != message.retired.size():
			event.reason = "Joins changed"
			return
		for node in message.retired:
			if not edit.before.exclusive.has(node):
				event.reason = "Joins changed"
				return
	if not _batch._apply(edit):
		event.reason = "Precondition failed"
		return
	_accept(event, edit, target, corrections)

func _retract(event: Dictionary) -> void:
	if event.index < 0:
		return
	if event.index != _log.size() - 1 or not _batch._apply(_history_batch(event.index), false):
		_error = "Rollback failed at " + _name(event.id)
		return
	var entry: Dictionary = _log.back()
	var root: Dictionary = _log[entry.root]
	_toggle(root.id)
	for id in root.ids:
		_writers.erase(id)
	if root.origin:
		_writers.erase(0)
	_writers.merge(entry.previous, true)
	_applied.erase(event.id)
	_log.pop_back()
	event.index = -1
	_rollbacks += 1

# Merge a delivery from any combination of links. Only rewind once, to the
# earliest insertion, and recalculate geometry after the whole suffix.
func _receive(packets: Array[PackedByteArray]) -> void:
	_duplicates = 0
	_duplicate_bytes = 0
	_geometry_us = 0
	if _error:
		return
	var first := _timeline.size()
	var inserted := false
	for packet in packets:
		var message: Dictionary = bytes_to_var(packet)
		if message.base != _batch._base:
			_error = "Different XML base"
			return
		_clock = maxi(_clock, message.id >> 8)
		var event := _entry(message, packet)
		var pos := _timeline.bsearch_custom(event, func(a, b): return a.id < b.id)
		if pos < _timeline.size() and _timeline[pos].id == event.id:
			if _timeline[pos].packet != packet:
				_error = "Conflicting packets for " + _name(event.id)
				return
			_duplicates += 1
			_duplicate_bytes += packet.size()
			continue
		first = mini(first, pos)
		_timeline.insert(pos, event)
		inserted = true
	if not inserted:
		return
	for i in range(_timeline.size() - 1, first - 1, -1):
		_retract(_timeline[i])
		if _error:
			return
	for i in range(first, _timeline.size()):
		_apply_event(_timeline[i])
	var start := Time.get_ticks_usec()
	_batch._finish_geometry()
	_geometry_us = Time.get_ticks_usec() - start

func _record(player: int, batch: Dictionary, target: int, corrections: Dictionary) -> void:
	var root := _log.size() if target < 0 else int(_log[target].root)
	var entry := {"player": player, "reverses": target, "root": root,
		"undone": target >= 0 and not _log[target].undone, "corrections": corrections}
	if target < 0:
		entry.packet = var_to_bytes(batch)
		entry.ids = PackedInt64Array(batch.before.paths.merged(batch.after.paths).keys())
		entry.origin = batch.after.has("origin")
	_log.append(entry)

# Resolve directly from the root even after many undo/redo cycles. The
# only mutable placement data are successor IDs and endpoint positions.
func _history_batch(index: int) -> Dictionary:
	var entry: Dictionary = _log[index]
	var batch: Dictionary = bytes_to_var(_log[entry.root].packet)
	if entry.undone:
		batch = {"base": batch.base, "before": batch.after, "after": batch.before}
	for side in entry.corrections:
		for field in entry.corrections[side]:
			batch[side][field].merge(entry.corrections[side][field], true)
	return batch

# A later append changes the successor of a previously appended path.
# Removing it can use today's successor without moving any surviving path.
# Keep the original preconditions for actual moves and all authored data.
func _inverse(target: int, corrections := {}) -> Dictionary:
	var original := _history_batch(target)
	var before: Dictionary = original.after
	var after: Dictionary = original.before
	var previous: Dictionary = _log[target].corrections
	if previous.has("before"):
		corrections.after = previous.before
	var placement: Dictionary = previous.get("after", {}).duplicate(true)
	if before.order and not after.order:
		var current := _batch._anchors(_batch._order, before.order)
		if current.keys() == before.order.keys():
			for id in current:
				if before.order[id] != current[id]:
					placement.get_or_add("order", {})[id] = current[id]
			before.order = current
	if before.exclusive:
		for i in _batch._node_order.size():
			var node = _batch._node_order[i]
			if before.exclusive.has(node) and before.exclusive[node] != i:
				placement.get_or_add("exclusive", {})[node] = i
				before.exclusive[node] = i
	if placement:
		corrections.before = placement
	return {"base": original.base, "before": before, "after": after}

func _current(target: int) -> bool:
	for i in range(target + 1, _log.size()):
		# A queued shared redo can lose its branch before delivery.
		if _log[target].undone and _log[i].reverses == -1 and _log[i].player == _log[_log[target].root].player:
			return false
		if _log[i].reverses == target:
			return false
	return true
