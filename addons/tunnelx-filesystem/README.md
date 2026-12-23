# TunnelXFilesystem

Instance `filesystem.tscn` in a Godot 4.7 scene. The addon uses Godot's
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
