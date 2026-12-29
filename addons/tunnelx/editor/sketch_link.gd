extends Node

# One link per editor. Only transport peer IDs cross this interface.
signal send_message(recipient_id: int, bytes: PackedByteArray)

@export var enabled := false
@export var checkout_root := ""
@export var trusted_base := "https://expo.survex.com/repositories/drawings/.git/plain/"
@export var fixture_root := ""

const Sources = preload("sketch_sources.gd")
const FRAGMENT := 12 * 1024
const LIMIT := 32 * 1024 * 1024
const BUFFER := 2 * LIMIT
@onready var _session := $"../Collaboration"
@onready var _editor := get_parent()
@onready var _monitor = %TransferMonitor
var _sources: Sources
var _local := 0
var _server := 0
var _links := {}
var _authors := {}
var _requests: Array[int] = []
var _busy := 0
var _joining := false
var _requested := false
var _parts := {}
var _early := []
var _used := 0
var _private := {}

func _start_local() -> void:
	_sources = Sources.new(checkout_root, trusted_base, fixture_root)
	_session.send_message.connect(_drawing)
	_session.start(1)
	_session._waiting(false)
	_session._replace_project({}, 1, [])
	_editor._edit_controls(false)
	%Title.text = "Viewing only"
	%Panels.current_tab = %sketches.get_index()
	$Discard.confirmed.connect(_request)
	$Discard.canceled.connect(leave_session)
	%Status.text = "Open a drawing or join a project."

func host(local_peer_id: int) -> void:
	if _local or local_peer_id <= 0:
		return
	_local = local_peer_id
	_server = _local
	_authors[_local] = _session._slot

func join(local_peer_id: int, server_id: int) -> void:
	if _local or local_peer_id <= 0 or server_id <= 0 or local_peer_id == server_id:
		return
	_local = local_peer_id
	_server = server_id
	_joining = true
	if _session._needs_discard():
		%Status.text = "Confirm project replacement to join."
		if _editor.is_visible_in_tree():
			$Discard.popup_centered()
		else:
			_editor.visibility_changed.connect(_show_decision)
	else:
		_request()

func _show_decision() -> void:
	if _editor.is_visible_in_tree():
		_editor.visibility_changed.disconnect(_show_decision)
		$Discard.popup_centered()

func _request() -> void:
	_requested = true
	_editor.set_process_unhandled_key_input(false)
	_editor.get_node("Workspace").hide()
	_editor.get_node("Menus").hide()
	%Status.text = "Joining project…"
	if _links.has(_server):
		_send(_server, {"kind":"join"})

func peer_connected(peer_id: int) -> void:
	if not _local or peer_id <= 0 or peer_id == _local or _links.has(peer_id):
		return
	_links[peer_id] = true
	if _joining and _requested and peer_id == _server:
		_send(_server, {"kind":"join"})
	elif not _joining and _authors.has(peer_id):
		_bind(peer_id)

func peer_disconnected(peer_id: int) -> void:
	_links.erase(peer_id)
	for i in range(_early.size() - 1, -1, -1):
		if _early[i][0] == peer_id:
			_used -= _early[i][1].size()
			_early.remove_at(i)
	if _parts.has(peer_id):
		_used -= _parts[peer_id].size
		_parts.erase(peer_id)
	if peer_id == _server:
		leave_session()
	else:
		_drop(peer_id)

func _drop(id: int) -> void:
	_requests.erase(id)
	if _authors.has(id):
		if not _joining:
			_session.peer_disconnected(_authors[id])
		_authors.erase(id)
	if _local == _server and _local:
		for peer in _authors:
			if peer != _local:
				_send(peer, {"kind":"depart", "peer":id})
		if _busy == id:
			_busy = 0
			_next()

func leave_session() -> void:
	if not _local:
		return
	if _local != _server and _links.has(_server):
		_send(_server, {"kind":"cancel"})
	elif _local == _server:
		for id in _links.keys():
			_send(id, {"kind":"cancel"})
	if _editor.visibility_changed.is_connected(_show_decision):
		_editor.visibility_changed.disconnect(_show_decision)
	$Discard.hide()
	_session._join_generation += 1
	%Status.text = "Local project. Drawing link closed."
	_session._connected.clear()
	_local = 0
	_server = 0
	_busy = 0
	_links.clear()
	_authors.clear()
	_requests.clear()
	_parts.clear()
	_early.clear()
	_used = 0
	_joining = false
	_requested = false
	_restore()

func _restore() -> void:
	_editor.set_process_unhandled_key_input(true)
	_editor.get_node("Workspace").show()
	_editor.get_node("Menus").show()

func _fail(reason: String) -> void:
	leave_session()
	%Status.text = reason

# Each reliable ordered stream needs just one length, on its first fragment.
func _send(id: int, message: Dictionary) -> void:
	if not _links.has(id):
		return
	var start := Time.get_ticks_usec()
	var bytes := var_to_bytes(message)
	var elapsed := Time.get_ticks_usec() - start
	if bytes.size() > LIMIT:
		_fail("Drawing message exceeds 32 MiB")
		return
	_monitor._message(0, message, bytes.size() + 4, elapsed)
	var head := PackedByteArray()
	head.resize(4)
	head.encode_u32(0, bytes.size())
	head.append_array(bytes.slice(0, FRAGMENT - 4))
	_monitor._fragment(0, id, head.size())
	send_message.emit(id, head)
	for offset in range(FRAGMENT - 4, bytes.size(), FRAGMENT):
		var fragment := bytes.slice(offset, offset + FRAGMENT)
		_monitor._fragment(0, id, fragment.size())
		send_message.emit(id, fragment)

func receive_message(sender_id: int, bytes: PackedByteArray) -> void:
	if not _links.has(sender_id):
		return
	_monitor._fragment(1, sender_id, bytes.size())
	if not bytes or bytes.size() > FRAGMENT:
		_fail("Invalid drawing fragment")
		return
	if not _parts.has(sender_id):
		var length := bytes.decode_u32(0) if bytes.size() > 4 else 0
		if not length or length > LIMIT or _used + length > BUFFER:
			_fail("Invalid drawing message length or buffer full")
			return
		_parts[sender_id] = {"size":length, "data":PackedByteArray()}
		_used += length
		bytes = bytes.slice(4)
	var part: Dictionary = _parts[sender_id]
	part.data.append_array(bytes)
	if part.data.size() < part.size:
		return
	_parts.erase(sender_id)
	_used -= part.size
	var start := Time.get_ticks_usec()
	var packet = bytes_to_var(part.data)
	if part.data.size() != part.size or not packet is Dictionary:
		_fail("Invalid drawing message")
		return
	_monitor._message(1, packet, part.size + 4, Time.get_ticks_usec() - start)
	_receive(sender_id, packet, part.data)

func _receive(id: int, msg: Dictionary, bytes: PackedByteArray) -> void:
	match msg.get("kind"):
		"join":
			if _local == _server and not id in _authors and not id in _requests:
				_requests.append(id)
				_next()
		"assignment":
			if id == _server:
				_assign(msg)
		"snapshot":
			if id == _server and _joining and _requested and _authors.has(_local):
				_install(msg)
		"ready":
			if _local == _server and id == _busy:
				_busy = 0
				_next()
		"cancel":
			if id == _server:
				_links.erase(id)
				_fail("Drawing session ended. Local work retained.")
			elif _local == _server:
				_drop(id)
		"depart":
			if id == _server and msg.get("peer") is int:
				_drop(msg.peer)
		"display", "display_3d":
			# A live demonstration never belongs in the join backlog.
			if not _joining and _authors.has(id):
				_deliver(id, msg, bytes)
		"open", "catalogue", "edit", "presentation":
			if _joining or not _authors.has(id):
				if _used + bytes.size() > BUFFER:
					_fail("Drawing backlog exceeds 64 MiB")
					return
				_used += bytes.size()
				_early.append([id, bytes])
			else:
				_deliver(id, msg, bytes)

func _next() -> void:
	if _busy or not _requests:
		return
	var id: int = _requests.pop_front()
	var author: int = _session._last_author + 1
	var snapshot: Dictionary = _session._snapshot(author) if author <= 255 else {}
	for source in %OpenSketches.get_children():
		if not source._state.has("collaboration") and source._state.doc.paths:
			snapshot = {}
			break
	if not snapshot or not _publish(snapshot.offers) or var_to_bytes(snapshot).size() > LIMIT:
		%Status.text = "Cannot share project. Check XML sources, pending work and session limits."
		_send(id, {"kind":"cancel"})
		_next()
		return
	_busy = id
	_session._last_author = author
	_authors[id] = author
	_session._connected[author] = true
	for peer in _authors.keys():
		if peer != _local:
			_send(peer, {"kind":"assignment", "authors":_authors, "last":author})
	_send(id, snapshot)

func _assign(msg: Dictionary) -> void:
	if not msg.get("authors") is Dictionary or not msg.get("last") is int or msg.last < 1 or msg.last > 255:
		return
	var seen := {}
	for id in msg.authors:
		var slot = msg.authors[id]
		if not id is int or id <= 0 or not slot is int or slot < 1 or slot > msg.last or seen.has(slot):
			return
		if _authors.has(id) and _authors[id] != slot:
			return
		seen[slot] = true
	if not msg.authors.has(_local) or not msg.authors.has(_server) or (_joining and msg.authors[_local] != msg.last):
		return
	_authors = msg.authors
	if not _joining:
		_session._last_author = maxi(_session._last_author, msg.last)
		for peer in _links:
			if _authors.has(peer):
				_bind(peer)
		_drain()

func _bind(id: int) -> void:
	var author: int = _authors[id]
	if _session._connected.has(author):
		return
	# An existing guest covers edits still travelling to the host.
	_session.peer_connected(author)

func _install(msg: Dictionary) -> void:
	if _session._preparing or msg.get("author") != _authors[_local] or not _valid_offers(msg.get("offers"), 0) or not msg.get("settings") is Array:
		_fail("Invalid project snapshot")
		return
	for setting in msg.settings:
		if not setting is Dictionary or not _session._valid_setting(setting):
			_fail("Invalid presentation")
			return
	var ticket: int = _session._join_generation
	var ok: bool = await _session._accept_project(msg, _authors[_local])
	if ticket != _session._join_generation:
		return
	if not ok:
		_fail("Could not verify project. " + %Status.text)
		return
	_joining = false
	_private.clear()
	for id in _links:
		if _authors.has(id):
			_session._connected[_authors[id]] = true
	_drain()
	_restore()
	_send(_server, {"kind":"ready"})

func _drain() -> void:
	var pending := _early
	_early = []
	for packet in pending:
		_used -= packet[1].size()
		if _links.has(packet[0]) and _authors.has(packet[0]):
			_deliver(packet[0], bytes_to_var(packet[1]), packet[1])

func _publish(offers: Array) -> bool:
	for offer in offers:
		offer.source = _sources._publish(offer.source)
		if not offer.source:
			return false
	return true

func _drawing(author: int, bytes: PackedByteArray) -> void:
	var id = _authors.find_key(author)
	if id == null or _joining:
		return
	var msg: Dictionary = bytes_to_var(bytes)
	match msg.kind:
		"open":
			if not _publish([msg]):
				_private[msg.key] = true
				%Status.text = "Local only. XML must be published before sharing."
				return
		"catalogue":
			if not _publish(msg.sketches):
				_fail("Cannot share local XML catalogue")
				return
		_:
			if msg.kind != "display_3d" and _private.has(msg.key):
				return
	_send(id, msg)

func _valid_offers(offers, sender: int) -> bool:
	if not offers is Array:
		return false
	var keys := {}
	for offer in offers:
		if not offer is Dictionary or not offer.get("key") is int or offer.key <= 0 or keys.has(offer.key):
			return false
		keys[offer.key] = true
		if not (offer.key & 255) or not offer.get("source") is String or not _sources._allowed(offer.source) or not offer.get("base") is PackedByteArray:
			return false
		if offer.base.is_empty() or not offer.get("events", []) is Array:
			return false
		for packet in offer.get("events", []):
			if not _valid_event(packet, sender):
				return false
	return true

func _valid_event(bytes, sender: int) -> bool:
	if not bytes is PackedByteArray:
		return false
	var event = bytes_to_var(bytes)
	if not event is Dictionary or not event.get("id") is int or event.id <= 255 or not (event.id & 255):
		return false
	if sender and (event.id & 255) != sender:
		return false
	if not event.get("base") is PackedByteArray or not event.get("action") is String:
		return false
	if event.has("target"):
		return event.target is int and event.target > 255 and event.target < event.id
	var after = event.get("after")
	if not after is Dictionary or not after.get("paths") is Dictionary or not after.get("order") is Dictionary or not after.get("exclusive") is Dictionary:
		return false
	for path in after.paths.values():
		if not path is Dictionary or not path.get("start") is int or not path.get("finish") is int:
			return false
	return event.get("ids") is PackedInt64Array and event.get("versions") is Dictionary and event.get("retired") is PackedInt64Array

func _deliver(id: int, msg: Dictionary, bytes: PackedByteArray) -> void:
	var sender: int = _authors[id]
	match msg.kind:
		"open":
			if not _valid_offers([msg], sender) or (msg.key & 255) != sender or msg.has("events"):
				return
		"catalogue":
			if not _valid_offers(msg.get("sketches"), sender):
				return
		"edit":
			if not msg.get("key") is int or msg.key <= 0 or not _valid_event(msg.get("event"), sender):
				return
	_session.receive_message(sender, bytes)
