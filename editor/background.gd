extends VBoxContainer

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Scan = preload("../addons/tunnelx/editing/scan.gd")

var _active: Sketch.Stroke
var _directory := ""
var _file := ""
var _loaded := false
var _texture: ImageTexture
var _size := Vector2.ZERO
var _frames := {}
var _colour_frames := {}
@onready var _page: MeshInstance3D = %Scan
@onready var _images: OptionButton = %Images

func _reset(directory: String) -> void:
	_loaded = false
	_active = null
	_directory = directory
	_file = ""
	_texture = null
	_page.material_override.set_shader_parameter("scan", null)
	_page.hide()
	_frames.clear()
	_colour_frames.clear()
	_images.clear()
	$Filename.text = ""

func _index(doc: Sketch) -> void:
	_frames.clear()
	_colour_frames.clear()
	for path in doc.paths:
		if path._area_signal == "frame":
			var scan := Scan.new()
			if scan._read(doc, path):
				_frames[path] = scan
			elif scan._name.is_empty() and "<subsetattr" in path._frame_xml:
				_colour_frames[path] = %subs._mappings(path._frame_xml)
	if _active:
		_display(_active)

func _list(view: Rect2) -> void:
	_images.clear()
	var selected := -1
	var names := {}
	for path in _colour_frames:
		_images.add_item("Subset colours %d" % _colour_frames[path].size())
		_images.set_item_metadata(_images.item_count - 1, path)
	for path in _frames:
		var scan: Scan = _frames[path]
		var bounds := Rect2(path.points[0], Vector2.ZERO)
		for p in path.points:
			bounds = bounds.expand(p)
		if path != _active and not view.intersects(bounds, true):
			continue
		var label := scan._name.right(35)
		names[label] = names.get(label, 0) + 1
		if names[label] > 1:
			label += " (%d)" % names[label]
		var index := _images.item_count
		_images.add_item(label)
		_images.set_item_metadata(index, path)
		_images.get_popup().set_item_tooltip(index, scan._name)
		if path == _active:
			selected = index
	_images.select(selected)
	if selected == -1:
		_images.text = "Select Image" if _images.item_count else "No images in view"

func _load_image(filename: String) -> bool:
	if filename and filename == _file and _texture:
		return true
	if not filename:
		return false
	var image := Image.new()
	if image.load(filename) != OK:
		return false
	_size = image.get_size()
	image.generate_mipmaps()
	_texture = ImageTexture.create_from_image(image)
	_page.material_override.set_shader_parameter("scan", _texture)
	_file = filename
	return true

func _display(path: Sketch.Stroke) -> bool:
	_loaded = false
	_active = path
	_page.hide()
	$Filename.text = ""
	if not _frames.has(path):
		return false
	var scan: Scan = _frames[path]
	var filename := scan._resolve(_directory)
	if not _load_image(filename):
		$Filename.text = "Image unavailable\n" + scan._name
		return false
	_loaded = true
	$Filename.text = scan._name
	scan._pixels = _size
	var centre := scan._origin + (_size * 0.5 / scan._down).rotated(scan._angle)
	var x := Vector3(cos(scan._angle), 0, sin(scan._angle))
	var y := Vector3(-x.z, 0, x.x)
	_page.transform = Transform3D(Basis(x * _size.x, -y * _size.y, Vector3.UP).scaled(Vector3.ONE * (0.1 / scan._down)),
			Vector3(centre.x, 0, centre.y) * 0.1)
	_visibility()
	return true

func _visibility() -> void:
	_page.visible = _loaded \
			and %ShowBackground.button_pressed and not %SketchViewport/SketchWorld._detail
