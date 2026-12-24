extends RefCounted

const Sketch = preload("../document/sketch.gd")
const Batch = preload("edit_batch.gd")

# In-process experiment. One delivery round starts from a common confirmed
# sketch. While replies are held, each editor continues on its own copy.
var _server: Batch
var _peers: Array[Batch] = []
var _pending := []
var _accepted := 0
var _rejected := 0
var _renumbered := 0
var _error := ""

func _init(master: Sketch, copies: Array) -> void:
	_server = Batch.new(master)
	var pool := Sketch._PathRanges.new(master._next_path_id)
	for doc: Sketch in copies:
		var peer := Batch.new(doc)
		if peer._base != _server._base:
			_error = "Different starting sketches"
			return
		doc._reserve_paths(pool)
		_peers.append(peer)

func _submit(player: int) -> void:
	var batch := _peers[player]._capture()
	if batch.before.paths or batch.after.paths or batch.before.has("origin"):
		_pending.append([player, var_to_bytes(batch)])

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

func _flush() -> Array:
	var local := []
	var aliases := []
	var missing := []
	var accepted := []
	var changed := []
	for peer in _peers:
		local.append([])
		aliases.append({})
		missing.append({})
	for entry in _pending:
		var player: int = entry[0]
		local[player].append(entry[1])
		var batch: Dictionary = bytes_to_var(entry[1])
		var proposed: Dictionary = aliases[player].duplicate()
		var created: Array = batch.after.exclusive.keys()
		for id in created:
			missing[player].erase(id)
		if _depends_on_rejection(batch, missing[player]) or not _accept(batch, proposed):
			for id in created:
				missing[player][id] = true
			_rejected += 1
		else:
			aliases[player] = proposed
			accepted.append(var_to_bytes(batch))
			_accepted += 1
	_pending.clear()
	for player in _peers.size():
		if _deliver(player, local[player], accepted):
			changed.append(player)
		if _error:
			break
	return changed
