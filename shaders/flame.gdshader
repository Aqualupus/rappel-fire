shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled, fog_disabled;
// Procedural flame tongue on a camera-facing quad that stays upright
// (leans toward the camera when seen from above).

varying float age;
varying float rnd;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float fh = INSTANCE_CUSTOM.x;
	rnd = INSTANCE_CUSTOM.y;
	age = clamp(INSTANCE_CUSTOM.z, 0.0, 1.0);
	float life = sin(age * 3.14159);
	float hgt = fh * (0.6 + 0.55 * life);
	float wid = hgt * 0.55 + 0.5;
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 to_cam = normalize(CAMERA_POSITION_WORLD - c);
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[1].xyz, smoothstep(0.55, 0.95, to_cam.y)));
	vec3 wp = c + right * VERTEX.x * wid + up * (VERTEX.y + 0.5) * hgt;
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
}

void fragment() {
	float y = 1.0 - UV.y;
	float x = (UV.x - 0.5) * 2.0;
	float n = vnoise(vec2(x * 2.5 + rnd * 17.0, y * 3.0 - TIME * 3.5 + rnd * 5.0));
	float n2 = vnoise(vec2(x * 6.0 + rnd * 9.0, y * 7.0 - TIME * 6.0));
	float wid = mix(0.95, 0.06, pow(y, 0.8));
	float d = abs(x + (n - 0.5) * 0.6 * y) / max(wid, 0.01);
	float body = 1.0 - smoothstep(0.4, 1.0, d + (n2 - 0.5) * 0.35);
	body *= smoothstep(0.0, 0.06, y) * (1.0 - smoothstep(0.5, 1.0, y + (n - 0.5) * 0.5));
	float core = 1.0 - smoothstep(0.0, 0.55, d * 0.7 + y * 0.7);
	vec3 col = mix(vec3(1.0, 0.20, 0.02), vec3(1.0, 0.52, 0.10), core);
	ALBEDO = col * body * sin(age * 3.14159) * 1.7;
}
