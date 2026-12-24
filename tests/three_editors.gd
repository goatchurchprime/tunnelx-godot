extends HBoxContainer

const Peer = preload("lamport_peer.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
var _peers: Array[Peer] = []
var _editors := []
var _panels := []
var _lines := []
var _links := []
var _cursor := [-1, -1, -1]
var _tick_number := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var source: String = args[0] if args else (fish if FileAccess.file_exists(fish) else "res://tests/network.xml")
	for i in 3:
		var pane := get_child(i)
		var editor = pane.get_node("Container/View/Editor")
		var doc := Reader.new().read(source)
		if not doc:
			push_error("Cannot load " + source)
			process_mode = Node.PROCESS_MODE_DISABLED
			return
		editor._start_document(doc, source.get_file())
		editor.camera.plan()
		editor._fit()
		var peer := Peer.new(doc, i)
		if peer._error or (i and peer._hello() != _peers[0]._hello()):
			push_error("Invalid or mismatched drawing")
			process_mode = Node.PROCESS_MODE_DISABLED
			return
		peer._ready_for_edits = true
		_peers.append(peer)
		_editors.append(editor)
		editor._shared_history = peer
		editor._history.version_changed.connect(_capture.bind(i))
		editor.get_node("Footer/Hints").hide()
		editor.get_node("%Coordinates").clip_text = true
		editor.get_node("%Coordinates").size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_setup_links(pane, i)
		_setup_timeline(pane, editor, i)
	$Delay.timeout.connect(_tick)

func _setup_links(pane, i: int) -> void:
	var bar := pane.get_node("Links") as HBoxContainer
	bar.get_node("Name").text = "P%d" % (i + 1)
	bar.get_node("Name").add_theme_color_override("font_color", COLOURS[i])
	var a: OptionButton = bar.get_node("A")
	var b: OptionButton = bar.get_node("B")
	for k in a.item_count:
		b.add_item(a.get_item_text(k), k)
	var first := true
	for j in 3:
		if i == j:
			continue
		bar.get_node("First" if first else "Second").text = "→ P%d" % (j + 1)
		var delay := a if first else b
		delay.select(_links.size() + 1)
		_links.append({"sender": i, "receiver": j, "delay": delay, "queue": []})
		first = false

func _setup_timeline(pane, editor, i: int) -> void:
	var panel = editor.get_node("%TransferMonitor")
	# This experiment has a symmetric timeline in place of the host/guest
	# monitor. Leave the normal editor scene and its transport unchanged.
	panel.visibility_changed.disconnect(panel._visibility)
	panel.get_node("Controls").show()
	_panels.append(panel)
	var line = pane.get_node("Timeline")
	_lines.append(line)
	line.reparent(panel)
	var rows: Tree = line.get_node("Rows")
	for col in 3:
		rows.set_column_title(col, ["Time / Peer", "Action", "Result"][col])
		rows.set_column_custom_minimum_width(col, [82, 100, 100][col])
	panel.get_node("Controls/Shared").toggled.connect(func(enabled):
		_peers[i]._shared = enabled
		editor._update_history_buttons()
		_display(i))
	panel.visibility_changed.connect(func():
		if panel.is_visible_in_tree():
			var active: bool = editor.document == _peers[i]._doc
			line.visible = active
			panel.get_node("Controls").visible = active
			for path in ["Bar", "Body", "Targets", "Summary"]:
				panel.get_node(path).hide()
			_display(i))
	editor.get_node("%Panels").current_tab = panel.get_index()
	_display(i)

func _display(i: int) -> void:
	if not _lines[i].is_visible_in_tree():
		return
	var peer := _peers[i]
	var rows: Tree = _lines[i].get_node("Rows")
	rows.clear()
	var root := rows.create_item()
	for event in peer._timeline:
		var row := rows.create_item(root)
		row.set_text(0, Peer._name(event.id))
		row.set_custom_color(0, COLOURS[(event.id & 255) - 1])
		row.set_text(1, event.action)
		row.set_text(2, event.reason if event.reason else "Applied")
		row.set_custom_color(2, Color("ab3131") if event.reason else Color("116856"))
		var message: Dictionary = bytes_to_var(event.packet)
		var hint := "%d bytes" % event.packet.size()
		if message.has("target"):
			hint += "   ·   Target " + Peer._name(message.target)
		for col in 3:
			row.set_tooltip_text(col, hint)
	if root.get_child_count():
		rows.scroll_to_item(root.get_child(-1))
	_lines[i].get_node("Outcome").text = "%d applied   ·   %d skipped   ·   %d rollbacks" % [
		peer._log.size(), peer._timeline.size() - peer._log.size(), peer._rollbacks]
	_stats(i)

func _stats(i: int) -> void:
	var count := 0
	for link in _links:
		if link.sender == i:
			count += link.queue.size()
	_lines[i].get_node("Stats").text = "Clock %d   ·   %d held   ·   %d in flight" % [
		_peers[i]._clock, _peers[i]._outbox.size(), count]

func _capture(i: int) -> void:
	var history: UndoRedo = _editors[i]._history
	var current := history.get_current_action()
	var fresh := history.is_committing_action()
	_peers[i]._label = history.get_current_action_name() if fresh else ("Undo" if current < _cursor[i] else "Redo")
	_peers[i]._submit(maxi(current, _cursor[i]), fresh)
	_cursor[i] = current
	_editors[i]._update_history_buttons()
	_display(i)

func _process(_delta: float) -> void:
	for i in _peers.size():
		if _peers[i]._redisplay:
			_refresh(i)

func _tick() -> void:
	_tick_number += 1
	for i in 3:
		if _panels[i].get_node("Controls/Hold").button_pressed:
			continue
		for packet in _peers[i]._outbox:
			for link in _links:
				if link.sender == i:
					link.queue.append({"due": _tick_number + link.delay.selected, "packet": packet.duplicate()})
		_peers[i]._outbox.clear()
	for i in 3:
		var editor = _editors[i]
		var peer := _peers[i]
		if editor.document != peer._doc or editor._draft:
			continue
		var inbox: Array[PackedByteArray] = []
		for link in _links:
			if link.receiver == i:
				while link.queue and link.queue.front().due <= _tick_number:
					inbox.append(link.queue.pop_front().packet)
		if inbox:
			editor._commit_subtype()
			peer._receive(inbox)
		if peer._error:
			push_error(peer._error)
			process_mode = Node.PROCESS_MODE_DISABLED
			return
		if peer._redisplay:
			_refresh(i)
		_stats(i)

func _refresh(i: int) -> void:
	var peer := _peers[i]
	var editor = _editors[i]
	peer._redisplay = false
	editor._history.set_block_signals(true)
	editor._history.clear_history()
	editor._history.set_block_signals(false)
	_cursor[i] = -1
	editor._saved_version = -1
	editor._previous_version = editor._history.get_version()
	editor._update_title()
	editor._selected.clear()
	editor._selected_area = -1
	editor._areas = editor.document._areas
	editor.get_node("%subs")._names.clear()
	editor.get_node("%subs")._build(editor.document)
	editor._refresh_document()
	editor._refresh_fills()
	editor._edit_status()
	_display(i)
