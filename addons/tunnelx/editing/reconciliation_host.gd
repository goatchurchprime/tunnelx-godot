extends "reconciliation.gd"

# One host and one reliable ordered guest link. Host edits are applied by
# the editor immediately. Only serialized requests enter the inbox.
var _inbox := []
var _next_request := 1
var _delivered := 0
var _accepted := []
var _rejections := []
var _guest_outcomes := {}

func _stage(edit: Dictionary, slot: int, fresh: bool) -> void:
	var target: int = -1 if fresh else _slots[slot]
	var packet := Batch._compact(edit, _log.size()) if fresh else var_to_bytes({"target": target})
	var entry := _queue({"edit": packet} if fresh else {"target": target}, "Edit" if fresh else "Local reversal")
	entry.accepted = _log.size()
	_slots[slot] = entry.accepted
	_record(0, edit, target, packet.size(), {})

func _receive(packet: PackedByteArray) -> void:
	if _error:
		return
	var request = bytes_to_var(packet)
	if not _ready_for_edits or not request is Dictionary or request.get("seq") != _next_request:
		_error = "Out-of-order guest request"
		return
	_next_request += 1
	_inbox.append(request)

# A pending reversal refers to an earlier request, possibly already acknowledged.
# Rejected proposals never acquire a history index.
func _accept(request: Dictionary, player: int, outcomes: Dictionary, item: Dictionary) -> String:
	var target: int = request.get("target", -1)
	if request.has("reverse"):
		target = outcomes.get(request.reverse, -1)
		if target < 0:
			return "Original proposal rejected"
	var corrections := {}
	var batch: Dictionary
	var size: int
	if target >= 0:
		if target >= _log.size() or not _current(target):
			return "History target superseded"
		item.target = target
		batch = _inverse(target, corrections)
		size = var_to_bytes({"target": target}).size()
	elif request.has("edit"):
		var message: Dictionary = bytes_to_var(request.edit)
		if message.revision < 0 or message.revision > _delivered:
			_error = "Guest revision does not match the last delivery"
			return _error
		batch = _batch._expand(message)
		if not batch or _intervened(player, message, batch):
			return "Intervening edit"
		size = request.edit.size()
	else:
		return "Invalid history request"
	if not _batch._apply(batch):
		return "Batch preconditions failed"
	_changed = true
	outcomes[request.seq] = _log.size()
	_record(player, batch, target, size, corrections)
	return ""

func _reply(hold := false) -> PackedByteArray:
	if _error or not _ready_for_edits:
		return PackedByteArray()
	_changed = false
	_conflict = ""
	var accepted := []
	var requests := []
	for entry in _pending:
		var message: Dictionary = bytes_to_var(entry.packet)
		if entry.has("accepted"):
			message.author = 0
			accepted.append(message)
		else:
			requests.append(message)
	# Local history requests precede proposals still in transit.
	for author in [0, 1]:
		var outcomes := _guest_outcomes if author == 1 else {}
		for request in (requests if author == 0 else _inbox):
			var item := {"author": author, "seq": request.seq}
			var reason := _accept(request, author, outcomes, item)
			if _error:
				return PackedByteArray()
			if not reason:
				accepted.append(item)
				continue
			_rejected += 1
			if request.has("target"):
				_conflict = "Player %d history request rejected. %s" % [author + 1, reason]
			if author == 1:
				_rejections.append({"seq": request.seq, "reason": reason})
	# Host strokes are committed immediately, even if an older history
	# request is waiting. Number these outbound changes in commit order.
	for item in accepted:
		if item.author == 0:
			item.seq = _delivered + _accepted.size() + 1
		_accepted.append(item)
	_inbox.clear()
	_finish()
	if hold:
		return PackedByteArray()
	# All requests through this sequence have an outcome, including rejections.
	var reply := var_to_bytes({"revision": _delivered, "processed": _next_request - 1,
		"accepted": _accepted, "rejected": _rejections})
	_delivered = _log.size()
	_accepted.clear()
	_rejections.clear()
	return reply
