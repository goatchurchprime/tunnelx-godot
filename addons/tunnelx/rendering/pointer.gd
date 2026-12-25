extends RefCounted

# Player numbers belong to the host. The same number has the same ink in both views.
static func _ink(player: int) -> Color:
	return Color.from_hsv(fposmod(0.52 - (player - 1) * 0.618034, 1.0), 0.88, 1.0)
