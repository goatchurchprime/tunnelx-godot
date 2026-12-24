extends VBoxContainer

const Session = preload("../addons/tunnelx/editing/reconciliation.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

@onready var _editors := [$Players/Left/View/Editor, $Players/Right/View/Editor]
@onready var _monitors := [$Monitor]
var _session: Session
var _cursor := [-1, -1]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var filename := fish if FileAccess.file_exists(fish) else "res://tests/network.xml"
	if args:
		filename = args[0]
	var copies := []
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
		copies.append(doc)
	_session = Session.new(copies)
	if _session._error:
		_status()
		return
	for player in _editors.size():
		var panel = _editors[player].get_node("%TransferMonitor")
		panel._watch(_session, player)
		_monitors.append(panel)
		_editors[player]._shared_history = _session._views[player]
		_editors[player]._history.version_changed.connect(_submit.bind(player))
	$Monitor._watch(_session)
	$Server/Monitor.toggled.connect($Monitor.set_visible)
	$Server/Shared.toggled.connect(func(enabled: bool):
		for view in _session._views:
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
	_session._submit(player, slot, history.is_committing_action())
	for panel in _monitors:
		if panel.is_processing():
			panel._observe(history.get_action_name(slot) if history.is_committing_action() else (
			"Undo pending" if current < _cursor[player] else "Redo pending"))
	_cursor[player] = current
	_status()

func _status() -> void:
	$Server/Status.text = _session._error if _session._error else (
		"P1 hosts   %d queued   ·   %d accepted   ·   %d rejected" %
		[_session._pending.size(), _session._log.size(), _session._rejected])

func _tick() -> void:
	if _session._pending:
		_status()
	if not $Server/Hold.button_pressed:
		_deliver()

func _deliver() -> void:
	if not _session._pending or _session._error:
		return
	for i in _editors.size():
		var editor = _editors[i]
		if editor.document != _session._peers[i]._doc or editor._draft:
			$Server/Status.text = "Waiting for both players to finish drawing and return to the shared sketch"
			return
	for editor in _editors:
		editor._commit_subtype()
	var active := _monitors.filter(func(panel): return panel.is_processing())
	for panel in active:
		panel._observe()
	_session._profiling = not active.is_empty()
	var changed := _session._flush()
	for panel in active:
		panel._delivered()
	for i in _editors.size():
		var editor = _editors[i]
		# Native UndoRedo owns only pending edits. Even if the server
		# confirmed them unchanged, retire these index-based actions now.
		if i not in changed and not editor._history.get_history_count():
			continue
		editor._history.set_block_signals(true)
		editor._history.clear_history()
		editor._history.set_block_signals(false)
		_cursor[i] = -1
		editor._saved_version = -1
		editor._previous_version = editor._history.get_version()
		editor._update_title()
		if i not in changed:
			continue
		# Network delivery is complete. Repair the final graph once, then
		# publish it to the UI without displaying any intermediate state.
		_session._peers[i]._finish_geometry()
		editor._areas = editor.document._areas
		editor._selected_area = -1
		editor.get_node("%subs")._names.clear()
		editor.get_node("%subs")._build(editor.document)
		editor._refresh_document()
		editor._refresh_fills()
		editor._edit_status()
	_status()
	if _session._conflict:
		$Server/Status.text = _session._conflict
