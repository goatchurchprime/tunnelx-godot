extends SceneTree

const Filesystem = preload("res://addons/tunnelx-filesystem/filesystem.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# This test exercises Clear cache. Only run in an empty, temporary profile.
	if not OS.get_user_data_dir().begins_with("/tmp/") or DirAccess.dir_exists_absolute(Filesystem._CACHE) or FileAccess.file_exists("user://tunnelx-mounts.cfg"):
		print("Run with XDG_DATA_HOME=$(mktemp -d) for an empty inspector test profile.")
		quit(2)
		return
	var fs := Filesystem.new()
	root.add_child(fs)
	var ui := preload("res://addons/tunnelx-filesystem/inspector.tscn").instantiate()
	root.add_child(ui)
	ui._setup(fs, {})
	ui.get_node("%Location").text_submitted.emit("res://tests")
	assert(ui.get_node("%Roots").get_selected())
	ui.get_node("%BrowseRoot").pressed.emit()
	assert(ui.get_node("%Pages").current_tab == 1)
	var entries := ui.get_node("%Entries").get_root() as TreeItem
	var file := "res://tests/network.xml"
	assert(entries.get_children().any(func(row): return row.get_metadata(0).path == file))
	await fs.fetch(file)
	assert(fs._events.front().source == "Disk")
	DirAccess.make_dir_recursive_absolute(Filesystem._CACHE)
	var url := "https://example.invalid/plan.xml?token=secret"
	var target := Filesystem._target(url)
	for path in [target, target + ".123.part", Filesystem._CACHE + "other", Filesystem._target(url + "2")]:
		assert(DirAccess.copy_absolute(file, path) == OK)
	assert((await fs.fetch(url)).path == target)
	assert(fs._events.front().source == "Cache")
	assert("secret" not in FileAccess.get_file_as_string(Filesystem._INDEX))
	ui.get_node("%Pages").current_tab = 2
	await process_frame
	await process_frame
	assert(ui.get_node("%Log").get_root().get_child_count() == 3)
	ui.get_node("%Pages").current_tab = 3
	await process_frame
	assert(ui._cache_sizes.size() == 2 and ui._cache_bytes == 2 * Filesystem._size(file))
	ui.get_node("%Cached").get_root().get_first_child().select(0)
	for button in ["%Evict", "%Empty"]:
		ui.get_node(button).pressed.emit()
		var confirm := ui.get_node("%Confirm") as ConfirmationDialog
		assert(confirm.visible)
		confirm.confirmed.emit()
		confirm.hide()
		await process_frame
		assert(ui._cache_sizes.size() == (1 if button == "%Evict" else 0))
	assert(FileAccess.file_exists(target + ".123.part") and FileAccess.file_exists(Filesystem._CACHE + "other"))
	assert(FileAccess.file_exists(file))
	ui.get_node("%ClearLog").pressed.emit()
	assert(fs._events.is_empty())
	print("Inspector mounts, browsing, activity, sizes and selective/full cache clearing passed")
	quit()
