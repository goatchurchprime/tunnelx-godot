extends VBoxContainer

const Sketch = preload("../document/sketch.gd")
@onready var _style := $Fields/Options/Style
@onready var _text := $Fields/Text
@onready var _arrow := $Fields/Position/Flags/Arrow
@onready var _box := $Fields/Position/Flags/Box
@onready var _grid := $Fields/Position/Anchor
@onready var _x := $Fields/Position/Offsets/X
@onready var _y := $Fields/Position/Offsets/Y
var _styles
var _new_style := "default"
var _previous := ""
var _pending := false
var _path: Sketch.OnePath
var _id := -1

func _ready() -> void:
	_style.item_selected.connect(func(index): _new_style = _style.get_item_text(index))
	for i in 9:
		_grid.get_child(i).pressed.connect(_anchor.bind(i))

func _open(id: int, path: Sketch.OnePath) -> void:
	_path = path
	_pending = false
	_id = id
	var label := path._label
	var name_code: String = label.get("style", "")
	var styles: Array = _styles._label_names() if _styles else []
	if not _styles or _styles._choices.is_empty():
		styles = ["default", "area", "cave", "entrance", "label", "note", "passage", "qm", "step"]
	if name_code.is_empty():
		name_code = _new_style if label.is_empty() and _new_style in styles else "default"
	if name_code not in styles:
		styles.append(name_code)
	_style.clear()
	for style in styles:
		_style.add_item(style)
	_style.select(styles.find(name_code))
	# Survey Connectives hold source code, with no printed label or anchor.
	var survey := name_code == "survey"
	if not survey and not label.is_empty():
		_new_style = name_code
	$Fields/Position.visible = not survey
	$Fields/Options/Clear.visible = not survey
	_style.disabled = survey
	_text.wrap_mode = TextEdit.LINE_WRAPPING_NONE if survey else TextEdit.LINE_WRAPPING_BOUNDARY
	_previous = label.get("text", "")
	_text.text = _previous
	_text.clear_undo_history()
	_x.set_value_no_signal(label.get("x", -1.0))
	_y.set_value_no_signal(label.get("y", -1.0))
	_arrow.set_pressed_no_signal(label.get("arrow", false))
	_box.set_pressed_no_signal(label.get("box", false))
	show()
	_mark_anchor()

# Java's DocAUpdate checks the inserted range, including pasted text.
func _at_boundary() -> bool:
	# Avoid comparing millions of characters per keystroke. Focus loss,
	# selection changes, Save As and Import Centreline commit survey edits.
	if _path._label.get("style") == "survey":
		_pending = true
		return false
	var current: String = _text.text
	if current == _previous:
		return false
	var start := 0
	var limit := mini(current.length(), _previous.length())
	while start < limit and current[start] == _previous[start]:
		start += 1
	var suffix := 0
	while suffix < limit - start and current[-1 - suffix] == _previous[-1 - suffix]:
		suffix += 1
	var inserted := current.substr(start, current.length() - start - suffix)
	var removed_start := start == 0 and suffix < _previous.length()
	_previous = current
	_pending = true
	return removed_start or " " in inserted or "\n" in inserted or "%" in inserted

func _mark_anchor() -> void:
	for i in 9:
		_grid.get_child(i).set_pressed_no_signal(_x.value == i % 3 - 1 and _y.value == 1 - floori(i / 3.0))

func _anchor(index: int) -> void:
	_x.set_value_no_signal(index % 3 - 1)
	_y.set_value_no_signal(1 - floori(index / 3.0))

func _value() -> Dictionary:
	if _path._label.get("style") == "survey":
		var survey := _path._label.duplicate()
		survey.text = _text.text
		return survey
	if _text.text.strip_edges().is_empty():
		return {}
	return {"text": _text.text, "style": _style.get_item_text(_style.selected),
		"x": _x.value, "y": _y.value, "arrow": _arrow.button_pressed, "box": _box.button_pressed}
