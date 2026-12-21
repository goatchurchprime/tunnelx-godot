shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform int colour_mode = 0;
uniform bool stripes = false;
uniform float stroke_width = 0.625;
uniform sampler2D height_ramp : filter_nearest, repeat_disable;

// Triangles are batched from low to high. Blend them in that order behind
// the opaque path strokes, including where passages overlap in plan.
void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	clip.z = mix(CLIP_SPACE_FAR, 1.0, 0.01 + UV.x * 0.09) * clip.w;
	POSITION = clip;
}

void fragment() {
	int id = int(round(UV.y));
	vec4 fill = vec4(0.8, 0.9, 0.9, 0.4);
	if (colour_mode == 1) {
		fill = vec4(texture(height_ramp, vec2(UV.x, 0.5)).rgb, 96.0 / 255.0);
	} else if (colour_mode == 2) {
		fill = COLOR;
	}
	if (round(UV2.y) == 2.0) {
		fill.a = 0.0;
	}
	if (stripes) {
		float period = stroke_width * 5.0;
		float d = abs(fract(UV2.x / period + 0.5) - 0.5) * period;
		float aa = max(fwidth(UV2.x), 0.00001);
		float ink = clamp((stroke_width * 0.5 - d) / aa + 0.5, 0.0, 1.0);
		ink = mix(ink, 0.2, smoothstep(period * 0.5, period, aa));
		fill = mix(fill, vec4(0.0, float(id % 2), 1.0, 1.0), ink);
	}
	ALBEDO = fill.rgb;
	ALPHA = fill.a;
}
