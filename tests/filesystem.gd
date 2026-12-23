extends SceneTree

const Filesystem = preload("res://addons/tunnelx-filesystem/filesystem.gd")
const _ROOT := "https://example.invalid/scans/"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var fs := preload("res://addons/tunnelx-filesystem/filesystem.tscn").instantiate()
	root.add_child(fs)
	var file: Dictionary = await fs.fetch("res://tests/network.xml")
	assert(file.error == OK and file.path == "res://tests/network.xml")
	assert((await fs.fetch("user://no-such-file.xml")).error == ERR_FILE_NOT_FOUND)
	var local: Dictionary = await fs.list_directory("res://tests")
	assert(local.error == OK)
	assert(local.entries.any(func(entry): return entry.path == file.path and not entry.is_directory))
	assert((await fs.list_directory("user://no-such-folder")).error != OK)
	var links := Filesystem._links(_ROOT, """
		<li><a href="../">parent</a></li>
		<li><a href="2007%2319/">wallet</a></li>
		<td><a href="plan%201.jpg">plan</a></td>
		<li><a href='/scans/a.xml'>drawing</a></li>
		<a href="https://example.invalid/scans/a.xml">duplicate</a>
		<a href="?C=N;O=D">sort</a><a href="https://other.invalid/f">other</a>
		<a href="/outside/">outside</a><a href="x%2Fy">path</a>
	""")
	assert(links.size() == 3)
	assert(links[0] == {"name":"2007#19", "path":_ROOT + "2007%2319/", "is_directory":true})
	assert(links[1].name == "plan 1.jpg" and not links[1].is_directory)
	assert(links[2].path == _ROOT + "a.xml")
	print("Filesystem local reads and Apache, SVN and cgit listing formats passed")
	quit()
