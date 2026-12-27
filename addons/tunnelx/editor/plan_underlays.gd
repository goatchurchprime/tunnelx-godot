extends Node3D

# Only the editing sketch participates in input and snapping.
# Keep each neighbour in its own coordinates so a new origin just moves it.
const Sketch = preload("../document/sketch.gd")
const Ink = preload("underlay.gdshader")
class _Work:
	var index := 0
	var vertices := PackedVector3Array()

var _material := ShaderMaterial.new()
var _layers := {}
var _pending := {}
var _dirty := true
var _splines := true
var _lines := 3

func _ready() -> void:
	_material.shader = Ink

func _changed(source: Node, paths_changed: bool) -> void:
	if paths_changed and _layers.has(source):
		_pending[source] = _Work.new()
	_dirty = true

func _sync() -> void:
	_dirty = false
	var active: Sketch = owner.document
	for source in %OpenSketches.get_children():
		var state: Dictionary = source._state
		var doc: Sketch = state.doc
		if (doc == active and %sketches._editing) or not state.shown or doc.paths.is_empty() \
				or not active or not active._can_overlay(doc):
			if _layers.has(source):
				_layers[source].free()
				_layers.erase(source)
				_pending.erase(source)
			continue
		if not _layers.has(source):
			var layer := MeshInstance3D.new()
			layer.material_override = _material
			layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(layer)
			_layers[source] = layer
			_pending[source] = _Work.new()
		# Subtract the survey offsets in doubles before narrowing to Vector3.
		var shift := Vector3.ZERO
		if doc.offset.size() == 3 and active.offset.size() == 3:
			shift = Vector3(doc.offset[0] - active.offset[0], 0, active.offset[1] - doc.offset[1])
		_layers[source].position = shift

func _process(_delta: float) -> void:
	if not owner.is_visible_in_tree() or not owner.document:
		return
	visible = not owner.world._detail
	if not visible:
		return
	if _dirty:
		_sync()
	var menu: PopupMenu = %Display.get_popup()
	var lines := int(menu.is_item_checked(0)) + 2 * int(menu.is_item_checked(1))
	if _lines != lines or _splines != (owner.world._tolerance != 0.0):
		_lines = lines
		_splines = owner.world._tolerance != 0.0
		for source in _layers:
			_pending[source] = _Work.new()
	if _pending.is_empty():
		return
	# Build large surveys over several frames. Publish a whole mesh at once.
	var deadline := Time.get_ticks_usec() + 2000
	var source: Node = _pending.keys()[0]
	var doc: Sketch = source._state.doc
	var work: _Work = _pending[source]
	while work.index < doc.paths.size():
		var path := doc.paths[work.index]
		work.index += 1
		if (path.style == "centreline" and not (_lines & 1)) or (path.style == "connective" and not (_lines & 2)):
			if Time.get_ticks_usec() >= deadline:
				return
			continue
		var points := path._curve() if _splines else path.points
		for i in range(1, points.size()):
			var a := points[i-1]
			var b := points[i]
			work.vertices.append(Vector3(a.x, 0, a.y) * 0.1)
			work.vertices.append(Vector3(b.x, 0, b.y) * 0.1)
		if Time.get_ticks_usec() >= deadline:
			return
	var mesh := ArrayMesh.new()
	if work.vertices:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = work.vertices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	_layers[source].mesh = mesh
	_pending.erase(source)
