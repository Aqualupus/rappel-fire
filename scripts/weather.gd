class_name Weather
extends RefCounted
## Fire weather for the sim, as seen at a reference station (H_REF m up).
## Either a generated Victorian summer fire day (hot dry northerlies ahead of a
## cold front, then a gusty south-westerly change and a cooler, moister day 2)
## or a recorded hourly table from data/weather/*.txt (see tools/fetch_weather.py).
## The fire shader adjusts temperature and humidity for each cell's elevation.

const H_REF := 600.0
const KINDS := ["Moderate", "High", "Extreme", "Catastrophic"]
const START_HOUR := 6.0    # sim time 0 = 06:00 on day 1 (early enough for any strike time; times stay >= 0)
const DIR := "res://data/weather/"
const GUST_FACTOR := 1.5   # station gust / 10-min mean; ERA5 hourly means run well below station winds

var kind := "Extreme"
var seed_ := 1
var title := ""
var t_max := 38.0          # day-1 maximum at H_REF, deg C
var rh_min := 10.0         # day-1 afternoon minimum RH, %
var wind_peak := 45.0      # day-1 peak 10 m wind, km/h
var df := 10.0             # McArthur drought factor
var curing := 95.0         # grassland curing, %
var change_h := 17.5       # hour of the south-westerly change on day 1
var pre_dir := 345.0       # wind direction (from) before the change
var post_dir := 235.0
var t_drop := 10.0
var _noise: FastNoiseLite
var _table: Array = []     # rows: [hour, temp, rh, wind, dir, df, curing, (gust)]
var path := ""             # recorded day file, "" when generated
var date := ""
var source := ""
var gust_wind := true      # recorded days: wind = max(mean, gust / GUST_FACTOR)


func generate(k: String, s: int) -> void:
	kind = k
	seed_ = s
	_table = []
	path = ""
	date = ""
	source = ""
	var r := RandomNumberGenerator.new()
	r.seed = s
	match k:
		"Moderate":
			t_max = r.randf_range(26, 30); rh_min = r.randf_range(26, 36)
			wind_peak = r.randf_range(16, 24); df = r.randf_range(6, 8); curing = r.randf_range(70, 85)
		"High":
			t_max = r.randf_range(31, 35); rh_min = r.randf_range(15, 22)
			wind_peak = r.randf_range(26, 36); df = r.randf_range(8, 9.5); curing = r.randf_range(80, 92)
		"Extreme":
			t_max = r.randf_range(37, 41); rh_min = r.randf_range(8, 12)
			wind_peak = r.randf_range(42, 55); df = 10.0; curing = r.randf_range(90, 100)
		_:
			t_max = r.randf_range(42, 45); rh_min = r.randf_range(5, 8)
			wind_peak = r.randf_range(58, 72); df = 10.0; curing = 100.0
	change_h = r.randf_range(15.5, 19.5)
	pre_dir = fposmod(r.randf_range(-25, 5), 360.0)
	post_dir = r.randf_range(220, 245)
	t_drop = r.randf_range(8, 13)
	_make_noise(s)
	title = "%s day, generated #%d" % [k, s]


static func recorded_days() -> Array:
	## [[file path, title], ...] for every recorded day shipped in data/weather.
	var out := []
	var d := DirAccess.open(DIR)
	if d == null:
		return out
	for fn in d.get_files():
		if fn.ends_with(".txt"):
			var f := FileAccess.open(DIR + fn, FileAccess.READ)
			var t := fn.get_basename()
			if f and f.get_line().begins_with("# title:"):
				f.seek(0)
				t = f.get_line().substr(8).strip_edges()
			out.append([DIR + fn, t])
	out.sort_custom(func(a, b): return a[0] < b[0])
	return out


func load_csv(p: String) -> bool:
	## Hourly rows: hour (hours since 00:00 day 1), temp C, RH %, wind km/h, wind dir deg (from), DF, curing %, [gust km/h].
	## Header lines start with "#": "# title:", "# date:", "# source:".
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return false
	var rows := []
	title = p.get_file().get_basename()
	date = ""
	source = ""
	while not f.eof_reached():
		var ln := f.get_line().strip_edges()
		if ln.begins_with("# title:"): title = ln.substr(8).strip_edges()
		elif ln.begins_with("# date:"): date = ln.substr(7).strip_edges()
		elif ln.begins_with("# source:"): source = ln.substr(9).strip_edges()
		if ln.is_empty() or not (ln[0].is_valid_int() or ln[0] == "-"):
			continue
		var v := ln.split_floats(",")
		if v.size() >= 7:
			rows.append(Array(v))
	if rows.size() < 2:
		return false
	_table = rows
	path = p
	_make_noise(7)
	kind = "Historical"
	return true


func _make_noise(s: int) -> void:
	_noise = FastNoiseLite.new()
	_noise.seed = s
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.02   # per minute of sim time
	_noise.fractal_octaves = 3


func at(t: float) -> Dictionary:
	## Weather at sim time t (seconds since START_HOUR on day 1).
	var hr := START_HOUR + t / 3600.0
	var w := _from_table(hr) if not _table.is_empty() else _generated(hr)
	var m := t / 60.0
	w.wind *= 1.0 + 0.14 * _noise.get_noise_2d(m, 0.0) + 0.06 * _noise.get_noise_2d(m * 6.0, 50.0)
	w.wind = maxf(w.wind, 0.0)
	w.dir = fposmod(w.dir + 9.0 * _noise.get_noise_2d(m, 100.0), 360.0)
	w.dew = minf(w.dew, w.temp - 0.5)
	w.rh = rh_from(w.temp, w.dew)
	w.hour = hr
	w.day = int(hr / 24.0) + 1
	w.ffdi = ffdi(w.temp, w.rh, w.wind, w.df)
	return w


func _generated(hr: float) -> Dictionary:
	var day := int(hr / 24.0)
	var h := fmod(hr, 24.0)
	var after := smoothstep(change_h, change_h + 1.0, hr)    # 0 before the change, 1 after
	var tmax := t_max if day == 0 else t_max - 4.0
	var tmin := t_max - 16.0
	var temp := _diurnal(h, tmin, tmax) - after * t_drop
	# dry northerlies hold a low dew point; the change brings moist southern air
	var dew0 := dew_point(t_max, rh_min)
	var dew := dew0 + 3.0 * (1.0 - _day_curve(h)) + after * 11.0
	# wind: lighter overnight, rising through the morning, a surge with the change, easing after
	var v := wind_peak * (0.45 + 0.55 * smoothstep(7.0, 14.0, h)) if day == 0 else wind_peak * 0.5
	v += after * (wind_peak * 0.25 * exp(-pow((hr - change_h - 0.4) / 0.5, 2.0)))
	v = lerpf(v, wind_peak * lerpf(0.75, 0.45, smoothstep(change_h + 1.0, change_h + 5.0, hr)), after)
	var backing := -25.0 * smoothstep(change_h - 4.0, change_h - 0.3, hr)   # northerly backs NW ahead of the front
	var turn := smoothstep(change_h, change_h + 0.5, hr)
	var dir := _lerp_angle(pre_dir + backing, post_dir, turn)
	return {"temp": temp, "dew": dew, "wind": v, "dir": dir, "df": df, "curing": curing}


func _from_table(hr: float) -> Dictionary:
	var i := 0
	while i < _table.size() - 2 and _table[i + 1][0] < hr:
		i += 1
	var a: Array = _table[i]
	var b: Array = _table[i + 1]
	var k := clampf((hr - a[0]) / maxf(b[0] - a[0], 0.01), 0.0, 1.0)
	var temp := lerpf(a[1], b[1], k)
	var rh := lerpf(a[2], b[2], k)
	var wind := lerpf(a[3], b[3], k)
	if gust_wind and a.size() >= 8:
		wind = maxf(wind, lerpf(a[7], b[7], k) / GUST_FACTOR)
	return {"temp": temp, "dew": dew_point(temp, rh), "wind": wind,
		"dir": _lerp_angle(a[4], b[4], k), "df": lerpf(a[5], b[5], k), "curing": lerpf(a[6], b[6], k)}


static func _day_curve(h: float) -> float:
	## 0 at 06:00, 1 at 15:00, back to 0 by the next 06:00.
	if h >= 6.0 and h <= 15.0:
		return 0.5 - 0.5 * cos(PI * (h - 6.0) / 9.0)
	var hh := h + 24.0 if h < 6.0 else h
	return 0.5 + 0.5 * cos(PI * (hh - 15.0) / 15.0)


static func _diurnal(h: float, tmin: float, tmax: float) -> float:
	return tmin + (tmax - tmin) * _day_curve(h)


static func _lerp_angle(a: float, b: float, k: float) -> float:
	var d := fposmod(b - a + 180.0, 360.0) - 180.0
	return fposmod(a + d * k, 360.0)


static func dew_point(t: float, rh: float) -> float:
	var g := log(maxf(rh, 1.0) / 100.0) + 17.625 * t / (243.04 + t)
	return 243.04 * g / (17.625 - g)


static func rh_from(t: float, dew: float) -> float:
	return clampf(100.0 * exp(17.625 * dew / (243.04 + dew) - 17.625 * t / (243.04 + t)), 2.0, 100.0)


static func ffdi(t: float, rh: float, v: float, d: float) -> float:
	## McArthur Mk5 Forest Fire Danger Index (Noble et al. 1980); wind capped at 70 km/h.
	return 2.0 * exp(-0.45 + 0.987 * log(maxf(d, 0.1)) - 0.0345 * rh + 0.0338 * t + 0.0234 * minf(v, 70.0))


static func rating(f: float) -> Array:
	## [label, colour]: rating bands follow the national system's four levels,
	## using FFDI as the index (the real AFDRS uses a fire behaviour index).
	if f < 12.0: return ["No Rating", Color(0.85, 0.85, 0.85)]
	if f < 25.0: return ["Moderate", Color(0.39, 0.72, 0.32)]
	if f < 50.0: return ["High", Color(0.98, 0.85, 0.20)]
	if f < 100.0: return ["Extreme", Color(0.96, 0.50, 0.13)]
	return ["Catastrophic", Color(0.80, 0.10, 0.12)]


func day_max_ffdi(day: int) -> float:
	var best := 0.0
	var t0 := ((day - 1) * 24.0 - START_HOUR) * 3600.0
	for i in 144:
		var t := t0 + i * 600.0
		var w := at(t)
		best = maxf(best, w.ffdi)
	return best


func forecast(t: float) -> String:
	if not _table.is_empty():
		return "Recorded weather%s  ·  Open-Meteo.com ERA5, CC BY 4.0" % (" (gust-matched wind)" if gust_wind else " (reanalysis mean wind)")
	var hr := START_HOUR + t / 3600.0
	if hr < change_h:
		return "SW change expected about %s, then cooler and gusty" % clock(change_h)
	if hr < change_h + 2.0:
		return "SW change came through at %s" % clock(change_h)
	return "Post-frontal: cooler south-westerlies"


func date_label(day: int) -> String:
	## "Sat 7 Feb 2009" for sim day `day` of a recorded day.
	var p := date.split("-")
	if p.size() != 3:
		return "Day %d" % day
	var u := Time.get_unix_time_from_datetime_dict({"year": int(p[0]), "month": int(p[1]), "day": int(p[2]), "hour": 12})
	var d := Time.get_datetime_dict_from_unix_time(u + (day - 1) * 86400)
	const WD := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
	const MO := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%s %d %s %d" % [WD[d.weekday], d.day, MO[d.month - 1], d.year]


static func clock(hr: float) -> String:
	var h := fmod(hr, 24.0)
	return "%02d:%02d" % [int(h), int(fmod(h * 60.0, 60.0))]


static func compass(deg: float) -> String:
	const P := ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
	return P[int(round(fposmod(deg, 360.0) / 22.5)) % 16]
