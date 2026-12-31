shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D ramp : source_color, filter_linear, repeat_disable;
uniform float low;
uniform float span;
uniform bool centreline = false;
uniform bool by_depth = true;
varying float level;
// Per sketch, in metres. Keep the large survey coordinates off the GPU.
uniform float pitch_phase = -1.0;
varying float elevation;
varying flat float curtain;

void vertex() {
	elevation = VERTEX.y + pitch_phase;
	// Only the vertical ribbons have horizontal face normals.
	curtain = float(pitch_phase >= 0.0 && abs(NORMAL.y) < 0.0001);
	level = span > 0.0 ? (VERTEX.y - low) / span : 0.5;
}

void fragment() {
	vec3 colour = texture(ramp, vec2(clamp(level, 0.0, 1.0), 0.5)).rgb;
	if (centreline) {
		ALBEDO = by_depth ? colour : COLOR.rgb;
	} else {
		float light = 0.45 + 0.55 * abs(dot(normalize(NORMAL), normalize(vec3(-0.4, 0.65, 0.6))));
		float pixel = max(fwidth(elevation), 0.0001);
		float distance_m = abs(mod(elevation + 1.0, 2.0) - 1.0);
		float stripe = 1.0 - smoothstep(0.07 - pixel * 0.5, 0.07 + pixel * 0.5, distance_m);
		light *= 1.0 - curtain * 0.54 * stripe * (1.0 - smoothstep(0.2, 0.8, pixel));
		ALBEDO = (by_depth ? colour : COLOR.rgb) * light;
	}
}
