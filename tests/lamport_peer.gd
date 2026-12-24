extends "../addons/tunnelx/editing/reconciliation.gd"

# One peer, one drawing. _timeline retains every packet. The inherited _log
# is just the applied subsequence, for local history and inverse construction.
# Pack (logical time, participant) into a sortable int. Zero denotes the XML.
var _clock := 0
var _timeline := []
var _writers := {} # path ID -> most recent applied edit, 0 key for origin
var _applied := {} # stable edit ID -> temporary index in _log
var _outbox: Array[PackedByteArray] = []
var _label := ""
var _rollbacks := 0
var _redisplay := false

static func _name(id: int) -> String:
	return "%d/P%d" % [id >> 8, id & 255]

func _new_message(label: String) -> Dictionary:
	_clock += 1
	return {"base": _batch._base, "id": (_clock << 8) | (_player + 1), "action": label}

func _entry(message: Dictionary, packet: PackedByteArray) -> Dictionary:
	return {"id": message.id, "action": message.action, "packet": packet, "index": -1, "reason": ""}

# Native editor actions have already changed the sketch. Capture once, never
# send a rollback, and never put an array index on the wire.
func _stage(edit: Dictionary, slot: int, fresh: bool) -> void:
	var message := _new_message(_label)
	var target := -1
	if fresh:
		message.ids = PackedInt64Array(edit.before.paths.keys())
		message.after = edit.after
		message.retired = PackedInt64Array(edit.before.exclusive.keys())
		message.versions = {}
		for id in message.ids:
			if _writers.has(id):
				message.versions[id] = _writers[id]
		if edit.before.has("origin"):
			message.versions[0] = _writers.get(0, 0)
	else:
		message.target = _slots[slot]
		target = _applied[message.target]
	var packet := var_to_bytes(message)
	var event := _entry(message, packet)
	_timeline.append(event)
	_accept(event, edit, target, {})
	_slots[slot] = message.id
	_outbox.append(packet)

func _request(redo: bool) -> String:
	var index := _target(redo)
	if index < 0 or _error:
		return "No eligible edit"
	var message := _new_message("Redo" if redo else "Undo")
	message.target = _log[index].id
	var packet := var_to_bytes(message)
	var event := _entry(message, packet)
	_timeline.append(event)
	_apply_event(event)
	_outbox.append(packet)
	_batch._finish_geometry()
	_redisplay = true
	return event.reason if event.reason else message.action + " " + _name(message.target)

func _accept(event: Dictionary, edit: Dictionary, target: int, corrections: Dictionary) -> void:
	event.index = _log.size()
	_applied[event.id] = event.index
	_record((event.id & 255) - 1, edit, target, event.packet.size(), corrections)
	var entry: Dictionary = _log.back()
	entry.id = event.id
	entry.previous = {}
	var root: Dictionary = _log[entry.root]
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
	_slots.clear()
	_batch._finish_geometry()
	_redisplay = true
