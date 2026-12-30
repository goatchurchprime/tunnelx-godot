extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")

func _initialize() -> void:
	call_deferred("_run")

func _select(scene, id: int) -> void:
	scene._selected.assign([id])
	scene._publish_selection()

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	var original := Writer._encode(doc)
	assert(original == doc._source)
	var menu = scene.get_node("%Action").get_popup()
	var panel = scene.get_node("%AreaPanel")
	var choice = scene.get_node("%LineStyle")
	var field = scene.get_node("%SignalText")
	var delete = scene.get_node("%Delete")
	assert(menu.is_item_checkable(6) and not menu.is_item_checked(6))
	var pitch := -1
	var frame := -1
	var plain := -1
	var leg := -1
	for i in doc.paths.size():
		var p = doc.paths[i]
		if p.style == "centreline" and leg < 0:
			leg = i
		if p.style == "pitchbound" and pitch < 0:
			pitch = i
		if p.style == "connective" and not p._symbols and not p._label.get("style", ""):
			if p._area_signal == "frame" and (frame < 0 or "<subsetattr" in p._frame_xml):
				frame = i
			if not p._area_signal and plain < 0:
				plain = i
	_select(scene, leg)
	assert(delete.disabled)
	menu.id_pressed.emit(6)
	assert(not delete.disabled)
	var count: int = doc.paths.size()
	var stations: Dictionary = doc.surveyed.duplicate()
	delete.pressed.emit()
	assert(doc.paths.size() == count - 1)
	scene._back()
	assert(doc.surveyed == stations and Writer._encode(doc) == original)
	menu.id_pressed.emit(6)
	assert(delete.disabled)
	assert(plain >= 0)
	_select(scene, plain)
	assert(not panel.visible and choice.selected == 7)
	choice.item_selected.emit(12)
	assert(doc.paths[plain]._area_signal == "hole" and not panel.visible)
	scene._clear_selection()
	_select(scene, plain)
	assert(not panel.visible and choice.selected == 12)
	choice.item_selected.emit(7)
	assert(not panel.visible and Writer._encode(doc) == original)
	choice.item_selected.emit(15)
	var relative = scene.get_node("%RelativeValue")
	assert(panel.visible and relative.is_visible_in_tree() and not field.visible)
	relative.text = "-17.75"
	relative.focus_exited.emit()
	assert(doc.paths[plain]._z_relative == -17.75)
	scene._back()
	assert(doc.paths[plain]._z_relative == 0)
	scene._redo()
	if frame < 0:
		frame = 3
		_select(scene, frame)
		choice.item_selected.emit(16)
	else:
		_select(scene, frame)
	assert(panel.visible and choice.selected == 16 and field.text.begins_with("<sketchframe"))
	var old: String = field.text
	field.text = "<sketchframe></oops>"
	panel.get_node("FrameCommands/Copy").pressed.emit()
	assert(doc.paths[frame]._frame_xml == old)
	field.text = old.replace("</sketchframe>", '<subsetattr name="test" uppersubset="yellow2"/>\n</sketchframe>')
	panel.get_node("FrameCommands/Copy").pressed.emit()
	assert(doc.paths[frame]._frame_xml != old)
	_select(scene, plain)
	choice.item_selected.emit(16)
	panel.get_node("FrameCommands/Paste").pressed.emit()
	assert(doc.paths[plain]._frame_xml == doc.paths[frame]._frame_xml)
	scene._back()
	scene._back()
	assert(doc.paths[plain]._z_relative == -17.75)
	if pitch < 0:
		pitch = 2
		_select(scene, pitch)
		scene._change_style(3)
	_select(scene, pitch)
	var before := Writer._encode(doc)
	var upper = doc.paths[pitch]
	assert(not menu.is_item_disabled(5))
	menu.id_pressed.emit(5)
	assert(doc.paths.size() == count + 3 and doc.paths[-1] == upper)
	assert(doc.paths[-2].style == "invisible" and doc.paths[-2].points == upper.points)
	assert(doc.paths[-2]._subsets == upper._subsets)
	for i in [-4, -3]:
		var drop = doc.paths[i]
		assert(drop._area_signal == "dropdown" and drop.start != drop.finish)
		assert(drop.points[0] == drop.points[1])
	menu.id_pressed.emit(5)
	assert(doc.paths.size() == count + 4)
	scene._back()
	scene._back()
	assert(Writer._encode(doc) == before)
	scene._redo()
	var target := "user://signals.xml"
	var new_stamp := int(scene.SaveInfo._find(doc) < 0)
	scene._save_copy(target)
	var copy = Reader.new().read(target)
	assert(copy.paths.size() == count + 3 + new_stamp)
	scene._back()
	scene._back()
	var loaded_frame = copy.paths[frame - int(frame > pitch)]
	assert(loaded_frame._frame_xml == doc.paths[frame - int(frame > pitch)]._frame_xml)
	assert(copy.paths[plain - int(plain > pitch)]._z_relative == -17.75)
	assert(copy.paths[-3 - new_stamp]._area_signal == "dropdown")
	if count == 5:
		# The first Connective and the pitch share node 2 in network.xml.
		_select(scene, plain)
		scene._change_style(3)
		menu.id_pressed.emit(5)
		assert(doc.paths.size() == count + 5)
		assert(doc.paths[-2].finish == doc.paths[-5].start)
		scene._back()
		scene._back()
		# Both surveyed nodes become orphaned in this mixed selection.
		menu.id_pressed.emit(6)
		scene._selected.assign([0, 1, 2])
		scene._publish_selection()
		delete.pressed.emit()
		assert(doc.surveyed.is_empty() and not doc.positions.has(0) and not doc.positions.has(1))
		scene._back()
		assert(doc.surveyed == stations)
	print("Area signals, Pitch Undercut and Allow Delete Centrelines passed ", ProjectSettings.globalize_path(target))
	quit()
