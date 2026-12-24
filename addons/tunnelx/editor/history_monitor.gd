extends VBoxContainer

const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
const Peer = preload("../editing/lamport_peer.gd")
var _editor

func _ready() -> void:
	var rows: Tree = $Timeline/Rows
	for col in 4:
		rows.set_column_title(col, ["Time / Peer", "Action", "Result", "Bytes"][col])
		rows.set_column_custom_minimum_width(col, [74, 81, 74, 48][col])
	rows.item_selected.connect(_inspect)
	visibility_changed.connect(_visibility)

func _visibility() -> void:
	if is_visible_in_tree() and _editor and _editor._history:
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
