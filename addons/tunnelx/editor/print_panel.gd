extends VBoxContainer

const Sheet = preload("PrintPlan.tscn")
var _busy := false
var _image: Image
var _filename := ""

func _ready() -> void:
	$Centreline.toggled.connect(func(on): $Names.disabled = not on)
	$Preview.pressed.connect(_preview)
	$Resolution.item_selected.connect(_dimensions.unbind(1))
	%Plan.size_changed.connect(_dimensions)
	%PrintPreview.confirmed.connect(_choose_file)
	%PrintPreview.canceled.connect(_discard)
	%SavePNG.file_selected.connect(_save)
	%SavePNG.canceled.connect(_discard)
	_dimensions()

func _dimensions() -> void:
	var size: Vector2i = %Plan.size * $Resolution.get_selected_id()
	$Dimensions.text = "%d × %d pixels" % [size.x, size.y]

func _preview() -> void:
	if _busy or not owner.document or not %sketches._editing or owner._plan_pending:
		return
	if not $Detail.button_pressed and not $Centreline.button_pressed:
		%Status.text = "Choose Detail or Centreline to print."
		return
	var factor: int = $Resolution.get_selected_id()
	var size: Vector2i = %Plan.size * factor
	if size.x > 8192 or size.y > 8192 or size.x * size.y > 20000000:
		%Status.text = "Print image too large. Choose a lower resolution."
		return
	if DisplayServer.get_name() == "headless":
		%Status.text = "PNG preview needs a graphics display."
		return
	_busy = true
	$Preview.disabled = true
	%Status.text = "Rendering " + $Dimensions.text + "…"
	_filename = owner._title.get_basename() + ".png"
	var sheet := Sheet.instantiate() as SubViewport
	sheet.size = size
	add_child(sheet)
	sheet.get_node("Ink")._prepare(owner, $Detail.button_pressed, $Centreline.button_pressed, $Names.button_pressed, factor)
	sheet.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	_image = sheet.get_texture().get_image()
	sheet.queue_free()
	_busy = false
	$Preview.disabled = false
	if not _image or _image.is_empty():
		%Status.text = "Could not render the print image."
		return
	%PrintPreview.get_node("Page").texture = ImageTexture.create_from_image(_image)
	%PrintPreview.title = "Black and White Preview · %d × %d" % [size.x, size.y]
	%PrintPreview.popup_centered_ratio(0.9)
	%Status.text = "Print preview ready"

func _choose_file() -> void:
	%SavePNG.current_file = _filename
	%SavePNG.popup_centered_ratio(0.75)

func _save(path: String) -> void:
	if not _image:
		return
	if path.get_extension().to_lower() != "png":
		%Status.text = "Choose a filename ending in .png"
		_choose_file.call_deferred()
		return
	var result := _image.save_png(path)
	%Status.text = "Saved " + path if result == OK else "PNG export failed. " + error_string(result)
	_discard()

func _discard() -> void:
	%PrintPreview.get_node("Page").texture = null
	_image = null
