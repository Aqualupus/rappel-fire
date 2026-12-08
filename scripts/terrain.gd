class_name Terrain
extends Node3D
## Geometry-clipmap terrain: LEVELS nested square grids centred on the focus
## point, each twice the spacing of the last. Heights come from the 10 m DEM
## texture in the vertex shader; each level hides the area the finer level
## covers, and vertices morph to the coarser grid near a level's edge so the
## seams don't crack.

const LEVELS := 9          # 10 m .. 2560 m spacing
const N := 96              # half-size of each level in quads (even)

var data: TerrainData
var material: ShaderMaterial
var levels: Array[MeshInstance3D] = []
var focus := Vector3.ZERO

var overlay_mode := 0:
	set(v):
		overlay_mode = v
		if material: material.set_shader_parameter("overlay_mode", v)
var overlay_strength := 0.85:
	set(v):
		overlay_strength = v
		if material: material.set_shader_parameter("overlay_strength", v)
var contours := false:
	set(v):
		contours = v
		if material: material.set_shader_parameter("contours", v)
var grid_km := false:
	set(v):
		grid_km = v
		if material: material.set_shader_parameter("grid_km", v)


func setup(d: TerrainData) -> void:
	data = d
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/terrain.gdshader")
	material.set_shader_parameter("height_tex", d.height_tex)
	material.set_shader_parameter("cover_tex", d.cover_tex)
	material.set_shader_parameter("history_tex", d.history_tex)
	material.set_shader_parameter("fuel_lut", d.fuel_lut_tex)
	material.set_shader_parameter("mask_tex", d.mask_tex)
	material.set_shader_parameter("lines_tex", d.lines_tex)
	material.set_shader_parameter("detail_tex", _detail_texture())
	material.set_shader_parameter("map_cells", Vector2(d.width, d.height))
	material.set_shader_parameter("cell_m", d.cell)
	material.set_shader_parameter("base_h", d.min_h - 250.0)
	material.set_shader_parameter("level_n", float(N))
	var mesh := _grid_mesh(N)
	for l in LEVELS:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = material
		mi.extra_cull_margin = 100000.0  # vertex shader moves everything
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)
		levels.append(mi)
	_add_table()
	update_focus(d.centre())


func update_focus(p: Vector3) -> void:
	focus = p
	var inner := Vector4(1e9, 1e9, -1e9, -1e9)  # empty for the finest level
	for l in LEVELS:
		var s := data.cell * pow(2.0, l)
		var snap := s * 2.0
		var o := Vector2(round(p.x / snap) * snap, round(p.z / snap) * snap)
		var mi := levels[l]
		mi.set_instance_shader_parameter("level_scale", s)
		mi.set_instance_shader_parameter("level_origin", o)
		mi.set_instance_shader_parameter("inner_bounds", inner)
		inner = Vector4(o.x - N * s, o.y - N * s, o.x + N * s, o.y + N * s)


func _detail_texture() -> ImageTexture:
	## Four different seamless noises packed into RGBA, tiled at several scales in the shader.
	var size := 512
	var specs := [
		[FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.012, 5, FastNoiseLite.FRACTAL_FBM],
		[FastNoiseLite.TYPE_CELLULAR, 0.025, 3, FastNoiseLite.FRACTAL_FBM],
		[FastNoiseLite.TYPE_SIMPLEX, 0.02, 4, FastNoiseLite.FRACTAL_RIDGED],
		[FastNoiseLite.TYPE_PERLIN, 0.008, 5, FastNoiseLite.FRACTAL_FBM],
	]
	var chans: Array[PackedByteArray] = []
	for i in specs.size():
		var n := FastNoiseLite.new()
		n.seed = 17 + i * 31
		n.noise_type = specs[i][0]
		n.frequency = specs[i][1]
		n.fractal_octaves = specs[i][2]
		n.fractal_type = specs[i][3]
		var img := n.get_seamless_image(size, size, false, false, 0.1, true)
		img.convert(Image.FORMAT_L8)
		chans.append(img.get_data())
	var out := PackedByteArray()
	out.resize(size * size * 4)
	for p in size * size:
		out[p * 4] = chans[0][p]
		out[p * 4 + 1] = chans[1][p]
		out[p * 4 + 2] = chans[2][p]
		out[p * 4 + 3] = chans[3][p]
	var img := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, out)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func set_hover(c: Vector2i) -> void:
	material.set_shader_parameter("hover_cell", Vector2(c))


func _grid_mesh(n: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var side := 2 * n + 1
	for z in range(-n, n + 1):
		for x in range(-n, n + 1):
			verts.append(Vector3(x, 0, z))
	for z in 2 * n:
		for x in 2 * n:
			var a := z * side + x
			var b := a + 1
			var c := a + side
			var d := c + 1
			# alternate the diagonal so slopes don't streak in one direction
			if (x + z) % 2 == 0:
				idx.append_array([a, b, d, a, d, c])
			else:
				idx.append_array([a, b, c, b, d, c])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func _add_table() -> void:
	## The sand table the map sits on: a big timber slab under the diorama.
	var sz := data.size_m()
	var base := data.min_h - 250.0
	var table := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var margin := 2500.0
	bm.size = Vector3(sz.x + margin * 2, 400.0, sz.y + margin * 2)
	table.mesh = bm
	table.position = Vector3(sz.x * 0.5, base - 200.0 - 1.0, sz.y * 0.5)
	var tm := StandardMaterial3D.new()
	tm.albedo_color = Color(0.32, 0.21, 0.12)
	tm.roughness = 0.6
	table.material_override = tm
	add_child(table)
