// Shared body for the ribbon shaders (line_ribbon / line_ribbon_xray).
// The mesh holds the centre line; NORMAL.xz is the sideways direction, UV.x the
// side (-1 / +1) and UV.y the distance along. Ribbons widen and lift with camera
// distance so they stay readable on the sand table.
uniform vec4 color : source_color = vec4(0.45, 0.33, 0.22, 1.0);
uniform float min_half = 1.0;      // m, half width close up
uniform float grow = 0.0016;       // half width per m of camera distance
uniform float glow = 0.0;          // emission strength
uniform float dash = 0.0;          // dash length at 1 km (0 = solid)
uniform float fade_from = 0.0;     // xray: start showing through at this distance (0 = always)
global uniform float daylight;

varying float v_along;
varying float v_dist;

void vertex() {
	vec3 wc = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = length(CAMERA_POSITION_WORLD - wc);
	float hw = max(min_half, d * grow);
	VERTEX += vec3(NORMAL.x, 0.0, NORMAL.z) * UV.x * hw;
	VERTEX.y += 0.25 + d * 0.0025;
	v_along = UV.y;
	v_dist = d;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

float ribbon_alpha() {
	if (dash > 0.0) {
		float L = dash * max(v_dist / 1000.0, 0.03);
		if (fract(v_along / L) > 0.55) return 0.0;
	}
	return fade_from > 0.0 ? smoothstep(fade_from, fade_from * 2.0, v_dist) : 1.0;
}
