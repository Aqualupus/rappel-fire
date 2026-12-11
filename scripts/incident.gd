class_name Incident
extends Node
## One remote-area first-attack incident:
##   a lightning strike starts a fire in steep forest well away from roads;
##   it is spotted from a fire tower ~40 minutes later (brief: game paused);
##   the player picks an insertion point and dispatches the rappel crew;
##   the crew cuts line, back burns and attacks until the fire is contained.
##
## Contained = no burning edge can reach open fuel outside the lines (a flood
## fill from the edge of the area around the fire), held for 30 minutes.
## Lost = a crew member caught by fire, the fire grows past first-attack size,
## or it is still not contained at 22:00.

signal changed

const PRERUN := 2400.0          # s the fire burns before it is reported
const DEAD_R := 2                # cells (20 m): an edge is "dead" with no heat this close inside it
const HOLD := 1800.0            # s a containment has to hold
const ESCAPE_HA := {"Moderate": 60.0, "High": 40.0, "Extreme": 25.0, "Catastrophic": 25.0}
const END_HOUR := 22.0
const DEFAULT_HOUR := 11.0      # strike time when the setup doesn't say
const CHECK_EVERY := 60.0       # sim s between containment checks
const MARGIN := 40              # cells around the fire box to look for open fuel

var main: Node
var data: TerrainData
var fire: FireSim
var crew: Crew
var heli: Helicopter
var air: AirSupport
var bombers: Bombers
var air_on_dispatch := true
var fx: LineFx
var state := "none"             # none, prerun, brief, inbound, ground, won, lost
var rating := "High"
var seed_ := 1
var cfg := {}                   # the setup this incident was started from (see start_cfg)
var site := Vector3.INF
var insert_at := Vector3.INF
var contained_since := -1.0
var contained := false
var dead_pts := PackedVector3Array()   # untracked edge with no heat near it: can be tracked fast
var dead_m := 0.0
var _area_r := Rect2i()
var _area_cells := PackedByteArray()
var open_m := 0.0               # metres of fire edge still open
var open_pts := PackedVector3Array()   # centres of burning cells with an open edge
var outcome := ""
var report: Array = []          # lines of the after-action summary
var messages: Array = []           # [sim t, text, level]
var _next_check := 0.0
var _road_far := PackedByteArray()   # 100 m blocks: 1 = far from roads
var _dispatched_t := 0.0
var _down_t := -1.0
var _site_name := ""
var _seen_breach := 0            # fire.ret_breaches / spots already reported
var _seen_spots := 0
var _breach_said_t := -1e9
var _spot_said_t := -1e9
const NEWS_GAP := 600.0          # sim s between repeat spot / breach calls


func setup(m: Node) -> void:
	main = m
	data = m.data
	fire = m.fire
	crew = m.crew
	heli = m.heli
	air = m.air
	air.message.connect(_on_message)
	bombers = m.bombers
	bombers.message.connect(_on_message)
	fx = m.line_fx
	crew.message.connect(_on_message)
	crew.injured.connect(_on_injured)
	heli.message.connect(_on_message)
	heli.crew_down.connect(func(): _down_t = fire.t_now; state = "ground"; changed.emit())
	fire.area_ready.connect(_on_area)
	fire.stats_updated.connect(_on_stats)
	_road_blocks()


func start(r: String, s: int) -> void:
	start_cfg({"weather": r, "seed": s})


static func full_cfg(c: Dictionary) -> Dictionary:
	## Fill in the defaults. weather: a rating from Weather.KINDS or a recorded day's file path;
	## site: Vector3.INF = random remote strike from the seed; hour: strike time.
	var o := {"weather": "High", "seed": 1, "hour": DEFAULT_HOUR, "site": Vector3.INF, "heli": true, "tankers": true}
	o.merge(c, true)
	return o


static func rating_of(w: Weather) -> String:
	## The rating a recorded day counts as: its day-1 peak.
	var r: String = Weather.rating(w.day_max_ffdi(1))[0]
	return "Moderate" if r == "No Rating" else r


func start_cfg(c: Dictionary) -> void:
	cfg = full_cfg(c)
	seed_ = int(cfg.seed)
	if str(cfg.weather) in Weather.KINDS or not main.weather.load_csv(str(cfg.weather)):
		rating = str(cfg.weather) if str(cfg.weather) in Weather.KINDS else "High"
		main.weather.generate(rating, seed_)
	else:
		rating = rating_of(main.weather)
	fire.reset_fire(true)
	fire.set_time((float(cfg.hour) - Weather.START_HOUR) * 3600.0)
	air.available = bool(cfg.heli)
	bombers.available = bool(cfg.tankers)
	air_on_dispatch = bool(cfg.heli)
	if main.cmd:
		main.cmd.set_resources(bool(cfg.heli), bool(cfg.tankers))
	crew.reset()
	crew.callsign = Crew.RAP_CALLSIGNS.pick_random()
	heli.reset()
	air.reset()
	bombers.reset()
	fx.clear_prefix("inc")
	messages.clear()
	report.clear()
	contained = false
	contained_since = -1.0
	open_m = 0.0
	outcome = ""
	insert_at = Vector3.INF
	_down_t = -1.0
	site = cfg.site if cfg.site is Vector3 and cfg.site != Vector3.INF else _pick_site(seed_)
	_site_name = _place_name(site)
	fire.ignite_at(site, 0)
	fire.speed_i = 0
	if main.hud:
		main.hud._set_speed(0)
	fire.turbo_to = fire.t_now + PRERUN
	state = "prerun"
	_next_check = PRERUN + CHECK_EVERY
	main.rig.look_at_point(site, 3500.0, main.rig.yaw, deg_to_rad(-55.0))
	changed.emit()


func stop() -> void:
	## No incident running (title screen, free play).
	crew.reset()
	heli.reset()
	air.reset()
	bombers.reset()
	fx.clear_prefix("inc")
	messages.clear()
	report.clear()
	contained = false
	outcome = ""
	insert_at = Vector3.INF
	site = Vector3.INF
	state = "none"
	changed.emit()


func _process(_delta: float) -> void:
	match state:
		"prerun":
			if fire.t_now >= fire.turbo_to:
				state = "brief"
				fire.speed_i = 0
				main.hud._set_speed(0)
				var w: Dictionary = fire.w
				_say("Fire tower reports a smoke %s. Lightning strike, about %.1f ha, running %s." % [
					_site_name, maxf(fire.burnt_ha(), 0.1), _run_dir()], 1)
				_say("Your task: insert %s by rappel and contain the fire. Pick an insertion point on the map." % crew.callsign, 0)
				if rating in ["Extreme", "Catastrophic"]:
					_say("%s day: rap crews rarely go in on days like this, and a crew on its own seldom holds a fire this hot. Good luck." % rating, 1)
				fx.marker("inc_site", site, "🔥 Lightning fire", Color(1.0, 0.55, 0.2), 26)
				changed.emit()
		"inbound", "ground":
			if fire.t_now >= _next_check:
				_next_check = fire.t_now + CHECK_EVERY
				_check()
			if main.weather.at(fire.t_now).hour >= END_HOUR and state != "won" and state != "lost":
				_end(false, "Not contained by %s. The fire goes to an extended-attack team overnight." % Weather.clock(END_HOUR))


func set_insertion(p: Vector3) -> String:
	## Returns a problem description, or "" if the point is usable.
	if state != "brief":
		return "Not now."
	var c := data.cell_of(p)
	if not data.in_map(c):
		return "That's off the map."
	var d := Vector2(p.x - site.x, p.z - site.z).length()
	var slope := crew._slope_deg(p)
	if slope > 32.0:
		return "Too steep to work from (%d°). Pick flatter ground." % int(slope)
	if d > 4000.0:
		return "Too far from the fire (%.1f km); the crew would take hours to walk in." % (d / 1000.0)
	if d < 120.0:
		return "Too close to the fire for a safe insertion."
	insert_at = Vector3(p.x, data.height_at(p.x, p.z), p.z)
	fx.marker("inc_insert", insert_at, "⬇ Insertion point", Color(0.5, 1.0, 0.6), 24)
	changed.emit()
	return ""


func dispatch() -> void:
	if state != "brief" or insert_at == Vector3.INF:
		return
	heli.dispatch(insert_at)
	if air_on_dispatch:
		air.request()
	_dispatched_t = fire.t_now
	state = "inbound"
	fire.speed_i = int(GameSettings.get_value("dispatch_speed"))
	main.hud._set_speed(fire.speed_i)
	changed.emit()


# ---------------------------------------------------------------- checks

func _check() -> void:
	var ha := fire.burnt_ha()
	var lim: float = ESCAPE_HA.get(rating, 40.0)
	if ha > lim:
		_end(false, "The fire has grown past %d ha, beyond what a first-attack crew can hold. It goes to a larger team." % int(lim))
		return
	var b := fire._box.grow(MARGIN)
	if b.size.x > FireSim.AREA_MAX or b.size.y > FireSim.AREA_MAX:
		_end(false, "The fire has spread too far for a first-attack crew.")
		return
	fire.request_area(b)


func _on_area(r: Rect2i, cells: PackedByteArray) -> void:
	if state == "none" or state == "prerun" or state == "brief":
		return
	WorkerThreadPool.add_task(_flood.bind(r, cells, fire.t_now))


func _flood(r: Rect2i, cells: PackedByteArray, t: float) -> void:
	## Open fuel reachable from the area's edge is "outside". Fire cells (burning or
	## burnt) next to outside fuel are untracked edge: "live" with heat within
	## DEAD_R, otherwise "dead". Runs on a worker thread.
	var w := r.size.x
	var h := r.size.y
	var outside := PackedByteArray()
	outside.resize(w * h)
	var q := PackedInt32Array()
	for x in w:
		for y in [0, h - 1]:
			var i: int = y * w + x
			if cells[i] == 0 and outside[i] == 0:
				outside[i] = 1
				q.append(i)
	for y in h:
		for x in [0, w - 1]:
			var i: int = y * w + x
			if cells[i] == 0 and outside[i] == 0:
				outside[i] = 1
				q.append(i)
	var head := 0
	while head < q.size():
		var i := q[head]
		head += 1
		var x := i % w
		var y := i / w
		if x > 0 and cells[i - 1] == 0 and outside[i - 1] == 0:
			outside[i - 1] = 1
			q.append(i - 1)
		if x < w - 1 and cells[i + 1] == 0 and outside[i + 1] == 0:
			outside[i + 1] = 1
			q.append(i + 1)
		if y > 0 and cells[i - w] == 0 and outside[i - w] == 0:
			outside[i - w] = 1
			q.append(i - w)
		if y < h - 1 and cells[i + w] == 0 and outside[i + w] == 0:
			outside[i + w] = 1
			q.append(i + w)
	var open := []
	var burning := 0
	var rr := DEAD_R
	for y in range(1, h - 1):
		for x in range(1, w - 1):
			var i := y * w + x
			var v := cells[i]
			if v == 2:
				burning += 1
			if v < 2:
				continue
			for nb in [i - 1, i + 1, i - w, i + w]:
				if outside[nb] == 1:
					var c := Vector2i(r.position.x + x, r.position.y + y)
					var n := Vector2i(r.position.x + nb % w, r.position.y + nb / w)
					var dead := true
					for dy in range(-rr, rr + 1):
						for dx in range(-rr, rr + 1):
							if dx * dx + dy * dy > rr * rr:
								continue
							var xx := x + dx
							var yy := y + dy
							if xx >= 0 and yy >= 0 and xx < w and yy < h and cells[yy * w + xx] == 2:
								dead = false
								break
						if not dead:
							break
					open.append([c, n, dead])
					break
	_apply_flood.call_deferred(open, burning, t, r, cells)


func _apply_flood(open: Array, burning: int, t: float, r: Rect2i, cells: PackedByteArray) -> void:
	if state == "none" or state == "prerun" or state == "brief":
		return
	_area_r = r
	_area_cells = cells
	open_m = open.size() * data.cell
	if OS.get_cmdline_user_args().has("--debuginc"):
		print("flood @%s: open %d, burning %d, box %s" % [Weather.clock(fire.w.hour), open.size(), burning, fire._box])
	var segs := []
	var dsegs := []
	open_pts = PackedVector3Array()
	dead_pts = PackedVector3Array()
	dead_m = 0.0
	for p in open:
		var c: Vector2i = p[0]
		var n: Vector2i = p[1]
		var cw := (Vector2(c) + Vector2(0.5, 0.5)) * data.cell
		open_pts.append(Vector3(cw.x, 0.0, cw.y))
		var a := (Vector2(c) + Vector2(0.5, 0.5) + Vector2(n - c) * 0.5) * data.cell
		var side := Vector2(-(n - c).y, (n - c).x) * data.cell * 0.5
		var sg := [Vector3(a.x - side.x, 0, a.y - side.y), Vector3(a.x + side.x, 0, a.y + side.y)]
		if p[2]:
			dead_pts.append(Vector3(cw.x, 0.0, cw.y))
			dead_m += data.cell
			dsegs.append(sg)
		else:
			segs.append(sg)
	fx.set_segments("inc_open", segs, "open_edge")
	fx.set_segments("inc_dead", dsegs, "dead_edge")
	var was := contained
	contained = open.is_empty()
	if contained and not was:
		contained_since = t
	if open.is_empty() and burning == 0:
		_end(true, "The fire is out and its whole edge is tracked.")
		return
	if contained and not was:
		_say("Whole fire edge tracked (control line, direct attack or dead edge). It has to hold %d min." % int(HOLD / 60.0), 0)
	elif not contained and was:
		contained_since = -1.0
		_say("The fire has an untracked edge again.", 1)
	if contained and t - contained_since >= HOLD:
		_end(true, "Contained: the lines held for %d minutes." % int(HOLD / 60.0))
	changed.emit()


func hot_near(p: Vector3, radius_m: float) -> bool:
	## Is anything burning or able to re-light within radius_m of p (as of the last check)?
	if _area_cells.is_empty():
		return false
	var c := data.cell_of(p) - _area_r.position
	var rr := int(ceil(radius_m / data.cell))
	var w := _area_r.size.x
	for dy in range(-rr, rr + 1):
		for dx in range(-rr, rr + 1):
			var x := c.x + dx
			var y := c.y + dy
			if x < 0 or y < 0 or x >= w or y >= _area_r.size.y or dx * dx + dy * dy > rr * rr:
				continue
			if _area_cells[y * w + x] == 2:
				return true
	return false


func _on_stats() -> void:
	# tell the player how the fire got across: a hot run burning through retardant, or spotting
	if fire.first_ignition < 0.0:
		_seen_breach = 0
		_seen_spots = 0
		return
	if state == "none" or state == "prerun" or state == "brief":
		_seen_breach = fire.ret_breaches
		_seen_spots = fire.spots
		return
	if fire.ret_breaches > _seen_breach and fire.t_now - _breach_said_t >= NEWS_GAP:
		_breach_said_t = fire.t_now
		_say("Fire has burnt through the retardant %s: too hot for it to hold there." % _where(fire.last_breach), 1)
		_seen_breach = fire.ret_breaches
	if fire.spots > _seen_spots and fire.t_now - _spot_said_t >= NEWS_GAP:
		var n := fire.spots - _seen_spots
		_spot_said_t = fire.t_now
		_say("%s %s." % ["Spot fire" if n == 1 else "%d spot fires, latest" % n, _where(fire.last_spot)], 1)
		_seen_spots = fire.spots


func _where(c: Vector2i) -> String:
	## "about 300 m NE of the crew" (or of the fire, before they're down)
	if c.x < 0:
		return "ahead of the fire"
	var p := Vector2((c.x + 0.5) * data.cell, (c.y + 0.5) * data.cell)
	var from := Vector2.INF
	var who := "the crew"
	if crew.head != Vector3.INF and state == "ground":
		from = Vector2(crew.head.x, crew.head.z)
	else:
		from = (Vector2(fire._box.get_center()) + Vector2(0.5, 0.5)) * data.cell
		who = "the fire's centre"
	var d := p - from
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var b := fposmod(rad_to_deg(atan2(d.x, -d.y)), 360.0)
	var m := d.length()
	var dist := "%d m" % (int(round(m / 50.0)) * 50) if m < 1000.0 else "%.1f km" % (m / 1000.0)
	return "about %s %s of %s" % [dist, dirs[int(round(b / 45.0)) % 8], who]


func _on_injured(who: String) -> void:
	if state == "inbound" or state == "ground":
		_end(false, "%s was caught in a burnover. Every crew comes home." % who)


func _end(won: bool, why: String) -> void:
	state = "won" if won else "lost"
	outcome = why
	fire.speed_i = 0
	main.hud._set_speed(0)
	var w: Dictionary = fire.w
	var fat := 0.0
	for mb in crew.members:
		fat = maxf(fat, mb.fat)
	report = [
		"%s at %s" % ["CONTAINED" if won else "NOT CONTAINED", Weather.clock(w.hour)],
		why,
		"Area burnt: %.1f ha" % fire.burnt_ha(),
		"Control line cut: %s   ·   dead edge tracked: %s   ·   back burn lit: %s" % [Crew._dist_text(crew.line_m), Crew._dist_text(crew.track_m), Crew._dist_text(crew.burn_m)],
		"Time on the fire: %s" % (_hm(fire.t_now - _down_t) if _down_t >= 0.0 else "never reached it"),
		"Crew: most tired at %d%%   ·   close calls: %d" % [int(fat * 100.0), crew.near_misses],
		"Air: %s   ·   air tankers: %s" % ["%d bucket drops, %s" % [air.drops, air._litres_text()] if air.requested else "no bucket heli", bombers.report_text()],
	]
	if crew.kit_lost:
		report.append("Gear packs: LOST when the insertion site burnt over (-300)")
	if won:
		report.append("Score: %d" % score())
	_say(why, 0 if won else 2)
	fx.clear("inc_open")
	fx.clear("inc_dead")
	open_pts = PackedVector3Array()
	dead_pts = PackedVector3Array()
	air.stand_down()
	bombers.stand_down()
	changed.emit()


func score() -> int:
	var lim: float = ESCAPE_HA.get(rating, 40.0)
	var s := 1000.0 * (1.0 - fire.burnt_ha() / lim)
	s += 300.0 * clampf(1.0 - (fire.t_now - _dispatched_t) / (8.0 * 3600.0), 0.0, 1.0)
	s -= 150.0 * crew.near_misses
	var fat := 0.0
	for mb in crew.members:
		fat = maxf(fat, mb.fat)
	s -= 200.0 * maxf(fat - 0.7, 0.0) / 0.3
	if crew.kit_lost:
		s -= 300.0
	s *= {"Moderate": 1.0, "High": 1.5, "Extreme": 2.5, "Catastrophic": 4.0}.get(rating, 1.0)
	return maxi(int(s), 0)


# ---------------------------------------------------------------- messages

func _on_message(text: String, level: int) -> void:
	_say(text, level)
	if level == 2 and state != "won" and state != "lost":
		# urgent call: drop to real time, or pause if the player asked for that
		var to := 0 if GameSettings.get_value("pause_urgent") else 1
		if fire.speed_i > to:
			fire.speed_i = to
			main.hud._set_speed(to)


func _say(text: String, level: int) -> void:
	messages.append([fire.t_now, text, level])
	if messages.size() > 60:
		messages = messages.slice(messages.size() - 60)
	print("[%s] %s" % [Weather.clock(fire.w.hour if fire.w.has("hour") else 11.0), text])
	changed.emit()


static func _hm(s: float) -> String:
	return "%d h %02d min" % [int(s / 3600.0), int(fmod(s, 3600.0) / 60.0)]


func _run_dir() -> String:
	var w: Dictionary = fire.w
	return "to the " + Weather.compass(w.dir + 180.0)


func _place_name(p: Vector3) -> String:
	var e := data.height_at(p.x, p.z)
	var sl := crew._slope_deg(p)
	var where := "on a steep slope" if sl > 20.0 else ("on a ridge" if _is_ridge(p) else "in the forest")
	return "%s at %d m, %.1f km %s of the tower" % [where, int(e), Vector2(p.x - 19470.0, p.z - 11720.0).length() / 1000.0,
		Weather.compass(rad_to_deg(atan2(p.x - 19470.0, -(p.z - 11720.0))))]


func _is_ridge(p: Vector3) -> bool:
	var h := data.height_at(p.x, p.z)
	var lower := 0
	for a in 8:
		var v := Vector2(150, 0).rotated(a * PI / 4.0)
		if data.height_at(p.x + v.x, p.z + v.y) < h - 15.0:
			lower += 1
	return lower >= 5


# ---------------------------------------------------------------- site

func _road_blocks() -> void:
	## 100 m blocks more than 1.2 km from any mapped road or track.
	var bw := data.width / 10
	var bh := data.height / 10
	var dist := PackedInt32Array()
	dist.resize(bw * bh)
	dist.fill(9999)
	var q := PackedInt32Array()
	for by in bh:
		for bx in bw:
			var hit := false
			for y in range(by * 10, by * 10 + 10, 3):
				for x in range(bx * 10, bx * 10 + 10, 3):
					if data.cover[(y * data.width + x) * 4 + 2] > 0:
						hit = true
			if hit:
				dist[by * bw + bx] = 0
				q.append(by * bw + bx)
	var head := 0
	while head < q.size():
		var i := q[head]
		head += 1
		var x := i % bw
		var y := i / bw
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = x + d.x
			var ny: int = y + d.y
			if nx < 0 or ny < 0 or nx >= bw or ny >= bh:
				continue
			var j := ny * bw + nx
			if dist[j] > dist[i] + 1:
				dist[j] = dist[i] + 1
				q.append(j)
	_road_far.resize(bw * bh)
	for i in dist.size():
		_road_far[i] = 1 if dist[i] >= 12 else 0


func site_check(p: Vector3) -> String:
	## Why a hand-picked strike site won't do, or "" if it's fine.
	var c := data.cell_of(p)
	if not data.in_map(c):
		return "That's off the map."
	var sz := data.size_m()
	if p.x < 1500.0 or p.z < 1500.0 or p.x > sz.x - 1500.0 or p.z > sz.y - 1500.0:
		return "Too close to the edge of the map: pick a spot at least 1.5 km in."
	var i := c.y * data.width + c.x
	var code := data.cover[i * 4]
	if not fire.lut_rows.has(code) or fire.lut_rows[code][3] > 0.5 or not fire.is_fire_cell(c):
		return "Nothing there to burn (water, rock or bare ground)."
	if crew._slope_deg(p) > 28.0:
		return "Too steep for a crew to work (%d°)." % int(crew._slope_deg(p))
	var pr: Dictionary = fire.predict(c)
	if pr.get("ros", 0.0) < 0.05:
		return "A strike there would barely spread: fuel too thin or too recently burnt."
	return ""


func _pick_site(s: int) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = s * 7919 + 17
	var bw := data.width / 10
	var best := data.centre()
	for tries in 4000:
		var x := rng.randf_range(3000.0, data.size_m().x - 3000.0)
		var z := rng.randf_range(3000.0, data.size_m().y - 3000.0)
		var c := data.cell_of(Vector3(x, 0, z))
		var b := (c.y / 10) * bw + c.x / 10
		if b >= _road_far.size() or _road_far[b] == 0 and tries < 3000:
			continue
		var i := c.y * data.width + c.x
		var code := data.cover[i * 4]
		if not fire.lut_rows.has(code) or fire.lut_rows[code][3] > 0.5 or not fire.is_fire_cell(c):
			continue
		var e := data.heights[i]
		if e < 700.0 or e > 1500.0:
			continue
		if data.history[i * 4] < 6:   # burnt in the last few years: not much to carry fire
			continue
		var p := Vector3(x, e, z)
		if crew._slope_deg(p) > 28.0:
			continue
		var pr: Dictionary = fire.predict(c)
		if pr.get("ros", 0.0) < 0.05:
			continue
		return p
	return best
