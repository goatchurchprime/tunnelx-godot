extends "lamport.gd"

# Edit through the actual inline panels. A third editor reverses both
# authors' changes without ever having those paths selected.
func _run() -> void:
	scene = load("res://tests/ThreeEditors.tscn").instantiate()
	root.add_child(scene)
	scene.get_node("Delay").stop()
	for i in [1, 2]:
		await _connect(i)
		await _join(i)
	var a = scene._editors[0]
	var b = scene._editors[1]
	var c = scene._editors[2]
	var fish: bool = a.document.paths.size() == 11212
	var text_id := 9545 if fish else 1
	var symbol_id := 10508 if fish else 3
	var original := Writer._encode(a.document)
	a._selected.assign([text_id])
	a._publish_selection()
	a._write_text()
	var panel = a.get_node("%WriteTextDialog")
	panel._text.text = "New label "
	panel._text.text_changed.emit()
	a._clear_selection()
	b._selected.assign([symbol_id])
	b._publish_selection()
	b._show_symbols()
	b._change_symbols("boulders")
	var symbols: PackedStringArray = b.document.paths[symbol_id]._symbols
	assert(symbols.has("boulders"))
	await _drain()
	var edited := Writer._encode(c.document)
	for editor in scene._editors:
		assert(editor.document.paths[text_id]._label.text == "New label ")
		assert(editor.document.paths[symbol_id]._symbols == symbols)
		assert(editor.get_node("%PlanLabels")._items.has(text_id))
		assert(editor.get_node("%PlanSymbols")._items.has(symbol_id))
	assert(c.get_node("%Back").disabled)
	c.get_node("%TransferMonitor/Controls/Shared").button_pressed = true
	c._back()
	c._back()
	await _drain()
	assert(Writer._encode(a.document) == original)
	c._redo()
	c._redo()
	await _drain()
	assert(Writer._encode(b.document) == edited)
	b._selected.assign([symbol_id])
	b._publish_selection()
	b._change_symbols("")
	await _drain()
	assert(not a.document.paths[symbol_id]._symbols and not c.get_node("%PlanSymbols")._items.has(symbol_id))
	b._back()
	await _drain()
	assert(Writer._encode(c.document) == edited)
	print("Inline text, symbol assignment, Clear, personal and shared reversals converged")
	for pane in scene._editors:
		preload("plan_check.gd")._check(pane)
	quit()
