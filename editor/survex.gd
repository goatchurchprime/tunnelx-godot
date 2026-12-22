extends MenuButton

const Source = preload("../addons/tunnelx/survex/source.gd")
const Cavern = preload("../addons/tunnelx/survex/cavern.gd")
const Centreline = preload("../addons/tunnelx/survex/centreline.gd")
const Sketch = preload("../addons/tunnelx/document/sketch.gd")
var _executable := "cavern"
@onready var _editor = owner

func _ready() -> void:
	get_popup().id_pressed.connect(_command)
	$Open.file_selected.connect(_load_survey)
	$Executable.file_selected.connect(_locate)
	if FileAccess.file_exists("user://cavern_path"):
		var saved := FileAccess.get_file_as_string("user://cavern_path")
		if FileAccess.file_exists(saved):
			_executable = saved

func _locate(filename: String) -> void:
	_executable = filename
	var file := FileAccess.open("user://cavern_path", FileAccess.WRITE)
	if file:
		file.store_string(filename)
	%Status.text = "Using " + filename

func _command(id: int) -> void:
	match id:
		0: $Open.popup_centered_ratio(0.75)
		1: _import_centreline()
		2, 3, 4, 8, 9, 10: get_popup().toggle_item_checked(id)
		5: $Executable.popup_centered_ratio(0.75)
		6, 7, 11:
			if _available():
				%Downsketch._command(id)

func _available() -> bool:
	if not _editor.document or _editor._draft:
		%Status.text = "Open a sketch and finish the current path before importing."
		return false
	_editor._commit_subtype()
	_editor._detail_preview(false)
	return true

func _load_survey(filename: String) -> void:
	if not _available():
		return
	var source := Source.new()
	var text := source._expand(filename)
	if source._error:
		_message(source._error)
		return
	var view: Rect2 = _editor._image_view()
	var corner := view.position + Vector2(75, 75)
	var doc: Sketch = _editor.document
	for path in doc.paths:
		if path._label.get("style") == "survey":
			corner.x = maxf(corner.x, path.points[0].x + 150)
	var edit := Centreline._survey(doc, text, corner)
	%ConnectiveVisible.button_pressed = true
	_editor._commit_topology("Import Survex File", edit)
	%Status.text = "%d file(s) in survey Connective. Choose Import → Import Centreline." % source._files

func _message(message: String) -> void:
	%Status.text = message.get_slice("\n", 0)
	$Report.dialog_text = message.left(2400)
	$Report.popup_centered_clamped(Vector2i(780, 360), 0.8)

func _import_centreline() -> void:
	if not _available():
		return
	var doc: Sketch = _editor.document
	var survey := -1
	for i in doc.paths.size():
		if doc.paths[i].style == "connective" and doc.paths[i]._label.get("style") == "survey":
			survey = i
			if i in _editor._selected:
				break
	if survey < 0:
		_message("Use Import Survex File first or select a survey Connective.")
		return
	_process_survey(doc, doc.paths[survey]._label.text, "")

func _open_survey(filename: String) -> void:
	var source := Source.new()
	var text := source._expand(filename)
	if source._error:
		_message(source._error)
		return
	# Stage the S off-screen. Only replace the drawing after cavern and
	# the merge have succeeded, without opening the full text in between.
	var doc := Sketch.new()
	Centreline._survey(doc, text, Vector2.ZERO)._apply(doc, true)
	_process_survey(doc, text, filename)

# Set the size once, when creating the sketch. The S remains an ordinary
# Connective in drawing units through zoom, editing and XML round trips.
func _place_survey(doc: Sketch, edit) -> void:
	var bounds := Rect2(edit._added[0].points[0], Vector2.ZERO)
	for node in edit._new_nodes.values():
		bounds = bounds.expand(node[0])
	var path := doc.paths[0]
	var shape := Rect2(path.points[0], Vector2.ZERO)
	for point in path.points:
		shape = shape.expand(point)
	# Leave a gap of one S radius to the left of the first column of stations.
	var height := maxf(1.0, 0.08 * maxf(bounds.size.x, bounds.size.y))
	var corner := bounds.position - Vector2(0.75 * height, 0)
	for i in path.points.size():
		path.points[i] = corner + (path.points[i] - shape.position) * (height / shape.size.y)
	doc.positions[path.start] = path.points[0]
	doc.positions[path.finish] = path.points[-1]

func _process_survey(doc: Sketch, text: String, filename: String) -> void:
	var menu := get_popup()
	var splays := menu.is_item_checked(2)
	var solver := Cavern.new()
	var image := solver._solve(text, _executable, splays)
	if not image:
		_message(solver._error)
		return
	if solver._warnings:
		print(solver._warnings)
	var merge := Centreline.new()
	var edit := merge._prepare(doc, text, image, menu.is_item_checked(3), menu.is_item_checked(4), splays)
	if not edit:
		_message(merge._error)
		return
	if filename:
		_place_survey(doc, edit)
		var title := filename.get_file().get_basename() + "-sketch.xml"
		_editor._start_document(doc, title)
		_editor._saved_version = -1 # Even after undoing the legs the S is unsaved.
		_editor.camera.plan()
		_editor._select_style(5)
		%ConnectiveVisible.button_pressed = true
		%OpenSurvex.current_path = filename
		%SaveFile.current_dir = ProjectSettings.globalize_path(filename).get_base_dir()
	var first := doc.surveyed.is_empty()
	%CentrelineVisible.button_pressed = true
	_editor._begin_edit("Import Centreline")
	var history: UndoRedo = _editor._history
	history.add_do_property(doc, "offset", merge._origin)
	history.add_undo_property(doc, "offset", doc.offset)
	history.add_do_method(_editor._apply_topology.bind(edit, true, edit._result))
	history.add_undo_method(_editor._apply_topology.bind(edit, false, _editor._selected.duplicate()))
	history.commit_action()
	if filename:
		_editor._fit()
	elif first:
		_editor.camera.frame(_editor.world.get_node("Centreline").get_aabb())
	%Status.text = "%d new legs · %d already present · %d anonymous omitted · %s%s" % [
		edit._added.size(), merge._duplicates, merge._anonymous, image._crs if image._crs else "local coordinates",
		" · cavern warnings in log" if solver._warnings else ""]
