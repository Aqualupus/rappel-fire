shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled;
// Soft smoke puff, dark and brown near the fire, paler aloft; fades where it
// meets the ground so the puffs don't show hard edges.

uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform float daylight = 1.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;   // baked fbm (one fetch instead of 4 octaves)

varying float age;
varying float rnd;
varying float str;

float fbm(vec2 p) { return texture(noise_tex, p * 0.125).r; }

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	str = INSTANCE_CUSTOM.x;
	rnd = INSTANCE_CUSTOM.y;
	age = clamp(INSTANCE_CUSTOM.z, 0.0, 1.0);
	float size = (50.0 + 120.0 * str) * (0.6 + 5.0 * age);
	float ang = rnd * 6.28 + TIME * 0.04 * (rnd - 0.5);
	vec2 v = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * VERTEX.xy * size;
	vec3 vc = (VIEW_MATRIX * vec4(c, 1.0)).xyz;
	// a puff the camera is inside covers the screen many times over: shrink it away
	// (fill rate, not looks: a soft fog of puffs the camera sits in reads the same)
	float near_k = smoothstep(0.3, 1.0, -vc.z / max(size, 1.0));
	VERTEX = vc + vec3(v * near_k, 0.0);
	str *= near_k;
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
