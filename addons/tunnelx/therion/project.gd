extends RefCounted

const Image3D = preload("../survex/image.gd")
const Centreline = preload("../survex/centreline.gd")
const Sketch = preload("../document/sketch.gd")
const Drawing = preload("drawing.gd")

var _error := ""
var _warnings := PackedStringArray()
var _survey := ""
var _scraps := {}
var _joins := []
var _stack := []
var _master := Sketch.new()
var _links := {}
var _names := {}
var _short := {}
var _tokens := RegEx.create_from_string('"[^"]*"|[^\\s]+')

func _words(line: String) -> Array:
	var result := []
	for token in _tokens.search_all(line):
		var word := token.get_string()
		if word.begins_with("#"):
			break
		result.append(word.trim_prefix('"').trim_suffix('"'))
	return result

# A standalone th2 lacks the enclosing survey. Recover its local name
# only when the projects directly including this drawing agree on it.
func _drawing_scope(file: String) -> String:
	var folder := file.get_base_dir()
	var scopes := {}
	for sibling in DirAccess.get_files_at(folder):
		if sibling.get_extension().to_lower() != "th":
			continue
		var scope := ""
		for raw in FileAccess.get_file_as_string(folder.path_join(sibling)).split("\n"):
			var w := _words(raw)
			if w.is_empty():
				continue
			if w[0] == "survey" and w.size() > 1:
				scope = scope.path_join(w[1])
			elif w[0] == "endsurvey":
				scope = scope.get_base_dir()
			elif w[0] == "input" and w.size() > 1 and folder.path_join(w[1]).simplify_path() == file.simplify_path():
				scopes[scope.get_file()] = true
	if scopes.size() > 1:
		_warnings.append("Conflicting survey names. Only unique station matches will be used.")
	return scopes.keys()[0] if scopes.size() == 1 else ""

func _read(file: String, scope := "") -> void:
	if file in _stack or _stack.size() >= 32 or not FileAccess.file_exists(file):
		_error = "Missing or recursive Therion input: " + file
		return
	if not _stack and file.get_extension().to_lower() == "th2":
		scope = _drawing_scope(file)
	_stack.append(file)
	var current = null
	var line := []
	var text := FileAccess.get_file_as_string(file).replace("\r", "").replace("\\\n", " ")
	for raw in text.split("\n"):
		var w := _words(raw)
		if w.is_empty():
			continue
		if not line.is_empty():
			if w[0] == "endline":
				line = []
			elif w.size() in [2, 6] and w.all(func(s): return s.is_valid_float()):
				line.append(w)
			continue
		match w[0]:
			"survey":
				if w.size() > 1:
					scope = scope.path_join(w[1])
			"endsurvey":
				scope = scope.get_base_dir()
			"input":
				if w.size() > 1 and current == null:
					_read(file.get_base_dir().path_join(w[1]).simplify_path(), scope)
			"import":
				if w.size() > 1 and w[1].get_extension().to_lower() == "3d":
					var source := file.get_base_dir().path_join(w[1]).simplify_path()
					if _survey and _survey != source:
						_error = "Multiple Survex imports are not supported."
					_survey = source
			"scrap":
				if w.size() < 2 or current != null:
					_error = "Invalid scrap in " + file
					return
				var key := scope.path_join(w[1])
				if _scraps.has(key):
					_error = "Duplicate scrap: " + key
					return
				current = Drawing.new()
				current._key = key
				if Drawing._opt(w,"-projection","plan").trim_prefix("[").trim_suffix("]") == "plan":
					_scraps[key] = current
				else:
					_warnings.append("Skipped non-plan " + key)
			"endscrap":
				current = null
			"line":
				if current != null and w.size() >= 2:
					line = [w]
					current._lines.append(line)
			"point":
				if current != null and w.size() >= 4:
					current._points.append(w)
			"join":
				if w.size() >= 3:
					_joins.append([scope, w[1], w[2]])
		if _error:
			return
	_stack.pop_back()
	if current != null or line:
		_error = "Unterminated drawing in " + file

func _build(file: String) -> bool:
	if _error or _scraps.is_empty():
		if not _error:
			_error = "No plan scraps in this project."
		return false
	var image := Image3D.new()
	if not image._read(FileAccess.get_file_as_bytes(file), false):
		_error = image._error
		return false
	# A compiled image records leg endpoints by XYZ. Retain every alias
	# for lookup, but use the same representative in master and details.
	var aliases := image._names.duplicate()
	for point in aliases:
		image._names[point] = [aliases[point][0]]
	var merge := Centreline.new()
	var edit := merge._prepare(_master, "", image, false, false, false)
	if not edit:
		_error = merge._error
		return false
	_master.offset = merge._origin
	edit._apply(_master)
	for leg in _master.paths:
		for id in [leg.start, leg.finish]:
			if not _links.has(id):
				var key: String = leg.tail if id == leg.start else leg.head
				for label in aliases[image._stations[key]]:
					var full: String = label.to_lower()
					_names[full] = id
					var short := full
					while short.count(".") >= 2:
						_short[short] = id if _short.get(short,id) == id else -1
						short = short.substr(short.find(".")+1)
			_links.get_or_add(id, []).append(leg)
	var valid := 0
	for key in _scraps:
		var drawing = _scraps[key]
		if drawing._build(self):
			valid += 1
		else:
			_warnings.append("Unplaced scrap: " + key)
	if not valid:
		_error = "No scrap has two matching stations in this centreline."
		return false
	for join in _joins:
		var a := _resolve(join[0],join[1])
		var b := _resolve(join[0],join[2])
		if a and b:
			a[0]._neighbour(b[0],a[1],b[1])
			b[0]._neighbour(a[0],b[1],a[1])
		else:
			_warnings.append("Unresolved join: %s %s" % [join[1],join[2]])
	return true

func _station(scope: String, name: String) -> int:
	var label := name.to_lower()
	var prefix := scope.get_file().to_lower()
	if label.contains("@"):
		var blocks := label.get_slice("@",1).split(".")
		blocks.reverse()
		label = ".".join(blocks)+"."+label.get_slice("@",0)
		prefix = ""
	var qualified := prefix+"."+label if prefix else label
	var candidates := [qualified]
	if label.contains("."):
		candidates.append(label)
	for candidate in candidates:
		if candidate in _names:
			return _names[candidate]
		if candidate in _short and _short[candidate] >= 0:
			return _short[candidate]
	# Historical Gemshöhle plan name, survey dated 2013-07-28.
	if scope in ["all/107", "1623/107", "107"] and label.begins_with("0728."):
		var alias := "1623.107.coldest."+label.trim_prefix("0728.")
		if alias in _names:
			var note := "Provisional 107 alias: 0728 → coldest. Check colstest_1."
			if note not in _warnings:
				_warnings.append(note)
			return _names[alias]
	return -1

func _resolve(scope: String, ref: String) -> Array:
	var name := ref.get_slice("@",0)
	if ref.contains("@"):
		var blocks := ref.get_slice("@",1).split(".")
		blocks.reverse()
		scope = scope.path_join("/".join(blocks))
	var key := scope.path_join(name)
	if _scraps.has(key) and _scraps[key]._ready_plan:
		return [_scraps[key],null]
	if name.contains(":"):
		for s in _scraps.values():
			if s._ready_plan and s._key.get_base_dir() == scope and s._ids.has(name.get_slice(":",0)):
				var p = s._ids[name.get_slice(":",0)]
				return [s,p.finish if name.ends_with(":end") else p.start]
	return []
