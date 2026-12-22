extends RefCounted

# Keep source directions, titles and station identities. The 3d file records
# adjusted legs as coordinate pairs, sometimes traversed in reverse.
var _pairs := {}
var _parent := {}
var _titles := {}
var _error := ""

func _root(name: String) -> String:
	while name in _parent:
		name = _parent[name]
	return name

func _station(state: Dictionary, token: String) -> String:
	if token in ["-", ".", "..", "..."]:
		return ""
	match state.case_mode:
		"tolower": token = token.to_lower()
		"toupper": token = token.to_upper()
	return state.prefix + token

func _parse(text: String, image) -> void:
	var state := {"prefix": "", "title": "", "case_mode": "tolower", "a": 0, "b": 1,
		"surface": false, "splay": false}
	var stack := []
	for line in text.split("\n"):
		var body := line.get_slice(";", 0).strip_edges()
		if not body:
			continue
		var words := body.replace("\t", " ").split(" ", false)
		var cmd := words[0].to_lower()
		match cmd:
			"*begin":
				stack.append(state)
				state = state.duplicate()
				if words.size() > 1:
					state.prefix = _station(state, words[1]) + "."
			"*end":
				if stack:
					state = stack.pop_back()
			"*case":
				if words.size() > 1:
					state.case_mode = words[1].to_lower()
			"*title":
				state.title = body.substr(6).strip_edges().trim_prefix('"').trim_suffix('"')
				_titles[state.prefix.trim_suffix(".")] = state.title
			"*flags":
				var enable := true
				for flag in words.slice(1):
					var key := flag.to_lower()
					if key == "not":
						enable = false
					else:
						if key in ["surface", "splay"]:
							state[key] = enable
						enable = true
			"*equate":
				if words.size() >= 3:
					var first := _root(_station(state, words[1]))
					for token in words.slice(2):
						var other := _root(_station(state, token))
						if first and other and first != other:
							_parent[other] = first
			"*data":
				if words.size() == 1:
					continue
				var fields := body.to_lower().replace("\t", " ").split(" ", false)
				state.a = 0 if fields[1] == "default" else fields.find("from") - 2
				state.b = 1 if fields[1] == "default" else fields.find("to") - 2
			_:
				if cmd.begins_with("*") or state.surface or state.splay:
					continue
				if mini(state.a, state.b) < 0 or maxi(state.a, state.b) >= words.size():
					continue
				var a := _station(state, words[state.a])
				var b := _station(state, words[state.b])
				if a in image._stations and b in image._stations:
					var p: Vector3i = image._stations[a]
					var q: Vector3i = image._stations[b]
					_pairs.get_or_add([p, q], []).append([a, b, state.title])

func _resolve(image, leg: Array) -> Array:
	var a: Vector3i = leg[0]
	var b: Vector3i = leg[1]
	for pair in [[a, b], [b, a]]:
		if not leg[4] and _pairs.get(pair, []):
			var entry: Array = _pairs[pair].pop_front()
			return [_root(entry[0]), _root(entry[1]), entry[2], leg[3]]
	var names := []
	for point in [a, b]:
		var candidates := {}
		for name in image._names.get(point, []):
			candidates[_root(name)] = true
		if candidates.size() > 1:
			_error = "Ambiguous coincident stations: " + ", ".join(candidates.keys())
			return []
		if candidates.is_empty():
			names.append("")
		else:
			names.append(candidates.keys()[0])
	return [names[0], names[1], _titles.get(leg[2], ""), leg[3]]
