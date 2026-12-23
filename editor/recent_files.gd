extends PopupMenu

const _HISTORY := "user://recent_drawings"
const _EXAMPLES := [
	"https://expo.survex.com/repositories/drawings/.git/plain/204/204allupperB-godotclean.xml",
	"https://expo.survex.com/repositories/drawings/.git/plain/290/fishfacerazor3.xml",
	"https://cave-registry.org.uk/svn/NorthernEngland/NC3-ThreeCounties/MarbleStepsAndLeckFell/tunneldata/BigMeanie/BigMeanie_1-sketch.xml",
]
var _recent := PackedStringArray()

func _setup() -> void:
	var popup: PopupMenu = %File.get_popup()
	reparent(popup)
	popup.add_submenu_item("Recent Files", name, 4)
	index_pressed.connect(func(index): owner._request_file(get_item_metadata(index)))
	if FileAccess.file_exists(_HISTORY):
		_recent = FileAccess.get_file_as_string(_HISTORY).split("\n", false)
	_rebuild()

func _remember(path: String) -> void:
	if path.get_extension().to_lower() != "xml":
		return
	if path in _recent:
		_recent.remove_at(_recent.find(path))
	_recent.insert(0, path)
	if _recent.size() > 10:
		_recent.resize(10)
	_rebuild()
	if DisplayServer.get_name() != "headless":
		var file := FileAccess.open(_HISTORY, FileAccess.WRITE)
		if file:
			file.store_string("\n".join(_recent))

func _rebuild() -> void:
	clear()
	var paths := _recent.duplicate()
	var local := OS.get_environment("HOME").path_join("data/cuccexpo/drawings")
	for file in ["1623-sketch.xml", "204/204allupperB-godotclean.xml", "290/fishfacerazor3.xml"]:
		var path := local.path_join(file)
		if path not in paths and FileAccess.file_exists(path):
			paths.append(path)
	for url in _EXAMPLES:
		if url not in paths:
			paths.append(url)
	for path in paths:
		var location := path.get_base_dir().get_file()
		if path.begins_with("https://") or path.begins_with("http://"):
			location = path.get_slice("/", 2)
		add_item(path.get_file() + "  —  " + location)
		set_item_metadata(item_count - 1, path)
		set_item_tooltip(item_count - 1, path)
