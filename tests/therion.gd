extends SceneTree

const Reader = preload("../addons/tunnelx/xml/reader.gd")
const Writer = preload("../addons/tunnelx/xml/writer.gd")
const Ties = preload("../addons/tunnelx/editing/wall_connections.gd")

func _initialize():
	call_deferred("_run")

func _run():
	var args := OS.get_cmdline_user_args()
	_geometry()
	_boulders()
	if args.is_empty():
		await _open_drawing()
		print("Wall splits, endpoint reuse, obstruction, repeat application and project parsing OK")
		quit()
		return
	assert(args.size()>=2)
	var scene = load("res://editor/Main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var panel = scene.get_node("%sketches")
	var menu = scene.get_node("%Import")
	var rows = panel._list.get_root()
	var old = rows.get_child_count()
	# The standalone scene has already dispatched the command-line file.
	assert(menu.get_node("Replacement").visible)
	assert(menu._project._scraps.size()==97)
	assert(menu._project._joins.size()==65)
	menu.get_node("Replacement").hide()
	menu.get_node("Replacement").file_selected.emit(args[1])
	var prompt = menu.get_node("ProjectImages")
	assert(prompt.visible)
	if args.size()>2:
		prompt.custom_action.emit("images")
		menu.get_node("References").hide()
		menu.get_node("References").dir_selected.emit(args[2])
	else:
		prompt.hide()
		prompt.confirmed.emit()
	menu.get_node("Report").hide()
	print(scene.get_node("%Status").text)
	assert(rows.get_child_count()==old+98)
	assert(panel._master==panel._editing.get_metadata(0).source_node)
	var sums := {}
	var connections := 0
	var tested := 0
	var rocks := 0
	var left := 0
	var frames := 0
	var master = scene.document
	for i in range(old,old+98):
		var row = rows.get_child(i)
		var state = row.get_metadata(0)
		assert(state.history._unsaved and not state.file)
		var doc = state.doc
		var name = "user://therion-test-"+str(OS.get_process_id())+"-"+str(i)+".xml"
		assert(Writer._save(doc,name)==OK)
		var copy = Reader.new().read(name)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(name))
		assert(copy and copy.paths.size()==doc.paths.size())
		if i==old:continue
		var legs := 0
		for j in doc.paths.size():
			var p = doc.paths[j]
			var q = copy.paths[j]
			assert(q.points==p.points and q.style==p.style and q._symbols==p._symbols)
			assert(q._label.get("text","")==p._label.get("text",""))
			if p.style=="centreline":
				legs+=1
				assert(q.tail==p.tail and q.head==p.head)
			if p._area_signal=="frame":
				frames+=1
				assert(q._frame_xml.contains(".png"))
			var key = "symbol" if p._symbols else ("neighbour" if p._label.get("arrow",false) else "label") if p._label else p.style
			sums[key]=sums.get(key,0)+1
		assert(legs>0)
		var plan := Ties.new()
		plan._plan(copy)
		var edit := plan._edit(copy)
		rocks += plan._rocks._joined
		left += plan._rocks._remaining
		if edit._added:
			connections+=plan._hits.size()
			tested+=1
			edit._apply(copy)
			var repeat_plan := Ties.new()
			repeat_plan._plan(copy)
			assert(repeat_plan._edit(copy)._added.is_empty(),state.title)
			for p in copy.paths:
				assert(p.points.size()>=2 and copy.positions[p.start]==p.points[0] and copy.positions[p.finish]==p.points[-1])
		if "diamond-" in state.title:
			panel._show_source(state.source_node,true)
			scene._switch_sketch(row)
			var op := preload("../addons/tunnelx/editing/downsketch.gd").new()
			assert(op._match(master,doc))
			assert(scene.get_node("%PlanSymbols")._missing.is_empty())
			var before = Writer._encode(doc)
			assert(menu.get_popup().get_item_index(13) == -1)
			menu.get_popup().id_pressed.emit(14)
			assert(Writer._encode(doc)!=before)
			var imported = await op._import(true,false,false)
			assert(imported and imported._added.size()==doc.paths.size()-legs)
			scene._reverse(false)
			assert(Writer._encode(doc)==before)
			print("Diamond apply, Down Sketch and undo OK")
	assert(sums.neighbour==130 and sums.label==249 and sums.symbol==314)
	assert(frames==(91 if args.size()>2 else 0))
	print(rocks," invisible boulder links, ",left," groups left")
	print("98 reopened · ",sums," · ",connections," station ties across ",tested," scraps")
	scene.queue_free()
	await process_frame
	quit()

func _geometry():
	var doc = preload("../addons/tunnelx/document/sketch.gd").new()
	var positions = [Vector2.ZERO,Vector2(10,0),Vector2(20,0),Vector2(-5,-6),Vector2(25,-6),
		Vector2(0,6),Vector2(25,6),Vector2(9,3),Vector2(11,3)]
	for i in positions.size():
		doc.positions[i]=positions[i]
	for line in [[0,1,"centreline"],[1,2,"centreline"],[3,4,"wall"],[5,6,"estwall"],[7,8,"pitchbound"]]:
		var p=doc._new_path()
		p.start=line[0]
		p.finish=line[1]
		p.style=line[2]
		p.points=PackedVector2Array([positions[p.start],positions[p.finish]])
		doc._append_path(p)
	doc._finish_edit()
	var plan=Ties.new()
	plan._plan(doc)
	assert(plan._hits.size()==5 and plan._skipped==1)
	assert(doc.paths.size()==5)
	plan._edit(doc)._apply(doc)
	assert(doc.paths.size()==14 and doc.positions.size()==13)
	var again=Ties.new()
	again._plan(doc)
	assert(again._hits.is_empty())
	var project=preload("../addons/tunnelx/therion/project.gd").new()
	var filename="user://therion-parser-%d.th"%OS.get_process_id()
	var file=FileAccess.open(filename,FileAccess.WRITE)
	file.store_string("""survey here
scrap cave -projection plan
point 1 2 label -text "Two words"
endscrap
scrap other -projection extended
endscrap
endsurvey
""")
	file.close()
	project._read(filename)
	assert(project._scraps.size()==1 and project._scraps["here/cave"]._points[0][-1]=="Two words")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(filename))

func _open_drawing() -> void:
	var scene = load("res://addons/tunnelx/editor/Editor.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var file_menu: PopupMenu = scene.get_node("%File").get_popup()
	assert(file_menu.get_item_text(file_menu.get_item_index(6)) == "Open th2…")
	file_menu.id_pressed.emit(6)
	var picker: FileDialog = scene.get_node("%OpenTherion")
	assert(picker.visible and picker.filters[0].begins_with("*.th2") and picker.filters[1].begins_with("*.th "))
	var filename := "user://scope-%d.th" % OS.get_process_id()
	var drawing := filename + "2"
	var file := FileAccess.open(filename, FileAccess.WRITE)
	file.store_string("survey example\ninput " + drawing.get_file() + "\nendsurvey\n")
	file.close()
	file = FileAccess.open(drawing, FileAccess.WRITE)
	file.store_string("scrap hall -projection plan\nendscrap\n")
	file.close()
	picker.hide()
	picker.file_selected.emit(drawing)
	var menu = scene.get_node("%Import")
	assert(menu._project._scraps.has("example/hall"))
	assert(menu.get_node("Replacement").visible)
	menu.get_node("Replacement").hide()
	menu.get_node("Replacement").canceled.emit()
	assert(menu._project == null)
	for path in [drawing,filename]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	scene.queue_free()
	await process_frame

func _boulders() -> void:
	var doc = preload("../addons/tunnelx/document/sketch.gd").new()
	# The left edge of the first rock needs a new node. The second must
	# connect to that rock. An intervening pitch isolates the third.
	var shapes := [
		[Vector2(0,0),Vector2(0,20)],
		[Vector2(6,5),Vector2(4,5),Vector2(4,7),Vector2(6,7),Vector2(6,5)],
		[Vector2(10,6),Vector2(8,5),Vector2(8,7),Vector2(10,6)],
		[Vector2(20,6),Vector2(18,5),Vector2(18,7),Vector2(20,6)],
		[Vector2(15,-10),Vector2(15,30)]]
	for i in shapes.size():
		var p = doc._new_path()
		p.style = "wall" if i == 0 else ("pitchbound" if i == 4 else "detail")
		p.points = PackedVector2Array(shapes[i])
		p.start = doc.positions.size()
		p.finish = p.start if p.style == "detail" else p.start+1
		doc.positions[p.start] = p.points[0]
		doc.positions[p.finish] = p.points[-1]
		doc._append_path(p)
	doc._finish_edit()
	var plan := Ties.new()
	plan._plan(doc)
	var edit := plan._edit(doc)
	assert(plan._rocks._joined == 2 and plan._rocks._remaining == 1)
	assert(plan._rocks._blocked(Vector2.ZERO,Vector2(10,0),Vector2(5,0),Vector2(20,0)))
	assert(plan._rocks._blocked(Vector2.ZERO,Vector2(10,0),Vector2(5,-1),Vector2(5,1)))
	edit._apply(doc)
	var ties = doc.paths.filter(func(p):return p.style == "invisible")
	assert(ties.size() == 2)
	assert(ties[0].points[0].distance_to(ties[0].points[1]) == 4)
	assert(ties[1].points[0].distance_to(ties[1].points[1]) == 2)
	var again := Ties.new()
	again._plan(doc)
	assert(again._edit(doc)._added.is_empty())
