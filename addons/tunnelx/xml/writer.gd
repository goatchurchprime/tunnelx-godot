extends RefCounted

const Sketch = preload("../document/sketch.gd")
const HEADER = """<?xml version='1.0' encoding='us-ascii'?>

<tunnelxml tunnelversion="TunnelX Godot" tunnelproject="" tunneluser="" tunneldate="">
<sketch splined="0" locoffsetx="%s" locoffsety="%s" locoffsetz="%s" realpaperscale="1.0">
	"""
const FOOTER = "\n</sketch>\n</tunnelxml>\n"

# Write beside the destination so a failed write cannot truncate an existing drawing.
static func _save(doc: Sketch, filename: String, paths: Array = doc.paths) -> Error:
	var temp := filename + ".%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	var bytes := _encode(doc, paths)
	var written := file.store_buffer(bytes)
	file.close()
	var error := ERR_FILE_CANT_WRITE
	if written and FileAccess.get_file_as_bytes(temp) == bytes:
		error = DirAccess.rename_absolute(temp, filename)
	if error != OK:
		DirAccess.remove_absolute(temp)
	return error

# Compact session endpoints only at the XML boundary. Include staged
# paths (notably the Save marker) and preserve numeric order for Z ties.
static func _xml_nodes(paths: Array) -> Dictionary:
	var high := -1
	var fresh := {}
	for p: Sketch.OnePath in paths:
		for node in [p.start, p.finish]:
			if node >= Sketch._ID_SPACE:
				fresh[node] = true
			else:
				high = maxi(high, node)
	var ids := fresh.keys()
	ids.sort()
	for node in ids:
		high += 1
		fresh[node] = high
	return fresh

static func _encode(doc: Sketch, paths: Array = doc.paths) -> PackedByteArray:
	var imported := not doc._source.is_empty()
	var origin := ["0", "0", "0"]
	for axis in mini(3, doc.offset.size()):
		origin[axis] = String.num(doc.offset[axis], 14)
	var bytes := doc._source.slice(0, doc._header_end) if imported else (HEADER % origin).to_utf8_buffer()
	if imported and doc.offset.size() == 3:
		# A survey-only sketch may be saved before importing its first legs.
		# Preserve the exact spelling of every unchanged header attribute.
		var header := bytes.get_string_from_utf8()
		for i in 3:
			var key := "locoffset" + "xyz"[i]
			var pattern := RegEx.create_from_string("\\b" + key + """\\s*=\\s*["']([^"']*)["']""")
			var found := pattern.search(header)
			if found and found.get_string(1).to_float() != doc.offset[i]:
				header = header.left(found.get_start(1)) + origin[i] + header.substr(found.get_end(1))
				bytes = header.to_utf8_buffer()
			elif not found and doc.offset[i] != 0:
				header = header.insert(header.find("<sketch") + 7, ' %s="%s"' % [key, origin[i]])
				bytes = header.to_utf8_buffer()
	var nodes := _xml_nodes(paths)
	for i in paths.size():
		var path: Sketch.OnePath = paths[i]
		var xml := path._xml
		if i > 0:
			if xml:
				bytes.append_array(doc._source.slice(xml.gap, xml.begin))
			else:
				bytes.append_array("\n\t".to_utf8_buffer())
		bytes.append_array(_path_bytes(doc, path, nodes))
	bytes.append_array(doc._source.slice(doc._footer_start) if imported else FOOTER.to_utf8_buffer())
	return bytes

static func _path_bytes(doc: Sketch, path: Sketch.OnePath, nodes: Dictionary) -> PackedByteArray:
	var xml := path._xml
	# TunnelX puts pathcodes, station names, labels, symbols, frame settings,
	# subsets and import provenance before the first point. Keep their bytes.
	if xml and path.start == xml.start and path.finish == xml.finish and path.style == xml.style \
			and path.splined == xml.splined and path.points == xml.points \
			and doc.surveyed.get(path.start) == doc._original_z.get(path.start) \
			and doc.surveyed.get(path.finish) == doc._original_z.get(path.finish):
		return _with_codes(doc, path, xml.begin, xml.end)
	var bytes := ('<skpath from="%d" to="%d" linestyle="%s" splined="%d">' % [
		nodes.get(path.start, path.start), nodes.get(path.finish, path.finish), path.style.xml_escape(true), int(path.splined)]).to_utf8_buffer()
	if xml:
		var body := doc._source.find(62, xml.begin) + 1
		bytes.append_array(_with_codes(doc, path, body, xml.first_point))
	else:
		if path.style == "centreline" and path.tail and path.head:
			var stations := '<pathcodes><cl_stations tail="%s" head="%s"/><pctext style="" nodeposxrel="-1.0" nodeposyrel="-1.0"></pctext></pathcodes>' % [
				_escape(path.tail), _escape(path.head)]
			bytes.append_array(("\n\t\t" + stations).to_utf8_buffer())
		else:
			bytes.append_array(_with_codes(doc, path, 0, 0))
		bytes.append_array("\n\t\t".to_utf8_buffer())
	var lines := PackedStringArray()
	if not xml:
		for name in path._subsets:
			var encoded := _escape(name)
			lines.append('<sketchsubset subname="%s"/>' % encoded)
	for i in path.points.size():
		var point := path.points[i]
		var z := ""
		if i == 0 or i == path.points.size() - 1:
			var node := path.start if i == 0 else path.finish
			if doc.surveyed.has(node):
				z = ' Z="%s"' % String.num(doc.surveyed[node], 14)
		lines.append('<pt X="%s" Y="%s"%s/>' % [String.num(point.x, 14), String.num(point.y, 14), z])
	bytes.append_array(("\n\t\t".join(lines) + "\n\t</skpath>").to_utf8_buffer())
	return bytes

# TunnelX splits XML tokens at whitespace and uses its own named escapes.
static func _escape(value: String) -> String:
	# A whole survey may contain millions of characters. Bound the cost
	# of string concatenation while escaping each chunk.
	var parts := PackedStringArray()
	var text := ""
	for c in value:
		if text.length() > 2048:
			parts.append(text)
			text = ""
		match c:
			" ": text += "&space;"
			"\n": text += "&newline;"
			"\t": text += "&tab;"
			"'": text += "&apostrophe;"
			"\\": text += "&backslash;"
			_:
				var code: int = c.unicode_at(0)
				if code > 65535:
					code -= 65536
					text += "&#%d;&#%d;" % [55296 + (code >> 10), 56320 + (code & 1023)]
				elif code > 126:
					text += "&#%d;" % code
				else:
					text += c.xml_escape(true)
	parts.append(text)
	return "".join(parts)

static func _text_element(label: Dictionary) -> PackedByteArray:
	if label.is_empty():
		return PackedByteArray()
	var text := _escape(label.text)
	return ('<pctext style="%s" nodeposxrel="%s" nodeposyrel="%s" arrowpres="%d" boxpres="%d">%s</pctext>' % [
		label.style.xml_escape(true), str(label.x), str(label.y), int(label.arrow), int(label.box), text]).to_utf8_buffer()

# Splice only changed elements. Keep intervening signals, comments and unknown codes.
static func _with_codes(doc: Sketch, path: Sketch.OnePath, start: int, end: int) -> PackedByteArray:
	var xml := path._xml
	var text_changed: bool = path._label != xml.get("label", {})
	var symbols_changed: bool = path._symbols != xml.get("symbols", PackedStringArray())
	var area_changed: bool = [path._area_signal, path._z_relative, path._frame_xml] != xml.get("area", ["", 0.0, ""])
	var subsets_changed: bool = not xml.is_empty() and path._subsets != xml.subsets
	if not text_changed and not symbols_changed and not area_changed and not subsets_changed:
		return doc._source.slice(start, end)
	var body := doc._source.find(62, xml.begin) + 1 if xml else start
	var insert: int = xml.get("codes_body", body)
	var edits := []
	if text_changed:
		edits.append([xml.get("text_begin", insert), xml.get("text_end", insert), _text_element(path._label)])
	if area_changed:
		var at: int = xml.get("text_end", insert)
		edits.append([xml.get("area_begin", at), xml.get("area_end", at), _area_element(path)])
	if symbols_changed:
		var tags := ""
		for symbol in path._symbols:
			tags += '<pcsymbol rname="%s"/>' % symbol.xml_escape(true)
		var ranges: Array = xml.get("symbol_ranges", [])
		if not ranges:
			var at: int = xml.get("text_end", insert)
			edits.append([at, at, tags.to_utf8_buffer()])
		for span in ranges:
			edits.append([span.x, span.y, tags.to_utf8_buffer()])
			tags = ""
	if edits and not xml.has("codes_body") and not xml.has("text_begin") and not xml.has("symbol_ranges") and not xml.has("area_begin"):
		var codes := "\n\t\t<pathcodes>".to_utf8_buffer()
		for edit in edits:
			codes.append_array(edit[2])
		codes.append_array("</pathcodes>".to_utf8_buffer())
		edits = [[insert, insert, codes]]
	if subsets_changed:
		# Preserve the order of memberships. Java uses the first for edge
		# colouring and the last for style lookup.
		var spans: Array = xml.get("subset_ranges", [])
		for i in spans.size():
			edits.append([spans[i].x, spans[i].y, PackedByteArray()])
		var tags := ""
		for name in path._subsets:
			var encoded := _escape(name)
			tags += '<sketchsubset subname="%s"/>\n\t\t' % encoded
		if tags:
			edits.append([xml.first_point, xml.first_point, tags.to_utf8_buffer()])
	edits.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var result := PackedByteArray()
	for edit in edits:
		result.append_array(doc._source.slice(start, edit[0]))
		result.append_array(edit[2])
		start = edit[1]
	result.append_array(doc._source.slice(start, end))
	return result

static func _area_element(path: Sketch.OnePath) -> PackedByteArray:
	var tag := '<pcarea area_signal="%s"' % path._area_signal.xml_escape(true)
	match path._area_signal:
		"", "plan":
			return PackedByteArray()
		"zsetrelative":
			tag += ' nodeconnzsetrelative="%s"' % String.num(path._z_relative, 14)
		"frame":
			var frame := path._frame_xml.trim_prefix("<sketchframe").trim_suffix("</sketchframe>")
			return (tag + frame + "</pcarea>").to_utf8_buffer()
	return (tag + "/>").to_utf8_buffer()
