extends MeshInstance3D

const Pointer = preload("../rendering/pointer.gd")
const QUAD := [Vector2(-1,-1), Vector2(1,-1), Vector2(1,1),
		Vector2(-1,-1), Vector2(1,1), Vector2(-1,1)]
var _flashes := {}
var _dirty := false
var _epoch := 0
var _surface := ImmediateMesh.new()

func _ready() -> void:
	var ink := ShaderMaterial.new()
	ink.shader = preload("marks.gdshader")
	material_override = ink
	mesh = _surface
	set_process(false)

func _flash(id: int, points: PackedVector3Array) -> void:
	var now := Time.get_ticks_msec()
	if not _flashes:
		_epoch = now
	_flashes[id] = {"points": points, "start": now}
	_dirty = true
	set_process(true)

func _clear() -> void:
	_flashes.clear()
	_surface.clear_surfaces()
	_dirty = false
	set_process(false)

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	for id in _flashes.keys():
		if now - _flashes[id].start >= 1000:
			_flashes.erase(id)
			_dirty = true
	if not _flashes:
		_clear()
		return
	material_override.set_shader_parameter("now", (now - _epoch) * 0.001)
	if not _dirty:
		return
	_dirty = false
	_surface.clear_surfaces()
	material_override.set_shader_parameter("gold", true)
	_surface.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	_surface.surface_set_color(Color("ffcd15"))
	for flash in _flashes.values():
		var points: PackedVector3Array = flash.points
		for i in range(0, points.size(), 2):
			_line(points[i], points[i+1], 2.5, (flash.start - _epoch) * 0.001)
	_surface.surface_end()

func _line(a: Vector3, b: Vector3, width: float, start: float) -> void:
	_surface.surface_set_normal((b - a).normalized())
	_surface.surface_set_uv2(Vector2.ZERO)
	for corner in QUAD:
		_surface.surface_set_uv(Vector2(corner.y * width, start))
		_surface.surface_add_vertex(a if corner.x < 0 else b)

func _cursors(samples: Dictionary, key: int, floor_y: float) -> void:
	_surface.clear_surfaces()
	var drawing := false
	for player in samples:
		var sample: Dictionary = samples[player]
		if sample.drawing != key:
			continue
		if not drawing:
			_surface.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			drawing = true
		_surface.surface_set_color(Pointer._ink(player))
		var tip: Vector3 = sample.position
		if not sample.height_known:
			tip.y = floor_y
		if sample.has("anchor"):
			var anchor: Vector3 = sample.anchor
			if not sample.height_known:
				anchor.y = floor_y
			_line(anchor, tip, 1.5, 0)
		_surface.surface_set_normal(Vector3.UP)
		_surface.surface_set_uv(Vector2.ZERO)
		for corner in QUAD:
			_surface.surface_set_uv2(corner)
			_surface.surface_add_vertex(tip)
	if drawing:
		_surface.surface_end()
