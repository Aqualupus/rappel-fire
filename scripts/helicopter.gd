class_name Helicopter
extends Node3D
## Medium rappel helicopter (Bell 412-style): takes the crew from base (off the
## map to the north-west, roughly where Mansfield would be), orbits the fire to
## look at it, comes to the hover over the insertion point and puts the crew and
## their gear down, then flies home. Roughly 15 min from arriving over the fire
## to leaving, as a real insertion runs:
##   - recon orbit around the fire (~4 min)
##   - settle into the hover and rig (~1.5 min)
##   - two pairs down both ropes, one rope pulled, the 5th down, that rope
##     released, then the two gear packs lowered one at a time on their own ropes

signal message(text: String, level: int)
signal crew_down

const BASE := Vector3(-12000.0, 1400.0, 1500.0)
const CRUISE := 62.0          # m/s (~220 km/h)
const SPINUP := 600.0         # s from dispatch to airborne (brief, kit up, start)
const RECON := 240.0          # s orbiting the fire before committing to the hover
const RECON_R := 350.0        # m orbit radius around the fire
const RECON_AGL := 200.0      # m above the ground on the orbit
const ORBIT_SPEED := 30.0     # m/s on the orbit
const HOOKUP := 60.0          # s to hook a rappeller (or pair) on, check them and get them out on the skids
const DESCENT := 15.0         # s down the rope (~2.5 m/s)
const PACK_RIG := 60.0        # s to rig a gear pack on its rope
const PACK_DESCENT := 25.0    # s to lower a pack
const MAX_ROPE := 75.0
## The insertion, step by step. side 0 = left door, 1 = right door.
const STEPS := [
	{"k": "settle", "t": 90.0, "say": "In the hover at %d m over the insertion point, rigging ropes."},
	{"k": "pair", "who": [0, 1], "say": "First pair on the ropes."},
	{"k": "pair", "who": [2, 3], "say": "Second pair on the ropes."},
	{"k": "pull", "side": 1, "t": 45.0, "say": "Pulling the right rope."},
	{"k": "single", "who": [4], "side": 0, "say": "Last rappeller on the left rope."},
	{"k": "release", "side": 0, "t": 20.0, "say": ""},
	{"k": "pack", "i": 0, "side": 0, "say": "Lowering the first gear pack."},
	{"k": "release", "side": 0, "t": 15.0, "say": ""},
	{"k": "pack", "i": 1, "side": 1, "say": "Lowering the second gear pack."},
	{"k": "release", "side": 1, "t": 15.0, "say": ""},
	{"k": "depart", "t": 30.0, "say": ""},
]

var main: Node
var data: TerrainData
var fire: FireSim
var crew: Crew
var fx: LineFx
var state := "base"           # base, spinup, outbound, recon, approach, hover, return
var target := Vector3.INF     # ground point
var hover_agl := 45.0
var timer := 0.0
var si := 0                   # current step in STEPS while in the hover
var eta := 0.0
var _last_t := 0.0
var _rotor: Node3D
var _tail: Node3D
var _doors: Array = []
var _ropes: Array[MeshInstance3D] = []
var _vel := Vector3.ZERO
var _site := Vector3.INF      # the fire, for the recon orbit
var _orbit_a := 0.0


func setup(m: Node) -> void:
	main = m
	data = m.data
	fire = m.fire
	crew = m.crew
	fx = m.line_fx
	_build()
	visible = false
	_last_t = fire.t_now


func reset() -> void:
	state = "base"
	visible = false
	target = Vector3.INF
	for r in _ropes:
		r.visible = false
	fx.remove_marker("heli")
	_last_t = fire.t_now


func dispatch(p: Vector3) -> void:
	target = Vector3(p.x, data.height_at(p.x, p.z), p.z)
	var c := data.cell_of(target)
	var canopy := 0.0
	if data.in_map(c):
		var code := data.cover[(c.y * data.width + c.x) * 4]
		if fire.lut_rows.has(code):
			canopy = fire.lut_rows[code][2]
	hover_agl = clampf(canopy + 15.0, 25.0, MAX_ROPE - 5.0)
	_site = main.incident.site if main.get("incident") and main.incident and main.incident.site != Vector3.INF else Vector3.INF
	state = "spinup"
	timer = SPINUP
	global_position = BASE
	crew.board()
	var flight := Vector2(target.x - BASE.x, target.z - BASE.z).length() / CRUISE
	eta = SPINUP + flight + (RECON + 60.0 if _site != Vector3.INF else 60.0)
	message.emit("Helicopter tasked. Airborne in %d min, over the fire in about %d min." % [
		int(SPINUP / 60.0), int((eta - RECON) / 60.0)], 0)


func step_kind() -> String:
	return STEPS[si].k if state == "hover" and si < STEPS.size() else ""


func _process(delta: float) -> void:
	var dt := fire.t_now - _last_t
	_last_t = fire.t_now
	if dt < 0.0 or dt > 7200.0:
		dt = 0.0
	if state == "base":
		return
	# sub-step so fast-forward doesn't overshoot
	var n := maxi(int(ceil(dt / 2.0)), 1)
	for i in n:
		_step(dt / n)
	if _rotor and fire.speed_i > 0:   # rotors stop when the game is paused
		_rotor.rotate_y(delta * 28.0)
		_tail.rotate_x(delta * 140.0)
	if visible:
		fx.marker("heli", global_position, "✚ Rappel heli", Color(1.0, 0.95, 0.6), 22)


func _fly_to(goal: Vector3, alt: float, spd: float, dt: float) -> float:
	## Move toward goal (xz) at spd, easing toward alt. Returns the xz distance left.
	var to := Vector2(goal.x - global_position.x, goal.z - global_position.z)
	var d := to.length()
	var mv := to.normalized() * minf(spd * dt, d) if d > 0.001 else Vector2.ZERO
	var p := global_position + Vector3(mv.x, 0, mv.y)
	p.y = move_toward(p.y, alt, 8.0 * dt)
	_face(Vector3(mv.x, 0, mv.y))
	global_position = p
	return d - mv.length()


func _step(dt: float) -> void:
	eta = maxf(eta - dt, 0.0)
	match state:
		"spinup":
			timer -= dt
			if timer <= 0.0:
				state = "outbound"
				visible = true
				message.emit("Helicopter airborne with %s." % crew.callsign, 0)
		"outbound":
			var goal := _site if _site != Vector3.INF else target
			var ground := maxf(data.height_at(global_position.x, global_position.z), goal.y)
			var d := Vector2(goal.x - global_position.x, goal.z - global_position.z).length()
			var alt := maxf(ground + 300.0, goal.y + RECON_AGL)
			if _site == Vector3.INF:
				state = "approach"
			elif _fly_to(goal, alt, CRUISE * clampf(d / 1500.0, 0.5, 1.0), dt) < RECON_R + 20.0:
				state = "recon"
				timer = RECON
				_orbit_a = atan2(global_position.x - _site.x, global_position.z - _site.z)
				message.emit("Helicopter over the fire, doing a lap to look at it before going to the insertion point.", 0)
		"recon":
			timer -= dt
			_orbit_a += ORBIT_SPEED / RECON_R * dt
			var op := _site + Vector3(sin(_orbit_a), 0, cos(_orbit_a)) * RECON_R
			var alt := maxf(data.height_at(op.x, op.z), _site.y) + RECON_AGL
			var before := global_position
			global_position = Vector3(op.x, move_toward(global_position.y, alt, 8.0 * dt), op.z)
			_face(global_position - before)
			if timer <= 0.0:
				state = "approach"
		"approach":
			var hover := target + Vector3(0, hover_agl, 0)
			var d := Vector2(hover.x - global_position.x, hover.z - global_position.z).length()
			var ground := maxf(data.height_at(global_position.x, global_position.z), target.y)
			var alt := hover.y if d < 1200.0 else maxf(ground + 300.0, hover.y + 150.0)
			_fly_to(hover, alt, CRUISE * clampf(d / 1500.0, 0.08, 1.0), dt)
			if d < 2.0 and absf(global_position.y - hover.y) < 1.0:
				state = "hover"
				si = 0
				timer = 0.0
				_say_step()
		"hover":
			_hover_step(dt)
		"return":
			var to := Vector2(BASE.x - global_position.x, BASE.z - global_position.z)
			var d := to.length()
			var mv := to.normalized() * minf(CRUISE * dt, d)
			var p := global_position + Vector3(mv.x, 0, mv.y)
			p.y = move_toward(p.y, maxf(data.height_at(p.x, p.z) + 300.0, BASE.y), 6.0 * dt)
			_face(Vector3(mv.x, 0, mv.y))
			global_position = p
			if d < 5.0:
				state = "base"
				visible = false
				fx.remove_marker("heli")


func _say_step() -> void:
	var t: String = STEPS[si].say
	if t != "":
		message.emit(t % int(hover_agl) if "%d" in t else t, 0)


func _next_step() -> void:
	si += 1
	timer = 0.0
	if si >= STEPS.size():
		for r in _ropes:
			r.visible = false
		state = "return"
		message.emit("Crew and gear on the ground. Helicopter departing.", 0)
		return
	_say_step()


func _hover_step(dt: float) -> void:
	var st: Dictionary = STEPS[si]
	timer += dt
	match st.k:
		"settle", "depart":
			if timer >= st.t:
				_next_step()
		"pull", "release":
			_ropes[st.side].visible = false
			if timer >= st.t:
				_next_step()
		"pair", "single":
			var who: Array = st.who
			var k := clampf((timer - HOOKUP) / DESCENT, 0.0, 1.0)
			for s in who.size():
				var i: int = who[s]
				var side: int = st.get("side", s)
				var door := _door(side)
				var foot := Vector3(door.x, data.height_at(door.x, door.z), door.z)
				_rope(side, door, foot)
				if timer >= HOOKUP and crew.members[i].state != "ground":
					crew.rappel_pose(i, door.lerp(foot, k) + Vector3(0, -1.7 * (1.0 - k), 0))
					if k >= 1.0:
						crew.land(i, foot + Vector3(1.5 * (side * 2 - 1), 0, 2.0 + s))
			if k >= 1.0:
				if crew.on_ground() == crew.members.size():
					crew_down.emit()
				_next_step()
		"pack":
			var door := _door(st.side)
			var foot := Vector3(door.x, data.height_at(door.x, door.z), door.z)
			_rope(st.side, door, foot)
			var k := clampf((timer - PACK_RIG) / PACK_DESCENT, 0.0, 1.0)
			if timer >= PACK_RIG:
				crew.pack_pose(st.i, door.lerp(foot, k) + Vector3(0, -0.6 * (1.0 - k), 0))
			if k >= 1.0:
				crew.pack_land(st.i, foot + Vector3(0.8 * (st.side * 2 - 1), 0, -1.0))
				_next_step()


func _face(v: Vector3) -> void:
	if v.length() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(-v.x, -v.z), 0.1)


func _door(side: int) -> Vector3:
	if _doors.size() == 2 and _doors[side]:
		return _doors[side].global_position
	return to_global(Vector3(1.5 * (side * 2 - 1), -0.6, 0.6))


func _rope(i: int, a: Vector3, b: Vector3) -> void:
	var r := _ropes[i]
	r.visible = true
	var L := a.distance_to(b)
	(r.mesh as CylinderMesh).height = L
	r.global_transform = Transform3D(Basis(), (a + b) * 0.5)


func _build() -> void:
	# Bell 412-style medium twin, modelled in Blender (tools/blender/build_medium_heli.py)
	var model := AircraftModel.attach(self, AircraftModel.MEDIUM_HELI)
	_rotor = AircraftModel.part(model, "MainRotor")
	_tail = AircraftModel.part(model, "TailRotor")
	_doors = [AircraftModel.part(model, "DoorL"), AircraftModel.part(model, "DoorR")]
	for i in 2:
		var r := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.03
		cm.bottom_radius = 0.03
		cm.radial_segments = 4
		r.mesh = cm
		var rm := StandardMaterial3D.new()
		rm.albedo_color = Color(0.9, 0.5, 0.1)
		rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		r.material_override = rm
		r.visible = false
		r.top_level = true
		add_child(r)
		_ropes.append(r)

