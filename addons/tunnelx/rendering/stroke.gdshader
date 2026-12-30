shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec2 z_band = vec2(1.0, -1.0);
uniform float width_m = 0.0625;
uniform bool not_dotted = false;
uniform bool pitch_whiskers = false;
uniform int selected_path = -1;
// Additional selected paths use one texel each, without a fixed selection limit.
uniform sampler2D selection_mask : hint_default_black, filter_nearest, repeat_disable;

varying vec2 local_px;
varying flat vec4 stroke;
varying flat float start_px;
varying flat vec3 ink;
varying flat float tick_px;
varying flat float whisker_px;

void vertex() {
	mat4 transform = PROJECTION_MATRIX * MODELVIEW_MATRIX;
	vec4 clip = transform * vec4(VERTEX, 1.0);
	// Derive the tangent in the render target itself. A SubViewport can
	// invert Y, so a fixed sketch-to-clip sign breaks diagonal strokes.
	vec2 projected = (transform * vec4(UV.x, 0.0, UV.y, 0.0)).xy * VIEWPORT_SIZE;
	float scale = length(projected) * 0.5 / clip.w;
	vec2 tangent = scale > 0.0 ? normalize(projected) : vec2(1.0, 0.0);
	vec2 normal = vec2(-tangent.y, tangent.x);
	int id = int(CUSTOM0.w);
	ivec2 mask_size = textureSize(selection_mask, 0);
	ivec2 cell = ivec2(id % mask_size.x, id / mask_size.x);
	bool active_path = id < 0 || id == selected_path;
	vec4 mark = vec4(0.0);
	if (id >= 0 && cell.y < mask_size.y) {
		mark = texelFetch(selection_mask, cell, 0);
		active_path = active_path || mark.r > 0.5;
	}
	// Detail batches share the area shader's paint order. A shadow
	// keeps its own colour even when its path is selected or tinted.
	bool shadow = CUSTOM1.z > 0.5;
	if (CUSTOM1.y > 0.0) {
		clip.z = mix(CLIP_SPACE_FAR, 1.0, 0.01 + CUSTOM1.y * 0.09) * clip.w;
	}
	if (shadow) {
		active_path = false;
	}
	float width_px = width_m * abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y * 0.5;
	// Keep subpixel paths legible in the overview.
	float radius = max(CUSTOM0.x * width_px * 0.5, active_path ? 1.0 : 0.5);
	// The cut preview marks cuts and their parallel alternatives with 0.32.
	bool cut = !shadow && mark.r > 0.30 && mark.r < 0.35;
	if (cut) {
		radius = max(2.25, radius * 1.5);
	}
	float span = UV2.y * scale;
	start_px = UV2.x * scale;

	// Indexed quads have two vertices at each end, one on each side.
	float end = float((VERTEX_ID / 2) % 2);
	// Move each end to the band boundary before expanding the quad. Both
	// ends agree on the retained length, including for descending paths.
	bool hidden = false;
	bool keep_tick = true;
	if (z_band.x <= z_band.y && id >= 0 && !isinf(CUSTOM1.x)) {
		vec2 z = end == 0.0 ? vec2(VERTEX.y, CUSTOM1.x) : vec2(CUSTOM1.x, VERTEX.y);
		hidden = max(z.x, z.y) < z_band.x || min(z.x, z.y) > z_band.y;
		if (!hidden && z.x != z.y) {
			vec2 t = clamp((z_band - z.x) / (z.y - z.x), 0.0, 1.0);
			float lo = min(t.x, t.y);
			float hi = max(t.x, t.y);
			clip.xy += tangent * (mix(lo, hi, end) - end) * span * 2.0 * clip.w / VIEWPORT_SIZE;
			start_px += lo * span;
			span *= hi - lo;
			keep_tick = hi == 1.0;
		}
	}
	stroke = vec4(radius, span, (not_dotted || cut) ? vec2(0.0) : CUSTOM0.yz * width_px);
	float side = float(VERTEX_ID % 2) * 2.0 - 1.0;
	vec2 padding = vec2(end * 2.0 - 1.0, side) * (radius + 0.5);
	// OnePath.paintPitchBoundDash marks the end of the first segment.
	// Project the sketch's right normal to account for viewport Y inversion.
	tick_px = 0.0;
	whisker_px = 0.0;
	bool tick = keep_tick && active_path && COLOR.a < 0.5;
	// Match the default detail spacing (25 cm). Drop subpixel combs in overview.
	bool pitch = pitch_whiskers && CUSTOM1.y == 0.0 && COLOR.a > 0.1 && COLOR.a < 0.9 && scale * 0.25 >= 4.0 * radius;
	if ((tick || pitch) && span > 0.0) {
		vec2 right = (transform * vec4(-UV.y, 0.0, UV.x, 0.0)).xy * VIEWPORT_SIZE;
		float direction = sign(dot(normal, right));
		if (tick) {
			tick_px = direction * 8.0 * width_px;
		}
		if (pitch) {
			whisker_px = direction * 0.25 * scale;
			stroke.zw = vec2(0.0);
		}
		if (side * direction > 0.0) {
			padding.y += direction * max(abs(tick_px), abs(whisker_px));
		}
	}
	local_px = vec2(end * span, 0.0) + padding;
	clip.xy += (tangent * padding.x + normal * padding.y) * 2.0 * clip.w / VIEWPORT_SIZE;
	if (active_path || cut) {
		clip.z = clip.w * (active_path ? 0.99999 : 0.99998);
	}
	POSITION = clip;
	// The red channel reserves 1 for selection, 1/4 for a colour
	// override and 2/5 for paths outside a detailed subset preview.
	ink = active_path ? vec3(1.0, 0.0, 1.0) : (!shadow && mark.r > 0.1 && mark.r < 0.5 ? mark.gba : COLOR.rgb);
	if (hidden || (!active_path && mark.r > 0.35)) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
}

void fragment() {
	float x = clamp(local_px.x, 0.0, stroke.y);
	float outside = abs(local_px.x - x);
	if (stroke.z > 0.0) {
		// Java BasicStroke begins halfway through the first dash.
		float half_dash = (stroke.z - stroke.w) * 0.5;
		float phase = mod(start_px + x + stroke.z * 0.5, stroke.z) - stroke.z * 0.5;
		outside += max(abs(phase) - half_dash, 0.0);
	}
	float distance_px = length(vec2(outside, local_px.y));
	if (whisker_px != 0.0) {
		// Continue the pattern across spline samples. Only the segment
		// containing the foot of a whisker draws it.
		float gap = abs(whisker_px);
		float foot = (floor((start_px + x) / gap) + 0.5) * gap - start_px;
		if (foot >= 0.0 && foot < stroke.y) {
			float y = clamp(local_px.y, min(0.0, whisker_px), max(0.0, whisker_px));
			distance_px = min(distance_px, length(local_px - vec2(foot, y)));
		}
	}
	if (tick_px != 0.0) {
		float y = clamp(local_px.y, min(0.0, tick_px), max(0.0, tick_px));
		distance_px = min(distance_px, length(local_px - vec2(stroke.y, y)));
	}
	if (distance_px > stroke.x) {
		discard;
	}
	ALBEDO = ink;
}
