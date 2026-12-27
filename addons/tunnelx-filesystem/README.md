# TunnelXFilesystem

Instance `filesystem.tscn` in a Godot 4.8 scene. The addon uses Godot's
HTTPRequest and local file APIs. It has no TunnelX or Rclone dependency.

```gdscript
var result := await $TunnelXFilesystem.fetch(url)
if result.error == OK:
    var bytes := FileAccess.get_file_as_bytes(result.path)
else:
    push_warning(result.message)
```

- `fetch(path: String, refresh: bool = false) -> Dictionary` returns
  `error`, `path` and `message`. Local files and cache hits can complete
  immediately. A successful fetch gives a local filename.
- `list_directory(path: String) -> Dictionary` returns `error`, `entries`
  and `message`. Each entry has `name`, `path` and `is_directory`. Web
  listings are fetched afresh and require an HTML index with links to
  direct children, such as Apache, SVN or cgit's plain view.

Use local paths or encoded HTTP(S) URLs. Public Cloudflare R2 objects work
like other HTTPS URLs. A bare bucket need not provide a directory index.
Use the returned entry path for a request, since names are decoded for display.

Downloads are keyed by URL under `user://tunnelx-filesystem/`. Requests for
the same missing URL share a download within one instance. A successful
HTTP 200 replaces the cached file. A failed refresh reports the error and
leaves any earlier copy available. There is no automatic expiry or eviction.
The cache does not establish asset authenticity.

Run `godot --headless --script tests/filesystem.gd` from the host project.
The optional live test `godot --headless --script tests/web_drawing.gd -- res://tests/network.xml`
opens Expo Upper B through Recent Files, requests its scans and checks Save As.

## Files inspector

Instance `inspector.tscn` beside the filesystem and use the same instance for
the browser and the app's requests. See `editor/main.gd` for the internal
setup and Open button wiring. The host supplies the initial directory names
and decides how to open files. Mounts are saved bookmarks within the app.

In Mounts, choose **Mount folder…** to pick a local directory, or type a
directory path or web URL and press Enter. Escape leaves the field without
mounting. Select a mount and click **Browse**, or double-click its row, to
list the contents.

Activity keeps the last 300 operations in memory, newest first. Select a row
for the full path and error details. Decode measures synchronous Image.load
separately from file access. Download forces a fresh copy. Browse shows sizes
when available locally. Cache lists completed downloads including directory
indexes. Older entries show their hash until accessed again. Removing cached
copies leaves the originals and loaded scenes alone.

On Linux run `XDG_DATA_HOME=$(mktemp -d) godot --headless --script tests/inspector.gd`
to test cache removal with an empty profile.
