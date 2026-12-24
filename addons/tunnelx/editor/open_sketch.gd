extends Node

# One open drawing, independent of which row is selected for downsketch import.
# The editor keeps its per-sketch restoration data in this same dictionary.
var _state: Dictionary

func _init(doc: RefCounted, title: String) -> void:
	_state = {"doc": doc, "title": title, "file": ""}
