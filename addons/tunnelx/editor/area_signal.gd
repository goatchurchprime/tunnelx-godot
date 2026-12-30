extends VBoxContainer

const Sketch = preload("../document/sketch.gd")
const DEFAULT_FRAME := """<sketchframe
 sfscaledown="1.0"
 sfrotatedeg="0.0"
 sfelevrotdeg="0.0"
 sfelevvertplane=""
 sfxtrans="0.0"
 sfytrans="0.0"
 nodeconnzsetrelative="0.0"
 sfsketch=""
 sfstyle=""
 sfpixwidth="-1"
 sfpixheight="-1">
</sketchframe>"""

var _path: Sketch.OnePath
var _id := -1
var _copied := ""
@onready var _text: TextEdit = %SignalText

func _open(id: int, path: Sketch.OnePath) -> void:
	_id = id
	_path = path
	var frame := path._area_signal == "frame"
	$Relative.visible = not frame
	%RelativeValue.text = str(path._z_relative)
	$FrameCommands.visible = frame
	_text.visible = frame
	_text.text = path._frame_xml if frame else ""
	$FrameCommands/Paste.disabled = _copied.is_empty()
	show()

# XMLParser alone accepts mismatched closing tags. Restrict edits to the
# sketchframe and subsetattr structure understood by TunnelX.
func _parse_frame(text: String) -> Dictionary:
	var attr := r'(?:\s+[a-zA-Z_0-9]+\s*=\s*"[^"<>]*")'
	var shape := RegEx.create_from_string("^<sketchframe" + attr + "+\\s*>\\s*(?:<subsetattr" + attr + "+\\s*/>\\s*)*</sketchframe>$")
	if not shape.search(text):
		return {}
	var xml := XMLParser.new()
	if xml.open_buffer(text.to_utf8_buffer()) != OK:
		return {}
	var z := 0.0
	while xml.read() == OK:
		if xml.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		var keys := {}
		for i in xml.get_attribute_count():
			var key := xml.get_attribute_name(i)
			var value := xml.get_attribute_value(i)
			if keys.has(key) or key == "area_signal":
				return {}
			keys[key] = true
			if key in ["sfscaledown", "sfrotatedeg", "sfelevrotdeg", "sfxtrans", "sfytrans", "nodeconnzsetrelative"]:
				if not value.is_valid_float() or not is_finite(value.to_float()):
					return {}
				if key == "nodeconnzsetrelative":
					z = value.to_float()
			if key in ["sfpixwidth", "sfpixheight"] and not value.is_valid_int():
				return {}
		if xml.get_node_name() == "sketchframe" and not keys.has_all([
				"sfscaledown", "sfrotatedeg", "sfxtrans", "sfytrans", "sfsketch", "sfstyle"]):
			return {}
		if xml.get_node_name() == "subsetattr" and not keys.has_all(["name", "uppersubset"]):
			return {}
	return {"z": z}
