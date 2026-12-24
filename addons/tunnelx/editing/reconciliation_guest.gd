extends "reconciliation.gd"

# The reliable link may have delivered requests while replies are held.
var _sent_count := 0
var _processed := 0
var _outcomes := {}

func _stage(edit: Dictionary, slot: int, fresh: bool) -> void:
	var request := {"edit": Batch._compact(edit, _log.size())} if fresh else {"reverse": _slots[slot]}
	var entry := _queue(request, "Edit" if fresh else "Local reversal")
	entry.local = edit
	_slots[slot] = entry.seq

func _requests() -> Array[PackedByteArray]:
	var packets: Array[PackedByteArray] = []
	while _sent_count < _pending.size():
		packets.append(_pending[_sent_count].packet.duplicate())
		_sent_count += 1
	return packets

# Only the prefix processed by the host needs outcomes. Later requests
# can already be travelling in the opposite direction.
func _ordered(reply: Dictionary, pending: Dictionary) -> bool:
	if reply.get("revision") != _log.size() or not reply.get("accepted") is Array or not reply.get("rejected") is Array:
		return false
	if not reply.get("processed") is int or reply.processed < _processed or reply.processed > _processed + _sent_count:
		return false
	for i in range(reply.processed - _processed):
		var entry: Dictionary = _pending[i]
		pending[entry.seq] = entry
	var unanswered := pending.duplicate()
	var last_guest := 0
	var outcomes := {}
	var revision := _log.size()
	for item in reply.accepted:
		if item.author == 0:
			if item.seq != revision + 1 or item.has("target") == item.has("edit"):
				return false
		elif item.author == 1:
			if item.seq <= last_guest or not unanswered.erase(item.seq):
				return false
			last_guest = item.seq
			var request: Dictionary = bytes_to_var(pending[item.seq].packet)
			if item.has("edit") or request.has("edit") == item.has("target"):
				return false
			if request.has("target") and request.target != item.target:
				return false
			if request.has("reverse") and outcomes.get(request.reverse, _outcomes.get(request.reverse, -1)) != item.target:
				return false
			outcomes[item.seq] = revision
		else:
			return false
		if item.has("target") and (item.target < 0 or item.target >= revision):
			return false
		revision += 1
	for rejection in reply.rejected:
		if not unanswered.erase(rejection.seq):
			return false
	return unanswered.is_empty()

func _receive(packet: PackedByteArray) -> void:
	if _error:
		return
	var pending := {}
	var local := []
	for entry in _pending:
		if entry.get("local", {}):
			local.append(entry)
	var reply = bytes_to_var(packet)
	if not _ready_for_edits or not reply is Dictionary or not _ordered(reply, pending):
		_error = "Out-of-order or incomplete host reply"
		return
	_conflict = ""
	_rejected += reply.rejected.size()
	for rejection in reply.rejected:
		_conflict = "Request %d rejected. %s" % [rejection.seq, rejection.reason]
	# Keep the exact prefix already in place. Rollback is private and
	# never enters UndoRedo or emits a new proposal.
	_kept = 0
	while _kept < mini(local.size(), reply.accepted.size()):
		var item: Dictionary = reply.accepted[_kept]
		if item.author != 1 or item.seq != local[_kept].seq:
			break
		# A delayed reversal may need new drawing-order anchors. Rebuild
		# its history corrections against the same revision as the host.
		if item.has("target") and item.target < _log.size():
			break
		_kept += 1
	_changed = _kept != local.size() or _kept != reply.accepted.size()
	for i in range(local.size() - 1, _kept - 1, -1):
		if not _batch._apply(local[i].local, false):
			_error = "Could not reverse guest edit"
			return
	for i in reply.accepted.size():
		var item: Dictionary = reply.accepted[i]
		var corrections := {}
		var target: int = item.get("target", -1)
		var edit: Dictionary
		var size: int
		if target >= 0:
			edit = local[i].local if i < _kept else _inverse(target, corrections)
			size = var_to_bytes({"target": target}).size()
		else:
			# The acknowledgement carries no copy of our own edit.
			var body: PackedByteArray = item.edit if item.author == 0 else bytes_to_var(pending[item.seq].packet).edit
			size = body.size()
			edit = local[i].local if i < _kept else _batch._expand(bytes_to_var(body))
		if i >= _kept and (not edit or not _batch._apply(edit)):
			_error = "Could not apply accepted edit at revision %d" % _log.size()
			return
		if item.author == 1:
			_outcomes[item.seq] = _log.size()
		_record(item.author, edit, target, size, corrections)
	_processed = reply.processed
	_pending = _pending.slice(pending.size())
	_sent_count -= pending.size()
	_slots.clear()
	_reapply_pending()
	if _changed:
		_batch._finish_geometry()

# Preserve the original bytes and revision for the host. A conflicting edit
# stays queued, but is no longer shown on top of the authoritative drawing.
func _reapply_pending() -> void:
	var applied := {}
	for entry in _pending:
		var request: Dictionary = bytes_to_var(entry.packet)
		var edit := {}
		if request.has("edit"):
			var message: Dictionary = bytes_to_var(request.edit)
			edit = _batch._expand(message)
			if edit and _intervened(_player, message, edit):
				edit = {}
		elif request.has("reverse"):
			if applied.has(request.reverse):
				var prior: Dictionary = applied[request.reverse]
				edit = {"base": prior.base, "before": prior.after, "after": prior.before}
			elif _outcomes.has(request.reverse) and _current(_outcomes[request.reverse]):
				edit = _inverse(_outcomes[request.reverse])
		else:
			continue
		entry.local = {}
		if edit and _batch._apply(edit):
			entry.local = edit
			applied[entry.seq] = edit
			_changed = true
