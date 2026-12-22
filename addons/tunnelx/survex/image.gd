extends RefCounted

# The output version is requested explicitly from cavern.
# https://survex.com/docs/3dformat.htm
# Coordinates are signed integer centimetres until the local origin is removed.
var _title := ""
var _crs := ""
var _separator := "."
var _timestamp := ""
# Preserve the ordered survey records before applying the editor's filters.
# Dates are inclusive day numbers since 1900-01-01, or (-1, -1) if absent.
var _records := []
var _tubes := [] # Ordered groups of XSECT records, sharing the same entries.
var _stations := {} # full name -> Vector3i
var _names := {} # Vector3i -> names, including equates
var _legs := []
var _error := ""
var _data: PackedByteArray
var _pos := 0
var _label := PackedByteArray()

func _count() -> int:
	if _pos >= _data.size():
		return -1
	var size := _data[_pos]
	_pos += 1
	if size == 255:
		if _pos + 4 > _data.size():
			return -1
		size = _data.decode_u32(_pos)
		_pos += 4
	return size

func _change_label() -> bool:
	if _pos >= _data.size():
		return false
	var code := _data[_pos]
	_pos += 1
	var remove := code >> 4 if code else _count()
	var add := code & 15 if code else _count()
	if remove < 0 or remove > _label.size() or add < 0 or _pos + add > _data.size():
		return false
	_label.resize(_label.size() - remove)
	_label.append_array(_data.slice(_pos, _pos + add))
	_pos += add
	return true

func _read(bytes: PackedByteArray, splays: bool) -> bool:
	_data = bytes
	_error = "Invalid or incomplete Survex v8 image."
	for i in 4:
		var end := bytes.find(10, _pos)
		if end == -1:
			return false
		var line := bytes.slice(_pos, end)
		_pos = end + 1
		if i == 0 and line.get_string_from_ascii() != "Survex 3D Image File":
			return false
		if i == 1 and line.get_string_from_ascii() != "v8":
			return false
		if i == 2:
			var fields := PackedStringArray()
			var start := 0
			for j in line.size():
				if line[j] == 0:
					fields.append(line.slice(start, j).get_string_from_utf8())
					start = j + 1
			fields.append(line.slice(start).get_string_from_utf8())
			_title = fields[0]
			if fields.size() > 1:
				_crs = fields[1]
			if fields.size() > 2 and fields[2]:
				_separator = fields[2]
		if i == 3:
			_timestamp = line.get_string_from_ascii()
	if _pos >= bytes.size() or bytes[_pos] & 128:
		return false
	_pos += 1
	var style := -1
	var previous := Vector3i.ZERO
	var year := ""
	var dates := Vector2i(-1, -1)
	var tube := []
	while _pos < bytes.size():
		var code := bytes[_pos]
		_pos += 1
		if code <= 4:
			if code == 0 and style == 0:
				if _pos != bytes.size():
					return false
				_error = ""
				return true
			style = code
			continue
		if code >= 0x10 and code <= 0x13:
			year = ""
			dates = Vector2i(-1, -1)
			if code > 0x10:
				var size := code - 0x10 + 1
				if _pos + size > bytes.size():
					return false
				dates.x = bytes.decode_u16(_pos)
				dates.y = dates.x
				if code == 0x12:
					# Short ranges encode the number of intervening days.
					dates.y += 1 + bytes[_pos + 2]
				elif code == 0x13:
					dates.y = bytes.decode_u16(_pos + 2)
				year = str(Time.get_date_dict_from_unix_time((dates.x - 25567) * 86400).year)
				_pos += size
			continue
		if code == 0x1f:
			if _pos + 20 > bytes.size():
				return false
			# Leg count, length, total, horizontal and vertical error.
			_records.append(["ERROR_INFO", bytes.slice(_pos, _pos + 20).to_int32_array()])
			_pos += 20
			continue
		if code >= 0x30 and code <= 0x33:
			var width := 4 if code & 2 else 2
			if not _change_label() or _pos + 4 * width > bytes.size():
				return false
			var lrud := Vector4i()
			for axis in 4:
				# Signed centimetres. -1 means omitted, zero is a measurement.
				lrud[axis] = bytes.decode_s32(_pos) if width == 4 else bytes.decode_s16(_pos)
				_pos += width
			var section := ["XSECT", _label.get_string_from_utf8(), lrud, dates]
			_records.append(section)
			if tube.is_empty():
				_tubes.append(tube)
			tube.append(section)
			if code & 1:
				_records.append(["XSECT_END"])
				tube = []
			continue
		if code != 15 and code < 0x40:
			return false
		if code >= 0x80 or (code >= 0x40 and not (code & 32)):
			if not _change_label():
				return false
		if _pos + 12 > bytes.size():
			return false
		var point := Vector3i(bytes.decode_s32(_pos), bytes.decode_s32(_pos + 4), bytes.decode_s32(_pos + 8))
		_pos += 12
		if code >= 0x80:
			var name := _label.get_string_from_utf8()
			_records.append(["NODE", point, name, code & 0x7f])
			if _label.size() and not (code & 32):
				_stations[name] = point
				_names.get_or_add(point, []).append(name)
			continue
		if code == 15:
			_records.append(["MOVE", point])
		else:
			var survey := _label.get_string_from_utf8()
			_records.append(["LINE", point, survey, code & 7, style, dates])
			if not (code & 1) and (splays or not (code & 4)):
				_legs.append([previous, point, survey, year, bool(code & 4)])
		previous = point
	return false
