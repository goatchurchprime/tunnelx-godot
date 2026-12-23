extends VBoxContainer

const Sketch = preload("../addons/tunnelx/document/sketch.gd")
const Scan = preload("../addons/tunnelx/editing/scan.gd")

# Old survey folders subsequently assigned numbered Expo wallets.
const _WALLETS := {"1999#204entrance": "1999#13", "farfromsupport": "2012#22"}

var _request_id := 0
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
	_request_id += 1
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

func _load_image(filename: String, source := "") -> bool:
	if filename and filename == _file and _texture:
		return true
	if not filename:
		return false
	if not source:
		source = filename
		%TunnelXFilesystem._record("Disk", source, Time.get_ticks_msec(), %TunnelXFilesystem._size(filename))
	var image: Image = %TunnelXFilesystem._decode(filename, source)
	if not image:
		return false
	_size = image.get_size()
	image.generate_mipmaps()
	_texture = ImageTexture.create_from_image(image)
	_page.material_override.set_shader_parameter("scan", _texture)
	_file = filename
	return true

# Wallet names are file paths, so a literal # belongs to the path, not
# a URL fragment. Older frames omit the year or spell surveyScans differently.
func _web_scan(name: String) -> String:
	var parts := name.split("/", false)
	if not parts or "." in parts or ".." in parts or name.is_absolute_path() or ":" in name:
		return ""
	if parts[0] == "expofiles":
		parts.remove_at(0)
	if parts.size() > 1 and parts[0].to_lower() == "surveyscans":
		parts.remove_at(0)
	if parts.is_empty():
		return ""
	if parts[0].find("#") == 4 and parts[0].left(4).is_valid_int():
		parts.insert(0, parts[0].left(4))
	var root := ""
	if parts.size() > 1 and parts[0].length() == 4 and parts[0].is_valid_int():
		root = "https://expo.survex.com/expofiles/surveyscans/"
		if parts.size() > 2:
			var wallet: String = _WALLETS.get(parts[1], parts[1])
			# Some old names included a description, e.g. 2012#25-BigBoulders.
			var number := wallet.get_slice("-", 0)
			if number.begins_with(parts[0] + "#") and number.substr(5).is_valid_int():
				parts[1] = number
	elif owner._web(_directory):
		root = _directory + "/"
	else:
		return ""
	for i in parts.size():
		parts[i] = parts[i].uri_encode()
	return root + "/".join(parts)

# Try the same relative filename at each ancestor, nearest first. A broader
# mount can extend the search beyond a nested bookmark, never to another site.
func _scan_urls(name: String) -> Array[String]:
	var urls: Array[String] = []
	var first := _web_scan(name)
	if not first:
		return urls
	urls.append(first)
	var directory := _directory.trim_suffix("/") + "/"
	if not owner._web(_directory) or not first.begins_with(directory):
		return urls
	var limit := directory
	for mount in %files._roots:
		if owner._web(mount) and directory.begins_with(mount) and mount.length() < limit.length():
			limit = mount
	var relative := first.trim_prefix(directory)
	while directory != limit:
		var child := directory.trim_suffix("/")
		directory = child.get_base_dir() + "/"
		if not directory.begins_with(limit):
			break
		urls.append(directory + relative)
		# Three Counties frames often omit the scan root beside tunneldata.
		if child.get_file() == "tunneldata" and not relative.begins_with("rawscans/"):
			urls.append(directory + "rawscans/" + relative)
	return urls

func _display(path: Sketch.Stroke) -> bool:
	_request_id += 1
	var ticket := _request_id
	_loaded = false
	_active = path
	_page.hide()
	$Filename.text = ""
	if not _frames.has(path):
		return false
	var scan: Scan = _frames[path]
	var filename := "" if owner._web(_directory) else scan._resolve(_directory)
	var url := ""
	if not filename:
		var urls := _scan_urls(scan._name)
		if urls:
			$Filename.text = "Loading " + scan._name.get_file() + "…"
			owner._image_commands()
			# Only consult the cache for the current candidate. A cached
			# ancestor must never shadow a closer file.
			for candidate in urls:
				var result: Dictionary = await %TunnelXFilesystem.fetch(candidate)
				if ticket != _request_id or path != _active or not _frames.has(path):
					return false
				if result.error == OK:
					filename = result.path
					url = candidate
					break
				if result.error != ERR_FILE_NOT_FOUND or candidate == urls.back():
					$Filename.text = result.message + "\n" + scan._name
					return false
	if not _load_image(filename, url):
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
