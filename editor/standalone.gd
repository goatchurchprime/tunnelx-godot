extends "res://addons/tunnelx/editor/main.gd"

# Process arguments, window drops and automatic reopening belong to the application.
func _startup() -> void:
	preload("res://addons/tunnelx/editor/close_guard.gd").install(self)
	var menu: PopupMenu = %View.get_popup()
	menu.add_separator()
	menu.add_item("Spatial view…", 2)
	menu.add_item("Open 1623, Upper B and Fish Face in 3D…", 3)
	menu.id_pressed.connect(_spatial)
	get_window().files_dropped.connect(func(files): _request_file(files[0]))
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		_load_file(args[0])
	elif FileAccess.file_exists("user://last_sketch"):
		var last := FileAccess.get_file_as_string("user://last_sketch")
		if _web(last) or FileAccess.file_exists(last):
			_load_file(last)
	if not document and args.is_empty() and _open_generation == 0:
		_new_sketch()

func _remember(filename: String) -> void:
	super(filename)
	if DisplayServer.get_name() == "headless":
		return
	var recent := FileAccess.open("user://last_sketch", FileAccess.WRITE)
	if recent:
		recent.store_string(filename)

func _spatial(id: int) -> void:
	var preset := []
	if id == 3:
		var folder := OS.get_environment("HOME").path_join("data/cuccexpo/drawings")
		var files := ["1623-sketch.xml", "204/204allupperB-godotclean.xml", "290/fishfacerazor3.xml"]
		for file in files:
			if not FileAccess.file_exists(folder.path_join(file)):
				%Status.text = "Missing " + folder.path_join(file) + ". Open drawings manually and use Spatial view."
				return
		for file in files:
			%Status.text = "Opening " + file + "…"
			await get_tree().process_frame
			_request_file(folder.path_join(file))
			var row: TreeItem = %sketches._find_file(folder.path_join(file))
			if not row:
				return
			preset.append(row.get_metadata(0).doc)
	if id in [2, 3]:
		$SpatialWindow._open(%OpenSketches, preset)
