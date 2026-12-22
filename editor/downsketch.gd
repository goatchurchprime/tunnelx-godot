extends Node2D

const Downsketch = preload("../addons/tunnelx/editing/downsketch.gd")
var _lines := PackedVector2Array()
var _view := Rect2()

func _ready() -> void:
	%sketches._list.item_selected.connect(_clear)

func _clear() -> void:
	if not _lines.is_empty():
		_lines.clear()
		queue_redraw()

func _process(_delta: float) -> void:
	if not _lines.is_empty() and _view != owner._image_view():
		_clear()

func _draw() -> void:
	if not _lines.is_empty():
		draw_multiline(_lines, Color("ff609c"), 1.25, true)

func _preview(op: Downsketch) -> void:
	var avg := op._average()
	_view = owner._image_view()
	var pixels := get_viewport_rect().size / _view.size
	for p in op._detail.paths:
		if p.style == "centreline":
			continue
		var previous: Vector2 = (avg * p.points[0] - _view.position) * pixels
		for i in range(1, p.points.size()):
			var point: Vector2 = (avg * p.points[i] - _view.position) * pixels
			_lines.append(previous)
			_lines.append(point)
			previous = point
	queue_redraw()

func _command(id: int) -> void:
	if id != 6:
		_clear()
	var row: TreeItem = %sketches._list.get_selected()
	var op := Downsketch.new()
	if not op._match(owner.document, row.get_metadata(0).doc if row else null):
		%Status.text = op._error
		return
	var matches := "%d matched legs" % op._matches.size()
	match id:
		6:
			var outside := op._outside()
			if op._error:
				%Status.text = op._error
				return
			%CentrelineVisible.button_pressed = true
			owner._clear_selection()
			owner._selected.assign(outside)
			owner._publish_selection()
			%Status.text = "%s · %d cuts · %d outside legs selected" % [matches, op._cuts, outside.size()]
		7:
			_preview(op)
			%Status.text = "Preview Down Sketch · %s · %s" % [row.get_metadata(0).title, matches]
		11:
			var menu: PopupMenu = %Import.get_popup()
			var start := Time.get_ticks_msec()
			var edit := op._import(menu.is_item_checked(8), menu.is_item_checked(9), menu.is_item_checked(10))
			if not edit._added and not edit._after:
				%Status.text = "No downsketch changes · " + matches
				return
			owner._commit_topology("Import Down Sketch", edit)
			%Status.text = "%d paths imported · %s · %.1f s" % [
				edit._added.size(), matches, (Time.get_ticks_msec() - start) * 0.001]
