extends VBoxContainer

const Scan = preload("../editing/scan.gd")
const SaveInfo = preload("../xml/save_info.gd")
const Writer = preload("../xml/writer.gd")
const Areas = preload("../geometry/areas.gd")
const AreaFill = preload("../rendering/area_fill.gd")
const Reader = preload("../xml/reader.gd")
const Elevation = preload("../geometry/elevation.gd")
const Sketch = preload("../document/sketch.gd")
const Topology = preload("../editing/topology.gd")
const Draft = preload("../editing/path_draft.gd")
const STYLES := ["centreline", "wall", "estwall", "pitchbound", "ceilingbound", "detail", "invisible", "connective", "filled"]
# The extra picker entries are editor choices only. A sketch still has nine line styles.
const _CONNECTIVE := 7
const _TEXT := 9
const _SYMBOLS := 10
const _SIGNALS := ["rock", "hole", "verysteep", "dropdown", "zsetrelative", "frame", "elev"]
const _FIRST_SIGNAL := 11
@onready var _shortcuts := [%Wall, %EstWall, %PitchBound, %CeilingBound, %Detail, %Invisible, %Connective, %Filled]
var _areas := []
var _selected_area := -1
var _area_colour := 2
var _colours := preload("plan_colours.gd").new()
var _detail_view := Rect2()
var _stripe_view := Rect2()
var _editor_meshes := {}
var _tints: Image
var _draft: Draft
var _stroke_number := 0
var _draw_style := -1
var _draw_splined := false
var _refine_delay := 0.0
var _last_curve_error := 0.0
var _split_hit := {}
var _groups := []
var _group_index := 0
var _guide := -1
const History = preload("../editing/lamport_peer.gd")
var _history: History
var _panels_pending := false
var _plan_pending := false

class _PlanBudget extends "../spatial/build_budget.gd":
	var _progress := 0

var _plan_build: _PlanBudget
var _appearance_pending := false
var _source_file := ""
var _current_file := ""
var _open_generation := 0
var _title := ""
var document: Sketch
var _selected: Array[int] = []
var _last_path := -1
var _last_toggle := -1
var _mask: Image
var _selection_texture: ImageTexture
@onready var _display: PopupMenu = %Display.get_popup()
@onready var world := %SketchViewport/SketchWorld
@onready var camera := %SketchViewport/Camera3D
@onready var dialog: FileDialog = %OpenFile

@onready var _fill: ShaderMaterial = world.get_node("AreaFill").material_override

# Embedded subviewports can retain popup focus independently.
func _close_menus(opening: MenuButton = null) -> void:
	for button in $Menus.get_children():
		if button is MenuButton and button != opening and button.get_popup().visible:
			button.get_popup().hide()

# Godot dismisses embedded menus on outside left clicks. Other buttons
# reach the popup in its own coordinates, even over the drawing.
func _dismiss_menu(event: InputEvent, popup: PopupMenu) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index not in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
		return
	if Rect2(Vector2.ZERO, popup.size).has_point(event.position):
		return
	while popup.get_parent() is PopupMenu:
		popup = popup.get_parent()
	popup.hide()

# The embedded popup can take the opening left release. Godot then
# delivers subsequent drags to the opener even when the plan is hovered.
func _release_menu_button(opener: Control) -> void:
	if not is_inside_tree() or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.position = opener.get_global_rect().get_center()
	release.global_position = release.position
	get_viewport().push_input(release, true)

# A transient exclusive dialog locks its nearest Window. Inside a tablet
# that would block the very host that forwards events to this SubViewport.
var _embedded_modal: AcceptDialog

func _setup_dialogs() -> void:
	set_process_input(false)
	var viewport := get_viewport()
	var home := OS.get_environment("USERPROFILE" if OS.get_name() == "Windows" else "HOME")
	for popup: AcceptDialog in find_children("*", "AcceptDialog", true, false):
		# Leave nested dialogs (such as overwrite confirmation) to their owner.
		if popup.get_parent().get_viewport() != viewport:
			continue
		# Paper styles editor controls, but not the dark window and file list.
		popup.theme = ThemeDB.get_default_theme()
		if popup is FileDialog and popup.access == FileDialog.ACCESS_FILESYSTEM:
			if home.is_absolute_path() and DirAccess.dir_exists_absolute(home):
				popup.current_dir = home
		if viewport is SubViewport and viewport.gui_embed_subwindows:
			popup.exclusive = false
			popup.visibility_changed.connect(_modal_changed.bind(popup))

func _modal_changed(popup: AcceptDialog) -> void:
	if popup.visible:
		_embedded_modal = popup
	elif _embedded_modal == popup:
		_embedded_modal = null
	set_process_input(_embedded_modal != null)

func _input(event: InputEvent) -> void:
	# Godot routes events inside subwindows first. Swallow outside clicks
	# before they can start a path, and keep Escape routed to the dialog.
	if _embedded_modal:
		get_viewport().set_input_as_handled()
		if event is InputEventMouseButton and event.pressed:
			_embedded_modal.grab_focus()

func _ready() -> void:
	_setup_dialogs()
	visibility_changed.connect(func():
		%Coordinates._pixel = Vector2.INF
		if _plan_pending and is_visible_in_tree():
			_cancel_plan()
			var state: Dictionary = %sketches._editing.get_metadata(0)
			if _history._batch._subsets_changed:
				_restore_subsets(state)
			_clear_panel_changes()
			_open_layout(state)
			_list_images()
			_edit_status()
			_update_title()
		elif _panels_pending and is_visible_in_tree():
			%Downsketch._clear()
			_present_history({})
			_update_title()
		if _appearance_pending and is_visible_in_tree():
			_apply_appearance(%sketches._editing.get_metadata(0)))
	for button in $Menus.get_children():
		if button is MenuButton:
			button.about_to_popup.connect(_close_menus.bind(button))
	%TabsOnly.toggled.connect(func(expanded: bool):
		$Workspace/SidePanel/SketchLineStyle.visible = not expanded
		%TabsOnly.text = "Tools" if expanded else "Tabs")
	%Panels.set_tab_title(%TransferMonitor.get_index(), "monitor")
	%TransferMonitor._editor = self
	%Subsets.multi_selected.connect(func(_item, _column, _selected_now): _subset_selection())
	%Membership.item_selected.connect(func(i):
		%subs._jump(i)
		_subset_selection())
	%SubsetStyle.item_selected.connect(_change_subset_style)
	%AddSubset.pressed.connect(_change_membership.bind(true))
	%RemoveSubset.pressed.connect(_change_membership.bind(false))
	%ClearSubset.pressed.connect(_clear_subset_selection)
	%Transitive.toggled.connect(func(_on): _subset_selection())
	%InverseSubset.toggled.connect(func(_on): _subset_selection())
	var hints: String = $Footer/Hints.text
	%Panels.tab_changed.connect(func(tab):
		if tab == %img.get_index():
			$Footer/Hints.text = "Right  path      Shift-right  area or scan outside areas      Esc  clear    "
			_list_images()
		else:
			$Footer/Hints.text = hints
		%img._highlight())
	%ShowBackground.toggled.connect(func(enabled):
		_detail_preview(false)
		_display.set_item_checked(7, enabled)
		%img._visibility())
	%AddImage.pressed.connect(_browse_image)
	%OpenScan.file_selected.connect(_add_image)
	%ShiftGround.pressed.connect(_shift_ground)
	%SelectImage.pressed.connect(_frame_transfer.bind(true, true))
	%AreaPanel.get_node("FrameCommands/Max").pressed.connect(_centre_image.bind(true))
	%AreaPanel.get_node("FrameCommands/Centr").pressed.connect(_centre_image.bind(false))
	%Colour.item_selected.connect(func(index): _set_area_colour(%Colour.get_item_id(index)))
	%DetailRender.pressed.connect(_detail_preview.bind(true))
	_prepare_height_ramp()
	%DrawingPreview.material_override = world.get_node("Paths").material_override
	%Delete.pressed.connect(_delete_selected)
	%AreaPanel.get_node("FrameCommands/Copy").pressed.connect(_frame_transfer.bind(true))
	%AreaPanel.get_node("FrameCommands/Paste").pressed.connect(_frame_transfer.bind(false))
	%RelativeValue.focus_exited.connect(_commit_relative)
	%RelativeValue.text_submitted.connect(_commit_relative.unbind(1))
	%SymbolPanel.get_node("Commands/Clear").pressed.connect(_change_symbols.bind(""))
	%SymbolPanel.get_node("Directory").dir_selected.connect(_symbol_library)
	%SymbolPanel._group.item_selected.connect(_symbol_group)
	%SymbolPanel._library(%PlanSymbols, ProjectSettings.globalize_path("res://").path_join("../tunnelx/symbols").simplify_path())
	_rebuild_palette()
	var panel := %WriteTextDialog
	panel._text.text_changed.connect(func():
		if panel.visible and panel._at_boundary():
			_commit_label())
	panel._text.focus_exited.connect(_commit_label)
	panel.get_node("Fields/Options/Clear").pressed.connect(_cancel_annotation.bind(_TEXT))
	%SymbolPanel.get_node("Commands/Cancel").pressed.connect(_cancel_annotation.bind(_SYMBOLS))
	%AreaPanel.get_node("Cancel").pressed.connect(_change_style.bind(_CONNECTIVE))
	for button in panel._grid.get_children():
		button.pressed.connect(_label_option)
	for field in [panel._x, panel._y]:
		field.value_changed.connect(_label_option.unbind(1))
	for flag in [panel._box, panel._arrow]:
		flag.toggled.connect(_label_option.unbind(1))
	panel._style.item_selected.connect(_label_option.unbind(1))
	var types: PopupMenu = %ConnectiveTypes.get_popup()
	for i in [_CONNECTIVE] + range(_TEXT, %LineStyle.item_count):
		if i in [_TEXT, _FIRST_SIGNAL, _FIRST_SIGNAL + 3, _FIRST_SIGNAL + 5]:
			types.add_separator("", 100 + i)
		types.add_item(%LineStyle.get_item_text(i), i)
	types.id_pressed.connect(_change_style)
	%Conversions.get_node("WriteText").pressed.connect(_write_text_button)
	%Conversions.get_node("AddSymbols").pressed.connect(_change_style.bind(_SYMBOLS))
	%Conversions.get_node("AreaSignal").pressed.connect(_signal_choices.bind(_CONNECTIVE))
	for i in _SIGNALS.size():
		%SignalChoices.get_node("Options").get_child(i).pressed.connect(_change_style.bind(_FIRST_SIGNAL + i))
	%SignalChoices.get_node("Options/Clear").pressed.connect(_change_style.bind(_CONNECTIVE))
	_setup_files()
	%RecentFiles._setup()
	for popup: PopupMenu in find_children("*", "PopupMenu", true, false):
		var parent := popup.get_parent()
		if parent is MenuButton or parent is OptionButton or parent is Tree or parent is PopupMenu:
			popup.window_input.connect(_dismiss_menu.bind(popup))
		if parent is MenuButton or parent is OptionButton or parent is Tree:
			popup.popup_hide.connect(_release_menu_button.bind(parent))
	%Open.pressed.connect(_browse)
	%File.get_popup().id_pressed.connect(func(id):
		if id == 0:
			_browse()
		elif id == 3:
			%OpenSurvex.popup_centered_ratio(0.75)
		elif id == 6:
			%OpenTherion.popup_centered_ratio(0.75)
		elif id == 1:
			_request_file("")
		elif id == 5:
			_save_current()
		elif id == 2:
			_save_as()
		elif id == 12:
			_detail_preview(false)
			%Panels.current_tab = %print.get_index()
			%print._preview())
	%SaveFile.file_selected.connect(_save_copy)
	%Back.pressed.connect(_back)
	%BackAlt.pressed.connect(_redo)
	$Menus.visibility_changed.connect(func():
		%ClickTools.visible = $Menus.visible and %View.get_popup().is_item_checked(2))
	%View.get_popup().id_pressed.connect(func(id):
		if id == 4:
			%View.get_popup().toggle_item_checked(2)
			%ClickTools.visible = %View.get_popup().is_item_checked(2)
			return
		if id not in [0, 1]:
			return
		_detail_preview(false)
		_end_stripes()
		_fit() if id == 0 else camera.plan())
	%Reflect.pressed.connect(_reflect)
	%Fuse.pressed.connect(_fuse)
	%Component.pressed.connect(_component)
	%Action.get_popup().id_pressed.connect(_action)
	%Update.get_popup().id_pressed.connect(func(id):
		if id in [0, 1]:
			_verify(id == 0, id == 1, _action_name())
		elif id == 5:
			%Update.get_popup().toggle_item_checked(5)
		elif id in [2, 4]:
			_update_symbols(id == 4)
		elif id == 3:
			_detail_preview(true))
	%Symbols.pressed.connect(_update_symbols)
	%Thicker.pressed.connect(_stroke.bind(1))
	%Thinner.pressed.connect(_stroke.bind(-1))
	for button in %DisplayIcons.get_children():
		button.pressed.connect(_display.id_pressed.emit.bind(button.get_meta("display_id")))
	_display.menu_changed.connect(_sync_display_buttons)
	_sync_display_buttons()
	_display.about_to_popup.connect(func():
		_display.set_item_disabled(_display.get_item_index(14), not $Collaboration._can_share_display()))
	_display.id_pressed.connect(func(id):
		if id == 14:
			$Collaboration._share_display()
			return
		_detail_preview(false)
		var index := _display.get_item_index(id)
		if id == 15:
			_display.toggle_item_checked(index)
			world.get_node("Paths").material_override.set_shader_parameter("pitch_whiskers", _display.is_item_checked(index))
			return
		if id == 11:
			_display.toggle_item_checked(index)
			%PlanStations.visible = _display.is_item_checked(index)
			if %PlanStations.visible and document:
				_collect_visible_nodes()
			else:
				%PlanStations._clear()
			%PlanNodes.queue_redraw()
			return
		if id == 10:
			_display.toggle_item_checked(index)
			_set_curve_tolerance(0.0 if _display.is_item_checked(index) else Sketch.OnePath._FLATNESS)
			return
		if id == 7:
			%ShowBackground.button_pressed = not %ShowBackground.button_pressed
			return
		if id == 6:
			_stripe_areas()
			return
		if id == 5:
			_show_areas(not world.get_node("AreaFill").visible)
			return
		if id == 4:
			_set_not_dotted(not _display.is_item_checked(4))
			return
		if id in [0, 1, 3]:
			_display.toggle_item_checked(index)
			_sync_layers())
	_sync_layers()
	_set_not_dotted(false)
	%LineStyle.item_selected.connect(_change_style)
	%Spline.toggled.connect(_toggle_spline)
	for i in _shortcuts.size():
		_shortcuts[i].pressed.connect(_change_style.bind(i + 1))
	%Plan.get_parent().gui_input.connect(_inspect)
	dialog.file_selected.connect(_request_file)
	%OpenSurvex.file_selected.connect(_request_file)
	%OpenTherion.file_selected.connect(_request_file)
	if $SketchLink.enabled:
		camera.plan() # An empty session has no sketch to frame before the first wheel or pan.
		$SketchLink._start_local()
	else:
		_startup()

func _startup() -> void:
	_new_sketch()

func _setup_files() -> void:
	var roots := {
		"https://expo.survex.com/repositories/drawings/.git/plain/": "Expo drawings",
		"https://expo.survex.com/repositories/loser/.git/plain/": "Expo Survex",
		"https://expo.survex.com/expofiles/surveyscans/": "Expo survey scans",
		"https://cave-registry.org.uk/svn/NorthernEngland/NC3-ThreeCounties/MarbleStepsAndLeckFell/tunneldata/": "Cave Registry · Leck Fell",
	}
	var local := OS.get_environment("HOME").path_join("data/cuccexpo")
	for folder in ["drawings", "loser", "surveyscans"]:
		var path := local.path_join(folder)
		if DirAccess.dir_exists_absolute(path):
			roots[path] = "Local " + folder
	%files._setup(%TunnelXFilesystem, roots)
	%files.get_node("%Open").pressed.connect(_open_entry)

func _open_entry() -> void:
	var row: TreeItem = %files.get_node("%Entries").get_selected()
	if not row:
		return
	var entry: Dictionary = row.get_metadata(0)
	if entry.is_directory:
		return
	var ext: String = entry.name.get_extension().to_lower()
	if ext == "xml" or (ext in ["svx", "th", "th2"] and not _web(entry.path)):
		_request_file(entry.path)
	elif ext in ["png", "jpg", "jpeg", "webp", "bmp"]:
		%files._preview(entry.path)
	elif ext == "svx":
		%Status.text = "Remote Survex includes are not supported yet. Use Download for this file."
	else:
		%Status.text = "Use Download to cache this file."

func _sync_display_buttons() -> void:
	for button in %DisplayIcons.get_children():
		var id: int = button.get_meta("display_id")
		var index := _display.get_item_index(id)
		button.disabled = _display.is_item_disabled(index)
		if button.toggle_mode:
			button.set_pressed_no_signal(_display.is_item_checked(index) != (id == 10))

func _set_not_dotted(enabled: bool) -> void:
	_detail_preview(false)
	_display.set_item_checked(4, enabled)
	world.get_node("Paths").material_override.set_shader_parameter("not_dotted", enabled and not world._detail)

static func _web(path: String) -> bool:
	return path.begins_with("https://") or path.begins_with("http://")

func _request_file(filename: String) -> void:
	_commit_subtype()
	if filename.is_empty():
		_new_sketch()
		return
	var row: TreeItem = %sketches._find_file(filename)
	if row:
		_switch_sketch(row)
	else:
		_load_file(filename)

func _new_sketch() -> void:
	_start_document(Sketch.new(), %sketches._untitled())
	camera.plan()
	camera.frame(AABB(Vector3(-10, 0, -10), Vector3(20, 0, 20)))
	_change_style(5)
	%Status.text = "Left click to draw   ·   Shift-click to finish"

func _browse() -> void:
	dialog.popup_centered_ratio(0.75)

func _save_current() -> void:
	# _current_file follows Save As. A remote drawing's cached XML is
	# never a save destination, and an imported survey needs its own XML.
	if _web(_current_file) or _current_file.get_extension().to_lower() != "xml":
		_save_as()
		return
	_save_copy(_current_file, true)

func _can_save() -> bool:
	if not %sketches._editing:
		return false
	if not document or document.paths.is_empty() or _draft:
		%Status.text = "Finish or cancel the current path before saving." if _draft else "Draw a path before saving."
		return false
	return true

func _save_as() -> void:
	if not _can_save():
		return
	if _web(_current_file):
		%SaveFile.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	elif _current_file:
		%SaveFile.current_dir = ProjectSettings.globalize_path(_current_file).get_base_dir()
	%SaveFile.current_file = _title.get_basename() + "-copy.xml"
	if not _current_file and _title.ends_with("-sketch.xml"):
		%SaveFile.current_file = _title
	%SaveFile.popup_centered_ratio(0.75)

func _save_copy(filename: String, in_place := false) -> void:
	if not _can_save():
		return
	_commit_subtype()
	if filename.get_extension().to_lower() != "xml":
		filename += ".xml"
	filename = ProjectSettings.globalize_path(filename).simplify_path()
	if not in_place and _source_file and not _web(_source_file):
		var folder := DirAccess.open(filename.get_base_dir())
		if filename == _source_file or (folder and folder.is_equivalent(filename, _source_file)):
			%Status.text = "Choose another filename to keep the original drawing."
			return
	var other: TreeItem = %sketches._find_file(filename)
	if other and other != %sketches._editing:
		%Status.text = "That filename belongs to another open sketch."
		return
	var error := _write_copy(filename)
	if error != OK:
		%Status.text = "Could not save %s (%s)" % [filename, error_string(error)]
		return
	_title = filename.get_file()
	_remember(filename)
	dialog.current_path = filename
	%Status.text = "Saved " + filename

# Stage only the affected path. A failed write must not discard a redo
# branch, dirty the sketch, or announce a successful save.
func _write_copy(filename: String) -> Error:
	var id := SaveInfo._find(document)
	var scratch := Sketch.new()
	var p := SaveInfo._new_path(scratch, document) if id < 0 else Topology._copy(scratch, document.paths[id])
	p._label = SaveInfo._stamp(document, p)
	var paths := document.paths.duplicate()
	if id < 0:
		paths.append(p)
	else:
		paths[id] = p
	var error := Writer._save(document, filename, paths)
	if error != OK:
		return error
	if id < 0:
		id = document.paths.size()
		var edit := Topology.new()
		edit._added.append(Topology._copy(document, p))
		edit._node(p.start, p.points[0])
		edit._node(p.finish, p.points[1])
		edit._result.assign(_selected)
		_commit_topology("Add save information", edit)
	else:
		_edit_label(id, p._label)
	_history._unsaved.clear()
	var receipt := p._label.duplicate()
	receipt.text += SaveInfo._receipt(filename)
	_edit_label(id, receipt)
	# Keep the receipt undoable without counting it as an unsaved drawing edit.
	_history._saved_receipt = _history._log.back().id if _history._unsaved else 0
	_history._unsaved.erase(_history._saved_receipt)
	return OK

func _load_file(filename: String) -> void:
	if filename.get_extension().to_lower() in ["th", "th2"] and not _web(filename):
		_open_generation += 1
		%Import._open_project(filename)
		return
	if filename.get_extension().to_lower() == "svx":
		%Import._open_survey(filename)
		return
	var start := Time.get_ticks_msec()
	# Ignore a late HTTP response after a different sketch was chosen.
	_open_generation += 1
	var ticket := _open_generation
	var remote := _web(filename)
	if remote:
		%Status.text = "Loading " + filename.get_file() + "…"
	var result: Dictionary = await %TunnelXFilesystem.fetch(filename)
	if ticket != _open_generation:
		return
	if result.error != OK:
		if not document:
			_new_sketch()
		%Status.text = result.message + " · " + filename.get_file()
		return
	var reader := Reader.new()
	var sketch := reader.read(result.path)
	if not sketch:
		if not document:
			_new_sketch()
		%Status.text = reader.error
		push_warning(reader.error)
		return
	_start_document(sketch, filename.get_file())
	camera.plan()
	var survey := world.get_node("Centreline") as MeshInstance3D
	if survey.mesh and maxf(survey.get_aabb().size.x, survey.get_aabb().size.z) > 1.0:
		camera.frame(survey.get_aabb())
	else:
		_fit()
	_source_file = filename if remote else ProjectSettings.globalize_path(filename).simplify_path()
	%img._directory = _source_file.get_base_dir()
	_list_images()
	if not remote:
		dialog.current_path = filename
	%Status.text = "%s paths    ·    %s nodes    ·    %s surveyed    ·    %s without height" % [
		document.paths.size(), document.positions.size(), document.surveyed.size(),
		document.positions.size() - document.heights.size()]
	print(filename, "   ", %Status.text, "   ", Time.get_ticks_msec() - start, " ms   ", world.bounds)
	_remember(filename)
	$Collaboration._opened(filename)

func _remember(filename: String) -> void:
	_current_file = filename
	%RecentFiles._remember(filename)
	_update_title()

func _start_document(sketch: Sketch, title: String) -> void:
	var row: TreeItem = %sketches._add(sketch, title)
	_switch_sketch(row)

func _store_sketch(state: Dictionary) -> void:
	_commit_subtype()
	_detail_preview(false)
	state.source = _source_file
	state.thin_z = %Z._enabled
	state.z_limits = %Z._limits
	state.z_step = %Z/Fields/Step.value
	state.focus = camera.focus
	state.size = camera.size
	state.extent = camera.extent
	state.yaw = camera.yaw
	state.tilt = camera.tilt
	state.draft = _draft
	state.joined = _draft != null and document.positions.has(_draft._start)
	state.line = _draw_style
	state.draw_splined = _draw_splined
	state.flatness = world._tolerance
	state.directory = %img._directory
	state.scan = %img._active
	state.subsets = %subs._direct.duplicate()
	if _plan_pending:
		return # The installed meshes and symbol placements belong to another sketch.
	state.colour = _area_colour
	state.colours = _colours
	state.fills = world.get_node("AreaFill").visible
	# Retain explicitly generated symbol placements without running layout again.
	var symbols := %PlanSymbols
	state.layout = {}
	if symbols._laid_out:
		state.layout = {"items": symbols._items.duplicate(), "bounds": symbols._bounds.duplicate(),
			"trimmed": symbols._trimmed.duplicate(), "counts": symbols._laid_out.duplicate(),
			"dependencies": symbols._dependencies.duplicate()}

# Keep document as the coordinate reference for panning and aligned underlays.
# The editing row alone authorises input and owns the coloured plan.
func _stop_editing() -> void:
	var row: TreeItem = %sketches._editing
	if not row:
		return
	var state: Dictionary = row.get_metadata(0)
	_cancel_plan()
	_open_generation += 1
	_close_menus()
	_keep_input(state)
	_store_sketch(state)
	if document.geometry_committed.is_connected(_settled):
		document.geometry_committed.disconnect(_settled)
	_plan_pending = false
	_panels_pending = false
	_appearance_pending = false
	_draft = null
	_selected.clear()
	_selected_area = -1
	_reset_groups()
	_cancel_split()
	%PlanNodes._reset()
	%Coordinates._reset()
	%Coordinates.text = ""
	%Downsketch._clear()
	%sketches._mark(null)
	$Collaboration._activate({})
	_edit_controls(false)
	%Title.text = "Viewing only"
	%Status.text = "Viewing only. Select a shown sketch and press Edit."
	%Panels.current_tab = %sketches.get_index()

func _unfinished_input() -> String:
	var panel := %WriteTextDialog
	var text := ""
	if panel.visible and (panel._pending or panel._previous != panel._text.text):
		text = "Label #%d: %s" % [panel._path._path_id, panel._text.text]
	if %AreaPanel.visible:
		var path: Sketch.OnePath = %AreaPanel._path
		var old := str(path._z_relative) if path._area_signal == "zsetrelative" else path._frame_xml
		var value: String = %RelativeValue.text if path._area_signal == "zsetrelative" else %SignalText.text
		if old != value:
			text = "Area signal #%d: %s" % [path._path_id, value]
	return text

func _keep_input(state: Dictionary) -> void:
	var text := _unfinished_input()
	if text:
		state.recovery = state.get("recovery", "") + text + "\n"
	%WriteTextDialog.hide()
	%AreaPanel.hide()
	%SymbolPanel.hide()

func _edit_controls(enabled: bool) -> void:
	$Workspace/SidePanel/SketchLineStyle.visible = enabled and not %TabsOnly.button_pressed
	%TabsOnly.visible = enabled
	for menu in [%Action, %Import]:
		menu.disabled = not enabled
	for id in [3, 4, 5, 6, 7, 11]:
		_display.set_item_disabled(_display.get_item_index(id), not enabled)
	%File.get_popup().set_item_disabled(%File.get_popup().get_item_index(12), not enabled)
	for index in [3, 4]:
		%File.get_popup().set_item_disabled(index, not enabled)
	for index in [0, 1, 2, 3, 4]:
		%Update.get_popup().set_item_disabled(index, not enabled)
	for index in [0, 1, 2, 3, %Z.get_index()]:
		%Panels.set_tab_disabled(index, not enabled)
	for item in [world, %PlanNodes, %PlanLabels, %DrawingPreview, %RemoteCursors]:
		item.visible = enabled
	if not enabled:
		%img._reset("")
		%ZRange.hide()
		%AreaKey.hide()
		_update_history_buttons()

func _switch_sketch(row: TreeItem) -> void:
	if not row or not row.is_checked(2):
		%Status.text = "Check Show before editing."
		return
	if not %sketches._editing:
		_edit_controls(true)
		if row.get_metadata(0).doc == document and row.get_metadata(0).has("focus"):
			var state: Dictionary = row.get_metadata(0)
			state.focus = camera.focus
			state.size = camera.size
			state.yaw = camera.yaw
			state.tilt = camera.tilt
	_open_generation += 1
	if row == %sketches._editing:
		row.select(0)
		return
	_cancel_plan()
	if %TransferMonitor.visible:
		%Panels.current_tab = %sketches.get_index()
	if %sketches._editing:
		_store_sketch(%sketches._editing.get_metadata(0))
		# Returning to this sketch builds its panels from the current document.
		if _panels_pending:
			%sketches._update(_title, _current_file, not _history._unsaved.is_empty())
			_clear_panel_changes()
	%sketches._mark(row)
	var state: Dictionary = row.get_metadata(0)
	var returning := state.has("focus")
	%AreaPanel.hide()
	%WriteTextDialog.hide()
	%SymbolPanel.hide()
	%AreaPanel._copied = ""
	%img._reset(state.get("directory", ""))
	%img._state = state
	%img._active = state.get("scan")
	_selected.clear()
	if document and document.geometry_committed.is_connected(_settled):
		document.geometry_committed.disconnect(_settled)
	document = state.doc
	%Z._restore(state)
	_title = state.title
	_current_file = state.file
	_source_file = state.get("source", "")
	if not state.has("history"):
		Elevation.derive(document)
		if not document._areas_ready:
			Areas._derive(document)
		state.history = History.new(document)
	_history = state.history
	_clear_panel_changes()
	$Collaboration._activate(state)
	_update_title()
	%Coordinates._pixel = Vector2.INF
	_draft = state.get("draft")
	var detached := false
	if _draft and state.get("joined", false):
		if document.positions.has(_draft._start):
			_draft._points[0] = document.positions[_draft._start]
		else:
			_draft._start = document._reserve_nodes(1)
			detached = true
	if _draft:
		_stroke_number += 1
	world._tolerance = state.get("flatness", Sketch.OnePath._FLATNESS)
	if _display.is_item_checked(_display.get_item_index(10)):
		world._tolerance = 0.0
	elif world._tolerance == 0.0:
		world._tolerance = Sketch.OnePath._FLATNESS
	_refine_delay = 0.0
	if returning:
		camera.focus = state.focus
		camera.size = state.size
		camera.extent = state.extent
		camera.yaw = state.yaw
		camera.tilt = state.tilt
		camera._update_pose()
	_select_style(state.get("line", %LineStyle.selected))
	_draw_splined = state.get("draw_splined", _style_spline(_draw_style))
	_restore_subsets(state)
	_plan_pending = state.has("collaboration") and not is_visible_in_tree()
	if _plan_pending:
		_areas = document._areas
	else:
		_open_layout(state)
	if not returning and _source_file.get_extension().to_lower() in ["th", "th2"]:
		camera.plan()
		_fit()
	if returning:
		if _current_file:
			_remember(_current_file)
		_edit_status()
	if detached:
		%Status.text = "The draft start node was deleted. Resuming with an unjoined start."

func _cancel_plan() -> void:
	if _plan_build:
		_plan_build._cancel()
		_plan_build = null

# Hosts may prepare a deferred first display while the editor remains hidden.
# Keep the existing synchronous show path available even halfway through.
func prepare_plan_progressive() -> bool:
	if not is_inside_tree() or is_visible_in_tree() or _plan_build or not document:
		return false
	if not _plan_pending:
		return true
	var state: Dictionary = %sketches._editing.get_metadata(0)
	var budget := _PlanBudget.new(get_tree(), [state.source_node])
	_plan_build = budget
	# The inner plan viewport can still draw while its outer Control is hidden.
	while not budget._cancelled:
		%PlanLabels.hide()
		budget._dirty = false
		budget._progress = 0
		if _history._batch._subsets_changed or _appearance_pending:
			_restore_subsets(state)
		await _restore_layout(state, budget)
		if budget._cancelled:
			break
		if budget._dirty:
			await budget._next_frame()
			continue
		_clear_panel_changes()
		_finish_layout(state)
		_list_images()
		_edit_status()
		_update_title()
		_plan_build = null
		return true
	if _plan_build == budget:
		_plan_build = null
	return false

func _open_layout(state: Dictionary) -> void:
	_restore_layout(state)
	_finish_layout(state)

func _finish_layout(state: Dictionary) -> void:
	%PlanLabels.show()
	_plan_pending = false
	document.geometry_committed.connect(_settled)
	if state.get("fit_on_show") == [camera.focus, camera.size]:
		_fit()
	state.erase("fit_on_show")
	if _draft:
		if not document.positions.has(_draft._start):
			%PlanNodes._preview_start(_draft._start, _draft._points[0])
		%PlanNodes._endpoints = {_draft._start: Color("ff80ff")}
	if document.paths.size() and not world.get_node("Paths").get_child_count() and not world.get_node("Centreline").mesh:
		_show_layer(1)

func _restore_subsets(state: Dictionary) -> void:
	_appearance_pending = false
	var styles = %PlanSymbols._styles
	if state.get("style", "") in styles._choices and styles._active != state.style:
		styles._active = state.style
		%SymbolPanel._group.select(styles._choices.find(state.style))
		_rebuild_palette()
	%subs._setup(document, styles)
	if state.get("subsets") or state.get("mapping"):
		%subs._direct = state.get("subsets", PackedStringArray()).duplicate()
		%subs._mapping = state.mapping.duplicate()
		styles._mapping = %subs._mapping
		%subs._build(document)
		%subs._read_selection(%Transitive.button_pressed, %InverseSubset.button_pressed)
	%PlanLabels._styles = styles
	%PlanLabels._outside.clear()
	world._styles = styles
	%WriteTextDialog._styles = styles

func _restore_layout(state: Dictionary, budget = null) -> void:
	_areas = document._areas
	_area_colour = state.get("colour", 2)
	_colours = state.colours if state.has("colours") else preload("plan_colours.gd").new()
	_end_stripes()
	world._layers.clear()
	_fill.set_shader_parameter("colour_mode", _area_colour)
	%Colour.select(%Colour.get_item_index(_area_colour))
	await world._open_plan(document, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	var fills = await AreaFill._prepare_plan(_areas, document.paths, world._tolerance, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	if budget:
		await fills._finish(budget)
		if budget._dirty or budget._cancelled:
			return
	if budget:
		budget._progress = 58
	await %PlanLabels._load_labels(document, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	if budget:
		budget._progress = 64
	await %PlanSymbols._load_symbols(document, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	_annotation_indices.clear()
	for path in document.paths:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		if path._label or path._symbols:
			_annotation_indices[path._path_id] = path._index
	if budget:
		budget._progress = 70
	await %PlanNodes._load_nodes(document.positions, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	if not budget:
		fills._finish()
	_refresh_document()
	if budget:
		%PlanLabels.show()
		budget._progress = 83
		if not await budget._next_frame():
			return
	await _sync_layers(budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	if budget:
		budget._progress = 89
	await _refresh_fills(false, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	_show_areas(state.get("fills", true))
	if _colours._cuts:
		_publish_selection()
	if state.get("layout"):
		var symbols := %PlanSymbols
		symbols._items = state.layout.items
		symbols._bounds = state.layout.bounds
		symbols._trimmed = state.layout.trimmed
		symbols._laid_out = state.layout.counts
		symbols._dependencies = state.layout.dependencies
		_reclip_symbols()

func _refresh_document(tail_path: Sketch.OnePath = null) -> void:
	_detail_preview(false)
	_repair_geometry()
	if not tail_path:
		_refresh_images()
	_refresh_plan()

func _refresh_images() -> void:
	%img._index(document)
	if %Panels.current_tab == 1:
		_list_images()

func _refresh_plan() -> void:
	%Coordinates._reset()
	%Downsketch._clear()
	_refresh_preview()
	var rows := maxi(1, ceili(document.paths.size() / 256.0))
	if not _mask or _mask.get_height() != rows:
		_tints = null
		_mask = Image.create(256, rows, false, Image.FORMAT_RGBA8)
		_selection_texture = ImageTexture.create_from_image(_mask)
		world.get_node("Paths").material_override.set_shader_parameter("selection_mask", _selection_texture)
	_recolour()
	_clear_selection()

# Annotation drawing and picking use current array indices. Re-key only
# cached entries when an insertion or deletion moves their owners.
var _annotation_indices := {}
var _marked_notes := false

func _remap_annotations() -> void:
	var moved := {}
	for id in _annotation_indices:
		var path: Sketch.OnePath = document._paths_by_id.get(id)
		var next := path._index if path else -1
		if next != _annotation_indices[id]:
			moved[_annotation_indices[id]] = next
			_annotation_indices[id] = next
	if not moved:
		return
	%PlanLabels.queue_redraw()
	%PlanSymbols.queue_redraw()
	var symbols := %PlanSymbols
	for cache in [%PlanLabels._items, symbols._items, symbols._missing, symbols._bounds,
			symbols._laid_out, symbols._trimmed]:
		var updates := {}
		for index in moved:
			if cache.has(index):
				if moved[index] >= 0:
					updates[moved[index]] = cache[index]
				cache.erase(index)
		cache.merge(updates, true)

func _settled(ids: PackedInt64Array, removed: PackedInt64Array, _faces: PackedInt64Array, _origin: bool) -> void:
	_detail_preview(false)
	var shifted := false
	for id in ids:
		var path: Sketch.OnePath = document._paths_by_id.get(id)
		if not path or (not world._ends.has(id) and path._index < world._ends.size()):
			shifted = true
			break
	if shifted:
		_remap_annotations()
	var nodes: Dictionary = world._update_plan(ids)
	var dirty: Dictionary = %PlanSymbols._invalidated(nodes, removed)
	for id in ids:
		dirty[id] = true
	for id in dirty:
		var path: Sketch.OnePath = document._paths_by_id.get(id)
		var had := _annotation_indices.erase(id)
		if not path or (not had and not path._label and not path._symbols):
			continue
		if path._label or path._symbols:
			_annotation_indices[id] = path._index
		%PlanLabels._layout(path._index, path, path._label if path.style == "connective" else {})
		%PlanSymbols._layout(path._index, path)
	var markers := %PlanNodes
	markers._repair(document.positions, nodes)
	%PlanStations._repair(nodes)
	for node in nodes:
		markers._visible_ids.erase(node)
		if document._nodes.has(node):
			for index in document._nodes[node]._indices():
				var path := document.paths[index]
				if _visible_path(path) and %subs._matches(path):
					markers._visible_ids[node] = true
					break

func _fit() -> void:
	if not %sketches._editing:
		var bounds := AABB()
		for layer in %Underlays._layers.values():
			if layer.mesh and layer.mesh.get_surface_count():
				var box: AABB = layer.transform * layer.get_aabb()
				bounds = bounds.merge(box) if bounds.size != Vector3.ZERO else box
		if bounds.size != Vector3.ZERO:
			camera.frame(bounds)
		return
	if document and not document.paths.is_empty():
		if _plan_pending:
			# A host may explicitly position the camera before first display.
			%sketches._editing.get_metadata(0).fit_on_show = [camera.focus, camera.size]
			return
		world._frame_bounds()
		camera.frame(world.bounds)

func _unhandled_key_input(event: InputEvent) -> void:
	if $Collaboration.visible or (not %sketches._editing and event.keycode not in [KEY_O, KEY_F, KEY_P]):
		return
	if is_visible_in_tree() and event.pressed and not event.echo:
		if event.ctrl_pressed and event.keycode == KEY_S:
			_save_as() if event.shift_pressed else _save_current()
			return
		if event.ctrl_pressed and event.keycode == KEY_Z:
			_redo() if event.shift_pressed else _back()
			return
		if event.keycode in [KEY_F, KEY_P]:
			_detail_preview(false)
			_end_stripes()
		match event.keycode:
			KEY_O: _browse()
			KEY_F: _fit()
			KEY_P: camera.plan()
			KEY_ESCAPE:
				if not %Downsketch._lines.is_empty():
					%Downsketch._clear()
				elif world._detail:
					_detail_preview(false)
				elif _draft:
					_back()
				else:
					_clear_selection()
			KEY_BACKSPACE: _back()
			KEY_DELETE: _delete_selected()

func _detail_preview(enabled: bool) -> void:
	if not document or (not enabled and not world._detail):
		return
	# Keep the editor meshes ready for the next background redraw. Godot
	# retains the single rendered frame in the Plan viewport until then.
	if enabled:
		%Downsketch._clear()
		_end_stripes()
		if not world._detail:
			world._show_instances(false)
			for layer in ["Paths", "Centreline", "AreaFill"]:
				_editor_meshes[layer] = world.get_node(layer).mesh
		_clear_selection()
		_detail_view = _image_view()
		world._order_layers(_areas, document.paths)
		%Plan.render_target_update_mode = SubViewport.UPDATE_ONCE
	else:
		for layer in _editor_meshes:
			world.get_node(layer).mesh = _editor_meshes[layer]
		_editor_meshes.clear()
		world._show_instances(true)
		world._layers.clear()
		%Plan.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
	world._detail = enabled
	if %subs._cut_preview():
		_refresh_fills()
	var ink: ShaderMaterial = world.get_node("Paths").material_override
	ink.set_shader_parameter("not_dotted", not enabled and _display.is_item_checked(4))
	ink.set_shader_parameter("width_m", 0.0625 if enabled else %PlanNodes._width * 0.1)
	if enabled:
		world._rebuild(document, ["Paths", "Centreline"])
		world.get_node("AreaFill").mesh = AreaFill._mesh(_areas, true, document.paths, world._tolerance)
	world.get_node("Invisible").visible = not enabled
	world.get_node("Connective").visible = _display.is_item_checked(1) and not enabled
	%PlanNodes.visible = _display.is_item_checked(3) and not enabled
	%img._visibility()
	%DrawingPreview.visible = not enabled
	%PlanLabels._detail = enabled
	%PlanStations.visible = not enabled and _display.is_item_checked(_display.get_item_index(11))
	_recolour()
	_publish_selection()
	%PlanLabels.queue_redraw()
	%PlanSymbols.queue_redraw()

func _show_layer(index: int) -> void:
	if not _display.is_item_checked(index):
		_display.set_item_checked(index, true)
		_sync_layers()

func _sync_layers(budget = null) -> void:
	if document and not %sketches._editing:
		return
	_detail_preview(false)
	_reset_groups()
	_cancel_split()
	world.get_node("Centreline").visible = _display.is_item_checked(0)
	world.get_node("Connective").visible = _display.is_item_checked(1)
	world.get_node("Invisible").visible = true
	%PlanNodes.visible = _display.is_item_checked(3)
	if not document:
		return
	%PlanNodes._reset()
	_recolour()
	await _collect_visible_nodes(budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	for id in _selected.duplicate():
		if not _visible_path(document.paths[id]):
			_selected.erase(id)
	_publish_selection()
	_refresh_preview()

func _collect_visible_nodes(budget = null) -> void:
	var ids := {}
	var stations := %PlanStations
	stations._clear()
	for path in document.paths:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		if stations.visible and path.style == "centreline":
			stations._leg(path)
		if _visible_path(path) and %subs._matches(path):
			ids[path.start] = true
			ids[path.finish] = true
	if _draft and not document.positions.has(_draft._start):
		ids[_draft._start] = true
	%PlanNodes._visible_ids = ids
	if stations.visible:
		stations.queue_redraw()

func _visible_path(path: Sketch.OnePath) -> bool:
	match path.style:
		"centreline": return _display.is_item_checked(0)
		"connective": return _display.is_item_checked(1)
		"invisible": return not world._detail
	return true

func _line_style(index: int) -> String:
	return "connective" if index >= _TEXT else STYLES[index]

func _path_type(path: Sketch.OnePath) -> int:
	if path.style != "connective":
		return STYLES.find(path.style)
	if path._symbols:
		return _SYMBOLS
	if path._label.get("style", ""):
		return _TEXT
	var signal_index := _SIGNALS.find(path._area_signal)
	return _FIRST_SIGNAL + signal_index if signal_index >= 0 else _CONNECTIVE

func _select_style(index: int) -> void:
	# The picker describes the selection. Only the base style carries over to drawing.
	var style := _CONNECTIVE if index >= _TEXT else index
	if style != _draw_style:
		_draw_style = style
		_draw_splined = _style_spline(style)
	%LineStyle.select(index if _selected and not _draft else style)
	_refresh_preview()
	for i in _shortcuts.size():
		_shortcuts[i].set_pressed_no_signal(style == i + 1)

func _reclip_symbols() -> void:
	for id in %PlanSymbols._trimmed:
		%PlanSymbols._reclip(id)
	%PlanSymbols.queue_redraw()

func _stroke(delta: int) -> void:
	_detail_preview(false)
	var ink: ShaderMaterial = world.get_node("Paths").material_override
	var width := clampf(%PlanNodes._width * pow(2, delta), 0.01953125, 20.0)
	%PlanNodes._width = width
	%PlanStations.queue_redraw()
	%PlanSymbols._width = width
	_reclip_symbols()
	_fill.set_shader_parameter("stroke_width", width)
	%PlanNodes._rebuild_shapes()
	_refresh_preview()
	%PlanNodes.queue_redraw()
	ink.set_shader_parameter("width_m", 0.0625 if world._detail else width * 0.1)
	%Status.text = "Base stroke   %s m" % str(width * 0.1)

func _prepare_height_ramp() -> void:
	# TunnelX SketchLineStyle.GetColourFromCollam cycles its 200 colours twice.
	var ramp: GradientTexture1D = %AreaKey/Ramp.texture
	var colours := PackedColorArray()
	var offsets := PackedFloat32Array()
	for i in 401:
		var hue := 0.6 * (1.0 - float(i % 200) / 200.0) + 0.06
		colours.append(Color.from_hsv(hue, 1, 1))
		offsets.append(i / 400.0)
	ramp.width = 401
	ramp.gradient.colors = colours
	ramp.gradient.offsets = offsets
	_fill.set_shader_parameter("height_ramp", ramp)

func _set_area_colour(mode: int) -> void:
	_detail_preview(false)
	var was_random := _colours._cuts != null
	_area_colour = mode
	%Colour.select(%Colour.get_item_index(mode))
	if mode == 1 and document:
		_colours._height_range(document, _image_view(), func(path): return _visible_path(path) and %subs._matches(path))
	_fill.set_shader_parameter("colour_mode", mode)
	if %subs._cut_preview():
		_show_areas(true)
	if was_random != %subs._cut_preview():
		_collect_visible_nodes()
	_recolour()
	_refresh_fills()
	_publish_selection()
	_edit_status()

func _process(_delta: float) -> void:
	# Includes viewport resizing and camera changes outside mouse input.
	if _stripe_view.has_area():
		if _image_view() == _stripe_view:
			return # Postpone spline refinement while showing the one-shot mesh.
		_end_stripes()
	if world._detail and _image_view() != _detail_view:
		_detail_preview(false)

	if not %sketches._editing or not document or world._detail or world._tolerance == 0.0 or not is_visible_in_tree():
		return
	# A third of a pixel or a tenth of the base stroke. Only rebuild at
	# discrete scales after zoom settles. Never change the document or Z.
	var error := maxf(camera.size * 10.0 / (3.0 * %Plan.size.y), %PlanNodes._width * 0.1)
	if error != _last_curve_error:
		_last_curve_error = error
		_refine_delay = 0.0
	var tolerance := Sketch.OnePath._FLATNESS
	# Retain the fine mesh on zoom-out until the stroke thickens again.
	if error < tolerance or (world._tolerance < tolerance and %PlanNodes._width * 0.1 < tolerance):
		tolerance *= 0.25
	if tolerance == world._tolerance:
		_refine_delay = 0.0
		return
	_refine_delay += _delta
	if _refine_delay >= 0.15:
		_set_curve_tolerance(tolerance)

# Zero draws the authored segments. Keep the spline flag and history intact.
func _set_curve_tolerance(tolerance: float) -> void:
	_refine_delay = 0.0
	world._tolerance = tolerance
	if not %sketches._editing:
		return
	_cancel_split()
	world._resample()
	_refresh_fills(true)
	_reclip_symbols()
	%Coordinates._reset()

func _recolour() -> void:
	if not _mask:
		return
	if _tints or %subs._included:
		%PlanLabels.queue_redraw()
		%PlanSymbols.queue_redraw()
	_tints = null
	%PlanLabels._outside.clear()
	if %subs._cut_preview() and not world._detail:
		if _colours._cuts and _colours._cuts._ink and _colours._cuts._ink.get_height() == _mask.get_height():
			_tints = _colours._cuts._ink
		return
	if %subs._included.is_empty():
		return
	_tints = Image.create(256, _mask.get_height(), false, Image.FORMAT_RGBA8)
	_tints.fill(Color.BLACK)
	for id in document.paths.size():
		var path := document.paths[id]
		if not %subs._matches(path):
			%PlanLabels._outside[id] = true
			_tints.set_pixel(id % 256, id >> 8, Color(0.4 if world._detail else 0.25, 0.6, 0.6, 0.9))

func _stripe_areas() -> void:
	if _areas.is_empty():
		%Status.text = "No enclosed areas."
		return
	_detail_preview(false)
	_show_areas(true)
	world._show_faces(false)
	world.get_node("AreaFill").mesh = AreaFill._build_fill(_areas, document.paths, world._tolerance, false, true)
	_stripe_view = _image_view()
	_fill.set_shader_parameter("stripes", true)

func _end_stripes() -> void:
	if _fill.get_shader_parameter("stripes"):
		_stripe_view = Rect2()
		_fill.set_shader_parameter("stripes", false)
		world.get_node("AreaFill").mesh = null
		world._show_faces(true)

func _show_areas(enabled: bool) -> void:
	if not enabled:
		_end_stripes()
	_display.set_item_checked(5, enabled)
	world.get_node("AreaFill").visible = enabled
	%AreaKey.visible = enabled and not _colours._cuts and _area_colour == 1 and not _areas.is_empty()
	if not enabled and _selected_area >= 0:
		_clear_selection()

func _refresh_fills(new_only := false, budget = null) -> void:
	var preview: bool = %subs._cut_preview() and not world._detail
	if preview or _colours._cuts:
		new_only = false
		_fill.set_shader_parameter("colour_mode", 0 if preview else _area_colour)
		if not preview:
			_colours._cuts = null
			_recolour()
		elif not _colours._cuts:
			_colours._cuts = _colours.Cuts.new()
	for face in _areas:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		if new_only and face._colour != null:
			continue
		_colours._face(face, document.paths, _area_colour, %subs)
	if preview:
		_colours._cuts._paint(document, _areas, maxi(1, ceili(document.paths.size() / 256.0)))
		_tints = _colours._cuts._ink
	_end_stripes()
	await world._areas_now(_areas, budget)
	if budget and (budget._dirty or budget._cancelled):
		return
	if _areas:
		%AreaKey/Low.text = "%.1f m" % (_colours._low * 0.1)
		%AreaKey/High.text = "%.1f m" % (_colours._high * 0.1)
	_show_areas(world.get_node("AreaFill").visible)

func _action_name() -> String:
	if not _history or not _history._timeline:
		return ""
	var event: Dictionary = _history._timeline.back()
	if event.index >= 0:
		var root: int = _history._log[event.index].root
		if root != event.index:
			return event.action + " " + _history._log[root].action
	return event.action

func _verify(z: bool, areas: bool, action: String) -> void:
	if not document:
		return
	var check := preload("verification.gd").new()
	var summary := check._check(document, z, areas)
	%Status.text = summary
	%Status.tooltip_text = ""
	if check._issues:
		var header := "%s\nEdit version %d · %s\n%s" % [
			_title, _history._timeline.size(), action if action else "Initial state", summary]
		var result := check._save(document, header)
		%Status.text = check._result + " · " + result
		%Status.tooltip_text = header + "\n" + ProjectSettings.globalize_path(result)
		print(%Status.tooltip_text)

func _update_symbols(everywhere := false) -> void:
	_detail_preview(false)
	if not document:
		return
	var view := Rect2()
	if not everywhere:
		var start := _point(Vector2.ZERO)
		view = Rect2(start, _point(%Plan.size) - start).abs()
	%Status.text = %PlanSymbols._update_layout(document, _areas, view)

func _clear_selection() -> void:
	_selected_area = -1
	_reset_groups()
	_cancel_split()
	_selected.clear()
	_last_path = -1
	_last_toggle = -1
	%PlanNodes._reset()
	_publish_selection()

func _sync_spline() -> void:
	var count := 0
	var curved := 0
	for id in _selected:
		var path := document.paths[id]
		if path.style != "centreline":
			count += 1
			if path.splined:
				curved += 1
	%Spline.disabled = not _selected.is_empty() and count == 0
	%Spline.set_pressed_no_signal(_draw_splined if _selected.is_empty() else curved > 0 and curved == count)

func _toggle_spline(enabled: bool) -> void:
	# A completed stroke stays selected. S also sets the next stroke.
	_draw_splined = enabled
	if _selected.is_empty():
		return
	_commit_subtype()
	var view := _begin_edit()
	var layers := {}
	for id in _selected:
		var path := document.paths[id]
		if path.style == "centreline" or path.splined == enabled:
			continue
		document._changed(path)
		document._area_changes[path] = true
		path.splined = enabled
		layers[world._layer(path.style)] = true
	if layers:
		_repair_geometry()
		%Coordinates._reset()
		_commit_edit("Spline", view)

func _publish_selection() -> void:
	var cuts = _colours._cuts
	if cuts and _selected and not world._detail:
		var id := document.paths[_selected.back()]._path_id
		if id != cuts._focus and cuts._open.has(id):
			cuts._focus = id
			_refresh_fills()
			%Status.text = cuts._summary()
	_sync_spline()
	%Coordinates._last = Vector2.INF
	_sync_subtype()
	var can_convert := not _selected.is_empty() and not _draft
	%ConnectiveTypes.disabled = not can_convert
	var types: PopupMenu = %ConnectiveTypes.get_popup()
	for i in [_TEXT, _SYMBOLS]:
		types.set_item_disabled(types.get_item_index(i), _selected.size() != 1)
	for i in range(_TEXT, %LineStyle.item_count):
		%LineStyle.set_item_disabled(i, not can_convert or (i < _FIRST_SIGNAL and _selected.size() != 1))
	if not can_convert:
		%LineStyle.select(_draw_style)
	if %AreaPanel.visible and %img._frames.has(%AreaPanel._path):
		%img._focus_frame(%AreaPanel._path)
	_image_commands()
	%Component.disabled = _selected.is_empty() or _draft != null
	%Reflect.disabled = _draft != null or _selected.size() != 1 or not _groups.is_empty() \
			or document.paths[_selected[0]].style == "centreline" or not _deletable(document.paths[_selected[0]])
	_membership_controls()
	%Action.get_popup().set_item_disabled(4, %Reflect.disabled)
	%Fuse.disabled = %Component.disabled
	%Action.get_popup().set_item_disabled(2, %Fuse.disabled)
	%Action.get_popup().set_item_disabled(3, %Component.disabled)
	%Action.get_popup().set_item_disabled(5, _draft != null or _selected.size() != 1 \
			or document.paths[_selected[0]].style != "pitchbound")
	_update_delete_button()
	var ink: ShaderMaterial = world.get_node("Paths").material_override
	ink.set_shader_parameter("selected_path", _selected.back() if _selected else -1)
	var endpoints := {}
	if _mask:
		if _tints:
			_mask.copy_from(_tints)
		else:
			_mask.fill(Color.BLACK)
		for id in _selected:
			_mask.set_pixel(id % 256, id >> 8, Color.WHITE)
			var path := document.paths[id]
			for node in [path.start, path.finish]:
				if endpoints.has(node):
					endpoints.erase(node)
				else:
					endpoints[node] = Color.MAGENTA
		if _selected_area >= 0:
			var face: Sketch.OneArea = _areas[_selected_area]
			var members := _area_members(face)
			for id in document.paths.size():
				if members.has(document.paths[id]):
					_mask.set_pixel(id % 256, id >> 8, Color.WHITE)
		if world._detail:
			_selection_texture.update(_mask)
			ink.set_shader_parameter("selection_mask", _selection_texture)
		else:
			world._selection(_mask, _selected, _tints != null or _selected_area >= 0)
		%PlanLabels._mask = _mask
	var marked := _selected_area >= 0
	for index in _selected:
		if %PlanLabels._items.has(index) or %PlanSymbols._items.has(index):
			marked = true
			break
	if _marked_notes or marked:
		%PlanLabels.queue_redraw()
		%PlanSymbols.queue_redraw()
	_marked_notes = marked
	if _selected.size() == 1:
		var path := document.paths[_selected[0]]
		endpoints[path.start] = Color("ff80ff")
		endpoints[path.finish] = Color("cc00cc")
	%PlanNodes._endpoints = endpoints
	%PlanNodes.queue_redraw()
	if _selected_area >= 0:
		var face: Sketch.OneArea = _areas[_selected_area]
		%PathInfo.text = "Area %d of %d\nLocal Z   %.2f m\n%d boundary steps   ·   %d Connective ends\n%s" % [
			_selected_area + 1, _areas.size(), face.z * 0.1, face.boundary.size(), face.roots.size(),
			"\n".join(face.subsets)]
		return
	if _selected.is_empty():
		%PathInfo.text = "Right-click a path to inspect it."
		return
	var selected := document.paths[_selected.back()]
	var index := _path_type(selected)
	if %WriteTextDialog.visible:
		index = _TEXT
	elif %SymbolPanel.visible:
		index = _SYMBOLS
	if index >= 0:
		_select_style(index)
	var count := "%d paths selected\n" % _selected.size() if _selected.size() > 1 else ""
	%PathInfo.text = count + "%s    %d → %d\n%d points\n%s\n%s" % [
		%LineStyle.text if index >= 0 else selected.style, selected.start, selected.finish,
		selected.points.size(), selected.tail + "  " + selected.head, "\n".join(selected._subsets)]

func _inspect(event: InputEvent) -> void:
	if not document or not %sketches._editing:
		return
	if event is InputEventMouseMotion and not event.relative.is_zero_approx():
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			_detail_preview(false)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_detail_preview(false)
			_end_stripes()
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if event.button_index == MOUSE_BUTTON_LEFT:
				%Downsketch._clear()
			_commit_subtype()
			_detail_preview(false)
	var nodes := %PlanNodes
	if nodes._held >= 0 and (event is InputEventMouseMotion or
			(event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed)):
		var release := event is InputEventMouseButton
		nodes._drag(event.position, release)
		_node_info()
		if release and not _split_hit.is_empty():
			_release_split(nodes._active)
		elif release and nodes._active >= 0:
			_draw_click(nodes._positions[nodes._active], nodes._active, true, false)
		elif _draft:
			_move_cursor(event.position)
		return
	if event is InputEventMouseMotion and _draft:
		_move_cursor(event.position)
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		if event.ctrl_pressed and event.shift_pressed and _draft:
			_draw_click(_point(event.position), -1, true, true)
		elif event.ctrl_pressed and event.shift_pressed:
			_press_split(event.position)
		elif event.ctrl_pressed:
			if nodes.visible:
				nodes._press(event.position)
				_node_info()
				_move_cursor(event.position)
		elif _draft or not event.shift_pressed:
			_draw_click(_point(event.position), -1, event.shift_pressed or event.double_click, false)
	elif event.button_index == MOUSE_BUTTON_RIGHT and not _draft:
		if event.shift_pressed:
			_pick_area(event.position)
		else:
			_pick_path(event.position, event.ctrl_pressed)

func _node_info() -> void:
	var id: int = %PlanNodes._active
	if id < 0:
		%PathInfo.text = "Off node. Release and Ctrl-click again to cycle."
		return
	var height := "%.2f m" % (document.heights[id] * 0.1) if document.heights.has(id) else "unknown"
	%PathInfo.text = "Node %d\nLocal Z   %s\n%s" % [id, height, str(%PlanNodes._positions[id])]
	if %PlanStations._names.has(id):
		%PathInfo.text += "\n" + %PlanStations._names[id]

func _pick_area(pixel: Vector2) -> void:
	var previous := _selected_area
	var last_path := _last_path
	_clear_selection()
	var point := _point(pixel)
	var areas_visible: bool = not _areas.is_empty() and world.get_node("AreaFill").visible
	var hits: Array[int] = []
	if areas_visible:
		hits = _area_hits(point)
	if hits:
		_selected_area = hits[(hits.find(previous) + 1) % hits.size()]
		if %Panels.current_tab == %img.get_index():
			%Panels.current_tab = 2
		_publish_selection()
		return
	if %Panels.current_tab == %img.get_index():
		_last_path = %img._pick_scan(point, last_path)
		if _last_path >= 0:
			_selected.append(_last_path)
			_publish_selection()
			return
	if not areas_visible:
		%Status.text = "No enclosed areas." if not _areas else "Enable Display → Areas first."

func _area_hits(point: Vector2) -> Array[int]:
	var hits: Array[int] = []
	for i in _areas.size():
		var face: Sketch.OneArea = _areas[i]
		# A hidden fill can still be picked for Add to Subset.
		if not %Z._area(face) or not face.bounds.grow(Sketch.OnePath._FLATNESS).has_point(point):
			continue
		var outline := face._plan_points if face._plan_tolerance == world._tolerance else Areas._outline(document.paths, face.boundary, world._tolerance)
		if Geometry2D.is_point_in_polygon(point, outline):
			hits.append(i)
	return hits

func _pick_path(pixel: Vector2, toggle: bool) -> void:
	_selected_area = -1
	_reset_groups()
	_cancel_split()
	var point := _point(pixel)
	var candidates := _path_hits(point)
	var previous := _last_toggle if toggle else _last_path
	var next := -1 if candidates.is_empty() else candidates[(candidates.find(previous) + 1) % candidates.size()]
	%PlanNodes._reset()
	if toggle:
		_last_toggle = next
		if _selected.has(next):
			_selected.erase(next)
		elif next >= 0:
			_selected.append(next)
	else:
		_last_path = next
		_last_toggle = -1
		_selected.clear()
		if next >= 0:
			_selected.append(next)
	_publish_selection()

func _path_hits(point: Vector2) -> Array[int]:
	var tolerance: float = 50.0 * camera.size / %Plan.size.y
	var candidates: Array[int] = []
	for id in document.paths.size():
		var path := document.paths[id]
		if %Z._enabled and not %Z._path(path):
			continue
		if world._detail and id in %PlanLabels._outside:
			continue
		if %PlanSymbols._items.has(id) and %PlanSymbols._hit(id, point, tolerance):
			candidates.append(id)
			continue
		if %PlanLabels._items.has(id) and %PlanLabels._items[id].rect.grow(tolerance).has_point(point):
			candidates.append(id)
			continue
		if not _visible_path(path):
			continue
		var radius: float = %PlanNodes._width * world.STYLES.get(path.style, world.STYLES.detail)[1] * 0.5
		var points := path._curve(world._tolerance)
		if %Z._enabled:
			points = %Z._clip(path, points)
		for i in range(1, points.size()):
			var nearest := Geometry2D.get_closest_point_to_segment(point, points[i - 1], points[i])
			if point.distance_squared_to(nearest) <= (tolerance + radius) ** 2:
				candidates.append(id)
				break
	return candidates

func _point(pixel: Vector2) -> Vector2:
	var hit: Vector3 = camera._hit(pixel)
	return Vector2(hit.x, hit.z) * 10

# Presence is relative to the shared drawing. Never publish widget pixels,
# document offsets or an Object ID as part of a player pose.
func cursor_sample() -> Dictionary:
	var drawing = $Collaboration._active
	return _plan_cursor(drawing.key) if drawing else {}

# The standalone window reads the same coordinates without advertising a
# local document to the network. Key zero stays inside that window.
func _plan_cursor(key: int) -> Dictionary:
	var coords = %Coordinates
	if not %sketches._editing or not document or not is_visible_in_tree() or $Collaboration.visible or coords._pixel == Vector2.INF:
		return {}
	var point := _cursor_point(coords._pixel)
	var height = coords._height_at(point)
	var sample := {"drawing": key}
	if _draft:
		var last: Vector2 = _draft._points[-1]
		var anchor_height = document.heights.get(_draft._start)
		if height == null:
			height = anchor_height
		if anchor_height == null:
			anchor_height = height
		sample.anchor = Vector3(last.x, anchor_height if anchor_height != null else 0.0, last.y) * 0.1
		sample.stroke = _stroke_number
	sample.height_known = height != null
	sample.position = Vector3(point.x, height if height != null else 0.0, point.y) * 0.1
	return sample

func set_remote_cursor(player: int, sample: Dictionary) -> void:
	if not sample:
		clear_remote_cursor(player)
	elif %RemoteCursors._samples.get(player) != sample:
		%RemoteCursors._samples[player] = sample.duplicate()
		%RemoteCursors.queue_redraw()

func clear_remote_cursor(player: int) -> void:
	if %RemoteCursors._samples.erase(player):
		%RemoteCursors.queue_redraw()

func _cursor_point(pixel: Vector2) -> Vector2:
	var nodes = %PlanNodes
	var point := _point(pixel)
	if nodes._active >= 0 and nodes._last_scale > 0 and nodes._hit(nodes._active, point):
		return nodes._positions[nodes._active]
	return point

func _move_cursor(pixel: Vector2) -> void:
	if not _draft:
		return
	%DrawingPreview._cursor = _cursor_point(pixel)
	_refresh_preview()

func _refresh_preview() -> void:
	%DrawingPreview.position.y = camera.focus.y
	%DrawingPreview._render(_draft._points if _draft else PackedVector2Array(), _line_style(_draw_style))

func _draw_click(point: Vector2, node: int, finish: bool, continuing: bool) -> void:
	if not %sketches._editing:
		return
	if not _draft:
		_clear_selection()
		_stroke_number += 1
		_draft = Draft.new()
		_image_commands()
		_draft._begin(document, point, node)
		_update_delete_button()
		# A provisional start is available for closing a loop but is not
		# part of the document until the path is committed.
		if node < 0:
			%PlanNodes._preview_start(_draft._start, point)
		%PlanNodes._endpoints = {_draft._start: Color("ff80ff")}
		%PlanNodes.queue_redraw()
	elif finish:
		var path := _draft._finish(document, point, node, _line_style(_draw_style))
		if not path:
			%Status.text = "Add another point before finishing this path."
			return
		path.splined = _draw_splined and path.style != "centreline"
		if %AddNewPaths.button_pressed:
			path._subsets = %subs._direct.duplicate()
		var created: Array[int] = []
		for id in [path.start, path.finish]:
			if not document.positions.has(id) and not created.has(id):
				created.append(id)
		_draft = null
		var view := _begin_edit()
		document._append_path(path)
		for id in created:
			document.positions[id] = path.points[0] if id == path.start else path.points[-1]
		if path.style == "connective":
			_show_layer(1)
		elif path.style == "centreline":
			_show_layer(0)
		_refresh_document(path)
		_selected.append(document.paths.size() - 1)
		_publish_selection()
		_edit_status()
		_commit_edit("Draw path", view, created)
		if continuing:
			_draw_click(path.points[-1], path.finish, false, false)
		return
	else:
		_draft._append(point)
	%DrawingPreview._cursor = point
	_refresh_preview()
	%Status.text = "Drawing   ·   Shift-click to finish   ·   Ctrl-click to join   ·   Esc to back up"

# Views are local. Keep stable IDs so an unrelated remote insertion cannot
# make undo select the wrong path. Component cycling is local to one graph.
func _selection_view() -> Dictionary:
	var ids := PackedInt64Array()
	for index in _selected:
		ids.append(document.paths[index]._path_id)
	var view := {"ids": ids}
	if _groups and not _history._linked:
		view.cycle = [_groups, _group_index, _guide]
	return view

func _begin_edit() -> Dictionary:
	_detail_preview(false)
	return _selection_view()

func _commit_edit(label: String, before: Dictionary, appended_nodes = null) -> void:
	_history._commit(label, before, _selection_view(), appended_nodes)
	_history_changed()

func _history_changed() -> void:
	_end_stripes()
	if not _panels_pending:
		_update_title()
		%Downsketch._clear()
		%TransferMonitor._timeline(_history)
	if %Update.get_popup().is_item_checked(5):
		_verify(true, true, _action_name())

func _update_history_buttons() -> void:
	var ready := %sketches._editing != null and _history != null and not _history._error
	%Back.disabled = not (_draft or (ready and _history._target(false) >= 0))
	%BackAlt.disabled = _draft != null or not ready or _history._target(true) < 0

func _update_title() -> void:
	_update_history_buttons()
	var changed := not _history._unsaved.is_empty()
	%Title.text = _title + "  *" if changed else _title
	%sketches._update(_title, _current_file, changed)

# Run once after all paths and surveyed stations in the batch are final.
# Heights must be ready before building either area fills or path meshes.
func _repair_geometry() -> void:
	if not document._area_changes:
		return
	var changed := Elevation._repair(document)
	if Areas._repair(document, changed):
		_areas = document._areas
		_selected_area = -1
		_refresh_fills(true)
	%Coordinates._last = Vector2.INF

func _edit_status() -> void:
	if _colours._cuts:
		%Status.text = _colours._cuts._summary()
		return
	%Status.text = "%d paths   ·   %d nodes" % [document.paths.size(), document.positions.size()]

func _refresh_history(view: Dictionary) -> void:
	if _plan_build:
		_plan_build._dirty = true
	# A selection refresh must never write the old form back over the replay.
	%AreaPanel.hide()
	%WriteTextDialog.hide()
	%SymbolPanel.hide()
	if %img._active:
		%img._active = document._paths_by_id.get(%img._active._path_id, %img._active)
	# Replay has already repaired the graph and notified _settled and
	# every SpatialView. Keep accumulating the batch flags until shown.
	if not is_visible_in_tree() and view.is_empty():
		_selected.clear()
		_selected_area = -1
		_panels_pending = true
	else:
		_present_history(view)
	_history_changed()

func _clear_panel_changes() -> void:
	_panels_pending = false
	var batch := _history._batch
	batch._membership_changed.clear()
	batch._frames_changed = false
	batch._rebuild = false
	batch._subsets_changed = false

func _present_history(view: Dictionary) -> void:
	var batch := _history._batch
	if batch._rebuild:
		_selected.clear()
		_selected_area = -1
		var fills_changed := not is_same(_areas, document._areas) or batch._subsets_changed
		_areas = document._areas
		if batch._subsets_changed:
			%subs._names.clear()
			%subs._build(document)
		if batch._frames_changed:
			_refresh_images()
		_refresh_plan()
		if fills_changed:
			# The area repair already invalidated new and re-heighted faces.
			# Membership alone leaves the boundary and its two faces intact.
			for id in batch._membership_changed:
				var path: Sketch.OnePath = document._paths_by_id.get(id)
				if path:
					for face in [path.kaleft, path.karight]:
						if face:
							face._colour = null
			_refresh_fills(true)
	else:
		_clear_selection()
	_clear_panel_changes()
	for id in view.get("ids", []):
		if document._paths_by_id.has(id):
			_selected.append(document._paths_by_id[id]._index)
	if view.has("cycle"):
		_groups = view.cycle[0]
		_group_index = view.cycle[1]
		_guide = view.cycle[2]
	if view or _colours._cuts:
		_publish_selection()
	_edit_status()

func _reverse(redo: bool) -> void:
	if not %sketches._editing:
		return
	_detail_preview(false)
	_commit_subtype()
	if _history._error or _history._target(redo) < 0:
		return
	var view := _history._reverse(redo)
	_refresh_history(view)
	var event: Dictionary = _history._timeline.back()
	if event.reason:
		%Status.text = event.reason

func _redo() -> void:
	if _history and not _draft:
		_reverse(true)

func _back() -> void:
	if not document:
		return
	if not _draft:
		_reverse(false)
		return
	if _draft._points.size() > 1:
		_draft._points.resize(_draft._points.size() - 1)
		_refresh_preview()
	else:
		_cancel_draft()

func _cancel_draft() -> void:
	_draft = null
	%PlanNodes._drop_preview(document.positions)
	_clear_selection()
	_sync_layers()
	%Status.text = "Drawing cancelled"
	_refresh_preview()

func _hide_forms() -> void:
	%WriteTextDialog.hide()
	%AreaPanel.hide()
	%SymbolPanel.hide()
	%Conversions.hide()
	%SignalChoices.hide()
	%NonConnective.show()

func _cancel_annotation(kind: int) -> void:
	if _selected.size() != 1:
		return
	var path := document.paths[_selected[0]]
	_hide_forms()
	# A staged conversion has no content yet. Keep the original path intact.
	if _path_type(path) == kind:
		_change_style(_CONNECTIVE)
	else:
		_publish_selection()

func _signal_choices(index: int) -> void:
	_hide_forms()
	%NonConnective.hide()
	var options := %SignalChoices.get_node("Options")
	for i in _SIGNALS.size():
		options.get_child(i).set_pressed_no_signal(index == _FIRST_SIGNAL + i)
	options.get_node("Clear").text = "Back" if index == _CONNECTIVE else "Cancel Area signal"
	%SignalChoices.show()

func _sync_subtype() -> void:
	var path := document.paths[_selected[0]] if not _draft and _selected.size() == 1 else null
	for panel in [%WriteTextDialog, %SymbolPanel, %AreaPanel]:
		if path and panel.visible and panel._path == path:
			return
	_commit_subtype()
	_hide_forms()
	if not path or path.style != "connective":
		return
	if path._symbols:
		_show_symbols()
	elif path._label.get("style", ""):
		%NonConnective.hide()
		%WriteTextDialog._open(_selected[0], path)
	elif path._area_signal in ["frame", "zsetrelative"]:
		_show_signal()
	elif _path_type(path) == _CONNECTIVE:
		%NonConnective.hide()
		%Conversions.show()
	else:
		_signal_choices(_path_type(path))

func _show_symbols() -> void:
	if _draft or _selected.size() != 1 or document.paths[_selected[0]]._label.get("style") == "survey":
		return
	_commit_subtype()
	_hide_forms()
	%NonConnective.hide()
	%SymbolPanel._open(_selected[0], document.paths[_selected[0]])

func _rebuild_palette() -> void:
	%SymbolPanel._palette()
	for button in %SymbolPanel._grid.get_children():
		button.pressed.connect(_change_symbols.bind(button.text))

func _symbol_library(directory: String) -> void:
	%SymbolPanel._library(%PlanSymbols, directory)
	var state: Dictionary = %sketches._editing.get_metadata(0)
	_restore_subsets(state)
	%sketches._options()
	_refresh_style()
	_show_symbols()

func _symbol_group(index: int) -> void:
	_change_subset_style(index, true)
	_show_symbols()

func _change_symbols(key: String) -> void:
	if _selected.size() != 1 or not %SymbolPanel.visible or %SymbolPanel._path != document.paths[_selected[0]]:
		return
	var id := _selected[0]
	var old := document.paths[id]._symbols
	var names := PackedStringArray()
	if key:
		if %SymbolPanel._rules[key].action == "append":
			names = old.duplicate()
		names.append(key)
	if names == old:
		return
	var view := _begin_edit()
	_apply_symbols(id, names)
	_commit_edit("Edit symbols", view)

func _apply_symbols(id: int, names: PackedStringArray) -> void:
	document._changed(document.paths[id])
	var path := document.paths[id]
	if names and _path_type(path) != _SYMBOLS:
		_convert_annotation(path, _SYMBOLS)
	path._symbols = names
	if _selected.size() == 1 and _selected[0] == id:
		_show_symbols()
	_edit_status()

func _write_text_button() -> void:
	if _selected.size() != 1 or _draft:
		return
	var path := document.paths[_selected[0]]
	if %Action.get_popup().is_item_checked(10) and path.pnstart.pathcount > 1 and path.pnend.pathcount == 1:
		_reflect()
	_change_style(_TEXT)

func _write_text() -> void:
	if _draft or _selected.size() != 1:
		return
	var id := _selected[0]
	_hide_forms()
	%NonConnective.hide()
	%WriteTextDialog._open(id, document.paths[id])
	%WriteTextDialog._text.grab_focus()

func _label_option() -> void:
	%WriteTextDialog._mark_anchor()
	%WriteTextDialog._pending = true
	_commit_label()

func _commit_subtype() -> void:
	if %AreaPanel.visible:
		_commit_relative()
	else:
		_commit_label()

func _commit_label() -> void:
	var panel := %WriteTextDialog
	if not panel.visible:
		return
	# Focus can leave before TextEdit dispatches its deferred text_changed.
	if not panel._pending and panel._previous == panel._text.text:
		return
	panel._pending = false
	panel._previous = panel._text.text
	var id: int = panel._id
	var path: Sketch.OnePath = panel._path
	if id < 0 or id >= document.paths.size() or document.paths[id] != path:
		return
	var label: Dictionary = panel._value()
	if path._label == label or (not label and path._label.get("text", "").is_empty()):
		return
	_edit_label(id, label)

func _edit_label(id: int, label: Dictionary) -> void:
	var view := _begin_edit()
	_apply_label(id, label)
	_commit_edit("Write Text", view)

func _apply_label(id: int, label: Dictionary) -> void:
	var path := document.paths[id]
	document._changed(path)
	if label and _path_type(path) != _TEXT:
		_convert_annotation(path, _TEXT)
	path._label = label
	var panel := %WriteTextDialog
	if panel.visible and panel._path == path and panel._value() != label:
		panel._open(id, path)
	_edit_status()

func _style_spline(index: int) -> bool:
	return _line_style(index) not in ["connective", "centreline"]

# Caller records the old path first. Never alter the points, joins or subsets.
func _set_path_type(path: Sketch.OnePath, index: int) -> void:
	var style := _line_style(index)
	if path.style != style:
		path.style = style
		path.splined = _draw_splined and style != "centreline"
	if path._label.get("style", "") or path._label.get("text", ""):
		path._label = {}
	path._symbols = PackedStringArray()
	path._area_signal = _SIGNALS[index - _FIRST_SIGNAL] if index >= _FIRST_SIGNAL else ""
	path._z_relative = 0.0
	path._frame_xml = %AreaPanel.DEFAULT_FRAME if path._area_signal == "frame" else ""
	path._elevation_path = path._area_signal == "elev"

# Empty Text and Symbols are local tools. Convert only on the first real value,
# in the same batch as the content, so abandoning the panel cannot erase a path.
func _convert_annotation(path: Sketch.OnePath, index: int) -> void:
	var frame := path._area_signal == "frame"
	var repair := path.style != "connective" or not path._area_signal.is_empty()
	_set_path_type(path, index)
	if repair:
		document._area_changes[path] = true
		_repair_geometry()
	if frame:
		_refresh_images()
		%subs._build(document)
	_show_layer(1)
	_sync_spline()
	_image_commands()

func _change_style(index: int) -> void:
	_commit_subtype()
	if _draft or _selected.is_empty():
		_select_style(index)
		_sync_spline()
		return
	var annotation := index in [_TEXT, _SYMBOLS]
	if annotation and _selected.size() != 1:
		_publish_selection()
		%Status.text = "Select one path to edit text or symbols."
		return
	var changes: Array[Sketch.OnePath] = []
	for id in _selected:
		var path := document.paths[id]
		if _path_type(path) == index:
			continue
		if path.tail or path.head or path._label.get("style") == "survey":
			_publish_selection()
			%Status.text = "Survey text and named centreline legs keep their type."
			return
		changes.append(path)
	_select_style(index)
	if annotation:
		if index == _TEXT:
			_write_text()
		else:
			_show_symbols()
		_image_commands()
		return
	if not changes and %AreaPanel.visible:
		# Keep any frame XML the user has typed but not yet applied.
		return
	_hide_forms()
	if not changes:
		_publish_selection()
		return
	var view := _begin_edit()
	var frames := false
	for path in changes:
		document._changed(path)
		document._area_changes[path] = true
		frames = frames or path._area_signal == "frame"
		_set_path_type(path, index)
		frames = frames or path._area_signal == "frame"
	_repair_geometry()
	if frames:
		_refresh_images()
		%subs._build(document)
	var style := _line_style(index)
	if style in ["centreline", "connective"]:
		_display.set_item_checked(0 if style == "centreline" else 1, true)
	_sync_layers()
	_commit_edit("Change path type", view)
	_edit_status()

func _update_delete_button() -> void:
	_update_history_buttons()
	if _draft:
		%Delete.disabled = false
		%Delete.tooltip_text = "Discard the unfinished path"
		return
	var can_delete := _selected.any(func(id): return _deletable(document.paths[id]))
	%Delete.disabled = not can_delete
	if can_delete:
		%Delete.tooltip_text = "Delete selected paths (Ctrl+Delete)"
	elif _selected.is_empty():
		%Delete.tooltip_text = "Right-click a path to select it first"
	else:
		%Delete.tooltip_text = "Survey legs are protected"

func _deletable(path: Sketch.OnePath) -> bool:
	if path.style == "centreline":
		return %Action.get_popup().is_item_checked(6)
	return path.tail.is_empty() and path.head.is_empty()

func _delete_selected() -> void:
	_commit_subtype()
	if _draft:
		_cancel_draft()
		return
	if _selected.is_empty():
		return
	var removed := {}
	var orphaned := {}
	var ids := _selected.duplicate()
	ids.sort()
	for id in ids:
		var path := document.paths[id]
		if _deletable(path):
			removed[id] = path
			orphaned[path.start] = true
			orphaned[path.finish] = true
	if removed.is_empty():
		%Status.text = "Survey legs are protected"
		return
	for node in orphaned.keys():
		for id in document._nodes[node]._indices():
			if id not in removed:
				orphaned.erase(node)
				break
	var view := _begin_edit()
	_selected.clear()
	for node in orphaned:
		document.positions.erase(node)
		document.heights.erase(node)
		document.surveyed.erase(node)
	var descending := removed.keys()
	descending.reverse()
	for id in descending:
		document._remove_path(id)
	document._finish_edit(removed.keys().min())
	for path in removed.values():
		if path.style == "centreline":
			%subs._names.clear()
			%subs._build(document)
			break
	_refresh_document()
	_edit_status()
	_commit_edit("Delete paths", view)

func _reset_groups() -> void:
	_groups = []
	_group_index = 0
	_guide = -1

func _component() -> void:
	if _draft or _selected.is_empty():
		return
	if not _groups:
		_guide = _selected[0] if _selected.size() == 1 else -1
		_groups = Topology._components(document, _selected)
		_group_index = 0
	else:
		_group_index = (_group_index + 1) % _groups.size()
	_selected.assign(_groups[_group_index])
	_publish_selection()
	var label := "Whole component" if _group_index == 0 else "Group %d of %d" % [_group_index + 1, _groups.size()]
	%Status.text = "%s   ·   %d paths including hidden connections" % [label, _selected.size()]

func _reflect() -> void:
	_commit_subtype()
	if %Reflect.disabled:
		return
	var edit := Topology.new()
	edit._reflect(document, _selected[0])
	_commit_topology("Reflect", edit)

func _fuse() -> void:
	_commit_subtype()
	if _draft or _selected.is_empty():
		return
	var edit := Topology.new()
	var guide := _guide if _group_index == 0 else -1
	var reason := edit._fuse(document, _selected, guide, %Action.get_popup().is_item_checked(9))
	if not reason.is_empty():
		%Status.text = reason
		%Status.tooltip_text = reason
		return
	_commit_topology("Fuse", edit)

func _press_split(pixel: Vector2) -> void:
	_commit_subtype()
	if _selected.size() != 1:
		%Status.text = "Right-click one path before splitting it."
		return
	_split_hit = Topology._split_hit(document.paths[_selected[0]], _point(pixel), 50.0 * camera.size / %Plan.size.y, world._tolerance)
	if %Z._enabled and _split_hit:
		var path := document.paths[_selected[0]]
		var visible: PackedVector2Array = %Z._clip(path, path._curve(world._tolerance))
		var on_slice := false
		for i in range(1, visible.size()):
			if Geometry2D.get_closest_point_to_segment(_split_hit.point, visible[i-1], visible[i]).is_equal_approx(_split_hit.point):
				on_slice = true
				break
		if not on_slice:
			_split_hit = {}
	if _split_hit.is_empty():
		%Status.text = "Split inside a non-centreline path, within five pixels."
		return
	var node := document._reserve_nodes()
	%PlanNodes._preview_start(node, _split_hit.point)
	%PlanNodes._held = node
	%PlanNodes._active = node
	%PlanNodes.queue_redraw()
	%Status.text = "Release to split here, or drag off to cancel."

func _cancel_split() -> void:
	if not _split_hit.is_empty():
		_split_hit = {}
		%PlanNodes._drop_preview(document.positions)

func _release_split(node: int) -> void:
	if node < 0:
		_cancel_split()
		_publish_selection()
		%Status.text = "Split cancelled"
		return
	var edit := Topology.new()
	edit._split(document, _selected[0], _split_hit, node)
	_split_hit = {}
	_commit_topology("Split", edit)
	_draw_click(document.positions[node], node, false, false)

func _commit_topology(label: String, edit: Topology, origin = null) -> void:
	if not %sketches._editing:
		return
	var view := _begin_edit()
	if origin != null:
		document.offset = origin
	for id in edit._before:
		if edit._before[id] == %img._active:
			%img._active = edit._after[id]
			break
	_selected.clear()
	edit._apply(document)
	var rebuild := not edit._added.is_empty() and edit._added[0].style == "centreline"
	for path in edit._added:
		if path._subsets or path._frame_xml:
			rebuild = true
			break
	for id in edit._before:
		if edit._before[id]._subsets != edit._after[id]._subsets:
			rebuild = true
			break
	if rebuild:
		%subs._names.clear()
		%subs._build(document)
	_refresh_document()
	_selected.assign(edit._result)
	_publish_selection()
	_edit_status()
	_commit_edit(label, view)

func _action(id: int) -> void:
	match id:
		0, 1: _stroke(1 if id == 0 else -1)
		2: _fuse()
		3: _component()
		4: _reflect()
		5:
			if _draft or _selected.size() != 1 or document.paths[_selected[0]].style != "pitchbound":
				return
			var edit := Topology.new()
			edit._undercut(document, _selected[0])
			_commit_topology("Pitch Undercut", edit)
		7: _shift_ground()
		8: _browse_image()
		9, 10: %Action.get_popup().toggle_item_checked(id)
		6:
			%Action.get_popup().toggle_item_checked(6)
			_publish_selection()

func _show_signal() -> void:
	%NonConnective.hide()
	%AreaPanel._open(_selected[0], document.paths[_selected[0]])

func _commit_relative() -> void:
	var panel := %AreaPanel
	if not panel.visible or panel._path._area_signal != "zsetrelative":
		return
	var value: String = %RelativeValue.text.strip_edges()
	if value == str(panel._path._z_relative):
		return
	if value.is_valid_float() and is_finite(value.to_float()):
		_set_signal("zsetrelative", value.to_float(), "")
	else:
		%RelativeValue.text = str(panel._path._z_relative)
		%Status.text = "Invalid zsetrelative number"

func _frame_transfer(copy: bool, show_image := false) -> void:
	var panel := %AreaPanel
	var text: String = %SignalText.text.strip_edges() if copy else panel._copied
	var parsed: Dictionary = panel._parse_frame(text)
	if parsed.is_empty():
		%Status.text = "Invalid sketchframe XML. Frame unchanged."
		return
	if copy:
		panel._copied = text
	_set_signal("frame", parsed.z, text)
	panel._open(panel._id, panel._path)
	if show_image and %img._frames.has(panel._path):
		_select_image(panel._path)

func _set_signal(kind: String, z: float, frame: String) -> void:
	var id: int = %AreaPanel._id
	var path: Sketch.OnePath = %AreaPanel._path
	if id >= document.paths.size() or document.paths[id] != path:
		return
	if [kind, z, frame] == [path._area_signal, path._z_relative, path._frame_xml]:
		return
	var view := _begin_edit()
	_apply_signal(id, kind, z, frame)
	_commit_edit("Area signal", view)

func _apply_signal(id: int, kind: String, z: float, frame: String) -> void:
	var path := document.paths[id]
	document._area_changes[path] = true
	document._changed(path)
	path._area_signal = kind
	path._z_relative = z
	path._frame_xml = frame
	path._elevation_path = kind == "elev"
	_repair_geometry()
	_publish_selection()
	%img._index(document)
	if kind == "frame":
		%subs._build(document)
		_list_images()
	if _selected.size() == 1 and _selected[0] == id and %AreaPanel.visible:
		_show_signal()

func _image_view() -> Rect2:
	return Rect2(_point(Vector2.ZERO), _point(%Plan.size) - _point(Vector2.ZERO)).abs()

func _list_images() -> void:
	if document and %Plan.size.x > 0:
		%img._list()

func _image_commands() -> void:
	%img._crop_controls()
	var path := document.paths[_selected[0]] if _selected.size() == 1 and not _draft else null
	var frame: bool = path != null and %img._frames.has(path)
	%SelectImage.disabled = not frame or not %AreaPanel.visible
	for button in ["Max", "Centr"]:
		%AreaPanel.get_node("FrameCommands/" + button).disabled = not frame
	%ShiftGround.disabled = not %img._loaded or not path or path == %img._active \
			or path.style == "centreline" or not _deletable(path) or path.points.size() not in [2, 3]
	%img._highlight()
	%AddImage.disabled = _draft != null or not _selected.is_empty()
	%Action.get_popup().set_item_disabled(7, %ShiftGround.disabled)
	%Action.get_popup().set_item_disabled(8, %AddImage.disabled)

func _select_image(path: Sketch.OnePath) -> void:
	_detail_preview(false)
	await %img._display(path)
	if path != %img._active:
		return
	if not %img._loaded:
		%Status.text = "Image unavailable. Check the frame’s sfsketch path."
	_image_commands()

func _browse_image() -> void:
	if not %AddImage.disabled:
		%OpenScan.popup_centered_ratio(0.75)

func _add_image(filename: String) -> void:
	if not %sketches._editing:
		return
	if %AddImage.disabled or not %img._load_image(filename):
		%Status.text = "Cannot open image " + filename
		return
	var scan := Scan.new()
	scan._pixels = %img._size
	scan._centre(_image_view(), true)
	var frame := document._new_path()
	frame.style = "connective"
	frame._area_signal = "frame"
	var name := filename.trim_prefix(%img._directory + "/") if %img._directory else filename
	var encoded := name.xml_escape(true).replace(" ", "&space;").replace("&apos;", "&apostrophe;")
	frame._frame_xml = scan._write(document, %AreaPanel.DEFAULT_FRAME.replace('sfsketch=""', 'sfsketch="%s"' % encoded))
	frame.start = document._reserve_nodes()
	frame.finish = frame.start
	frame.points = scan._corners()
	var edit := Topology.new()
	edit._added.append(frame)
	edit._node(frame.start, frame.points[0], 0.0)
	%img._active = frame
	%ShowBackground.button_pressed = true
	_commit_topology("Add Image", edit)
	_list_images()

func _centre_image(maximize: bool) -> void:
	var frame: Sketch.OnePath = %AreaPanel._path
	_select_image(frame)
	if not %img._loaded:
		return
	var scan: Scan = %img._frames[frame]
	scan._centre(_image_view(), maximize)
	_position_image(scan, -1)

func _shift_ground() -> void:
	if %ShiftGround.disabled:
		return
	var guide := _selected[0]
	var scan: Scan = %img._frames[%img._active]
	if not scan._shift(document.paths[guide].points):
		%Status.text = "Cannot rotate or scale from a zero length."
		return
	_position_image(scan, guide)

func _position_image(scan: Scan, guide: int) -> void:
	var edit := Topology.new()
	scan._position(document, edit, document.paths.find(%img._active), guide, %Action.get_popup().is_item_checked(9))
	_commit_topology("Shift Ground", edit)
	_list_images()

func _change_subset_style(index: int, from_symbols := false) -> void:
	_commit_subtype()
	if not from_symbols:
		_clear_selection()
	var styles = %PlanSymbols._styles
	var state: Dictionary = %sketches._editing.get_metadata(0)
	%sketches._apply(state, "style", styles._choices[index])
	$Collaboration._publish_setting(state.source_node, "style", state.style)

func _apply_appearance(state: Dictionary) -> void:
	if _plan_build:
		_plan_build._dirty = true
	var styles = %PlanSymbols._styles
	var index: int = styles._choices.find(state.style)
	if index >= 0:
		styles._active = state.style
		%SubsetStyle.select(index)
		%SymbolPanel._group.select(index)
	%subs._mapping = state.mapping.duplicate()
	styles._mapping = %subs._mapping
	_appearance_pending = not is_visible_in_tree()
	if _appearance_pending:
		return
	# Mapping changes can redraw during replay, before _present_history
	# restores the selection by ID. The old indices belong to the old paths.
	if _history and _history._batch._rebuild:
		_selected.clear()
		_selected_area = -1
	_areas = document._areas
	%subs._build(document)
	_refresh_style()

func _refresh_style() -> void:
	_rebuild_palette()
	%PlanSymbols._load_symbols(document)
	%PlanLabels._load_labels(document)
	_subset_selection()

func _clear_subset_selection() -> void:
	%Subsets.deselect_all()
	_subset_selection()

func _subset_selection() -> void:
	_detail_preview(false)
	if not document or %subs._building:
		return
	%subs._read_selection(%Transitive.button_pressed, %InverseSubset.button_pressed)
	if _colours._cuts:
		_publish_selection()
		return
	_recolour()
	_collect_visible_nodes()
	_refresh_fills()
	_publish_selection()

func _area_members(face: Sketch.OneArea) -> Dictionary:
	if face._members:
		return face._members
	var members := {}
	for edge in face.walk + face.roots:
		members[document.paths[absi(edge) - 1]] = true
	# Follow Connectives away from the angle until the next wall junction.
	var pending := []
	for edge in face.roots:
		var root := document.paths[absi(edge) - 1]
		pending.append(root)
	while pending:
		var path: Sketch.OnePath = pending.pop_back()
		for node in [path.start, path.finish]:
			var ids: Array = document._nodes[node]._indices() if node in document._nodes else []
			if ids.any(func(i): return document.paths[i].style not in ["connective", "centreline"]):
				continue
			for id in ids:
				var p := document.paths[id]
				if p.style == "connective" and p._area_signal != "dropdown" and not members.has(p):
					members[p] = true
					pending.append(p)
	face._members = members
	return members

func _membership_targets() -> Array:
	if _selected_area >= 0:
		var members := _area_members(_areas[_selected_area])
		return document.paths.filter(func(p): return members.has(p))
	return _selected.map(func(id): return document.paths[id])

func _membership_controls() -> void:
	var paths := _membership_targets()
	%subs._membership(paths)
	var disabled: bool = _draft != null or %subs._direct.is_empty() or paths.is_empty()
	%AddSubset.disabled = disabled
	%RemoveSubset.disabled = disabled

func _change_membership(add: bool) -> void:
	if %AddSubset.disabled:
		return
	_commit_subtype()
	var key: String = %subs._direct[0]
	var after := {}
	for path in _membership_targets():
		if path._subsets.has(key) == add:
			continue
		var tags: PackedStringArray = path._subsets.duplicate()
		if add:
			tags.append(key)
		else:
			tags.remove_at(tags.find(key))
		after[path] = tags
		if add and _colours._cuts and key == _colours.Cuts._TAG:
			_colours._cuts._focus = path._path_id
	if not after:
		return
	var view := _begin_edit()
	_apply_membership(after)
	_commit_edit("Add to Subset" if add else "Remove from Subset", view)

func _apply_membership(changes: Dictionary) -> void:
	var rebuild := false
	for path in changes:
		document._changed(path)
		path._subsets = changes[path]
		# Undo can restore a subset whose last member was removed before
		# a topology edit rebuilt the tree (including a first Save As).
		for key in path._subsets:
			if key not in %subs._items:
				rebuild = true
	if rebuild:
		%subs._build(document)
	if _colours._cuts:
		# Adding a cut changes connectivity, never the node visibility filter.
		_refresh_fills()
		_clear_selection()
	else:
		_clear_selection()
		_subset_selection()
	_edit_status()
