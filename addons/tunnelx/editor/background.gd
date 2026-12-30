extends VBoxContainer

const Sketch = preload("../document/sketch.gd")
const Scan = preload("../editing/scan.gd")

# Old survey folders subsequently assigned numbered Expo wallets.
const _WALLETS := {"1999#204entrance": "1999#13", "farfromsupport": "2012#22"}

var _request_id := 0
var _active: Sketch.OnePath
var _directory := ""
var _file := ""
var _loaded := false
var _texture: ImageTexture
var _size := Vector2.ZERO
var _frames := {}
@onready var _page: MeshInstance3D = %Scan
@onready var _sheet: QuadMesh = %Scan.mesh
@onready var _images: Tree = %Images
var _state := {}
var _requests := {}
var _failures := {}
var _rows := {}
var _others: Array[MeshInstance3D] = []
var _cuts := {}

var _last_view := Rect2()

func _process(_delta: float) -> void:
	if $InView.button_pressed and is_visible_in_tree() and _rows and %Plan.size.y > 0:
		var view: Rect2 = owner._image_view()
		if view != _last_view:
			_filter(view)

func _filter(view: Rect2) -> void:
	_last_view = view
	for row in _rows.values():
		row.visible = not $InView.button_pressed or row.is_checked(0) or row == _images.get_selected() or view.intersects(row.get_metadata(1), true)

func _ready() -> void:
	$InView.toggled.connect(func(_on): _filter(owner._image_view()))
	for edge in ["Left", "Right", "Top", "Bottom"]:
		$Crop/Edge.add_item(edge)
	$SelectLegs.pressed.connect(_select_legs)
	$Lookup/FindScans.pressed.connect(_find_scans)
	$Lookup/HideHalfLeft.pressed.connect(_hide_half_left)
	$Crop/Trim.toggled.connect(_trim)
	$Crop/In.pressed.connect(_reshape.bind(false, true))
	$Crop/Out.pressed.connect(_reshape.bind(false, false))
	$Crop/Reset.pressed.connect(_reshape.bind(true, false))
	for i in 4:
		_images.set_column_title(i, ["Show", "Image", "Z (m)", "Station"][i])
		_images.set_column_expand(i, i == 1)
		_images.set_column_custom_minimum_width(i, [44, 64, 56, 80][i])
	_images.item_edited.connect(_checked)
	_images.gui_input.connect(_clicked)
	$GreyTracing.toggled.connect(func(enabled):
		_state.scan_grey = enabled
		for page in [_page] + _others:
			page.material_override.set_shader_parameter("grey_tracing", enabled))

func _crop_controls() -> void:
	$SelectLegs.disabled = owner._draft != null or _frames.is_empty()
	$Lookup/FindScans.disabled = $SelectLegs.disabled or not owner._selected.any(
			func(i): return i < owner.document.paths.size() and owner.document.paths[i].style == "centreline")
	var closed := _loaded and _active != null and _active.start == _active.finish
	var enabled: bool = closed and owner._draft == null
	$Lookup/HideHalfLeft.disabled = true
	if enabled and owner._selected.size() == 1 and owner._selected[0] < owner.document.paths.size():
		var guide: Sketch.OnePath = owner.document.paths[owner._selected[0]]
		# Picking a scan sets the next stroke's type to Frame. Its untouched
		# template contains no registration and is safe to use as a guide.
		var blank_frame: bool = guide._area_signal == "frame" and guide._frame_xml == %AreaPanel.DEFAULT_FRAME
		# The station link itself must never be consumed as a guide.
		$Lookup/HideHalfLeft.disabled = _active.start in [guide.start, guide.finish] \
				or guide.style == "centreline" or guide.points.size() not in [2, 3] or not owner._deletable(guide) \
				or (guide._area_signal != "" and not blank_frame) \
				or guide._label.get("style", "") != "" or not guide._symbols.is_empty()
	$Crop/Trim.disabled = not closed
	$Crop/Trim.set_pressed_no_signal(closed and _state.get("trimmed", {}).has(_active._path_id))
	$Crop/Reset.disabled = not enabled
	var rectangle: bool = enabled and not _frames[_active]._rectangle(_active).is_empty()
	for button in [$Crop/Edge, $Crop/In, $Crop/Out]:
		button.disabled = not rectangle

func _trim(enabled: bool) -> void:
	if not _loaded:
		return
	var trimmed: Dictionary = _state.get_or_add("trimmed", {})
	if enabled:
		trimmed[_active._path_id] = true
	else:
		trimmed.erase(_active._path_id)
	_refresh()

func _reshape(reset: bool, inward: bool) -> void:
	if not _loaded or owner._draft or _active.start != _active.finish:
		return
	var scan: Scan = _frames[_active]
	if not Scan._simple_attachment(owner.document, _active):
		%Status.text = "Trim needs a free frame or one two-point Connective to its station."
		return
	var points := scan._corners() if reset else scan._move_edge(_active, $Crop/Edge.selected, inward)
	if points.is_empty() or points == _active.points:
		return
	_state.get_or_add("trimmed", {})[_active._path_id] = true
	var edit := scan._outline_edit(owner.document, _active, points)
	owner._commit_topology("Reset outline" if reset else "Trim image", edit)
	owner._list_images()

# Start with the front sheet. Cycle in drawing order because bringing a
# sheet to the front changes paint order on every click.
func _pick_scan(point: Vector2, previous: int) -> int:
	if not %ShowBackground.button_pressed:
		return -1
	var hits: Array[int] = []
	for id in _state.get("scans", {}):
		var path: Sketch.OnePath = owner.document._paths_by_id.get(id)
		if not _frames.has(path) or (%Z._enabled and not %Z._path(path)):
			continue
		var scan: Scan = _frames[path]
		var uv := scan._uv(point)
		if uv.x < 0 or uv.x > 1 or uv.y < 0 or uv.y > 1:
			continue
		if _cuts.has(id) and not Geometry2D.is_point_in_polygon(point, path.points):
			continue
		hits.append(path._index)
	if previous not in hits:
		return hits.back() if hits else -1
	hits.sort()
	return hits[(hits.find(previous) + 1) % hits.size()]

func _preview() -> void:
	# This sheet sits behind all loaded scans, outside the shared scan list.
	var preview := %ScanPreview
	if preview.visible and not _active:
		$Filename.text = ""
	preview.hide()
	if %Panels.current_tab != get_index() or not %ShowBackground.button_pressed or not %AreaPanel.visible \
			or %SketchViewport/SketchWorld._detail or not %sketches._editing:
		return
	var frame: Sketch.OnePath = %AreaPanel._path
	if not _frames.has(frame) or _state.get("scans", {}).has(frame._path_id):
		return
	var scan: Scan = _frames[frame]
	if scan._pixels.x <= 0 or scan._pixels.y <= 0:
		return
	var cut := scan._trim_mesh(frame) if _state.get("trimmed", {}).has(frame._path_id) else null
	preview.mesh = cut if cut else _sheet
	preview.transform = scan._plane(0.0)
	preview.show()
	var message: String = "Loading…" if _requests.has(frame._path_id) else _failures.get(scan._name, "Not loaded")
	$Filename.text = message + " · " + scan._name

func _highlight() -> void:
	_preview()
	# Drawing the guide replaces the path selection, not the target sheet.
	var guiding: bool = %Panels.current_tab == get_index() and (owner._draft != null or not %ShiftGround.disabled)
	var selected: bool = _loaded and _active != null and (guiding or owner._selected.has(_active._index))
	_page.material_override.set_shader_parameter("selected_sheet", selected)
	%ShiftGround.tooltip_text = "Two points translate. Three points rotate and scale about the first."
	if _loaded and _frames.has(_active):
		%ShiftGround.tooltip_text += "\nTarget: " + _frames[_active]._name

func _hide_half_left() -> void:
	if $Lookup/HideHalfLeft.disabled or not _loaded or owner._selected.size() != 1:
		return
	var doc: Sketch = owner.document
	var guide := doc.paths[owner._selected[0]]
	if owner._unfinished_input():
		%Status.text = "Guide has unapplied edits. Finish editing before trimming."
		return
	if not Scan._simple_attachment(doc, _active):
		%Status.text = "Trim needs a free frame or one two-point Connective to its station."
		return
	var points := Scan._hide_left(_active.points, guide.points)
	if points.is_empty():
		%Status.text = "Cut must change the outline and leave one connected polygon. Guide kept."
		return
	var scan: Scan = _frames[_active]
	var edit := scan._outline_edit(doc, _active, points)
	edit._consume(guide._index)
	edit._result.append(_active._index - int(guide._index < _active._index))
	for node in [guide.start, guide.finish]:
		if doc._nodes[node]._indices().all(func(i): return i == guide._index):
			edit._node(node, null)
	_state.get_or_add("trimmed", {})[_active._path_id] = true
	owner._commit_topology("Hide Half Left", edit)
	owner._list_images()

func _find_scans() -> void:
	if owner._draft or not %sketches._editing:
		return
	var doc: Sketch = owner.document
	var wanted := {}
	for index in owner._selected:
		if doc.paths[index].style == "centreline":
			wanted[index] = true
	if not wanted:
		return
	var best: Sketch.OnePath
	var best_count := 0
	var shortest := INF
	var matches := 0
	for frame in _frames:
		var anchors := Scan._anchors(doc, frame)
		if not anchors:
			continue
		var scan: Scan = _frames[frame]
		var trim: bool = _state.get("trimmed", {}).has(frame._path_id)
		var coverage := scan._coverage(doc, frame, anchors, trim)
		var count := 0
		var distance := 0.0
		for index in coverage.legs:
			if wanted.has(index):
				var leg := doc.paths[index]
				count += 1
				distance += minf(coverage.distance[leg.start], coverage.distance[leg.finish])
		if count == 0:
			continue
		matches += 1
		if count > best_count or (count == best_count and distance < shortest):
			best = frame
			best_count = count
			shortest = distance
	if not best:
		%Status.text = "No connected scan covers the selected legs."
		return
	_select_frame(best)
	%Status.text = "%d matching scans · best covers %d of %d legs" % [matches, best_count, wanted.size()]

func _select_frame(path: Sketch.OnePath) -> void:
	if owner._selected != [path._index]:
		owner._clear_selection()
		owner._selected.append(path._index)
	owner._publish_selection()

func _clicked(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var row := _images.get_item_at_position(event.position)
		if row and _images.get_column_at_position(event.position) > 0 and not owner._draft:
			var path: Sketch.OnePath = row.get_metadata(0)
			if not _frames.has(path) or path._index < 0:
				return
			_select_frame(path)

# The selected record can be hidden. Only a shown scan can be the target
# of Trim or Shift Ground. Never go through the loader just to inspect XML.
func _focus_frame(path: Sketch.OnePath) -> void:
	var id := path._path_id
	var scans: Dictionary = _state.get("scans", {})
	var target := path if scans.has(id) or _requests.has(id) else null
	if target != _active:
		_active = target
		if scans.has(id):
			var data = scans[id]
			scans.erase(id)
			scans[id] = data
		_refresh()
	var row: TreeItem = _rows.get(id)
	if row:
		row.visible = true
		row.select(1)
		_images.scroll_to_item(row)

func _checked() -> void:
	var row := _images.get_edited()
	var path: Sketch.OnePath = row.get_metadata(0)
	if row.is_checked(0):
		await owner._select_image(path)
		# Ticking another sheet must not retarget the current frame's tools.
		if %AreaPanel.visible and _frames.has(%AreaPanel._path):
			_focus_frame(%AreaPanel._path)
			owner._image_commands()
	else:
		_hide_scans(_state, [path._path_id])

# The observer can also hide scans belonging to a parked plan. Clear its
# remembered active frame so returning to it cannot start another download.
func _hide_scans(state: Dictionary, ids: Array) -> void:
	var scans: Dictionary = state.get("scans", {})
	var current := is_same(state, _state)
	for id in ids:
		scans.erase(id)
		if state.get("scan") and state.scan._path_id == id:
			state.scan = null
		if current:
			_requests.erase(id)
			if _active and _active._path_id == id:
				_active = null
	if current:
		_refresh()
		owner._image_commands()
	else:
		state.scan_revision = state.get("scan_revision", 0) + 1

func _clear_pages() -> void:
	_cuts.clear()
	_page.material_override.set_shader_parameter("selected_sheet", false)
	for page in _others:
		page.free()
	_others.clear()
	_page.hide()
	_page.material_override.set_shader_parameter("scan", null)
	_loaded = false
	_file = ""
	_texture = null

func _reset(directory: String) -> void:
	_requests.clear()
	_failures.clear()
	%ScanPreview.hide()
	_state = {}
	_active = null
	_directory = directory
	_clear_pages()
	_frames.clear()
	_rows.clear()
	_images.clear()
	$Filename.text = ""

func _index(doc: Sketch) -> void:
	_frames.clear()
	for path in doc.paths:
		if path._area_signal == "frame":
			var scan := Scan.new()
			if scan._read(doc, path):
				_frames[path] = scan
	var scans: Dictionary = _state.get("scans", {})
	if _active:
		_active = doc._paths_by_id.get(_active._path_id, _active)
	for id in scans.keys():
		var path = doc._paths_by_id.get(id)
		if not _frames.has(path) or _frames[path]._name != scans[id].name:
			scans.erase(id)
	if _frames.has(_active) and not scans.has(_active._path_id) and not _requests.has(_active._path_id):
		_display(_active)
	else:
		_refresh()

func _list() -> void:
	_rows.clear()
	_images.clear()
	var root := _images.create_item()
	var doc: Sketch = owner.document
	var datum: float = doc.offset[2] if doc.offset.size() == 3 else 0.0
	for path in _frames:
		var scan: Scan = _frames[path]
		var row := _images.create_item(root)
		_rows[path._path_id] = row
		row.set_metadata(0, path)
		var bounds := Rect2(path.points[0], Vector2.ZERO)
		for point in path.points:
			bounds = bounds.expand(point)
		row.set_metadata(1, bounds)
		row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		row.set_editable(0, true)
		var folder := scan._name.get_base_dir().get_file()
		var label := scan._name.get_file()
		if "#" in folder:
			label = folder + "/" + label
		row.set_text(1, label)
		row.set_tooltip_text(1, scan._name)
		row.set_text(2, "%.1f" % (datum + doc.heights[path.start] * 0.1) if doc.heights.has(path.start) else "—")
		var stations := _stations(doc, path)
		if stations:
			var parts := stations[0].split(".")
			var short := ".".join(parts.slice(-2))
			row.set_text(3, short if short.length() <= 9 else "…" + short.right(8))
		row.set_tooltip_text(3, ", ".join(stations))
	_update_rows()
	if _images.get_selected():
		_images.scroll_to_item(_images.get_selected())

func _select_legs() -> void:
	if owner._draft or not %sketches._editing:
		return
	var row := _images.get_selected()
	var frame: Sketch.OnePath = row.get_metadata(0) if row else _active
	if not _frames.has(frame):
		%Status.text = "Select a scan in the image list first."
		return
	var doc: Sketch = owner.document
	var anchors := Scan._anchors(doc, frame)
	if not anchors:
		%Status.text = "No centreline station attached to this scan."
		return
	var scan: Scan = _frames[frame]
	var trim: bool = _state.get("trimmed", {}).has(frame._path_id)
	var coverage := scan._coverage(doc, frame, anchors, trim)
	var selection: Array[int] = []
	for index in coverage.legs:
		if %Z._path(doc.paths[index]):
			selection.append(index)
	owner._commit_subtype()
	owner._show_layer(0)
	owner._clear_selection()
	owner._selected.assign(selection)
	owner._publish_selection()
	%Status.text = "%d centreline legs selected inside %s" % [selection.size(), scan._name.get_file()]

func _stations(doc: Sketch, frame: Sketch.OnePath) -> PackedStringArray:
	var nodes := Scan._anchors(doc, frame)
	var stations := PackedStringArray()
	for node in nodes:
		for index in doc._nodes[node]._indices():
			var leg := doc.paths[index]
			if leg.style == "centreline":
				var station := leg.tail if leg.start == node else leg.head
				if station and station not in stations:
					stations.append(station)
	return stations

func _update_rows() -> void:
	var scans: Dictionary = _state.get("scans", {})
	for id in _rows:
		_rows[id].set_checked(0, scans.has(id) or _requests.has(id))
	var selected := _active
	if %AreaPanel.visible and _frames.has(%AreaPanel._path):
		selected = %AreaPanel._path
	if selected and _rows.has(selected._path_id):
		_rows[selected._path_id].select(1)
	if $InView.button_pressed and _rows:
		_filter(owner._image_view())

func _refresh() -> void:
	_clear_pages()
	$Filename.text = ""
	var scans: Dictionary = _state.get("scans", {})
	var rank := 0
	for id in scans:
		var path = owner.document._paths_by_id.get(id)
		if not _frames.has(path):
			continue
		var scan: Scan = _frames[path]
		var data: Dictionary = scans[id]
		scan._pixels = data.texture.get_size()
		var page := _page
		if path == _active:
			_loaded = true
			_texture = data.texture
			_file = data.file
			_size = scan._pixels
			$Filename.text = scan._name
		else:
			page = MeshInstance3D.new()
			page.material_override = _page.material_override.duplicate()
			_page.get_parent().add_child(page)
			_others.append(page)
		var cut := scan._trim_mesh(path) if _state.get("trimmed", {}).has(id) else null
		if cut:
			_cuts[id] = true
		page.mesh = cut if cut else _sheet
		if path == _active and not cut and _state.get("trimmed", {}).has(id):
			$Filename.text = "Cannot trim this outline. Showing full image."
		page.transform = scan._plane(0.0)
		page.material_override.set_shader_parameter("scan", data.texture)
		page.material_override.set_shader_parameter("plan_depth", 0.001 + 0.003 * rank / scans.size())
		rank += 1
	if _active and _requests.has(_active._path_id) and _frames.has(_active):
		$Filename.text = "Loading " + _frames[_active]._name.get_file() + "…"
	_state.scan_grey = $GreyTracing.button_pressed
	_state.scan_revision = _state.get("scan_revision", 0) + 1
	_visibility()
	_highlight()
	_crop_controls()
	_update_rows()

func _load_image(filename: String, source := "") -> bool:
	if filename and filename == _file and _texture:
		return true
	if not filename:
		return false
	if not source:
		source = filename
		%TunnelXFilesystem._record("Disk", source, Time.get_ticks_msec(), %TunnelXFilesystem._size(filename))
	var image: Image = %TunnelXFilesystem._decode(filename, source)
	if not image:
		return false
	_size = image.get_size()
	image.generate_mipmaps()
	_texture = ImageTexture.create_from_image(image)
	_file = filename
	return true

# Wallet names are file paths, so a literal # belongs to the path, not
# a URL fragment. Older frames omit the year or spell surveyScans differently.
func _web_scan(name: String) -> String:
	var parts := name.split("/", false)
	if not parts or "." in parts or ".." in parts or name.is_absolute_path() or ":" in name:
		return ""
	if parts[0] == "expofiles":
		parts.remove_at(0)
	if parts.size() > 1 and parts[0].to_lower() == "surveyscans":
		parts.remove_at(0)
	if parts.is_empty():
		return ""
	if parts[0].find("#") == 4 and parts[0].left(4).is_valid_int():
		parts.insert(0, parts[0].left(4))
	var root := ""
	if parts.size() > 1 and parts[0].length() == 4 and parts[0].is_valid_int():
		root = "https://expo.survex.com/expofiles/surveyscans/"
		if parts.size() > 2:
			var wallet: String = _WALLETS.get(parts[1], parts[1])
			# Some old names included a description, e.g. 2012#25-BigBoulders.
			var number := wallet.get_slice("-", 0)
			if number.begins_with(parts[0] + "#") and number.substr(5).is_valid_int():
				parts[1] = number
	elif owner._web(_directory):
		root = _directory + "/"
	else:
		return ""
	for i in parts.size():
		parts[i] = parts[i].uri_encode()
	return root + "/".join(parts)

# Try the same relative filename at each ancestor, nearest first. A broader
# mount can extend the search beyond a nested bookmark, never to another site.
func _scan_urls(name: String) -> Array[String]:
	var urls: Array[String] = []
	var first := _web_scan(name)
	if not first:
		return urls
	urls.append(first)
	var directory := _directory.trim_suffix("/") + "/"
	if not owner._web(_directory) or not first.begins_with(directory):
		return urls
	var limit := directory
	for mount in %files._roots:
		if owner._web(mount) and directory.begins_with(mount) and mount.length() < limit.length():
			limit = mount
	var relative := first.trim_prefix(directory)
	while directory != limit:
		var child := directory.trim_suffix("/")
		directory = child.get_base_dir() + "/"
		if not directory.begins_with(limit):
			break
		urls.append(directory + relative)
		# Three Counties frames often omit the scan root beside tunneldata.
		if child.get_file() == "tunneldata" and not relative.begins_with("rawscans/"):
			urls.append(directory + "rawscans/" + relative)
	return urls

func _display(path: Sketch.OnePath) -> bool:
	if not _frames.has(path):
		return false
	_request_id += 1
	var ticket := _request_id
	var id := path._path_id
	_requests[id] = ticket
	_active = path
	_loaded = false
	_update_rows()
	var scan: Scan = _frames[path]
	var filename := "" if owner._web(_directory) else scan._resolve(_directory)
	var url := ""
	var error := "Image unavailable"
	var missing := not filename
	if not filename:
		$Filename.text = "Loading " + scan._name.get_file() + "…"
		owner._image_commands()
		for candidate in _scan_urls(scan._name):
			var result: Dictionary = await %TunnelXFilesystem.fetch(candidate)
			if _requests.get(id) != ticket:
				return false
			if result.error == OK:
				filename = result.path
				url = candidate
				break
			error = result.message
			missing = result.error == ERR_FILE_NOT_FOUND
			if result.error != ERR_FILE_NOT_FOUND:
				break
	_requests.erase(id)
	var current = owner.document._paths_by_id.get(id)
	if not _frames.has(current) or _frames[current]._name != scan._name:
		_update_rows()
		return false
	var scans: Dictionary = _state.get_or_add("scans", {})
	var cached: Dictionary = scans.get(id, {})
	var reuse: bool = cached.get("file") == filename and cached.get("name") == scan._name
	var success: bool = reuse or _load_image(filename, url)
	scans.erase(id)
	if success:
		_failures.erase(scan._name)
		scans[id] = cached if reuse else {"name": scan._name, "file": filename, "texture": _texture}
		# A slower download must not cover the last selected sheet.
		if _active and current != _active and scans.has(_active._path_id):
			var top = scans[_active._path_id]
			scans.erase(_active._path_id)
			scans[_active._path_id] = top
	else:
		_failures[scan._name] = "Not found" if not filename and missing else "Unavailable"
	_refresh()
	if not success and current == _active:
		_active = null
		owner._image_commands()
		if not %ScanPreview.visible:
			$Filename.text = error + "\n" + scan._name
	return success

func _visibility() -> void:
	_preview()
	var enabled: bool = %ShowBackground.button_pressed
	_state.scan_visible = enabled
	var show_plan: bool = enabled and not %SketchViewport/SketchWorld._detail
	_page.visible = _loaded and show_plan
	for page in _others:
		page.visible = show_plan
