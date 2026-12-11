class_name LineFx
extends Node3D
## Draped ribbons for control lines, planned orders and back-burn lines,
## plus billboard markers and labels that stay readable from the sand table.

const STYLES := {
	"cut": {"color": Color(0.70, 0.52, 0.32), "min_half": 1.0, "grow": 0.0012, "glow": 0.0, "dash": 0.0, "xray": 220.0},
	"burnt_line": {"color": Color(0.85, 0.25, 0.08), "min_half": 0.6, "grow": 0.0010, "glow": 0.6, "dash": 0.0, "xray": 1.0},
	"plan_move": {"color": Color(0.9, 0.9, 0.95), "min_half": 0.4, "grow": 0.0012, "glow": 0.5, "dash": 30.0, "xray": 1.0},
	"plan_cut": {"color": Color(0.35, 0.85, 1.0), "min_half": 0.5, "grow": 0.0014, "glow": 0.6, "dash": 40.0, "xray": 1.0},
	"plan_burn": {"color": Color(1.0, 0.45, 0.10), "min_half": 0.5, "grow": 0.0014, "glow": 0.7, "dash": 40.0, "xray": 1.0},
	"plan_attack": {"color": Color(1.0, 0.9, 0.25), "min_half": 0.5, "grow": 0.0014, "glow": 0.6, "dash": 40.0, "xray": 1.0},
	"plan_drop": {"color": Color(0.35, 0.6, 1.0), "min_half": 2.0, "grow": 0.0020, "glow": 0.8, "dash": 50.0, "xray": 1.0},
	"plan_ret": {"color": Color(0.95, 0.30, 0.45), "min_half": 2.0, "grow": 0.0020, "glow": 0.8, "dash": 50.0, "xray": 1.0},
	"draft": {"color": Color(1.0, 1.0, 1.0), "min_half": 0.5, "grow": 0.0016, "glow": 0.8, "dash": 25.0, "xray": 1.0},
	"dead_edge": {"color": Color(0.95, 0.75, 0.25), "min_half": 1.6, "grow": 0.0024, "glow": 0.5, "dash": 12.0, "xray": 1.0},
	"plan_track": {"color": Color(0.6, 1.0, 0.55), "min_half": 0.5, "grow": 0.0014, "glow": 0.6, "dash": 40.0, "xray": 1.0},
	"tracked": {"color": Color(0.55, 0.5, 0.42), "min_half": 0.8, "grow": 0.0010, "glow": 0.0, "dash": 6.0, "xray": 220.0},
	"open_edge": {"color": Color(1.0, 0.1, 0.1), "min_half": 2.0, "grow": 0.0030, "glow": 1.2, "dash": 0.0, "xray": 1.0},
}

var data: TerrainData
var _shader: Shader
var _xshader: Shader
var _mats := {}
var _xray := {}
var _lines := {}     # id -> MeshInstance3D
var xray_on := true  # gameplay setting: lines show through the canopy
var _markers := {}   # id -> Label3D


func setup(d: TerrainData) -> void:
	data = d
	_shader = load("res://shaders/line_ribbon.gdshader")
	_xshader = load("res://shaders/line_ribbon_xray.gdshader")
	for k in STYLES:
		var m := ShaderMaterial.new()
		m.shader = _shader
		var st: Dictionary = STYLES[k]
		m.set_shader_parameter("color", st.color)
		m.set_shader_parameter("min_half", st.min_half)
		m.set_shader_parameter("grow", st.grow)
		m.set_shader_parameter("glow", st.glow)
		m.set_shader_parameter("dash", st.dash)
		_mats[k] = m
		if st.get("xray", 0.0) > 0.0:
			# drawn again through trees and terrain, fading in from this distance
			var x := ShaderMaterial.new()
			x.shader = _xshader
			for prm in ["color", "min_half", "grow", "glow", "dash"]:
				x.set_shader_parameter(prm, m.get_shader_parameter(prm))
			var col: Color = st.color
			col.a = 0.55 if st.xray > 1.0 else 0.75
			x.set_shader_parameter("color", col)
			x.set_shader_parameter("fade_from", st.xray if st.xray > 1.0 else 0.0)
			x.render_priority = 5
			_xray[k] = x


func drape(pts: PackedVector3Array, step := 4.0) -> PackedVector3Array:
	## Resample a polyline every `step` m and put it on the ground.
	var out := PackedVector3Array()
	if pts.is_empty():
		return out
	out.append(_ground(pts[0]))
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var L := Vector2(b.x - a.x, b.z - a.z).length()
		var n := maxi(int(ceil(L / step)), 1)
		for k in range(1, n + 1):
			out.append(_ground(a.lerp(b, float(k) / n)))
	return out


func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, data.height_at(p.x, p.z), p.z)


func set_line(id: String, pts: PackedVector3Array, style: String) -> void:
	## pts should already be draped (see drape()).
	if pts.size() < 2:
		clear(id)
		return
	var mi: MeshInstance3D = _lines.get(id)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_lines[id] = mi
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var along := 0.0
	for i in pts.size():
		var a := pts[maxi(i - 1, 0)]
		var b := pts[mini(i + 1, pts.size() - 1)]
		var t := Vector2(b.x - a.x, b.z - a.z).normalized()
		var side := Vector3(-t.y, 0.0, t.x)
		if i > 0:
			along += pts[i].distance_to(pts[i - 1])
		for s in [-1.0, 1.0]:
			verts.append(pts[i])
			norms.append(side)
			uvs.append(Vector2(s, along))
		if i > 0:
			var j := i * 2
			idx.append_array([j - 2, j - 1, j, j - 1, j + 1, j])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, _mats.get(style, _mats.cut))
	mi.set_meta("style", style)
	mi.material_overlay = _xray.get(style) if xray_on else null
	# vertices move in the shader: keep the mesh from being culled when it widens
	mesh.custom_aabb = AABB(_min(verts) - Vector3(400, 400, 400), _max(verts) - _min(verts) + Vector3(800, 800, 800))
	mi.mesh = mesh


func set_xray(on: bool) -> void:
	xray_on = on
	for id in _lines:
		var mi: MeshInstance3D = _lines[id]
		if is_instance_valid(mi) and mi.has_meta("style"):
			mi.material_overlay = _xray.get(mi.get_meta("style")) if on else null


func set_segments(id: String, segs: Array, style: String) -> void:
	## Many short separate pieces in one mesh (e.g. open edges): segs = [[a, b], ...]
	if segs.is_empty():
		clear(id)
		return
	var pts := PackedVector3Array()
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for sg in segs:
		var a: Vector3 = _ground(sg[0])
		var b: Vector3 = _ground(sg[1])
		var t := Vector2(b.x - a.x, b.z - a.z).normalized()
		var side := Vector3(-t.y, 0.0, t.x)
		var j := verts.size()
		for p in [a, b]:
			for s in [-1.0, 1.0]:
				verts.append(p)
				norms.append(side)
				uvs.append(Vector2(s, 0.0))
		idx.append_array([j, j + 1, j + 2, j + 1, j + 3, j + 2])
		pts.append(a)
	var mi: MeshInstance3D = _lines.get(id)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_lines[id] = mi
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, _mats.get(style, _mats.cut))
	mi.material_overlay = _xray.get(style)
	mesh.custom_aabb = AABB(_min(verts) - Vector3(400, 400, 400), _max(verts) - _min(verts) + Vector3(800, 800, 800))
	mi.mesh = mesh


func clear(id: String) -> void:
	if _lines.has(id):
		_lines[id].queue_free()
		_lines.erase(id)


func clear_prefix(prefix: String) -> void:
	for id in _lines.keys():
		if String(id).begins_with(prefix):
			clear(id)
	for id in _markers.keys():
		if String(id).begins_with(prefix):
			remove_marker(id)


func marker(id: String, p: Vector3, text: String, col: Color, size := 28) -> Label3D:
	## A label that keeps its screen size and shows through terrain and trees.
	var l: Label3D = _markers.get(id)
	if l == null:
		l = Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.fixed_size = true
		l.no_depth_test = true
		l.pixel_size = 0.0009
		l.outline_size = 10
		l.outline_modulate = Color(0, 0, 0, 0.8)
		l.render_priority = 10
		l.outline_render_priority = 9
		add_child(l)
		_markers[id] = l
	l.text = text
	l.modulate = col
	l.font_size = size
	l.global_position = p + Vector3(0, 4, 0)
	return l


func remove_marker(id: String) -> void:
	if _markers.has(id):
		_markers[id].queue_free()
		_markers.erase(id)


static func _min(v: PackedVector3Array) -> Vector3:
	var m := Vector3.INF
	for p in v:
		m = m.min(p)
	return m


static func _max(v: PackedVector3Array) -> Vector3:
	var m := -Vector3.INF
	for p in v:
		m = m.max(p)
	return m
