extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		print("PNG test requires a graphics display")
		quit()
		return
	root.size = Vector2i(1280, 800)
	var editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	for i in 4:
		await process_frame
	var panel = editor.get_node("%print")
	var dialog = editor.get_node("%PrintPreview")
	var save = editor.get_node("%SavePNG")
	var pixels: Vector2i = editor.get_node("%Plan").size
	var before: PackedByteArray = editor.Writer._encode(editor.document)
	var focus: Vector3 = editor.camera.focus
	var size: float = editor.camera.size
	editor._selected.assign([0])
	editor._publish_selection()
	for factor in [1, 2]:
		panel.get_node("Resolution").select(factor - 1)
		panel.get_node("Resolution").item_selected.emit(factor - 1)
		editor.get_node("%Display").get_popup().id_pressed.emit(12)
		while panel._busy:
			await process_frame
		assert(dialog.visible and panel._image.get_size() == pixels * factor)
		assert(editor._selected == [0] and not editor.world._detail)
		assert(editor.camera.focus == focus and editor.camera.size == size)
		dialog.get_ok_button().pressed.emit()
		await process_frame
		assert(save.visible)
		var output := "user://sheet-%d.png" % factor
		save.hide()
		save.file_selected.emit(output)
		var result := Image.load_from_file(ProjectSettings.globalize_path(output))
		assert(result.get_size() == pixels * factor)
		assert(result.get_pixel(30 * factor, result.get_height() - 23 * factor).r < 0.5)
		for x in range(0, result.get_width(), 7):
			for y in range(0, result.get_height(), 7):
				var ink := result.get_pixel(x, y)
				assert(ink.r == ink.g and ink.g == ink.b)
		print("Saved ", ProjectSettings.globalize_path(output))
	panel.get_node("Detail").button_pressed = false
	panel.get_node("Preview").pressed.emit()
	while panel._busy:
		await process_frame
	assert(dialog.visible)
	assert(panel._image.save_png("user://survey.png") == OK)
	dialog.get_cancel_button().pressed.emit()
	assert(not panel._image)
	assert(before == editor.Writer._encode(editor.document))
	editor.hide()
	var viewport := SubViewport.new()
	viewport.size = Vector2i(900, 640)
	viewport.gui_embed_subwindows = true
	root.add_child(viewport)
	var embedded = load("res://addons/tunnelx/editor/Editor.tscn").instantiate()
	viewport.add_child(embedded)
	await embedded._load_file("res://tests/network.xml")
	for i in 3:
		await process_frame
	panel = embedded.get_node("%print")
	dialog = embedded.get_node("%PrintPreview")
	save = embedded.get_node("%SavePNG")
	embedded.get_node("%Display").get_popup().id_pressed.emit(12)
	while panel._busy:
		await process_frame
	assert(dialog.visible and dialog.is_embedded() and embedded._embedded_modal == dialog)
	dialog.get_ok_button().pressed.emit()
	await process_frame
	assert(save.visible and embedded._embedded_modal == save)
	save.get_cancel_button().pressed.emit()
	await process_frame
	assert(not embedded._embedded_modal and not panel._image)
	print("Print preview, PNG, selection, framing, XML and embedded dialogs passed")
	quit()
