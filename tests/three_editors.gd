extends HBoxContainer

const COLOURS := [Color("195b9b"), Color("116856"), Color("873977")]
var _editors := []
var _online := []
var _fixed_slots := false
var _host := -1
var _ids := [17, 42, 93]
var _links := []
var _tick_number := 0

func _enter_tree() -> void:
	if not _fixed_slots:
		for i in 3:
			var link = _endpoint(i)
			link.enabled = true
			link.checkout_root = OS.get_environment("HOME").path_join("data/cuccexpo/drawings")
			link.fixture_root = "res://tests/"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var fish := OS.get_environment("HOME").path_join("data/cuccexpo/drawings/290/fishfacerazor3.xml")
	var source: String = args[0] if args else (fish if FileAccess.file_exists(fish) else "res://tests/network.xml")
	for i in 3:
		var pane := get_child(i)
		var editor = pane.get_node("Container/View/Editor")
		_editors.append(editor)
		var endpoint = _endpoint(i)
		endpoint.send_message.connect(_enqueue.bind(i))
		pane.get_node("Connect").visible = not _fixed_slots or i != 0
		pane.get_node("Connect").pressed.connect(_connect_player.bind(i) if _fixed_slots else _action.bind(i))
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
		elif i == 0:
			editor._load_file(source)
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
	var endpoint = _endpoint(i)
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
		destination = _ids.find(recipient)
	for link in _links:
		if link.sender == sender and link.receiver == destination:
			link.queue.append({"due": _tick_number + 1 + link.delay.selected, "bytes": bytes.duplicate()})
			return

func _tick() -> void:
	_tick_number += 1
	for link in _links:
		while link.queue and link.queue.front().due <= _tick_number:
			var packet: Dictionary = link.queue.pop_front()
			var sender: int = link.sender + 1 if _fixed_slots else _ids[link.sender]
			_endpoint(link.receiver).receive_message(sender, packet.bytes)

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

const Observer = preload("res://addons/tunnelx/spatial/SpatialWindow.tscn")
var _observers := {}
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
	if not _observers.has(i):
		var window = Observer.instantiate()
		window.title = "P%d  ·  Spatial observer" % (i + 1)
		add_child(window)
		_observers[i] = window
	var observer = _observers[i]
	if observer.visible:
		observer.grab_focus()
		return
	var view = observer.get_node("%SpatialView")
	observer._open(editor.get_node("%OpenSketches"), [])
	view.highlight_changes = true
	for layer in view._layers:
		if layer._doc == editor.document and layer._stations.has(STATION):
			observer._centre = layer.position + layer._stations[STATION]
			observer.get_node("%Camera").size = 38.0
			observer._pose()

# Pose playback is deliberately independent of the six reliable edit queues.
func _process(_delta: float) -> void:
	for i in _online:
		var pane := get_child(i)
		var button: Button = pane.get_node("Prepare")
		if not _fixed_slots:
			button.hide()
		elif button.disabled:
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
				if _observers.has(j) and _observers[j].visible:
					_observers[j].get_node("%SpatialView").set_remote_cursor(i + 1, sample)


func _endpoint(i: int):
	var editor = get_child(i).get_node("Container/View/Editor")
	return editor.get_node("Collaboration" if _fixed_slots else "SketchLink")

func _controls() -> void:
	for i in 3:
		var button: Button = get_child(i).get_node("Connect")
		if i == _host:
			button.text = "Stop hosting"
		elif i in _online:
			button.text = "Disconnect"
		else:
			button.text = "Host this project" if _host < 0 else "Join " + str(get_child(_host).name)

func _action(i: int) -> void:
	if i in _online:
		_leave(i)
	elif _host < 0:
		_host = i
		_online.append(i)
		_endpoint(i).host(_ids[i])
	else:
		if _observers.has(i):
			_observers[i].hide()
		_endpoint(i).join(_ids[i], _ids[_host])
		for j in _online:
			_endpoint(j).peer_connected(_ids[i])
			_endpoint(i).peer_connected(_ids[j])
		_online.append(i)
	_controls()

func _leave(i: int) -> void:
	_endpoint(i).leave_session()
	if i == _host:
		for j in _online:
			if j != i:
				_endpoint(j).peer_disconnected(_ids[i])
		_host = -1
		_online.clear()
	else:
		_online.erase(i)
		for j in _online:
			_endpoint(j).peer_disconnected(_ids[i])
	for link in _links:
		if link.sender not in _online or link.receiver not in _online:
			link.queue.clear()
	for j in 3:
		for k in 3:
			if j not in _online or k not in _online:
				_editors[j].clear_remote_cursor(k + 1)
				if _observers.has(j):
					_observers[j].get_node("%SpatialView").clear_remote_cursor(k + 1)
	_controls()
