extends RefCounted

# Group zero uses the scene's existing MeshInstance. Additional groups are
# children sharing its visibility and material, including TunnelXR overrides.
const _MAX_VERTICES := 8192

class Group:
	var node: MeshInstance3D
	var parts := {}
	var count := 0

var _root: MeshInstance3D
var _limit: int
var _triangles: bool
var _material: Material
var _groups: Array[Group] = []
var _by_id := {}
var _dirty := {}
var _writes := 0

func _init(root: MeshInstance3D, limit: int, triangles := false) -> void:
	_root = root
	_limit = limit
	_triangles = triangles
	_material = root.material_override

func _sync_material() -> void:
	if _material == _root.material_override:
		return
	_material = _root.material_override
	for group in _groups:
		group.node.material_override = _material

func _remove(id: int) -> void:
	var group: Group = _by_id.get(id)
	if not group:
		return
	group.count -= group.parts[id].points.size()
	group.parts.erase(id)
	_by_id.erase(id)
	_dirty[group] = true

func _put(id: int, points: PackedVector3Array, colour: Color) -> void:
	var group: Group = _by_id.get(id)
	if group:
		_remove(id)
	if not points:
		return
	if not group or (group.count and group.count + points.size() > _MAX_VERTICES):
		group = _space(points.size())
	var part := {"points": points, "colour": colour}
	if _triangles:
		# Flat normals belong to a single face. Repacking its neighbours
		# must not require round-tripping the group through SurfaceTool.
		var normals := PackedVector3Array()
		normals.resize(points.size())
		for i in range(0, points.size(), 3):
			var normal := (points[i+2] - points[i]).cross(points[i+1] - points[i]).normalized()
			normals[i] = normal
			normals[i+1] = normal
			normals[i+2] = normal
		part.normals = normals
	group.parts[id] = part
	group.count += points.size()
	_by_id[id] = group
	_dirty[group] = true

func _space(count: int) -> Group:
	for i in range(_groups.size() - 1, -1, -1):
		var group := _groups[i]
		if not group.count or (group.parts.size() < _limit and group.count + count <= _MAX_VERTICES):
			return group
	var group := Group.new()
	if _groups.is_empty():
		group.node = _root
	else:
		group.node = MeshInstance3D.new()
		group.node.name = "Group%d" % _groups.size()
		group.node.material_override = _root.material_override
		group.node.cast_shadow = _root.cast_shadow
		_root.add_child(group.node)
	_groups.append(group)
	return group

func _flush() -> void:
	_upload(null)

func _upload(budget) -> void:
	for group: Group in _dirty:
		if budget and Time.get_ticks_usec() >= budget._deadline:
			if not await budget._next_frame():
				return
		group.node.mesh = _mesh(group)
		_writes += 1
	_dirty.clear()

func _mesh(group: Group) -> ArrayMesh:
	if not group.count:
		return null
	var points := PackedVector3Array()
	var colours := PackedColorArray()
	var normals := PackedVector3Array()
	for part in group.parts.values():
		if _triangles:
			normals.append_array(part.normals)
		points.append_array(part.points)
		var tint := PackedColorArray()
		tint.resize(part.points.size())
		tint.fill(part.colour)
		colours.append_array(tint)
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_COLOR] = colours
	if _triangles:
		data[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES if _triangles else Mesh.PRIMITIVE_LINES, data)
	return mesh
