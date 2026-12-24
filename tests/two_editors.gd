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
			$Server/Status.text = "Could not load " + filename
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
		var panel = _editors[player].get_node("%TransferMonitor")
		panel._watch(_ends[player], player)
		_monitors.append(panel)
		var toggle: Button = [$Server/Monitor1, $Server/Monitor2][player]
		toggle.toggled.connect(panel.set_visible)
		panel.visibility_changed.connect(func(): toggle.set_pressed_no_signal(panel.visible))
		for button in _editors[player].get_node("Menus").get_children():
			if button is MenuButton:
				button.about_to_popup.connect(_editors[1 - player]._close_menus)
		_editors[player]._shared_history = _ends[player]
		_editors[player]._history.version_changed.connect(_submit.bind(player))
	$Server/Shared.toggled.connect(func(enabled: bool):
		for view in _ends:
			view._shared = enabled
		for panel in _monitors:
			if panel.is_processing():
				panel._targets()
	)
	$Server/Deliver.pressed.connect(_deliver)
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
	if _host._error or _guest._error:
		$Server/Status.text = _host._error if _host._error else _guest._error
		$Players.process_mode = Node.PROCESS_MODE_DISABLED
		return
	$Server/Status.text = "P1 hosts   %d queued   ·   %d accepted   ·   %d rejected" % [
		_host._pending.size() + _guest._pending.size(), _host._log.size(), _host._rejected]

func _tick() -> void:
	if _host._pending or _guest._pending:
		_status()
	if not $Server/Hold.button_pressed:
		_deliver()

func _deliver() -> void:
	if _host._error or _guest._error or (not _host._pending and not _guest._pending):
		return
	for i in _editors.size():
		var editor = _editors[i]
		if editor.document != _ends[i]._doc or editor._draft:
			$Server/Status.text = "Waiting for both players to finish drawing and return to the shared sketch"
			return
	for editor in _editors:
		editor._commit_subtype()
	var active := _monitors.filter(func(panel): return panel.is_processing())
	for panel in active:
		panel._observe()
	# The transport passes only bytes, in order, for one synchronous round.
	var requests := _guest._requests()
	for packet in requests:
		_host._receive(packet)
	var reply := _host._reply()
	if not _host._error:
		_guest._receive(reply)
	if _host._error or _guest._error:
		_status()
		return
	for panel in active:
		panel._delivered(requests, reply)
	for i in _editors.size():
		var editor = _editors[i]
		# Native UndoRedo owns only pending edits. Even if the server
		# confirmed them unchanged, retire these index-based actions now.
		if not _ends[i]._changed and not editor._history.get_history_count():
			continue
		editor._history.set_block_signals(true)
		editor._history.clear_history()
		editor._history.set_block_signals(false)
		_cursor[i] = -1
		editor._saved_version = -1
		editor._previous_version = editor._history.get_version()
		editor._update_title()
		if not _ends[i]._changed:
			continue
		# Each endpoint has now repaired its final graph once.
		editor._areas = editor.document._areas
		editor._selected_area = -1
		editor.get_node("%subs")._names.clear()
		editor.get_node("%subs")._build(editor.document)
		editor._refresh_document()
		editor._refresh_fills()
		editor._edit_status()
	_status()
	if _host._conflict or _guest._conflict:
		$Server/Status.text = _host._conflict if _host._conflict else _guest._conflict
