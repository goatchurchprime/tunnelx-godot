extends VBoxContainer

const Host = preload("../addons/tunnelx/editing/reconciliation_host.gd")
const Guest = preload("../addons/tunnelx/editing/reconciliation_guest.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

@onready var _editors := [$Players/Left/View/Editor, $Players/Right/View/Editor]
@onready var _join := $Players/Right/View/Join
var _monitors := []
# A link belongs to a pair of independently loaded drawings. Each editor
# can look at another sketch without losing pending edits on this one.
class Link:
	var source: String
	var host: Host
	var guest: Guest
	var cursor := [-1, -1]
	var to_host := []
	var to_guest := []

var _links := {}
var _seen := [null, null]
var _clock := 0

func _current() -> Link:
	return _links.get(_editors[0].document)

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var filename := fish if FileAccess.file_exists(fish) else "res://tests/network.xml"
	if args:
		filename = args[0]
	for editor in _editors:
		editor.get_viewport().size_changed.connect(_fit_footer.bind(editor))
		_fit_footer(editor)
	_editors[1].hide()
	_editors[1].process_mode = Node.PROCESS_MODE_DISABLED
	var doc := Reader.new().read(filename)
	if not doc:
		_join.get_node("Form/Info").text = "Could not load " + filename
		_join.get_node("Form/Buttons/Connect").disabled = true
		return
	_show_sketch(0, doc, filename)
	for player in 2:
		_setup_editor(player)
	_start_host(doc, filename, _editors[0]._history)
	var field: LineEdit = _join.get_node("Form/Path")
	_join.get_node("Form/Buttons/Original").pressed.connect(func():
		if _current():
			field.text = _current().source)
	_join.get_node("Form/Buttons/Connect").pressed.connect(func(): _join_first(field.text))
	$Delay.timeout.connect(_tick)
	_status()

func _process(_delta: float) -> void:
	for player in 2:
		if _seen[player] != _editors[player].document:
			_activate(player)

func _activate(player: int) -> void:
	var editor = _editors[player]
	_seen[player] = editor.document
	var link: Link = _links.get(editor.document)
	editor._shared_history = null
	if link:
		editor._shared_history = link.host if player == 0 else link.guest
		editor._shared_history._shared = _monitors[player].get_node("Controls/Shared").button_pressed
	editor._update_history_buttons()
	if player == 0 and _join.visible:
		_join.get_node("Form/Path").text = link.source if link else ""
		_join.get_node("Form/Buttons/Connect").disabled = not link
		_join.get_node("Form/Title").text = "Join the open sketch  ·  Revision %d" % link.host._log.size() if link else "Open an XML sketch in Player 1"

func _start_host(doc, source: String, history: UndoRedo) -> Link:
	var link := Link.new()
	link.source = source
	link.host = Host.new(doc, 0)
	link.host._ready_for_edits = not link.host._error
	_bind(link, link.host, history)
	return link

func _bind(link: Link, endpoint, history: UndoRedo) -> void:
	_links[endpoint._doc] = link
	history.version_changed.connect(_submit.bind(link, endpoint, history))
	if _editors[endpoint._player].document == endpoint._doc:
		_activate(endpoint._player)

func _show_sketch(player: int, doc, filename: String) -> void:
	var editor = _editors[player]
	editor._start_document(doc, "Player %d  ·  %s" % [player + 1, filename.get_file()])
	editor.camera.plan()
	editor._fit()

func _setup_editor(player: int) -> void:
	# Defer until the editor has finished reading the XML and set its source.
	_editors[player].get_node("%OpenSketches").child_entered_tree.connect(_opened.bind(player), CONNECT_DEFERRED)
	_monitors.append(_editors[player].get_node("%TransferMonitor"))
	for button in _editors[player].get_node("Menus").get_children():
		if button is MenuButton:
			button.about_to_popup.connect(_editors[1 - player]._close_menus)
	var panel = _monitors[player]
	panel.get_node("Controls/Delay").show()
	panel.get_node("Controls/Hold").toggled.connect(func(held):
		if not held:
			_deliver())
	panel.get_node("Controls/Shared").toggled.connect(func(enabled):
		var endpoint = _editors[player]._shared_history
		if endpoint:
			endpoint._shared = enabled
		_editors[player]._update_history_buttons()
		if panel.is_processing():
			panel._targets())

# Local files and HTTP downloads use the same filesystem as File > Open.
# A mirrored row already has a link by the time its deferred event runs.
func _opened(sketch, player: int) -> void:
	var state: Dictionary = sketch._state
	if _links.has(state.doc) or state.doc._source.is_empty() or not state.file:
		return
	var source: String = state.file
	if player == 0 and _join.visible:
		_start_host(state.doc, source, state.history)
		return
	var other = _editors[1 - player]
	var copy = await _read_copy(other, source)
	if not copy:
		_editors[player].get_node("%Status").text = "Local only. Could not load the other copy of " + source
		return
	var host := Host.new(state.doc if player == 0 else copy, 0)
	var guest := Guest.new(copy if player == 0 else state.doc, 1)
	if not host._connect_base(guest._hello()) or not guest._connect_base(host._hello()):
		state.doc._dirty_paths = null
		_editors[player].get_node("%Status").text = "Local only. The two XML copies differ."
		return
	var link := Link.new()
	link.source = source
	link.host = host
	link.guest = guest
	_bind(link, host if player == 0 else guest, state.history)
	_show_sketch(1 - player, copy, source)
	_set_source(other, source)
	_bind(link, guest if player == 0 else host, other._history)
	_status()

func _read_copy(editor, source: String):
	var result: Dictionary = await editor.get_node("%TunnelXFilesystem").fetch(source)
	if result.error != OK:
		return null
	var doc := Reader.new().read(result.path)
	if doc:
		Host.Batch.Elevation.derive(doc)
		Host.Batch.Areas._derive(doc)
	return doc

func _set_source(editor, source: String) -> void:
	editor._source_file = source
	editor.get_node("%img")._directory = source.get_base_dir()
	editor._list_images()
	editor._remember(source)

func _catch_up(link: Link, doc) -> Guest:
	var candidate := Guest.new(doc, 1)
	if not candidate._connect_base(link.host._hello()):
		return null
	for envelope in link.to_guest:
		candidate._receive(envelope.bytes)
		if candidate._error:
			return null
	return candidate

func _join_first(filename: String) -> void:
	var link := _current()
	if not link or link.guest:
		return
	var info: Label = _join.get_node("Form/Info")
	if _editors[0]._draft or _monitors[0].get_node("Controls/Hold").button_pressed:
		info.text = "Finish drawing and release Hold edits before joining."
		return
	var doc = await _read_copy(_editors[1], filename)
	if link != _current() or link.guest:
		return
	if not doc:
		info.text = "Could not read that XML file. Check the path and retry."
		return
	_editors[0]._commit_subtype()
	_deliver()
	if link.host._error:
		return
	link.guest = _catch_up(link, doc)
	if not link.guest:
		info.text = "Different starting sketch or replay failed. Choose the original XML."
		return
	link.to_guest.clear()
	_show_sketch(1, doc, filename)
	if _editors[0]._source_file:
		_set_source(_editors[1], filename)
	_bind(link, link.guest, _editors[1]._history)
	_join.hide()
	_editors[1].process_mode = Node.PROCESS_MODE_INHERIT
	_editors[1].show()
	_editors[1].get_node("%Status").text = "Joined at revision %d" % link.guest._log.size()
	_status()
	# Add earlier host drawings without disturbing the joined view.
	for previous: Link in _links.values():
		if previous.guest:
			continue
		var copy = await _read_copy(_editors[1], previous.source)
		if copy:
			previous.guest = _catch_up(previous, copy)
		if not previous.guest:
			_editors[1].get_node("%Status").text = "Could not join " + previous.source
			continue
		previous.to_guest.clear()
		var row: TreeItem = _editors[1].get_node("%sketches")._add(copy, previous.source.get_file())
		var state: Dictionary = row.get_metadata(0)
		state.file = previous.source
		state.source = previous.source
		row.set_text(0, state.title)
		_bind(previous, previous.guest, state.history)

# A changing minimum width recentres the whole editor in its SubViewport.
# Give the readout a share of the available space in narrow panes instead.
func _fit_footer(editor) -> void:
	var narrow: bool = editor.get_viewport().size.x < 1200
	editor.get_node("Footer/Hints").visible = not narrow
	var coords: Label = editor.get_node("%Coordinates")
	coords.clip_text = narrow
	coords.size_flags_horizontal = Control.SIZE_EXPAND_FILL if narrow else Control.SIZE_FILL
	coords.size_flags_stretch_ratio = 2.5
	coords.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

func _submit(link: Link, endpoint, history: UndoRedo) -> void:
	var player: int = endpoint._player
	var current := history.get_current_action()
	# Only a fresh commit starts a new action. Pending undo and redo
	# both reverse the last outcome for this native history slot.
	var slot := maxi(current, link.cursor[player])
	endpoint._submit(slot, history.is_committing_action())
	for panel in _monitors:
		if panel.is_processing() and panel._session == endpoint:
			panel._observe(history.get_action_name(slot) if history.is_committing_action() else (
			"Undo pending" if current < link.cursor[player] else "Redo pending"))
	link.cursor[player] = current
	_status()

func _status() -> void:
	var link := _current()
	if link and _join.visible:
		_join.get_node("Form/Title").text = "Join the open sketch  ·  Revision %d" % link.host._log.size()
	for editor in _editors:
		editor._update_history_buttons()
		if link and (link.host._error or (link.guest and link.guest._error)):
			editor.get_node("%Status").text = link.host._error if link.host._error else link.guest._error
			$Players.process_mode = Node.PROCESS_MODE_DISABLED

func _tick() -> void:
	_clock += 1
	_deliver()

# Only the timer advances time. Releasing Hold submits immediately, without
# advancing either link. A shorter delay never overtakes earlier packets.
func _enqueue(queue: Array, player: int, packet: PackedByteArray) -> void:
	var delay: int = _monitors[player].get_node("Controls/Delay").get_selected_id()
	queue.append({"due": _clock + delay, "bytes": packet})

func _due(queue: Array) -> bool:
	return not queue.is_empty() and queue.front().due <= _clock

func _deliver() -> void:
	var link := _current()
	if not link:
		return
	var host := link.host
	var guest := link.guest
	if guest and _editors[1].document != guest._doc:
		return
	var count := 2 if guest else 1
	var hold_host: bool = _monitors[0].get_node("Controls/Hold").button_pressed
	var hold_guest: bool = not guest or _monitors[1].get_node("Controls/Hold").button_pressed
	var sending := not hold_guest and guest._sent_count < guest._pending.size()
	var replying := not hold_host and (host._pending or host._accepted or host._rejections)
	if host._error or (guest and guest._error):
		return
	if not (sending or replying or _due(link.to_host) or (guest and _due(link.to_guest))):
		return
	for i in count:
		var editor = _editors[i]
		if editor._draft:
			editor.get_node("%Status").text = "Waiting for both players to finish drawing and return to the shared sketch"
			return
	for i in count:
		_editors[i]._commit_subtype()
	for panel in _monitors:
		if panel.is_processing():
			panel._observe()
	var left = _monitors[0]
	var right = _monitors[1] if guest else null
	if not hold_guest:
		var outgoing := guest._requests()
		for packet in outgoing:
			_enqueue(link.to_host, 1, packet)
		if outgoing and right.is_processing():
			right._delivered(outgoing, PackedByteArray())

	var arrived: Array[PackedByteArray] = []
	while _due(link.to_host):
		var packet: PackedByteArray = link.to_host.pop_front().bytes
		arrived.append(packet)
		host._receive(packet)
	if arrived or replying:
		var reply := host._reply(hold_host)
		if host._error:
			_status()
			return
		if reply:
			_enqueue(link.to_guest, 0, reply)
		if left.is_processing():
			left._delivered(arrived, reply)
		_refresh_endpoint(link, host)

	while guest and _due(link.to_guest):
		var packet: PackedByteArray = link.to_guest.pop_front().bytes
		guest._receive(packet)
		if guest._error:
			_status()
			return
		if right.is_processing():
			var no_requests: Array[PackedByteArray] = []
			right._delivered(no_requests, packet)
		_refresh_endpoint(link, guest)
	_status()

func _refresh_endpoint(link: Link, endpoint) -> void:
	var i: int = endpoint._player
	_refresh_document(link, endpoint)
	if endpoint._conflict:
		_editors[i].get_node("%Status").text = endpoint._conflict

func _refresh_document(link: Link, endpoint) -> void:
	var i: int = endpoint._player
	var editor = _editors[i]
	# Native UndoRedo owns only pending edits. Even if the server
	# confirmed them unchanged, retire these index-based actions now.
	if not endpoint._changed and not editor._history.get_history_count():
		return
	editor._history.set_block_signals(true)
	editor._history.clear_history()
	editor._history.set_block_signals(false)
	link.cursor[i] = -1
	editor._saved_version = -1
	editor._previous_version = editor._history.get_version()
	editor._update_title()
	if not endpoint._changed:
		return
	# Each endpoint has now repaired its final graph once.
	editor._areas = editor.document._areas
	editor._selected_area = -1
	editor.get_node("%subs")._names.clear()
	editor.get_node("%subs")._build(editor.document)
	editor._refresh_document()
	editor._refresh_fills()
	editor._edit_status()
