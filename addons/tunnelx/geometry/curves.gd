extends RefCounted

# TunnelX OnePath tangent construction, in original sketch units.
static func sample(points: PackedVector2Array, closed: bool) -> PackedVector2Array:
	var curve := Curve2D.new()
	for i in points.size():
		var before := points[i - 1] if i > 0 else (points[-2] if closed else points[0])
		var after := points[i + 1] if i + 1 < points.size() else (points[1] if closed else points[-1])
		var incoming := points[i] - before
		var outgoing := after - points[i]
		var tangent := incoming.normalized() + outgoing.normalized()
		curve.add_point(points[i], -tangent * minf(5, incoming.length() / 4),
				tangent * minf(5, outgoing.length() / 4))
	return curve.tessellate(5, 3.0)
