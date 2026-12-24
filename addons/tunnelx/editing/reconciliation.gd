@abstract
extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# One endpoint owns one sketch, recorder, pending queue and accepted history.
# The two roles share code, never an instance or a history array.
var _doc: Sketch
var _batch: Batch
var _player: int
var _pending := []
var _slots := {}
var _sequence := 0
var _log := []
var _shared := false
var _ready_for_edits := false
var _changed := false
var _kept := 0
var _conflict := ""
var _rejected := 0
var _error := ""

func _init(doc: Sketch, player: int) -> void:
	_player = player
	_doc = doc
	for node in doc.positions:
		if node >= Sketch._ID_SPACE:
			_error = "Loaded node number overlaps the session ID space"
			return
	_batch = Batch.new(doc)
	doc._set_player(player + 1)

func _hello() -> PackedByteArray:
	return var_to_bytes(_batch._base)

func _connect_base(packet: PackedByteArray) -> bool:
	if _error or _ready_for_edits or bytes_to_var(packet) != _batch._base:
		_error = "Different starting sketches or repeated handshake"
		return false
	_ready_for_edits = true
	return true

func _finish() -> void:
	_pending.clear()
	_slots.clear()
	if _changed:
		_batch._finish_geometry()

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

func _request(redo: bool) -> String:
	if _error or not _ready_for_edits:
		return "Editing is disconnected"
	if _pending:
		return "Waiting for delivery before another history request"
	var target := _target(redo)
	var action := "Redo" if redo else "Undo"
	if target < 0:
		return "Nothing to " + action.to_lower()
	_queue({"target": target}, action)
	return action + " queued for the server"

func _queue(message: Dictionary, action: String) -> Dictionary:
	_sequence += 1
	message.seq = _sequence
	var entry := {"seq": _sequence, "action": action, "packet": var_to_bytes(message)}
	if message.has("target"):
		entry.target = message.target
	_pending.append(entry)
	return entry

func _submit(slot: int, fresh: bool) -> void:
	if _error or not _ready_for_edits:
		return
	var batch := _batch._capture()
	if not batch.before.paths and not batch.after.paths and not batch.before.has("origin"):
		return
	if not fresh and not _slots.has(slot):
		_error = "Unknown pending undo slot"
		return
	_stage(batch, slot, fresh)

@abstract func _stage(edit: Dictionary, slot: int, fresh: bool) -> void

# Keep one searchable summary per original edit. An inverse touches the
# same paths but creates the opposite set of endpoints and attachments.
static func _sorted_ids(values: Dictionary) -> PackedInt64Array:
	var ids := PackedInt64Array(values.keys())
	ids.sort()
	return ids

static func _contains(ids: PackedInt64Array, id: int) -> bool:
	var pos := ids.bsearch(id)
	return pos < ids.size() and ids[pos] == id

static func _joins(old: Dictionary, current: Dictionary) -> Dictionary:
	var attached := {}
	for id in current.paths:
		var path: Dictionary = current.paths[id]
		var previous: Dictionary = old.paths.get(id, {})
		for node in [path.start, path.finish]:
			if not previous or node not in [previous.start, previous.finish]:
				attached[node] = true
	return {"attached": _sorted_ids(attached), "created": _sorted_ids(current.exclusive)}

func _record(player: int, batch: Dictionary, target: int, size: int, corrections: Dictionary) -> void:
	var root := _log.size() if target < 0 else int(_log[target].root)
	var entry := {"player": player, "reverses": target, "size": size, "root": root,
		"undone": target >= 0 and not _log[target].undone, "corrections": corrections}
	if target < 0:
		entry.packet = var_to_bytes(batch)
		entry.ids = _sorted_ids(batch.before.paths.merged(batch.after.paths))
		entry.origin = batch.after.has("origin")
		entry.forward = _joins(batch.before, batch.after)
		entry.reverse = _joins(batch.after, batch.before)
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

# Earlier proposals from this writer are already in its speculative copy.
# Other writers' accepted actions since the submitted revision must be
# checked even when a later edit restores exactly the old geometry.
func _intervened(player: int, message: Dictionary, batch: Dictionary) -> bool:
	if message.revision < 0 or message.revision > _log.size():
		return true
	for index in range(message.revision, _log.size()):
		var prior: Dictionary = _log[index]
		if prior.player == player:
			continue
		var root: Dictionary = _log[prior.root]
		if message.after.has("origin") and root.origin:
			return true
		var joins: Dictionary = root.reverse if prior.undone else root.forward
		for node in batch.after.exclusive:
			if _contains(joins.created, node):
				return true
		for id in message.ids:
			if _contains(root.ids, id):
				return true
			# A concurrent attachment protects the path being deleted.
			if not batch.after.paths.has(id):
				var old: Dictionary = batch.before.paths[id]
				if _contains(joins.attached, old.start) or _contains(joins.attached, old.finish):
					return true
	return false

func _current(target: int) -> bool:
	for i in range(target + 1, _log.size()):
		# A queued shared redo can lose its branch before delivery.
		if _log[target].undone and _log[i].reverses == -1 and _log[i].player == _log[_log[target].root].player:
			return false
		if _log[i].reverses == target:
			return false
	return true
