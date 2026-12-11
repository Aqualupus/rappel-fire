shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// Shared by bark (is_leaf = false), foliage cards (is_leaf = true) and far
// impostors (lod_mode = 1, is_leaf = true, leaf_tex = baked snapshot).
// INSTANCE_CUSTOM: r = char height (model units), g = tint variation 0..1,
//                  b = scorched-crown fraction, a = tree scale.
// Each tree picks its own near/far switch distance (jittered), so there are
// no tile-shaped seams; the losing version collapses to a point.

uniform bool is_leaf = false;
uniform sampler2D leaf_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float sway = 1.0;
uniform int lod_mode = 0;          // 0 = near mesh, 1 = far impostor
uniform vec3 view_pos;             // set from script (same for shadow passes)
uniform float lod_dist = 520.0;
uniform float lod_band = 160.0;
uniform float far_end = 3200.0;
uniform bool consumable = false;   // ferns and shrubs: gone once burnt

global uniform sampler2D fire_t;
global uniform sampler2D fire_info;
global uniform sampler2D fire_wet;
global uniform float fire_now;
global uniform bool fire_on;
global uniform vec4 fire_map;

varying float local_h;
varying float tint;
varying float char_h;
varying float scorch;
varying float ret;   // retardant on the crown (pink stain)

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() {
	vec3 wp = MODEL_MATRIX[3].xyz;
	float d = distance(wp, view_pos);
	float j = hash(wp.xz + 3.1);
	float cut = lod_dist + (j - 0.5) * lod_band;
	bool show = lod_mode == 0 ? d <= cut : (d > cut && d < far_end + (j - 0.5) * 600.0);
	if (show) {
		local_h = VERTEX.y;
		char_h = INSTANCE_CUSTOM.r;
		tint = INSTANCE_CUSTOM.g;
		scorch = INSTANCE_CUSTOM.b;
		ret = 0.0;
		// this sim's fire: char the trunk, scorch or burn off the crown
		if (fire_on) {
			ivec2 fc = clamp(ivec2(floor(wp.xz / fire_map.x)), ivec2(0), ivec2(fire_map.yz) - 1);
			float ft = texelFetch(fire_t, fc, 0).r;
			ret = clamp(texelFetch(fire_wet, fc, 0).b / 0.8, 0.0, 1.0);
			if (ft <= fire_now) {
				ret *= 0.15;   // burnt through: scorched or gone, not pink
				vec4 fi = texelFetch(fire_info, fc, 0);
				float sev = fi.b * 3.0;
				float sc = max(INSTANCE_CUSTOM.a, 0.05);
				char_h = max(char_h, fi.g * 60.0 * 1.6 / sc);
				if (is_leaf) {
					if (sev > 2.5 || consumable) show = false;
					else if (sev > 1.5) scorch = 1.0;
				}
			}
		}
		float ph = hash(wp.xz) * 6.28;
		// gentle canopy sway, more at the top and on leaves
		float k = pow(max(VERTEX.y, 0.0) * 0.03, 1.6) * sway;
		float leafk = (is_leaf && lod_mode == 0) ? 0.08 * sin(TIME * 3.1 + ph + VERTEX.x * 2.0) : 0.0;
		VERTEX.x += (sin(TIME * 0.9 + ph) * 0.06 + leafk) * k;
		VERTEX.z += (cos(TIME * 0.7 + ph) * 0.04) * k;
	}
	if (!show) VERTEX = vec3(0.0);
}

void fragment() {
	if (is_leaf) {
		vec4 t = texture(leaf_tex, UV);
		vec3 c = t.rgb * COLOR.rgb;
		c *= mix(0.85, 1.12, tint);
		c = mix(c, c * vec3(1.15, 0.95, 0.8), tint * 0.3);
		c = mix(c, vec3(0.42, 0.30, 0.16), scorch);
		c = mix(c, vec3(0.80, 0.24, 0.32), ret * 0.65);
		if (lod_mode == 1) c *= 0.82;   // the baked picture already has some lighting in it
		ALBEDO = c;
		ALPHA = t.a;
		// far pictures lose coverage in their small mips; keep them leafy
		ALPHA_SCISSOR_THRESHOLD = lod_mode == 1 ? 0.18 : 0.45;
		ROUGHNESS = 0.8;
		BACKLIGHT = vec3(0.25, 0.3, 0.12);
	} else {
		vec3 c = COLOR.rgb;
		// vertical bark streaks and peeling patches
		float s = hash(vec2(floor(UV.x * 14.0), floor(UV.y * 0.6)));
		float strip = hash(vec2(floor(UV.x * 6.0), floor(UV.y * 2.0)));
		float fine = hash(vec2(floor(UV.x * 40.0), floor(UV.y * 3.0)));
		c *= 0.82 + 0.3 * s;
		c *= 0.94 + 0.12 * fine;
		c = mix(c, c * vec3(1.05, 0.95, 0.85), step(0.8, strip) * 0.6);
		c *= mix(0.92, 1.06, tint);
		// fire char up the trunk, ragged edge
		float edge = char_h * (0.7 + 0.6 * hash(vec2(floor(UV.x * 5.0), char_h)));
		c = mix(c, vec3(0.05, 0.045, 0.04), step(local_h, edge) * step(0.01, char_h));
		ALBEDO = c;
		ROUGHNESS = 0.9;
	}
}
