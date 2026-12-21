extends RefCounted

# Drawing coordinates stay in TunnelX units. Only the renderer converts to metres.
class Stroke:
	# Immutable source ranges shared by topology edits and undo.
	var _xml := {}
	var start: int
	var finish: int
	var style: String
	var splined: bool
	var points := PackedVector2Array()
	var tail: String
	var head: String
	var _label := {}
	var _symbols := PackedStringArray()
	var _frame_xml := ""
	var _area_signal := ""
	var _z_relative := 0.0
	var _elevation_path := false
	var _elevation_centreline := false
	var _subsets := PackedStringArray()

var paths: Array[Stroke] = []
var positions := {}
var surveyed := {}
var heights := {}
var offset := PackedFloat64Array()

var _source := PackedByteArray()
var _header_end := 0
var _footer_start := 0
var _original_z := {}
