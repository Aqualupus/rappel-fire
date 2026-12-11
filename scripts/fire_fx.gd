class_name FireFx
extends Node3D
## Basic 3D fire: flame billboards on burning cells near the camera and smoke
## columns rising from each burning 200 m cell, bent over by the wind.
## Positions come from FireSim's readback (front list and plume list).

const PTS := 64                 # points textures are PTS x PTS
const FLAME_RANGE := 3500.0     # m from the camera to draw flames
var detail := 1.0               # graphics setting: share of the particles drawn

var main: Node
var sim: FireSim
var data: TerrainData
var flames: GPUParticles3D
var smoke: GPUParticles3D
var flame_mat: ShaderMaterial
var smoke_mat: ShaderMaterial
var flame_img := Image.create(PTS, PTS, false, Image.FORMAT_RGBAF)
var smoke_img := Image.create(PTS, PTS, false, Image.FORMAT_RGBAF)
var flame_tex: ImageTexture
var smoke_tex: ImageTexture
var smoke_draw: ShaderMaterial


func setup(m: Node) -> void:
	main = m
	sim = m.fire
	data = m.data
	flame_tex = ImageTexture.create_from_image(flame_img)
	smoke_tex = ImageTexture.create_from_image(smoke_img)
	var sz := data.size_m()
	var aabb := AABB(Vector3(-2000, data.min_h - 500, -2000), Vector3(sz.x + 4000, 14000, sz.y + 4000))

	flame_mat = ShaderMaterial.new()
	flame_mat.shader = load("res://shaders/flame_particles.gdshader")
	flame_mat.set_shader_parameter("points", flame_tex)
	flames = _particles(16000, 1.1, flame_mat, "res://shaders/flame.gdshader", Vector2(1, 1), aabb)

	smoke_mat = ShaderMaterial.new()
	smoke_mat.shader = load("res://shaders/smoke_particles.gdshader")
	smoke_mat.set_shader_parameter("points", smoke_tex)
	smoke = _particles(9000, 60.0, smoke_mat, "res://shaders/smoke.gdshader", Vector2(1, 1), aabb)
	smoke_draw = (smoke.draw_pass_1 as QuadMesh).material
	var nt := NoiseTexture2D.new()
	nt.width = 256
	nt.height = 256
	nt.seamless = true
	nt.generate_mipmaps = true
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_VALUE_CUBIC
	fn.frequency = 8.0 / 256.0
	fn.fractal_octaves = 4
	fn.fractal_lacunarity = 2.1
	nt.noise = fn
	smoke_draw.set_shader_parameter("noise_tex", nt)
	sim.stats_updated.connect(_refresh)


func _particles(n: int, life: float, pm: ShaderMaterial, draw_shader: String, size: Vector2, aabb: AABB) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = n
	p.lifetime = life
	p.preprocess = 0.0
	p.local_coords = false
	p.process_material = pm
	p.visibility_aabb = aabb
	p.emitting = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := QuadMesh.new()
	q.size = size
	var dm := ShaderMaterial.new()
	dm.shader = load(draw_shader)
	q.material = dm
	p.draw_pass_1 = q
	add_child(p)
	return p


func set_daylight(v: float) -> void:
	smoke_draw.set_shader_parameter("daylight", v)


func _refresh() -> void:
	var cam: Vector3 = main.rig.cam.global_position
	var w: Dictionary = sim.w
	var to := deg_to_rad(w.dir + 180.0)
	var wind: Vector2 = Vector2(sin(to), -cos(to)) * (w.wind / 3.6)

	# --- flames: burning cells within range of the camera, nearest first if too many
	var f := sim.front
	var n := f.size() / 2
	var picks: Array = []
	var r2 := FLAME_RANGE * FLAME_RANGE
	for i in n:
		var xy := f[i * 2]
		var x := (xy & 0xffff) * data.cell + data.cell * 0.5
		var z := ((xy >> 16) & 0xffff) * data.cell + data.cell * 0.5
		var dx := x - cam.x
		var dz := z - cam.z
		var d2 := dx * dx + dz * dz
		if d2 < r2:
			picks.append([d2, x, z, (f[i * 2 + 1] & 0xffff) / 10.0])
	if picks.size() > PTS * PTS:
		picks.sort_custom(func(a, b): return a[0] < b[0])
		picks.resize(PTS * PTS)
	for i in picks.size():
		var p: Array = picks[i]
		flame_img.set_pixel(i % PTS, i / PTS, Color(p[1], data.height_at(p[1], p[2]), p[2], p[3]))
	flame_tex.update(flame_img)
	flame_mat.set_shader_parameter("count", picks.size())
	flame_mat.set_shader_parameter("wind", wind)
	flames.emitting = picks.size() > 0
	flames.amount_ratio = clampf(picks.size() / 1200.0, 0.15, 1.0) * detail

	# --- smoke: one source per burning 200 m cell, strength from the heat output
	var pl := sim.plumes
	var np := mini(pl.size() / 2, PTS * PTS)
	var cs := data.cell * FireSim.CO
	var total := 0.0
	for i in np:
		var cxy := pl[i * 2]
		var x := ((cxy & 0xffff) + 0.5) * cs
		var z := (((cxy >> 16) & 0xffff) + 0.5) * cs
		var heat := pl[i * 2 + 1] * 100.0 * data.cell / 1000.0   # MW: sum of kW/m x 10 m of front
		total += heat
		smoke_img.set_pixel(i % PTS, i / PTS, Color(x, data.height_at(minf(x, data.size_m().x - 1), minf(z, data.size_m().y - 1)), z, heat))
	smoke_tex.update(smoke_img)
	smoke_mat.set_shader_parameter("count", np)
	smoke_mat.set_shader_parameter("wind", wind)
	smoke_mat.set_shader_parameter("cell", cs)
	smoke.emitting = np > 0
	smoke.amount_ratio = clampf(0.15 + np / 100.0, 0.15, 1.0) * detail


func debug_print() -> void:
	print("fx: flames count=%d emitting=%s ratio=%.2f | smoke count=%d emitting=%s ratio=%.2f" % [
		flame_mat.get_shader_parameter("count"), flames.emitting, flames.amount_ratio,
		smoke_mat.get_shader_parameter("count"), smoke.emitting, smoke.amount_ratio])
	if smoke_mat.get_shader_parameter("count") > 0:
		print("  smoke pt0 ", smoke_img.get_pixel(0, 0), " flame pt0 ", flame_img.get_pixel(0, 0))
