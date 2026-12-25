shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform float now = 0.0;
uniform bool gold = false;
varying float opacity;

// Expand a segment perpendicular to its projected tangent, independently
// for each eye. UV2 is the corner of a screen-facing pointer disc.
void vertex() {
	vec4 p = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec2 pixel = 2.0 / VIEWPORT_SIZE;
	if (UV.x == 0.0) {
		p.xy += UV2 * 8.0 * pixel * p.w;
	} else {
		vec4 d = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(NORMAL, 0.0);
		vec2 t = (d.xy * p.w - p.xy * d.w) * VIEWPORT_SIZE;
		vec2 side = vec2(-t.y, t.x) / max(length(t), 0.00001);
		p.xy += side * UV.x * pixel * p.w;
	}
	// A small reverse-Z bias keeps coplanar marks visible.
	p.z += 0.00001 * p.w;
	POSITION = p;
	opacity = gold ? clamp((1.0 - (now - UV.y)) / 0.7, 0.0, 1.0) : 1.0;
}

void fragment() {
	float radius = length(UV2);
	if (radius > 1.0) { discard; }
	ALBEDO = radius > 0.76 ? vec3(0.03) : (radius > 0.54 ? vec3(1.0) : COLOR.rgb);
	ALPHA = opacity;
}
