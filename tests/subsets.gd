extends SceneTree

const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Reader = preload("../addons/tunnelx/xml/reader.gd")

func _initialize() -> void:
	call_deferred("_run")

func _click(tree: Tree, item: TreeItem, ctrl := false) -> void:
	item.uncollapse_tree()
	tree.scroll_to_item(item)
	await process_frame
	await process_frame
	var point := tree.get_item_area_rect(item).get_center()
	assert(tree.get_item_at_position(point) == item)
	var click := InputEventMouseButton.new()
	click.position = tree.global_position + Vector2(point)
	click.global_position = click.position
	click.ctrl_pressed = ctrl
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	root.push_input(click)
	click.pressed = false
	root.push_input(click)
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 800)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var doc = scene.document
	assert(not scene.has_node("Menus/Subset") and not scene.has_node("Menus/Elevation"))
	var panel = scene.get_node("%subs")
	assert(not scene.get_node("%InverseSubset").button_pressed and not scene.get_node("%AddNewPaths").button_pressed)
	var styles = panel._styles
	var fish: bool = doc.paths.size() == 11212
	var first := "farrazor" if fish else "test wall"
	var saved := Writer._encode(doc)
	print("Tree ", panel._items.size(), " names ", panel._names.size(), " styles ", styles._choices)
	assert(panel._items[first].get_parent().get_text(0) == "_Unattributed_")
	assert(panel._items.red.get_parent() == panel._items.visiblesets)
	var index := 0
	while first not in doc.paths[index]._subsets:
		index += 1
	var path = doc.paths[index]
	scene._selected.assign([index])
	scene._publish_selection()
	var list = panel._list
	var pos := 1
	while list.get_item_metadata(pos) != first:
		pos += 1
	list.item_selected.emit(pos)
	assert(panel._direct == PackedStringArray([first]))
	assert(panel._matches(path))
	var hits: int = doc.paths.filter(func(p): return panel._matches(p)).size()
	print("Members ",hits)
	assert(hits == (1045 if fish else 1))
	scene.get_node("%InverseSubset").button_pressed = true
	assert(not panel._matches(path))
	scene.get_node("%InverseSubset").button_pressed = false
	scene.get_node("%RemoveSubset").pressed.emit()
	assert(first not in path._subsets)
	assert(scene._selected.is_empty())
	var target := "user://subset-%d.xml" % doc.paths.size()
	var removed := "user://removed-%d.xml" % doc.paths.size()
	scene._save_copy(removed)
	var copy = Reader.new().read(removed)
	assert(copy.paths[index]._subsets == path._subsets)
	scene._back()
	scene._back()
	scene._back()
	assert(Writer._encode(doc) == saved)
	scene.get_node("%ClearSubset").pressed.emit()
	await _click(panel._tree, panel._items.visiblesets)
	await process_frame
	print("Parent ",panel._direct," -> ",panel._included.size())
	assert("red" in panel._included)
	await _click(panel._tree, panel._items[first], true)
	assert(panel._direct.size() == 2 and first in panel._direct)
	scene.get_node("%Transitive").button_pressed = false
	assert("red" not in panel._included)
	scene._clear_subset_selection()
	await _click(panel._tree, panel._items.red)
	await process_frame
	scene._selected.assign([index, (index + 1) % doc.paths.size()])
	scene._publish_selection()
	scene.get_node("%AddSubset").pressed.emit()
	assert("red" in path._subsets)
	scene._set_area_colour(2)
	assert(scene._mask.get_pixel(index % 256, index >> 8).r == 0)
	assert(styles._area_colour("red", "mask") == Color("ffffff7b"))
	scene.get_node("%DetailRender").pressed.emit()
	assert(scene.world._detail)
	assert(scene._mask.get_pixel(index % 256, index >> 8).r == 0)
	scene._set_area_colour(2)
	assert(scene._mask.get_pixel(index % 256, index >> 8).r == 0)
	assert(not scene.world._detail)
	scene._save_copy(target)
	copy = Reader.new().read(target)
	assert(copy.paths[index]._subsets == path._subsets)
	scene._back()
	scene._back()
	scene._back()
	assert(Writer._encode(doc) == saved)
	scene.get_node("%AddNewPaths").button_pressed = true
	scene._draw_click(Vector2.ZERO, -1, false, false)
	scene._draw_click(Vector2(1, 1), -1, true, false)
	assert(doc.paths[-1]._subsets == PackedStringArray(["red"]))
	scene._back()
	scene._clear_subset_selection()
	var weight: Dictionary = styles._lookup(path, "lines", "wall")
	print("base250 wall ",weight.get("strokewidth")," labels ",styles._label_names())
	assert(weight.strokewidth == "0.65")
	assert(not weight.has("shadowstrokewidth"))
	panel._style.item_selected.emit(styles._choices.find("baseBW4000"))
	var outlined: Dictionary = styles._lookup(path, "lines", "wall")
	assert(outlined.shadowstrokewidth == "14.0" and outlined.shadowstrokecolour == "#ffffffff")
	panel._style.item_selected.emit(styles._choices.find("base500"))
	assert(styles._active == "base500")
	assert("label" not in styles._label_names())
	assert(scene.get_node("%SymbolPanel")._group.selected == styles._choices.find("base500"))
	assert(styles._lookup(path, "lines", "wall").strokewidth != weight.strokewidth)
	scene._selected.assign([index])
	scene._publish_selection()
	for mode in [1, 2]:
		scene._set_area_colour(mode)
		assert(scene._area_colour == mode)
	assert(Writer._encode(doc) == saved)
	if fish:
		scene._clear_selection()
		var images = scene.get_node("%Images")
		scene._list_images()
		for row in images.get_root().get_children():
			assert(not row.get_text(1).begins_with("Subset colours"))
		var mapping = scene.get_node("%sketches/Mapping")
		assert(mapping.selected == 0 and panel._mapping.size() == 67)
		mapping.item_selected.emit(1)
		assert(panel._mapping.is_empty())
		mapping.item_selected.emit(2)
		assert(panel._mapping.size() == 67)
		var frame_id: int = mapping.get_item_metadata(2)
		scene._selected.assign([doc._paths_by_id[frame_id]._index])
		scene._publish_selection()
		scene._delete_selected()
		assert(panel._mapping.is_empty() and frame_id not in doc._paths_by_id)
		scene._back()
		assert(panel._mapping.size() == 67 and mapping.get_item_metadata(mapping.selected) == frame_id)
		scene._clear_selection()
		var scan = scene.get_node("%img")._frames.keys()[0]
		scene._selected.assign([scan._index])
		scene._publish_selection()
		scene._frame_transfer(true)
		assert(panel._mapping.size() == 67 and scene.get_node("%AreaPanel")._copied == scan._frame_xml)
		scene._clear_selection()
		scene.get_node("%Update").get_popup().id_pressed.emit(1)
		scene._set_area_colour(2)
		var coloured := 0
		for face in scene._areas:
			if face._colour != styles._area_colour("default"):
				coloured += 1
		assert(coloured > 100)
		print("Mapped areas ",coloured)
		await _click(panel._tree, panel._items.red)
		assert(panel._included.size() == 1)
		scene.get_node("%Transitive").button_pressed = true
		assert(panel._included.size() == 23)
		scene._clear_subset_selection()
		scene._set_area_colour(1)
		var previous: float = scene._colours._high
		var low: float = scene._colours._low
		scene.get_node("%DetailRender").pressed.emit()
		scene.camera.focus = Vector3(187,0,-407)
		scene.camera.size = 68
		scene.camera._update_pose()
		for i in 4:
			await process_frame
		assert(not scene.world._detail)
		assert(scene._colours._high == previous and scene._colours._low == low)
		scene._sync_layers()
		assert(scene._colours._high == previous and scene._colours._low == low)
		scene._set_area_colour(1)
		assert(scene._colours._high < previous)
		assert(scene._colours._high > scene._colours._low)
		scene._set_area_colour(2)
		await _click(panel._tree, panel._items.red)
		scene._fit()
		# Pick inside a triangle from a passage excluded by the active filter.
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_RIGHT
		click.pressed = true
		click.shift_pressed = true
		for face in scene._areas:
			if face._visible or face.effect != 0 or face.triangles.is_empty():
				continue
			var t: PackedVector2Array = face.triangles
			var point := (t[0] + t[1] + t[2]) / 3.0
			click.position = scene.camera.unproject_position(Vector3(point.x, 0, point.y) * 0.1)
			if not Rect2(Vector2.ZERO, scene.get_node("%Plan").size).has_point(click.position):
				continue
			scene._inspect(click)
			if scene._selected_area >= 0 and not scene._areas[scene._selected_area]._visible:
				break
		assert(scene._selected_area >= 0 and not scene._areas[scene._selected_area]._visible)
		var members: Array = scene._membership_targets()
		assert(panel._direct == PackedStringArray(["red"]) and not members.is_empty())
		scene.get_node("%AddSubset").pressed.emit()
		assert(members.all(func(p): return "red" in p._subsets))
		scene._back()
		assert(Writer._encode(doc) == saved)
	print("Subset selection, style, membership, undo and reload passed ", ProjectSettings.globalize_path(target))
	quit()
