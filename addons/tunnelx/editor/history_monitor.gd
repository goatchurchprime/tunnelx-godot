extends VBoxContainer

# Optional editor inspector. References accepted packets
# by log index. Traffic is a bounded trace, never used for reconciliation.
const Session = preload("../editing/reconciliation.gd")
const TRACE_LIMIT := 1000
const BLUE := Color("195b9b")
const GREEN := Color("116856")
const RED := Color("ad3131")
const OCHRE := Color("895500")

@onready var _rows: Tree = $Body/Rows
@onready var _details: TextEdit = $Body/Inspection/Details
var _editor
var _player := -1
var _local: Session.Batch
var _history: UndoRedo
var _session: Session
var _names := []
var _queued := []
var _traffic := []
var _round := 1
var _sent := 0
var _replayed := 0
var _updating := false
var _dirty := false

func _ready() -> void:
	$Bar/Traffic.toggled.connect(func(_pressed): _refresh())
	$Bar/Follow.toggled.connect(func(enabled):
		if enabled: _refresh())
	$Bar/Expand.toggled.connect(func(enabled):
		size_flags_vertical = Control.SIZE_EXPAND_FILL if enabled else Control.SIZE_FILL
		$Bar/Expand.text = "Shrink" if enabled else "Expand")
	_rows.item_selected.connect(_inspect)
	visibility_changed.connect(_visibility)
	set_process(false)

func _watch(session: Session, player := -1) -> void:
	_player = player
	_session = session
	_visibility()

func _visibility() -> void:
	set_process(false)
	if not is_visible_in_tree():
		_detach()
		_rows.clear()
		_details.text = ""
		_queued.clear()
		_traffic.clear()
		_names.clear()
		_sent = 0
		_replayed = 0
		_round = 1
		return
	var shared: bool = _session != null and (_player < 0 or _editor.document == _session._peers[_player]._doc)
	if _player >= 0:
		$Bar/History.text = "History"
		$Bar/Traffic.text = "Traffic"
		$Bar/Follow.text = "Follow"
	$Bar/History.visible = shared
	$Bar/Traffic.visible = shared
	$Bar/Follow.set_pressed_no_signal(true)
	if not shared:
		$Bar/Targets.text = "Local edit estimates"
		if not _editor or not _editor.document or _editor.document._dirty_paths != null:
			$Summary.text = "Open a sketch to profile edits."
			return
		_local = Session.Batch.new(_editor.document)
		# Undo can restore XML paths deleted before profiling started.
		for path in _editor.document._owned_paths:
			if path._xml:
				_local._sources.get_or_add(path._xml.begin, path._path_id)
		_history = _editor._history
		_history.version_changed.connect(_capture_local)
		_refresh()
		return
	set_process(true)
	# The accepted history belongs to the sketch. Closed intervals have
	# no traffic trace or UndoRedo action labels.
	for entry in _session._log:
		_names.append("Edit" if entry.reverses < 0 else (
			("Undo " if entry.undone else "Redo ") + _ref(entry.reverses)))
	_targets()
	_observe()

func _exit_tree() -> void:
	_detach()

func _detach() -> void:
	if _local:
		_history.version_changed.disconnect(_capture_local)
		_local._doc._dirty_paths = null
		_history = null
		_local = null

func _capture_local() -> void:
	var batch := _local._capture()
	if not batch.before.paths and not batch.after.paths and not batch.before.has("origin"):
		return
	var packet := Session.Batch._compact(batch, _round - 1)
	_sent += packet.size()
	var action := _history.get_current_action_name() if _history.is_committing_action() else "Undo / redo"
	_event("Local", action, -1, packet, "Estimate", BLUE)
	_round += 1
	_changed()

func _process(_delta: float) -> void:
	# Undo requests enter the queue directly, without version_changed.
	if _session and _session._pending.size() > _queued.size():
		_observe()

static func _ref(index: int) -> String:
	return "#%d" % (index + 1) if index >= 0 else "—"

func _targets() -> void:
	var labels := PackedStringArray()
	for view in _session._views:
		if _player >= 0 and view._player != _player:
			continue
		labels.append("P%d   Undo %s   Redo %s" % [view._player + 1,
			_ref(view._target(false)), _ref(view._target(true))])
	$Bar/Targets.text = "        ·        ".join(labels)
	$Bar/Targets.tooltip_text = "Targets in the accepted history. Draft points and pending local edits take priority."

func _observe(label := "") -> void:
	while _queued.size() < _session._pending.size():
		var i := _queued.size()
		var entry: Dictionary = _session._pending[i]
		var action: String = entry.action
		if entry.has("target"):
			action += " " + _ref(entry.target)
		elif i == _session._pending.size() - 1 and label:
			action = label
		var packet: PackedByteArray = entry.get("packet", PackedByteArray())
		var accepted: int = entry.get("accepted", -1)
		if accepted >= 0:
			if accepted == _names.size():
				_names.append(action)
			var host: Dictionary = _session._log[accepted]
			if host.reverses >= 0:
				_names[accepted] = ("Undo " if host.undone else "Redo ") + _ref(host.reverses)
		_queued.append({"player": entry.player, "action": action, "packet": packet, "accepted": accepted,
			"target": entry.get("target", -1), "round": _round})
	_changed()

func _event(route: String, action: String, index: int, packet: PackedByteArray,
		note: String, colour: Color, target := -1) -> void:
	if _traffic.size() >= TRACE_LIMIT:
		_traffic.pop_front()
	_traffic.append({"round": _round, "route": route, "action": action, "index": index,
		"packet": packet, "note": note, "colour": colour, "target": target})

func _delivered() -> void:
	var local := []
	for peer in _session._peers:
		local.append([])
	var accepted := []
	for i in _queued.size():
		var q: Dictionary = _queued[i]
		var player := "P%d" % (q.player + 1)
		var decision = _session._decisions[i]
		var watching: bool = _player in [-1, 0, q.player]
		if q.player != 0:
			if watching:
				if _player == 0:
					_replayed += q.packet.size()
				else:
					_sent += q.packet.size()
				_event(player + " → P1", q.action, -1, q.packet,
					"Submitted" if q.target < 0 else "History request by reference", BLUE, q.target)
			if q.target < 0:
				local[q.player].append(q)
		elif watching:
			_event("P1 local", q.action, -1, q.packet, "Host action", BLUE, q.target)
		if decision is String:
			if watching:
				_event("P1 → " + player if q.player else "P1 local", q.action, -1, q.packet, "Rejected · " + decision, RED, q.target)
			continue
		var entry: Dictionary = _session._log[decision]
		var name: String = q.action
		if entry.reverses >= 0:
			name = ("Undo " if entry.undone else "Redo ") + _ref(entry.reverses)
		if q.accepted < 0:
			_names.append(name)
		accepted.append(decision)
		if watching:
			_event("P1 → " + player if q.player else "P1 local", name, decision, PackedByteArray(), "Accepted " + _ref(decision), GREEN)
	accepted.sort()
	for player in _session._kept:
		if _player not in [-1, 0, player]:
			continue
		var kept: int = _session._kept[player]
		var who := "P%d" % (player + 1)
		if _player != 0:
			for i in kept:
				_event(who + " local", _names[accepted[i]], accepted[i], PackedByteArray(), "Kept in place", GREEN)
			for i in range(local[player].size() - 1, kept - 1, -1):
				var q: Dictionary = local[player][i]
				_event(who + " local", q.action, -1, q.packet, "Private rollback", OCHRE)
		for i in range(kept, accepted.size()):
			var index: int = accepted[i]
			if _player == 0:
				_sent += _session._log[index].size
			else:
				_replayed += _session._log[index].size
			_event("P1 → " + who, _names[index], index, PackedByteArray(), "Replay " + _ref(index), BLUE)
	_round += 1
	_queued.clear()
	_targets()
	_changed()

func _changed() -> void:
	_dirty = true
	if is_visible_in_tree():
		if $Bar/Follow.button_pressed:
			_refresh()
		else:
			_summary()

func _summary() -> void:
	var text := "%d edits   ·   %s estimated compact payload   ·   No network connection" % [
		_round - 1, String.humanize_size(_sent)]
	if not _local:
		var totals := "%s submitted / %s replayed" if _player < 0 else "%s sent / %s received"
		text = (totals + "   ·   %d queued   ·   %d accepted   ·   %d rejected") % [
			String.humanize_size(_sent), String.humanize_size(_replayed),
			_queued.size(), _session._log.size(), _session._rejected]
	if _dirty:
		text = "New activity — tick Follow to resume     " + text
	$Summary.text = text
	$Summary.tooltip_text = text + "\nPayload totals while open. In-process simulation. No network headers or response sizes. Last %d traffic events retained." % TRACE_LIMIT

func _row(parent: TreeItem, cells: Array, data: Dictionary, colour: Color) -> void:
	var row := _rows.create_item(parent)
	for i in cells.size():
		row.set_text(i, str(cells[i]))
	row.set_custom_color(1, colour)
	row.set_custom_color(3, colour)
	row.set_metadata(0, data)

func _refresh() -> void:
	_updating = true
	_dirty = false
	var traffic: bool = _local != null or $Bar/Traffic.button_pressed
	var titles := ["Round", "Route", "Action", "Result", "Bytes"] if traffic else ["Edit", "Author", "Action", "State", "Bytes"]
	_rows.clear()
	var root := _rows.create_item()
	for i in titles.size():
		_rows.set_column_title(i, titles[i])
		_rows.set_column_expand(i, i in [2, 3])
		var widths := [45, 80 if traffic else 48, 70, 64, 56] if size.x < 900 else [56, 114 if traffic else 72, 92, 105, 70]
		_rows.set_column_custom_minimum_width(i, widths[i])
	if traffic:
		for event in _traffic:
			var bytes := "—"
			if event.note in ["Submitted", "History request by reference", "Estimate"]:
				bytes = str(event.packet.size())
			elif event.note.begins_with("Replay "):
				bytes = str(_session._log[event.index].size)
			_row(root, [event.round, event.route, event.action, event.note, bytes], event, event.colour)
	else:
		var reversed_by := {}
		for i in _session._log.size():
			var entry: Dictionary = _session._log[i]
			if entry.reverses >= 0:
				reversed_by[entry.reverses] = i
		for i in _session._log.size():
			var entry: Dictionary = _session._log[i]
			var state := "Undo applied" if entry.undone else "Active"
			if i in reversed_by:
				state = "Reversed by " + _ref(reversed_by[i])
			_row(root, [_ref(i), "P%d" % (entry.player + 1), _names[i], state, entry.size],
				{"index": i, "note": state}, BLUE if entry.player == 0 else GREEN)
	for q in _queued:
		if q.accepted >= 0 and not traffic:
			continue
		if traffic and _player > 0 and q.player != _player:
			continue
		_row(root, [str(q.round) if traffic else "…", "P%d" % (q.player + 1), q.action, "Outbound" if q.accepted >= 0 else "Pending",
			str(q.packet.size()) if q.packet else "—"], q, OCHRE)
	_updating = false
	_summary()
	if root.get_child_count():
		_updating = true
		root.get_child(-1).select(0)
		_rows.scroll_to_item(root.get_child(-1))
		_inspect()
		_updating = false
	elif _local:
		$Body/Inspection/Title.text = "Local edits"
		_details.text = "Edit the sketch to estimate compact payloads. Local undo and redo are measured as edits."
	else:
		$Body/Inspection/Title.text = "Simulated traffic" if traffic else "Global history"
		_details.text = "Draw in either pane. Turn on Hold edits to inspect the queue before pressing Deliver."

func _inspect() -> void:
	var row := _rows.get_selected()
	if not row:
		return
	if not _updating:
		$Bar/Follow.set_pressed_no_signal(false)
	var data: Dictionary = row.get_metadata(0)
	var index: int = maxi(data.get("index", -1), data.get("target", -1))
	var packet: PackedByteArray = data.get("packet", PackedByteArray())
	var heading := "%s    %s    %s" % [row.get_text(1), row.get_text(2), row.get_text(3)]
	var lines := PackedStringArray()
	if index >= 0:
		var entry: Dictionary = _session._log[index]
		if entry.reverses < 0:
			lines.append("%d bytes transferred   ·   %d bytes in original batch" % [entry.size, entry.packet.size()])
		else:
			lines.append("%d bytes transferred   ·   Reference to %s" % [entry.size, _ref(entry.root)])
		lines.append("%s   P%d   %s     Original %s by P%d" % [_ref(index), entry.player + 1,
			_names[index], _ref(entry.root), _session._log[entry.root].player + 1])
		if data.get("target", -1) >= 0:
			lines.append("Requested inverse. Showing the targeted edit below.")
		_describe(_session._history_batch(index), lines)
	elif packet:
		var message: Dictionary = bytes_to_var(packet)
		if message.has("ids"):
			lines.append("Revision %d   ·   %d existing paths   ·   %d after records" % [
				message.revision, message.ids.size(), message.after.paths.size()])
			for id in message.ids.slice(0, 50):
				lines.append(("Changed " if message.after.paths.has(id) else "Deleted ") + _id(id))
			for id in message.after.paths.keys().slice(0, 50):
				lines.append("After %s   %s" % [_id(id), message.after.paths[id].style])
		elif message.has("slot"):
			lines.append("Reverse pending action %d" % message.slot)
	$Body/Inspection/Title.text = heading
	$Body/Inspection/Title.tooltip_text = heading
	_details.text = "\n".join(lines)
	_details.scroll_vertical = 0

static func _id(id: int) -> String:
	return "P%d:%d" % [id >> 32, id & 0xffffffff] if id >> 32 else str(id)

static func _describe(batch: Dictionary, lines: PackedStringArray) -> void:
	var before: Dictionary = batch.before
	var after: Dictionary = batch.after
	if before.has("origin"):
		lines.append("Origin   %s → %s" % [before.origin, after.origin])
	var ids: Array = before.paths.merged(after.paths).keys()
	lines.append("%d %s    Nodes added %d   /   removed %d" % [ids.size(),
		"path" if ids.size() == 1 else "paths", after.exclusive.size(), before.exclusive.size()])
	for id in ids.slice(0, 50):
		var a: Dictionary = before.paths.get(id, {})
		var b: Dictionary = after.paths.get(id, {})
		var kind := "Added" if not a else ("Deleted" if not b else "Changed")
		lines.append("\n%s path %s" % [kind, _id(id)])
		for side in [batch.before, batch.after]:
			if side.order.has(id):
				var anchor: int = side.order[id]
				lines.append("%s order   %s" % ["Old" if is_same(side, before) else "New",
					"before " + _id(anchor) if anchor else "end of drawing"])
		for path in [a, b]:
			var side := "Before" if is_same(path, a) else "After"
			if path:
				lines.append("%s   %s   %s → %s   (%d points)" % [side, path.style,
					_id(path.start), _id(path.finish), path.points.size()])
				for key in path:
					if a.get(key) != b.get(key) and key not in ["start", "finish", "style", "source"]:
						if (not a or not b) and key == "_z_relative" and path[key] == 0.0:
							continue
						var value := str(path[key])
						if value.length() > 240:
							value = value.left(240) + "…"
						if value not in ["", "false", "<null>", "[]", "{  }"] or (a and b):
							lines.append("    %s   %s" % [str(key).trim_prefix("_"), value])
	if ids.size() > 50:
		lines.append("Showing the first 50 paths.")
