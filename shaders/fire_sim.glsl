#[compute]
#version 450
// Bushfire spread on the 10 m grid, PHOENIX-style.
//   forest: McArthur Mk5 (FFDI with wind adjusted by the fuel's wind reduction
//           factor, ROS = 0.0012 FFDI W), flame height decides whether elevated
//           and bark fuel join in
//   grass:  CSIRO grassland model (Cheney et al. 1998) with curing (Cruz 2015)
//   slope:  ROS x exp(0.069 * slope deg) along each spread direction
//   shelter: the wind near the ground drops behind ridges and in gullies (max upwind
//           slope "Sx" over 350 m): a lee slope fire is barely wind-driven, so it
//           backs up to the ridge faster than it runs down with the wind
//   understorey: in forest the fire's shape comes from the wind under the canopy
//   shape:  elliptical spread with length:breadth from wind speed
//   embers: PHOENIX ember production / launch / viability on a 200 m grid
//   build-up: a new fire (ignition, spot, back burn) starts at 20 % of its
//           steady rate and builds up over ~15 min (forest) / ~5 min (grass)
//   control lines: a line cell only lets fire in from a neighbour burning
//           hotter than the line's holding intensity; crews put out edges
//           burning below their limit (flag 8 = out)
// Arrival time is relaxed over a 16-neighbour stencil (8 + knight moves).
//
// modes: 0 spread, 1 stats, 2 coarse grid + embers, 3 ignite disc, 4 reset,
//        5 paint control line, 6 put out disc, 7 crew safety query, 8 area status,
//        9 water drop (knocks down flames, wets fuel; wet fuel slows spread until it dries)
//          or a retardant drop (curing = 1): also leaves fire-retardant salts that slow spread for hours

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict image2D t_img;       // arrival time (s); NEVER = not reached
layout(set = 0, binding = 1, rgba8) uniform restrict image2D info_img;   // log intensity, flame/60 m, severity/3, flags/255
layout(set = 0, binding = 2, rgba8) uniform restrict image2D fuel_img;   // surface, elevated, bark (t/ha x10 /255), fuel code
layout(set = 0, binding = 3, r32f) uniform restrict readonly image2D h_img;
layout(set = 0, binding = 4, std430) restrict readonly buffer Lut { vec4 lut[]; };  // per code: (wrf, moist, canopy, grass), (bark kind, grazed, 0, 0)
layout(set = 0, binding = 5, std430) restrict buffer Coarse { uint coarse[]; };     // 8 per 200 m cell
layout(set = 0, binding = 6, std430) restrict buffer Stats { uint stats[]; };
layout(set = 0, binding = 7, rgba16f) uniform restrict writeonly image2D coarse_img;
layout(set = 0, binding = 8, r8) uniform restrict image2D line_img;       // control line: holding intensity / 5000 kW/m
layout(set = 0, binding = 9, r32f) uniform restrict image2D origin_img;   // when the fire run reaching this cell was lit
layout(set = 0, binding = 10, std430) restrict readonly buffer Query { vec4 qpos[]; };  // crew cells (x, y, 0, 0)
layout(set = 0, binding = 11, std430) restrict writeonly buffer Area { uint area[]; };   // mode 8 output, 1 per cell
layout(set = 0, binding = 12, rgba32f) uniform restrict image2D wet_img;  // water on the fuel: L/m2 at drop time, drop time; b = retardant L/m2 (doesn't dry)

layout(push_constant, std430) uniform PC {
	int mode; int ox; int oy; int w; int h; int p0; int step; int flags;
	float t_now; float spot_dt; float u10; float wtx;
	float wtz; float temp; float dew; float df;
	float curing; float h_ref; float sun; float sample_p;
	float spot_rate; float cell; float win_forest; float win_grass;
} pc;

const int CO = 20;
const uint FRONT_CAP = 16384u;
const uint PLUME_CAP = 4096u;
const uint HEADER = 16u;
const uint QUERY_AT = HEADER + FRONT_CAP * 2u + PLUME_CAP * 2u;   // 4 uints per crew member
const uint BREACH_AT = QUERY_AT + 16u * 4u;                         // after QUERY_CAP (16) crew queries
const uint QUERY_CAP = 16u;
const float LINE_I = 5000.0;
const int OUT = 8;
const float WET_DRY = 0.0004;   // L/m2 evaporating per s: the middle of a drop (~1.25 L/m2) dries in ~50 min
const float NEVER = 1e9;
const float LOG_I = 11.5129; // ln(100001)

// coarse cell slots
const uint C_BURNING = 0u, C_SUM_I = 1u, C_MAX_I = 2u, C_BARK = 3u, C_FLAME = 4u, C_BURNT = 5u, C_SMOULDER = 6u, C_KIND = 7u;

const ivec2 OFS[16] = ivec2[16](
	ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1),
	ivec2(1, 1), ivec2(1, -1), ivec2(-1, 1), ivec2(-1, -1),
	ivec2(2, 1), ivec2(2, -1), ivec2(-2, 1), ivec2(-2, -1),
	ivec2(1, 2), ivec2(1, -2), ivec2(-1, 2), ivec2(-1, -2));

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}
float rnd(inout uint s) { s = pcg(s); return float(s) / 4294967295.0; }

bool inside(ivec2 c, ivec2 sz) { return c.x >= 0 && c.y >= 0 && c.x < sz.x && c.y < sz.y; }
bool burnable(vec4 f) { return f.a > 0.5 / 255.0 && f.r > 0.5 / 255.0; }
float line_at(ivec2 c) { return imageLoad(line_img, c).r * LINE_I; }
int flags_at(ivec2 c) { return int(imageLoad(info_img, c).a * 255.0 + 0.5); }
// Retardant holds a fire like a control line unless the fire is hotter than ~RET_HOLD kW/m per L/m2
// (a ~1 L/m2 line stops a moderate head fire); where a hot run breaches it, spread is still slowed.
const float RET_HOLD = 2500.0;
const float RET_K = 1.5;
float ret_at(ivec2 c) { return imageLoad(wet_img, c).b; }
float wet_at(ivec2 c) { vec2 w = imageLoad(wet_img, c).rg; return max(w.r - (pc.t_now - w.g) * ((pc.flags & 2) != 0 ? 0.0 : WET_DRY), 0.0); }   // flag 2: never dries (testing)
float accel(float age, bool grass) { return 1.0 - 0.8 * exp(-max(age, 0.0) / (grass ? 300.0 : 900.0)); }
int code_of(vec4 f) { return int(f.a * 255.0 + 0.5); }

// Fraction of the open wind reaching the fuel here: low on lee slopes and in gullies,
// a little more on exposed windward slopes and crests. Sx = steepest upwind horizon.
float shelter(ivec2 c, float hc) {
	if ((pc.flags & 8) != 0) return 1.0;   // flag 8: old model (testing)
	vec2 up = -vec2(pc.wtx, pc.wtz);
	ivec2 mx = imageSize(h_img) - 1;
	const float D[6] = float[6](30.0, 60.0, 100.0, 160.0, 240.0, 350.0);
	float sx = -90.0;
	for (int i = 0; i < 6; i++) {
		ivec2 q = clamp(c + ivec2(round(up * D[i] / pc.cell)), ivec2(0), mx);
		sx = max(sx, degrees(atan((imageLoad(h_img, q).r - hc) / D[i])));
	}
	return clamp(1.0 - 0.035 * sx, 0.3, 1.1);
}

struct Head {
	float ros;     // head rate of spread, km/h (flat ground)
	float lb;      // length : breadth
	float w;       // fuel feeding the spread, t/ha
	float wtot;    // fuel consumed (adds bark), t/ha
	float ign;     // chance an ember landing here starts a fire
	bool grass;
	float canopy;
	float hc;      // ground height
};

Head head_fire(ivec2 c, vec4 f) {
	Head o;
	int code = code_of(f);
	vec4 L0 = lut[code * 2];
	vec4 L1 = lut[code * 2 + 1];
	float ws = f.r * 25.5, we = f.g * 25.5, wb = f.b * 25.5;
	ivec2 mx = imageSize(h_img) - 1;
	o.hc = imageLoad(h_img, c).r;
	// air at this elevation: 6.5 C/km lapse from the reference station, same dew point
	float T = pc.temp - 0.0065 * (o.hc - pc.h_ref);
	float dew = min(pc.dew, T - 0.5);
	float rh = clamp(100.0 * exp(17.625 * dew / (243.04 + dew) - 17.625 * T / (243.04 + T)), 2.0, 100.0);
	// sunny north faces dry out; shaded south faces stay moister
	float hn = imageLoad(h_img, clamp(c + ivec2(0, -1), ivec2(0), mx)).r;
	float hs = imageLoad(h_img, clamp(c + ivec2(0, 1), ivec2(0), mx)).r;
	float he = imageLoad(h_img, clamp(c + ivec2(1, 0), ivec2(0), mx)).r;
	float hw = imageLoad(h_img, clamp(c + ivec2(-1, 0), ivec2(0), mx)).r;
	vec2 g = vec2(he - hw, hs - hn) / (2.0 * pc.cell);
	float steep = length(g);
	float north = steep > 1e-4 ? g.y / steep : 0.0;
	float moist = L0.y - 3.0 * north * (steep / sqrt(1.0 + steep * steep)) * pc.sun;
	o.grass = L0.w > 0.5;
	o.canopy = L0.z;
	float U = pc.u10 * shelter(c, o.hc);
	if (o.grass) {
		float mf = 9.575 - 0.19625 * T + 0.1356 * rh + moist;
		float phim = mf < 12.0 ? exp(-0.108 * mf) : (U <= 10.0 ? 0.684 - 0.0342 * mf : 0.547 - 0.0228 * mf);
		phim = max(phim, 0.0);
		float cur = pc.curing - (code == 16 ? 15.0 : 0.0);   // alpine snowgrass stays greener
		float phic = 1.036 / (1.0 + 103.989 * exp(-0.0996 * (cur - 20.1)));
		float r;
		if (ws < 1.5)                      // eaten out
			r = U < 5.0 ? 0.055 + 0.184 * U : 0.55 + 0.357 * pow(U - 5.0, 0.844);
		else if (L1.y > 0.5 || ws < 4.0)   // grazed / cut
			r = U < 5.0 ? 0.054 + 0.209 * U : 1.1 + 0.715 * pow(U - 5.0, 0.844);
		else                                // natural
			r = U < 5.0 ? 0.054 + 0.269 * U : 1.4 + 0.838 * pow(U - 5.0, 0.844);
		o.ros = r * phim * phic;
		o.lb = U < 5.0 ? 1.0 + 0.26 * U : 1.1 * pow(U, 0.464);
		o.w = ws;
		o.wtot = ws;
		o.ign = clamp(phim * phic * 1.1 - 0.1, 0.0, 0.9);
	} else {
		// Mk5 was built for a forest with a wind reduction factor of 3
		float V = min(U * 3.0 / max(L0.x, 0.5), 70.0);
		float ffdi = 2.0 * exp(-0.45 + 0.987 * log(max(pc.df, 0.1)) - 0.0345 * rh + 0.0338 * T + 0.0234 * V);
		ffdi *= exp(-0.1035 * moist);   // ~3 % RH per 1 % extra fuel moisture
		float rs = 0.0012 * ffdi * ws;
		float fh = 13.0 * rs + 0.24 * ws - 2.0;
		float avail = clamp(fh - 1.0, 0.0, 1.0);   // flames < 1 m: surface only; > 2 m: all strata
		o.w = ws + avail * we;
		o.wtot = o.w + avail * wb;
		o.ros = ffdi < 1.0 ? 0.0 : 0.0012 * ffdi * o.w;
		// shape from the wind under the canopy: wetter, taller forest (wrf > 3) burns rounder
		float Ul = (pc.flags & 8) != 0 ? U : U * 3.0 / max(L0.x, 3.0);
		o.lb = min(1.0 + 0.0012 * pow(Ul, 2.154), 8.0);
		o.ign = clamp((ffdi - 5.0) / 45.0, 0.0, 0.85);
	}
	return o;
}

void write_info(ivec2 c, float I, float flame, int sev, int flags) {
	imageStore(info_img, c, vec4(log(I + 1.0) / LOG_I, clamp(flame / 60.0, 0.0, 1.0), float(sev) / 3.0, float(flags) / 255.0));
}

// ------------------------------------------------------------------ spread
void spread(ivec2 c) {
	ivec2 sz = imageSize(t_img);
	float Tc = imageLoad(t_img, c).r;
	if (Tc <= pc.t_now) return;
	vec4 f = imageLoad(fuel_img, c);
	if (!burnable(f)) return;

	// which of the 8 cells around can carry fire (stops corner-cutting across breaks)
	bool nb[9];
	for (int y = -1; y <= 1; y++)
		for (int x = -1; x <= 1; x++) {
			ivec2 q = c + ivec2(x, y);
			nb[(y + 1) * 3 + x + 1] = inside(q, sz) && burnable(imageLoad(fuel_img, q)) && line_at(q) <= 0.0;
		}

	Head hd = head_fire(c, f);
	if (hd.ros <= 0.0) {
		if (Tc < NEVER) imageStore(t_img, c, vec4(NEVER));
		return;
	}
	float e = sqrt(max(1.0 - 1.0 / (hd.lb * hd.lb), 0.0));
	vec2 wt = vec2(pc.wtx, pc.wtz);
	float hold = line_at(c);
	float wet_c = wet_at(c);   // wet fuel: ~1.5 L/m2 cuts spread to a few %
	float ret_c = ret_at(c);
	float best = NEVER, best_r = 0.0, best_o = 0.0, best_ret = 0.0;
	for (int k = 0; k < 16; k++) {
		ivec2 o = OFS[k];
		ivec2 n = c - o;
		if (!inside(n, sz)) continue;
		float wet_p = wet_c;
		float ret_p = ret_c;
		float Tn = imageLoad(t_img, n).r;
		if (Tn > pc.t_now) continue;
		if (k >= 4) {
			// cells this step passes between, relative to c
			ivec2 a, b;
			if (k < 8) { a = ivec2(0, -o.y); b = ivec2(-o.x, 0); }
			else if (abs(o.x) == 2) { a = -ivec2(sign(o.x), o.y); b = -ivec2(sign(o.x), 0); }
			else { a = -ivec2(o.x, sign(o.y)); b = -ivec2(0, sign(o.y)); }
			if (!nb[(a.y + 1) * 3 + a.x + 1] && !nb[(b.y + 1) * 3 + b.x + 1]) continue;
			// a long step can't jump a wet strip: it is slowed by the drier of the two cells it passes
			wet_p = max(wet_c, min(wet_at(c + a), wet_at(c + b)));
			ret_p = max(ret_c, min(ret_at(c + a), ret_at(c + b)));
		}
		// a burnt-out cell stops feeding its neighbours after a while (grass quickly, forest logs smoulder)
		vec4 ninf = imageLoad(info_img, n);
		int fl = int(ninf.a * 255.0 + 0.5);
		if ((fl & OUT) != 0) continue;
		if (pc.t_now - Tn > ((fl & 1) != 0 ? pc.win_grass : pc.win_forest)) continue;
		// a control line holds unless the fire next to it burns hotter than it can stop
		if (hold > 0.0 && exp(ninf.r * LOG_I) - 1.0 < hold) continue;
		if (ret_p > 0.25 && exp(ninf.r * LOG_I) - 1.0 < ret_p * RET_HOLD) continue;
		float org = imageLoad(origin_img, n).r;
		float len = length(vec2(o));
		float d = len * pc.cell;
		vec2 dir = vec2(o) / len;
		// each stencil direction stands for its ~26 degree sector: take the best rate in it,
		// otherwise a narrow wind-driven ellipse falls between directions and the head stalls
		float ang = max(acos(clamp(dot(dir, wt), -1.0, 1.0)) - 0.232, 0.0);
		float r = hd.ros * (1.0 - e) / (1.0 - e * cos(ang)) * accel(Tn - org, hd.grass) * exp(-2.0 * wet_p - RET_K * ret_p);
		// slope over ~30 m (one cell beyond each end) so 10 m gully noise doesn't dominate
		ivec2 mxs = sz - 1;
		float s = degrees(atan((imageLoad(h_img, clamp(c + o, ivec2(0), mxs)).r
			- imageLoad(h_img, clamp(n - o, ivec2(0), mxs)).r) / (3.0 * d)));
		if ((pc.flags & 1) == 0) r *= exp(0.069 * clamp(s, -20.0, 30.0));   // flag 1: flat ground (testing)
		float rms = r / 3.6;
		float cand = Tn + d / max(rms, 1e-6);
		if (cand < best) { best = cand; best_r = rms; best_o = org; best_ret = ret_p; }
	}
	imageStore(t_img, c, vec4(best));
	if (best < NEVER) imageStore(origin_img, c, vec4(best_o));
	if (best <= pc.t_now) {
		float I = 18600.0 * hd.wtot * 0.1 * best_r;      // Byram, kW/m
		float rk = best_r * 3.6;
		float fh = hd.grass ? 0.0775 * pow(I, 0.46) : max(13.0 * rk + 0.24 * hd.wtot - 2.0, 0.0775 * pow(I, 0.46) * 0.6);
		int sev = 1;
		if (hd.canopy > 0.0) {
			float scorch = 0.1483 * pow(I, 0.667);         // Van Wagner scorch height, m
			if (fh >= 0.6 * hd.canopy || I >= 12000.0) sev = 3;
			else if (scorch >= hd.canopy * 0.8) sev = 2;
		}
		write_info(c, I, fh, sev, (hd.grass ? 1 : 0) | (sev == 3 ? 4 : 0));
		if (best_ret > 0.25) {
			// spread into retardant: the fire beside it was too hot for it to hold. A running
			// total after the crew queries (the header is cleared after the spread passes)
			atomicAdd(stats[BREACH_AT], 1u);
			stats[BREACH_AT + 1u] = uint(c.x) | (uint(c.y) << 16);
		}
	}
}

// ------------------------------------------------------------------ stats
void stats_pass(ivec2 c) {
	float T = imageLoad(t_img, c).r;
	if (T > pc.t_now) return;
	ivec2 sz = imageSize(t_img);
	int cw = (sz.x + CO - 1) / CO;
	float age = pc.t_now - T;
	vec4 inf = imageLoad(info_img, c);
	int fl = int(inf.a * 255.0 + 0.5);
	bool g = (fl & 1) != 0;
	uint k = uint((c.y / CO) * cw + (c.x / CO)) * 8u;
	atomicAdd(stats[5], 1u);
	atomicMax(stats[1], uint(65535 - c.x));
	atomicMax(stats[2], uint(65535 - c.y));
	atomicMax(stats[3], uint(c.x));
	atomicMax(stats[4], uint(c.y));
	atomicAdd(coarse[k + C_BURNT], 1u);
	if ((fl & OUT) != 0) return;
	if (age < (g ? pc.win_grass : pc.win_forest)) atomicAdd(stats[8], 1u);
	if (age < (g ? 25.0 : 120.0)) {
		float I = exp(inf.r * LOG_I) - 1.0;
		atomicAdd(stats[0], 1u);
		atomicMax(stats[7], uint(I / 10.0));
		atomicAdd(coarse[k + C_BURNING], 1u);
		atomicAdd(coarse[k + C_SUM_I], uint(I / 100.0));
		atomicMax(coarse[k + C_MAX_I], uint(I / 10.0));
		vec4 f = imageLoad(fuel_img, c);
		atomicMax(coarse[k + C_BARK], uint(f.b * 255.0 + 0.5));
		atomicMax(coarse[k + C_FLAME], uint(inf.g * 600.0));
		int kind = int(lut[code_of(f) * 2 + 1].x + 0.5);
		if (kind > 0) atomicOr(coarse[k + C_KIND], uint(kind));
		uint s = uint(c.x * 7919 + c.y * 104729) ^ (uint(pc.step) * 2654435761u);
		if (rnd(s) < pc.sample_p) {
			uint i = atomicAdd(stats[6], 1u);
			if (i < FRONT_CAP) {
				stats[HEADER + i * 2u] = uint(c.x) | (uint(c.y) << 16);
				stats[HEADER + i * 2u + 1u] = uint(inf.g * 600.0) | (min(uint(I / 10.0), 65535u) << 16);
			}
		}
	} else if (age < 2400.0) {
		atomicAdd(coarse[k + C_SMOULDER], 1u);
	}
}

// ------------------------------------------------------------------ coarse grid and embers
void coarse_pass(ivec2 cc) {
	ivec2 sz = imageSize(t_img);
	int cw = (sz.x + CO - 1) / CO, ch = (sz.y + CO - 1) / CO;
	if (cc.x >= cw || cc.y >= ch) return;
	uint k = uint(cc.y * cw + cc.x) * 8u;
	uint nb = coarse[k + C_BURNING];
	float maxI = float(coarse[k + C_MAX_I]) * 10.0;
	imageStore(coarse_img, cc, vec4(float(nb) / 400.0, log(maxI + 1.0) / LOG_I,
		float(coarse[k + C_BURNT]) / 400.0, float(coarse[k + C_SMOULDER]) / 400.0));
	if (nb == 0u) return;
	uint pi = atomicAdd(stats[10], 1u);
	if (pi < PLUME_CAP) {
		stats[HEADER + FRONT_CAP * 2u + pi * 2u] = uint(cc.x) | (uint(cc.y) << 16);
		stats[HEADER + FRONT_CAP * 2u + pi * 2u + 1u] = coarse[k + C_SUM_I];
	}
	if (pc.spot_dt <= 0.0 || maxI < 120.0) return;

	// PHOENIX ember model: bark sets how many embers are available, the fire's
	// convective strength how many are lofted and how long they stay aloft
	float bark = float(coarse[k + C_BARK]) / 10.0;
	float avail = 1.0 / (1.0 + 108.0 * exp(-1.2 * bark));
	float cs = maxI;
	float hang = 0.6 * cs / 10000.0;                                  // minutes aloft
	float launched = clamp(1.032 - exp(-0.000045 * cs), 0.0, 1.0);
	float viable = launched * exp(-9.0 * hang / 35.0);
	float area = min(float(nb) / 100.0, 1.0);
	float base = pc.spot_rate * avail * viable * area * pc.spot_dt / 60.0;
	uint kinds = coarse[k + C_KIND];
	uint s = uint(cc.x * 92821 + cc.y * 68917) ^ (uint(pc.step) * 2246822519u);
	float wang = atan(pc.wtz, pc.wtx);
	for (int kind = 1; kind <= 2; kind++) {
		if ((kinds & uint(kind)) == 0u) continue;
		// stringybark: lots of short-range firebrands; ribbon bark: fewer, carried much further
		float lam = base * (kind == 1 ? 3.0 : 0.7);
		float range = kind == 1 ? 0.5 : 2.0;
		int n = min(int(floor(lam + rnd(s))), 8);
		for (int j = 0; j < n; j++) {
			float u = rnd(s);
			float dist = max(pc.u10 / 3.6 * 60.0 * hang * (0.2 + 1.6 * u * u) * range, 40.0);
			float g = (rnd(s) + rnd(s) + rnd(s) - 1.5) * 0.25;           // ~ +-8 degrees off the wind
			vec2 from = (vec2(cc) + vec2(rnd(s), rnd(s))) * float(CO);
			vec2 to = from + vec2(cos(wang + g), sin(wang + g)) * dist / pc.cell;
			ivec2 lc = ivec2(floor(to));
			if (!inside(lc, sz)) continue;
			vec4 lf = imageLoad(fuel_img, lc);
			if (!burnable(lf)) continue;
			if (imageLoad(t_img, lc).r <= pc.t_now) continue;
			Head hd = head_fire(lc, lf);
			if (rnd(s) >= hd.ign * exp(-3.0 * wet_at(lc) - RET_K * ret_at(lc))) continue;
			if (line_at(lc) > 0.0 && rnd(s) < 0.7) continue;   // bare mineral earth rarely catches
			imageStore(t_img, lc, vec4(pc.t_now));
			imageStore(origin_img, lc, vec4(pc.t_now));
			write_info(lc, 200.0, 0.8, 1, (hd.grass ? 1 : 0) | 2);
			atomicAdd(stats[9], 1u);
			stats[13] = uint(lc.x) | (uint(lc.y) << 16);   // where the latest spot landed
			atomicMax(stats[1], uint(65535 - lc.x));
			atomicMax(stats[2], uint(65535 - lc.y));
			atomicMax(stats[3], uint(lc.x));
			atomicMax(stats[4], uint(lc.y));
		}
	}
}

// ------------------------------------------------------------------ ignite / reset
void ignite(ivec2 c) {
	ivec2 ctr = ivec2(pc.ox + pc.p0, pc.oy + pc.p0);
	vec2 d = vec2(c - ctr);
	if (dot(d, d) > float(pc.p0 * pc.p0) + 0.5) return;
	vec4 f = imageLoad(fuel_img, c);
	if (!burnable(f) || imageLoad(t_img, c).r <= pc.t_now || line_at(c) > 0.0) return;
	imageStore(t_img, c, vec4(pc.t_now));
	imageStore(origin_img, c, vec4(pc.t_now));
	write_info(c, 100.0, 0.5, 1, lut[code_of(f) * 2].w > 0.5 ? 1 : 0);
}

// mode 5: control line along segment a-b (cells), floats: t_now=ax spot_dt=ay u10=bx wtx=by wtz=half width, temp=holding kW/m
void paint_line(ivec2 c) {
	vec2 a = vec2(pc.t_now, pc.spot_dt), b = vec2(pc.u10, pc.wtx);
	vec2 p = vec2(c) + 0.5;
	vec2 ab = b - a;
	float k = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
	if (length(p - (a + ab * k)) > pc.wtz) return;
	float v = clamp(pc.temp / LINE_I, 0.0, 1.0);
	if (v > imageLoad(line_img, c).r) imageStore(line_img, c, vec4(v));
}

// mode 6: crews put out burning edges inside a disc; flames only up to an intensity (temp = kW/m)
void put_out(ivec2 c) {
	ivec2 ctr = ivec2(pc.ox + pc.p0, pc.oy + pc.p0);
	vec2 d = vec2(c - ctr);
	if (dot(d, d) > float(pc.p0 * pc.p0) + 0.5) return;
	float T = imageLoad(t_img, c).r;
	if (T > pc.t_now) return;
	vec4 inf = imageLoad(info_img, c);
	int fl = int(inf.a * 255.0 + 0.5);
	if ((fl & OUT) != 0) return;
	// the intensity limit only matters while the cell is flaming; behind the front it's mop-up
	bool flaming = pc.t_now - T < ((fl & 1) != 0 ? 25.0 : 120.0);
	if (flaming && exp(inf.r * LOG_I) - 1.0 > pc.temp) return;
	imageStore(info_img, c, vec4(inf.rgb, float(fl | OUT) / 255.0));
}

// mode 9: a bucket or tank drop along a-b. floats: t_now, spot_dt=ax, u10=ay, wtx=bx, wtz=by (cells),
// temp = half width (cells), dew = mean L/m2, df = intensity (kW/m) a full drop knocks down,
// curing = 1 for retardant (most of it is water, the rest leaves salts that keep working)
void water_drop(ivec2 c) {
	vec2 a = vec2(pc.spot_dt, pc.u10), b = vec2(pc.wtx, pc.wtz);
	vec2 p = vec2(c) + 0.5;
	vec2 ab = b - a;
	float k = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
	float d = length(p - (a + ab * k)) / max(pc.temp, 1.5);
	if (d > 1.0) return;
	// heavier in the middle of the pattern and the first part of the run
	float amt = pc.dew * 1.25 * (1.0 - 0.5 * d * d) * mix(1.1, 0.9, k);
	float ret = ret_at(c) + (pc.curing > 0.5 ? amt : 0.0);
	imageStore(wet_img, c, vec4(wet_at(c) + amt, pc.t_now, ret, 0.0));
	float T = imageLoad(t_img, c).r;
	if (T > pc.t_now) return;
	vec4 inf = imageLoad(info_img, c);
	int fl = int(inf.a * 255.0 + 0.5);
	if ((fl & OUT) != 0) return;
	bool flaming = pc.t_now - T < ((fl & 1) != 0 ? 25.0 : 120.0);
	float I = exp(inf.r * LOG_I) - 1.0;
	if ((flaming && I <= pc.df * min(amt / 1.0, 1.5)) || (!flaming && amt > 0.6))
		imageStore(info_img, c, vec4(inf.rgb, float(fl | OUT) / 255.0));
}

// mode 7: for each crew member, the nearest flaming cell within 8 cells and the hottest within 1 cell
void crew_query(uint i) {
	if (i >= QUERY_CAP) return;
	ivec2 sz = imageSize(t_img);
	ivec2 m = ivec2(qpos[i].xy);
	uint near = 999u, hot = 0u, own = 0u;
	if (qpos[i].z > 0.5 && inside(m, sz)) {
		float Tm = imageLoad(t_img, m).r;
		if (Tm <= pc.t_now) own |= 1u;
		for (int y = -8; y <= 8; y++)
			for (int x = -8; x <= 8; x++) {
				ivec2 q = m + ivec2(x, y);
				if (!inside(q, sz)) continue;
				float T = imageLoad(t_img, q).r;
				if (T > pc.t_now) continue;
				vec4 inf = imageLoad(info_img, q);
				int fl = int(inf.a * 255.0 + 0.5);
				if ((fl & OUT) != 0 || pc.t_now - T > ((fl & 1) != 0 ? 25.0 : 120.0)) continue;
				uint d = uint(length(vec2(x, y)) * 10.0);
				near = min(near, d);
				if (abs(x) <= 1 && abs(y) <= 1) {
					hot = max(hot, uint((exp(inf.r * LOG_I) - 1.0) / 10.0));
					if (x == 0 && y == 0) own |= 2u;
				}
			}
	}
	stats[QUERY_AT + i * 4u] = near;
	stats[QUERY_AT + i * 4u + 1u] = hot;
	stats[QUERY_AT + i * 4u + 2u] = own;
}

// mode 8: what each cell of the region means for containment
//   0 open fuel, 1 break (no fuel, or a control line / tracked edge that isn't burning),
//   2 fire: burning or able to re-light, 3 fire: burnt and cold (out, or burnt out), not yet tracked
void area_status(ivec2 c, ivec2 g) {
	uint v = 1u;
	vec4 f = imageLoad(fuel_img, c);
	float T = imageLoad(t_img, c).r;
	if (T <= pc.t_now) {
		int fl = flags_at(c);
		bool hot = (fl & OUT) == 0 && pc.t_now - T < ((fl & 1) != 0 ? pc.win_grass : pc.win_forest);
		if (hot) v = 2u;
		else if (line_at(c) <= 0.0) v = 3u;
	} else if (burnable(f) && line_at(c) <= 0.0) {
		v = 0u;
	}
	area[g.y * pc.w + g.x] = v;
}

void main() {
	ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
	if (pc.mode == 2) { coarse_pass(gid); return; }
	if (pc.mode == 7) { if (gl_GlobalInvocationID.y == 0u) crew_query(gl_GlobalInvocationID.x); return; }
	if (gid.x >= pc.w || gid.y >= pc.h) return;
	ivec2 c = gid + ivec2(pc.ox, pc.oy);
	if (!inside(c, imageSize(t_img))) return;
	if (pc.mode == 0) spread(c);
	else if (pc.mode == 1) stats_pass(c);
	else if (pc.mode == 3) ignite(c);
	else if (pc.mode == 4) {
		imageStore(t_img, c, vec4(NEVER)); imageStore(info_img, c, vec4(0.0));
		imageStore(origin_img, c, vec4(0.0));
		imageStore(wet_img, c, vec4(0.0));
		if (pc.p0 == 1) imageStore(line_img, c, vec4(0.0));
	}
	else if (pc.mode == 5) paint_line(c);
	else if (pc.mode == 6) put_out(c);
	else if (pc.mode == 8) area_status(c, gid);
	else if (pc.mode == 9) water_drop(c);
}
