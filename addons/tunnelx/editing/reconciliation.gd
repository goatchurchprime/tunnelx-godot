extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# In-process experiment. One delivery round starts from a common confirmed
# sketch. While replies are held, each editor continues on its own copy.
var _server: Batch
var _peers: Array[Batch] = []
var _pending := []
var _histories: Array[_History] = []
var _conflict := ""
var _accepted := 0
var _rejected := 0
var _renumbered := 0
var _error := ""

# Only the shared sketch uses this history. Both stacks hold accepted
# packets, so undoing an undo (redo) uses the same inversion rule.
class _History extends RefCounted:
	var _undo := []
	var _redo := []
	var _doc: Sketch
	var _player: int
	var _queue: Array

	func _init(doc: Sketch, player: int, queue: Array) -> void:
		_doc = doc
		_player = player
		_queue = queue

	func _request(redo: bool) -> String:
		var action := "Redo" if redo else "Undo"
		for entry in _queue:
			if entry[0] == _player:
				return "Waiting for delivery before another history request"
		var stack := _redo if redo else _undo
		if stack.is_empty():
			return "Nothing to " + action.to_lower()
		_queue.append([_player, stack.back(), action])
		return action + " queued for the server"

	func _confirmed(packet: PackedByteArray, action: String) -> void:
		match action:
			"Undo", "Local undo":
				_undo.pop_back()
				_redo.append(packet)
			"Redo":
				_redo.pop_back()
				_undo.append(packet)
			_:
				_redo.clear()
				_undo.append(packet)

func _init(master: Sketch, copies: Array) -> void:
	_server = Batch.new(master)
	var pool := Sketch._PathRanges.new(master._next_path_id)
	for doc: Sketch in copies:
		var peer := Batch.new(doc)
		if peer._base != _server._base:
			_error = "Different starting sketches"
			return
		doc._reserve_paths(pool)
		_histories.append(_History.new(doc, _peers.size(), _pending))
		_peers.append(peer)

func _submit(player: int, local_undo := false) -> void:
	var batch := _peers[player]._capture()
	if batch.before.paths or batch.after.paths or batch.before.has("origin"):
		_pending.append([player, var_to_bytes(batch), "Local undo" if local_undo else "Edit"])

# Only a new endpoint may be renamed. References to an existing junction
# retain its number. Aliases last until this player's queued edits have
# all been processed, so a continuation can join an unconfirmed stroke.
static func _translate(side: Dictionary, aliases: Dictionary) -> void:
	if not aliases:
		return
	for path in side.paths.values():
		path.start = aliases.get(path.start, path.start)
		path.finish = aliases.get(path.finish, path.finish)
	var translated := {}
	for id in side.exclusive:
		translated[aliases.get(id, id)] = side.exclusive[id]
	side.exclusive = translated

func _accept(batch: Dictionary, aliases: Dictionary) -> bool:
	var doc := _server._doc
	var created: Dictionary = batch.after.exclusive
	_translate(batch.before, aliases)
	var changes := 0
	if created:
		# Reserve all non-clashing numbers before choosing replacements.
		var next := maxi(int(doc.positions.keys().max()), int(created.keys().max())) + 1
		for id in created:
			aliases.erase(id)
			if doc.positions.has(id):
				aliases[id] = next
				next += 1
				changes += 1
	_translate(batch.after, aliases)
	if not _server._replay(batch):
		return false
	_renumbered += changes
	return true

# Preserve the longest already-confirmed prefix. Roll back only local
# speculation, never through UndoRedo, so rollback cannot submit new edits.
func _deliver(player: int, local: Array, accepted: Array) -> bool:
	var peer := _peers[player]
	var common := 0
	while common < mini(local.size(), accepted.size()) and local[common] == accepted[common]:
		common += 1
	for i in range(local.size() - 1, common - 1, -1):
		if not peer._replay(bytes_to_var(local[i]), false):
			_error = "Could not reverse local edit on player %d" % (player + 1)
			return false
	for i in range(common, accepted.size()):
		if not peer._replay(bytes_to_var(accepted[i])):
			_error = "Could not replay accepted edit on player %d" % (player + 1)
			return false
	return common != local.size() or common != accepted.size()

# A rejected stroke's new endpoint numbers might belong to somebody
# else on the server. Never let a queued continuation join them by accident.
static func _depends_on_rejection(batch: Dictionary, missing: Dictionary) -> bool:
	if not missing:
		return false
	for side in [batch.before, batch.after]:
		for path in side.paths.values():
			if missing.has(path.start) or missing.has(path.finish):
				return true
	return false

# A later append changes the successor of a previously appended path.
# Removing it can use today's successor without moving any surviving path.
# Keep the original preconditions for actual moves and all authored data.
func _inverse(packet: PackedByteArray) -> Dictionary:
	var original: Dictionary = bytes_to_var(packet)
	var before: Dictionary = original.after
	var after: Dictionary = original.before
	_refresh_removal(before, after)
	return {"base": original.base, "before": before, "after": after}

func _refresh_removal(before: Dictionary, after: Dictionary) -> void:
	if before.order and not after.order:
		var current := _server._anchors(_server._order, before.order)
		if current.keys() == before.order.keys():
			before.order = current
	if before.exclusive:
		for i in _server._node_order.size():
			var node = _server._node_order[i]
			if before.exclusive.has(node):
				before.exclusive[node] = i

func _flush() -> Array:
	_conflict = ""
	var local := []
	var outcomes := []
	var aliases := []
	var missing := []
	var accepted := []
	var changed := []
	for peer in _peers:
		local.append([])
		outcomes.append([])
		aliases.append({})
		missing.append({})
	for entry in _pending:
		var player: int = entry[0]
		var action: String = entry[2]
		var request := action in ["Undo", "Redo"]
		# History requests wait for acceptance. Only ordinary edits have
		# already been applied on the originating editor.
		if not request:
			local[player].append(entry[1])
		var batch: Dictionary = _inverse(entry[1]) if request else bytes_to_var(entry[1])
		# If the local action lost a race, its pending undo must not
		# reverse the winner's identical change or pop an older action.
		if action == "Local undo":
			if not outcomes[player].pop_back():
				_rejected += 1
				continue
			_refresh_removal(batch.before, batch.after)
		var proposed: Dictionary = aliases[player].duplicate()
		var created: Array = batch.after.exclusive.keys()
		for id in created:
			missing[player].erase(id)
		var ok := not _depends_on_rejection(batch, missing[player]) and _accept(batch, proposed)
		if action == "Edit":
			outcomes[player].append(ok)
		if not ok:
			for id in created:
				missing[player][id] = true
			if request:
				_conflict = "Player %d: %s rejected. Paths or joins have changed." % [player + 1, action]
			_rejected += 1
		else:
			aliases[player] = proposed
			var packet := var_to_bytes(batch)
			_histories[player]._confirmed(packet, action)
			accepted.append(packet)
			_accepted += 1
	_pending.clear()
	for player in _peers.size():
		if _deliver(player, local[player], accepted):
			changed.append(player)
		if _error:
			break
	return changed
