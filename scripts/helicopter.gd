class_name Helicopter
extends Node3D
## Medium rappel helicopter: takes the crew from base (off the map to the
## north-west, roughly where Mansfield would be), hovers over the canopy at the
## insertion point while the crew rappel down in pairs, then flies home.

signal message(text: String, level: int)
signal crew_down

const BASE := Vector3(-12000.0, 1400.0, 1500.0)
const CRUISE := 62.0          # m/s (~220 km/h)
const SPINUP := 600.0         # s from dispatch to airborne (brief, kit up, start)
const HOOKUP := 25.0          # s to hook a pair on and get them out the door
const DESCENT := 40.0         # s for a pair to go down the ropes
const MAX_ROPE := 75.0

var main: Node
var data: TerrainData
var fire: FireSim
var crew: Crew
var fx: LineFx
var state := "base"           # base, spinup, outbound, hover, rappel, return
var target := Vector3.INF     # ground point
var hover_agl := 45.0
var timer := 0.0
var pair := 0
var eta := 0.0
var _last_t := 0.0
var _rotor: Node3D
var _ropes: Array[MeshInstance3D] = []
var _vel := Vector3.ZERO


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
	state = "spinup"
	timer = SPINUP
	global_position = BASE
	crew.board()
	var flight := Vector2(target.x - BASE.x, target.z - BASE.z).length() / CRUISE
	eta = SPINUP + flight + 60.0
	message.emit("Helicopter tasked. Airborne in %d min, over the insertion point in about %d min." % [
		int(SPINUP / 60.0), int(eta / 60.0)], 0)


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
	if _rotor:
		_rotor.rotate_y(delta * 28.0)
	if visible:
		fx.marker("heli", global_position, "✚ Rappel heli", Color(1.0, 0.95, 0.6), 22)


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
			var hover := target + Vector3(0, hover_agl, 0)
			var to := Vector2(hover.x - global_position.x, hover.z - global_position.z)
			var d := to.length()
			var ground := maxf(data.height_at(global_position.x, global_position.z), target.y)
			var alt := hover.y if d < 1200.0 else maxf(ground + 300.0, hover.y + 150.0)
			var spd := CRUISE * clampf(d / 1500.0, 0.08, 1.0)
			var mv := to.normalized() * minf(spd * dt, d)
			var p := global_position + Vector3(mv.x, 0, mv.y)
			p.y = move_toward(p.y, alt, 8.0 * dt)
			_face(Vector3(mv.x, 0, mv.y))
			global_position = p
			if d < 2.0 and absf(p.y - hover.y) < 1.0:
				state = "hover"
				timer = 20.0
				message.emit("Helicopter in the hover at %d m over the insertion point." % int(hover_agl), 0)
		"hover":
			timer -= dt
			if timer <= 0.0:
				state = "rappel"
				pair = 0
				timer = 0.0
		"rappel":
			timer += dt
			var i0 := pair * 2
			var k := clampf((timer - HOOKUP) / DESCENT, 0.0, 1.0)
			for s in 2:
				var i := i0 + s
				if i >= crew.members.size():
					continue
				var door := _door(s)
				var foot := Vector3(door.x, data.height_at(door.x, door.z), door.z)
				_rope(s, door, foot)
				if timer >= HOOKUP:
					crew.rappel_pose(i, door.lerp(foot, k) + Vector3(0, -1.7 * (1.0 - k), 0))
				if k >= 1.0:
					crew.land(i, foot + Vector3(1.5 * (s * 2 - 1), 0, 2.0))
			if k >= 1.0:
				pair += 1
				timer = 0.0
				if pair * 2 >= crew.members.size():
					for r in _ropes:
						r.visible = false
					state = "return"
					crew_down.emit()
					message.emit("Crew inserted. Helicopter returning to base.", 0)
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


func _face(v: Vector3) -> void:
	if v.length() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(-v.x, -v.z), 0.1)


func _door(side: int) -> Vector3:
	return to_global(Vector3(1.5 * (side * 2 - 1), -0.6, 0.6))


func _rope(i: int, a: Vector3, b: Vector3) -> void:
	var r := _ropes[i]
	r.visible = true
	var L := a.distance_to(b)
	(r.mesh as CylinderMesh).height = L
	r.global_transform = Transform3D(Basis(), (a + b) * 0.5)


func _build() -> void:
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.75, 0.10, 0.08)
	red.metallic = 0.2
	red.roughness = 0.45
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.92, 0.92, 0.90)
	white.roughness = 0.5
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.12, 0.13)
	dark.roughness = 0.6
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.15, 0.22, 0.28)
	glass.metallic = 0.6
	glass.roughness = 0.1
	var body := CapsuleMesh.new()
	body.radius = 1.35
	body.height = 9.0
	_add(body, red, Vector3(0, 0, 0.5), Vector3(PI * 0.5, 0, 0))
	var belly := BoxMesh.new()
	belly.size = Vector3(2.5, 0.5, 6.5)
	_add(belly, white, Vector3(0, -0.9, 0.3))
	var nose := SphereMesh.new()
	nose.radius = 1.2
	nose.height = 2.0
	_add(nose, glass, Vector3(0, 0.2, -3.4))
	var boom := CylinderMesh.new()
	boom.top_radius = 0.35
	boom.bottom_radius = 0.6
	boom.height = 7.5
	_add(boom, red, Vector3(0, 0.5, 8.0), Vector3(PI * 0.5, 0, 0))
	var fin := BoxMesh.new()
	fin.size = Vector3(0.18, 2.2, 1.4)
	_add(fin, red, Vector3(0, 1.4, 11.4), Vector3(-0.3, 0, 0))
	var stab := BoxMesh.new()
	stab.size = Vector3(2.6, 0.1, 0.8)
	_add(stab, white, Vector3(0, 0.6, 10.6))
	for s in [-1.0, 1.0]:
		var skid := CylinderMesh.new()
		skid.top_radius = 0.08
		skid.bottom_radius = 0.08
		skid.height = 5.5
		_add(skid, dark, Vector3(1.2 * s, -2.0, 0.4), Vector3(PI * 0.5, 0, 0))
		var strut := BoxMesh.new()
		strut.size = Vector3(0.1, 0.9, 0.1)
		_add(strut, dark, Vector3(1.1 * s, -1.6, -1.0))
		_add(strut, dark, Vector3(1.1 * s, -1.6, 1.8))
	var mast := CylinderMesh.new()
	mast.top_radius = 0.2
	mast.bottom_radius = 0.3
	mast.height = 0.8
	_add(mast, dark, Vector3(0, 1.6, 0.3))
	_rotor = Node3D.new()
	_rotor.position = Vector3(0, 2.0, 0.3)
	add_child(_rotor)
	for k in 4:
		var blade := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.5, 0.06, 7.0)
		blade.mesh = bm
		blade.material_override = dark
		blade.position = Vector3(0, 0, 3.5).rotated(Vector3.UP, k * PI * 0.5)
		blade.rotation.y = k * PI * 0.5
		_rotor.add_child(blade)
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


func _add(mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	add_child(mi)
