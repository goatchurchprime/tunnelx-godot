extends Node3D

const Presentation = preload("Presentation.tscn")
const Match = preload("../geometry/centreline_match.gd")
const Sketch = preload("../document/sketch.gd")
const _COLOURS := [Color("ffbf54"), Color("51e1db"), Color("ff8bb8"), Color("b59aff")]

var _origin := PackedFloat64Array()
var _layers := []
var _has_heights := false
var _low := 0.0
var _span := 0.0

# The import matcher requires one-to-one correspondence. For display only,
# collapse repeated straight shots between the same named nodes. Keep every
# original index so coverage applies to all copies in either direction.
static func _survey(doc: Sketch) -> Dictionary:
	var survey := Sketch.new()
	survey.positions = doc.positions
	survey.surveyed = doc.surveyed
	var ids := {}
	var seen := {}
	for i in doc.paths.size():
		var p := doc.paths[i]
		if p.style != "centreline" or p._elevation_centreline:
			continue
		if p.points.size() == 2:
			var key := [p.start, p.finish, p.tail, p.head] if p.start < p.finish else [p.finish, p.start, p.head, p.tail]
			if seen.has(key):
				ids[i] = seen[key]
				continue
			seen[key] = survey.paths.size()
		ids[i] = survey.paths.size()
		survey.paths.append(p)
	return {"doc": survey, "ids": ids}

# A changed equate at a junction can leave a terminal shot unmatched.
# Only accept a unique full station name on both sides and a directed
# displacement agreeing within 5 cm. Never change either survey.
static func _ends(survey: Sketch) -> Dictionary:
	var ends := {}
	for i in survey.paths.size():
		var p := survey.paths[i]
		if not Match._eligible(p):
			continue
		for label in [p.tail, p.head]:
			ends[label] = -1 if ends.has(label) else i
	return ends

static func _terminal_matches(base: Sketch, ends: Dictionary, detail: Sketch, hits: Dictionary) -> void:
	var used := {}
	for id in hits.values():
		used[id] = true
	var tips := _ends(detail)
	for label in tips:
		var i: int = tips[label]
		var j: int = ends.get(label, -1)
		if i < 0 or j < 0 or hits.has(i) or used.has(j) or "." not in label:
			continue
		var a := detail.paths[i]
		var b := base.paths[j]
		var u := Match._vector(detail, a.start, a.finish)
		var v := Match._vector(base, b.start, b.finish)
		if (a.tail == label) != (b.tail == label):
			v = -v
		if u.distance_to(v) <= 0.5 and u.dot(v) > 0.95 * maxf(u.length_squared(), v.length_squared()):
			hits[i] = j
			used[j] = true

func _rebuild(sources: Array, master: Node) -> void:
	$Labels._reset()
	var hidden := {}
	for layer in _layers:
		if not layer.visible:
			hidden[layer._source] = true
		layer.free()
	_layers.clear()
	_has_heights = false
	_low = 0.0
	_span = 0.0
	_origin = PackedFloat64Array()
	if sources.is_empty():
		return
	var anchor: Node = master if master else sources.front()
	_origin = anchor._state.doc.offset.duplicate()
	# Compare metres in the common frame before narrowing offsets to Vector3.
	# Keep the diagnostic plane out of the survey depth scale.
	var low := INF
	var high := -INF
	for source in sources:
		var doc: Sketch = source._state.doc
		var dz := doc.offset[2] - _origin[2] if _origin.size() == 3 and doc.offset.size() == 3 else 0.0
		for height in doc.heights.values():
			var z: float = dz + height * 0.1
			low = minf(low, z)
			high = maxf(high, z)
	if is_finite(low):
		_has_heights = true
		_low = low
		_span = high - low
	# More recently opened detail drawings get first claim on shared shots.
	var order := sources.duplicate()
	order.reverse()
	if master:
		order.erase(master)
		order.append(master)
	var base := _survey(master._state.doc) if master else {}
	var ends := _ends(base.doc) if master else {}
	# In the standalone editor use its current library and per-sketch style.
	# An independent OpenSketch (e.g. XR) also works without the editor or XML styles.
	var styles := preload("../xml/symbol_styles.gd").new()
	var directory := ProjectSettings.globalize_path("res://").path_join("../tunnelx/symbols").simplify_path()
	for source in order:
		var parent: Node = source.get_parent()
		var editor := parent.owner if parent and parent.name == "OpenSketches" else null
		var plan = editor.get_node_or_null("%PlanSymbols") if editor else null
		var library_path: String = plan._styles._directory if plan else directory
		if styles._directory != library_path:
			styles._load_directory(library_path)
		var active: bool = plan != null and source._state.doc == editor.document
		styles._active = plan._styles._active if active else source._state.get("style", "base250")
		styles._mapping = plan._styles._mapping if active else source._state.get("mapping", {})
		var doc: Sketch = source._state.doc
		var offset := Vector3.ZERO
		if _origin.size() == 3 and doc.offset.size() == 3:
			# Subtract projected coordinates in double precision before narrowing.
			offset = Vector3(doc.offset[0] - _origin[0], doc.offset[2] - _origin[2], _origin[1] - doc.offset[1])
		var matches := {}
		if master == source:
			matches = base.ids
		elif master:
			var detail := _survey(doc)
			var hits := Match.match_paths(base.doc, detail.doc)
			_terminal_matches(base.doc, ends, detail.doc, hits)
			for i in detail.ids:
				if hits.has(detail.ids[i]):
					matches[i] = hits[detail.ids[i]]
		var layer := Presentation.instantiate()
		add_child(layer, true)
		var colour: Color = Color("7296bf") if source == master else _COLOURS[_layers.size() % _COLOURS.size()]
		layer._build(source, offset, matches, colour, (_low - 1.0 - offset.y) * 10.0)
		layer._annotations(styles, _low - 1.0 - offset.y)
		layer.visible = not hidden.has(source)
		_layers.append(layer)
	# All meshes share one elevation scale, fixed until the next rebuild.
	for layer in _layers:
		for child in ["Areas", "Centreline"]:
			var material: ShaderMaterial = layer.get_node(child).material_override
			material.set_shader_parameter("low", _low - layer.position.y)
			material.set_shader_parameter("span", _span)
	_mask()

func _mask() -> void:
	var covered := {}
	for layer in _layers:
		if layer.visible:
			layer._mask(covered)

func _bounds(visible_only := true, except: Node = null) -> AABB:
	var result := AABB()
	for layer in _layers:
		if layer._source == except or (visible_only and not layer.visible) or layer._bounds.size == Vector3.ZERO:
			continue
		result = result.merge(layer._bounds) if result.size != Vector3.ZERO else layer._bounds
	return result
