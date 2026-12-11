class_name FireSim
extends Node
## Drives the GPU fire spread (shaders/fire_sim.glsl) on the main RenderingDevice,
## so its arrival-time and fire-info textures can be drawn directly by the
## terrain and tree shaders (global uniforms fire_t / fire_info / fire_coarse).
## A small stats buffer is read back a few times a second for the HUD, the
## flame and smoke effects, and to keep the dispatch box around the fire.

signal stats_updated
signal area_ready(rect: Rect2i, cells: PackedByteArray)

const CO := 20
const FRONT_CAP := 16384
const PLUME_CAP := 4096
const HEADER := 16
const QUERY_CAP := 16
const QUERY_AT := HEADER + FRONT_CAP * 2 + PLUME_CAP * 2
const BREACH_AT := QUERY_AT + QUERY_CAP * 4   # running total of cells burnt through retardant, last one
const STATS_N := BREACH_AT + 2
const AREA_MAX := 640            # cells a side for a containment check
const LINE_I := 5000.0
const SPEEDS := [0.0, 1.0, 5.0, 30.0, 120.0]
const SPOT_RATE := 0.5          # ember attempts / min from a fully burning 200 m cell
const WIN_FOREST := 7200.0      # s a burnt forest cell can still re-light neighbours (logs, stumps)
const WIN_GRASS := 600.0
const READ_EVERY := 0.2         # s real time between readbacks
const NEVER := 1e9

var data: TerrainData
var weather: Weather
var rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _uset: RID
var _t: RID
var _info: RID
var _fuel: RID
var _h: RID
var _coarse_img: RID
var _lut: RID
var _coarse: RID
var _stats: RID
var _line: RID
var _origin: RID
var _query: RID
var _area: RID
var _wet: RID
var tex_t := Texture2DRD.new()
var tex_info := Texture2DRD.new()
var tex_coarse := Texture2DRD.new()
var tex_wet := Texture2DRD.new()
var W := 0
var H := 0
var CW := 0
var CH := 0
var lut_rows: Dictionary = {}   # fuel code -> [wrf, moist, canopy, grass, bark kind, grazed]
var fuel_bytes: PackedByteArray

var t_now := 0.0               # sim seconds since Weather.START_HOUR on day 1
var speed_i := 2
var turbo_to := -1.0           # debug: run flat out until this sim time
var w: Dictionary = {}         # current weather
var active := false            # anything burning or able to re-light
var _box := Rect2i()           # cells holding fire so far
var _pending: Array = []       # [cell, radius] ignitions waiting for the render thread
var _ops: Array = []           # [mode, rect, p0, floats] line / put-out jobs for the render thread
var _query_pos := PackedFloat32Array()
var _area_req := Rect2i()
var _area_busy := false
var _reset := false
var _reset_lines := false
var _since_read := 0.0
var _spot_acc := 0.0
var _reading := false
var _step := 0
var _read_t := 0.0             # sim time of the last stats pass
var _last_sim_read := 0.0
var _front_target := 6000.0

# results of the last readback
var burning := 0
var burnt_cells := 0
var max_intensity := 0.0
var spots := 0
var ret_breaches := 0             # cells the fire has burnt into through retardant
var last_breach := Vector2i(-1, -1)
var last_spot := Vector2i(-1, -1)
var _breach_raw := -1
var front := PackedInt32Array()   # pairs: x | y<<16, flame*10 | (I/10)<<16
var plumes := PackedInt32Array()  # pairs: cx | cy<<16, sum(I)/100
var read_time := 0.0              # sim time the arrays belong to
var first_ignition := -1.0
var debug_flags := 0              # 1 = ignore slope, 2 = water never dries, 4 = no embers, 8 = no terrain wind shelter (old model)
var crew_q: Array = []            # per queried crew member: {near (m), hot (kW/m), burnt, burning}


func setup(d: TerrainData, wx: Weather) -> void:
	data = d
	weather = wx
	W = d.width
	H = d.height
	CW = (W + CO - 1) / CO
	CH = (H + CO - 1) / CO
	fuel_bytes = FileAccess.get_file_as_bytes("res://data/grid/fuel.rgba8")
	_build_lut_rows()
	w = weather.at(t_now)
	rd = RenderingServer.get_rendering_device()
	RenderingServer.call_on_render_thread(_init_gpu)
	await RenderingServer.frame_post_draw
	tex_t.texture_rd_rid = _t
	tex_info.texture_rd_rid = _info
	tex_coarse.texture_rd_rid = _coarse_img
	tex_wet.texture_rd_rid = _wet
	RenderingServer.global_shader_parameter_set("fire_wet", tex_wet)
	RenderingServer.global_shader_parameter_set("fire_t", tex_t)
	RenderingServer.global_shader_parameter_set("fire_info", tex_info)
	RenderingServer.global_shader_parameter_set("fire_coarse", tex_coarse)
	RenderingServer.global_shader_parameter_set("fire_map", Vector4(d.cell, W, H, CO))
	RenderingServer.global_shader_parameter_set("fire_on", true)


func _build_lut_rows() -> void:
	var kinds := {"none": 0, "stringy": 1, "ribbon": 2}
	for code in data.fuel_meta.types:
		var t: Dictionary = data.fuel_meta.types[code]
		lut_rows[int(code)] = [float(t.wrf), float(t.moist_pct), float(t.canopy_m), 1.0 if t.grass else 0.0,
			float(kinds.get(t.bark_kind, 0)), 1.0 if int(code) == 20 else 0.0]


# ---------------------------------------------------------------- GPU setup

func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set("fire_on", false)
	if rd == null or not _uset.is_valid():
		return
	for t in [tex_t, tex_info, tex_coarse, tex_wet]:
		t.texture_rd_rid = RID()
	for r in [_uset, _pipeline, _shader, _t, _info, _fuel, _h, _coarse_img, _lut, _coarse, _stats, _line, _origin, _query, _area, _wet]:
		if r.is_valid():
			rd.free_rid(r)


func _init_gpu() -> void:
	var sf: RDShaderFile = load("res://shaders/fire_sim.glsl")
	_shader = rd.shader_create_from_spirv(sf.get_spirv())
	_pipeline = rd.compute_pipeline_create(_shader)
	var never := PackedFloat32Array()
	never.resize(W * H)
	never.fill(NEVER)
	var usage := (RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
	_t = _tex(W, H, RenderingDevice.DATA_FORMAT_R32_SFLOAT, usage, never.to_byte_array())
	var zero := PackedByteArray()
	zero.resize(W * H * 4)
	_info = _tex(W, H, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, usage, zero)
	_fuel = _tex(W, H, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, usage, fuel_bytes)
	_h = _tex(W, H, RenderingDevice.DATA_FORMAT_R32_SFLOAT, usage, data.heights.to_byte_array())
	var cz := PackedByteArray()
	cz.resize(CW * CH * 8)
	_coarse_img = _tex(CW, CH, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, usage, cz)
	var z1 := PackedByteArray()
	z1.resize(W * H)
	_line = _tex(W, H, RenderingDevice.DATA_FORMAT_R8_UNORM, usage, z1)
	_origin = _tex(W, H, RenderingDevice.DATA_FORMAT_R32_SFLOAT, usage, zero)
	var z16 := PackedByteArray()
	z16.resize(W * H * 16)
	_wet = _tex(W, H, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, usage, z16)
	_query = rd.storage_buffer_create(QUERY_CAP * 16)
	_area = rd.storage_buffer_create(AREA_MAX * AREA_MAX * 4)

	var lut := PackedFloat32Array()
	lut.resize(256 * 8)
	for code in lut_rows:
		var r: Array = lut_rows[code]
		for i in 6:
			lut[code * 8 + i] = r[i]
	_lut = rd.storage_buffer_create(lut.size() * 4, lut.to_byte_array())
	_coarse = rd.storage_buffer_create(CW * CH * 8 * 4)
	_stats = rd.storage_buffer_create(STATS_N * 4)

	var us: Array[RDUniform] = []
	for pair in [[0, _t], [1, _info], [2, _fuel], [3, _h], [7, _coarse_img], [8, _line], [9, _origin], [12, _wet]]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u.binding = pair[0]
		u.add_id(pair[1])
		us.append(u)
	for pair in [[4, _lut], [5, _coarse], [6, _stats], [10, _query], [11, _area]]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = pair[0]
		u.add_id(pair[1])
		us.append(u)
	_uset = rd.uniform_set_create(us, _shader, 0)


func _tex(tw: int, th: int, fmt_id: int, usage: int, bytes: PackedByteArray) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = tw
	fmt.height = th
	fmt.format = fmt_id
	fmt.usage_bits = usage
	return rd.texture_create(fmt, RDTextureView.new(), [bytes])


# ---------------------------------------------------------------- control

func speed() -> float:
	return SPEEDS[speed_i]


func ignite_at(p: Vector3, radius_cells := 2) -> void:
	var c := data.cell_of(p)
	if not data.in_map(c):
		return
	_pending.append([c, radius_cells])
	if not active:
		_last_sim_read = t_now
		_read_t = t_now
	if first_ignition < 0.0:
		first_ignition = t_now
	_box = Rect2i(c, Vector2i.ONE) if not active and _box.size == Vector2i.ZERO else _box.merge(Rect2i(c, Vector2i.ONE))
	active = true


func paint_line(a: Vector3, b: Vector3, hold_kw: float, half_width_m := 7.5) -> void:
	## Control line from a to b: fire can only cross where it burns hotter than hold_kw.
	var ca := Vector2(a.x, a.z) / data.cell
	var cb := Vector2(b.x, b.z) / data.cell
	var hw := half_width_m / data.cell
	var r := Rect2i(Vector2i(floori(minf(ca.x, cb.x) - hw - 1), floori(minf(ca.y, cb.y) - hw - 1)), Vector2i.ZERO)
	r.end = Vector2i(ceili(maxf(ca.x, cb.x) + hw + 1), ceili(maxf(ca.y, cb.y) + hw + 1))
	r = r.intersection(Rect2i(0, 0, W, H))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var fl := PackedFloat32Array([ca.x, ca.y, cb.x, cb.y, hw, hold_kw])
	fl.resize(16)
	_ops.append([5, r, 0, fl])


func water_drop(a: Vector3, b: Vector3, half_width_m: float, litres_m2: float, knock_kw: float, retardant := false) -> void:
	## A bucket or tank drop laid from a to b: knocks down flames up to knock_kw
	## (for a full drop) and wets the fuel, which slows spread until it dries.
	## Retardant also leaves salts on the fuel that keep slowing spread for hours.
	var ca := Vector2(a.x, a.z) / data.cell
	var cb := Vector2(b.x, b.z) / data.cell
	var hw := half_width_m / data.cell
	var r := Rect2i(Vector2i(floori(minf(ca.x, cb.x) - hw - 1), floori(minf(ca.y, cb.y) - hw - 1)), Vector2i.ZERO)
	r.end = Vector2i(ceili(maxf(ca.x, cb.x) + hw + 1), ceili(maxf(ca.y, cb.y) + hw + 1))
	r = r.intersection(Rect2i(0, 0, W, H))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var fl := PackedFloat32Array([t_now, ca.x, ca.y, cb.x, cb.y, hw, litres_m2, knock_kw, 1.0 if retardant else 0.0])
	fl.resize(16)
	_ops.append([9, r, 0, fl])
	if not active:
		_last_sim_read = t_now


func put_out(p: Vector3, radius_cells: int, limit_kw: float) -> void:
	## Crew knocks down burning edges within the disc that burn below limit_kw.
	var c := data.cell_of(p)
	if not data.in_map(c):
		return
	var fl := PackedFloat32Array([t_now, 0, 0, 0, 0, limit_kw])
	fl.resize(16)
	_ops.append([6, Rect2i(c - Vector2i(radius_cells, radius_cells), Vector2i.ONE * (radius_cells * 2 + 1)), radius_cells, fl])


func set_query(points: Array) -> void:
	## Crew member positions to check for nearby fire (results in crew_q after a readback).
	_query_pos = PackedFloat32Array()
	_query_pos.resize(QUERY_CAP * 4)
	for i in mini(points.size(), QUERY_CAP):
		var p: Vector3 = points[i]
		if p == Vector3.INF:
			continue
		_query_pos[i * 4] = floorf(p.x / data.cell)
		_query_pos[i * 4 + 1] = floorf(p.z / data.cell)
		_query_pos[i * 4 + 2] = 1.0


func request_area(r: Rect2i) -> bool:
	## Snapshot of containment status (see shader mode 8) for a region; answers with area_ready.
	if _area_busy:
		return false
	r = r.intersection(Rect2i(0, 0, W, H))
	r.size = r.size.min(Vector2i(AREA_MAX, AREA_MAX))
	if r.size.x <= 0 or r.size.y <= 0:
		return false
	_area_req = r
	_area_busy = true
	return true


func is_fire_cell(c: Vector2i) -> bool:
	## Burnable fuel in the cell (CPU copy of the fuel grid).
	if not data.in_map(c):
		return false
	var i := (c.y * W + c.x) * 4
	return fuel_bytes[i + 3] != 0 and fuel_bytes[i] > 0


func reset_fire(clear_lines := true) -> void:
	_reset = true
	_reset_lines = clear_lines
	_pending.clear()
	_ops.clear()
	crew_q = []
	_box = Rect2i()
	active = false
	first_ignition = -1.0
	burning = 0
	burnt_cells = 0
	max_intensity = 0.0
	spots = 0
	ret_breaches = 0
	_breach_raw = -1
	last_breach = Vector2i(-1, -1)
	last_spot = Vector2i(-1, -1)
	front = PackedInt32Array()
	plumes = PackedInt32Array()
	stats_updated.emit()


func set_time(t: float) -> void:
	t_now = t
	w = weather.at(t_now)


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	var sim_dt := delta * speed()
	var steps := 1
	var step_dt := sim_dt
	if turbo_to > t_now and turbo_to - t_now < 0.05:
		t_now = turbo_to   # float rounding can leave a sliver the steps below never close
	if turbo_to > t_now:
		steps = 40
		step_dt = minf(4.0, (turbo_to - t_now) / steps)
	elif sim_dt > 4.0:
		steps = int(ceil(sim_dt / 4.0))
		step_dt = sim_dt / steps
	var jobs := []
	for i in steps:
		t_now += step_dt
		w = weather.at(t_now)
		jobs.append(_pc_floats(step_dt))
	RenderingServer.global_shader_parameter_set("fire_now", t_now)

	_since_read += delta
	var want_read := active and not _reading and (_since_read >= READ_EVERY or turbo_to > t_now)
	if not (active or _reset or not _pending.is_empty() or not _ops.is_empty() or _area_busy):
		return
	var region := _region() if active or not _pending.is_empty() else Rect2i()
	var ign := _pending.duplicate()
	_pending.clear()
	var ops := _ops.duplicate()
	_ops.clear()
	var area := Rect2i()
	if _area_busy and _area_req.size.x > 0:
		area = _area_req
		_area_req = Rect2i()
	var do_reset := _reset
	var do_lines := _reset_lines
	_reset = false
	var spot_dt := 0.0
	if want_read:
		_since_read = 0.0
		_reading = true
		spot_dt = t_now - _read_t if debug_flags & 4 == 0 else 0.0
		_read_t = t_now
	var p := 1.0 if burning <= 0 else clampf(_front_target / float(burning), 0.0, 1.0)
	var qp := _query_pos.duplicate() if want_read else PackedFloat32Array()
	RenderingServer.call_on_render_thread(_gpu.bind(jobs, region, ign, do_reset, want_read, spot_dt, p, ops, area, do_lines, qp))


func _region() -> Rect2i:
	## Fire so far plus room for it to grow before the next readback lands.
	var grow := int(ceil((6.0 * maxf(t_now - _last_sim_read, 30.0) + 300.0) / data.cell))
	var r := _box.grow(grow)
	return r.intersection(Rect2i(0, 0, W, H))


func _pc_floats(dt: float) -> PackedFloat32Array:
	var to := deg_to_rad(w.dir + 180.0)
	var sun := clampf(sin(PI * (fmod(w.hour, 24.0) - 7.0) / 13.0), 0.0, 1.0)
	return PackedFloat32Array([t_now, 0.0, w.wind, sin(to),
		-cos(to), w.temp, w.dew, w.df,
		w.curing, Weather.H_REF, sun, 1.0,
		SPOT_RATE, data.cell, WIN_FOREST, WIN_GRASS])


func _push(cl: int, mode: int, r: Rect2i, p0: int, fl: PackedFloat32Array) -> void:
	var ints := PackedInt32Array([mode, r.position.x, r.position.y, r.size.x, r.size.y, p0, _step, debug_flags])
	var bytes := ints.to_byte_array()
	bytes.append_array(fl.to_byte_array())
	rd.compute_list_set_push_constant(cl, bytes, bytes.size())


func _gpu(jobs: Array, region: Rect2i, ign: Array, do_reset: bool, read: bool, spot_dt: float, sample_p: float,
		ops: Array, area: Rect2i, do_lines: bool, qp: PackedFloat32Array) -> void:
	var full := Rect2i(0, 0, W, H)
	if read and qp.size() > 0:
		rd.buffer_update(_query, 0, qp.size() * 4, qp.to_byte_array())
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	rd.compute_list_bind_uniform_set(cl, _uset, 0)
	var first: PackedFloat32Array = jobs[0]
	if do_reset:
		_push(cl, 4, full, 1 if do_lines else 0, first)
		rd.compute_list_dispatch(cl, ceili(W / 16.0), ceili(H / 16.0), 1)
		rd.compute_list_add_barrier(cl)
	for it in ign:
		var c: Vector2i = it[0]
		var rad: int = it[1]
		var box := Rect2i(c - Vector2i(rad, rad), Vector2i(rad * 2 + 1, rad * 2 + 1))
		_push(cl, 3, box, rad, first)
		rd.compute_list_dispatch(cl, 1, 1, 1)
		rd.compute_list_add_barrier(cl)
	for op in ops:
		var r: Rect2i = op[1]
		var fl: PackedFloat32Array = op[3]
		if op[0] == 6 or op[0] == 9:
			fl = fl.duplicate()
			fl[0] = first[0]
		_push(cl, op[0], r, op[2], fl)
		rd.compute_list_dispatch(cl, ceili(r.size.x / 16.0), ceili(r.size.y / 16.0), 1)
		rd.compute_list_add_barrier(cl)
	if area.size.x > 0:
		_push(cl, 8, area, 0, jobs[jobs.size() - 1])
		rd.compute_list_dispatch(cl, ceili(area.size.x / 16.0), ceili(area.size.y / 16.0), 1)
		rd.compute_list_add_barrier(cl)
	if region.size.x > 0 and region.size.y > 0:
		var gx := ceili(region.size.x / 16.0)
		var gy := ceili(region.size.y / 16.0)
		for fl: PackedFloat32Array in jobs:
			for pass_i in 3:
				_step += 1
				_push(cl, 0, region, 0, fl)
				rd.compute_list_dispatch(cl, gx, gy, 1)
				rd.compute_list_add_barrier(cl)
		if read:
			rd.compute_list_end()
			rd.buffer_clear(_coarse, 0, CW * CH * 8 * 4)
			rd.buffer_clear(_stats, 0, HEADER * 4)
			cl = rd.compute_list_begin()
			rd.compute_list_bind_compute_pipeline(cl, _pipeline)
			rd.compute_list_bind_uniform_set(cl, _uset, 0)
			var last: PackedFloat32Array = jobs[jobs.size() - 1].duplicate()
			last[1] = spot_dt
			last[11] = sample_p
			_step += 1
			_push(cl, 1, region, 0, last)
			rd.compute_list_dispatch(cl, gx, gy, 1)
			rd.compute_list_add_barrier(cl)
			_push(cl, 2, full, 0, last)
			rd.compute_list_dispatch(cl, ceili(CW / 16.0), ceili(CH / 16.0), 1)
			rd.compute_list_add_barrier(cl)
			_push(cl, 7, full, 0, last)
			rd.compute_list_dispatch(cl, 1, 1, 1)
	rd.compute_list_end()
	if read:
		var sim_t: float = jobs[jobs.size() - 1][0]
		rd.buffer_get_data_async(_stats, _on_stats.bind(sim_t), 0, STATS_N * 4)
	if area.size.x > 0:
		rd.buffer_get_data_async(_area, _on_area.bind(area), 0, area.size.x * area.size.y * 4)


func _on_area(bytes: PackedByteArray, r: Rect2i) -> void:
	_apply_area.call_deferred(bytes, r)


func _apply_area(bytes: PackedByteArray, r: Rect2i) -> void:
	_area_busy = false
	var u := bytes.to_int32_array()
	var cells := PackedByteArray()
	cells.resize(u.size())
	for i in u.size():
		cells[i] = u[i]
	area_ready.emit(r, cells)


func _on_stats(bytes: PackedByteArray, sim_t: float) -> void:
	_apply_stats.call_deferred(bytes.to_int32_array(), sim_t)


func _apply_stats(u: PackedInt32Array, sim_t: float) -> void:
	_reading = false
	_last_sim_read = sim_t
	if _reset or first_ignition < 0.0:
		return
	burning = u[0]
	burnt_cells = u[5]
	max_intensity = u[7] * 10.0
	spots += u[9]
	if u[9] > 0:
		last_spot = Vector2i(u[13] & 0xFFFF, (u[13] >> 16) & 0xFFFF)
	var raw := u[BREACH_AT]
	if _breach_raw < 0 or raw < _breach_raw:
		_breach_raw = raw            # first read since a reset: baseline
	elif raw > _breach_raw:
		ret_breaches += raw - _breach_raw
		_breach_raw = raw
		last_breach = Vector2i(u[BREACH_AT + 1] & 0xFFFF, (u[BREACH_AT + 1] >> 16) & 0xFFFF)
	if u[5] > 0:
		var b := Rect2i(65535 - u[1], 65535 - u[2], 0, 0)
		b.end = Vector2i(u[3] + 1, u[4] + 1)
		_box = b if _box.size == Vector2i.ZERO else _box.merge(b)
	var nf := mini(u[6], FRONT_CAP)
	front = u.slice(HEADER, HEADER + nf * 2)
	var np := mini(u[10], PLUME_CAP)
	plumes = u.slice(HEADER + FRONT_CAP * 2, HEADER + FRONT_CAP * 2 + np * 2)
	read_time = sim_t
	crew_q = []
	for i in QUERY_CAP:
		var near := u[QUERY_AT + i * 4]
		crew_q.append({"near": near if near < 999 else 1e9, "hot": u[QUERY_AT + i * 4 + 1] * 10.0,
			"burnt": (u[QUERY_AT + i * 4 + 2] & 1) != 0, "burning": (u[QUERY_AT + i * 4 + 2] & 2) != 0})
	# out when nothing can re-light (and no ignition is queued)
	if u[8] == 0 and _pending.is_empty():
		active = false
	stats_updated.emit()


func burnt_ha() -> float:
	return burnt_cells * data.cell * data.cell / 10000.0


# ---------------------------------------------------------------- CPU twin of the shader's head-fire maths

func shelter(c: Vector2i, hc: float) -> float:
	## CPU twin of the shader's shelter(): fraction of the open wind reaching the fuel.
	if debug_flags & 8:
		return 1.0
	var to := deg_to_rad(w.dir + 180.0)
	var up := -Vector2(sin(to), -cos(to))
	var sx := -90.0
	for d in [30.0, 60.0, 100.0, 160.0, 240.0, 350.0]:
		var q := Vector2i((Vector2(c) + up * d / data.cell).round()).clamp(Vector2i.ZERO, Vector2i(W - 1, H - 1))
		sx = maxf(sx, rad_to_deg(atan((data.heights[q.y * W + q.x] - hc) / d)))
	return clampf(1.0 - 0.035 * sx, 0.3, 1.1)


func predict(c: Vector2i) -> Dictionary:
	## Head fire if fire arrived at this cell now (flat ground, with the wind).
	if not data.in_map(c):
		return {}
	var i := (c.y * W + c.x) * 4
	var code := fuel_bytes[i + 3]
	var ws := fuel_bytes[i] / 10.0
	var we := fuel_bytes[i + 1] / 10.0
	var wb := fuel_bytes[i + 2] / 10.0
	if code == 0 or ws <= 0.05 or not lut_rows.has(code):
		return {"burns": false}
	var L: Array = lut_rows[code]
	var hc := data.heights[c.y * W + c.x]
	var T: float = w.temp - 0.0065 * (hc - Weather.H_REF)
	var dew := minf(w.dew, T - 0.5)
	var rh := Weather.rh_from(T, dew)
	var sh := shelter(c, hc)
	var U: float = w.wind * sh
	var out := {"burns": true, "shelter": sh, "temp": T, "rh": rh, "grass": L[3] > 0.5}
	var ros: float
	var wtot: float
	if L[3] > 0.5:
		var mf: float = 9.575 - 0.19625 * T + 0.1356 * rh + L[1]
		var phim: float = exp(-0.108 * mf) if mf < 12.0 else (0.684 - 0.0342 * mf if U <= 10.0 else 0.547 - 0.0228 * mf)
		phim = maxf(phim, 0.0)
		var cur: float = w.curing - (15.0 if code == 16 else 0.0)
		var phic: float = 1.036 / (1.0 + 103.989 * exp(-0.0996 * (cur - 20.1)))
		var r: float
		if ws < 1.5:
			r = 0.055 + 0.184 * U if U < 5.0 else 0.55 + 0.357 * pow(U - 5.0, 0.844)
		elif L[5] > 0.5 or ws < 4.0:
			r = 0.054 + 0.209 * U if U < 5.0 else 1.1 + 0.715 * pow(U - 5.0, 0.844)
		else:
			r = 0.054 + 0.269 * U if U < 5.0 else 1.4 + 0.838 * pow(U - 5.0, 0.844)
		ros = r * phim * phic
		wtot = ws
		out.moisture = mf
	else:
		var V: float = minf(U * 3.0 / maxf(L[0], 0.5), 70.0)
		var f: float = Weather.ffdi(T, rh, V, w.df) * exp(-0.1035 * L[1])
		var fh0: float = 13.0 * 0.0012 * f * ws + 0.24 * ws - 2.0
		var avail: float = clampf(fh0 - 1.0, 0.0, 1.0)
		var wf: float = ws + avail * we
		wtot = wf + avail * wb
		ros = 0.0 if f < 1.0 else 0.0012 * f * wf
		out.ffdi = f
	var I: float = 18600.0 * wtot * 0.1 * ros / 3.6
	out.ros = ros
	out.fuel = wtot
	out.intensity = I
	out.flame = 0.0775 * pow(I, 0.46) if L[3] > 0.5 else maxf(13.0 * ros + 0.24 * wtot - 2.0, 0.0)
	return out


# ---------------------------------------------------------------- debug

func read_arrival() -> PackedFloat32Array:
	## Arrival-time grid (testing).
	var got := []
	RenderingServer.call_on_render_thread(func(): got.append(rd.texture_get_data(_t, 0)))
	await RenderingServer.frame_post_draw
	return got[0].to_float32_array() if got.size() > 0 else PackedFloat32Array()


func debug_png(path: String) -> void:
	## Arrival-time map of the fire's box: hourly bands, black hour lines, flames white.
	var got := []
	RenderingServer.call_on_render_thread(func(): got.append(rd.texture_get_data(_t, 0)); got.append(rd.texture_get_data(_info, 0)); got.append(rd.texture_get_data(_wet, 0)))
	await RenderingServer.frame_post_draw
	if got.size() < 3:
		return
	var tt: PackedFloat32Array = got[0].to_float32_array()
	var inf: PackedByteArray = got[1]
	var wet: PackedFloat32Array = got[2].to_float32_array()
	var b := _box.grow(40).intersection(Rect2i(0, 0, W, H))
	var img := Image.create(b.size.x, b.size.y, false, Image.FORMAT_RGB8)
	var t0 := first_ignition
	for y in b.size.y:
		for x in b.size.x:
			var cx := b.position.x + x
			var cy := b.position.y + y
			var i := cy * W + cx
			var t := tt[i]
			var hgt := data.heights[i]
			var shade := 0.35 + 0.4 * clampf((hgt - data.min_h) / (data.max_h - data.min_h), 0.0, 1.0)
			var col := Color(shade, shade, shade)
			if fuel_bytes[i * 4 + 3] == 0:
				col = Color(0.2, 0.3, 0.6)
			if t <= t_now:
				var hrs := (t - t0) / 3600.0
				col = Color.from_hsv(fposmod(0.15 - hrs * 0.07, 1.0), 0.8, 0.95)
				if fposmod(hrs, 1.0) < 0.04:
					col = Color(0, 0, 0)
				if t_now - t < 120.0:
					col = Color(1, 1, 1)
			var wl := wet[i * 4] - (t_now - wet[i * 4 + 1]) * (0.0 if debug_flags & 2 else 0.0004)
			if wet[i * 4 + 2] > 0.05:
				col = col.lerp(Color(0.1, 0.9, 0.3), clampf(0.3 + wet[i * 4 + 2] * 0.4, 0.0, 0.85))   # green: stands out from the fire's hour bands
			elif wl > 0.05:
				col = col.lerp(Color(0.1, 0.45, 1.0), clampf(0.3 + wl * 0.4, 0.0, 0.85))
				if inf[i * 4 + 3] & 2:
					col = Color(1, 0, 1)
			img.set_pixel(x, y, col)
	img.save_png(path)
	print("fire map saved: ", path, " box ", b)
