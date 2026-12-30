shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D scan : source_color, filter_linear_mipmap, repeat_disable;
uniform bool grey_tracing = false;
uniform bool selected_sheet = false;
uniform bool preview_sheet = false;

uniform float plan_depth = 0.001;

const float EDGE_METRES = 1.0;
const float EDGE_PIXELS = 5.0;
varying flat vec2 sheet_size;

void vertex() {
	sheet_size = vec2(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz));
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Behind the area fills and every stroke, irrespective of survey Z.
	if (plan_depth > 0.0) {
		clip.z = mix(CLIP_SPACE_FAR, 1.0, plan_depth) * clip.w;
	}
	POSITION = clip;
}

void fragment() {
	vec4 pixel = preview_sheet ? vec4(1.0) : texture(scan, UV);
	vec3 paper = mix(vec3(1.0), pixel.rgb, pixel.a);
	if (grey_tracing) {
		// Give bright yellow and cyan survey strokes contrast against the paper.
		float luma = dot(paper, vec3(0.299, 0.587, 0.114));
		float tone = mix(luma, min(paper.r, min(paper.g, paper.b)), 0.5);
		vec2 range_grey = OUTPUT_IS_SRGB ? vec2(0.30, 0.88) : vec2(0.073, 0.748);
		paper = vec3(mix(range_grey.x, range_grey.y, tone));
	}
	// Fade the rim into the paper along the cut and the original page limits.
	// Internal triangulation diagonals have a constant weight of one.
	// Convert the cut weights' screen gradients to gradients per metre
	// on the sheet. This also works for oblique views and diagonal cuts.
	vec2 dx = dFdx(UV) * sheet_size;
	vec2 dy = dFdy(UV) * sheet_size;
	vec3 cx = dFdx(COLOR.rgb);
	vec3 cy = dFdy(COLOR.rgb);
	vec3 gx = cx * dy.y - cy * dx.y;
	vec3 gy = cy * dx.x - cx * dy.x;
	float area = abs(dx.x * dy.y - dx.y * dy.x);
	vec3 per_metre = sqrt(gx * gx + gy * gy) / max(area, 1e-12);
	vec3 cut_width = max(EDGE_PIXELS * (abs(cx) + abs(cy)), EDGE_METRES * per_metre);
	vec3 cut = COLOR.rgb / max(cut_width, vec3(0.00001));
	vec2 width = max(EDGE_PIXELS * fwidth(UV), EDGE_METRES / sheet_size);
	vec2 sheet = min(UV, 1.0 - UV) / width;
	float edge = min(min(sheet.x, sheet.y), min(cut.r, min(cut.g, cut.b)));
	if (edge < 0.0) {
		discard;
	}
	vec3 blue = OUTPUT_IS_SRGB ? vec3(0.23, 0.58, 0.94) : vec3(0.043, 0.296, 0.87);
	float rim = 1.0 - smoothstep(0.0, 1.0, edge);
	vec3 orange = OUTPUT_IS_SRGB ? vec3(1.0, 0.49, 0.05) : vec3(1.0, 0.205, 0.004);
	ALBEDO = preview_sheet ? mix(vec3(1.0), orange, rim)
			: mix(paper, blue, selected_sheet ? 0.13 + 0.78 * rim : 0.42 * rim);
}
