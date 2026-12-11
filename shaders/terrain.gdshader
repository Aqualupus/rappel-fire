shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// --- data (cell centres sit at (i + 0.5) * cell_m)
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D cover_tex : filter_nearest, repeat_disable;   // fuel type, surface x10, road, water
uniform sampler2D history_tex : filter_nearest, repeat_disable; // yrs since fire, severity, count, density|type
uniform sampler2D fuel_lut : filter_nearest, repeat_disable;
uniform sampler2D mask_tex : filter_linear, repeat_disable;     // canopy, grass, recent crown fire
uniform sampler2D lines_tex : filter_linear, repeat_disable;    // road, water (5 m, softened)
uniform sampler2D detail_tex : filter_linear_mipmap_anisotropic, repeat_enable; // 4 seamless noises
uniform float tree_far = 3200.0;   // trees are drawn out to here; beyond, paint the canopy
uniform vec2 map_cells;
uniform float cell_m = 10.0;
uniform float base_h = 0.0;
uniform float level_n = 96.0;

// --- per clipmap level
instance uniform float level_scale;
instance uniform vec2 level_origin;
instance uniform vec4 inner_bounds;

// --- presentation
uniform int overlay_mode = 0;      // 0 none, 1 fuel load, 2 years since fire, 3 times burnt, 4 last severity, 5 fuel type
uniform float overlay_strength = 0.85;
uniform bool contours = false;
uniform bool grid_km = false;
uniform vec2 hover_cell = vec2(-10.0);

// fire sim (scripts/fire_sim.gd): arrival time s, info (log I, flame/60, severity/3, flags), 200 m summary
global uniform sampler2D fire_t;
global uniform sampler2D fire_info;
global uniform sampler2D fire_coarse;
global uniform float fire_now;
global uniform bool fire_on;
global uniform vec4 fire_map;   // cell m, width, height, cells per coarse cell
global uniform sampler2D fire_wet;  // water drops: L/m2 at drop time, drop time (s); b = retardant L/m2
global uniform float daylight;  // 1 day .. 0 night (scripts/main.gd)

varying vec3 world_pos;
varying float wall;

float h_at(vec2 xz) {
	return textureLod(height_tex, xz / (map_cells * cell_m), 0.0).r;
}

void vertex() {
	vec2 g = VERTEX.xz;                       // integer grid coords -n..n
	vec2 p = level_origin + g * level_scale;
	// morph odd vertices onto the coarser grid near this level's outer edge
	vec2 d = abs(p - level_origin) / (level_n * level_scale);
	float m = clamp((max(d.x, d.y) - 0.7) / 0.25, 0.0, 1.0);
	vec2 gl = (p / level_scale);
	vec2 odd = mod(gl, 2.0);
	p -= odd * level_scale * m;

	vec2 size = map_cells * cell_m;
	vec2 cp = clamp(p, vec2(0.0), size);
	float beyond = max(abs(cp.x - p.x), abs(cp.y - p.y));
	float h;
	wall = 0.0;
	if (beyond <= 0.0) {
		h = h_at(p);
	} else if (beyond < level_scale * 1.01) {
		h = h_at(cp);               // carry the surface right to the table edge
	} else {
		h = base_h;                 // drop down the side of the sand table
		wall = 1.0;
	}
	world_pos = vec3(cp.x, h, cp.y);
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world_pos, 1.0)).xyz;
}

// cheap value noise for ground variation
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
	float v = 0.0, a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p *= 2.03; a *= 0.5; }
	return v;
}

vec4 coarse_bilinear(vec2 p) {
	// p in coarse texels; manual filtering (the sim texture has no sampler settings)
	vec2 q = p - 0.5;
	ivec2 i = ivec2(floor(q));
	vec2 f = fract(q);
	ivec2 mx = textureSize(fire_coarse, 0) - 1;
	vec4 a = texelFetch(fire_coarse, clamp(i, ivec2(0), mx), 0);
	vec4 b = texelFetch(fire_coarse, clamp(i + ivec2(1, 0), ivec2(0), mx), 0);
	vec4 c = texelFetch(fire_coarse, clamp(i + ivec2(0, 1), ivec2(0), mx), 0);
	vec4 d = texelFetch(fire_coarse, clamp(i + ivec2(1, 1), ivec2(0), mx), 0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec3 ramp(float t, vec3 a, vec3 b, vec3 c, vec3 e) {
	t = clamp(t, 0.0, 1.0) * 3.0;
	if (t < 1.0) return mix(a, b, t);
	if (t < 2.0) return mix(b, c, t - 1.0);
	return mix(c, e, t - 2.0);
}

void fragment() {
	vec2 xz = world_pos.xz;
	if (xz.x > inner_bounds.x && xz.x < inner_bounds.z && xz.y > inner_bounds.y && xz.y < inner_bounds.w)
		discard;

	vec3 wn;
	vec3 col;
	if (wall > 0.001) {
		// side of the sand table: layered earth
		wn = normalize(cross(dFdy(world_pos), dFdx(world_pos)));
		float band = vnoise(vec2(world_pos.y * 0.02, (xz.x + xz.y) * 0.0005));
		col = mix(vec3(0.36, 0.26, 0.17), vec3(0.48, 0.37, 0.24), band);
		ROUGHNESS = 0.9;
	} else {
		// normal from the DEM at 10 m
		float e = cell_m;
		float hl = h_at(xz - vec2(e, 0.0)), hr = h_at(xz + vec2(e, 0.0));
		float hu = h_at(xz - vec2(0.0, e)), hd = h_at(xz + vec2(0.0, e));
		wn = normalize(vec3(hl - hr, 2.0 * e, hu - hd));

		float dist = length(world_pos - CAMERA_POSITION_WORLD);
		vec2 uvm = xz / (map_cells * cell_m);
		vec4 msk = texture(mask_tex, uvm);
		vec2 ln = texture(lines_tex, uvm).rg;
		vec4 d1 = texture(detail_tex, xz / 6.0);
		vec4 d2 = texture(detail_tex, xz / 47.0);
		vec4 d3 = texture(detail_tex, xz / 1.6);
		vec4 d4 = texture(detail_tex, xz / 15.0 + 0.37);
		float near = 1.0 - smoothstep(300.0, 900.0, dist);
		// fine relief so close ground isn't flat
		wn = normalize(wn + vec3(d3.b - 0.5, 0.0, d3.a - 0.5) * 0.35 * near + vec3(d1.r - 0.5, 0.0, d1.g - 0.5) * 0.2 * near);

		ivec2 c = clamp(ivec2(floor(xz / cell_m)), ivec2(0), ivec2(map_cells) - 1);
		vec4 cov = texelFetch(cover_tex, c, 0);
		vec4 his = texelFetch(history_tex, c, 0);
		int ft = int(cov.r * 255.0 + 0.5);
		// organic vegetation edges: look the fuel type up through a warped position
		vec2 warp = (vec2(d2.a, d2.r) - 0.5) * 16.0 + (vec2(d4.b, d4.g) - 0.5) * 6.0;
		ivec2 cw = clamp(ivec2(floor((xz + warp) / cell_m)), ivec2(0), ivec2(map_cells) - 1);
		int ftw = int(texelFetch(cover_tex, cw, 0).r * 255.0 + 0.5);
		vec3 lut = texelFetch(fuel_lut, ivec2(ftw, 0), 0).rgb;

		// --- fire: soft burnt edge from the 4 nearest cells, broken up by noise
		float burnt = 0.0, sev = 0.0, flaming = 0.0, smoulder = 0.0, tc = 1e9, tb = 1e9;
		vec4 finfo = vec4(0.0);
		bool fgrass = false;
		if (fire_on) {
			vec2 q = xz / cell_m - 0.5;
			ivec2 i0 = ivec2(floor(q));
			vec2 fq = fract(q);
			ivec2 mx = ivec2(map_cells) - 1;
			float t00 = texelFetch(fire_t, clamp(i0, ivec2(0), mx), 0).r;
			float t10 = texelFetch(fire_t, clamp(i0 + ivec2(1, 0), ivec2(0), mx), 0).r;
			float t01 = texelFetch(fire_t, clamp(i0 + ivec2(0, 1), ivec2(0), mx), 0).r;
			float t11 = texelFetch(fire_t, clamp(i0 + ivec2(1, 1), ivec2(0), mx), 0).r;
			float b = mix(mix(step(t00, fire_now), step(t10, fire_now), fq.x), mix(step(t01, fire_now), step(t11, fire_now), fq.x), fq.y);
			burnt = smoothstep(0.3, 0.7, b + (d1.r - 0.5) * 0.5 + (d3.r - 0.5) * 0.3);
			if (max(max(t00, t10), max(t01, t11)) <= fire_now)
				tb = mix(mix(t00, t10, fq.x), mix(t01, t11, fq.x), fq.y);
			tc = texelFetch(fire_t, c, 0).r;
			if (tc <= fire_now) {
				finfo = texelFetch(fire_info, c, 0);
				sev = finfo.b * 3.0;
				fgrass = (int(finfo.a * 255.0 + 0.5) & 1) != 0;
				float age = fire_now - tc;
				flaming = 1.0 - smoothstep(0.0, fgrass ? 25.0 : 120.0, age);
				smoulder = fgrass ? 0.0 : exp(-age / 500.0);
			}
		}

		float canopy = msk.r;
		float grass = msk.g;
		float crownfire = msk.b;
		// --- forest floor: litter and strips of bark, patches of understorey
		vec3 litter = mix(vec3(0.33, 0.26, 0.18), vec3(0.50, 0.40, 0.27), d1.r);
		litter = mix(litter, vec3(0.62, 0.55, 0.42), smoothstep(0.72, 0.9, d3.g) * 0.6); // pale bark strips
		litter = mix(litter, lut * vec3(0.9, 1.05, 0.85), smoothstep(0.45, 0.75, d2.g) * 0.65); // understorey
		// --- summer-cured grass, greener where moist
		vec3 cured = mix(vec3(0.74, 0.65, 0.40), vec3(0.62, 0.56, 0.33), d1.g);
		cured = mix(cured, vec3(0.48, 0.52, 0.29), smoothstep(0.55, 0.85, d2.r) * 0.55);
		cured = mix(cured, vec3(0.58, 0.58, 0.40), float(ftw == 16) * 0.6); // snowgrass tussock
		vec3 ground = mix(litter, cured, grass);
		ground *= 0.82 + 0.32 * d3.r;
		ground *= 0.9 + 0.2 * d4.a;
		// rock and bare soil on steep faces
		float slope = 1.0 - wn.y;
		vec3 rock = mix(vec3(0.43, 0.40, 0.36), vec3(0.60, 0.57, 0.52), d1.a) * (0.8 + 0.3 * d3.g);
		ground = mix(ground, rock, smoothstep(0.30, 0.52, slope + (d2.r - 0.5) * 0.18));
		// trees overhead shade the floor
		ground *= 1.0 - canopy * 0.35;
		// burnt ground: black, with white ash where it burnt hot; light fires leave patches
		vec3 ash = mix(vec3(0.06, 0.055, 0.05), vec3(0.19, 0.18, 0.17), d3.g);
		ash = mix(ash, vec3(0.55, 0.53, 0.50), smoothstep(0.6, 0.85, d1.b) * clamp(sev - 1.5, 0.0, 1.0));
		float patchy = sev < 1.5 ? smoothstep(0.15, 0.4, d2.g + (d1.g - 0.5) * 0.4) : 1.0;
		ground = mix(ground, ash, burnt * patchy);

		// --- forest roof, drawn where the 3D trees stop
		vec3 roof = mix(vec3(0.15, 0.20, 0.11), vec3(0.25, 0.30, 0.17), d2.g);
		roof = mix(roof, lut * 0.8, 0.25);
		// individual crowns with dark gaps between them
		float crowns = smoothstep(0.35, 0.65, texture(detail_tex, xz / 9.0).g);
		roof *= mix(0.45, 1.15, crowns) * (0.85 + 0.3 * d4.r);
		roof = mix(roof, vec3(0.36, 0.42, 0.25) * (0.85 + 0.3 * d1.r), crownfire * 0.55); // regrowth
		// scorched crowns go brown; crown fire leaves black stems over ash
		vec3 scorched = mix(vec3(0.45, 0.29, 0.14), vec3(0.34, 0.23, 0.12), d2.g);
		vec3 consumed = mix(vec3(0.09, 0.08, 0.07), vec3(0.24, 0.22, 0.20), d1.r);
		roof = mix(roof, sev >= 2.5 ? consumed : scorched, burnt * (sev >= 1.5 ? 1.0 : 0.3));
		float far = smoothstep(tree_far * 0.7, tree_far * 1.05, dist);
		// between the far tree pictures the floor reads as shaded canopy
		float mid = smoothstep(450.0, 1400.0, dist) * 0.6;
		col = mix(ground, roof, clamp(canopy * 1.15, 0.0, 1.0) * max(far, mid));

		// --- tracks and water from the smoothed 5 m masks
		float roadclass = cov.b * 255.0;
		float road = smoothstep(0.22, 0.5, ln.r);
		vec3 gravel = mix(vec3(0.66, 0.58, 0.45), vec3(0.76, 0.69, 0.56), d3.g) * (0.9 + 0.2 * d1.b);
		vec3 bitumen = vec3(0.24, 0.24, 0.25) * (0.9 + 0.2 * d3.r);
		col = mix(col, ln.r > 0.95 && roadclass > 0.5 && roadclass < 4.5 ? bitumen : gravel, road * 0.92);
		float wat = smoothstep(0.25, 0.55, ln.g);
		col = mix(col, vec3(0.13, 0.20, 0.21) * (0.9 + 0.2 * d1.r), wat);
		// ground and canopy darkened where a water drop landed, fading as it dries (fire_sim.glsl WET_DRY)
		float wetv = 0.0;
		if (fire_on) {
			vec3 wv = texelFetch(fire_wet, c, 0).rgb;
			wetv = clamp(max(wv.r - (fire_now - wv.g) * 0.0004, 0.0) / 1.2, 0.0, 1.0);
			col = mix(col, col * vec3(0.50, 0.56, 0.66), wetv * 0.85);
			// retardant stains the ground and canopy pink-red and stays, unless the fire has
			// since burnt through it: then it's black ground with only a trace of pink
			float retv = clamp(wv.b / 0.8, 0.0, 1.0) * (1.0 - 0.85 * burnt);
			col = mix(col, vec3(0.78, 0.22, 0.30) * (0.75 + 0.4 * dot(col, vec3(0.33))), retv * 0.75);
		}

		// --- planning overlays
		vec3 ov = col;
		if (overlay_mode == 1) {
			float load = cov.g * 25.5;   // surface t/ha
			ov = ramp(load / 20.0, vec3(0.95, 0.95, 0.75), vec3(0.98, 0.80, 0.30), vec3(0.92, 0.40, 0.12), vec3(0.55, 0.05, 0.08));
			if (ft == 0) ov = vec3(0.5);
		} else if (overlay_mode == 2) {
			float yrs = his.r * 255.0;
			ov = yrs > 254.0 ? vec3(0.10, 0.30, 0.12)
				: ramp(yrs / 60.0, vec3(0.95, 0.25, 0.08), vec3(0.98, 0.65, 0.20), vec3(0.70, 0.75, 0.30), vec3(0.15, 0.40, 0.15));
		} else if (overlay_mode == 3) {
			float n = his.b * 255.0;
			ov = ramp(n / 8.0, vec3(0.92, 0.92, 0.88), vec3(0.98, 0.75, 0.35), vec3(0.88, 0.30, 0.15), vec3(0.35, 0.05, 0.25));
		} else if (overlay_mode == 4) {
			int s = int(his.g * 255.0 + 0.5);
			ov = s == 0 ? vec3(0.85, 0.85, 0.80)
				: s == 1 ? vec3(0.55, 0.0, 0.05)
				: (s == 2 || s == 4) ? vec3(0.90, 0.25, 0.05)
				: s == 3 ? vec3(0.98, 0.60, 0.15)
				: s == 5 ? vec3(0.98, 0.90, 0.40)
				: vec3(0.6, 0.5, 0.6);
		} else if (overlay_mode == 5) {
			ov = vec3(hash(vec2(float(ft), 1.7)), hash(vec2(float(ft), 9.1)), hash(vec2(float(ft), 4.4))) * 0.8 + 0.15;
		} else if (overlay_mode == 6) {
			// fire spread: colour by hours since the cell burnt, black line each whole hour
			if (tc <= fire_now) {
				float hrs = (fire_now - tc) / 3600.0;
				ov = ramp(hrs / 10.0, vec3(1.0, 0.92, 0.35), vec3(0.98, 0.50, 0.12), vec3(0.78, 0.12, 0.18), vec3(0.32, 0.10, 0.42));
				if (tb < 1e8) {
					float th = tb / 3600.0;
					float line = 1.0 - smoothstep(0.0, fwidth(th) * 1.3, abs(fract(th + 0.5) - 0.5));
					ov = mix(ov, vec3(0.05), line * 0.85);
				}
				ov = mix(ov, vec3(1.0, 1.0, 0.85), flaming);
			} else {
				ov = col;
			}
		} else if (overlay_mode == 7) {
			// fire intensity where it has burnt, in the suppression bands (kW/m)
			if (tc <= fire_now) {
				float I = exp(finfo.r * 11.5129) - 1.0;
				ov = I < 500.0 ? vec3(0.35, 0.75, 0.35)       // hand tools
					: I < 2000.0 ? vec3(0.95, 0.88, 0.30)     // machinery
					: I < 4000.0 ? vec3(0.98, 0.58, 0.15)     // aircraft
					: I < 10000.0 ? vec3(0.88, 0.18, 0.10)    // indirect attack only
					: vec3(0.45, 0.05, 0.30);                 // uncontrollable
			} else {
				ov = col;
			}
		}
		if (overlay_mode != 0) {
			if (overlay_mode < 6) {
				ov = mix(ov, vec3(1.0), road);
				ov = mix(ov, vec3(0.15, 0.40, 0.85), wat);
			}
			col = mix(col, ov, overlay_strength);
			// planning colours stay readable after dark
			EMISSION = pow(max(ov, vec3(0.0)), vec3(2.2)) * overlay_strength * 0.35 * (1.0 - daylight);
		}

		// contour lines every 20 m, index every 100 m
		if (contours) {
			float h = world_pos.y;
			float fw = fwidth(h);
			float minor = 1.0 - smoothstep(0.0, fw * 1.2, abs(fract(h / 20.0 + 0.5) - 0.5) * 20.0);
			float major = 1.0 - smoothstep(0.0, fw * 1.8, abs(fract(h / 100.0 + 0.5) - 0.5) * 100.0);
			col = mix(col, vec3(0.30, 0.18, 0.08), max(minor * 0.35, major * 0.75));
		}
		if (grid_km) {
			vec2 f = abs(fract(xz / 1000.0 + 0.5) - 0.5) * 1000.0;
			vec2 fw = fwidth(xz) * 1.2;
			float gl = 1.0 - smoothstep(0.0, 1.0, min(f.x / fw.x, f.y / fw.y));
			col = mix(col, vec3(0.05, 0.10, 0.25), gl * 0.6);
		}
		// hovered cell outline
		vec2 hc = (xz / cell_m) - hover_cell;
		if (hc.x > 0.0 && hc.y > 0.0 && hc.x < 1.0 && hc.y < 1.0) col = mix(col, vec3(1.0, 1.0, 0.2), 0.6);
		ROUGHNESS = mix(0.95, 0.3, wat);

		// --- fire glow: flames, then embers, then a smooth glow seen from far away
		if (fire_on) {
			vec3 emis = vec3(0.0);
			float flick = 0.55 + 0.45 * vnoise(xz * 0.35 + vec2(TIME * 3.0, TIME * 1.7));
			emis += vec3(6.0, 1.9, 0.3) * flaming * burnt * flick;
			// glowing logs and stumps: sparse spots that dim over ~10 minutes
			float ember = smoothstep(0.80, 0.92, d3.r * 0.5 + d1.g * 0.5 + 0.2 * vnoise(xz * 0.6 + TIME * 0.5));
			emis += vec3(1.4, 0.28, 0.03) * smoulder * ember * burnt * (1.0 - flaming);
			vec4 co = coarse_bilinear(xz / (cell_m * fire_map.w));
			float farv = smoothstep(5000.0, 14000.0, dist) * (overlay_mode >= 6 ? 0.3 : 1.0);
			emis += vec3(1.8, 0.5, 0.08) * clamp(co.r * 3.0, 0.0, 1.0) * farv;
			EMISSION += emis;
		}
	}
	ALBEDO = pow(max(col, vec3(0.0)), vec3(2.2)); // colours above are authored in sRGB
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
