extends VBoxContainer

const Cuts = preload("subset_cuts.gd")
const Sketch = preload("../document/sketch.gd")
@onready var _colour: OptionButton = %Colour
@onready var _tree: Tree = %Subsets
@onready var _list: OptionButton = %Membership
@onready var _style: OptionButton = %SubsetStyle
var _items := {}
var _direct := PackedStringArray()
var _included := {}
var _inverse := false
var _building := false
var _folders := {}
var _names := {}
var _styles
var _mapping := {}

func _setup(doc: Sketch, styles) -> void:
	_styles = styles
	_style.clear()
	for group in styles._choices:
		_style.add_item(group)
	_style.select(styles._choices.find(styles._active))
	_direct.clear()
	_included.clear()
	_mapping.clear()
	_styles._mapping.clear()
	_names.clear()
	_build(doc)

static func _mappings(text: String) -> Dictionary:
	var result := {}
	var xml := XMLParser.new()
	if text and xml.open_buffer(text.to_utf8_buffer()) == OK:
		while xml.read() == OK:
			if xml.get_node_type() == XMLParser.NODE_ELEMENT and xml.get_node_name() == "subsetattr":
				var key := xml.get_named_attribute_value_safe("name").replace("&space;", " ")
				if key:
					result[key] = xml.get_named_attribute_value_safe("uppersubset").replace("&space;", " ")
	return result

func _item(parent: TreeItem, key: String, bracket := false) -> TreeItem:
	var item := _tree.create_item(parent)
	item.set_text(0, "(" + key + ")" if bracket else key)
	item.set_metadata(0, key)
	if not bracket:
		_items[key] = item
	return item

func _build(doc: Sketch) -> void:
	_building = true
	var expanded := {}
	for key in _items:
		if not _items[key].collapsed:
			expanded[key] = true
	_tree.clear()
	_items.clear()
	_folders.clear()
	var root := _tree.create_item()
	var group: Dictionary = _styles._groups.get(_styles._active, {})
	var sorted := group.keys()
	sorted.sort()
	for key in sorted:
		_item(root, key)
	for key in sorted:
		var upper: String = group[key].get("upper", "")
		var parent: TreeItem = _items.get(upper)
		while parent and parent != _items[key]:
			parent = parent.get_parent()
		if upper in group and not parent:
			root.remove_child(_items[key])
			_items[upper].add_child(_items[key])
	for key in ["_Unattributed_", "_Dates_", "_XSections_", "_Framerefs_", "_SurvexStruct_"]:
		_folders[key] = _item(root, key)
	# This reserved name is an assignable subset, not a folder.
	_item(root, "_CentrelineCut_")
	_item(root, Cuts._TAG).set_tooltip_text(0, "Add a boundary path to cut between regions. Choose SubsetCut random to see the regions.")
	var sections := {}
	var refs := {}
	for path in doc.paths:
		for key in path._subsets:
			_names[key] = true
		if path._elevation_centreline:
			sections[path._xml.get("elev", "")] = true
		if path._frame_xml:
			refs.merge(_mappings(path._frame_xml))
	sorted = _names.keys()
	sorted.sort()
	for key in sorted:
		if key in group or key in ["_CentrelineCut_", Cuts._TAG]:
			continue
		var folder := "_Unattributed_"
		if key.begins_with("__date__ "):
			folder = "_Dates_"
		elif key in sections:
			folder = "_XSections_"
		_item(_folders[folder], key)
	for key in refs:
		if not _items.has(key):
			_item(_folders._Framerefs_, key)
	for key in _mapping:
		if _mapping[key] in group:
			_item(_items[_mapping[key]], key, true)
	for key in _items:
		var item: TreeItem = _items[key]
		item.collapsed = not expanded.has(key)
		if key in _direct:
			item.select(0)
			item.uncollapse_tree()
	_building = false

func _collect(item: TreeItem, transitive: bool) -> void:
	var key: String = item.get_metadata(0)
	if not _folders.has(key):
		_included[key] = true
	if transitive:
		for child in item.get_children():
			_collect(child, true)

func _read_selection(transitive: bool, inverse: bool) -> void:
	_direct.clear()
	_included.clear()
	_inverse = inverse
	var item := _tree.get_next_selected(null)
	while item:
		var key: String = item.get_metadata(0)
		if not _folders.has(key) and key not in _direct:
			_direct.append(key)
		_collect(item, transitive)
		if key == "_Unattributed_" and transitive:
			_collect(_folders._XSections_, true)
		item = _tree.get_next_selected(item)

func _cut_preview() -> bool:
	return _colour.get_selected_id() == 3

func _matches(path: Sketch.OnePath) -> bool:
	if _included.is_empty() or _cut_preview():
		return true
	for tag in path._subsets:
		if tag in _included:
			return not _inverse
	return _inverse

func _membership(paths: Array) -> void:
	var counts := {}
	for path in paths:
		for key in path._subsets:
			counts[key] = counts.get(key, 0) + 1
	_list.clear()
	_list.add_item("List")
	var common := 0
	for partial in [false, true]:
		for key in counts:
			if (counts[key] < paths.size()) == partial:
				_list.add_item(("Part: " if partial else "") + key)
				_list.set_item_metadata(_list.item_count - 1, key)
				if not partial:
					common += 1
	var summary := "List: %d" % common
	if counts.size() > common:
		summary += " (%d)" % (counts.size() - common)
	if counts:
		summary += "  " + _list.get_item_text(1)
	_list.set_item_text(0, summary)
	_list.select(0)
	_list.disabled = counts.is_empty()

func _jump(index: int) -> void:
	if index <= 0:
		return
	var key: String = _list.get_item_metadata(index)
	if _items.has(key):
		_building = true
		_tree.deselect_all()
		var item: TreeItem = _items[key]
		item.uncollapse_tree()
		item.select(0)
		_tree.scroll_to_item(item)
		_building = false
