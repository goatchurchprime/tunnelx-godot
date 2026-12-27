extends HBoxContainer

const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
var _editors := []
var _online := []
var _fixed_slots := false
var _host := -1
var _joining := -1
var _assigned := 0
var _buffer := []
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
		var endpoint = editor.get_node("Collaboration")
		endpoint.send_message.connect(_enqueue.bind(i))
		pane.get_node("Connect").visible = not _fixed_slots or i != 0
		pane.get_node("Connect").pressed.connect(_connect_player.bind(i) if _fixed_slots else _action.bind(i))
		pane.get_node("Discard").confirmed.connect(_join_room.bind(i))
		pane.get_node("Prepare").pressed.connect(_join_progressive.bind(i))
		# Keep the active menus accessible even at three panes in 1280 px.
		editor.get_node("Menus/Elevation").hide()
		editor.get_node("Menus/Help").hide()
		editor.get_viewport().size_changed.connect(_size_menus.bind(editor))
		_size_menus(editor)
		editor.get_node("Footer/Hints").hide()
		editor.get_node("%Coordinates").clip_text = true
		editor.get_node("%Coordinates").size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_setup_links(pane, i)
		pane.get_node("Links/Observe").pressed.connect(_observe.bind(i))
		pane.get_node("Links/Focus").pressed.connect(_focus_claw.bind(editor))
		if _fixed_slots:
			endpoint.start(i + 1, source if i == 0 else "")
		else:
			endpoint.start(1, source if i == 0 else "")
			if i != 0:
				endpoint._waiting(false)
				endpoint._replace_project({}, 1, [])
				editor.get_node("%Status").text = "Open a local XML or join another pane."
	if _fixed_slots:
		_connect_player(0)
	else:
		_controls()
	$Delay.timeout.connect(_tick)

func _join_progressive(i: int) -> void:
	var pane := get_child(i)
	var button: Button = pane.get_node("Prepare")
	var bar: ProgressBar = pane.get_node("Progress")
	var editor = _editors[i]
	var endpoint = editor.get_node("Collaboration")
	if button.disabled or endpoint._button.disabled:
		return
	button.disabled = true
	button.text = "Loading drawing…"
	bar.indeterminate = true
	bar.show()
	editor.hide()
	await endpoint._join()
	while editor._plan_pending:
		button.text = "Preparing plan…"
		bar.indeterminate = false
		if await editor.prepare_plan_progressive():
			break
		if not editor.is_inside_tree() or editor.visible:
			break
	bar.hide()
	button.text = "Join with progressive plan"
	button.disabled = false
	button.visible = endpoint.visible
	editor.show()

func _connect_player(i: int) -> void:
	get_child(i).get_node("Connect").hide()
	for j in _online:
		_editors[j].get_node("Collaboration").peer_connected(i + 1)
		_editors[i].get_node("Collaboration").peer_connected(j + 1)
	_online.append(i)

func _enqueue(recipient: int, bytes: PackedByteArray, sender: int) -> void:
	var destination := recipient - 1
	if not _fixed_slots:
		destination = _joining if recipient == _assigned else _pane_for(recipient)
	for link in _links:
		if link.sender == sender and link.receiver == destination:
			link.queue.append({"due": _tick_number + 1 + link.delay.selected, "bytes": bytes.duplicate()})
			return

func _tick() -> void:
	_tick_number += 1
	for link in _links:
		while link.queue and link.queue.front().due <= _tick_number:
			var packet: Dictionary = link.queue.pop_front()
			if link.receiver == _joining:
				if packet.has("snapshot"):
					_install_snapshot(link.receiver, packet.bytes)
				else:
					_buffer.append([_endpoint(link.sender)._slot, packet.bytes])
			else:
				_endpoint(link.receiver).receive_message(_endpoint(link.sender)._slot, packet.bytes)

func _size_menus(editor) -> void:
	var narrow: bool = editor.get_viewport().size.x < 470
	for item in editor.get_node("Menus").get_children():
		if item is MenuButton:
			if narrow:
				item.add_theme_font_size_override("font_size", 11)
			else:
				item.remove_theme_font_size_override("font_size")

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

var _observer := -1
const STATION := "1623.290.claw_crane.3"

func _focus_claw(editor) -> void:
	if not editor.document:
		return
	for path in editor.document.paths:
		if path.tail == STATION:
			var p: Vector2 = path.points[0]
			editor.camera.focus = Vector3(p.x, 0, p.y) * 0.1
			editor.camera.size = 38.0
			editor.camera.plan()
			return

func _observe(i: int) -> void:
	var editor = _editors[i]
	if not editor.document or _editors[i].get_node("Collaboration").visible:
		return
	var view = $Observer.get_node("%SpatialView")
	for player in 3:
		view.clear_remote_cursor(player + 1)
	_observer = i
	$Observer.title = "P%d  ·  Spatial observer" % (i + 1)
	$Observer._open(editor.get_node("%OpenSketches"), [])
	view.highlight_changes = true
	for layer in view._layers:
		if layer._doc == editor.document and layer._stations.has(STATION):
			$Observer._centre = layer.position + layer._stations[STATION]
			$Observer.get_node("%Camera").size = 38.0
			$Observer._pose()

# Pose playback is deliberately independent of the six reliable edit queues.
func _process(_delta: float) -> void:
	for i in _online:
		var pane := get_child(i)
		var button: Button = pane.get_node("Prepare")
		if button.disabled:
			var build = _editors[i]._plan_build
			if build:
				var bar: ProgressBar = pane.get_node("Progress")
				if build._progress < bar.value:
					button.text = "Updating plan after edits…"
				bar.value = build._progress
		else:
			var endpoint = _editors[i].get_node("Collaboration")
			button.visible = endpoint.visible and not endpoint._button.disabled
		var sample: Dictionary = _editors[i].cursor_sample()
		for j in _online:
			if i != j:
				_editors[j].set_remote_cursor(i + 1, sample)
		if $Observer.visible and i != _observer:
			$Observer.get_node("%SpatialView").set_remote_cursor(i + 1, sample)

func _endpoint(i: int):
	return _editors[i].get_node("Collaboration")

func _pane_for(author: int) -> int:
	for i in _online:
		if _endpoint(i)._slot == author:
			return i
	return -1

func _controls() -> void:
	for i in 3:
		var button: Button = get_child(i).get_node("Connect")
		var role := "Host this project" if _host < 0 else "Join " + str(get_child(_host).name)
		if i == _host:
			role = "Stop hosting"
		elif i in _online:
			role = "Disconnect"
		elif i == _joining:
			role = "Cancel join"
		button.text = role + "   ·   Author " + str(_endpoint(i)._slot)
		button.disabled = _joining >= 0 and i != _joining and i not in _online

func _action(i: int) -> void:
	if i == _joining or i in _online:
		_leave(i)
	elif _host < 0:
		_host = i
		_online.append(i)
		_controls()
	elif _endpoint(i)._needs_discard():
		get_child(i).get_node("Discard").popup_centered()
	else:
		_join_room(i)

func _join_room(i: int) -> void:
	if _host < 0 or _joining >= 0 or i in _online or _endpoint(i)._preparing:
		return
	var host = _endpoint(_host)
	if host._last_author >= 255:
		_editors[i].get_node("%Status").text = "No unused author slots remain."
		return
	# The snapshot covers what the host has already received. Preserve
	# delayed guest packets too, without accelerating the host's queues.
	host._process(0)
	var author: int = host._last_author + 1
	var snapshot: PackedByteArray = host._snapshot(author)
	if snapshot.is_empty():
		_editors[i].get_node("%Status").text = "Host is still applying edits or loading. Retry when ready."
		return
	for j in _online:
		_endpoint(j)._last_author = author
	for link in _links:
		if link.receiver == _host:
			for packet in link.queue:
				_buffer.append([_endpoint(link.sender)._slot, packet.bytes])
	_joining = i
	_assigned = author
	_editors[i].hide()
	get_child(i).get_node("Progress").indeterminate = true
	get_child(i).get_node("Progress").show()
	for j in _online:
		_endpoint(j)._connected[author] = true
	for link in _links:
		if link.sender == _host and link.receiver == i:
			link.queue.append({"snapshot":true, "bytes":snapshot, "due":_tick_number + 1 + link.delay.selected})
	_controls()

func _install_snapshot(i: int, bytes: PackedByteArray) -> void:
	var endpoint = _endpoint(i)
	var ticket: int = endpoint._join_generation
	var ok: bool = await endpoint._accept_project(bytes, _assigned)
	if ticket != endpoint._join_generation:
		return
	if not ok:
		_leave(i)
		return
	for j in _online:
		endpoint._connected[_endpoint(j)._slot] = true
	_online.append(i)
	_joining = -1
	_assigned = 0
	for packet in _buffer:
		endpoint.receive_message(packet[0], packet[1])
	_buffer.clear()
	get_child(i).get_node("Progress").hide()
	_editors[i].show()
	if _observer == i:
		$Observer._refresh()
	_controls()

func _leave(i: int) -> void:
	if _joining >= 0 and i != _joining:
		_leave(_joining)
	var slot: int = _assigned if i == _joining else _endpoint(i)._slot
	for link in _links:
		if i == _host or i == link.sender or i == link.receiver:
			link.queue.clear()
	for j in _online:
		if i == _host or j == i:
			_endpoint(j)._connected.clear()
		else:
			_endpoint(j).peer_disconnected(slot)
		for k in 3:
			_editors[j].clear_remote_cursor(k + 1)
	if i == _joining:
		_endpoint(i)._join_generation += 1
		_buffer.clear()
		_joining = -1
		_assigned = 0
		get_child(i).get_node("Progress").hide()
		_editors[i].show()
	elif i == _host:
		_host = -1
		_online.clear()
	else:
		_online.erase(i)
	_controls()
