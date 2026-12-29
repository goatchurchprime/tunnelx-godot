shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D scan : source_color, filter_linear_mipmap, repeat_disable;
uniform bool grey_tracing = false;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Behind the area fills and every stroke, irrespective of survey Z.
	clip.z = mix(CLIP_SPACE_FAR, 1.0, 0.001) * clip.w;
	POSITION = clip;
}

void fragment() {
	vec4 pixel = texture(scan, UV);
	vec3 paper = mix(vec3(1.0), pixel.rgb, pixel.a);
	if (grey_tracing) {
		// Give bright yellow and cyan survey strokes contrast against the paper.
		float luma = dot(paper, vec3(0.299, 0.587, 0.114));
		float tone = mix(luma, min(paper.r, min(paper.g, paper.b)), 0.5);
		vec2 range_grey = OUTPUT_IS_SRGB ? vec2(0.30, 0.88) : vec2(0.073, 0.748);
		paper = vec3(mix(range_grey.x, range_grey.y, tone));
	}
	ALBEDO = paper;
}
