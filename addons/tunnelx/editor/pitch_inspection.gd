extends Node2D

const Sketch = preload("../document/sketch.gd")
const Levels = preload("../spatial/pitch_levels.gd")
const INK := {"Drop": "#087b47", "Reversed": "#cc2027", "Crossing": "#e47500",
		"Uncertain": "#687482", "Label differs": "#8e31b3"}
const ROUTES := ["#005cd6", "#d04900"]
const SIDES := ["Lip", "Whiskers"]
const EPS := 1.0 # 10 cm in drawing units
var _doc: Sketch
var _levels: Levels
var _cases := {}
var _names := {}
var _routes := [{}, {}]
var _stations := [{}, {}]
var _step := 0
var _last := []
var _summary := ""
@onready var _report: RichTextLabel = %Z/Report

func _ready() -> void:
	%Z/Inspect.toggled.connect(_report.set_visible)
	_report.tooltip_text = "Label warning above 1 m or 20% of the label, whichever is greater. Grey includes unpaired edges and sectors without a station route."

func _clear() -> void:
	if _doc:
		_doc.geometry_committed.disconnect(_invalidate)
	_doc = null
	_levels = null
	_cases.clear()
	_names.clear()
	_last.clear()
	_step = 0
	_report.text = ""
	_routes = [{}, {}]
	_stations = [{}, {}]
	hide()

func _invalidate(_paths, _removed, _faces, _moved) -> void:
	_clear()

func _process(_delta: float) -> void:
	var active: bool = %Z/Inspect.button_pressed and %Z.is_visible_in_tree() and %sketches._editing != null \
			and owner.document != null and not owner._plan_pending
	if _doc and (not active or _doc != owner.document):
		_clear()
	if not active:
		return
	if not _doc:
		_load(owner.document)
	visible = not owner.world._detail
	if not visible:
		_last.clear()
		return
	var pixel: Vector2 = %Coordinates._pixel
	var selected: int = owner._selected.back() if owner._selected else -1
	var view := [owner.camera.transform, owner.camera.size, get_viewport_rect().size,
			%Z._enabled, %Z._limits, owner.world._tolerance, pixel, selected]
	if view == _last:
		return
	var moved := _last.is_empty() or view.slice(0, 6) != _last.slice(0, 6)
	_last = view
	var hover := _nearest(owner._point(pixel)) if pixel.is_finite() else 0
	if not hover and _cases.has(selected + 1) and %Z._path(_doc.paths[selected]):
		hover = selected + 1
	if hover != _step or _report.text.is_empty():
		_focus(hover)
		queue_redraw()
	elif moved:
		queue_redraw()

func _load(doc: Sketch) -> void:
	_doc = doc
	_doc.geometry_committed.connect(_invalidate)
	_levels = Levels.new()
	_levels._inspect = true
	_levels._build(doc, doc._areas)
	var labels := {}
	var pattern := RegEx.create_from_string("(?i)^([pc])\\s*([0-9]+(?:[.,][0-9]+)?)\\s*m?$")
	for path in doc.paths:
		if path.style == "centreline":
			if path.tail:
				_names[path.start] = path.tail
			if path.head:
				_names[path.finish] = path.head
		elif path.style == "connective" and path._label:
			var label := String(path._label.get("text", "")).strip_edges()
			var hit := pattern.search(label)
			if hit:
				for node in [path.start, path.finish]:
					labels.get_or_add(node, {})[label] = hit.get_string(2).replace(",", ".").to_float()
	var counts := {}
	for p in doc.paths:
		if p.style != "pitchbound":
			continue
		var step := p._index + 1
		var notes: Dictionary = labels.get(p.start, {}).duplicate()
		notes.merge(labels.get(p.finish, {}))
		var info := _classify(step, notes)
		_cases[step] = info
		counts[info.kind] = counts.get(info.kind, 0) + 1
	var key := PackedStringArray()
	for kind in INK:
		key.append("[color=%s]●[/color] %s %d" % [INK[kind], kind, counts.get(kind, 0)])
	_summary = "   ".join(key)

func _classify(step: int, notes: Dictionary) -> Dictionary:
	var info := {"kind":"Uncertain", "notes":notes, "reason":"Needs two distinct filled areas."}
	if not _levels._copies.has(-step) or not _levels._copies.has(step):
		return info
	if not _levels._drops.has(step):
		info.reason = "Missing elevation."
		return info
	for key in [step, -step]:
		var edge: Sketch.OnePath = _levels._copies[key]
		for node in [edge.pnstart, edge.pnend]:
			if not node._routes:
				info.reason = "No station route on the %s side. Using ordinary Z." % ("lip" if key > 0 else "whisker")
				return info
	var drop: Vector2 = _levels._drops[step]
	info.reason = ""
	if minf(drop.x, drop.y) < -EPS and maxf(drop.x, drop.y) > EPS:
		info.kind = "Crossing"
	elif minf(drop.x, drop.y) < -EPS:
		info.kind = "Reversed"
	elif maxf(drop.x, drop.y) <= EPS:
		info.reason = "No resolved drop (within 0.1 m)."
	else:
		info.kind = "Drop"
		if notes.size() == 1:
			var expected: float = notes.values()[0]
			if absf((drop.x + drop.y) * 0.05 - expected) > maxf(1.0, expected * 0.2):
				info.kind = "Label differs"
	return info

func _nearest(point: Vector2) -> int:
	var radius: float = owner.camera.size * 70.0 / %Plan.size.y
	var best := 0
	var distance := radius * radius
	for path in %Coordinates._nearby(_doc, point, radius):
		if path.style != "pitchbound" or not %subs._matches(path):
			continue
		var curve: PackedVector2Array = %Z._clip(path, path._curve(owner.world._tolerance))
		for i in range(1, curve.size()):
			var d := point.distance_squared_to(Geometry2D.get_closest_point_to_segment(point, curve[i-1], curve[i]))
			if d < distance:
				distance = d
				best = path._index + 1
	return best

# Walk the actual predecessor links, only for the pitch under inspection.
# A surveyed node or a zero-distance winner supplies the whole value.
func _trace(key: int, side: int) -> void:
	var edge: Sketch.OnePath = _levels._copies[key]
	for end in [edge.pnstart, edge.pnend]:
		var sources: Array = end._routes.keys()
		sources.sort()
		for source in sources:
			if end._routes[source].distance == 0:
				sources = [end.id if _levels._graph.surveyed.has(end.id) else source]
				break
		for source in sources:
			var node: Sketch.OnePathNode = end
			while node.id != source:
				var route = node._routes[source]
				var step: int = absi(_levels._path_steps[route.via._index])
				_routes[side][step] = true
				node = _levels._graph._nodes[route.predecessor]
			_stations[side][_levels._originals[source]] = true

func _focus(step: int) -> void:
	_step = step
	_routes = [{}, {}]
	_stations = [{}, {}]
	if not step:
		_report.text = _summary + "\n\nHover over a pitch or right-click to select it.\n[color=#005cd6]● Lip[/color]    [color=#d04900]● Whisker side[/color]"
		return
	var info: Dictionary = _cases[step]
	var report := "[color=%s]●[/color] %s   %s" % [INK[info.kind], info.kind, " / ".join(info.notes.keys())]
	if info.reason:
		report += "\n" + info.reason
	if _levels._drops.has(step):
		var d: Vector2 = _levels._drops[step] * 0.1
		report += "\nDrop   %.1f → %.1f m" % [d.x, d.y]
		if info.notes.size() == 1:
			report += "   Δ %+.1f m" % [(d.x + d.y) * 0.5 - info.notes.values()[0]]
	for side in 2:
		var key := step if side == 0 else -step
		if not _levels._copies.has(key) or not _levels._copies.has(-key):
			continue
		_trace(key, side)
		var groups := {}
		for node in _stations[side]:
			var station: String = _names.get(node, "#%d" % node)
			var split := station.rfind(".") + 1
			groups.get_or_add(station.left(split), []).append(station.substr(split))
		var names := PackedStringArray()
		for prefix in groups:
			names.append(prefix + ", ".join(groups[prefix]))
		var heights := ""
		if _levels._banks.has(key):
			var z: Vector2 = _levels._banks[key] * 0.1
			heights = "%.1f → %.1f m" % [z.x + %Z._offset, z.y + %Z._offset]
		report += "\n[color=%s]● %s[/color]   %s\n%s" % [ROUTES[side], SIDES[side], heights,
				",  ".join(names).replace("[", "[lb]") if names else "No station route"]
	var shared := 0
	for id in _stations[0]:
		if _stations[1].has(id):
			shared += 1
	if shared:
		report += "\n%d stations shared by both sides" % shared if shared != 1 else "\n1 station shared by both sides"
	_report.text = report

func _draw() -> void:
	if not _doc:
		return
	var scale_px: float = %Plan.size.y / (10.0 * owner.camera.size)
	var origin: Vector2 = owner.camera.unproject_position(Vector3.ZERO)
	var project := Transform2D(0, Vector2.ONE * scale_px, 0, origin)
	for step in _cases:
		var path := _doc.paths[step - 1]
		if not %subs._matches(path):
			continue
		var curve: PackedVector2Array = %Z._clip(path, path._curve(owner.world._tolerance))
		if curve.size() >= 2:
			draw_polyline(project * curve, Color(INK[_cases[step].kind]), 3.0, true)
	if not _step:
		return
	for side in 2:
		var colour := Color(ROUTES[side])
		for key in _routes[side]:
			var path := _doc.paths[key - 1]
			var points := project * path._curve(owner.world._tolerance)
			var width := 7.0 if side == 0 and _routes[1].has(key) else 3.0
			draw_polyline(points, Color.WHITE, width + 2.0, true)
			draw_polyline(points, colour, width, true)
	var font := ThemeDB.fallback_font
	var occupied: Array[Rect2] = []
	for side in 2:
		var colour := Color(ROUTES[side])
		for id in _stations[side]:
			var at: Vector2 = project * _doc.positions[id]
			var radius := 8.0 if side == 0 and _stations[1].has(id) else 5.0
			draw_circle(at, radius + 1, Color.WHITE)
			draw_circle(at, radius, colour)
			if radius == 8 or not _names.has(id) or %PlanStations.visible:
				continue
			var label := preload("plan_stations.gd")._short_name(_doc, _names, id)
			var size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			for offset in [Vector2(9,-19), Vector2(9,3), Vector2(-size.x-9,-19), Vector2(-size.x-9,3)]:
				var box := Rect2(at + offset, size)
				if not get_viewport_rect().encloses(box) or occupied.any(func(other): return box.intersects(other)):
					continue
				occupied.append(box.grow(2))
				draw_rect(box.grow(2), Color.WHITE)
				draw_string(font, box.position + Vector2(0, font.get_ascent(13)), label,
						HORIZONTAL_ALIGNMENT_LEFT, -1, 13, colour)
				break
	var selected := _doc.paths[_step - 1]
	var line := project * selected._curve(owner.world._tolerance)
	draw_polyline(line, Color.WHITE, 6.0, true)
	draw_polyline(line, Color(INK[_cases[_step].kind]), 3.5, true)
