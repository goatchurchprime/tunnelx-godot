extends MarginContainer

# One endpoint per editor. The transport supplies stable slots and a reliable
# ordered byte stream per sender. It never needs to inspect an edit.
# Connect this signal before start(). Notify both endpoints of each link
# before draining it. Only trusted peers with matching addon versions may
# participate, since an open announcement can trigger a local or HTTP read.
signal send_message(recipient: int, bytes: PackedByteArray)

const Peer = preload("../editing/lamport_peer.gd")
const Reader = preload("../xml/reader.gd")

class Drawing:
	var key: int
	var source: String
	var base: PackedByteArray
	var path: String
	var peer: Peer
	var cursor := -1
	var inbox: Array[PackedByteArray] = []
	var released: Array[PackedByteArray] = []

	func _offer() -> Dictionary:
		return {"key": key, "source": source, "base": base}

@onready var _editor = get_parent()
@onready var _panel = %TransferMonitor
@onready var _list: OptionButton = $Form/Sketch
@onready var _button: Button = $Form/Buttons/Connect
var _slot := 0
var _counter := 0
var _connected := {} # slot -> received catalogue
var _routes := {} # (local counter << 8 | opener slot) -> Drawing
var _active: Drawing
var _loading := false

func _ready() -> void:
	set_process(false)

## Call once on a ready Editor. Leave initial_xml empty to wait for offers.
## Slots are 1..255 and must never be reused during a session.
func start(slot: int, initial_xml: String = "") -> void:
	if _slot or slot < 1 or slot > 255:
		push_error("Collaboration needs a fresh slot from 1 to 255")
		return
	_slot = slot
	set_process(true)
	_panel.get_node("Controls/Shared").toggled.connect(func(enabled):
		if _active:
			_active.peer._shared = enabled
			_editor._update_history_buttons())
	_button.text = "Join as P%d" % slot
	_button.pressed.connect(_join)
	_list.item_selected.connect(_select)
	$Form/Path.text_changed.connect(func(value): _selected().path = value)
	$Form/Buttons/Original.pressed.connect(func():
		_selected().path = _selected().source
		_select(_list.selected))
	_waiting(true)
	_options()
	if initial_xml:
		_loading = true
		await _editor._load_file(initial_xml)
		_loading = false
		if _active:
			# Like the joining copies, protect the starting XML until Save As.
			_editor._current_file = ""
			_editor._update_title()
			_waiting(false)
			_fit_pane(_editor)
		else:
			$Form/Info.text = "Cannot open " + initial_xml
		_options()

func _waiting(value: bool) -> void:
	visible = value
	for item in [_editor.get_node("Menus"), _editor.get_node("Workspace"), _editor.get_node("Footer")]:
		item.visible = not value
	if not value:
		%Panels.current_tab = _panel.get_index()

## Send this endpoint's catalogue, including only its own released edits.
## Late join needs every original author online to recover the full history.
func peer_connected(slot: int) -> void:
	if not _slot or slot == _slot or slot < 1 or slot > 255 or _connected.has(slot):
		return
	_connected[slot] = false
	var sketches := []
	for drawing: Drawing in _routes.values():
		if drawing.peer:
			var offer := drawing._offer()
			offer.events = drawing.released
			sketches.append(offer)
	send_message.emit(slot, var_to_bytes({"kind": "catalogue", "sketches": sketches}))
	_options()

## Stop sending. Existing sketches retain their history. No reconnect recovery.
func peer_disconnected(slot: int) -> void:
	_connected.erase(slot)
	_options()

func _broadcast(message: Dictionary) -> void:
	var packet := var_to_bytes(message)
	for recipient in _connected:
		send_message.emit(recipient, packet)

## Supply the sender slot from the connection and deliver on the main thread.
func receive_message(sender: int, bytes: PackedByteArray) -> void:
	if not _connected.has(sender):
		return
	var message = bytes_to_var(bytes)
	if not message is Dictionary:
		return
	match message.get("kind"):
		"catalogue":
			for offer in message.sketches:
				_offer(sender, offer)
			_connected[sender] = true
			_options()
		"open":
			if message.key & 255 == sender:
				_offer(sender, message)
		"edit":
			_queue(_route(message.key), sender, message.event)

func _route(key: int) -> Drawing:
	# A third participant can edit a sketch before its opener's announcement
	# reaches this endpoint. Only the offer supplies the source and digest.
	if not _routes.has(key):
		var drawing := Drawing.new()
		drawing.key = key
		_routes[key] = drawing
	return _routes[key]

func _queue(drawing: Drawing, sender: int, packet: PackedByteArray) -> void:
	var event = bytes_to_var(packet)
	if event is Dictionary and event.get("id", 0) & 255 == sender:
		drawing.inbox.append(packet)

func _offer(sender: int, offer: Dictionary) -> void:
	var drawing := _route(offer.key)
	if drawing.base and drawing.base != offer.base:
		%Status.text = "Conflicting sketch base for " + offer.source
		return
	for packet in offer.get("events", []):
		_queue(drawing, sender, packet)
	if drawing.base:
		return
	drawing.source = offer.source
	drawing.base = offer.base
	drawing.path = drawing.source
	if visible:
		_list.add_item(drawing.source.get_file())
		_list.set_item_metadata(_list.item_count - 1, drawing)
		_select(_list.item_count - 1)
		_options()
	else:
		_mirror(drawing)

func _options() -> void:
	if not visible:
		return
	var count := _list.item_count
	$Form/Title.text = ("Join %d open sketch%s" % [count, "" if count == 1 else "es"]) if count else "Waiting for sketches…"
	_button.disabled = not count or _loading or false in _connected.values()
	$Form/Buttons/Original.disabled = not count or _loading
	$Form/Path.editable = count > 0 and not _loading
	_list.disabled = not count or _loading

func _selected() -> Drawing:
	return _list.get_item_metadata(_list.selected)

func _select(index: int) -> void:
	_list.select(index)
	$Form/Path.text = _selected().path

func _load_peer(drawing: Drawing) -> Peer:
	var file: Dictionary = await %TunnelXFilesystem.fetch(drawing.path)
	if file.error != OK:
		return null
	var doc := Reader.new().read(file.path)
	if not doc:
		return null
	Peer.Batch.Elevation.derive(doc)
	Peer.Batch.Areas._derive(doc)
	var peer := Peer.new(doc, _slot - 1)
	return peer if peer._connect_base(drawing.base) else null

func _mirror(drawing: Drawing) -> void:
	var peer := await _load_peer(drawing)
	if not peer:
		%Status.text = "Missing or different XML: " + drawing.source
		return
	_install(drawing, peer, true)

# Validate every base and replay all released edits before exposing any
# candidate. A retry can reuse the entire inbox, including skipped edits.
func _join() -> void:
	if _button.disabled:
		return
	_loading = true
	_options()
	var candidates: Array[Peer] = []
	while candidates.size() < _list.item_count:
		var index := candidates.size()
		var peer := await _load_peer(_list.get_item_metadata(index))
		if not peer:
			_select(index)
			$Form/Info.text = "Missing or different starting XML. Choose the original file and retry."
			_loading = false
			_options()
			return
		candidates.append(peer)
	_loading = false
	_options()
	if _button.disabled:
		return
	for k in candidates.size():
		var drawing: Drawing = _list.get_item_metadata(k)
		candidates[k]._receive(drawing.inbox)
		if candidates[k]._error:
			$Form/Info.text = candidates[k]._error
			return
	for k in candidates.size():
		var drawing: Drawing = _list.get_item_metadata(k)
		drawing.inbox.clear()
		candidates[k]._redisplay = false
		_install(drawing, candidates[k], k == _list.selected)
	_waiting(false)

func _install(drawing: Drawing, peer: Peer, active: bool) -> void:
	var row: TreeItem = %sketches._add(peer._doc, drawing.path.get_file())
	var state: Dictionary = row.get_metadata(0)
	state.source = drawing.path
	state.directory = drawing.path.get_base_dir()
	row.set_text(0, state.title)
	row.set_tooltip_text(0, drawing.path)
	_bind(drawing, peer, state)
	if active:
		_editor._switch_sketch(row)
		_editor.camera.plan()
		_fit_pane(_editor)
		_editor._list_images()

func _opened(source: String) -> void:
	if not _slot:
		return
	var state: Dictionary = %sketches._editing.get_metadata(0)
	var peer := Peer.new(state.doc, _slot - 1)
	if peer._error:
		%Status.text = peer._error
		return
	_counter += 1
	var drawing := _route((_counter << 8) | _slot)
	drawing.base = peer._hello()
	drawing.source = source
	drawing.path = source
	peer._ready_for_edits = true
	_bind(drawing, peer, state)
	_activate(state)
	var offer := drawing._offer()
	offer.kind = "open"
	_broadcast(offer)

func _bind(drawing: Drawing, peer: Peer, state: Dictionary) -> void:
	drawing.peer = peer
	state.collaboration = drawing
	state.history.version_changed.connect(_capture.bind(drawing, state.history))

func _activate(state: Dictionary) -> void:
	if not _slot:
		return
	_active = state.get("collaboration")
	_editor._shared_history = _active.peer if _active else null
	if _active:
		_active.peer._shared = _panel.get_node("Controls/Shared").button_pressed
	_editor._update_history_buttons()

func _capture(drawing: Drawing, history: UndoRedo) -> void:
	var peer := drawing.peer
	var current := history.get_current_action()
	var fresh := history.is_committing_action()
	peer._label = history.get_current_action_name() if fresh else ("Undo" if current < drawing.cursor else "Redo")
	peer._submit(maxi(current, drawing.cursor), fresh)
	drawing.cursor = current
	_editor._update_history_buttons()
	_panel._timeline(peer)

func _process(_delta: float) -> void:
	if not _panel.get_node("Controls/Hold").button_pressed:
		for drawing: Drawing in _routes.values():
			if drawing.peer and drawing.peer._outbox:
				for packet in drawing.peer._outbox:
					drawing.released.append(packet)
					_broadcast({"kind": "edit", "key": drawing.key, "event": packet})
				drawing.peer._outbox.clear()
				if drawing == _active and _panel.is_visible_in_tree():
					_panel._clock(drawing.peer)
	if not _active or _editor._draft:
		return
	var peer := _active.peer
	if _active.inbox:
		_editor._commit_subtype()
		peer._receive(_active.inbox)
		_active.inbox.clear()
	if peer._error:
		%Status.text = peer._error
		return
	if peer._redisplay:
		_refresh(peer)

func _fit_pane(editor) -> void:
	# The hidden join panes do not have their final viewport size yet.
	var doc = editor.document
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(editor) and editor.document == doc:
		editor._fit()

func _refresh(peer: Peer) -> void:
	var editor = _editor
	peer._redisplay = false
	editor._history.set_block_signals(true)
	editor._history.clear_history()
	editor._history.set_block_signals(false)
	_active.cursor = -1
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
	_panel._timeline(peer)
