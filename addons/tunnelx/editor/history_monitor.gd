extends VBoxContainer

const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
const Peer = preload("../editing/lamport_peer.gd")
var _editor

# Editor-wide counters. Pairs are [sent, received], measured at SketchLink.
var _bytes := [0, 0]
var _fragments := [0, 0]
var _messages := [0, 0]
var _largest := [0, 0]
var _codec_us := [0, 0]
var _by_kind := {}
var _by_peer := {}
var _duplicates := 0
var _duplicate_bytes := 0
var _deliveries := 0
var _replay_peak := 0
var _geometry_peak := 0
var _sample := [0, 0]
var _sample_time := 0
var _rate := [0, 0]

func _ready() -> void:
	for title in ["History", "Transfers", "Performance"]:
		$Pages/Mode.add_item(title)
	$Pages/Mode.item_selected.connect(_page)
	$Pages/Reset.pressed.connect(_reset)
	$Refresh.timeout.connect(_report)
	var rows: Tree = $Timeline/Rows
	for col in 4:
		rows.set_column_title(col, ["Time / Peer", "Action", "Result", "Bytes"][col])
		rows.set_column_custom_minimum_width(col, [74, 81, 74, 48][col])
	rows.item_selected.connect(_inspect)
	visibility_changed.connect(_visibility)

func _visibility() -> void:
	$Refresh.stop()
	if is_visible_in_tree() and $Report.visible:
		_sample_time = 0
		_report()
		$Refresh.start()
	if is_visible_in_tree() and $Timeline.visible and _editor and _editor._history:
		_timeline(_editor._history)
	else:
		$Timeline/Rows.clear()
		$Timeline/Details.text = ""

func _inspect() -> void:
	var row: TreeItem = $Timeline/Rows.get_selected()
	if not row:
		return
	var event: Dictionary = row.get_metadata(0)
	var lines := PackedStringArray([event.action + "   " + Peer._name(event.id)])
	var message: Dictionary = bytes_to_var(event.packet)
	if message.has("target"):
		lines.append("Target " + Peer._name(message.target))
	if event.reason:
		lines.append(event.reason)
	else:
		_describe(_editor._history._history_batch(event.index), lines)
	$Timeline/Details.text = "\n".join(lines)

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

func _timeline(peer: Peer) -> void:
	if not is_visible_in_tree() or not $Timeline.visible:
		return
	$Controls.visible = peer._linked
	$Timeline/Details.text = ""
	var rows: Tree = $Timeline/Rows
	rows.clear()
	var root := rows.create_item()
	for event in peer._timeline:
		var row := rows.create_item(root)
		row.set_metadata(0, event)
		row.set_text(0, Peer._name(event.id))
		row.set_custom_color(0, COLOURS[((event.id & 255) - 1) % COLOURS.size()])
		row.set_text(1, event.action)
		row.set_text(2, event.reason if event.reason else "Applied")
		row.set_custom_color(2, Color("ab3131") if event.reason else Color("116856"))
		row.set_text(3, str(event.packet.size()))
		row.set_tooltip_text(2, row.get_text(2))
	if root.get_child_count():
		rows.scroll_to_item(root.get_child(-1))
	$Timeline/Outcome.text = "%d applied   ·   %d skipped   ·   %d rollbacks" % [
		peer._log.size(), peer._timeline.size() - peer._log.size(), peer._rollbacks]
	_clock(peer)

func _clock(peer: Peer) -> void:
	$Timeline/Stats.text = "Clock %d   ·   %d held" % [peer._clock, peer._outbox.size()] if peer._linked else "Local history   ·   Bytes per serialized edit"

func _page(index: int) -> void:
	$Timeline.visible = index == 0
	$Report.visible = index != 0
	$Pages/Reset.visible = index != 0
	$Report.scroll_to_line(0)
	_visibility()

func _reset() -> void:
	for pair in [_bytes, _fragments, _messages, _largest, _codec_us, _rate]:
		pair.fill(0)
	_by_kind.clear()
	_by_peer.clear()
	_duplicates = 0
	_duplicate_bytes = 0
	_deliveries = 0
	_replay_peak = 0
	_geometry_peak = 0
	_sample_time = 0
	_report()

func _fragment(side: int, peer: int, size: int) -> void:
	_bytes[side] += size
	_fragments[side] += 1
	if not _by_peer.has(peer):
		_by_peer[peer] = [0, 0]
	_by_peer[peer][side] += size

func _message(side: int, msg: Dictionary, size: int, elapsed: int) -> void:
	_messages[side] += 1
	_largest[side] = maxi(_largest[side], size)
	_codec_us[side] += elapsed
	var kind := "Control"
	match msg.get("kind"):
		"snapshot": kind = "Snapshot"
		"catalogue": kind = "Catch-up"
		"presentation": kind = "Presentation"
		"open": kind = "Open"
		"edit":
			kind = "Live edit"
			if msg.get("event") is PackedByteArray:
				var event = bytes_to_var(msg.event)
				if event is Dictionary and event.has("target"):
					kind = "Undo / redo"
	if not _by_kind.has(kind):
		_by_kind[kind] = [0, 0]
	_by_kind[kind][side] += size

func _delivery(peer: Peer, elapsed: int) -> void:
	_deliveries += 1
	_duplicates += peer._duplicates
	_duplicate_bytes += peer._duplicate_bytes
	_replay_peak = maxi(_replay_peak, elapsed - peer._geometry_us)
	_geometry_peak = maxi(_geometry_peak, peer._geometry_us)

func _report() -> void:
	var now := Time.get_ticks_usec()
	for side in 2:
		_rate[side] = roundi((_bytes[side] - _sample[side]) * 1e6 / (now - _sample_time)) if _sample_time and now > _sample_time else 0
	_sample = _bytes.duplicate()
	_sample_time = now
	var lines := PackedStringArray()
	if $Pages/Mode.selected == 1:
		lines.append("All sketches    ↑ sent    ↓ received")
		lines.append("Total    ↑ %d    ↓ %d B" % _bytes)
		lines.append("Rate    ↑ %d    ↓ %d B/s" % _rate)
		lines.append("Fragments    ↑ %d    ↓ %d" % _fragments)
		lines.append("Messages    ↑ %d    ↓ %d" % _messages)
		lines.append("Largest    ↑ %d    ↓ %d B" % _largest)
		lines.append("\nComplete messages (B)")
		for kind in _by_kind:
			lines.append(kind + "    ↑ %d    ↓ %d" % _by_kind[kind])
		lines.append("\nTransport peers (B)")
		for id in _by_peer:
			lines.append("Peer %d" % id + "    ↑ %d    ↓ %d" % _by_peer[id])
		lines.append("\nSketchLink framing included. Excludes XML downloads and network overhead.")
	else:
		lines.append("Incoming history · all sketches")
		lines.append("%d deliveries" % _deliveries)
		lines.append("%d duplicate events (%d B)" % [_duplicates, _duplicate_bytes])
		lines.append("Peak replay    %.3f ms" % (_replay_peak / 1000.0))
		lines.append("Peak geometry + notification    %.3f ms" % (_geometry_peak / 1000.0))
		lines.append("\nOuter message codec · total")
		lines.append("Encode    %.3f ms" % (_codec_us[0] / 1000.0))
		lines.append("Decode    %.3f ms" % (_codec_us[1] / 1000.0))
		lines.append("\nDuplicates count serialized events only. Timings exclude XML loading and deferred rendering.")
	var report := "\n".join(lines)
	if report != $Report.text:
		$Report.text = report
