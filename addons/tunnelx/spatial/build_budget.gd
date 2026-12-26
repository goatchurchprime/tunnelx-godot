extends RefCounted

# A single deadline covers every staged layer. Observe the document from
# before the first yield, including sketches we have not yet started.
const _SLICE_US := 2000
var _tree: SceneTree
var _deadline: int
var _dirty := false
var _cancelled := false
var _tasks := PackedInt64Array()
var _group := -1
var _snapshots := []

func _init(tree: SceneTree, sources: Array) -> void:
	_tree = tree
	_deadline = Time.get_ticks_usec() + _SLICE_US
	for source in sources:
		source.tree_exiting.connect(_cancel)
		source._state.doc.geometry_committed.connect(_invalidate)

func _cancel() -> void:
	_cancelled = true

func _invalidate(_paths, _removed, _faces, _moved) -> void:
	_dirty = true

func _next_frame() -> bool:
	await _tree.process_frame
	_deadline = Time.get_ticks_usec() + _SLICE_US
	return not (_dirty or _cancelled)

# All workers operate on private inputs. Let them finish even on cancellation.
func _wait(id: int, group := false) -> void:
	while not (WorkerThreadPool.is_group_task_completed(id) if group else WorkerThreadPool.is_task_completed(id)):
		await _next_frame()
	if group:
		WorkerThreadPool.wait_for_group_task_completion(id)
		_group = -1
	else:
		WorkerThreadPool.wait_for_task_completion(id)
		_tasks.remove_at(_tasks.find(id))

# Freeing the host mid-frame drops suspended GDScript functions. Reap any
# tasks still owned by this build even if those functions never resume.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for id in _tasks:
			WorkerThreadPool.wait_for_task_completion(id)
		if _group != -1:
			WorkerThreadPool.wait_for_group_task_completion(_group)
		for faces in _snapshots:
			for face in faces:
				face.free()
