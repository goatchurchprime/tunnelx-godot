extends VBoxContainer

const Filesystem = preload("filesystem.gd")
const _MOUNTS := "user://tunnelx-mounts.cfg"
var _fs: Filesystem
var _roots := {}
var _trail: Array[String] = []
var _generation := 0
var _seen := -1
var _cache_seen := -1
var _last_poll := 0
var _remove_files: Array[String] = []
var _cache_sizes := {}
var _cache_bytes := 0

func _setup(filesystem: Filesystem, defaults: Dictionary) -> void:
	_fs = filesystem
	var settings := ConfigFile.new()
	_roots = defaults.duplicate()
	if settings.load(_MOUNTS) == OK:
		_roots = settings.get_value("browser", "roots", _roots)
	_columns(%Roots, ["Location", "Type"], [0, 58])
	_columns(%Entries, ["Name", "Size"], [0, 78])
	_columns(%Log, ["Source", "File", "Size", "ms"], [62, 0, 72, 45])
	_columns(%Cached, ["Cached file", "Size"], [0, 80])
	%Roots.item_selected.connect(_select_root)
	%Roots.item_activated.connect(_browse_root)
	%BrowseRoot.pressed.connect(_browse_root)
	%PickFolder.pressed.connect(_pick_folder)
	%FolderDialog.dir_selected.connect(_mount)
	%Location.text_submitted.connect(_mount)
	%Location.gui_input.connect(_location_input)
	%Add.pressed.connect(func(): _mount(%Location.text))
	%Remove.pressed.connect(_unmount)
	%Up.pressed.connect(_up)
	%Reload.pressed.connect(_browse)
	%Entries.item_selected.connect(_select_entry)
	%Entries.item_activated.connect(func(): %Open.pressed.emit())
	%Open.pressed.connect(_descend)
	%Download.pressed.connect(_download)
	%Log.item_selected.connect(_detail)
	%ClearLog.pressed.connect(func():
		_fs._events.clear()
		_fs._revision += 1)
	%Cached.item_selected.connect(_cache_detail)
	%Evict.pressed.connect(_confirm.bind(false))
	%Empty.pressed.connect(_confirm.bind(true))
	%Confirm.confirmed.connect(_remove)
	%Pages.tab_changed.connect(func(tab):
		_seen = -1
		%Status.visible = tab != 2
		if tab == 3:
			_status("Only downloaded copies are stored here.")
		elif tab == 0:
			_status("Choose a directory to browse.")
		elif tab == 1:
			_status(%Address.text))
	_populate_roots()
	_select_entry()
	%Up.disabled = true
	%Reload.disabled = true
	_status("Choose a directory to browse.")

func _columns(tree: Tree, headings: Array, widths: Array) -> void:
	tree.column_titles_visible = true
	tree.hide_folding = true
	for i in headings.size():
		tree.set_column_title(i, headings[i])
		if widths[i]:
			tree.set_column_expand(i, false)
			tree.set_column_custom_minimum_width(i, widths[i])

func _row(tree: Tree, values: Array, data: Variant, hint: String) -> TreeItem:
	var row := tree.create_item(tree.get_root())
	row.set_metadata(0, data)
	for i in values.size():
		row.set_text(i, values[i])
		row.set_tooltip_text(i, hint)
	return row

func _status(text: String) -> void:
	%Status.text = text
	%Status.tooltip_text = text

func _populate_roots(selected := "") -> void:
	%Roots.clear()
	%Roots.create_item()
	%Remove.disabled = true
	%BrowseRoot.disabled = true
	for path in _roots:
		var kind := "Web" if Filesystem._remote(path) else "Disk"
		var row := _row(%Roots, [_roots[path], kind], path, path)
		if path == selected:
			row.select(0)

func _save_roots(selected := "") -> void:
	var settings := ConfigFile.new()
	settings.set_value("browser", "roots", _roots)
	if settings.save(_MOUNTS) != OK:
		_status("Could not save mounts.")
	_populate_roots(selected)

func _select_root() -> void:
	var row: TreeItem = %Roots.get_selected()
	if row:
		%Location.text = row.get_metadata(0)
		%Remove.disabled = false
		%BrowseRoot.disabled = false

func _pick_folder() -> void:
	var path := str(%Location.text).strip_edges()
	if path.is_absolute_path() and not Filesystem._remote(path) and DirAccess.dir_exists_absolute(path):
		%FolderDialog.current_dir = ProjectSettings.globalize_path(path)
	%FolderDialog.popup_centered_ratio(0.75)

func _location_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		%Location.accept_event()
		%Roots.grab_focus()

func _mount(value: String) -> void:
	var path := value.strip_edges()
	if Filesystem._remote(path):
		if path.get_slice("/", 2).is_empty() or "@" in path.get_slice("/", 2) or "?" in path or "#" in path:
			_status("Use a directory URL without credentials, query or fragment.")
			return
		path = path.trim_suffix("/") + "/"
	elif not path.is_absolute_path() or not DirAccess.dir_exists_absolute(path):
		_status("Enter an existing directory or HTTP(S) URL.")
		return
	var short := path.trim_suffix("/").get_file().uri_decode()
	if not _roots.has(path):
		_roots[path] = short if short else path
	_status("Mounted " + path)
	_save_roots(path)
	%Roots.scroll_to_item(%Roots.get_selected())
	%Roots.grab_focus()

func _unmount() -> void:
	var path: String = %Roots.get_selected().get_metadata(0)
	_roots.erase(path)
	if _trail and _trail[0] == path:
		_generation += 1
		_trail.clear()
		%Entries.clear()
		%Address.clear()
		%Up.disabled = true
		%Reload.disabled = true
		_select_entry()
	%Location.clear()
	_status("Unmounted " + path)
	_save_roots()

func _browse_root() -> void:
	_trail.assign([%Roots.get_selected().get_metadata(0)])
	%Pages.current_tab = 1
	_browse()

func _up() -> void:
	if _trail.size() > 1:
		_trail.pop_back()
		_browse()

func _browse() -> void:
	if not _trail:
		return
	_generation += 1
	var ticket := _generation
	var path: String = _trail.back()
	%Address.text = path
	%Address.tooltip_text = path
	%Address.caret_column = path.length()
	%Entries.clear()
	%Entries.create_item()
	_select_entry()
	%Up.disabled = _trail.size() < 2
	%Reload.disabled = false
	_status("Listing " + path)
	var listing := await _fs.list_directory(path)
	if ticket != _generation:
		return
	if listing.error != OK:
		_status(listing.message)
		return
	for entry in listing.entries:
		var size := "Folder" if entry.is_directory else "—"
		if not entry.is_directory:
			var local: String = Filesystem._target(entry.path) if Filesystem._remote(entry.path) else entry.path
			if FileAccess.file_exists(local):
				size = String.humanize_size(Filesystem._size(local))
		_row(%Entries, [entry.name + ("/" if entry.is_directory else ""), size], entry, entry.path)
	_status("%d entries · %s" % [listing.entries.size(), path])

func _select_entry() -> void:
	var row: TreeItem = %Entries.get_selected()
	%Open.disabled = not row
	%Download.disabled = not row or row.get_metadata(0).is_directory or not Filesystem._remote(row.get_metadata(0).path)
	if row:
		_status(row.get_metadata(0).path)

func _descend() -> void:
	var row: TreeItem = %Entries.get_selected()
	if row and row.get_metadata(0).is_directory:
		_trail.append(row.get_metadata(0).path)
		_browse()

func _download() -> void:
	var row: TreeItem = %Entries.get_selected()
	var entry: Dictionary = row.get_metadata(0)
	var result := await _fs.fetch(entry.path, true)
	if not is_instance_valid(row):
		return
	if result.error == OK:
		row.set_text(1, String.humanize_size(Filesystem._size(result.path)))
		_status("Downloaded " + entry.name)
	else:
		_status(result.message + " · " + entry.name)

func _process(_delta: float) -> void:
	if not _fs or not is_visible_in_tree():
		return
	var now := Time.get_ticks_msec()
	if _seen != _fs._revision:
		_seen = _fs._revision
		_refresh_cache()
		if %Pages.current_tab == 1 and %Entries.get_root():
			for row in %Entries.get_root().get_children():
				var entry: Dictionary = row.get_metadata(0)
				if not entry.is_directory and Filesystem._remote(entry.path):
					var key := Filesystem._target(entry.path).get_file()
					row.set_text(1, String.humanize_size(_cache_sizes[key]) if key in _cache_sizes else "—")
		if %Pages.current_tab == 2:
			_refresh_activity()
	elif now - _last_poll < 200:
		return
	_last_poll = now
	var summary := "%d cached · %s" % [_cache_sizes.size(), String.humanize_size(_cache_bytes)]
	if _fs._transfers:
		var bytes := 0
		for request in _fs._transfers.values():
			bytes += request.get_downloaded_bytes()
		summary += " · %d active · %s" % [_fs._transfers.size(), String.humanize_size(bytes)]
	elif _fs._events:
		var last: Dictionary = _fs._events.front()
		summary += " · %s %d ms" % [last.source, last.ms]
	%Totals.text = summary

func _refresh_activity() -> void:
	%Log.clear()
	%Log.create_item()
	%Detail.text = "Select a request for details."
	for event in _fs._events:
		var label: String = event.path.trim_suffix("/").get_file().uri_decode()
		var hint := "%s  %s\n%s" % [event.time, event.message, event.path]
		var size := String.humanize_size(event.size) if event.size >= 0 else "—"
		_row(%Log, [event.source, label, "Failed" if event.message else size, str(event.ms)], event, hint)
	if _fs._events:
		%Log.get_root().get_first_child().select(0)

func _detail() -> void:
	var row: TreeItem = %Log.get_selected()
	if row:
		%Detail.text = row.get_tooltip_text(0)
		%Detail.tooltip_text = %Detail.text

func _refresh_cache() -> void:
	if _cache_seen != _fs._cache_revision:
		_cache_seen = _fs._cache_revision
		_scan_cache()
	if %Pages.current_tab != 3:
		return
	_populate_cache()

func _scan_cache() -> void:
	_cache_sizes.clear()
	_cache_bytes = 0
	var dir := DirAccess.open(Filesystem._CACHE)
	if dir:
		for name in dir.get_files():
			if not Filesystem._cache_file(name) or dir.is_link(name):
				continue
			var bytes := Filesystem._size(Filesystem._CACHE + name)
			_cache_sizes[name] = bytes
			_cache_bytes += bytes

func _populate_cache() -> void:
	%Cached.clear()
	%Cached.create_item()
	%Source.clear()
	%Evict.disabled = true
	%Empty.disabled = _cache_sizes.is_empty()
	for name in _cache_sizes:
		var url: String = _fs._names.get_value("urls", name, "")
		var label: String = name if not url else url.trim_suffix("/").get_file().uri_decode()
		if url.ends_with("/"):
			label += "/"
		_row(%Cached, [label, String.humanize_size(_cache_sizes[name])], name, url + "\n" + name)

func _cache_detail() -> void:
	var row: TreeItem = %Cached.get_selected()
	if row:
		%Source.text = _fs._names.get_value("urls", row.get_metadata(0), row.get_metadata(0))
		%Source.tooltip_text = %Source.text
		%Evict.disabled = false

func _confirm(all_files: bool) -> void:
	_remove_files.clear()
	if all_files:
		_remove_files.assign(_cache_sizes.keys())
		%Confirm.dialog_text = "Remove %d cached downloads (%s)?" % [_remove_files.size(), String.humanize_size(_cache_bytes)]
	else:
		_remove_files.append(%Cached.get_selected().get_metadata(0))
		%Confirm.dialog_text = "Remove this cached download?"
	%Confirm.dialog_text += "\nOriginal files and open drawings are kept."
	%Confirm.popup_centered()

func _remove() -> void:
	var removed := 0
	for name in _remove_files:
		if _fs._evict(name):
			removed += 1
	_fs._names.save(Filesystem._INDEX)
	_status("Removed %d of %d cached files." % [removed, _remove_files.size()])
	_remove_files.clear()
	_fs._revision += 1

func _preview(path: String) -> void:
	_generation += 1
	var ticket := _generation
	var result := await _fs.fetch(path)
	if ticket != _generation:
		return
	if result.error != OK:
		_status(result.message)
		return
	var image := _fs._decode(result.path, path)
	if not image:
		_status("Cannot decode " + path.get_file())
		return
	%Image.texture = ImageTexture.create_from_image(image)
	%Preview.title = "%s · %d × %d" % [path.get_file(), image.get_width(), image.get_height()]
	%Preview.popup_centered_ratio(0.8)
