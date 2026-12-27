extends RefCounted

# Translate only tracked, unchanged originals. The receiving machine can
# independently use its checkout if it resolves to precisely the same URL.
var _root := ""
var _base := ""
var _fixtures := ""

func _init(root: String, base: String, fixtures: String) -> void:
	if root.is_absolute_path() and DirAccess.dir_exists_absolute(root.path_join(".git")):
		_root = root.simplify_path().trim_suffix("/") + "/"
	if base.begins_with("https://") and base.length() > 8:
		_base = base.trim_suffix("/") + "/"
	if fixtures == "res://tests/" or fixtures == "res://tests":
		_fixtures = "res://tests/"

func _allowed(url: String) -> bool:
	if url.length() > 1024:
		return false
	var relative: String
	if _fixtures and url.begins_with(_fixtures):
		relative = url.trim_prefix(_fixtures)
		if "?" in relative:
			return false
	elif _base and url.begins_with(_base):
		relative = url.trim_prefix(_base)
	else:
		return false
	var path := relative.get_slice("?", 0)
	if relative != path:
		if not relative.begins_with(path + "?id="):
			return false
		var pin := relative.trim_prefix(path + "?id=")
		if pin.length() != 40 or not pin.is_valid_hex_number(false):
			return false
	if not path.ends_with(".xml"):
		return false
	for part in path.split("/"):
		var decoded := part.uri_decode()
		if not part or part.begins_with(".") or decoded.uri_encode() != part:
			return false
		if decoded.strip_edges() != decoded or "/" in decoded or "\\" in decoded or "%" in decoded:
			return false
	return true

func _publish(source: String) -> String:
	if _allowed(source):
		return source
	if not _root or not _base or not source.begins_with(_root):
		return ""
	var path := source.trim_prefix(_root)
	var parts := PackedStringArray()
	for part in path.split("/"):
		parts.append(part.uri_encode())
	var url := _base + "/".join(parts)
	if not _allowed(url):
		return ""
	var lines := []
	if OS.execute("git", ["-C", _root, "rev-parse", "HEAD"], lines) != OK:
		return ""
	var revision: String = lines[0].strip_edges()
	if OS.execute("git", ["-C", _root, "cat-file", "-e", revision + ":" + path]) != OK \
			or OS.execute("git", ["-C", _root, "diff", "--quiet", revision, "--", path]) != OK:
		return ""
	url += "?id=" + revision
	return url if _allowed(url) else ""

func _resolve(url: String) -> String:
	if _root and _base and url.begins_with(_base) and _allowed(url) and "?id=" in url:
		var path := _root + url.trim_prefix(_base).get_slice("?", 0).uri_decode()
		if _publish(path) == url:
			return path
	return url
