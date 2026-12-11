class_name Bombers
extends Node3D
## Two single-engine air tankers (Air Tractor-style) working from an airbase at
## Mansfield, off the map to the north-west.
##
## The player draws a run line; it is cut into ~150 m loads and the aircraft
## work along it in turn. Each run: line up ~1.5 km out, descend to ~35 m over
## the canopy, lay the load through the gate, climb out and fly home to reload.
## A round trip is about an hour (Shannon: "~1 h turnaround"), most of it on the
## ground reloading and refuelling.
##
## Loads: water/foam knocks flames down and wets the fuel like a bucket drop
## (it dries out); retardant goes on unburnt fuel ahead of the fire and keeps
## slowing it for hours (fire_sim.glsl RET_K), staining the bush pink.

signal message(text: String, level: int)

const BASE := Vector3(-12500.0, 900.0, 2500.0)   # Mansfield airbase, off the map to the north-west
const CALLSIGNS := ["Bomber 352", "Bomber 353"]
const LOAD_L := 3100.0          # ~800 US gal hopper
const DROP_LEN := 150.0         # m of ground per load
const DROP_HALF := 10.0         # m half width (~1 L/m2 over 150 x 20 m)
const KNOCK_KW := 3500.0        # flames a full water/foam load knocks down
const KNOCK_RET_KW := 1500.0    # retardant is mostly water but goes on ahead of the fire
const CRUISE := 80.0            # m/s (~290 km/h)
const RUN_SPEED := 62.0         # m/s on the drop run (~220 km/h)
const RUN_AGL := 35.0           # m over the canopy on the run
const CRUISE_AGL := 300.0
const TURN_RATE := 0.16         # rad/s (~9 deg/s, a tight turn)
const LINEUP := 3000.0          # m out from the start of the run: a long final so it's lined up from any approach
const SPINUP := 900.0           # s from first request to the first one airborne
const STAGGER := 300.0          # s between the two launching
const REARM := 2400.0           # s on the ground reloading and refuelling
const RESTART := 300.0          # s from loaded on the ground to airborne when tasked
const LAST_LIGHT := 20.5
const WIND_LIMIT := 65.0        # km/h
const CREW_CLEAR := 40.0        # m between the crew and the drop pattern
const HOLD_AGL := 610.0         # m: tankers circle the fire at 2000 ft AGL waiting for a run
const HOLD_R := 1600.0          # m orbit radius around the fire

var main: Node
var data: TerrainData
var fire: FireSim
var crew: Crew
var fx: LineFx
var requested := false
var available := true          # off when the incident setup leaves the tankers out
var kind := "retardant"         # load for new tasking: "water" (water/foam) or "retardant"
var segs: Array = []            # {a, b, kind}
var seg_i := 0
var line_drops := 0            # loads laid on the current line; it's finished when every load is down
var planes: Array = []          # see _make_plane
var drops := 0
var litres := 0.0
var ret_litres := 0.0
var _last_t := 0.0
var _said := {}


func setup(m: Node) -> void:
	main = m
	data = m.data
	fire = m.fire
	crew = m.crew
	fx = m.line_fx
	for i in CALLSIGNS.size():
		planes.append(_make_plane(i))
	reset()


func reset() -> void:
	requested = false
	segs.clear()
	seg_i = 0
	drops = 0
	litres = 0.0
	ret_litres = 0.0
	_said.clear()
	for p in planes:
		p.state = "base"
		p.loaded = true
		p.overhead = false
		p.node.visible = false
		p.node.global_position = BASE
		fx.remove_marker("bomb_%d" % p.i)
	fx.clear("bomb_task")
	_last_t = fire.t_now


func request() -> void:
	if not available:
		_say_once("na", "The air tankers aren't available for this incident.", 1)
		return
	if requested:
		return
	requested = true
	for p in planes:
		p.state = "spinup"
		p.timer = SPINUP + STAGGER * p.i
	var eta := SPINUP + Vector2(_fire_point().x - BASE.x, _fire_point().z - BASE.z).length() / CRUISE
	message.emit("%s and %s (air tankers, %d L each) requested overhead from Mansfield. First airborne in %d min, over the fire in about %d min; they'll circle at 2000 ft until you draw a run (Z)." % [
		CALLSIGNS[0], CALLSIGNS[1], int(LOAD_L), int(SPINUP / 60.0), int(eta / 60.0)], 0)


func task(pts: PackedVector3Array) -> void:
	## A path is cut into ~150 m loads worked in turn; a point gets one load laid into the wind through it.
	if not available:
		request()   # says it isn't available
		return
	if pts.is_empty():
		return
	if not requested:
		request()
	segs.clear()
	seg_i = 0
	line_drops = 0
	if pts.size() == 1 or AirSupport._path_len(pts) < DROP_LEN * 0.5:
		var a := deg_to_rad(fire.w.dir)
		var up := Vector3(sin(a), 0.0, -cos(a))
		segs.append({"a": pts[0] - up * DROP_LEN * 0.5, "b": pts[0] + up * DROP_LEN * 0.5, "kind": kind})
	else:
		var cum := Crew._cumulative(pts)
		var total: float = cum[cum.size() - 1]
		var s := 0.0
		while s < total - 10.0:
			var e := minf(s + DROP_LEN, total)
			segs.append({"a": AirSupport._at(pts, cum, s), "b": AirSupport._at(pts, cum, e), "kind": kind})
			s = e
	var plan := PackedVector3Array()
	for sg in segs:
		plan.append(sg.a)
		plan.append(sg.b)
	fx.set_line("bomb_task", fx.drape(plan if pts.size() == 1 else pts), "plan_ret" if kind == "retardant" else "plan_drop")
	for p in planes:
		if p.state == "ready":
			p.state = "spinup"
			p.timer = RESTART + 60.0 * p.i
		elif p.state == "hold":
			p.state = "to_target"
	message.emit("Air tankers: copy, %s along that line, %d load%s." % [
		"retardant" if kind == "retardant" else "water and foam", segs.size(), "" if segs.size() == 1 else "s"], 0)


func release() -> void:
	segs.clear()
	fx.clear("bomb_task")
	for p in planes:
		if p.state in ["to_target", "run"]:
			p.state = "hold"
	if requested:
		message.emit("Air tankers: copy, holding.", 0)


func stand_down() -> void:
	segs.clear()
	fx.clear("bomb_task")
	for p in planes:
		if p.state in ["to_target", "run", "hold"]:
			_go_home(p, "released")
		elif p.state in ["spinup", "ready", "rearm"]:
			p.state = "base"


func status_text() -> String:
	if not requested:
		return "Air tankers: not requested (Request overhead, or Z to task a run)"
	var parts := PackedStringArray()
	for p in planes:
		var s := ""
		match p.state:
			"spinup": s = "airborne in %d min" % ceili(p.timer / 60.0)
			"to_target": s = "inbound %s" % _dist_text(p, _seg_mid(p))
			"run": s = "on the run"
			"hold": s = ("overhead, loaded" if p.overhead else "inbound to hold") if p.loaded else "holding"
			"rtb": s = "returning to reload"
			"rearm": s = "reloading, %d min" % ceili(p.timer / 60.0)
			"ready": s = "loaded at base"
			"base", "stood_down": s = "at base"
		parts.append("%s %s" % [p.callsign.trim_prefix("Bomber "), s])
	return "Air tankers: %s  ·  %d runs, %.1f kL%s  ·  load: %s" % [" · ".join(parts), drops, litres / 1000.0,
		" (%.1f kL retardant)" % (ret_litres / 1000.0) if ret_litres > 0.0 else "", "retardant" if kind == "retardant" else "water/foam"]


func report_text() -> String:
	if not requested:
		return "none used"
	return "%d runs, %.1f kL%s" % [drops, litres / 1000.0, " (%.1f kL retardant)" % (ret_litres / 1000.0) if ret_litres > 0.0 else ""]


# ---------------------------------------------------------------- flying

func _process(delta: float) -> void:
	var dt := fire.t_now - _last_t
	_last_t = fire.t_now
	if dt < 0.0 or dt > 7200.0:
		dt = 0.0
	for p in planes:
		if p.state in ["rearm", "spinup"]:
			_ground_step(p, dt)      # may launch it
		if p.state in ["base", "stood_down", "ready", "rearm", "spinup"]:
			if p.node.visible:
				p.node.visible = false
				fx.remove_marker("bomb_%d" % p.i)
			continue
		var n := maxi(int(ceil(dt / 0.5)), 1)
		for k in n:
			_step(p, dt / n)
		if p.prop and fire.speed_i > 0:
			p.prop.rotate_z(delta * 90.0)
		p.spray.emitting = p.drop_t > 0.0
		# the falling load runs on sim time: frozen when paused, quicker when sped up
		p.spray.speed_scale = clampf(dt / maxf(delta, 1e-4), 0.0, 8.0)
		if p.node.visible:
			fx.marker("bomb_%d" % p.i, p.node.global_position + Vector3(0, 6, 0), "✈ " + p.callsign,
				Color(1.0, 0.55, 0.6) if _plane_kind(p) == "retardant" else Color(0.6, 0.85, 1.0), 20)


func _ground_step(p: Dictionary, dt: float) -> void:
	p.timer -= dt
	if p.timer > 0.0:
		return
	var hod := fmod(fire.w.hour, 24.0)
	if hod >= LAST_LIGHT - 0.4:
		p.state = "stood_down"
		_say_once("dusk%d" % p.i, "%s: too close to last light to launch again. Stood down for the night." % p.callsign, 1)
		return
	if p.state == "rearm":
		p.loaded = true
		if not requested:
			p.state = "ready"
			return
		# reloaded: back out to circle the fire again
	if fire.w.wind >= WIND_LIMIT:
		p.timer = 300.0
		_say_once("wind%d" % p.i, "%s: wind %d km/h, holding on the ground." % [p.callsign, int(fire.w.wind)], 1)
		return
	p.state = "to_target" if not segs.is_empty() else "hold"
	p.node.visible = true
	p.node.global_position = BASE
	p.head = atan2(_fire_point().x - BASE.x, -(_fire_point().z - BASE.z))
	message.emit("%s airborne from Mansfield with %s." % [p.callsign, "retardant" if _plane_kind(p) == "retardant" else "water and foam"], 0)


func _step(p: Dictionary, dt: float) -> void:
	p.drop_t = maxf(p.drop_t - dt, 0.0)
	var hod := fmod(fire.w.hour, 24.0)
	if p.state != "rtb" and hod >= LAST_LIGHT:
		_go_home(p, "last light")
		_say_once("ll%d" % p.i, "%s: last light, returning to base." % p.callsign, 1)
	match p.state:
		"to_target":
			if segs.is_empty():
				p.state = "hold"
				return
			var sg: Dictionary = _seg(p)
			var dir := _dir(sg)
			var lineup: Vector3 = sg.a - dir * LINEUP
			var d := _fly(p, lineup, CRUISE, -1.0 if _flat_dist(p, sg.a) > LINEUP * 1.6 else 150.0, dt)
			if d < 400.0:
				p.state = "run"
				p.dropped = false
				p.seg_now = p.seg
		"run":
			if segs.is_empty():
				# the line was released or finished while lined up: back to the orbit (or home if empty)
				if p.loaded and not p.dropped:
					p.state = "hold"
				else:
					_go_home(p, "reload")
				return
			var sg: Dictionary = _seg(p)
			var dir := _dir(sg)
			var a: Vector3 = sg.a
			var b: Vector3 = sg.b
			var rel := Vector2(p.node.global_position.x - a.x, p.node.global_position.z - a.z)
			var along := rel.dot(Vector2(dir.x, dir.z))
			# pure pursuit along the run line
			var aim: Vector3 = a + dir * (along + 600.0)
			_fly(p, aim, RUN_SPEED if along > -900.0 else CRUISE, RUN_AGL if along > -1200.0 else 150.0, dt)
			if not p.dropped and along >= 0.0:
				var off := absf(rel.dot(Vector2(-dir.z, dir.x)))
				if off > 60.0:
					_say_once("miss%d" % p.i, "%s: not lined up, going around." % p.callsign, 0)
					p.state = "to_target"
					return
				if _crew_near(a, b):
					p.aborts += 1
					_say_once("crew%d" % p.i, "%s: crew in the drop zone, going around. Move them %d m clear." % [p.callsign, int(CREW_CLEAR)], 1)
					if p.aborts >= 2:
						p.aborts = 0
						seg_i += 1
					p.state = "to_target"
					return
				p.aborts = 0
				p.dropped = true
				p.drop_t = DROP_LEN / RUN_SPEED
				_set_spray(p, sg.kind)
				var ret: bool = sg.kind == "retardant"
				fire.water_drop(a, b, DROP_HALF, LOAD_L / (DROP_LEN * DROP_HALF * 2.0), KNOCK_RET_KW if ret else KNOCK_KW, ret)
				drops += 1
				litres += LOAD_L
				if ret:
					ret_litres += LOAD_L
				p.loaded = false
				seg_i += 1
				if drops == 1:
					message.emit("%s: first load away%s." % [p.callsign, ", retardant line started" if ret else ""], 0)
				line_drops += 1
				if line_drops >= segs.size():
					# line finished: they report overhead again after reloading, ready for the next one
					segs.clear()
					seg_i = 0
					line_drops = 0
					fx.clear("bomb_task")
					message.emit("Air tankers: that line's complete. They'll report overhead again after reloading.", 0)
			if p.dropped and along > DROP_LEN + 600.0:
				_go_home(p, "reload")
		"hold":
			# circle the fire at 2000 ft AGL, the two aircraft opposite each other
			var c := _fire_point()
			var a: float = fire.t_now * (CRUISE * 0.7 / HOLD_R) + p.i * PI
			var d := _fly(p, c + Vector3(cos(a), 0, sin(a)) * HOLD_R, CRUISE * 0.7, HOLD_AGL, dt)
			if not p.overhead and _flat_dist(p, c) < HOLD_R * 1.4 and d < 900.0:
				p.overhead = true
				if p.loaded and segs.is_empty():
					message.emit("%s overhead, circling at 2000 ft with %s. Ready for a run: draw it with Z." % [
						p.callsign, "retardant" if kind == "retardant" else "water and foam"], 0)
			if not segs.is_empty() and p.loaded:
				p.state = "to_target"
		"rtb":
			if _fly(p, BASE, CRUISE, CRUISE_AGL, dt) < 300.0:
				p.node.visible = false
				fx.remove_marker("bomb_%d" % p.i)
				if p.why == "last light":
					p.state = "stood_down"
				elif p.why == "released":
					p.state = "base"
				else:
					p.state = "rearm"
					p.timer = REARM


func _go_home(p: Dictionary, why: String) -> void:
	p.why = why
	p.overhead = false
	p.state = "rtb"
	p.loaded = false if why != "released" else p.loaded


func _fly(p: Dictionary, dest: Vector3, speed: float, agl: float, dt: float) -> float:
	## Turns toward dest at a limited rate and flies on; agl < 0 = keep cruising
	## height. Returns the remaining flat distance.
	var n: Node3D = p.node
	var pos := n.global_position
	var to := Vector2(dest.x - pos.x, dest.z - pos.z)
	var d := to.length()
	var want := atan2(to.x, -to.y)          # bearing, 0 = north
	var dh := wrapf(want - p.head, -PI, PI)
	var turn := clampf(dh, -TURN_RATE * dt, TURN_RATE * dt)
	p.head += turn
	p.speed = move_toward(p.speed, speed, 6.0 * dt)
	var fwd := Vector3(sin(p.head), 0, -cos(p.head))
	var np: Vector3 = pos + fwd * p.speed * dt
	var ground := data.height_at(np.x, np.z)
	var ahead := maxf(data.height_at(np.x + fwd.x * 400.0, np.z + fwd.z * 400.0),
		data.height_at(np.x + fwd.x * 1000.0, np.z + fwd.z * 1000.0))
	var tgt: float
	if agl < 0.0:
		tgt = maxf(ground, ahead) + CRUISE_AGL
	else:
		var canopy := _canopy(np)
		tgt = maxf(ground + canopy + agl, data.height_at(np.x + fwd.x * 150.0, np.z + fwd.z * 150.0) + canopy + agl * 0.8)
	np.y = move_toward(pos.y, tgt, (14.0 if tgt > pos.y else (16.0 if agl >= 0.0 and agl < 100.0 else 10.0)) * dt)
	np.y = maxf(np.y, ground + 25.0)
	n.global_position = np
	# heading, a little pitch for climbs and dives, and bank into turns
	var rate := turn / maxf(dt, 1e-3)
	var pitch := clampf((np.y - pos.y) / maxf(p.speed * dt, 0.1), -0.25, 0.25)
	n.rotation = Vector3(pitch, -p.head, lerpf(n.rotation.z, -clampf(rate * 3.2, -0.65, 0.65), clampf(dt * 2.0, 0.0, 1.0)))
	return d


func _canopy(p: Vector3) -> float:
	var c := data.cell_of(p)
	if data.in_map(c):
		var code := data.cover[(c.y * data.width + c.x) * 4]
		if fire.lut_rows.has(code):
			return fire.lut_rows[code][2]
	return 0.0


func _crew_near(a: Vector3, b: Vector3) -> bool:
	var a2 := Vector2(a.x, a.z)
	var b2 := Vector2(b.x, b.z)
	for mb in crew.members:
		if mb.pos == Vector3.INF or mb.state in ["base", "aboard", "rappel"]:
			continue
		var q := Vector2(mb.pos.x, mb.pos.z)
		if q.distance_to(Geometry2D.get_closest_point_to_segment(q, a2, b2)) < CREW_CLEAR + DROP_HALF:
			return true
	return false


# ---------------------------------------------------------------- helpers

func _seg(p: Dictionary) -> Dictionary:
	## The load this aircraft is working: picked when it starts its approach.
	if p.state == "to_target" or p.seg_now < 0:
		p.seg = seg_i % segs.size() if not segs.is_empty() else 0
		# the other aircraft may already be lined up on this one: take the next
		for o in planes:
			if o != p and o.state == "run" and not o.dropped and o.seg_now == p.seg and segs.size() > 1:
				p.seg = (p.seg + 1) % segs.size()
	if segs.is_empty():
		return {"a": p.node.global_position, "b": p.node.global_position + Vector3(0, 0, -1), "kind": kind}
	return segs[clampi(p.seg if p.state == "to_target" else p.seg_now, 0, segs.size() - 1)]


func _seg_mid(p: Dictionary) -> Vector3:
	if segs.is_empty():
		return _fire_point()
	var sg: Dictionary = segs[clampi(p.seg, 0, segs.size() - 1)]
	return (sg.a + sg.b) * 0.5


func _plane_kind(p: Dictionary) -> String:
	if segs.is_empty():
		return kind
	return segs[clampi(p.seg, 0, segs.size() - 1)].kind


static func _dir(sg: Dictionary) -> Vector3:
	var v: Vector3 = sg.b - sg.a
	v.y = 0.0
	return v.normalized() if v.length() > 0.01 else Vector3(0, 0, -1)


func _flat_dist(p: Dictionary, q: Vector3) -> float:
	return Vector2(q.x - p.node.global_position.x, q.z - p.node.global_position.z).length()


func _dist_text(p: Dictionary, q: Vector3) -> String:
	return Crew._dist_text(_flat_dist(p, q))


func _fire_point() -> Vector3:
	return main.air._fire_point()


func _say_once(key: String, text: String, level: int) -> void:
	if _said.has(key) and fire.t_now - float(_said[key]) < 900.0:
		return
	_said[key] = fire.t_now
	message.emit(text, level)


func _make_plane(i: int) -> Dictionary:
	var n := Node3D.new()
	n.name = "Bomber%d" % i
	add_child(n)
	var model := AircraftModel.attach(n, AircraftModel.BOMBER)
	var gate := AircraftModel.part(model, "Gate")
	# the load leaving the gate: a curtain that keeps some forward speed and falls
	var spray := GPUParticles3D.new()
	spray.amount = 2000
	spray.lifetime = 3.5
	spray.emitting = false
	spray.local_coords = false
	spray.visibility_aabb = AABB(Vector3(-200, -120, -200), Vector3(400, 140, 400))
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, -0.5, -1.0)
	pm.spread = 18.0
	pm.initial_velocity_min = 22.0
	pm.initial_velocity_max = 40.0
	pm.gravity = Vector3(0, -9.8, 0)
	pm.damping_min = 6.0
	pm.damping_max = 12.0
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.6, 0.2, 0.6)
	pm.scale_min = 3.0
	pm.scale_max = 7.0
	spray.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(1.6, 1.6)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	sm.albedo_color = Color(0.85, 0.92, 1.0, 0.2)
	var gt := GradientTexture2D.new()   # soft round puff
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 64
	gt.height = 64
	var gr := Gradient.new()
	gr.set_color(0, Color(1, 1, 1, 1))
	gr.set_color(1, Color(1, 1, 1, 0))
	gr.add_point(0.45, Color(1, 1, 1, 0.55))
	gt.gradient = gr
	sm.albedo_texture = gt
	qm.material = sm
	spray.draw_pass_1 = qm
	if gate:
		gate.add_child(spray)
	else:
		n.add_child(spray)
	n.visible = false
	return {"i": i, "callsign": CALLSIGNS[i], "node": n, "prop": AircraftModel.part(model, "Prop"),
		"spray": spray, "spray_mat": sm, "state": "base", "timer": 0.0, "loaded": true, "head": 0.0,
		"speed": CRUISE, "seg": 0, "seg_now": -1, "dropped": false, "drop_t": 0.0, "aborts": 0, "why": "", "overhead": false}


func _set_spray(p: Dictionary, k: String) -> void:
	p.spray_mat.albedo_color = Color(0.92, 0.3, 0.38, 0.32) if k == "retardant" else Color(0.85, 0.92, 1.0, 0.22)
