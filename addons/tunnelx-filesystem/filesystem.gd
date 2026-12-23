class_name TunnelXFilesystem
extends Node

const _CACHE := "user://tunnelx-filesystem/"
var _pending := {}

func fetch(path: String, refresh: bool = false) -> Dictionary:
	if not _remote(path):
		if FileAccess.file_exists(path):
			return _result(OK, path)
		return _result(ERR_FILE_NOT_FOUND, "", "File not found: " + path)

	# Keep the extension for consumers such as Image.load(). No remote
	# path components are used as local directory names.
	var ext := path.get_slice("?", 0).get_slice("#", 0).get_extension()
	var target := _CACHE + path.sha256_text()
	if ext.is_valid_identifier() and ext.length() <= 12:
		target += "." + ext
	if not refresh and FileAccess.file_exists(target):
		return _result(OK, target)
	if _pending.has(path):
		var pending: Dictionary = _pending[path]
		while pending.is_empty():
			await get_tree().process_frame
		return pending.duplicate()

	var job := {}
	_pending[path] = job
	var result := await _download(path, target)
	if result.error == ERR_CANT_CONNECT:
		# Retry a dropped connection once, sharing the retry with other readers.
		result = await _download(path, target)
	job.merge(result)
	_pending.erase(path)
	return result

func list_directory(path: String) -> Dictionary:
	var entries := []
	if not _remote(path):
		var directory := DirAccess.open(path)
		if not directory:
			return {"error": DirAccess.get_open_error(), "entries": [], "message": "Cannot open " + path}
		for name in directory.get_directories():
			entries.append({"name": name, "path": path.path_join(name), "is_directory": true})
		for name in directory.get_files():
			entries.append({"name": name, "path": path.path_join(name), "is_directory": false})
	else:
		var url := path.trim_suffix("/") + "/"
		var result := await fetch(url, true)
		if result.error != OK:
			return {"error": result.error, "entries": [], "message": result.message}
		entries = _links(url, FileAccess.get_file_as_string(result.path))
	return {"error": OK, "entries": entries, "message": ""}

static func _remote(path: String) -> bool:
	return path.begins_with("https://") or path.begins_with("http://")

static func _result(error: int, path: String, message := "") -> Dictionary:
	return {"error": error, "path": path, "message": message}

func _download(url: String, target: String) -> Dictionary:
	var err := DirAccess.make_dir_recursive_absolute(_CACHE)
	if err != OK:
		return _result(err, "", "Cannot create download cache")
	var temp := target + ".%d-%d.part" % [OS.get_process_id(), Time.get_ticks_usec()]
	var request := HTTPRequest.new()
	add_child(request)
	request.timeout = 60
	request.download_file = temp
	err = request.request(url)
	if err != OK:
		request.queue_free()
		return _result(err, "", "Cannot start download: " + error_string(err))
	var response: Array = await request.request_completed
	request.queue_free()
	var message := ""
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		err = ERR_CANT_CONNECT if response[0] in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR] else FAILED
		message = "Download failed (Godot result %d)" % response[0]
	elif response[1] != 200:
		err = ERR_FILE_NOT_FOUND if response[1] == 404 else FAILED
		message = "HTTP %d" % response[1]
	else:
		err = DirAccess.rename_absolute(temp, target)
		if err == OK:
			return _result(OK, target)
		message = "Cannot store download: " + error_string(err)
	if FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	return _result(err, "", message)

# Apache, SVN and cgit /plain/ use different markup around the same
# anchors. Only expose direct children. Decode names, keep URLs escaped.
static func _links(url: String, html: String) -> Array:
	var anchor := RegEx.create_from_string("""(?i)<a\\s+[^>]*?\\bhref\\s*=\\s*["']([^"']+)["']""")
	var prefix := url.substr(url.find("/", url.find("://") + 3))
	var children := {}
	for match_link in anchor.search_all(html):
		var href := match_link.get_string(1).xml_unescape()
		if href.begins_with(url):
			href = href.trim_prefix(url)
		elif href.begins_with(prefix):
			href = href.trim_prefix(prefix)
		href = href.trim_prefix("./")
		var item := href.trim_suffix("/")
		if "/" in item or "?" in item or "#" in item or ":" in item:
			continue
		var name := item.uri_decode()
		if name in ["", ".", ".."] or "/" in name or "\\" in name:
			continue
		children[href] = {"name": name, "path": url + href, "is_directory": href.ends_with("/")}
	return children.values()
