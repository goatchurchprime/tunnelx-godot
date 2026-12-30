extends Node2D

const Downsketch = preload("../editing/downsketch.gd")
var _wall_preview := false
var _lines := PackedVector2Array()
var _view := Rect2()

func _ready() -> void:
	%sketches._list.item_selected.connect(_clear)

func _clear() -> void:
	_wall_preview = false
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
	var source := op._detail
	if op._detail == owner.document:
		# The reverse match maps the editable sketch into the selected one.
		# Draw the selected sketch back in the editor's coordinates.
		source = op._base
		avg = avg.affine_inverse()
	_view = owner._image_view()
	var pixels := get_viewport_rect().size / _view.size
	for p in source.paths:
		var previous: Vector2 = (avg * p.points[0] - _view.position) * pixels
		for i in range(1, p.points.size()):
			var point: Vector2 = (avg * p.points[i] - _view.position) * pixels
			_lines.append(previous)
			_lines.append(point)
			previous = point
	queue_redraw()

func _command(id: int) -> void:
	if id not in [6, 12]:
		_clear()
	var row: TreeItem = %sketches._list.get_selected()
	var op := Downsketch.new()
	var source = row.get_metadata(0).doc if row else null
	# Find joins selects paths on the lower sketch with the master selected.
	if id == 12 and source:
		op._match(source, owner.document)
	elif not op._match(owner.document, source) and id == 7 and source and source != owner.document:
		# Only the master side of the matcher indexes abbreviated survey names.
		op = Downsketch.new()
		op._match(source, owner.document)
	if op._error:
		%Status.text = op._error
		return
	var matches := "%d matched legs" % op._matches.size()
	match id:
		6, 12:
			var selection := op._joins() if id == 12 else op._outside()
			if op._error:
				%Status.text = op._error
				return
			owner._show_layer(0)
			owner._clear_selection()
			owner._selected.assign(selection)
			owner._publish_selection()
			if id == 12:
				%Status.text = "%s · %d centreline joins selected" % [matches, selection.size()]
			else:
				%Status.text = "%s · %d cuts · %d outside legs selected" % [matches, op._cuts, selection.size()]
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

func _connections(apply: bool) -> void:
	_clear()
	var plan := preload("../editing/wall_connections.gd").new()
	plan._plan(owner.document)
	if apply and plan._hits:
		owner._commit_topology("Connect centreline to walls",plan._edit(owner.document))
	else:
		_view = owner._image_view()
		var pixels := get_viewport_rect().size / _view.size
		_wall_preview = true
		for hit in plan._hits:
			_lines.append((owner.document.positions[hit.station]-_view.position)*pixels)
			_lines.append((hit.point-_view.position)*pixels)
		queue_redraw()
	%Status.text = "%s %d connections · %d sides skipped" % ["Applied" if apply else "Previewing",
		plan._hits.size(),plan._skipped]
