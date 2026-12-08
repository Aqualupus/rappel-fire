shader_type particles;
render_mode disable_velocity;   // moved by hand below
// Smoke: each particle starts over a burning 200 m cell (points: xyz, w = heat MW),
// rises with the fire's buoyancy and is bent over by the wind aloft.

uniform sampler2D points : filter_nearest;
uniform int count = 0;
uniform vec2 wind = vec2(0.0);
uniform float cell = 200.0;

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}
float rf(inout uint s) { s = pcg(s); return float(s) / 4294967295.0; }

void start() {
	uint s = pcg(NUMBER * 7331u + INDEX * 3119u + RANDOM_SEED);
	if (count <= 0) {
		ACTIVE = false;
	} else {
		int i = min(int(rf(s) * float(count)), count - 1);
		vec4 p = texelFetch(points, ivec2(i % 64, i / 64), 0);
		float str = clamp(log(1.0 + p.w) / log(1.0 + 3000.0), 0.1, 1.0);
		vec3 pos = p.xyz + vec3((rf(s) - 0.5) * cell, 15.0, (rf(s) - 0.5) * cell);
		TRANSFORM = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(pos, 1.0));
		CUSTOM = vec4(str, rf(s), 0.0, 0.0);
		VELOCITY = vec3(0.0);
		COLOR = vec4(1.0);
	}
}

void process() {
	CUSTOM.z += DELTA / LIFETIME;
	float a = CUSTOM.z;
	float str = CUSTOM.x;
	// buoyant rise slows aloft while the stronger upper wind takes over
	VELOCITY.y = (12.0 + 70.0 * str) * (1.0 - 0.55 * a);
	VELOCITY.xz = wind * (0.4 + 2.4 * a);
	TRANSFORM[3].xyz += VELOCITY * DELTA;
	if (a >= 1.0) ACTIVE = false;
}
