extends VBoxContainer

const Session = preload("../addons/tunnelx/editing/reconciliation.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Batch = preload("../addons/tunnelx/editing/edit_batch.gd")

@onready var _editors := [$Players/Left/View/Editor, $Players/Right/View/Editor]
var _session: Session

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var filename := fish if FileAccess.file_exists(fish) else "res://tests/network.xml"
	if args:
		filename = args[0]
	var master := Reader.new().read(filename)
	if not master:
		$Server/Status.text = "Could not load " + filename
		return
	Batch.Elevation.derive(master)
	Batch.Areas._derive(master)
	var copies := []
	for i in _editors.size():
		var editor = _editors[i]
		var doc := Reader.new().read(filename)
		# No save destination on experimental copies.
		editor._start_document(doc, "Player %d  ·  %s" % [i + 1, filename.get_file()])
		editor.camera.plan()
		editor._fit()
		copies.append(doc)
	_session = Session.new(master, copies)
	for player in _editors.size():
		_editors[player]._history.version_changed.connect(_submit.bind(player))
	$Server/Deliver.pressed.connect(_deliver)
	$Delay.timeout.connect(_tick)
	_status()

func _submit(player: int) -> void:
	_session._submit(player)
	_status()

func _status() -> void:
	$Server/Status.text = _session._error if _session._error else (
		"Server   %d pending   ·   %d accepted   ·   %d rejected   ·   %d nodes renumbered" %
		[_session._pending.size(), _session._accepted, _session._rejected, _session._renumbered])

func _tick() -> void:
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
	for i in _session._flush():
		var editor = _editors[i]
		# The stock actions hold object references and drawing indices.
		# A replay invalidates those references on this test copy only.
		editor._history.set_block_signals(true)
		editor._history.clear_history()
		editor._history.set_block_signals(false)
		editor._saved_version = -1
		editor._previous_version = editor._history.get_version()
		editor._update_title()
		editor._areas = editor.document._areas
		editor._selected_area = -1
		editor.get_node("%subs")._names.clear()
		editor.get_node("%subs")._build(editor.document)
		editor._refresh_document()
		editor._refresh_fills()
		editor._edit_status()
	_status()
