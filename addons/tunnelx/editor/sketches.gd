extends VBoxContainer

const Sketch = preload("../document/sketch.gd")
const Scan = preload("../editing/scan.gd")
const Subsets = preload("subsets.gd")
const OpenSketch = preload("open_sketch.gd")

# MainBox selection is independent of the sketch in the editor. The selected
# row holds the source drawing even when it has unsaved changes.
@onready var _list: Tree = $List
var _editing: TreeItem
var _unload_target: TreeItem
var _master: Node
var _chosen := false
var _by_subset := false

func _ready() -> void:
	$Targets/Edit.pressed.connect(func(): owner._switch_sketch(_list.get_selected()))
	$Targets/Stop.pressed.connect(owner._stop_editing)
	$Targets/Unload.pressed.connect(_request_unload)
	$ConfirmUnload.confirmed.connect(_unload)
	$ConfirmUnload.canceled.connect(func(): _unload_target = null)
	_list.create_item()
	_list.set_column_expand(1, false)
	_list.set_column_custom_minimum_width(1, 60)
	_list.item_activated.connect(_activate_selected)
	_list.column_titles_visible = true
	for i in 4:
		_list.set_column_title(i, ["Sketch", "", "Show", "Master"][i])
		if i >= 2:
			_list.set_column_expand(i, false)
			_list.set_column_custom_minimum_width(i, 48 if i == 2 else 57)
	_list.item_edited.connect(_toggle)
	_list.item_selected.connect(_options)
	$AreaColour.item_selected.connect(func(i): _choose_area_colour(i == 1))
	$Style.item_selected.connect(func(i): _choose("style", $Style.get_item_metadata(i)))
	$Mapping.item_selected.connect(func(i): _choose("frame", $Mapping.get_item_metadata(i)))

func _toggle() -> void:
	var row := _list.get_edited()
	var col := _list.get_edited_column()
	var state: Dictionary = row.get_metadata(0)
	if col == 2:
		_choose_shown(state.source_node, row.is_checked(col))
	elif col == 3:
		_choose_master(state.source_node if row.is_checked(col) else null)

# Local choices publish once. Received settings use only the setters,
# including when a late join replays another player's choice.
func _choose_area_colour(by_subset: bool) -> void:
	_set_area_colour(by_subset)
	owner.get_node("Collaboration")._publish_setting(null, "area_colour", "subset" if by_subset else "altitude")

func _set_area_colour(by_subset: bool) -> void:
	_by_subset = by_subset
	$AreaColour.select(1 if by_subset else 0)

func _choose_shown(source: Node, shown: bool) -> void:
	_show_source(source, shown)
	owner.get_node("Collaboration")._publish_setting(source, "shown", shown)

func _show_source(source: Node, shown: bool) -> void:
	if source._state.shown == shown:
		return
	source._state.shown = shown
	if not shown and _editing and _editing.get_metadata(0).source_node == source:
		owner._stop_editing()
	_options()
	%Underlays._dirty = true
	for row in _list.get_root().get_children():
		if row.get_metadata(0).source_node == source:
			row.set_checked(2, shown)
			break

func _choose_master(source: Node) -> void:
	_set_master(source)
	owner.get_node("Collaboration")._publish_setting(source, "master", true)

func _set_master(source: Node, explicit := true) -> void:
	_chosen = explicit
	_master = source
	for row in _list.get_root().get_children():
		row.set_checked(3, row.get_metadata(0).source_node == source)

func _choose(field: String, value) -> void:
	var state: Dictionary = _list.get_selected().get_metadata(0)
	_apply(state, field, value)
	owner.get_node("Collaboration")._publish_setting(state.source_node, field, value)

func _apply(state: Dictionary, field: String, value) -> void:
	if state[field] == value:
		return
	state[field] = value
	_resolve(state)

func _resolve(state: Dictionary) -> void:
	var frames: Dictionary = state.frames
	var id: int = state.frame
	if not id and frames:
		id = frames.keys()[0]
	state.mapping = frames.get(id, {})
	state.appearance += 1
	state.erase("layout")
	if _editing and _editing.get_metadata(0).doc == state.doc:
		owner._apply_appearance(state)
	_options()

func _index_frames(state: Dictionary) -> void:
	var frames := {}
	for path in state.doc.paths:
		if path._area_signal != "frame" or not "<subsetattr" in path._frame_xml:
			continue
		var scan := Scan.new()
		scan._read(state.doc, path)
		if scan._name.is_empty():
			var mapping := Subsets._mappings(path._frame_xml)
			if mapping:
				frames[path._path_id] = mapping
	if state.frames != frames or state.frames.keys() != frames.keys():
		state.frames = frames
		_resolve(state)

func _changed(ids: PackedInt64Array, _removed, _faces, origin, sketch: Node) -> void:
	if origin or (ids and (not _editing or sketch._state.doc != owner.document)):
		%Underlays._changed(sketch, not ids.is_empty())
	var state: Dictionary = sketch._state
	for id in ids:
		var path = state.doc._paths_by_id.get(id)
		if id in state.frames or (path and path._area_signal == "frame"):
			_index_frames(state)
			return

func _options() -> void:
	var row := _list.get_selected()
	if not row:
		$Targets/Unload.disabled = true
		$Targets/Edit.disabled = true
		$Targets/Stop.disabled = not _editing
		$Recovery.hide()
		$Recovery.clear()
		$Style.clear()
		$Mapping.clear()
		$Style.disabled = true
		$Mapping.disabled = true
		return
	var state: Dictionary = row.get_metadata(0)
	# Shared drawings still receive edits through the session catalogue.
	$Targets/Unload.disabled = state.has("collaboration")
	$Targets/Unload.tooltip_text = "Shared sketch. Uncheck Show to hide it." if state.has("collaboration") else "Unload this sketch without deleting its file"
	$Hint.text = "Editing  " + str(_editing.get_metadata(0).title) if _editing else "Viewing only"
	$Targets/Stop.disabled = not _editing
	$Targets/Edit.disabled = row == _editing or not state.shown
	$Targets/Edit.tooltip_text = "" if state.shown else "Check Show before editing"
	$Recovery.text = state.get("recovery", "")
	$Recovery.visible = not $Recovery.text.is_empty()
	$Style.disabled = false
	$Mapping.disabled = false
	var styles = %PlanSymbols._styles
	$Style.clear()
	for style in styles._choices:
		$Style.add_item("Subset style: " + style)
		$Style.set_item_metadata($Style.item_count - 1, style)
	$Style.select(styles._choices.find(state.style))
	$Mapping.clear()
	var frames: Dictionary = state.frames
	var count: int = frames.values()[0].size() if frames else 0
	$Mapping.add_item("Subset colours: Automatic (%d)" % count)
	$Mapping.set_item_metadata(0, 0)
	$Mapping.add_item("Subset colours: None")
	$Mapping.set_item_metadata(1, -1)
	for id in frames:
		$Mapping.add_item("Frame #%d (%d mappings)" % [id, frames[id].size()])
		$Mapping.set_item_metadata($Mapping.item_count - 1, id)
	if state.frame > 0 and not frames.has(state.frame):
		$Mapping.add_item("Missing frame #%d" % state.frame)
		$Mapping.set_item_metadata($Mapping.item_count - 1, state.frame)
	for i in $Mapping.item_count:
		if $Mapping.get_item_metadata(i) == state.frame:
			$Mapping.select(i)

func _request_unload() -> void:
	var row := _list.get_selected()
	if not row:
		return
	var state: Dictionary = row.get_metadata(0)
	if state.has("collaboration"):
		return
	_unload_target = row
	var draft = owner._draft if row == _editing else state.get("draft")
	var pending: bool = row == _editing and not owner._unfinished_input().is_empty()
	if draft or pending or state.get("recovery") or (state.has("history") and state.history._unsaved):
		$ConfirmUnload.dialog_text = "Unload “%s”? Unsaved changes and unfinished input will be lost.\nCancel to save your work first." % state.title
		$ConfirmUnload.popup_centered()
		return
	_unload()

func _unload() -> void:
	var row := _unload_target
	_unload_target = null
	if not is_instance_valid(row) or row.get_tree() != _list:
		return
	var state: Dictionary = row.get_metadata(0)
	if state.has("collaboration"):
		return
	var source: Node = state.source_node
	var editing := row == _editing
	if editing:
		owner._stop_editing()
	if source == _master:
		_set_master(null, false)
	%Downsketch._clear()
	state.doc.geometry_committed.disconnect(_changed.bind(source))
	# Remove queued underlay work before the source leaves OpenSketches.
	var plans := %Underlays
	plans._pending.erase(source)
	if plans._layers.has(source):
		plans._layers[source].free()
		plans._layers.erase(source)
	plans._dirty = true
	%OpenSketches.remove_child(source)
	source.queue_free()
	row.free()

	var next := _editing
	if not next:
		for other in _list.get_root().get_children():
			if not next:
				next = other
			if other.is_checked(2):
				next = other
				break
	if editing and next and next.is_checked(2):
		owner._switch_sketch(next)
	else:
		if owner.document == state.doc:
			# Viewing only also keeps a document as the coordinate reference.
			owner.document = next.get_metadata(0).doc if next else null
			owner._history = next.get_metadata(0).get("history") if next else null
			owner._areas = []
			%PlanStations._clear()
			owner.world._open_plan(Sketch.new())
		if next:
			next.select(0)
	_options()
	%Status.text = "Unloaded " + state.title

func _activate_selected() -> void:
	var row := _list.get_selected()
	if row and row != _editing and _list.get_selected_column() < 2:
		owner._switch_sketch(row)

func _add(doc, title: String) -> TreeItem:
	var sketch := OpenSketch.new(doc, title)
	sketch.name = "Sketch"
	%OpenSketches.add_child(sketch, true)
	%Underlays._dirty = true
	var row := _list.create_item(_list.get_root())
	var state := sketch._state
	state.merge({"source_node": sketch, "style": "base250", "frame": 0, "frames": {},
			"mapping": {}, "shown": true, "appearance": 0})
	row.set_metadata(0, state)
	for col in [2, 3]:
		row.set_cell_mode(col, TreeItem.CELL_MODE_CHECK)
		row.set_editable(col, true)
	row.set_checked(2, true)
	row.set_tooltip_text(2, "Show for everyone in 3D and as a grey 2D underlay. Hiding ends editing for everyone.")
	row.set_tooltip_text(3, "Shared master centreline")
	if not _chosen and title == "1623-sketch.xml":
		_set_master(sketch, false)
	_index_frames(state)
	doc.geometry_committed.connect(_changed.bind(sketch))
	return row

func _mark(row: TreeItem) -> void:
	if _editing:
		_editing.set_text(1, "")
	_editing = row
	%Underlays._dirty = true
	if not row:
		_options()
		return
	row.set_text(1, "Editing")
	row.select(0)
	_options()
	_list.ensure_cursor_is_visible()

func _update(title: String, file: String, changed: bool) -> void:
	if not _editing:
		return
	var state: Dictionary = _editing.get_metadata(0)
	state.title = title
	state.file = file
	_editing.set_text(0, ("* " if changed else "") + title)
	_editing.set_tooltip_text(0, file if file else title)

func _find_file(filename: String) -> TreeItem:
	if owner._web(filename):
		for row in _list.get_root().get_children():
			if row.get_metadata(0).file == filename:
				return row
		return null
	var path := ProjectSettings.globalize_path(filename).simplify_path()
	var folder := DirAccess.open(path.get_base_dir())
	for row in _list.get_root().get_children():
		var file: String = row.get_metadata(0).file
		if not file or owner._web(file):
			continue
		var other := ProjectSettings.globalize_path(file).simplify_path()
		if other == path or (folder and FileAccess.file_exists(path) and folder.is_equivalent(path, other)):
			return row
	return null

func _untitled() -> String:
	var titles := {}
	for row in _list.get_root().get_children():
		titles[row.get_metadata(0).title] = true
	var title := "Untitled"
	var number := 1
	while title in titles:
		number += 1
		title = "Untitled %d" % number
	return title
