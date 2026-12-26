extends RefCounted

const _Areas = preload("../geometry/areas.gd")
const _Reader = preload("reader.gd")
var _groups := {}
var _mapping := {}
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
					var target: Dictionary = group.get_or_add(key, {"rules": {}, "labels": {}, "lines": {}, "variables": {}})
					for table in ["rules", "labels", "lines", "variables"]:
						target[table].merge(imported[key][table], true)
					for field in ["upper", "area", "mask"]:
						if imported[key].has(field):
							target[field] = imported[key][field]
			"subsetattr":
				subset = group.get_or_add(attrs.name, {"rules": {}, "labels": {}, "lines": {}, "variables": {}})
				if attrs.has("areamaskcolour"):
					subset.mask = attrs.areamaskcolour
				if attrs.has("areacolour"):
					subset.area = attrs.areacolour
				if attrs.has("uppersubset"):
					subset.upper = attrs.uppersubset
			"setvariable":
				if subset:
					subset.variables[attrs.name] = attrs.value
			"labelfcol":
				subset.labels[attrs.labelstylename] = attrs
			"linestylecol":
				subset.lines[attrs.linestyle] = attrs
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
	for tag in _attributes(path):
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
		var outer := _Areas._snapshot(doc, true)
		var footprint := PackedVector2Array()
		if outer:
			footprint = outer.back().points
		for face in outer:
			face.free()
		_sketches[key] = {"axis": axis, "strokes": strokes, "footprint": footprint}
	return _sketches[key]

func _attributes(path) -> Array:
	var group: Dictionary = _groups.get(_active, {})
	var result := []
	for tag in path._subsets:
		var mapped: String = _mapping.get(tag, "")
		var key: String = mapped if mapped else tag
		if key in group:
			result.append(key)
	return result

# An area inherits the last style common to every boundary path.
# Compare after mapping: distinct survey tags can resolve to the same ink.
func _area_key(face, paths: Array) -> String:
	var shared := []
	for i in face.boundary.size():
		var attrs := _attributes(paths[absi(face.boundary[i]) - 1])
		if i == 0:
			shared = attrs
		else:
			for j in range(shared.size() - 1, -1, -1):
				if shared[j] not in attrs:
					shared.remove_at(j)
		if not shared:
			break
	return shared.back() if shared else "default"

func _area_colour(key: String, field := "area") -> Color:
	var group: Dictionary = _groups.get(_active, {})
	var seen := {}
	while key in group and key not in seen:
		seen[key] = true
		var value: String = group[key].get(field, "")
		if value == "none":
			return Color.TRANSPARENT
		if value.begins_with("#"):
			# TunnelX writes alpha before RGB.
			return _colour(value, Color.TRANSPARENT)
		key = group[key].get("upper", "")
	return Color(0.8, 0.9, 0.9, 0.4) if field == "area" else Color(1, 1, 1, 0.55)

func _label_names() -> Array:
	var names := {}
	for subset in _groups.get(_active, {}).values():
		names.merge(subset.labels)
	names.erase("survey")
	var keys := names.keys()
	keys.sort()
	return keys

func _lookup(path, table: String, key: String) -> Dictionary:
	var group: Dictionary = _groups.get(_active, {})
	var tags := _attributes(path)
	var name: String = tags.back() if tags else "default"
	var variables := {}
	var visited := {}
	var result := {}
	while name in group and not visited.has(name):
		visited[name] = true
		var subset: Dictionary = group[name]
		variables.merge(subset.variables)
		if not result and key in subset[table]:
			result = subset[table][key].duplicate()
		name = subset.get("upper", "")
	for field in result:
		if result[field] in variables:
			result[field] = variables[result[field]]
	return result

static func _colour(value: String, fallback: Color) -> Color:
	if value == "none":
		return Color.TRANSPARENT
	if not value.begins_with("#"):
		return fallback
	return Color(value.substr(3) + value.substr(1, 2)) if value.length() == 9 else Color(value)
