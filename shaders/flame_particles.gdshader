shader_type particles;
render_mode disable_velocity;   // moved by hand below
// Flames: each particle picks a burning cell from the points texture
// (xyz = ground position, w = flame height m) and lives about a second.

uniform sampler2D points : filter_nearest;
uniform int count = 0;
uniform vec2 wind = vec2(0.0);   // m/s toward

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}
float rf(inout uint s) { s = pcg(s); return float(s) / 4294967295.0; }

void start() {
	uint s = pcg(NUMBER * 9781u + INDEX * 6271u + RANDOM_SEED);
	if (count <= 0) {
		ACTIVE = false;
	} else {
		int i = min(int(rf(s) * float(count)), count - 1);
		vec4 p = texelFetch(points, ivec2(i % 64, i / 64), 0);
		float fh = max(p.w, 0.35) * mix(0.5, 1.15, rf(s));
		vec3 pos = p.xyz + vec3((rf(s) - 0.5) * 9.0, -0.12 * fh, (rf(s) - 0.5) * 9.0);
		TRANSFORM = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(pos, 1.0));
		VELOCITY = vec3(wind.x * 0.1, fh * 0.2, wind.y * 0.1);
		CUSTOM = vec4(fh, rf(s), 0.0, 0.0);
		COLOR = vec4(1.0);
	}
}

void process() {
	CUSTOM.z += DELTA / LIFETIME;
	TRANSFORM[3].xyz += VELOCITY * DELTA;
	if (CUSTOM.z >= 1.0) ACTIVE = false;
}
