extends VBoxContainer

@onready var _group := $Library/Group
@onready var _grid := $Scroll/Grid
@onready var _assigned := $Commands/Assigned
var _plan: Node2D
var _rules := {}
var _path

func _library(plan: Node2D, directory: String) -> void:
	_plan = plan
	var styles = plan._styles
	styles._load_directory(directory)
	$Library/Folder.tooltip_text = "Choose TunnelX symbols folder\n" + directory
	_group.clear()
	for group in styles._choices:
		_group.add_item("Editor 1:1" if group == "base250" else "Preview · " + group)
		_group.set_item_metadata(_group.item_count - 1, group)
	_group.select(styles._choices.find(styles._active))

# Java builds the palette from the union of the group's subsets, then
# enables the buttons applicable to the selected Connective.
func _palette() -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	var styles = _plan._styles
	var names := {}
	for subset in styles._groups.get(styles._active, {}).values():
		for key in subset.rules:
			if subset.rules[key].action != "nobutton":
				names[key] = true
	var keys := names.keys()
	keys.sort()
	for key in keys:
		var button: Button = $Template.duplicate()
		button.text = key
		_grid.add_child(button)
		button.show()

func _open(id: int, path) -> void:
	if path != _path:
		$Scroll.scroll_vertical = 0
	_path = path
	show()
	_rules = _plan._styles._rules(path)
	for button in _grid.get_children():
		var rule: Dictionary = _rules.get(button.text, {})
		button.disabled = not rule or rule.action == "nobutton"
		if button.disabled:
			button.tooltip_text = "Unavailable for this subset"
			continue
		var details := PackedStringArray()
		for part in rule.parts:
			details.append("%s.xml × %s" % [part.name, part.get("picscale", "1")])
		button.tooltip_text = "%s · %s\n%s\n%s" % [rule.description,
			"Append" if rule.action == "append" else "Replace all", ", ".join(details), rule.source]
	_assigned.text = "+".join(path._symbols)
	_assigned.placeholder_text = "No symbols" if _grid.get_child_count() else "Choose a symbols folder above"
	_assigned.tooltip_text = _assigned.text
	if id in _plan._missing:
		_assigned.tooltip_text += "\nUnresolved — " + ", ".join(_plan._missing[id])
	$Commands/Clear.disabled = not path._symbols
