extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# One accepted sequence for this sketch. Pending proposals are local
# speculation and never count as history until the authority accepts them.
var _server: Batch
var _peers: Array[Batch] = []
var _pending := []
var _log := []
var _views: Array[_View] = []
var _conflict := ""
var _rejected := 0
var _error := ""

# Diagnostics for the most recent delivery only. Indexed by proposal and
# player respectively. Keep these out of serialized edits and undo history.
var _profiling := false
var _decisions := []
var _kept := []

class _View extends RefCounted:
	var _doc: Sketch
	var _player: int
	var _queue: Array
	var _log: Array
	var _shared := false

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

func _init(master: Sketch, copies: Array) -> void:
	for node in master.positions:
		if node >= Sketch._ID_SPACE:
			_error = "Loaded node number overlaps the session ID space"
			return
	_server = Batch.new(master)
	for doc: Sketch in copies:
		var peer := Batch.new(doc)
		if peer._base != _server._base:
			_error = "Different starting sketches"
			return
		doc._set_player(_peers.size() + 1)
		_views.append(_View.new(doc, _peers.size(), _pending, _log))
		_peers.append(peer)

func _submit(player: int, slot: int, fresh: bool) -> void:
	var batch := _peers[player]._capture()
	if batch.before.paths or batch.after.paths or batch.before.has("origin"):
		var packet := Batch._compact(batch, _log.size()) if fresh else var_to_bytes({"slot": slot})
		_pending.append({"player": player, "packet": packet, "local": batch,
			"slot": slot, "action": "Edit" if fresh else "Local reversal"})

func _record(player: int, packet: PackedByteArray, target: int, size: int) -> void:
	var root := _log.size() if target < 0 else int(_log[target].root)
	_log.append({"player": player, "packet": packet, "reverses": target,
		"size": size, "root": root, "undone": target >= 0 and not _log[target].undone})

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
		_kept.append(common)
	for i in range(local.size() - 1, common - 1, -1):
		if not peer._replay(local[i].local, false):
			_error = "Could not reverse local edit on player %d" % (player + 1)
			return false
	for i in range(common, accepted.size()):
		var message: Dictionary = bytes_to_var(accepted[i].wire)
		var batch := _inverse(peer, message.target) if message.has("target") else peer._expand(message)
		if not batch or not peer._replay(batch):
			_error = "Could not replay accepted edit on player %d" % (player + 1)
			return false
	return common != local.size() or common != accepted.size()

# A later append changes the successor of a previously appended path.
# Removing it can use today's successor without moving any surviving path.
# Keep the original preconditions for actual moves and all authored data.
func _inverse(peer: Batch, target: int) -> Dictionary:
	var original: Dictionary = bytes_to_var(_log[target].packet)
	var before: Dictionary = original.after
	var after: Dictionary = original.before
	_refresh_removal(peer, before, after)
	return {"base": original.base, "before": before, "after": after}

func _refresh_removal(peer: Batch, before: Dictionary, after: Dictionary) -> void:
	if before.order and not after.order:
		var current := peer._anchors(peer._order, before.order)
		if current.keys() == before.order.keys():
			before.order = current
	if before.exclusive:
		for i in peer._node_order.size():
			var node = peer._node_order[i]
			if before.exclusive.has(node):
				before.exclusive[node] = i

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
		var change: Dictionary = bytes_to_var(prior.packet)
		if message.after.has("origin") and change.after.has("origin"):
			return true
		for id in message.ids:
			if change.before.paths.has(id) or change.after.paths.has(id):
				return true
		# A new attachment must not turn a requested node retirement into
		# a silent partial deletion. Independent additions can share a join.
		for node in change.after.exclusive:
			if batch.after.exclusive.has(node):
				return true
		for id in change.after.paths:
			var path: Dictionary = change.after.paths[id]
			var old: Dictionary = change.before.paths.get(id, {})
			for node in [path.start, path.finish]:
				if old and node in [old.start, old.finish]:
					continue
				if not _server._doc._nodes.has(node):
					continue
				for i in _server._doc._nodes[node]._indices():
					var touched: int = _server._doc.paths[i]._path_id
					if batch.before.paths.has(touched) and not batch.after.paths.has(touched):
						return true
	return false

func _flush() -> Array:
	_decisions.clear()
	_kept.clear()
	_conflict = ""
	var local := []
	var outcomes := []
	var accepted := []
	var changed := []
	for peer in _peers:
		local.append([])
		outcomes.append({})
	for entry in _pending:
		var player: int = entry.player
		var request: bool = entry.action in ["Undo", "Redo"]
		var message: Dictionary = bytes_to_var(entry.packet)
		var target: int = message.get("target", -1)
		if not request:
			local[player].append(entry)
		if entry.action == "Local reversal":
			# A rejected proposal cannot be undone, even if a different
			# author happened to submit an identical change.
			target = outcomes[player].get(message.slot, -1)
			if target < 0:
				if _profiling:
					_decisions.append("Original proposal rejected")
				_rejected += 1
				continue
		var batch := _inverse(_server, target) if target >= 0 else _server._expand(message)
		var current := _current(target) if target >= 0 else (batch and not _intervened(player, message, batch))
		var ok := current and _server._replay(batch)
		if not request:
			outcomes[player][entry.slot] = _log.size() if ok else -1
		if not ok:
			if _profiling:
				_decisions.append("Batch preconditions failed" if current else (
					"History target superseded" if target >= 0 else "Intervening edit"))
			if target >= 0:
				_conflict = "Player %d: %s rejected. History, paths or joins changed." % [player + 1, entry.action]
			_rejected += 1
			continue
		var packet := var_to_bytes(batch)
		if _profiling:
			_decisions.append(_log.size())
		var wire: PackedByteArray = var_to_bytes({"target": target}) if target >= 0 else entry.packet
		_record(player, packet, target, wire.size())
		accepted.append({"proposal": entry, "wire": wire})
	_pending.clear()
	for player in _peers.size():
		if _deliver(player, local[player], accepted):
			changed.append(player)
		if _error:
			break
	return changed
