extends RefCounted

const _Areas = preload("../geometry/areas.gd")
const _Reader = preload("reader.gd")
var _groups := {}
var _choices := []
var _directory := ""
var _sketches := {}
var _active := ""

func _load_directory(directory: String) -> void:
	_directory = directory
	_groups.clear()
	_choices.clear()
	_sketches.clear()
	if DirAccess.dir_exists_absolute(directory):
		for file in DirAccess.get_files_at(directory):
			if file.begins_with("fontcolours") and file.ends_with(".xml"):
				_read_styles(directory.path_join(file))
	_active = "base250" if "base250" in _choices else ("" if not _choices else _choices[0])

# Imports merge named subsets in file order. Keep upper links until lookup so
# later overrides of the parent also affect its children.
func _read_styles(file: String) -> void:
	var xml := XMLParser.new()
	if xml.open(file) != OK:
		return
	var stack := [{}]
	var group := {}
	var subset := {}
	var rule := {}
	var group_name := ""
	while xml.read() == OK:
		if xml.get_node_type() == XMLParser.NODE_ELEMENT_END:
			if stack.size() > 1:
				stack.pop_back()
			continue
		if xml.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		var attrs: Dictionary = stack.back().duplicate()
		for i in xml.get_attribute_count():
			attrs[xml.get_attribute_name(i)] = xml.get_attribute_value(i)
		if not xml.is_empty():
			stack.append(attrs)
		match xml.get_node_name():
			"groupsubsetattr":
				group_name = attrs.groupsubsetname
				group = {}
				_groups[group_name] = group
				if attrs.get("groupsubsetselectable", "yes") != "no":
					_choices.append(group_name)
			"importgroupsubsetattr":
				var imported: Dictionary = _groups.get(attrs.groupsubsetname, {})
				for key in imported:
					var target: Dictionary = group.get_or_add(key, {"rules": {}})
					target.rules.merge(imported[key].rules, true)
					if imported[key].has("upper"):
						target.upper = imported[key].upper
			"subsetattr":
				subset = group.get_or_add(attrs.name, {"rules": {}})
				if attrs.has("uppersubset"):
					subset.upper = attrs.uppersubset
			"symbolaut":
				rule = {"parts": [], "action": attrs.get("buttonaction", "overwrite"),
					"source": file.get_file() + " / " + group_name + " / " + attrs.name,
					"description": attrs.get("description", "")}
				subset.rules[attrs.dname] = rule
			"asymbol":
				rule.parts.append(attrs)

func _rules(path) -> Dictionary:
	var group: Dictionary = _groups.get(_active, {})
	var key := "default"
	for tag in path._subsets:
		if tag in group:
			key = tag
	var rules := {}
	var seen := {}
	while key in group and not seen.has(key):
		seen[key] = true
		rules.merge(group[key].rules)
		key = group[key].get("upper", "")
	return rules

func _sketch(key: String) -> Dictionary:
	if _sketches.has(key):
		return _sketches[key]
	_sketches[key] = {}
	var file := _directory.path_join(key + ".xml")
	if key != key.get_file() or not FileAccess.file_exists(file):
		return {}
	var doc := _Reader.new().read(file)
	if not doc:
		return {}
	var axis := PackedVector2Array()
	var strokes := []
	for path in doc.paths:
		if path.style == "centreline" and axis.is_empty():
			axis = path.points
		elif path.style in ["detail", "filled"]:
			strokes.append(path.points)
	if axis and strokes:
		# The outer walk includes Invisible guides but excludes internal divisions.
		var outer := _Areas._derive(doc, true)
		var footprint := PackedVector2Array()
		if outer:
			footprint = outer.back().points
		_sketches[key] = {"axis": axis, "strokes": strokes, "footprint": footprint}
	return _sketches[key]
