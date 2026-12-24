extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# Player zero owns the authoritative sketch. The queue holds its outbound
# edits alongside speculative guest proposals and history requests.
var _server: Batch
var _peers: Array[Batch] = []
var _pending := []
var _host_slots := {}
var _log := []
var _views: Array[_View] = []
var _conflict := ""
var _rejected := 0
var _error := ""

# Diagnostics for the most recent delivery only. Indexed by proposal and
# player respectively. Keep these out of serialized edits and undo history.
var _profiling := false
var _decisions := []
var _kept := {}

class _View extends RefCounted:
	var _doc: Sketch
	var _player: int
	var _queue: Array
	var _log: Array
	var _shared := false
	var _revision := 0

	func _init(doc: Sketch, player: int, queue: Array, history: Array) -> void:
		_doc = doc
		_player = player
		_queue = queue
		_log = history

	# The newest entry for an original edit describes its current state.
	# A fresh edit closes only that author's earlier redo branch.
	func _target(redo: bool) -> int:
		var seen := {}
		var branched := {}
		for i in range(_revision - 1, -1, -1):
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
		var action := "Redo" if redo else "Undo"
		for entry in _queue:
			if entry.player == _player:
				return "Waiting for delivery before another history request"
		var target := _target(redo)
		if target < 0:
			return "Nothing to " + action.to_lower()
		# Capture the exact target at click time. A delayed request must
		# never change its meaning when another player submits an edit.
		_queue.append({"player": _player, "action": action, "target": target,
			"packet": var_to_bytes({"target": target})})
		return action + " queued for the server"

func _init(copies: Array) -> void:
	for node in copies[0].positions:
		if node >= Sketch._ID_SPACE:
			_error = "Loaded node number overlaps the session ID space"
			return
	for doc: Sketch in copies:
		var peer := Batch.new(doc)
		if _peers.is_empty():
			_server = peer
		elif peer._base != _server._base:
			_error = "Different starting sketches"
			return
		doc._set_player(_peers.size() + 1)
		_views.append(_View.new(doc, _peers.size(), _pending, _log))
		_peers.append(peer)

func _submit(player: int, slot: int, fresh: bool) -> void:
	var batch := _peers[player]._capture()
	if not batch.before.paths and not batch.after.paths and not batch.before.has("origin"):
		return
	var revision := _views[player]._revision
	var packet := Batch._compact(batch, revision) if fresh else var_to_bytes({"slot": slot})
	var entry := {"player": player, "packet": packet, "slot": slot,
		"action": "Edit" if fresh else "Local reversal"}
	if player == 0:
		# Native UndoRedo already applied the edit on the authority.
		# Until delivery its slots can also undo or redo these new edits.
		var target: int = -1 if fresh else _host_slots[slot]
		if not fresh:
			entry.packet = var_to_bytes({"target": target})
		entry.accepted = _log.size()
		_host_slots[slot] = entry.accepted
		_record(player, batch, target, entry.packet.size(), {})
	else:
		entry.local = batch
	_pending.append(entry)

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
	_views[0]._revision = _log.size()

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

func _current(target: int) -> bool:
	for i in range(target + 1, _log.size()):
		# A queued shared redo can lose its branch before delivery.
		if _log[target].undone and _log[i].reverses == -1 and _log[i].player == _log[_log[target].root].player:
			return false
		if _log[i].reverses == target:
			return false
	return true

# Preserve the longest already-confirmed prefix. Roll back only local
# speculation, never through UndoRedo, so rollback cannot submit new edits.
func _deliver(player: int, local: Array, accepted: Array) -> bool:
	var peer := _peers[player]
	var common := 0
	while common < mini(local.size(), accepted.size()) and is_same(local[common], accepted[common].proposal):
		common += 1
	if _profiling:
		_kept[player] = common
	for i in range(local.size() - 1, common - 1, -1):
		if not peer._apply(local[i].local, false):
			_error = "Could not reverse local edit on player %d" % (player + 1)
			return false
	for i in range(common, accepted.size()):
		var message: Dictionary = bytes_to_var(accepted[i].wire)
		var batch := _inverse(peer, message.target) if message.has("target") else peer._expand(message)
		if not batch or not peer._apply(batch):
			_error = "Could not replay accepted edit on player %d" % (player + 1)
			return false
	return common != local.size() or common != accepted.size()

# A later append changes the successor of a previously appended path.
# Removing it can use today's successor without moving any surviving path.
# Keep the original preconditions for actual moves and all authored data.
func _inverse(peer: Batch, target: int, corrections := {}) -> Dictionary:
	var original := _history_batch(target)
	var before: Dictionary = original.after
	var after: Dictionary = original.before
	var previous: Dictionary = _log[target].corrections
	if previous.has("before"):
		corrections.after = previous.before
	var placement: Dictionary = previous.get("after", {}).duplicate(true)
	if before.order and not after.order:
		var current := peer._anchors(peer._order, before.order)
		if current.keys() == before.order.keys():
			for id in current:
				if before.order[id] != current[id]:
					placement.get_or_add("order", {})[id] = current[id]
			before.order = current
	if before.exclusive:
		for i in peer._node_order.size():
			var node = peer._node_order[i]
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

func _reject(reason: String) -> PackedByteArray:
	if _profiling:
		_decisions.append(reason)
	_rejected += 1
	return PackedByteArray()

# Resolve one request on the host. A pending undo names a native history
# slot, so it can only reverse a successful proposal from this delivery.
func _accept(entry: Dictionary, slots: Dictionary) -> PackedByteArray:
	var player: int = entry.player
	var message: Dictionary = bytes_to_var(entry.packet)
	var target: int = message.get("target", -1)
	if message.has("slot"):
		target = slots.get(message.slot, -1)
		if target < 0:
			return _reject("Original proposal rejected")
	if entry.has("slot"):
		slots[entry.slot] = -1
	var corrections := {}
	var batch: Dictionary
	if target >= 0:
		if not _current(target):
			_conflict = "Player %d: %s rejected. History changed." % [player + 1, entry.action]
			return _reject("History target superseded")
		batch = _inverse(_server, target, corrections)
	else:
		batch = _server._expand(message)
		if not batch or _intervened(player, message, batch):
			return _reject("Intervening edit")
	if not _server._apply(batch):
		if target >= 0:
			_conflict = "Player %d: %s rejected. Paths or joins changed." % [player + 1, entry.action]
		return _reject("Batch preconditions failed")
	if entry.has("slot"):
		slots[entry.slot] = _log.size()
	if _profiling:
		_decisions.append(_log.size())
	var wire: PackedByteArray = var_to_bytes({"target": target}) if target >= 0 else entry.packet
	_record(player, batch, target, wire.size(), corrections)
	return wire

func _flush() -> Array:
	_decisions.clear()
	_kept.clear()
	_conflict = ""
	var local := []
	var outcomes := []
	var accepted := []
	for peer in _peers:
		local.append([])
		outcomes.append({})
	# Host edits are already in the log, even if a guest clicked first
	# while delivery was held. Send that prefix in authoritative order.
	for entry in _pending:
		if entry.has("accepted"):
			accepted.append({"proposal": entry, "wire": entry.packet})
	var revision := _log.size()
	for entry in _pending:
		if entry.has("accepted"):
			if _profiling:
				_decisions.append(entry.accepted)
			continue
		if entry.has("local"):
			local[entry.player].append(entry)
		var wire := _accept(entry, outcomes[entry.player])
		if wire:
			accepted.append({"proposal": entry, "wire": wire})
	_pending.clear()
	_host_slots.clear()
	var changed := [0] if _log.size() > revision else []
	for player in range(1, _peers.size()):
		if _deliver(player, local[player], accepted):
			changed.append(player)
		if _error:
			break
		_views[player]._revision = _log.size()
	return changed
