extends "subsets.gd"

# Fishface path indices in file order. The first two share a pair of areas.
const FIRST := 3643
const PARALLEL := 3660
const LOOP := 2797
var editor
var doc
var cuts

func _add(index: int) -> void:
	editor._selected.assign([index])
	editor._publish_selection()
	var start := Time.get_ticks_usec()
	editor.get_node("%AddSubset").pressed.emit()
	print(index, " ", cuts._summary(), " in ", (Time.get_ticks_usec()-start)/1000.0, " ms")
	assert("_SubsetCut_" in doc.paths[index]._subsets)

func _capture(file: String, point: Vector2, span: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	editor.camera.focus = Vector3(point.x, 0, point.y)*0.1
	editor.camera.size = span
	editor.camera._update_pose()
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("user://" + file + ".png")

func _run() -> void:
	root.size = Vector2i(1280,800)
	editor = load("res://editor/Main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	doc = editor.document
	var panel = editor.get_node("%subs")
	var saved := Writer._encode(doc)
	var colour = editor.get_node("%Colour")
	assert(editor.get_node("%AddSubset").position.y == editor.get_node("%RemoveSubset").position.y)
	var heading = panel.get_node("Colours/ColourHeading")
	assert(heading.text == "Colour by" and absf(heading.get_rect().get_center().y - colour.get_rect().get_center().y) <= 1.0)
	assert(heading.position.x < colour.position.x and colour.text == "Subset")
	assert(not editor.has_node("Menus/Colour") and not panel.has_node("Commands/SubsetReflect"))
	assert(colour.item_count == 3 and colour.get_selected_id() == 2)
	assert(editor._area_colour == 2)
	colour.item_selected.emit(2)
	assert(editor._colours._cuts and panel._direct.is_empty())
	await _click(panel._tree, panel._items.farrazor)
	assert(editor._colours._cuts and doc.paths.all(func(p): return panel._matches(p)))
	colour.item_selected.emit(1)
	assert(not editor._colours._cuts and doc.paths.filter(func(p): return panel._matches(p)).size() == 1045)
	await _click(panel._tree, panel._items["_SubsetCut_"])
	assert(not editor._colours._cuts and colour.get_selected_id() == 1)
	colour.item_selected.emit(2)
	cuts = editor._colours._cuts
	assert(cuts and cuts._regions == 23 and cuts._open.is_empty())
	assert(doc.paths.all(func(p): return panel._matches(p)))
	assert(editor._fill.get_shader_parameter("colour_mode") == 0)
	var initial := {}
	for face in doc._areas:
		if face.effect == 0:
			initial[face._colour] = true
	print("Initial colours ",initial.size())
	assert(initial.size() == cuts._regions)
	assert(Writer._encode(doc) == saved)
	_add(FIRST)
	assert(cuts._regions == 23 and cuts._parallel == 1 and cuts._steps == 1)
	assert(doc.paths[FIRST].kaleft._colour != doc.paths[FIRST].karight._colour)
	var orange: Color = editor._mask.get_pixel(PARALLEL%256, PARALLEL>>8)
	assert(orange.g > 0.99 and orange.a < 0.01)
	await _capture("parallel", Vector2(-3590,-3340), 28)
	_add(PARALLEL)
	assert(cuts._regions == 24 and not cuts._open and cuts._steps == 0)
	await _capture("complete", Vector2(-3590,-3340), 28)
	editor._back()
	assert(cuts._regions == 23 and cuts._parallel == 1)
	editor._redo()
	assert(cuts._regions == 24 and not cuts._open)
	editor._back()
	editor._back()
	assert(Writer._encode(doc) == saved)
	_add(LOOP)
	assert(cuts._regions == 23 and cuts._steps == 17)
	await _capture("loop", Vector2(810,-2050), 70)
	# A pitch boundary near the green midpoint of the alternate route.
	_add(2811)
	assert(cuts._regions == 24 and not cuts._open)
	await _capture("loop-complete", Vector2(810,-2050), 70)
	editor._back()
	assert(cuts._steps == 17)
	_add(FIRST)
	assert(cuts._open.size() == 2 and cuts._focus == doc.paths[FIRST]._path_id)
	editor._selected.assign([LOOP])
	editor._publish_selection()
	assert(cuts._focus == doc.paths[LOOP]._path_id and cuts._steps == 17)
	assert(editor._mask.get_pixel(LOOP%256, LOOP>>8).r == 1.0)
	editor.get_node("%RemoveSubset").pressed.emit()
	assert(cuts._open.size() == 1 and cuts._steps == 1)
	var path := "user://fishface-cuts.xml"
	assert(Writer._save(doc, path) == OK)
	var copy = Reader.new().read(path)
	assert("_SubsetCut_" in copy.paths[FIRST]._subsets and "_SubsetCut_" not in copy.paths[LOOP]._subsets)
	editor._clear_subset_selection()
	assert(editor._colours._cuts == cuts and colour.get_selected_id() == 3)
	colour.item_selected.emit(1)
	assert(not editor._colours._cuts and editor._fill.get_shader_parameter("colour_mode") == 1)
	editor._back()
	editor._back()
	editor._back()
	assert(Writer._encode(doc) == saved)
	print("Fishface subset cuts passed")
	quit()
