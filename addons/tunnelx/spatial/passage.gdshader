shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D ramp : source_color, filter_linear, repeat_disable;
uniform float low;
uniform float span;
uniform bool centreline = false;
uniform bool by_depth = true;
varying float level;

void vertex() {
	level = span > 0.0 ? (VERTEX.y - low) / span : 0.5;
}

void fragment() {
	vec3 colour = texture(ramp, vec2(clamp(level, 0.0, 1.0), 0.5)).rgb;
	if (centreline) {
		ALBEDO = by_depth ? colour : COLOR.rgb;
	} else {
		float light = 0.45 + 0.55 * abs(dot(normalize(NORMAL), normalize(vec3(-0.4, 0.65, 0.6))));
		ALBEDO = (by_depth ? colour : COLOR.rgb) * light;
	}
}
