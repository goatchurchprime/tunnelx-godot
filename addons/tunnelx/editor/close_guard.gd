extends ConfirmationDialog

# Opt in once per desktop application. The editor may be hidden in a SubViewport.
static func install(editor: Node) -> void:
	var prompt = new()
	prompt._editor = editor
	editor.get_tree().root.add_child.call_deferred(prompt)

var _editor: Node
var _previous: bool

func _ready() -> void:
	if not is_instance_valid(_editor) or not _editor.is_inside_tree():
		queue_free()
		return
	name = "ConfirmQuit"
	title = "Are you sure?"
	dialog_text = "Unsaved changes and unfinished drawing input will be lost.\nCancel to return and save your work."
	ok_button_text = "Quit without saving"
	exclusive = true
	var tree := get_tree()
	_previous = tree.auto_accept_quit
	tree.auto_accept_quit = false
	tree.root.close_requested.connect(_request_close)
	confirmed.connect(tree.quit)
	_editor.tree_exiting.connect(_detach)

func _detach() -> void:
	if not is_inside_tree(): # The root is already shutting down.
		return
	var tree := get_tree()
	tree.root.close_requested.disconnect(_request_close)
	tree.auto_accept_quit = _previous
	queue_free()

func _request_close() -> void:
	if visible:
		return
	if not _has_work():
		get_tree().quit()
		return
	popup_centered()
	get_cancel_button().grab_focus()

func _has_work() -> bool:
	if _editor._draft or _editor._unfinished_input():
		return true
	var editing = _editor.get_node("%sketches")._editing
	for source in _editor.get_node("%OpenSketches").get_children():
		var state: Dictionary = source._state
		if state.get("recovery") or (state.has("history") and state.history._unsaved):
			return true
		# The live draft supersedes the snapshot made when switching away.
		if state.get("draft") and (not editing or state.doc != _editor.document):
			return true
	return false
