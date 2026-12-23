extends "res://addons/tunnelx/editor/main.gd"

# Process arguments, window drops and automatic reopening belong to the application.
func _startup() -> void:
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
