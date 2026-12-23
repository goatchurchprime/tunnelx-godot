shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D scan : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Behind the area fills and every stroke, irrespective of survey Z.
	clip.z = mix(CLIP_SPACE_FAR, 1.0, 0.001) * clip.w;
	POSITION = clip;
}

void fragment() {
	vec4 pixel = texture(scan, UV);
	ALBEDO = mix(vec3(1.0), pixel.rgb, pixel.a);
}
