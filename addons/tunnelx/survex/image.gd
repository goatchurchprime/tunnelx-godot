extends RefCounted

# The output version is requested explicitly from cavern.
# https://survex.com/docs/3dformat.htm
# Coordinates are signed integer centimetres until the local origin is removed.
var _crs := ""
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
		if i == 2 and line.has(0):
			var start := line.find(0) + 1
			var next := line.find(0, start)
			_crs = line.slice(start, next if next >= 0 else line.size()).get_string_from_utf8()
	if _pos >= bytes.size() or bytes[_pos] & 128:
		return false
	_pos += 1
	var style := -1
	var previous := Vector3i.ZERO
	var year := ""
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
			if code > 0x10:
				if _pos + 2 > bytes.size():
					return false
				var days := bytes.decode_u16(_pos) - 25567
				year = str(Time.get_date_dict_from_unix_time(days * 86400).year)
				_pos += code - 0x10 + 1
			continue
		if code == 0x1f:
			_pos += 20
			continue
		if code >= 0x30 and code <= 0x33:
			if not _change_label():
				return false
			_pos += 16 if code & 2 else 8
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
			if _label.size() and not (code & 32):
				var name := _label.get_string_from_utf8()
				_stations[name] = point
				_names.get_or_add(point, []).append(name)
			continue
		if code != 15 and not (code & 1) and (splays or not (code & 4)):
			_legs.append([previous, point, _label.get_string_from_utf8(), year, bool(code & 4)])
		previous = point
	return false
