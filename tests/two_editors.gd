extends VBoxContainer

const Host = preload("../addons/tunnelx/editing/reconciliation_host.gd")
const Guest = preload("../addons/tunnelx/editing/reconciliation_guest.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

@onready var _editors := [$Players/Left/View/Editor, $Players/Right/View/Editor]
var _monitors := []
var _host: Host
var _guest: Guest
var _ends := []
var _cursor := [-1, -1]
var _clock := 0
var _to_host := []
var _to_guest := []

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var filename := fish if FileAccess.file_exists(fish) else "res://tests/network.xml"
	if args:
		filename = args[0]
	for i in _editors.size():
		var editor = _editors[i]
		editor.get_viewport().size_changed.connect(_fit_footer.bind(editor))
		_fit_footer(editor)
		var doc := Reader.new().read(filename)
		if not doc:
			editor.get_node("%Status").text = "Could not load " + filename
			return
		# No save destination on experimental copies.
		editor._start_document(doc, "Player %d  ·  %s" % [i + 1, filename.get_file()])
		editor.camera.plan()
		editor._fit()
	_host = Host.new(_editors[0].document, 0)
	_guest = Guest.new(_editors[1].document, 1)
	_ends = [_host, _guest]
	if _host._error or _guest._error or not _host._connect_base(_guest._hello()) or not _guest._connect_base(_host._hello()):
		_status()
		return
	for player in _editors.size():
		_monitors.append(_editors[player].get_node("%TransferMonitor"))
		for button in _editors[player].get_node("Menus").get_children():
			if button is MenuButton:
				button.about_to_popup.connect(_editors[1 - player]._close_menus)
		_editors[player]._shared_history = _ends[player]
		_editors[player]._history.version_changed.connect(_submit.bind(player))
		var panel = _monitors[player]
		panel.get_node("Controls/Delay").show()
		panel.get_node("Controls/Hold").toggled.connect(func(held):
			if not held:
				_deliver())
		panel.get_node("Controls/Shared").toggled.connect(func(enabled):
			_ends[player]._shared = enabled
			_editors[player]._update_history_buttons()
			if panel.is_processing():
				panel._targets())
	$Delay.timeout.connect(_tick)
	_status()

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

func _submit(player: int) -> void:
	var history: UndoRedo = _editors[player]._history
	var current := history.get_current_action()
	# Only a fresh commit starts a new action. Pending undo and redo
	# both reverse the last outcome for this native history slot.
	var slot := maxi(current, _cursor[player])
	_ends[player]._submit(slot, history.is_committing_action())
	for panel in _monitors:
		if panel.is_processing() and panel._session == _ends[player]:
			panel._observe(history.get_action_name(slot) if history.is_committing_action() else (
			"Undo pending" if current < _cursor[player] else "Redo pending"))
	_cursor[player] = current
	_status()

func _status() -> void:
	for editor in _editors:
		editor._update_history_buttons()
		if _host._error or _guest._error:
			editor.get_node("%Status").text = _host._error if _host._error else _guest._error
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
	var hold_host: bool = _monitors[0].get_node("Controls/Hold").button_pressed
	var hold_guest: bool = _monitors[1].get_node("Controls/Hold").button_pressed
	var sending := not hold_guest and _guest._sent_count < _guest._pending.size()
	var replying := not hold_host and (_host._pending or _host._accepted or _host._rejections)
	if _host._error or _guest._error or not (sending or replying or _due(_to_host) or _due(_to_guest)):
		return
	for i in _editors.size():
		var editor = _editors[i]
		if editor.document != _ends[i]._doc or editor._draft:
			editor.get_node("%Status").text = "Waiting for both players to finish drawing and return to the shared sketch"
			return
	for editor in _editors:
		editor._commit_subtype()
	for panel in _monitors:
		if panel.is_processing():
			panel._observe()
	var left = _monitors[0]
	var right = _monitors[1]
	if not hold_guest:
		var outgoing := _guest._requests()
		for packet in outgoing:
			_enqueue(_to_host, 1, packet)
		if outgoing and right.is_processing():
			right._delivered(outgoing, PackedByteArray())

	var arrived: Array[PackedByteArray] = []
	while _due(_to_host):
		var packet: PackedByteArray = _to_host.pop_front().bytes
		arrived.append(packet)
		_host._receive(packet)
	if arrived or replying:
		var reply := _host._reply(hold_host)
		if _host._error:
			_status()
			return
		if reply:
			_enqueue(_to_guest, 0, reply)
		if left.is_processing():
			left._delivered(arrived, reply)
		_refresh_endpoint(0)

	while _due(_to_guest):
		var packet: PackedByteArray = _to_guest.pop_front().bytes
		_guest._receive(packet)
		if _guest._error:
			_status()
			return
		if right.is_processing():
			var no_requests: Array[PackedByteArray] = []
			right._delivered(no_requests, packet)
		_refresh_endpoint(1)
	_status()

func _refresh_endpoint(i: int) -> void:
	_refresh_document(i)
	if _ends[i]._conflict:
		_editors[i].get_node("%Status").text = _ends[i]._conflict

func _refresh_document(i: int) -> void:
	var editor = _editors[i]
	# Native UndoRedo owns only pending edits. Even if the server
	# confirmed them unchanged, retire these index-based actions now.
	if not _ends[i]._changed and not editor._history.get_history_count():
		return
	editor._history.set_block_signals(true)
	editor._history.clear_history()
	editor._history.set_block_signals(false)
	_cursor[i] = -1
	editor._saved_version = -1
	editor._previous_version = editor._history.get_version()
	editor._update_title()
	if not _ends[i]._changed:
		return
	# Each endpoint has now repaired its final graph once.
	editor._areas = editor.document._areas
	editor._selected_area = -1
	editor.get_node("%subs")._names.clear()
	editor.get_node("%subs")._build(editor.document)
	editor._refresh_document()
	editor._refresh_fills()
	editor._edit_status()
