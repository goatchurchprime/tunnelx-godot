extends RefCounted

const Source = preload("source.gd")
const SurveyImage = preload("image.gd")
var _error := ""
var _warnings := ""

func _solve(text: String, executable: String, splays: bool) -> SurveyImage:
	var source := Source.new()
	var input := source._input(text)
	if not input:
		_error = source._error if source._error else "Empty Survex survey."
		return null
	var directory := ProjectSettings.globalize_path("user://cavern-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(directory) != OK:
		_error = "Cannot create a temporary directory for cavern."
		return null
	var svx := directory.path_join("survey.svx")
	var image := directory.path_join("survey.3d")
	var file := FileAccess.open(svx, FileAccess.WRITE)
	var result: SurveyImage
	if file and file.store_string(input):
		file.close()
		# Pass arguments directly. No shell or working-directory changes.
		var output := []
		var status := OS.execute(executable, ["-qq", "-s", "-v", "8", "-o", image, svx], output, true)
		var log := "\n".join(output).strip_edges()
		if status != 0 or not FileAccess.file_exists(image):
			_error = log if log else "Cannot run cavern. Choose Import → Locate cavern."
		else:
			_warnings = log
			result = SurveyImage.new()
			if not result._read(FileAccess.get_file_as_bytes(image), splays):
				_error = result._error
				result = null
	else:
		_error = "Cannot write cavern input."
	if file and file.is_open():
		file.close()
	for path in [image, svx, directory]:
		DirAccess.remove_absolute(path)
	return result
