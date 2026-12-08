extends Node3D
## Phase 1: the real Buller–Howqua terrain as a sand table you can zoom into,
## with planning overlays built from Victorian fuel and fire history data.
##
## Debug args (after `--`):
##   --shot=<png>             save a screenshot after things settle, then quit
##   --cam=x,z,dist,yaw,pitch camera (metres, degrees); yaw 0 = looking north
##   --overlay=N              start with overlay N (0-5)
##   --contours --grid        start with contours / 1 km grid on
##   --day=Extreme --seed=N   generated fire weather day (or a recorded day's file id, e.g. --day=2009-02-07_black_saturday)
##   --hour=H                 start the clock at this hour of day 1
##   --fire=x,z[;x,z]         light fires at these world positions
##   --ff=H                   fast-forward the sim H hours before the shot
##   --firemap=<png>          also save the arrival-time map of the fire

var data: TerrainData
var terrain: Terrain
var trees: TreeField
var rig: CamRig
var hud: Hud
var weather: Weather
var fire: FireSim
var fx: FireFx
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var daylight := 1.0
var args := {}


func _ready() -> void:
	_parse_args()
	data = TerrainData.new()
	data.load_all()

	_setup_world()
	terrain = Terrain.new()
	add_child(terrain)
	terrain.setup(data)
	trees = TreeField.new()
	add_child(trees)
	await trees.setup(data)

	weather = Weather.new()
	var dk: String = args.get("day", "Extreme")
	if dk in Weather.KINDS or not weather.load_csv(Weather.DIR + dk + ".txt"):
		weather.generate(dk if dk in Weather.KINDS else "Extreme", int(args.get("seed", 3)))
	fire = FireSim.new()
	add_child(fire)
	await fire.setup(data, weather)
	if args.has("hour"):
		fire.set_time((float(args.hour) - Weather.START_HOUR) * 3600.0)
	fx = FireFx.new()
	add_child(fx)
	fx.setup(self)

	rig = CamRig.new()
	add_child(rig)
	rig.setup(data)
	rig.moved.connect(_on_cam_moved)

	hud = Hud.new()
	add_child(hud)
	hud.setup(self)

	if args.has("cam"):
		var v: PackedFloat64Array = args.cam.split_floats(",")
		var p := Vector3(v[0], 0, v[1])
		p.y = data.height_at(p.x, p.z)
		rig.look_at_point(p, v[2], deg_to_rad(v[3]), deg_to_rad(v[4]))
	if args.has("overlay"):
		set_overlay(int(args.overlay))
	if args.has("contours"):
		terrain.contours = true
	if args.has("grid"):
		terrain.grid_km = true
	_on_cam_moved()
	if args.has("flat"):
		fire.debug_flags |= 1
	if args.has("fire"):
		for pt in str(args.fire).split(";"):
			var v: PackedFloat64Array = pt.split_floats(",")
			fire.ignite_at(Vector3(v[0], 0, v[1]))
	if args.has("shot"):
		_shoot(args.shot)


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else true


func _setup_world() -> void:
	env = Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sky_mat = sm
	sm.sky_top_color = Color(0.32, 0.50, 0.78)
	sm.sky_horizon_color = Color(0.74, 0.76, 0.78)
	sm.ground_horizon_color = Color(0.74, 0.76, 0.78)
	sm.ground_bottom_color = Color(0.25, 0.22, 0.20)
	sm.sun_angle_max = 20.0
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.9
	env.ssao_enabled = true
	env.ssao_radius = 2.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.70, 0.73, 0.78)
	env.fog_sun_scatter = 0.25
	env.fog_aerial_perspective = 0.3
	# only the hot fire glow blooms
	env.glow_enabled = true
	env.glow_hdr_threshold = 1.3
	env.glow_intensity = 0.6
	env.glow_bloom = 0.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	# summer afternoon sun from the north-west (southern hemisphere)
	sun.rotation_degrees = Vector3(-38.0, 140.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 8000.0
	add_child(sun)


func _on_cam_moved() -> void:
	if terrain == null or rig == null:
		return
	# keep the fine clipmap levels under the camera, not just the pivot
	var c := rig.cam.global_position
	terrain.update_focus(Vector3(c.x, 0, c.z).lerp(rig.pivot, 0.35))
	if trees: trees.update_view(c, rig.pivot)
	# haze: realistic at ground level, almost none over the sand table
	env.fog_density = clampf(0.00005 * 3000.0 / maxf(rig.dist, 300.0), 0.000004, 0.00015)
	sun.directional_shadow_max_distance = clampf(rig.dist * 4.0, 600.0, 120000.0)


func _process(_dt: float) -> void:
	if fire:
		_update_sun(fire.w.hour)


func _update_sun(hour: float) -> void:
	## Sun for the map's latitude in late January (AEDT, solar noon about 13:25).
	var lat := deg_to_rad(-37.15)
	var dec := deg_to_rad(-19.5)
	var ha := deg_to_rad(15.0 * (fmod(hour, 24.0) - 13.42))
	var east := -cos(dec) * sin(ha)
	var north := sin(dec) * cos(lat) - cos(dec) * sin(lat) * cos(ha)
	var up := sin(dec) * sin(lat) + cos(dec) * cos(lat) * cos(ha)
	var to_sun := Vector3(east, maxf(up, 0.02), -north).normalized()
	var day := smoothstep(-0.05, 0.18, up)
	daylight = smoothstep(-0.12, 0.1, up)
	var warm := 1.0 - smoothstep(0.05, 0.35, up)
	if up < -0.03:
		# after dark the same light becomes a dim, cool moon high in the north
		to_sun = Vector3(-0.3, 0.75, 0.55).normalized()
		sun.light_energy = 0.14
		sun.light_color = Color(0.62, 0.70, 0.95)
	else:
		sun.light_energy = 1.25 * day
		sun.light_color = Color(1.0, 0.95, 0.86).lerp(Color(1.0, 0.62, 0.35), warm)
	sun.global_transform.basis = Basis.looking_at(-to_sun, Vector3.UP if absf(to_sun.y) < 0.99 else Vector3.FORWARD)
	sky_mat.energy_multiplier = lerpf(0.04, 1.0, daylight)
	env.ambient_light_energy = lerpf(0.12, 0.35, daylight)
	RenderingServer.global_shader_parameter_set("daylight", daylight)
	env.fog_light_color = Color(0.70, 0.73, 0.78).lerp(Color(0.05, 0.06, 0.09), 1.0 - daylight)
	if fx:
		fx.set_daylight(daylight)


func new_day(kind: String) -> void:
	## kind: a generated rating from Weather.KINDS, or a recorded day's file path.
	if kind in Weather.KINDS or not weather.load_csv(kind):
		weather.generate(kind if kind in Weather.KINDS else "Extreme", randi() % 10000)
	fire.reset_fire()
	fire.set_time(0.0)


func set_overlay(n: int) -> void:
	terrain.overlay_mode = n
	if hud: hud.refresh_overlay()


func _print_fire() -> void:
	var w := fire.w
	print("fire @ %s day %d: %.0f ha burnt, %d burning cells, max %.0f kW/m, %d spot fires | %.0fC RH %.0f%% %s %.0f km/h FFDI %.0f" % [
		Weather.clock(w.hour), w.day, fire.burnt_ha(), fire.burning, fire.max_intensity, fire.spots,
		w.temp, w.rh, Weather.compass(w.dir), w.wind, w.ffdi])


func _shoot(path: String) -> void:
	for i in 30:
		await get_tree().process_frame
	var guard := 0
	while not trees.is_settled() and guard < 3000:
		await get_tree().process_frame
		guard += 1
	print("trees: ", trees.trees_total, " in ", trees.tiles.size(), " tiles")
	if args.has("ff"):
		var t0 := Time.get_ticks_msec()
		fire.turbo_to = fire.t_now + float(args.ff) * 3600.0
		while fire.t_now < fire.turbo_to:
			await get_tree().process_frame
		for i in 10:
			await get_tree().process_frame
		print("fast-forward %.1f h in %d ms" % [float(args.ff), Time.get_ticks_msec() - t0])
		_print_fire()
	if args.has("camfire") and fire.front.size() > 0:
		# aim at the tallest flames
		var v: PackedFloat64Array = str(args.camfire).split_floats(",")
		var acc := Vector2.ZERO
		var tallest := -1
		for i in fire.front.size() / 2:
			var fh := fire.front[i * 2 + 1] & 0xffff
			if fh > tallest:
				tallest = fh
				var xy := fire.front[i * 2]
				acc = Vector2(xy & 0xffff, (xy >> 16) & 0xffff) * data.cell
		rig.look_at_point(Vector3(acc.x, data.height_at(acc.x, acc.y), acc.y), v[0], deg_to_rad(v[1]), deg_to_rad(v[2]))
		_on_cam_moved()
		for i in 30:
			await get_tree().process_frame
	if args.has("firemap"):
		await fire.debug_png(args.firemap)
	if args.has("wait"):
		# let smoke columns build at normal speed
		fire.speed_i = 1
		await get_tree().create_timer(float(args.wait)).timeout
	for i in 240:
		await get_tree().process_frame
	print("fps: ", Engine.get_frames_per_second())
	if fire.first_ignition >= 0.0:
		_print_fire()
		fx.debug_print()
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("shot saved: ", path)
	get_tree().quit()
