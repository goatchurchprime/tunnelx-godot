extends Window

var _session
@onready var _switches := {"centrelines": %Lines, "areas": %Areas, "depth": %Depth,
		"labels": %Labels, "symbols": %Symbols, "stations": %Stations, "nearby_scans": %Nearby}

var _centre := Vector3.ZERO
var _yaw := 0.0
var _pitch := 0.75
var _master: Node
var _anchor: Node
var _sources: Node
var _preset := []
var _distance := 1000.0
var _sketches
var _local_layer: Node
var _local_sample := {}
var _revision := 0
var _station_revision := 0

# OpenSketches belongs to the plan editor in both desktop hosts. Local
# sketches have no collaboration key, so match those by document identity.
func _plan_pointer() -> void:
	var editor = _sources.get_parent()
	if not editor.has_method("_plan_cursor"):
		return
	var session = editor.get_node("Collaboration")
	if session._slot:
		%SpatialView.set_remote_cursor(session._slot, editor.cursor_sample())
	var target: Node
	if not session._active:
		for layer in %SpatialView._layers:
			if layer._doc == editor.document:
				target = layer
				break
	var sample: Dictionary = editor._plan_cursor(0) if target else {}
	if target == _local_layer and sample == _local_sample:
		return
	if is_instance_valid(_local_layer) and _local_layer != target:
		_local_layer.get_node("Cursors")._clear()
	_local_layer = target
	_local_sample = sample
	if target:
		target.get_node("Cursors")._cursors({1: sample} if sample else {}, 0, target._floor_z * 0.1)

func _process(_delta: float) -> void:
	if visible and is_instance_valid(_sources):
		%ShareDisplay.disabled = _session._connected.is_empty()
		# The plan can unload a source while this window is open.
		for i in range(1, %Master.item_count):
			var source = %Master.get_item_metadata(i)
			if not is_instance_valid(source) or not source.is_inside_tree():
				_refresh()
				break
		_plan_pointer()
		_update_nearby()
		var master: Node = _sketches._master
		if master and (master._state.doc.paths.is_empty() or (_preset and master._state.doc.get_instance_id() not in _preset)):
			master = null
		if master != _master:
			_refresh()
		if %BySubset.button_pressed != _sketches._by_subset:
			%BySubset.set_pressed_no_signal(_sketches._by_subset)
			_area_materials()
		var changed := false
		for row in %Layers.get_root().get_children():
			var layer = row.get_metadata(0)
			if is_instance_valid(layer) and layer.visible != layer._source._state.shown:
				layer.visible = layer._source._state.shown
				row.set_checked(0, layer.visible)
				changed = true
		if changed:
			%SpatialView._mask()
			_show_layers()
			_pose() # Recompute clipping when another player reveals distant geometry.
	if _revision == %SpatialView._revision or not %Layers.get_root():
		return
	_revision = %SpatialView._revision
	if _station_revision != %SpatialView._station_revision:
		_station_revision = %SpatialView._station_revision
		%Overlay._reset()
	for row in %Layers.get_root().get_children():
		var layer = row.get_metadata(0)
		if not is_instance_valid(layer):
			row.free()
			continue
		row.set_text(1, "%d / %d segments" % [layer._drawn, layer._leg_ids.size()] if layer.visible and %Lines.button_pressed else "—")
		row.set_text(2, "%d without Z" % layer._without_z)
	_pose()

func _ready() -> void:
	close_requested.connect(hide)
	%ShareDisplay.pressed.connect(_share_display)
	%Refresh.pressed.connect(_refresh)
	%PitchCurtains.toggled.connect(_refresh.unbind(1))
	%Fit.pressed.connect(func(): _fit(%SpatialView._bounds()))
	%Plan.pressed.connect(func():
		_yaw = 0.0
		_pitch = PI / 2
		_pose())
	%Nearby.toggled.connect(func(_enabled):
		_scan_key.clear()
		_update_nearby())
	%Sheet.item_selected.connect(_highlight_sheet)
	%ShowScan.pressed.connect(_toggle_scan)
	%HideAllScans.pressed.connect(_hide_all_scans)
	%Areas.toggled.connect(_show_layers.unbind(1))
	%Lines.toggled.connect(_show_layers.unbind(1))
	%BySubset.toggled.connect(func(enabled):
		_sketches._choose_area_colour(enabled)
		_area_materials())
	%Depth.toggled.connect(_show_layers.unbind(1))
	%Labels.toggled.connect(func(enabled):
		%SpatialView.get_node("Labels").visible = enabled and %Areas.button_pressed
		%Overlay.queue_redraw())
	%Symbols.toggled.connect(func(enabled):
		for layer in %SpatialView._layers:
			layer.get_node("Symbols").visible = enabled and %Areas.button_pressed)
	%Stations.toggled.connect(func(enabled):
		if enabled:
			%Lines.button_pressed = true
		%Overlay._reset())
	%Canvas.mouse_exited.connect(func(): %Overlay._hover(Vector2.INF))
	%Measure.toggled.connect(func(enabled):
		if enabled:
			%Lines.button_pressed = true
		%Overlay._reset())
	%Canvas.gui_input.connect(_navigate)
	%Layers.set_column_expand_ratio(0, 3)
	%Layers.item_edited.connect(_toggle)
	%Layers.item_activated.connect(func():
		var row: TreeItem = %Layers.get_selected()
		if row:
			_fit(row.get_metadata(0)._bounds))
	%Master.item_selected.connect(func(index):
		_sketches._choose_master(%Master.get_item_metadata(index))
		_refresh())

func _share_display() -> void:
	if not visible or _session._connected.is_empty():
		return
	var flags := {}
	for field in _switches:
		flags[field] = _switches[field].button_pressed
	_session._broadcast({"kind": "display_3d", "flags": flags})
	%Status.text = "Sent 3D display settings to peers."

func _apply_display(sender: int, flags: Dictionary) -> void:
	if not visible or not is_instance_valid(_sources) or %Measure.button_pressed:
		return
	# Apply once. In particular, toggling Stations by hand also turns Lines on.
	for field in _switches:
		_switches[field].set_pressed_no_signal(flags[field])
	_show_layers()
	_update_nearby()
	%Status.text = "Applied 3D display settings from P%d." % sender

func _open(sources: Node, preset: Array) -> void:
	var session = sources.get_parent().get_node("Collaboration")
	if _session != session:
		if is_instance_valid(_session):
			_session._display_3d_received.disconnect(_apply_display)
		_session = session
		_session._display_3d_received.connect(_apply_display)
	%ShareDisplay.disabled = _session._connected.is_empty()
	# A preset must not keep unloaded drawings alive.
	_preset = preset.map(func(doc): return doc.get_instance_id())
	_sketches = sources.get_parent().get_node("%sketches")
	%BySubset.set_pressed_no_signal(_sketches._by_subset)
	_sources = sources
	show()
	grab_focus()
	_refresh()
	var detail: AABB = %SpatialView._bounds(true, _master)
	_fit(detail if detail.size != Vector3.ZERO else %SpatialView._bounds())

func _refresh() -> void:
	var sources := []
	%Master.clear()
	%Master.add_item("None")
	%Master.set_item_metadata(0, null)
	for source in _sources.get_children():
		if _preset and source._state.doc.get_instance_id() not in _preset:
			continue
		if source._state.doc.paths.is_empty():
			continue
		sources.append(source)
		%Master.add_item(source._state.title)
		%Master.set_item_metadata(sources.size(), source)
	_master = _sketches._master
	if _master not in sources:
		_master = null
	%Master.select(sources.find(_master) + 1)
	var next_anchor: Node = _master
	if not next_anchor and sources:
		next_anchor = sources.front()
	var refit: bool = next_anchor != _anchor and (not is_instance_valid(_anchor) or not next_anchor
			or not _anchor._state.doc._can_overlay(next_anchor._state.doc))
	_anchor = next_anchor
	var previous: PackedFloat64Array = %SpatialView._origin
	%SpatialView._pitch_preview = %PitchCurtains.button_pressed
	%SpatialView._rebuild(sources, _master)
	var remask := false
	for layer in %SpatialView._layers:
		layer.get_node("Symbols").visible = %Symbols.button_pressed
		if layer.visible != layer._source._state.shown:
			layer.visible = layer._source._state.shown
			remask = true
	if remask:
		%SpatialView._mask()
	var origin: PackedFloat64Array = %SpatialView._origin
	if next_anchor and previous != origin and not next_anchor._state.doc._within_range(previous):
		refit = true
	if not refit and previous.size() == 3 and origin.size() == 3:
		_centre += Vector3(previous[0] - origin[0], previous[2] - origin[2], origin[1] - previous[1])
	var bounds: AABB = %SpatialView._bounds(false)
	%Layers.clear()
	%Layers.create_item()
	for layer in %SpatialView._layers:
		var row: TreeItem = %Layers.create_item(%Layers.get_root())
		row.set_metadata(0, layer)
		row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		row.set_checked(0, layer.visible)
		row.set_editable(0, true)
		row.set_text(0, layer._source._state.title)
		row.set_custom_color(0, layer._colour.darkened(0.48))
		row.set_tooltip_text(0, layer._source._state.file)
		row.set_text(2, "%d without Z" % layer._without_z)
		row.set_tooltip_text(2, "Paths without Z are shown 1 m below the lowest known height, or 1 m below the view origin if all are unknown.")
	_show_layers()
	_pose()
	if refit or (previous.is_empty() and not origin.is_empty()):
		_fit(%SpatialView._bounds())
	elif bounds.size == Vector3.ZERO:
		%Status.text = "No visible geometry. Show a drawing and refresh."

func _toggle() -> void:
	var row: TreeItem = %Layers.get_edited()
	var layer = row.get_metadata(0)
	layer.visible = row.is_checked(0)
	_sketches._choose_shown(layer._source, layer.visible)
	%SpatialView._mask()
	_show_layers()
	_pose()

func _area_materials() -> void:
	for layer in %SpatialView._layers:
		layer.get_node("Areas").material_override.set_shader_parameter("by_depth", not %BySubset.button_pressed)
	%Overlay._invalidate()

func _show_layers() -> void:
	_scan_key.clear()
	%SpatialView.get_node("Labels").visible = %Areas.button_pressed and %Labels.button_pressed
	%Labels.disabled = not %Areas.button_pressed
	%Symbols.disabled = not %Areas.button_pressed
	_area_materials()
	%Overlay._reset()
	for row in %Layers.get_root().get_children():
		var layer = row.get_metadata(0)
		layer.get_node("Centreline").visible = %Lines.button_pressed
		layer.get_node("Centreline").material_override.set_shader_parameter("by_depth", %Depth.button_pressed)
		for child in ["Areas", "Paths", "Connectives", "Gold"]:
			layer.get_node(child).visible = %Areas.button_pressed
		layer.get_node("Symbols").visible = %Areas.button_pressed and %Symbols.button_pressed
		row.set_text(1, "%d / %d segments" % [layer._drawn, layer._leg_ids.size()] if layer.visible and %Lines.button_pressed else "—")

func _fit(bounds: AABB) -> void:
	if bounds.size == Vector3.ZERO:
		%Status.text = "No visible geometry. Show a drawing and refresh."
		return
	_centre = bounds.get_center()
	# A newly shown native window has not laid out its containers yet.
	var aspect := 1.0
	if %Canvas.size.x > 0 and %Canvas.size.y > 0:
		aspect = %Canvas.size.x / %Canvas.size.y
	var basis: Basis = %Camera.basis
	var width := basis.x.abs().dot(bounds.size)
	var height := basis.y.abs().dot(bounds.size)
	%Camera.size = maxf(1.0, maxf(height, width / aspect) * 1.08)
	_pose()

func _pose() -> void:
	%Overlay._invalidate()
	var basis := Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, -_pitch)
	var bounds: AABB = %SpatialView._bounds()
	# Orthographic depth only has to enclose visible geometry. Hidden
	# drawings and a distant old orbit centre must not degrade precision.
	var half_depth := bounds.size.dot(basis.z.abs()) * 0.5 + 10.0
	_distance = maxf(100.0, bounds.size.length() * 2.0)
	var camera_depth := (bounds.get_center() - _centre).dot(basis.z) + half_depth
	%Camera.transform = Transform3D(basis, _centre + basis.z * camera_depth)
	%Camera.far = half_depth * 2.0
	%Status.text = "  Drag to orbit   ·   Middle/right drag to pan   ·   Wheel to zoom   ·   Double-click geometry to centre orbit   ·   %.1f m vertical span" % %Camera.size

func _navigate(event: InputEvent) -> void:
	var scale: float = %Camera.size / maxf(1.0, %Canvas.size.y)
	var basis: Basis = %Camera.basis
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click and event.pressed:
			%Overlay._press = Vector2.INF
			_pick(event.position, scale)
		elif %Measure.button_pressed or %Stations.button_pressed:
			%Overlay._click(event)
		return
	if event is InputEventMouseMotion:
		if event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			_centre -= (basis.x * event.relative.x - basis.y * event.relative.y) * scale
		elif event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_yaw -= event.relative.x * 0.007
			_pitch = clampf(_pitch + event.relative.y * 0.007, -PI / 2, PI / 2)
		else:
			if %Stations.button_pressed:
				%Overlay._hover(event.position)
			if %Nearby.button_pressed:
				_hover_sheet(event.position)
			return
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var delta: Vector2 = event.position - %Canvas.size * 0.5
		var before: float = %Camera.size
		%Camera.size = clampf(before * (0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25), 0.5, _distance * 3)
		_centre += (basis.x * delta.x - basis.y * delta.y) * scale * (1.0 - %Camera.size / before)
	else:
		return
	_pose()

# Work relative to the current focus plane. A double-click can hit either
# a triangle or a thin line, even when no passage surface has been drawn.
func _pick(pixel: Vector2, scale: float) -> void:
	var basis: Basis = %Camera.basis
	var delta: Vector2 = pixel - %Canvas.size * 0.5
	var focus := _centre + (basis.x * delta.x - basis.y * delta.y) * scale
	var nearest := INF
	var target := Vector3.ZERO
	for layer in %SpatialView._layers:
		if not layer.visible:
			continue
		var local: Vector3 = focus - layer.position
		var bounds: AABB = layer._bounds
		var depth := (bounds.get_center() - focus).dot(basis.z) + bounds.size.length() * 0.5 + 1.0
		var origin := local + basis.z * depth
		if bounds.grow(scale * 5.0).intersects_ray(origin + layer.position, -basis.z) == null:
			continue
		for child in ["Areas", "Paths", "Centreline"]:
			var root: MeshInstance3D = layer.get_node(child)
			if not root.visible:
				continue
			for item in [root] + root.get_children():
				if not item.mesh or not item.visible:
					continue
				if item.mesh.get_aabb().grow(scale * 5.0).intersects_ray(origin, -basis.z) == null:
					continue
				var points: PackedVector3Array = item.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
				if child == "Areas":
					for i in range(0, points.size(), 3):
						var hit = Geometry3D.ray_intersects_triangle(origin, -basis.z, points[i], points[i + 1], points[i + 2])
						if hit != null:
							var z := (local - Vector3(hit)).dot(basis.z)
							if z < nearest:
								nearest = z
								target = hit + layer.position
				else:
					for i in range(0, points.size(), 2):
						var a := points[i] - local
						var b := points[i + 1] - local
						var line := (b - a).slide(basis.z)
						var t := clampf(-a.dot(line) / line.length_squared(), 0, 1) if line.length_squared() > 1e-10 else float(b.dot(basis.z) > a.dot(basis.z))
						var hit := a.lerp(b, t)
						var z := -hit.dot(basis.z)
						if z < nearest and hit.slide(basis.z).length_squared() <= 25 * scale * scale:
							nearest = z
							target = focus + hit
	if is_finite(nearest):
		_centre = target
		if %Nearby.button_pressed and not %Measure.button_pressed:
			%Overlay._reset()
		_pose()
	else:
		%Status.text = "No visible passage or line here. Double-click closer to the drawing."

var _scan_key := []
var _candidates := []

func _update_nearby() -> void:
	var focus := _centre if %Nearby.button_pressed else Vector3.ZERO
	if %Nearby.button_pressed and %Stations.button_pressed and not %Measure.button_pressed and %Overlay._picks:
		focus = %Overlay._picks[0].point
	var key := [focus, %SpatialView._revision, _sketches._editing]
	for layer in %SpatialView._layers:
		key.append(layer._source._state.get("scan_revision", 0) if is_instance_valid(layer._source) else -1)
	if key == _scan_key:
		return
	# Panning usually leaves the same sheets in the same distance bands.
	# Keep their meshes and the open dropdown intact while that is true.
	var matches := {}
	for layer in %SpatialView._layers:
		if %Nearby.button_pressed and layer.visible and is_instance_valid(layer._source):
			matches[layer] = layer._nearby_scans(focus - layer.position)
		if is_instance_valid(layer._source):
			for id in layer._source._state.get("scans", {}):
				matches.get_or_add(layer, {}).get_or_add(id, INF)
	var same := _scan_key.slice(1) == key.slice(1)
	_scan_key = key
	if same:
		var count := 0
		for nearby in matches.values():
			count += nearby.size()
		if count == _candidates.size() and _candidates.all(func(item):
			var distance: float = matches.get(item.layer, {}).get(item.id, INF)
			return matches.get(item.layer, {}).has(item.id) and is_finite(distance) == is_finite(item.distance) and (distance <= 15.0) == (item.distance <= 15.0)):
			return
	var last: Dictionary = _candidates[%Sheet.selected] if %Sheet.selected >= 0 else {}
	_candidates.clear()
	%Sheet.clear()
	for layer in %SpatialView._layers:
		var outlines = layer.get_node("ScanOutlines")
		for child in outlines.get_children():
			child.free()
		var nearby: Dictionary = matches.get(layer, {})
		for id in nearby:
			# A loaded scan can be far away, have no station, or belong to
			# a hidden sketch. Keep its controls without adding an outline.
			if not is_finite(nearby[id]):
				var data: Dictionary = layer._source._state.scans[id]
				_candidates.append({"layer": layer, "id": id, "distance": INF, "ink": null,
					"lines": PackedVector3Array(), "label": data.name})
				continue
			var sheet: Dictionary = layer._sheets[id]
			var lines: PackedVector3Array = layer._scan_outline(id)
			if not lines:
				continue
			var ink := MeshInstance3D.new()
			ink.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			ink.material_override = layer.get_node("Paths").material_override.duplicate()
			ink.mesh = layer._lines(lines, Color.WHITE)
			outlines.add_child(ink)
			_candidates.append({"layer": layer, "id": id, "distance": nearby[id], "ink": ink,
				"lines": lines, "label": sheet.name + "    ·    " + sheet.anchor})
	_candidates.sort_custom(func(a, b): return a.distance < b.distance)
	var selected := 0
	var loaded := 0
	var local_count := 0
	for i in _candidates.size():
		var item: Dictionary = _candidates[i]
		var title: String = item.layer._source._state.title
		var checked: bool = item.layer._source._state.get("scans", {}).has(item.id)
		if checked:
			loaded += 1
		if is_finite(item.distance):
			local_count += 1
		%Sheet.add_item(("✓  " if checked else "") + item.label + "    ·    " + title)
		if last and last.layer == item.layer and last.id == item.id:
			selected = i
	%ScanBar.visible = %Nearby.button_pressed or loaded > 0
	%ScanBar/Count.text = ("%d nearby   ·   " % local_count if %Nearby.button_pressed else "") + "%d loaded" % loaded
	%HideAllScans.disabled = loaded == 0
	%Sheet.disabled = _candidates.is_empty()
	if _candidates.is_empty():
		%Sheet.text = "Double-click a centreline to set the focus, or pick a station."
		%ShowScan.text = "Show scan"
		%ShowScan.disabled = true
		return
	%Sheet.select(selected)
	_highlight_sheet(selected)

func _highlight_sheet(index: int) -> void:
	for i in _candidates.size():
		var item: Dictionary = _candidates[i]
		if not is_instance_valid(item.ink):
			continue
		var colour := Color("51a9f5") if item.distance <= 15.0 else Color("39618b")
		item.ink.material_override.albedo_color = Color("95efff") if index == i else colour
	var choice: Dictionary = _candidates[index]
	var active: bool = _sketches._editing and _sketches._editing.get_metadata(0).doc == choice.layer._doc
	var loaded: bool = choice.layer._source._state.get("scans", {}).has(choice.id)
	%ShowScan.text = "Hide scan" if loaded else "Show scan"
	%ShowScan.disabled = not loaded and not active
	%ShowScan.tooltip_text = "Uncheck this scan in plan and 3D" if loaded else (
		"Load this sheet in plan and 3D" if active else "Edit this sketch in the plan to load its scans.")

func _hover_sheet(pixel: Vector2) -> void:
	var best := 6.0
	var hit := -1
	for i in _candidates.size():
		var item: Dictionary = _candidates[i]
		if not is_instance_valid(item.layer):
			continue
		var points: PackedVector3Array = item.lines
		for j in range(0, points.size(), 2):
			var a: Vector2 = %Camera.unproject_position(item.layer.position + points[j])
			var b: Vector2 = %Camera.unproject_position(item.layer.position + points[j + 1])
			var distance := pixel.distance_to(Geometry2D.get_closest_point_to_segment(pixel, a, b))
			if distance < best:
				best = distance
				hit = i
	if hit >= 0 and hit != %Sheet.selected:
		%Sheet.select(hit)
		_highlight_sheet(hit)

func _toggle_scan() -> void:
	if %Sheet.selected < 0:
		return
	var item: Dictionary = _candidates[%Sheet.selected]
	if not is_instance_valid(item.layer) or not is_instance_valid(item.layer._source):
		return
	var state: Dictionary = item.layer._source._state
	var editor = _sources.get_parent()
	if state.get("scans", {}).has(item.id):
		editor.get_node("%img")._hide_scans(state, [item.id])
	elif _sketches._editing and editor.document == state.doc:
		var frame = editor.document._paths_by_id.get(item.id)
		if frame and editor.get_node("%img")._frames.has(frame):
			editor.get_node("%ShowBackground").button_pressed = true
			editor._select_image(frame)
	_update_nearby()

func _hide_all_scans() -> void:
	var panel = _sources.get_parent().get_node("%img")
	for layer in %SpatialView._layers:
		if not is_instance_valid(layer._source):
			continue
		var state: Dictionary = layer._source._state
		var ids: Array = state.get("scans", {}).keys()
		if is_same(state, panel._state):
			ids.append_array(panel._requests.keys())
		if ids:
			panel._hide_scans(state, ids)
	_update_nearby()
