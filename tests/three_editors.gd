extends HBoxContainer

const Peer = preload("lamport_peer.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
# The index in _routes is the simulator's sketch address. Even two copies
# of the same XML have distinct timelines and six independent queues.
class Drawing:
	var source: String
	var base: PackedByteArray
	var peers: Array[Peer] = [null, null, null]
	var cursor := [-1, -1, -1]
	var queues := [[], [], [], [], [], []]

var _routes: Array[Drawing] = []
var _by_doc := {}
var _joined := [true, false, false]
var _forms := []
var _paths := [[], [], []]
var _seen := [null, null, null]
var _peers: Array[Peer] = [null, null, null]
var _editors := []
var _panels := []
var _lines := []
var _links := []
var _tick_number := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var source: String = args[0] if args else (fish if FileAccess.file_exists(fish) else "res://tests/network.xml")
	for i in 3:
		var pane := get_child(i)
		var editor = pane.get_node("Container/View/Editor")
		_editors.append(editor)
		pane.get_node("Container").visible = _joined[i]
		pane.get_node("Join").visible = not _joined[i]
		_forms.append(pane.get_node("Join/Form"))
		if not _joined[i]:
			editor.process_mode = Node.PROCESS_MODE_DISABLED
			_setup_form(i)
		# Keep the active menus accessible even at three panes in 1280 px.
		editor.get_node("Menus/Elevation").hide()
		editor.get_node("Menus/Help").hide()
		editor.get_viewport().size_changed.connect(_size_menus.bind(editor))
		_size_menus(editor)
		editor.get_node("Footer/Hints").hide()
		editor.get_node("%Coordinates").clip_text = true
		editor.get_node("%Coordinates").size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_setup_links(pane, i)
		_setup_timeline(pane, editor, i)
		editor.get_node("%OpenSketches").child_entered_tree.connect(_opened.bind(i), CONNECT_DEFERRED)
	var doc := Reader.new().read(source)
	if not doc:
		push_error("Cannot load " + source)
		process_mode = Node.PROCESS_MODE_DISABLED
		return
	_editors[0]._start_document(doc, source.get_file())
	_editors[0].camera.plan()
	_fit_pane(_editors[0])
	_register(0, doc, source, _editors[0]._history)
	_editors[0].get_node("%Panels").current_tab = _panels[0].get_index()
	$Delay.timeout.connect(_tick)

func _size_menus(editor) -> void:
	var narrow: bool = editor.get_viewport().size.x < 470
	for item in editor.get_node("Menus").get_children():
		if item is MenuButton:
			if narrow:
				item.add_theme_font_size_override("font_size", 11)
			else:
				item.remove_theme_font_size_override("font_size")

func _fit_pane(editor) -> void:
	# The hidden join panes do not have their final viewport size yet.
	var doc = editor.document
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(editor) and editor.document == doc:
		editor._fit()

func _setup_form(i: int) -> void:
	var form = _forms[i]
	var list: OptionButton = form.get_node("Sketch")
	var field: LineEdit = form.get_node("Path")
	form.get_node("Buttons/Connect").text = "Join as P%d" % (i + 1)
	list.item_selected.connect(func(k): field.text = _paths[i][k])
	field.text_changed.connect(func(value): _paths[i][list.selected] = value)
	form.get_node("Buttons/Original").pressed.connect(func():
		_paths[i][list.selected] = _routes[list.selected].source
		field.text = _paths[i][list.selected])
	form.get_node("Buttons/Connect").pressed.connect(_join.bind(i))

func _register(i: int, doc, source: String, history: UndoRedo) -> void:
	var route := Drawing.new()
	route.source = source
	var peer := Peer.new(doc, i)
	if peer._error:
		_editors[i].get_node("%Status").text = peer._error
		return
	route.base = peer._hello()
	_routes.append(route)
	_bind(route, peer, history)
	for j in 3:
		if not _joined[j]:
			var form = _forms[j]
			_paths[j].append(source)
			var list: OptionButton = form.get_node("Sketch")
			list.add_item(source.get_file())
			list.select(_routes.size() - 1)
			form.get_node("Path").text = source
			form.get_node("Title").text = "Join %d open sketch%s" % [_routes.size(), "" if _routes.size() == 1 else "es"]
		elif j != i:
			_mirror(route, j)

func _opened(sketch, i: int) -> void:
	var state: Dictionary = sketch._state
	if _by_doc.has(state.doc) or not state.file or state.doc._source.is_empty():
		return
	_register(i, state.doc, state.file, state.history)

func _bind(route: Drawing, peer: Peer, history: UndoRedo) -> void:
	var i := peer._player
	route.peers[i] = peer
	_by_doc[peer._doc] = route
	peer._ready_for_edits = true
	history.version_changed.connect(_capture.bind(route, i, history))
	if _editors[i].document == peer._doc:
		_activate(i)

func _activate(i: int) -> void:
	var editor = _editors[i]
	_seen[i] = editor.document
	var route: Drawing = _by_doc.get(editor.document)
	var peer: Peer = route.peers[i] if route else null
	_peers[i] = peer
	editor._shared_history = peer
	if peer:
		peer._shared = _panels[i].get_node("Controls/Shared").button_pressed
	editor._update_history_buttons()
	_monitor(i)

func _load_peer(route: Drawing, i: int, source: String) -> Peer:
	var file: Dictionary = await _editors[i].get_node("%TunnelXFilesystem").fetch(source)
	if file.error != OK:
		return null
	var doc := Reader.new().read(file.path)
	if not doc:
		return null
	Peer.Batch.Elevation.derive(doc)
	Peer.Batch.Areas._derive(doc)
	var peer := Peer.new(doc, i)
	if not peer._connect_base(route.base):
		return null
	return peer

func _mirror(route: Drawing, i: int) -> void:
	var peer := await _load_peer(route, i, route.source)
	if not peer:
		_editors[i].get_node("%Status").text = "Missing or different XML: " + route.source
		return
	_install(route, peer, route.source, true)

func _install(route: Drawing, peer: Peer, source: String, active: bool) -> void:
	var i := peer._player
	var editor = _editors[i]
	var row: TreeItem = editor.get_node("%sketches")._add(peer._doc, source.get_file())
	var state: Dictionary = row.get_metadata(0)
	state.source = source
	# Startup copies, like P1’s, must use Save As for their first write.
	state.file = "" if route == _routes[0] else source
	state.directory = source.get_base_dir()
	row.set_text(0, state.title)
	row.set_tooltip_text(0, source)
	_bind(route, peer, state.history)
	if active:
		editor._switch_sketch(row)
		editor.camera.plan()
		_fit_pane(editor)
		editor._list_images()
		_activate(i)

# Load every candidate first. If any base fails, leave all queues intact.
# No awaits between taking the released packets and enabling live delivery.
func _join(i: int) -> void:
	var form = _forms[i]
	var button: Button = form.get_node("Buttons/Connect")
	if _joined[i] or button.disabled:
		return
	button.disabled = true
	var candidates: Array[Peer] = []
	var paths: Array = []
	while candidates.size() < _routes.size():
		var k := candidates.size()
		var path: String = _paths[i][k]
		paths.append(path)
		var candidate := await _load_peer(_routes[k], i, path)
		if not candidate:
			form.get_node("Sketch").select(k)
			form.get_node("Path").text = path
			form.get_node("Info").text = "Missing or different starting XML. Choose the original file and retry."
			button.disabled = false
			return
		candidates.append(candidate)
	_send()
	for k in _routes.size():
		var packets: Array[PackedByteArray] = []
		for l in _links.size():
			if _links[l].receiver == i:
				for envelope in _routes[k].queues[l]:
					packets.append(envelope.packet)
		candidates[k]._receive(packets)
		if candidates[k]._error:
			form.get_node("Info").text = candidates[k]._error
			button.disabled = false
			return
	var selected: int = form.get_node("Sketch").selected
	for k in _routes.size():
		for l in _links.size():
			if _links[l].receiver == i:
				_routes[k].queues[l].clear()
		candidates[k]._redisplay = false
		_install(_routes[k], candidates[k], paths[k], k == selected)
	_joined[i] = true
	get_child(i).get_node("Join").hide()
	get_child(i).get_node("Container").show()
	_editors[i].process_mode = Node.PROCESS_MODE_INHERIT
	_editors[i].get_node("%Panels").current_tab = _panels[i].get_index()
	_display(i)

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
		_links.append({"sender": i, "receiver": j, "delay": delay})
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
		if _peers[i]:
			_peers[i]._shared = enabled
		editor._update_history_buttons()
		_display(i))
	panel.visibility_changed.connect(_monitor.bind(i))

func _monitor(i: int) -> void:
	var panel = _panels[i]
	if not panel.is_visible_in_tree():
		return
	var active: bool = _peers[i] != null and _editors[i].document == _peers[i]._doc
	_lines[i].visible = active
	panel.get_node("Controls").visible = active
	for path in ["Bar", "Body", "Targets", "Summary"]:
		panel.get_node(path).hide()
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
	var waiting := 0
	var route: Drawing = _by_doc[_peers[i]._doc]
	for l in _links.size():
		if _links[l].sender == i:
			if route.peers[_links[l].receiver]:
				count += route.queues[l].size()
			else:
				waiting += route.queues[l].size()
	_lines[i].get_node("Stats").text = "Clock %d · %d held · %d in flight · %d for join" % [
		_peers[i]._clock, _peers[i]._outbox.size(), count, waiting]

func _capture(route: Drawing, i: int, history: UndoRedo) -> void:
	var peer := route.peers[i]
	var current := history.get_current_action()
	var fresh := history.is_committing_action()
	peer._label = history.get_current_action_name() if fresh else ("Undo" if current < route.cursor[i] else "Redo")
	peer._submit(maxi(current, route.cursor[i]), fresh)
	route.cursor[i] = current
	_editors[i]._update_history_buttons()
	_display(i)

func _process(_delta: float) -> void:
	for i in 3:
		if _seen[i] != _editors[i].document:
			_activate(i)
		if _peers[i] and _peers[i]._redisplay:
			_refresh(i)

func _send() -> void:
	for route in _routes:
		for i in 3:
			var peer := route.peers[i]
			if not peer or not peer._outbox or _panels[i].get_node("Controls/Hold").button_pressed:
				continue
			for l in _links.size():
				var link: Dictionary = _links[l]
				if link.sender == i:
					for packet in peer._outbox:
						route.queues[l].append({"due": _tick_number + link.delay.selected, "packet": packet.duplicate()})
			peer._outbox.clear()

func _tick() -> void:
	_tick_number += 1
	_send()
	for i in 3:
		var editor = _editors[i]
		if _seen[i] != editor.document:
			_activate(i)
		var peer := _peers[i]
		if not peer or editor._draft:
			continue
		var route: Drawing = _by_doc[peer._doc]
		var inbox: Array[PackedByteArray] = []
		for l in _links.size():
			if _links[l].receiver == i:
				var queue: Array = route.queues[l]
				while queue and queue.front().due <= _tick_number:
					inbox.append(queue.pop_front().packet)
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
	_by_doc[peer._doc].cursor[i] = -1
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
