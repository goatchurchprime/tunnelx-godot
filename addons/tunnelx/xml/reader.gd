extends RefCounted

const Sketch = preload("../document/sketch.gd")
const SaveInfo = preload("save_info.gd")
var error := ""

func read(filename: String) -> Sketch:
	var xml := XMLParser.new()
	var source := FileAccess.get_file_as_bytes(filename)
	if source.is_empty() or xml.open_buffer(source) != OK:
		error = "Cannot open " + filename
		return null
	var doc := Sketch.new()
	doc._source = source
	var path: Sketch.OnePath
	var default_spline := false
	var in_sketch := false
	var z_start := ""
	var z_end := ""
	error = "Incomplete or invalid TunnelX sketch"
	while xml.read() == OK:
		if xml.get_node_type() == XMLParser.NODE_ELEMENT_END:
			if xml.get_node_name() == "sketch" and in_sketch and path == null and not doc.paths.is_empty():
				doc._original_z = doc.surveyed.duplicate()
				var info := SaveInfo._find(doc)
				if info >= 0:
					doc._generation = SaveInfo._number(doc.paths[info])
				error = ""
				return doc
			if xml.get_node_name() == "sketchsubset" and path and path._subsets:
				path._xml.subset_ranges[-1].y = source.find(62, xml.get_node_offset()) + 1
			if xml.get_node_name() == "pcarea" and path:
				path._xml.area_end = source.find(62, xml.get_node_offset()) + 1
			if xml.get_node_name() == "pcsymbol" and path and path._symbols:
				path._xml.symbol_ranges[-1].y = source.find(62, xml.get_node_offset()) + 1
			if xml.get_node_name() == "pctext" and path and path._xml.has("text_begin"):
				var start: int = source.find(62, path._xml.text_begin) + 1
				var end := source.find(60, xml.get_node_offset())
				var raw := source.slice(start, end).get_string_from_utf8()
				path._label.text = _decode_text(raw)
				path._xml.text_end = source.find(62, end) + 1
			if xml.get_node_name() == "skpath" and path != null:
				if path._xml.has("area_begin"):
					if path._area_signal == "frame":
						var raw := source.slice(path._xml.area_begin, path._xml.area_end).get_string_from_utf8()
						path._frame_xml = _frame_text(raw)
					path._xml.area = [path._area_signal, path._z_relative, path._frame_xml]
				path._xml.label = path._label
				if path._symbols:
					path._xml.symbols = path._symbols
				if path.points.size() < 2:
					return null
				doc._footer_start = source.find(62, xml.get_node_offset()) + 1 # end of </skpath>
				path._xml.end = doc._footer_start
				path._xml.points = path.points.duplicate()
				path._xml.subsets = path._subsets.duplicate()
				doc._append_path(path)
				doc.positions[path.start] = path.points[0]
				doc.positions[path.finish] = path.points[-1]
				if z_start.is_valid_float():
					doc.surveyed[path.start] = z_start.to_float()
				if z_end.is_valid_float():
					doc.surveyed[path.finish] = z_end.to_float()
				path = null
			continue
		if xml.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		match xml.get_node_name():
			"sketch":
				in_sketch = true
				default_spline = xml.get_named_attribute_value_safe("splined") == "1"
				var complete := true
				for key in ["locoffsetx", "locoffsety", "locoffsetz"]:
					var value := xml.get_named_attribute_value_safe(key).strip_edges()
					complete = complete and value.is_valid_float()
					doc.offset.append(value.to_float())
				if not complete:
					doc._incomplete_offset = doc.offset.duplicate()
			"skpath":
				if not in_sketch or path != null:
					return null
				var a := xml.get_named_attribute_value_safe("from")
				var b := xml.get_named_attribute_value_safe("to")
				if not a.is_valid_int() or not b.is_valid_int():
					return null
				path = doc._new_path()
				path.start = a.to_int()
				path.finish = b.to_int()
				path.style = xml.get_named_attribute_value_safe("linestyle")
				# XMLParser can report the preceding newline and tab as part
				# of the next element. Keep that gap separate from the path.
				var offset := source.find(60, xml.get_node_offset())
				if doc.paths.is_empty():
					doc._header_end = offset
				path._xml = {
					"begin": offset, "gap": doc._footer_start if doc.paths else offset,
					"start": path.start, "finish": path.finish, "style": path.style,
				}
				var spline := xml.get_named_attribute_value_safe("splined")
				path.splined = default_spline if spline.is_empty() else spline == "1"
				path._xml.splined = path.splined
			"pathcodes":
				if path and not xml.is_empty():
					path._xml.codes_body = source.find(62, xml.get_node_offset()) + 1
			"pcsymbol":
				if path:
					if not path._symbols:
						path._xml.symbol_ranges = []
					path._symbols.append(xml.get_named_attribute_value_safe("rname"))
					var start := source.find(60, xml.get_node_offset())
					path._xml.symbol_ranges.append(Vector2i(start, source.find(62, start) + 1))
			"pctext":
				if not path:
					continue
				path._xml.text_begin = source.find(60, xml.get_node_offset())
				if xml.is_empty():
					path._xml.text_end = source.find(62, path._xml.text_begin) + 1
				path._label = {
					"text": "",
					"style": xml.get_named_attribute_value_safe("style") if xml.has_attribute("style") else "default",
					"x": xml.get_named_attribute_value_safe("nodeposxrel").to_float() if xml.has_attribute("nodeposxrel") else -1.0,
					"y": xml.get_named_attribute_value_safe("nodeposyrel").to_float() if xml.has_attribute("nodeposyrel") else -1.0,
					"arrow": xml.get_named_attribute_value_safe("arrowpres") == "1",
					"box": xml.get_named_attribute_value_safe("boxpres") == "1",
				}
			"pcarea":
				if path != null:
					path._xml.area_begin = source.find(60, xml.get_node_offset())
					path._xml.area_end = source.find(62, path._xml.area_begin) + 1
					path._area_signal = xml.get_named_attribute_value_safe("area_signal")
					if path._area_signal in ["zsetrelative", "frame"]:
						path._z_relative = xml.get_named_attribute_value_safe("nodeconnzsetrelative").to_float()
					path._elevation_path = path._area_signal == "elev"
			"sketchsubset":
				if path != null:
					var start := source.find(60, xml.get_node_offset())
					path._xml.get_or_add("subset_ranges", []).append(Vector2i(start, source.find(62, start) + 1))
					path._subsets.append(_attribute_text(xml.get_named_attribute_value_safe("subname")))
			"cl_stations":
				if path != null:
					path._elevation_centreline = xml.has_attribute("elev")
					if path._elevation_centreline:
						path._xml.elev = xml.get_named_attribute_value("elev")
					path.tail = _attribute_text(xml.get_named_attribute_value_safe("tail"))
					path.head = _attribute_text(xml.get_named_attribute_value_safe("head"))
			"pt":
				if path == null:
					continue
				var x := xml.get_named_attribute_value_safe("X")
				var y := xml.get_named_attribute_value_safe("Y")
				if not x.is_valid_float() or not y.is_valid_float():
					return null
				z_end = xml.get_named_attribute_value_safe("Z")
				if path.points.is_empty():
					path._xml.first_point = xml.get_node_offset()
					z_start = z_end
				path.points.append(Vector2(x.to_float(), y.to_float()))
	return null

# Decode TunnelX's additional named entities before standard XML escapes,
# so a literal &amp;space; stays literal. Java writes supplementary characters
# as two numeric UTF-16 references.
static func _decode_text(raw: String) -> String:
	if "&#5" in raw:
		var pairs := RegEx.create_from_string("&#(5[0-9]{4});&#(5[0-9]{4});")
		for pair in pairs.search_all(raw):
			var high := pair.get_string(1).to_int() - 0xd800
			var low := pair.get_string(2).to_int() - 0xdc00
			if high >= 0 and high < 1024 and low >= 0 and low < 1024:
				raw = raw.replace(pair.get_string(), String.chr(0x10000 + (high << 10) + low))
	return raw.replace("&space;", " ").replace("&newline;", "\n").replace("&tab;", "\t") \
		.replace("&apostrophe;", "'").replace("&backslash;", "\\").replace("&deg;", "°") \
		.replace("&ouml;", "ö").replace("&uuml;", "ü").xml_unescape()

# Java's text box uses a sketchframe root. Keep the original attribute
# spelling and precision, including TunnelX escapes and subset mappings.
static func _frame_text(raw: String) -> String:
	var end := raw.find(">")
	var opening := raw.left(end).trim_suffix("/").trim_prefix("<pcarea")
	var attrs := RegEx.create_from_string("""([a-zA-Z_0-9]+)\\s*=\\s*("[^"]*"|'[^']*')""")
	var text := "<sketchframe"
	for attr in attrs.search_all(opening):
		if attr.get_string(1) != "area_signal":
			text += "\n " + attr.get_string()
	var body := raw.substr(end + 1).trim_suffix("</pcarea>").strip_edges().replace("\r\n", "\n")
	return text + ">\n" + (body + "\n" if body else "") + "</sketchframe>"


# XMLParser already unescapes standard XML entities in attributes.
static func _attribute_text(value: String) -> String:
	return value.replace("&space;", " ").replace("&tab;", "\t").replace("&newline;", "\n") \
		.replace("&apostrophe;", "'").replace("&backslash;", "\\")
