extends Node

# One open drawing, independent of which row is selected for downsketch import.
# The editor keeps its per-sketch restoration data in this same dictionary.
var _state: Dictionary

func _init(doc: RefCounted, title: String) -> void:
	_state = {"doc": doc, "title": title, "file": "", "history": UndoRedo.new()}

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _state.has("history"):
		# UndoRedo isn't reference counted. Clearing it can emit version_changed
		# when the active editor or another sketch has already been released.
		var history: UndoRedo = _state.history
		history.set_block_signals(true)
		history.free()
