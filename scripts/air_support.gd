class_name AirSupport
extends Node3D
## Bucketing helicopter: a Bell 412-style medium ("Helitack"; the light singles
## are the "Firebirds") with a ~1,200 L underslung bucket on a longline.
##
## The player tasks it onto a point or a short line; the pilot then cycles on
## its own: fly to the nearest dam or lake, dip, fly back, line up and drop one
## ~50 m load, repeat, working along the line. Realistic limits:
##   - tasking to airborne takes ~15 min, then the flight in;
##   - about 2 h 15 min of fuel, then back to base to refuel (~25 min on the pad);
##   - no flying after last light, and it stands off in strong wind;
##   - it won't drop on top of the crew.
## A drop knocks down flames up to a few thousand kW/m and wets the fuel, which
## slows spread there until it dries out (fire_sim.glsl mode 9).

signal message(text: String, level: int)

const CALLSIGN := "Helitack 331"
const BASE := Vector3(-12000.0, 1400.0, 1500.0)
const SPINUP := 900.0          # s from request to airborne
const CRUISE := 55.0           # m/s empty, bucket slung
const LOADED := 42.0           # m/s with a full bucket
const RUN_SPEED := 22.0        # m/s on the drop run
const DIP := 45.0              # s in the hover filling the bucket
const LOAD_L := 1200.0         # medium bucket (a B3 Squirrel Firebird would take ~900 L)
const DROP_LEN := 50.0         # m of ground covered per load
const DROP_HALF := 12.0        # m half width of the pattern (~1 L/m2 over 50 x 24 m)
const KNOCK_KW := 3000.0       # flames a full load knocks down
const ENDURANCE := 8100.0      # s of flying per tank
const REFUEL := 1500.0         # s on the pad
const REDEPLOY := 300.0        # s from standby (refuelled, crew at the machine) to airborne
const LAST_LIGHT := 20.5       # hour of day
const WIND_LIMIT := 55.0       # km/h mean wind it stands off in
const CREW_CLEAR := 30.0       # m between the crew and a drop
const LINE_LEN := 18.0         # m of longline to the bucket

var main: Node
var data: TerrainData
var fire: FireSim
var crew: Crew
var fx: LineFx
var state := "base"            # base, spinup, to_source, dip, to_target, run, hold, rtb, refuel, standby, stood_down
var requested := false
var available := true          # off when the incident setup leaves the heli out
var loaded := false
var segs: Array = []           # [a, b] drop runs, worked in turn
var seg_i := 0
var drops := 0
var litres := 0.0
var sources := PackedVector3Array()
var timer := 0.0
var flown := 0.0               # s since the last refuel
var why_home := ""
var _src := Vector3.INF
var _last_t := 0.0
var _vel := Vector3.ZERO
var _run_a := Vector3.ZERO
var _run_b := Vector3.ZERO
var _run_s := 0.0
var _run_seg: Array = []         # the [a, b] this run drops on, fixed when the run starts
var _dropped := false
var _aborts := 0
var _said := {}
var _rotor: Node3D
var _tail: Node3D
var _hook: Node3D
var _bucket: Node3D
var _line: MeshInstance3D
var _spray: GPUParticles3D


func setup(m: Node) -> void:
	main = m
	data = m.data
	fire = m.fire
	crew = m.crew
	fx = m.line_fx
	_find_sources()
	_build()
	visible = false
	_last_t = fire.t_now


func reset() -> void:
	state = "base"
	requested = false
	loaded = false
	segs.clear()
	seg_i = 0
	drops = 0
	litres = 0.0
	flown = 0.0
	_said.clear()
	visible = false
	global_position = BASE
	fx.remove_marker("air")
	fx.clear("air_task")
	_last_t = fire.t_now


func request() -> void:
	if not available:
		_say_once("na", "%s isn't available for this incident." % CALLSIGN, 1)
		return
	if requested:
		return
	requested = true
	state = "spinup"
	timer = SPINUP
	global_position = BASE
	var near := _nearest_source(_fire_point())
	var eta := SPINUP + Vector2(_fire_point().x - BASE.x, _fire_point().z - BASE.z).length() / CRUISE
	message.emit("%s (bucketing helicopter, %d L) requested. Airborne in %d min, on scene in about %d min.%s" % [
		CALLSIGN, int(LOAD_L), int(SPINUP / 60.0), int(eta / 60.0),
		"" if near != Vector3.INF else " No dam or lake mapped near the fire: long turnarounds."], 0)


func task(pts: PackedVector3Array) -> void:
	## A point: drops into the wind through it. A path: worked as ~50 m runs from its start.
	if not available:
		request()   # says it isn't available
		return
	if pts.is_empty():
		return
	if not requested:
		request()
	segs.clear()
	seg_i = 0
	_aborts = 0
	if pts.size() == 1 or _path_len(pts) < DROP_LEN * 0.6:
		var w: Dictionary = fire.w
		var a := deg_to_rad(w.dir)
		var up := Vector3(sin(a), 0.0, -cos(a))     # toward where the wind comes from
		var p := pts[0]
		segs.append([p - up * DROP_LEN * 0.5, p + up * DROP_LEN * 0.5])
	else:
		var s := 0.0
		var cum := Crew._cumulative(pts)
		var total: float = cum[cum.size() - 1]
		while s < total - 1.0:
			var e := minf(s + DROP_LEN, total)
			if total - e < DROP_LEN * 0.4:
				e = total     # fold a short leftover into this load rather than a run of its own
			segs.append([_at(pts, cum, s), _at(pts, cum, e)])
			s = e
	var plan := PackedVector3Array()
	for sg in segs:
		plan.append(sg[0])
		plan.append(sg[1])
	fx.set_line("air_task", fx.drape(plan if pts.size() == 1 else pts), "plan_drop")
	if state == "hold" or (state == "run" and not _dropped):
		# holding, or lined up on the old target with the load still on: go to the new one
		state = "to_target" if loaded else "to_source"
	elif state == "standby":
		state = "spinup"
		timer = REDEPLOY
		message.emit("%s: copy, recalled from standby. Airborne in %d min." % [CALLSIGN, int(REDEPLOY / 60.0)], 0)
	message.emit("%s: copy, %s." % [CALLSIGN, "drops on that spot" if segs.size() == 1 else "working along that line, %d loads to cover it" % segs.size()], 0)


func release() -> void:
	segs.clear()
	fx.clear("air_task")
	if state in ["to_source", "to_target", "run", "dip"]:
		state = "hold" if loaded else "to_source"
	message.emit("%s: copy, holding." % CALLSIGN, 0)


func refuel_now() -> void:
	## Send it home to refuel while things are quiet; it then waits on standby until drops are tasked.
	if not requested or state in ["base", "stood_down", "standby", "refuel", "spinup", "rtb"]:
		return
	segs.clear()
	fx.clear("air_task")
	_go_home("early refuel")
	message.emit("%s: copy, returning to refuel. Will stand by at base until you task drops." % CALLSIGN, 0)


func can_refuel_now() -> bool:
	return requested and not state in ["base", "stood_down", "standby", "refuel", "spinup", "rtb"]


func stand_down() -> void:
	if state == "base" or state == "stood_down":
		return
	segs.clear()
	fx.clear("air_task")
	_go_home("released")


func status_text() -> String:
	if not requested:
		return "Bucket heli: not requested (X to task, or the Request button)"
	var s := ""
	match state:
		"spinup": s = "starting up, airborne in %d min" % ceili(timer / 60.0)
		"to_source": s = "to water, %s" % _dist_to(_src)
		"dip": s = "dipping"
		"to_target": s = "loaded, inbound %s" % _dist_to(_target_point())
		"run": s = "on the drop run"
		"hold": s = "holding%s, awaiting tasking" % (" loaded" if loaded else "")
		"rtb": s = "returning to base (%s)" % why_home
		"refuel": s = ("refuelling, %d min, then standby" if why_home == "early refuel" else "refuelling, airborne again in %d min") % ceili(timer / 60.0)
		"standby": s = "refuelled, standing by at base (task drops to recall)"
		"base": s = "at base (%s)" % why_home
		"stood_down": s = "stood down for the night"
	return "%s: %s  ·  %d drops, %s" % [CALLSIGN, s, drops, _litres_text()]


func _litres_text() -> String:
	return "%.1f kL" % (litres / 1000.0) if litres >= 1000.0 else "%d L" % int(litres)


# ---------------------------------------------------------------- flying

func _process(delta: float) -> void:
	var dt := fire.t_now - _last_t
	_last_t = fire.t_now
	if dt < 0.0 or dt > 7200.0:
		dt = 0.0
	if state == "base" or state == "stood_down" or state == "standby":
		if visible:
			visible = false
		return
	var n := maxi(int(ceil(dt / 1.0)), 1)
	for i in n:
		_step(dt / n)
	if _rotor and fire.speed_i > 0:   # rotors stop when the game is paused
		_rotor.rotate_y(delta * 28.0)
		_tail.rotate_x(delta * 140.0)
	_place_bucket(delta)
	_spray.emitting = state == "run" and _dropped and _run_s < 6.0
	if visible:
		fx.marker("air", global_position + Vector3(0, 6, 0), "💧 " + CALLSIGN, Color(0.55, 0.8, 1.0), 20)
	else:
		fx.remove_marker("air")


func _step(dt: float) -> void:
	if state == "base" or state == "stood_down" or state == "standby":
		return   # landed part-way through a long frame
	var w: Dictionary = fire.w
	var hod := fmod(w.hour, 24.0)
	if state == "spinup" or state == "refuel":
		timer -= dt
		if hod >= LAST_LIGHT - 0.25:
			state = "stood_down"
			message.emit("%s: too close to last light to fly again. Stood down for the night." % CALLSIGN, 1)
			return
		if timer <= 0.0:
			if state == "refuel" and why_home == "early refuel" and segs.is_empty():
				state = "standby"
				flown = 0.0
				message.emit("%s: refuelled, on standby at base. Task drops to bring it back (about %d min to airborne)." % [CALLSIGN, int(REDEPLOY / 60.0)], 0)
				return
			if w.wind >= WIND_LIMIT:
				_say_once("wind_wait", "%s: wind too strong to bucket (%d km/h). Waiting on the pad." % [CALLSIGN, int(w.wind)], 1)
				timer = 300.0
				return
			state = "to_target" if loaded else "to_source"
			flown = 0.0
			visible = true
			message.emit("%s airborne." % CALLSIGN, 0)
		return
	flown += dt
	# limits: last light, fuel, wind
	if state != "rtb":
		if hod >= LAST_LIGHT:
			_go_home("last light")
			message.emit("%s: last light, returning to base. No more drops today." % CALLSIGN, 1)
			return
		if hod >= LAST_LIGHT - 0.5:
			_say_once("dusk", "%s: 30 min to last light." % CALLSIGN, 0)
		var home := Vector2(BASE.x - global_position.x, BASE.z - global_position.z).length() / CRUISE
		if flown + home + 300.0 >= ENDURANCE:
			_go_home("fuel")
			message.emit("%s: returning to refuel, back on scene in about %d min." % [CALLSIGN, int((home * 2.0 + REFUEL) / 60.0)], 0)
			return
		if w.wind >= WIND_LIMIT:
			_go_home("wind")
			message.emit("%s: wind %d km/h, too strong to bucket safely. Returning to base." % [CALLSIGN, int(w.wind)], 1)
			return
	match state:
		"to_source":
			if _src == Vector3.INF or segs.size() > 0:
				_src = _nearest_source(_target_point())
			if _src == Vector3.INF:
				_say_once("nowater", "%s: no water source in reach of the fire." % CALLSIGN, 1)
				state = "hold"
				return
			if _fly(_src, 12.0, CRUISE, dt) < 3.0:
				state = "dip"
				timer = DIP
		"dip":
			_fly(_src, 12.0, 0.0, dt)
			timer -= dt
			if timer <= 0.0:
				loaded = true
				state = "to_target" if not segs.is_empty() else "hold"
		"to_target":
			if segs.is_empty():
				state = "hold"
				return
			var sg: Array = segs[seg_i % segs.size()]
			var a: Vector3 = sg[0]
			var b: Vector3 = sg[1]
			var dir := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
			var lineup := a - dir * 120.0
			# approach to the line-up point, then onto the run
			var d := _fly(lineup, _run_agl(lineup), LOADED, dt)
			if d < 8.0:
				if _crew_near(a, b):
					_aborts += 1
					_say_once("crew%d" % (drops / 5), "%s: crew under the drop zone, holding off. Move them clear %d m." % [CALLSIGN, int(CREW_CLEAR)], 1)
					if _aborts >= 3:
						seg_i += 1
						_aborts = 0
					_fly(lineup, _run_agl(lineup), 0.0, dt)
					timer += dt
					return
				_aborts = 0
				state = "run"
				_run_seg = [a, b]
				_run_a = lineup
				_run_b = b + dir * 120.0
				_run_s = 0.0
				_dropped = false
		"run":
			var a: Vector3 = _run_seg[0]
			var b: Vector3 = _run_seg[1]
			var seg_len := Vector2(b.x - a.x, b.z - a.z).length()
			var left := _fly(_run_b, _run_agl(global_position), RUN_SPEED, dt, true)
			var along := Vector2(global_position.x - _run_a.x, global_position.z - _run_a.z).length()
			if not _dropped and along >= 120.0 + seg_len * 0.5:
				_dropped = true
				_run_s = 0.0
				fire.water_drop(a, b, DROP_HALF, LOAD_L / (DROP_LEN * DROP_HALF * 2.0), KNOCK_KW)
				if OS.get_cmdline_user_args().has("--debugair"):
					print("drop %s -> %s cells, fire box %s, t %d" % [Vector2(a.x, a.z) / data.cell, Vector2(b.x, b.z) / data.cell, fire._box, int(fire.t_now)])
				drops += 1
				litres += LOAD_L
				loaded = false
				if drops == 1:
					message.emit("%s: first drop on target." % CALLSIGN, 0)
				elif drops % 10 == 0:
					message.emit("%s: %d drops, %s on the fire." % [CALLSIGN, drops, _litres_text()], 0)
			_run_s += dt
			# run out past the drop to the end of the run line, however short the segment was
			if left < 5.0:
				if _dropped:
					seg_i += 1
				state = "to_source" if not loaded else ("to_target" if not segs.is_empty() else "hold")
		"hold":
			var c := _fire_point()
			var orbit := c + Vector3(cos(fire.t_now * 0.02), 0, sin(fire.t_now * 0.02)) * 500.0
			_fly(orbit, 180.0, CRUISE * 0.5, dt)
			if not segs.is_empty():
				state = "to_target" if loaded else "to_source"
		"rtb":
			if _fly(BASE, 300.0, CRUISE, dt) < 10.0:
				visible = false
				if why_home == "fuel" or why_home == "early refuel":
					state = "refuel"
					timer = REFUEL
				elif why_home == "wind":
					state = "refuel"
					timer = 1800.0
				elif why_home == "last light":
					state = "stood_down"
				else:
					state = "base"


func _go_home(why: String) -> void:
	if OS.get_cmdline_user_args().has("--debugair"):
		print("air: home (%s) from %s at %d" % [why, state, int(fire.t_now)])
	why_home = why
	state = "rtb"
	if loaded:
		loaded = false   # jettison the load on the way out


func _fly(dest: Vector3, agl: float, speed: float, dt: float, level := false) -> float:
	## Moves toward dest (x/z) at speed, climbing to clear terrain; returns the remaining distance.
	var p := global_position
	var to := Vector2(dest.x - p.x, dest.z - p.z)
	var d := to.length()
	var spd := speed * clampf(d / 250.0, 0.15, 1.0) if not level else speed
	var mv := to.normalized() * minf(spd * dt, d) if d > 0.01 else Vector2.ZERO
	var np := p + Vector3(mv.x, 0, mv.y)
	var ground := data.height_at(np.x, np.z)
	var ahead := data.height_at(np.x + mv.x * 8.0, np.z + mv.y * 8.0)
	var want := maxf(ground, ahead) + agl
	if d > 600.0 and not level:
		want = maxf(want, maxf(ground, data.height_at(dest.x, dest.z)) + 150.0)
	np.y = move_toward(p.y, want, (14.0 if want > p.y else 8.0) * dt)
	np.y = maxf(np.y, ground + 20.0)
	_vel = (np - p) / maxf(dt, 1e-3)
	if mv.length() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(-mv.x, -mv.y), 0.15)
	global_position = np
	return d


func _run_agl(p: Vector3) -> float:
	var c := data.cell_of(p)
	var canopy := 20.0
	if data.in_map(c):
		var code := data.cover[(c.y * data.width + c.x) * 4]
		if fire.lut_rows.has(code):
			canopy = fire.lut_rows[code][2]
	return canopy + LINE_LEN + 22.0


func _crew_near(a: Vector3, b: Vector3) -> bool:
	var a2 := Vector2(a.x, a.z)
	var b2 := Vector2(b.x, b.z)
	for mb in crew.members:
		if mb.pos == Vector3.INF or mb.state == "base" or mb.state == "rappel":
			continue
		var p := Vector2(mb.pos.x, mb.pos.z)
		var q := Geometry2D.get_closest_point_to_segment(p, a2, b2)
		if p.distance_to(q) < CREW_CLEAR + DROP_HALF:
			return true
	return false


func _say_once(key: String, text: String, level: int) -> void:
	if _said.has(key) and fire.t_now - float(_said[key]) < 900.0:
		return
	_said[key] = fire.t_now
	message.emit(text, level)


# ---------------------------------------------------------------- places

func _find_sources() -> void:
	## Dams and lakes big enough to dip a bucket from: mapped water bodies,
	## gathered per 200 m block (at least ~800 m2 of open water).
	var B := 20
	var bw := ceili(float(data.width) / B)
	var bh := ceili(float(data.height) / B)
	var cnt := PackedInt32Array()
	cnt.resize(bw * bh)
	var sx := PackedFloat32Array()
	sx.resize(bw * bh)
	var sz := PackedFloat32Array()
	sz.resize(bw * bh)
	var cov := data.cover
	for y in data.height:
		var row := y * data.width
		for x in data.width:
			if cov[(row + x) * 4 + 3] == 1:
				var b := (y / B) * bw + x / B
				cnt[b] += 1
				sx[b] += x
				sz[b] += y
	sources = PackedVector3Array()
	for b in cnt.size():
		if cnt[b] >= 8:
			var cx := sx[b] / cnt[b]
			var cz := sz[b] / cnt[b]
			# snap to the water cell nearest the middle
			var best := Vector2i(int(cx), int(cz))
			var bd := 1e9
			for y in range(int(cz) - 10, int(cz) + 11):
				for x in range(int(cx) - 10, int(cx) + 11):
					if x < 0 or y < 0 or x >= data.width or y >= data.height:
						continue
					if cov[(y * data.width + x) * 4 + 3] == 1:
						var dd := Vector2(x - cx, y - cz).length_squared()
						if dd < bd:
							bd = dd
							best = Vector2i(x, y)
			var p := (Vector2(best) + Vector2(0.5, 0.5)) * data.cell
			sources.append(Vector3(p.x, data.height_at(p.x, p.y), p.y))
	print("air support: %d dip sites" % sources.size())


func _nearest_source(p: Vector3) -> Vector3:
	var best := Vector3.INF
	var bd := 1e12
	for s in sources:
		var d := Vector2(s.x - p.x, s.z - p.z).length_squared()
		if d < bd:
			bd = d
			best = s
	if bd > 25000.0 * 25000.0:
		return Vector3.INF
	return best


func _fire_point() -> Vector3:
	if fire._box.size.x > 0:
		var c := (Vector2(fire._box.get_center()) + Vector2(0.5, 0.5)) * data.cell
		return Vector3(c.x, data.height_at(c.x, c.y), c.y)
	return main.incident.site if main.incident and main.incident.site != Vector3.INF else data.centre()


func _target_point() -> Vector3:
	if segs.is_empty():
		return _fire_point()
	var sg: Array = segs[seg_i % segs.size()]
	return (sg[0] + sg[1]) * 0.5


func _dist_to(p: Vector3) -> String:
	if p == Vector3.INF:
		return ""
	return Crew._dist_text(Vector2(p.x - global_position.x, p.z - global_position.z).length())


static func _path_len(pts: PackedVector3Array) -> float:
	var s := 0.0
	for i in range(1, pts.size()):
		s += Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length()
	return s


static func _at(pts: PackedVector3Array, cum: PackedFloat32Array, s: float) -> Vector3:
	for i in range(1, pts.size()):
		if cum[i] >= s:
			var k := (s - cum[i - 1]) / maxf(cum[i] - cum[i - 1], 1e-3)
			return pts[i - 1].lerp(pts[i], k)
	return pts[pts.size() - 1]


# ---------------------------------------------------------------- model

func _place_bucket(delta: float) -> void:
	var hook := _hook.global_position if _hook else global_position + Vector3(0, -2.2, 0)
	var want := hook + Vector3(-_vel.x, 0, -_vel.z) * 0.12 + Vector3(0, -LINE_LEN, 0)
	if _bucket.global_position.distance_to(want) > 60.0:
		_bucket.global_position = want
	else:
		_bucket.global_position = _bucket.global_position.lerp(want, clampf(delta * 3.0, 0.0, 1.0))
	var off := _bucket.global_position - hook
	off = off.normalized() * LINE_LEN
	_bucket.global_position = hook + off
	_line.global_position = hook + off * 0.5
	_line.global_basis = Basis(Quaternion(Vector3.UP, -off.normalized()))
	_bucket.global_basis = Basis()


func _build() -> void:
	# Bell 412-style medium, same model as the rap machine (tools/blender/build_medium_heli.py).
	# The AS350-style light single (LIGHT_HELI) is kept for Firebirds later.
	var model := AircraftModel.attach(self, AircraftModel.MEDIUM_HELI)
	_rotor = AircraftModel.part(model, "MainRotor")
	_tail = AircraftModel.part(model, "TailRotor")
	_hook = AircraftModel.part(model, "Hook")
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.14, 0.14, 0.15)
	dark.roughness = 0.6
	var orange := StandardMaterial3D.new()
	orange.albedo_color = Color(0.95, 0.35, 0.05)
	# longline and bucket
	_line = MeshInstance3D.new()
	var lm := CylinderMesh.new()
	lm.top_radius = 0.04
	lm.bottom_radius = 0.04
	lm.height = LINE_LEN
	lm.radial_segments = 4
	_line.mesh = lm
	_line.material_override = dark
	_line.top_level = true
	add_child(_line)
	_bucket = Node3D.new()
	_bucket.top_level = true
	add_child(_bucket)
	var bk := CylinderMesh.new()
	bk.top_radius = 0.9
	bk.bottom_radius = 0.65
	bk.height = 1.4
	_add(_bucket, bk, orange, Vector3(0, -0.7, 0))
	_spray = GPUParticles3D.new()
	_spray.amount = 500
	_spray.lifetime = 2.2
	_spray.emitting = false
	_spray.position = Vector3(0, -1.4, 0)
	_spray.visibility_aabb = AABB(Vector3(-40, -60, -40), Vector3(80, 64, 80))
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 35.0
	pm.initial_velocity_min = 2.0
	pm.initial_velocity_max = 6.0
	pm.gravity = Vector3(0, -9.8, 0)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.6
	pm.scale_min = 2.0
	pm.scale_max = 5.0
	pm.damping_min = 1.0
	pm.damping_max = 3.0
	_spray.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(1.0, 1.6)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.albedo_color = Color(0.85, 0.92, 1.0, 0.18)
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	qm.material = sm
	_spray.draw_pass_1 = qm
	_bucket.add_child(_spray)


func _add(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
