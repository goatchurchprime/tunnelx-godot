shader_type spatial;
render_mode unshaded, cull_disabled;

void vertex() {
	// Between the tracing scan (0.001) and the lowest area fill (0.01).
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	clip.z = mix(CLIP_SPACE_FAR, 1.0, 0.005) * clip.w;
	POSITION = clip;
}

void fragment() {
	ALBEDO = vec3(OUTPUT_IS_SRGB ? 0.72 : 0.477);
}
