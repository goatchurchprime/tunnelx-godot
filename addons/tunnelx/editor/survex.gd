extends MenuButton

const Source = preload("../survex/source.gd")
const Cavern = preload("../survex/cavern.gd")
const Centreline = preload("../survex/centreline.gd")
const Sketch = preload("../document/sketch.gd")
var _project
var _image_file := ""
var _project_file := ""
var _executable := "cavern"
@onready var _editor = owner

func _ready() -> void:
	_import_help()
	$ProjectImages.add_button("Choose drawings…",true,"images")
	$ProjectImages.custom_action.connect(func(_action):
		$ProjectImages.hide()
		$References.popup_centered_ratio(0.75))
	$ProjectImages.canceled.connect(_cancel_project)
	$ProjectImages.confirmed.connect(_load_project.bind(""))
	$Replacement.file_selected.connect(_project_image)
	$References.dir_selected.connect(_load_project)
	$Replacement.canceled.connect(_cancel_project)
	$References.canceled.connect(_cancel_project)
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
		13, 14:
			if _available():
				%Downsketch._connections(id == 14)
		0: $Open.popup_centered_ratio(0.75)
		1: _import_centreline()
		2, 3, 4, 8, 9, 10: get_popup().toggle_item_checked(id)
		5: $Executable.popup_centered_ratio(0.75)
		6, 7, 11, 12:
			if _available():
				%Downsketch._command(id)

func _available() -> bool:
	if not %sketches._editing or not _editor.document or _editor._draft:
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
	owner._show_layer(1)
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
	Centreline._survey(doc, text, Vector2.ZERO)._apply(doc)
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
		_editor._history._unsaved[0] = true # Even after undoing the legs the S is unsaved.
		_editor.camera.plan()
		_editor._select_style(5)
		owner._show_layer(1)
		%OpenSurvex.current_path = filename
		%SaveFile.current_dir = ProjectSettings.globalize_path(filename).get_base_dir()
	var first := doc.surveyed.is_empty()
	owner._show_layer(0)
	_editor._commit_topology("Import Centreline", edit, merge._origin)
	if filename:
		_editor._fit()
	elif first:
		_editor.camera.frame(_editor.world.get_node("Centreline").get_aabb())
	%Status.text = "%d new legs · %d already present · %d anonymous omitted · %s%s" % [
		edit._added.size(), merge._duplicates, merge._anonymous, image._crs if image._crs else "local coordinates",
		" · cavern warnings in log" if solver._warnings else ""]

func _cancel_project() -> void:
	_project = null
	if not _editor.document:
		_editor._new_sketch()

func _open_project(filename: String) -> void:
	_project_file = filename
	_project = preload("../therion/project.gd").new()
	_project._read(filename)
	if _project._error or not _project._scraps:
		var message: String = _project._error if _project._error else "No plan scraps in "+filename
		_cancel_project()
		_message(message)
		return
	if FileAccess.file_exists(_project._survey):
		_project_image(_project._survey)
	else:
		$Replacement.title = "Choose a Survex centreline for " + filename.get_file()
		if _project._survey:
			$Replacement.title = "Missing %s — choose a Survex centreline" % _project._survey.get_file()
		$Replacement.current_dir = filename.get_base_dir()
		if _project._survey and DirAccess.dir_exists_absolute(_project._survey.get_base_dir()):
			$Replacement.current_dir = _project._survey.get_base_dir()
		$Replacement.popup_centered_ratio(0.75)

func _project_image(filename: String) -> void:
	_image_file = filename
	$ProjectImages.dialog_text = "%d plan scraps and %s\nAdd registered backgrounds from existing TunnelX scrap drawings?" % [
		_project._scraps.size(),filename.get_file()]
	$ProjectImages.popup_centered()

func _load_project(folder: String) -> void:
	var project = _project
	_project = null
	if not project._build(_image_file):
		_cancel_project()
		_message(project._error)
		return
	var master := _register(project._master,_image_file.get_file().get_basename()+"-sketch.xml",true)
	var count := 0
	var images := 0
	for drawing in project._scraps.values():
		if not drawing._ready_plan:
			continue
		if folder and drawing._reference(folder):
			images += 1
		_register(drawing._doc,drawing._key.replace("/","-")+"-sketch.xml",false)
		count += 1
	%sketches._choose_master(master.get_metadata(0).source_node)
	_editor._switch_sketch(master)
	%Panels.current_tab = %sketches.get_index()
	var report := "Opened %d scraps, %d image frames and %d master legs. Check Show to edit a scrap." % [
		count,images,project._master.paths.size()]
	if project._warnings:
		_message(report+"\n"+"\n".join(project._warnings))
	else:
		%Status.text = report

func _register(doc: Sketch, title: String, shown: bool) -> TreeItem:
	preload("../geometry/elevation.gd").derive(doc)
	preload("../geometry/areas.gd")._derive(doc)
	var row: TreeItem = %sketches._add(doc,title)
	var state: Dictionary = row.get_metadata(0)
	state.source = _project_file
	state.history = preload("../editing/lamport_peer.gd").new(doc)
	state.history._unsaved[0] = true
	row.set_text(0,"* "+title)
	state.shown = shown
	row.set_checked(2,shown)
	return row

func _import_help() -> void:
	# Use command IDs so inserting or moving a menu item keeps its help.
	var tips := {
		0: "Add the .svx text to this sketch as an S-shaped Connective.\nChoose Import Centreline next to draw the survey legs.",
		1: "Run cavern on the selected survey S and add new legs.\nIf none is selected, the first survey S is used.",
		2: "Include side shots to walls and features when reading Survex data.",
		3: "Tag new Survex legs with their survey title so you can select them by subset.",
		4: "Tag new Survex legs by survey date so you can select them by subset.",
		5: "Choose the Survex cavern executable used to calculate station positions.\nTunnelX remembers this location.",
		6: "Edit the larger network and single-click the detail sketch.\nSelect outside legs for review. The search stops at _CentrelineCut_ legs.",
		7: "Edit the destination and single-click the source in Sketches.\nShow an approximate fit in pink without changing either drawing.",
		8: "Keep the destination centreline when importing a Down Sketch.\nUncheck to also copy unmatched source plan legs.",
		9: "Copy source subset tags onto matching destination legs.\nIf Clear Cen-Subsets is on, source tags replace existing tags.",
		10: "Remove existing tags from matched destination legs before copying.\nWith Import Cen-Subsets off, those legs lose all their tags.",
		11: "Fit the selected sketch’s artwork to matching legs in the sketch being edited.\nCheck both Cen-Subsets switches first. Repeating can duplicate artwork.",
		12: "Edit the detail sketch and single-click the master.\nSelect detail legs where the master survey continues beyond the detail.",
		13: "Show proposed station-to-wall ties in pink across this sketch.\nNo paths change. Moving the view clears the preview.",
		14: "Recalculate ties for the whole sketch and split walls where needed.\nPreview first. One Undo removes the entire batch.",
	}
	var popup := get_popup()
	for id in tips:
		popup.set_item_tooltip(popup.get_item_index(id), tips[id])
	var files := %File.get_popup() as PopupMenu
	files.set_item_tooltip(files.get_item_index(3), "Create a new sketch from a Survex .svx file using cavern.")
	files.set_item_tooltip(files.get_item_index(6), "Open one Therion drawing (.th2) or a project (.th).\nEach plan scrap opens as a separate unsaved sketch.")
