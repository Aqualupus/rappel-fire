shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled;
// Soft smoke puff, dark and brown near the fire, paler aloft; fades where it
// meets the ground so the puffs don't show hard edges.

uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform float daylight = 1.0;

varying float age;
varying float rnd;
varying float str;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
	float v = 0.0, a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p *= 2.1; a *= 0.5; }
	return v;
}

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	str = INSTANCE_CUSTOM.x;
	rnd = INSTANCE_CUSTOM.y;
	age = clamp(INSTANCE_CUSTOM.z, 0.0, 1.0);
	float size = (50.0 + 120.0 * str) * (0.6 + 5.0 * age);
	float ang = rnd * 6.28 + TIME * 0.04 * (rnd - 0.5);
	vec2 v = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * VERTEX.xy * size;
	VERTEX = (VIEW_MATRIX * vec4(c, 1.0)).xyz + vec3(v, 0.0);
}

void fragment() {
	vec2 q = UV - 0.5;
	float r = length(q) * 2.0;
	float n = fbm(UV * 2.5 + rnd * 13.0 + TIME * 0.02);
	float a = 1.0 - smoothstep(0.25, 1.0, r + (n - 0.5) * 0.7);
	a *= smoothstep(0.0, 0.02, age) * (1.0 - smoothstep(0.5, 1.0, age));
	a *= 0.16 + 0.22 * str;
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	a *= clamp((VERTEX.z - vp.z) / 60.0, 0.0, 1.0);
	// dark brown-grey near the fire, tan-grey aloft, crude self-shadowing from the noise
	vec3 col = mix(vec3(0.20, 0.17, 0.14), vec3(0.47, 0.42, 0.36), smoothstep(0.0, 0.45, age));
	col = mix(col, vec3(0.60, 0.58, 0.55), smoothstep(0.5, 1.0, age));
	col *= 0.6 + 0.55 * n;
	col *= mix(0.12, 1.0, daylight);
	col += vec3(0.55, 0.18, 0.04) * (1.0 - smoothstep(0.0, 0.25, age)) * (1.0 - daylight) * str;
	ALBEDO = col;
	ALPHA = clamp(a, 0.0, 1.0);
}
