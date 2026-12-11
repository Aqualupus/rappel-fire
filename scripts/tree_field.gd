class_name TreeField
extends Node3D
## Streams trees in square tiles around the camera. What grows where comes from
## the real data: vegetation (fuel type), mapped tree density, and fire history
## (char height, killed ash regrowing as dense young stands, dead stags).
## Near tiles draw full meshes, mid tiles cheap crossed-card meshes; beyond that
## the terrain shader paints the canopy.

const TILE := 240.0          # metres
var near_end := 520.0        # full meshes up to here (tile-centre distance); set_detail() changes these
var far_end := 3200.0        # card trees up to here
const BUILD_BUDGET_MS := 5.0
var shadow_end := 420.0       # only tiles this close (centre to camera) cast tree shadows
const MAX_ALT := 3500.0      # above this the sand-table view needs no trees

enum { ASH, STRINGY, WHITEGUM, SNOWGUM, FERN, SHRUB, STAG }  # same order as TreeBuilder
const CANOPY := [ASH, STRINGY, WHITEGUM, SNOWGUM, STAG]

# fuel code -> [[archetype, stems per 10 m cell, min scale, max scale], ...]
const MIX := {
	11: [[ASH, 0.9, 0.85, 1.15], [FERN, 0.55, 0.8, 1.2], [SHRUB, 0.35, 0.8, 1.4]],
	12: [[ASH, 0.55, 0.8, 1.05], [STRINGY, 0.35, 0.9, 1.25], [FERN, 0.3, 0.8, 1.2], [SHRUB, 0.45, 0.8, 1.4]],
	7:  [[STRINGY, 0.7, 0.85, 1.2], [WHITEGUM, 0.45, 0.85, 1.15], [SHRUB, 0.4, 0.7, 1.3]],
	8:  [[STRINGY, 0.75, 0.75, 1.05], [WHITEGUM, 0.3, 0.75, 1.05], [SHRUB, 0.35, 0.7, 1.2]],
	45: [[STRINGY, 0.95, 0.7, 1.0], [SHRUB, 0.8, 0.7, 1.3]],
	13: [[WHITEGUM, 0.8, 0.9, 1.2], [FERN, 0.3, 0.8, 1.1], [SHRUB, 0.5, 0.8, 1.4]],
	18: [[SNOWGUM, 1.3, 0.7, 1.25], [SHRUB, 0.45, 0.6, 1.0]],
	9:  [[WHITEGUM, 0.22, 0.8, 1.1], [STRINGY, 0.06, 0.8, 1.0]],
	2:  [[WHITEGUM, 0.3, 0.7, 1.0], [SHRUB, 0.6, 0.8, 1.4]],
	5:  [[STRINGY, 0.3, 0.6, 0.85], [SHRUB, 1.0, 0.7, 1.2]],
	14: [[SHRUB, 1.4, 0.8, 1.5], [WHITEGUM, 0.08, 0.7, 1.0]],
	16: [[SNOWGUM, 0.05, 0.6, 1.0], [SHRUB, 0.12, 0.5, 0.9]],
	20: [[WHITEGUM, 0.012, 0.8, 1.15]],
}
# Montane Dry Woodland below the snow-gum line: candlebark / broad-leaved peppermint
const MONTANE_WOODLAND := [[WHITEGUM, 0.55, 0.55, 0.85], [STRINGY, 0.45, 0.55, 0.8], [SHRUB, 0.45, 0.6, 1.0]]
const DENSITY := [0.85, 0.6, 1.0, 1.2]   # by mapped tree density: none/sparse/medium/dense

const VARIANTS := 3

var data: TerrainData
var near_mesh := {}           # arch -> [ArrayMesh x VARIANTS]
var far_mesh := {}            # arch -> impostor ArrayMesh
var bark_mat: ShaderMaterial
var leaf_mat: ShaderMaterial
var fern_mat: ShaderMaterial
var lod_mats: Array[ShaderMaterial] = []
var tiles := {}               # Vector2i -> Node3D
var focus := Vector3.ZERO
var cam_alt := 0.0
var trees_total := 0
var cam_xz := Vector2.ZERO
var _shadow_at := Vector2(-1e9, -1e9)


func setup(d: TerrainData) -> void:
	## Async: bakes the far-tree pictures, so callers should await it.
	data = d
	var t0 := Time.get_ticks_msec()
	TreeBuilder.make_textures()
	var sh := load("res://shaders/tree.gdshader")
	bark_mat = ShaderMaterial.new()
	bark_mat.shader = sh
	leaf_mat = ShaderMaterial.new()
	leaf_mat.shader = sh
	leaf_mat.set_shader_parameter("is_leaf", true)
	leaf_mat.set_shader_parameter("leaf_tex", TreeBuilder.leaf_tex)
	fern_mat = leaf_mat.duplicate()
	fern_mat.set_shader_parameter("leaf_tex", TreeBuilder.frond_tex)
	fern_mat.set_shader_parameter("consumable", true)
	var shrub_mat: ShaderMaterial = leaf_mat.duplicate()
	shrub_mat.set_shader_parameter("consumable", true)
	lod_mats = [bark_mat, leaf_mat, fern_mat, shrub_mat]
	for arch in [ASH, STRINGY, WHITEGUM, SNOWGUM, FERN, SHRUB, STAG]:
		var vs := []
		for v in VARIANTS:
			var m := TreeBuilder.build(arch, false, v + 1)
			m.surface_set_material(0, bark_mat)
			if m.get_surface_count() > 1:
				m.surface_set_material(1, fern_mat if arch == FERN else (shrub_mat if arch == SHRUB else leaf_mat))
			vs.append(m)
		near_mesh[arch] = vs
	for arch in CANOPY:
		var info: Dictionary = await TreeBuilder.bake_impostor(near_mesh[arch][0], self)
		var fm := TreeBuilder.impostor_mesh(info)
		var mat: ShaderMaterial = leaf_mat.duplicate()
		mat.set_shader_parameter("leaf_tex", info.tex)
		mat.set_shader_parameter("lod_mode", 1)
		mat.set_shader_parameter("sway", 0.5)
		fm.surface_set_material(0, mat)
		far_mesh[arch] = fm
		lod_mats.append(mat)
	for m in lod_mats:
		m.set_shader_parameter("lod_dist", near_end)
		m.set_shader_parameter("far_end", far_end)
	print("TreeField: meshes + impostors built in %d ms" % (Time.get_ticks_msec() - t0))


func set_detail(near: float, far: float, shadow: float) -> void:
	## Graphics setting: new draw distances. Tiles are rebuilt around the camera.
	if is_equal_approx(near, near_end) and is_equal_approx(far, far_end) and is_equal_approx(shadow, shadow_end):
		return
	near_end = near
	far_end = far
	shadow_end = shadow
	for m in lod_mats:
		m.set_shader_parameter("lod_dist", near_end)
		m.set_shader_parameter("far_end", far_end)
	for key in tiles:
		tiles[key].queue_free()
	tiles.clear()
	trees_total = 0
	_shadow_at = Vector2(INF, INF)


func _set_shadows(node: Node3D, on: bool) -> void:
	if node.get_meta("shadow", false) == on:
		return
	node.set_meta("shadow", on)
	for mi: MultiMeshInstance3D in node.get_meta("casters"):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func update_view(cam_pos: Vector3, ground_focus: Vector3) -> void:
	cam_xz = Vector2(cam_pos.x, cam_pos.z)
	if cam_xz.distance_to(_shadow_at) > 30.0:
		_shadow_at = cam_xz
		for key in tiles:
			_set_shadows(tiles[key], _tile_centre(key).distance_to(cam_xz) <= shadow_end)
	focus = Vector3(cam_pos.x, 0, cam_pos.z).lerp(ground_focus, 0.3)
	cam_alt = cam_pos.y - data.height_at(cam_pos.x, cam_pos.z)
	visible = cam_alt < MAX_ALT
	for m in lod_mats:
		m.set_shader_parameter("view_pos", cam_pos)


func _process(_dt: float) -> void:
	if data == null or not visible:
		return
	# drop far tiles
	for key in tiles.keys():
		if _tile_centre(key).distance_to(Vector2(focus.x, focus.z)) > (far_end + 400.0):
			trees_total -= tiles[key].get_meta("n")
			tiles[key].queue_free()
			tiles.erase(key)
	# build missing tiles, nearest first, within a time budget
	var want: Array[Vector2i] = []
	var c := Vector2i(int(focus.x / TILE), int(focus.z / TILE))
	var r := int(ceil(far_end / TILE)) + 1
	var sz := data.size_m()
	for ty in range(c.y - r, c.y + r + 1):
		for tx in range(c.x - r, c.x + r + 1):
			var k := Vector2i(tx, ty)
			if tiles.has(k) or tx < 0 or ty < 0 or tx * TILE >= sz.x or ty * TILE >= sz.y:
				continue
			if _tile_centre(k).distance_to(Vector2(focus.x, focus.z)) <= far_end + TILE * 0.7:
				want.append(k)
	if want.is_empty():
		return
	var fc := Vector2(focus.x, focus.z)
	want.sort_custom(func(a, b): return _tile_centre(a).distance_squared_to(fc) < _tile_centre(b).distance_squared_to(fc))
	var t0 := Time.get_ticks_usec()
	for k in want:
		_build_tile(k)
		if (Time.get_ticks_usec() - t0) / 1000.0 > BUILD_BUDGET_MS:
			break


func is_settled() -> bool:
	return visible == false or _missing_count() == 0


func _missing_count() -> int:
	var n := 0
	var c := Vector2i(int(focus.x / TILE), int(focus.z / TILE))
	var r := int(ceil(far_end / TILE)) + 1
	var sz := data.size_m()
	for ty in range(c.y - r, c.y + r + 1):
		for tx in range(c.x - r, c.x + r + 1):
			var k := Vector2i(tx, ty)
			if tx < 0 or ty < 0 or tx * TILE >= sz.x or ty * TILE >= sz.y:
				continue
			if not tiles.has(k) and _tile_centre(k).distance_to(Vector2(focus.x, focus.z)) <= far_end + TILE * 0.7:
				n += 1
	return n


func _tile_centre(k: Vector2i) -> Vector2:
	return (Vector2(k) + Vector2(0.5, 0.5)) * TILE


func _build_tile(k: Vector2i) -> void:
	var node := Node3D.new()
	var origin := Vector3(k.x * TILE, 0, k.y * TILE)
	node.position = origin
	var buf := {}   # arch -> PackedFloat32Array (12 transform + 4 custom per tree)
	var casters: Array = []
	var cells := int(TILE / data.cell)
	var cx0 := k.x * cells
	var cy0 := k.y * cells
	var w := data.width
	var season := data.season_now
	for cy in range(cy0, mini(cy0 + cells, data.height)):
		for cx in range(cx0, mini(cx0 + cells, w)):
			var i := cy * w + cx
			var o := i * 4
			if data.cover[o + 2] > 0 or data.cover[o + 3] > 0:  # road / water
				continue
			var ft: int = data.cover[o]
			if not MIX.has(ft):
				continue
			var yrs: int = data.history[o]
			var sev: int = data.history[o + 1]
			var dens: float = DENSITY[data.history[o + 3] & 15]
			var recent := yrs < 40
			var crown_kill := recent and (sev == 1)
			var scorch_sev := recent and (sev == 2 or sev == 3 or sev == 4)
			var char := 0.0
			if yrs < 60:
				char = ([0.0, 9.0, 6.0, 4.5, 5.0, 1.6, 3.0, 2.0][sev] as float) * clampf(1.0 - yrs / 70.0, 0.25, 1.0)
			var sd := cx * 73856093 ^ cy * 19349663
			var n_entry := 0
			var mix_list: Array = MIX[ft]
			if ft == 18 and data.heights[i] < 1300.0:
				mix_list = MONTANE_WOODLAND  # snow gums only take over higher up
			for e in mix_list:
				n_entry += 1
				var arch: int = e[0]
				var per: float = e[1]
				var smin: float = e[2]
				var smax: float = e[3]
				if arch in CANOPY:
					per *= dens
				var regrow := false
				if crown_kill and arch == ASH:
					# fire killed the ash; a dense even-aged regrowth stand replaced it
					regrow = true
					per *= 2.2
					var age_s := clampf(0.12 + yrs * 0.022, 0.15, 1.0)
					smin = age_s * 0.85
					smax = age_s * 1.1
				elif crown_kill and arch == SNOWGUM:
					smin *= 0.6
					smax *= 0.75
				var cnt := _count(per, sd + n_entry * 9781)
				for j in cnt:
					var hs := sd + n_entry * 31 + j * 977
					var px := (cx + _h01(hs)) * data.cell
					var pz := (cy + _h01(hs + 1)) * data.cell
					var sc := lerpf(smin, smax, _h01(hs + 2))
					var rot := _h01(hs + 3) * TAU
					var py := data.height_at(px, pz) - 0.4
					var ch := 0.0 if regrow else char * (0.6 + 0.6 * _h01(hs + 4))
					var scorch := 0.0
					if scorch_sev and yrs < 3:
						scorch = 0.6
					var key := arch * 8 + int(_h01(hs + 6) * VARIANTS)
					_push(buf, key, Vector3(px, py, pz) - origin, rot, sc, ch, _h01(hs + 5), scorch)
			# dead stags left standing by crown fires
			if crown_kill and ft in [11, 12, 18, 13, 7]:
				var ps := 0.35 if ft in [11, 12] else (0.5 if ft == 18 else 0.12)
				var cnt := _count(ps, sd + 555)
				for j in cnt:
					var hs := sd + 4441 + j * 131
					var px := (cx + _h01(hs)) * data.cell
					var pz := (cy + _h01(hs + 1)) * data.cell
					var sc := (0.3 if ft == 18 else 1.0) * lerpf(0.75, 1.15, _h01(hs + 2))
					_push(buf, STAG * 8 + int(_h01(hs + 6) * VARIANTS), Vector3(px, data.height_at(px, pz) - 0.4, pz) - origin,
						_h01(hs + 3) * TAU, sc, 3.0 + 8.0 * _h01(hs + 4), _h01(hs + 5), 0.0)
	var n := 0
	var far_bufs := {}   # far pictures don't need variants: merge them per species
	for key in buf:
		var arch: int = key / 8
		var arr := PackedFloat32Array(buf[key])
		var count := arr.size() / 16
		n += count
		var small: bool = arch == FERN or arch == SHRUB
		var near := MultiMeshInstance3D.new()
		near.multimesh = _mm(near_mesh[arch][key % 8], arr)
		# the shader does the per-tree switch; node ranges only drop far-off tiles
		near.visibility_range_end = (300.0 if small else near_end + 120.0) + TILE
		near.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if not small:
			casters.append(near)
		node.add_child(near)
		if far_mesh.has(arch):
			if not far_bufs.has(arch):
				far_bufs[arch] = PackedFloat32Array()
			far_bufs[arch] = far_bufs[arch] + arr
	for arch in far_bufs:
		var far := MultiMeshInstance3D.new()
		far.multimesh = _mm(far_mesh[arch], far_bufs[arch])
		far.visibility_range_begin = maxf(near_end - 120.0 - TILE, 0.0)
		far.visibility_range_end = far_end + 300.0 + TILE
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(far)
	node.set_meta("n", n)
	node.set_meta("casters", casters)
	_set_shadows(node, _tile_centre(k).distance_to(Vector2(cam_xz.x, cam_xz.y)) <= shadow_end)
	trees_total += n
	add_child(node)
	tiles[k] = node


func _mm(mesh: Mesh, arr: PackedFloat32Array) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = arr.size() / 16
	mm.buffer = arr
	return mm


func _push(buf: Dictionary, arch: int, p: Vector3, rot: float, sc: float, char_h: float, tint: float, scorch: float) -> void:
	if not buf.has(arch):
		buf[arch] = []
	var arr: Array = buf[arch]
	var c := cos(rot) * sc
	var s := sin(rot) * sc
	# MultiMesh buffer layout: basis rows with origin as 4th column, then custom data
	arr.append_array([c, 0.0, s, p.x, 0.0, sc, 0.0, p.y, -s, 0.0, c, p.z,
		char_h / sc, tint, scorch, sc])


static func _count(expected: float, sd: int) -> int:
	var n := int(expected)
	if _h01(sd) < expected - n:
		n += 1
	return n


static func _h01(x: int) -> float:
	x = (x ^ (x >> 16)) * 0x45d9f3b
	x = (x ^ (x >> 16)) * 0x45d9f3b
	x = x ^ (x >> 16)
	return float(x & 0xFFFFFF) / 16777216.0
