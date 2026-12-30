extends MarginContainer

# One endpoint per editor. The transport supplies stable slots and a reliable
# ordered byte stream per sender. It never needs to inspect an edit.
# Connect this signal before start(). Notify both endpoints of each link
# before draining it. Only trusted peers with matching addon versions may
# participate, since an open announcement can trigger a local or HTTP read.
signal send_message(recipient: int, bytes: PackedByteArray)

signal _display_3d_received(sender: int, flags: Dictionary)

const _DISPLAY_3D := ["centrelines", "areas", "depth", "labels", "symbols", "stations", "nearby_scans"]

const Peer = preload("../editing/lamport_peer.gd")
const Reader = preload("../xml/reader.gd")

class Drawing:
	var key: int
	var source: String
	var base: PackedByteArray
	var path: String
	var peer: Peer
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
var _worker := Thread.new()
var _mirrors: Array[Drawing] = []
# Presentation choices have no drawing-order dependencies. Keep just the
# latest Lamport write per field, including offers still waiting for XML.
var _settings := {}
var _setting_clock := 0

func _exit_tree() -> void:
	if _worker.is_started():
		_worker.wait_to_finish()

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
	for setting in _settings.values():
		send_message.emit(slot, var_to_bytes(setting))
	_options()

## Stop sending. Existing sketches retain their history. No reconnect recovery.
func peer_disconnected(slot: int) -> void:
	_connected.erase(slot)
	_options()

func _broadcast(message: Dictionary) -> void:
	var packet := var_to_bytes(message)
	for recipient in _connected.keys():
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
		"presentation":
			_setting(message)
		"display":
			_receive_display(sender, message)
		"display_3d":
			var flags = message.get("flags")
			if not flags is Dictionary or flags.size() != _DISPLAY_3D.size():
				return
			for field in _DISPLAY_3D:
				if not flags.get(field) is bool:
					return
			_display_3d_received.emit(sender, flags)
		"edit":
			_queue(_route(message.key), sender, message.event)

# Menu IDs stay local. Only named choices travel between editors.
const _DISPLAY_FLAGS := {"centreline": 0, "connective": 1, "nodes": 3, "not_dotted": 4,
		"areas": 5, "show_background": 7, "hide_splines": 10, "station_names": 11}

func _can_share_display() -> bool:
	return _active != null and not _connected.is_empty() and not _editor._plan_pending \
			and not _editor.get_node("SketchLink")._private.has(_active.key)

func _share_display() -> void:
	if not _can_share_display():
		return
	var flags := {"grey_tracing": %img/GreyTracing.button_pressed}
	for name in _DISPLAY_FLAGS:
		flags[name] = _editor._display.is_item_checked(_editor._display.get_item_index(_DISPLAY_FLAGS[name]))
	_broadcast({"kind": "display", "key": _active.key, "flags": flags,
			"thin_z": {"enabled": %Z._enabled, "lower": %Z._limits.x, "upper": %Z._limits.y}})
	%Status.text = "Sent display settings to peers editing this sketch."

func _receive_display(sender: int, message: Dictionary) -> void:
	if not _active or not message.get("key") is int or message.key != _active.key:
		return
	if _editor._plan_pending or _editor._draft or _editor._split_hit or _editor._unfinished_input():
		return
	var flags = message.get("flags")
	var band = message.get("thin_z")
	if not flags is Dictionary or not flags.get("grey_tracing") is bool or not band is Dictionary:
		return
	for name in _DISPLAY_FLAGS:
		if not flags.get(name) is bool:
			return
	if not band.get("enabled") is bool or not band.get("lower") is float or not band.get("upper") is float:
		return
	var limits := Vector2(band.lower, band.upper)
	if not limits.is_finite() or limits.x > limits.y:
		return

	# Apply the three layer switches together to collect visible nodes only once.
	var menu: PopupMenu = _editor._display
	var layers_changed := false
	for name in _DISPLAY_FLAGS:
		var id: int = _DISPLAY_FLAGS[name]
		var index := menu.get_item_index(id)
		if menu.is_item_checked(index) == flags[name]:
			continue
		if id in [0, 1, 3]:
			menu.set_item_checked(index, flags[name])
			layers_changed = true
		else:
			menu.id_pressed.emit(id)
	if layers_changed:
		_editor._sync_layers()
	%img/GreyTracing.button_pressed = flags.grey_tracing
	if %Z._limits != limits or %Z._enabled != band.enabled:
		%Z._limits = limits
		%Z._enabled = band.enabled
		%Z._apply()
	%Status.text = "Applied display settings from P%d." % sender

func _publish_setting(source: Node, field: String, value) -> void:
	if not _slot:
		return
	var drawing: Drawing = source._state.get("collaboration") if source else null
	if source and not drawing:
		return
	_setting_clock += 1
	var message := {"kind": "presentation", "key": drawing.key if drawing else 0,
			"id": (_setting_clock << 8) | _slot, "field": field, "value": value}
	_setting(message)
	_broadcast(message)

func _valid_setting(message: Dictionary) -> bool:
	var field = message.get("field")
	var key = message.get("key")
	var id = message.get("id")
	var value = message.get("value")
	if not key is int or key < 0 or not id is int or id <= 0 or not (id & 255):
		return false
	match field:
		"style":
			if not key or not value is String:
				return false
		"frame":
			if not key or not value is int or value < -1:
				return false
		"shown":
			if not key or not value is bool:
				return false
		"area_colour":
			if key or not value is String or value not in ["altitude", "subset"]:
				return false
		"master":
			if not value is bool or not value:
				return false
		_:
			return false
	return true

func _setting(message: Dictionary) -> void:
	if not _valid_setting(message):
		return
	var field = message.field
	var key = message.key
	var id = message.id
	var register: String = field if field in ["master", "area_colour"] else "%d/%s" % [key, field]
	_setting_clock = maxi(_setting_clock, id >> 8)
	if _settings.has(register) and _settings[register].id >= id:
		return
	_settings[register] = message
	_apply_setting(message)

func _apply_setting(message: Dictionary) -> void:
	if message.field == "area_colour":
		%sketches._set_area_colour(message.value == "subset")
		return
	if not message.key:
		%sketches._set_master(null)
		return
	for source in %OpenSketches.get_children():
		var drawing: Drawing = source._state.get("collaboration")
		if drawing and drawing.key == message.key:
			if message.field == "master":
				%sketches._set_master(source)
			elif message.field == "shown":
				%sketches._show_source(source, message.value)
			else:
				%sketches._apply(source._state, message.field, message.value)
			return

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
	return await _load_as(drawing, _slot)

func _load_as(drawing: Drawing, author: int) -> Peer:
	var path := drawing.path
	if $"../SketchLink".enabled:
		path = $"../SketchLink"._sources._resolve(path)
	var file: Dictionary = await %TunnelXFilesystem.fetch(path)
	if file.error != OK:
		return null
	# Only the path crosses into the worker. The scene and inbox remain
	# live on the main thread until we take ownership of the complete peer.
	if _worker.start(_prepare.bind(file.path)) != OK:
		return null
	while _worker.is_alive():
		await get_tree().process_frame
	if not _worker.is_started():
		return null
	var peer: Peer = _worker.wait_to_finish()
	return peer if peer and peer._hello() == drawing.base and peer._link(author) else null

static func _prepare(path: String) -> Peer:
	var doc := Reader.new().read(path)
	if not doc:
		return null
	Peer.Batch.Elevation.derive(doc)
	Peer.Batch.Areas._derive(doc)
	return Peer.new(doc)

func _replay(peer: Peer, packets: Array[PackedByteArray]) -> void:
	var start := Time.get_ticks_usec()
	peer._receive(packets)
	if packets:
		_panel._delivery(peer, Time.get_ticks_usec() - start)

func _mirror(drawing: Drawing) -> void:
	# One consumer preserves offer order even for mixed HTTP and local files.
	_mirrors.append(drawing)
	if _mirrors.size() > 1:
		return
	while _mirrors:
		var next := _mirrors[0]
		var generation := _join_generation
		var peer := await _load_peer(next)
		if generation != _join_generation:
			for pending in _mirrors:
				_routes.erase(pending.key)
			_mirrors.clear()
			return
		if not peer:
			%Status.text = "Missing or different XML: " + next.source
		else:
			_replay(peer, next.inbox)
			if peer._error:
				%Status.text = peer._error
			else:
				next.inbox.clear()
				_install(next, peer, true)
		_mirrors.pop_front()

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
		_replay(candidates[k], drawing.inbox)
		if candidates[k]._error:
			$Form/Info.text = candidates[k]._error
			return
	for k in candidates.size():
		var drawing: Drawing = _list.get_item_metadata(k)
		drawing.inbox.clear()
		_install(drawing, candidates[k], k == _list.selected)
	if not _active:
		# A hidden start row supplies coordinates only. Never edit a fallback.
		_editor._stop_editing()
		_editor.document = candidates[_list.selected]._doc
		_editor._history = candidates[_list.selected]
		%Underlays._dirty = true
	_waiting(false)

func _install(drawing: Drawing, peer: Peer, active: bool) -> void:
	var row: TreeItem = %sketches._add(peer._doc, drawing.path.get_file())
	var state: Dictionary = row.get_metadata(0)
	state.source = drawing.path
	state.directory = drawing.path.get_base_dir()
	row.set_text(0, state.title)
	row.set_tooltip_text(0, drawing.path)
	_bind(drawing, peer, state)
	if not _editor.document:
		_editor.document = peer._doc
		_editor._history = peer
		row.select(0)
	if active and state.shown and (visible or %sketches._editing):
		_editor._switch_sketch(row)
		_editor.camera.plan()
		_fit_pane(_editor)
		_editor._list_images()

func _opened(source: String) -> void:
	if not _slot:
		return
	var state: Dictionary = %sketches._editing.get_metadata(0)
	var peer: Peer = state.history
	if not peer._link(_slot):
		%Status.text = peer._error
		return
	_counter += 1
	var drawing := _route((_counter << 8) | _slot)
	drawing.base = peer._hello()
	drawing.source = source
	drawing.path = source
	_bind(drawing, peer, state)
	%sketches._options()
	_activate(state)
	var offer := drawing._offer()
	offer.kind = "open"
	_broadcast(offer)

func _bind(drawing: Drawing, peer: Peer, state: Dictionary) -> void:
	drawing.peer = peer
	state.collaboration = drawing
	state.history = peer
	for message in _settings.values():
		if message.key == drawing.key:
			_apply_setting(message)

func _activate(state: Dictionary) -> void:
	if not _slot:
		return
	_active = state.get("collaboration")
	if _active:
		_active.peer._shared = _panel.get_node("Controls/Shared").button_pressed
	_editor._update_history_buttons()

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
	# A peer owns its document even when no plan is attached to it.
	for drawing: Drawing in _routes.values():
		if not drawing.peer or not drawing.inbox or drawing == _active:
			continue
		_replay(drawing.peer, drawing.inbox)
		drawing.inbox.clear()
		for row in %sketches._list.get_root().get_children():
			var state: Dictionary = row.get_metadata(0)
			if state.get("collaboration") == drawing:
				state.erase("layout")
				if state.get("scan"):
					state.scan = state.doc._paths_by_id.get(state.scan._path_id)
				row.set_text(0, ("" if drawing.peer._unsaved.is_empty() else "* ") + state.title)
				break
		if drawing.peer._error:
			%Status.text = drawing.peer._error
	if not _active or _editor._draft:
		return
	var peer := _active.peer
	if _active.inbox:
		_editor._commit_subtype()
		_replay(peer, _active.inbox)
		_active.inbox.clear()
		_editor._refresh_history({})
	if peer._error:
		%Status.text = peer._error

func _fit_pane(editor) -> void:
	# The hidden join panes do not have their final viewport size yet.
	var doc = editor.document
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(editor) and editor.document == doc and %sketches._editing:
		editor._fit()

# SketchLink project transitions. Transport identity is independent of author.
var _last_author := 1
var _join_generation := 0
var _preparing := false

func _needs_discard() -> bool:
	if _editor._draft or %WriteTextDialog.visible or %AreaPanel.visible:
		return true
	for source in %OpenSketches.get_children():
		var state: Dictionary = source._state
		if state.get("recovery") or ((not %sketches._editing or state.doc != _editor.document) and state.get("draft")):
			return true
		if state.has("history") and state.history._unsaved:
			return true
	return false

func _snapshot(author: int) -> Dictionary:
	var offers := []
	for drawing: Drawing in _routes.values():
		if not drawing.peer or drawing.peer._error or drawing.inbox:
			return {}
		var offer := drawing._offer()
		var events: Array[PackedByteArray] = []
		# The timeline also includes reversals and skipped edits. Held edits
		# stay private until their author releases them over the live link.
		for event in drawing.peer._timeline:
			if event.packet not in drawing.peer._outbox:
				events.append(event.packet)
		offer.events = events
		offers.append(offer)
	return {"kind":"snapshot", "author": author, "offers": offers, "settings": _settings.values()}

# Only the current host link can enter here. Stage the documents
# without view meshes. No editor state is replaced until every base verifies.
func _accept_project(snapshot: Dictionary, author: int) -> bool:
	if snapshot.author != author or author < 2 or author > 255 or _preparing or _mirrors:
		return false
	var ticket := _join_generation
	var staged := {}
	_preparing = true
	for offer in snapshot.offers:
		var drawing := Drawing.new()
		drawing.key = offer.key
		drawing.source = offer.source
		drawing.path = offer.source
		drawing.base = offer.base
		var peer := await _load_as(drawing, author)
		if ticket != _join_generation or not peer:
			_preparing = false
			if ticket == _join_generation:
				%Status.text = "Cannot join. Missing or different XML: " + drawing.source
			return false
		_replay(peer, offer.events)
		if peer._error:
			_preparing = false
			%Status.text = peer._error
			return false
		drawing.peer = peer
		staged[drawing.key] = drawing
	_preparing = false
	_replace_project(staged, author, snapshot.settings)
	return true

func _replace_project(staged: Dictionary, author: int, settings: Array) -> void:
	_editor._stop_editing()
	_editor._open_generation += 1
	%sketches._set_master(null, false)
	%sketches._set_area_colour(true)
	%sketches._list.clear()
	%sketches._list.create_item()
	%sketches.get_node("Recovery").hide()
	%sketches.get_node("Recovery").clear()
	%sketches.get_node("Style").clear()
	%sketches.get_node("Mapping").clear()
	%sketches.get_node("Hint").text = "Viewing only"
	for layer in %Underlays._layers.values():
		layer.free()
	%Underlays._layers.clear()
	%Underlays._pending.clear()
	for source in %OpenSketches.get_children():
		%OpenSketches.remove_child(source)
		source.queue_free()
	_editor.document = null
	_editor._history = null
	_active = null
	_slot = author
	_last_author = author
	_counter = 0
	_routes = staged
	_settings.clear()
	_setting_clock = 0
	for drawing: Drawing in staged.values():
		_install(drawing, drawing.peer, false)
	for setting in settings:
		_setting(setting)
	var first: TreeItem = %sketches._list.get_root().get_first_child()
	if first:
		first.select(0)
	%sketches.get_node("Targets/Edit").disabled = not first or not first.is_checked(2)
	%sketches.get_node("Style").disabled = not first
	%sketches.get_node("Mapping").disabled = not first
	%Status.text = "Joined in viewing mode. Select a shown sketch to edit."
