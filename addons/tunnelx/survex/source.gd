extends RefCounted

# TunnelX keeps the expanded source in a survey Connective. The file markers
# are provenance for the editor and never go to cavern.
var _error := ""
var _files := 0
var _lines := PackedStringArray()
var _active := {}
var _include := RegEx.create_from_string('(?i)^\\*\\s*include\\s+(?:"([^"]+)"|([^;\\s]+))\\s*(;.*)?$')

func _expand(filename: String) -> String:
	_read(filename.simplify_path(), "", "", "")
	return "\n".join(_lines) + "\n" if not _error else ""

func _read(filename: String, parent: String, name: String, comment: String) -> void:
	if filename in _active or _active.size() >= 128:
		_error = "Recursive or excessively deep *include: " + filename
		return
	var input := FileAccess.open(filename, FileAccess.READ)
	if not input:
		_error = "Cannot read " + filename + " included by " + parent
		return
	var text := input.get_as_text().trim_prefix("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
	input.close()
	_active[filename] = true
	_files += 1
	_lines.append('*file_begin "%s" "%s"%s' % [filename, name, comment])
	for line in text.trim_suffix("\n").split("\n"):
		var stripped := line.strip_edges()
		if not stripped.begins_with("*") or not stripped.substr(1).strip_edges().to_lower().begins_with("include"):
			_lines.append(line)
			continue
		var match_line := _include.search(stripped)
		if not match_line:
			_error = "Invalid *include in " + filename + ": " + line
			return
		var child := match_line.get_string(1) + match_line.get_string(2)
		var path := child.replace("\\", "/")
		if not path.is_absolute_path():
			path = filename.get_base_dir().path_join(path)
		if not path.to_lower().ends_with(".svx") and not FileAccess.file_exists(path):
			path += ".svx"
		_read(path.simplify_path(), filename, child, match_line.get_string(3))
		if _error:
			return
	_lines.append('*file_end "%s" "%s"' % [filename, parent])
	_active.erase(filename)

func _input(text: String) -> String:
	var lines := PackedStringArray()
	for line in text.replace("\r", "\n").split("\n"):
		var command := line.trim_prefix("\ufeff").strip_edges().to_lower()
		if command.begins_with("*"):
			command = "*" + command.substr(1).strip_edges().replace("\t", " ")
		if command.begins_with("*file_begin ") or command.begins_with("*file_end "):
			continue
		# Reopened XML may contain arbitrary survey text. Never resolve
		# includes from a label, or let *set change the directive syntax.
		if command.begins_with("*include") or (command.begins_with("*set") and not (
				command.begins_with("*set names ") or command.begins_with("*set decimal "))):
			_error = "Survey is not self-contained: " + line
			return ""
		lines.append(line)
	return "\n".join(lines)
