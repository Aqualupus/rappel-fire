class_name CamRig
extends Node3D
## Orbit camera that works from "whole sand table" down to standing on a ridge.
## Pivot = point on the ground; the camera orbits it at `dist`.
##   WASD / arrows / middle-drag : pan      right-drag / Q,E : rotate
##   wheel : zoom (toward the cursor)        R,F : tilt

signal moved

const MIN_DIST := 12.0
const MAX_DIST := 70000.0

var data: TerrainData
var cam: Camera3D
var pivot := Vector3.ZERO
var dist := 40000.0
var yaw := 0.0                # 0 = looking north
var pitch := deg_to_rad(-62.0)

var rot_sens := 1.0          # settings: mouse rotate speed, wheel zoom step, tilt direction, edge pan
var zoom_sens := 1.0
var invert_tilt := false
var edge_pan := false

var _t_dist := dist
var _t_pivot := pivot
var _drag_rot := false
var _drag_pan := false


func setup(d: TerrainData) -> void:
	data = d
	cam = Camera3D.new()
	cam.fov = 50.0
	add_child(cam)
	cam.make_current()
	pivot = d.centre()
	_t_pivot = pivot
	_apply()


func look_at_point(p: Vector3, new_dist: float, new_yaw := yaw, new_pitch := pitch) -> void:
	pivot = p
	_t_pivot = p
	dist = new_dist
	_t_dist = new_dist
	yaw = new_yaw
	pitch = new_pitch
	_apply()


func is_tabletop() -> bool:
	return dist > 6000.0


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_RIGHT:
			_drag_rot = e.pressed
		elif e.button_index == MOUSE_BUTTON_MIDDLE:
			_drag_pan = e.pressed
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var step := 0.2 * zoom_sens
			var f := (1.0 - step) if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / (1.0 - step)
			_zoom_to(e.position, f)
	elif e is InputEventMouseMotion:
		if _drag_rot:
			yaw -= e.relative.x * 0.005 * rot_sens
			var ty: float = -e.relative.y if invert_tilt else e.relative.y
			pitch = clampf(pitch - ty * 0.004 * rot_sens, deg_to_rad(-89.0), deg_to_rad(-3.0))
		elif _drag_pan:
			_pan(Vector2(-e.relative.x, -e.relative.y) * dist * 0.0016)


func _zoom_to(screen: Vector2, f: float) -> void:
	var new_d := clampf(_t_dist * f, MIN_DIST, MAX_DIST)
	# keep the ground point under the cursor fixed-ish while zooming
	var hit: Variant = data.raycast(cam.project_ray_origin(screen), cam.project_ray_normal(screen))
	if hit != null:
		var k := 1.0 - new_d / _t_dist
		_t_pivot = _t_pivot.lerp(hit, k)
	_t_dist = new_d


func _pan(v: Vector2) -> void:
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	_t_pivot += right * v.x - fwd * v.y


func _process(dt: float) -> void:
	var mv := Vector2.ZERO
	var typing := get_viewport().gui_get_focus_owner() is LineEdit   # don't fly off while a seed / code is typed
	if typing:
		pass
	elif not Input.is_key_pressed(KEY_CTRL):
		if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP): mv.y -= 1
		if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN): mv.y += 1
		if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT): mv.x -= 1
		if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT): mv.x += 1
	if edge_pan and not typing and DisplayServer.window_is_focused():
		var mp := get_viewport().get_mouse_position()
		var vs := get_viewport().get_visible_rect().size
		const EDGE := 6.0
		if mp.x >= 0 and mp.y >= 0 and mp.x <= vs.x and mp.y <= vs.y:
			if mp.x < EDGE: mv.x -= 1
			elif mp.x > vs.x - EDGE: mv.x += 1
			if mp.y < EDGE: mv.y -= 1
			elif mp.y > vs.y - EDGE: mv.y += 1
	var fast := 3.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	if mv != Vector2.ZERO:
		_pan(mv.normalized() * dist * 0.9 * dt * fast)
	if not typing and Input.is_key_pressed(KEY_Q): yaw += 1.2 * dt
	if not typing and Input.is_key_pressed(KEY_E): yaw -= 1.2 * dt
	if not typing and Input.is_key_pressed(KEY_R): pitch = clampf(pitch - 0.8 * dt, deg_to_rad(-89.0), deg_to_rad(-3.0))
	if not typing and Input.is_key_pressed(KEY_F): pitch = clampf(pitch + 0.8 * dt, deg_to_rad(-89.0), deg_to_rad(-3.0))

	var sz := data.size_m()
	_t_pivot.x = clampf(_t_pivot.x, 0.0, sz.x)
	_t_pivot.z = clampf(_t_pivot.z, 0.0, sz.y)
	var k := 1.0 - exp(-12.0 * dt)
	pivot = pivot.lerp(_t_pivot, k)
	dist = lerpf(dist, _t_dist, k)
	_apply()


func _apply() -> void:
	pivot.y = data.height_at(pivot.x, pivot.z)
	var dir := Vector3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
	var pos := pivot + dir * dist
	# never go underground: keep a little clearance above the terrain
	var ground := data.height_at(pos.x, pos.z)
	pos.y = maxf(pos.y, ground + 2.0 + dist * 0.02)
	cam.global_position = pos
	cam.look_at(pivot, Vector3.UP)
	cam.near = clampf(dist * 0.002, 0.3, 50.0)
	cam.far = 250000.0
	moved.emit()
