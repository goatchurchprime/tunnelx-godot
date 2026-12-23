extends VBoxContainer

# MainBox selection is independent of the sketch in the editor. The selected
# row holds the source drawing even when it has unsaved changes.
@onready var _list: Tree = $List
var _editing: TreeItem

func _ready() -> void:
	_list.create_item()
	_list.set_column_expand(1, false)
	_list.set_column_custom_minimum_width(1, 60)
	_list.item_activated.connect(_activate_selected)

func _exit_tree() -> void:
	# UndoRedo is an Object and needs explicit disposal.
	for row in _list.get_root().get_children():
		var history: UndoRedo = row.get_metadata(0).history
		# Disposal clears the stack and can emit version_changed after the
		# active drawing's history has already been released.
		history.set_block_signals(true)
		history.free()

func _activate_selected() -> void:
	var row := _list.get_selected()
	if row and row != _editing:
		owner._switch_sketch(row)

func _add(doc, title: String) -> TreeItem:
	var row := _list.create_item(_list.get_root())
	row.set_metadata(0, {"doc": doc, "title": title, "file": "", "history": UndoRedo.new()})
	return row

func _mark(row: TreeItem) -> void:
	if _editing:
		_editing.set_text(1, "")
	_editing = row
	row.set_text(1, "Editing")
	row.select(0)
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
