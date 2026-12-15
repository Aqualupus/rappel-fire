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
##   (no args)                title menu over a flyover; any arg below skips the menu (--menu forces it)
##   --setup[=code]           test (with --menu): open the incident setup screen, filled in from an incident code
##   --settings[=tab]         test (with --menu): open the settings screen on tab 0-3
##   --settingstest           test (with --menu): fps per graphics preset on the title, then setting toggles
##   --menutest               test (with --menu): walk title -> incident -> pause -> title -> sandbox, printing states
##   --sandbox                free play instead of an incident
##   --incident=High          incident on a generated day of this rating (with --seed)
##   --tutorial[=step]       start the guided tutorial (optionally at a step id, see scripts/tutorial.gd)
##   --tutorialtest [--tutorialstop=step]  test: the tutorial plays itself (with --shot)
##   --autoplay=R             test: insert the crew upwind and cut a ring of radius R m around the fire
##   --autotrack              test: with --automode=edge, switch to tracking dead edge when no live edge is left
##   --automode=attack        ...or direct-attack a ring hugging the fire edge (edge: work the open edge; burn: back burn)
##   --camcrew=dist,yaw,pitch aim the camera at the crew before the shot
##   --autoair[=len] / --noair  test: task the bucket heli onto a line (default 120 m) across the head every 10 min / don't send it
##   --airrefuel=H            test: send the bucket heli to refuel early at hour H (autoair waits 1 h)
##   --slopetest              test (sandbox): light fires on lee and windward forest slopes, then (with --ff)
##                            print how far each ran uphill and downhill. --nospot: no embers; --noshelter: old wind model
##   --fpslog=S               test: play S real seconds at --speed=N (0-4), camera following the crew
##                            (--camfollow=dist,yaw,pitch), printing fps and frame costs every second
##   --shadowsplits=2|4 --shadowmul=K   test shadow cascades / distance (K x camera distance)
##   --hide=smoke,flames,shadows,ssao,glow,ghost,lines,ui   test: switch effects off (with --fpslog or --camcrew)
##   --fpsat=H                with --fpslog: fast-forward to hour H first
##   --burnpacks              test: light a fire beside the gear packs once they're down
##   --camheli=dist,yaw,pitch chase view of the rap machine mid-rappel (with --autoplay);
##                            --helistep=N picks the insertion step (2 = second pair, 6 = first pack)
##   --autobomb=retardant|water|overhead  test: task the air tankers across the head once the crew is down
##                            (overhead: request them first, task the run when one reports overhead)
##   --cambomb=dist,yaw,pitch chase view of the first air tanker run (with --autobomb)
##   --bombgap=M              test: lay the --autobomb line M m ahead of the head
##   --retline=M              test: put a 1 L/m2, 80 m wide retardant band M m ahead of the head once the crew is down
##   --camret=dist,yaw,pitch  look at the tanker line at the end (with --autobomb), print retardant breaches
##   --camair=dist,yaw,pitch  chase view of the bucket heli on its next drop run (--airstate=dip for the dip)
##   --wetline=x1,z1,x2,z2[;...] or head   lay bucket loads along these lines (--wetat=H hours in; --nodry: never dries)

var data: TerrainData
var terrain: Terrain
var trees: TreeField
var rig: CamRig
var hud: Hud
var weather: Weather
var fire: FireSim
var fx: FireFx
var line_fx: LineFx
var crew: Crew
var heli: Helicopter
var air: AirSupport
var bombers: Bombers
var incident: Incident
var cmd: CommandUi
var menu: MenuRoot
var tutorial: Tutorial
var menu_mode := false
var _auto_r := 0.0
var sun: DirectionalLight3D
var shadow_mul := 2.5             # shadow distance as a multiple of the camera distance
var env: Environment
var sky_mat: ProceduralSkyMaterial
var daylight := 1.0
var args := {}


func _ready() -> void:
	_parse_args()
	menu_mode = args.is_empty() or args.has("menu")
	if menu_mode:
		menu = MenuRoot.new()
		add_child(menu)
		menu.setup(self)
		await get_tree().process_frame   # let the loading cover draw before the heavy loads
		await get_tree().process_frame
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
	fire.set_time((float(args.get("hour", Incident.DEFAULT_HOUR)) - Weather.START_HOUR) * 3600.0)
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

	line_fx = LineFx.new()
	add_child(line_fx)
	line_fx.setup(data)
	crew = Crew.new()
	add_child(crew)
	crew.setup(self)
	heli = Helicopter.new()
	add_child(heli)
	heli.setup(self)
	air = AirSupport.new()
	add_child(air)
	air.setup(self)
	bombers = Bombers.new()
	add_child(bombers)
	bombers.setup(self)
	incident = Incident.new()
	add_child(incident)
	incident.setup(self)
	GameSettings.apply_all(self)
	if menu_mode or not args.has("sandbox"):
		cmd = CommandUi.new()
		add_child(cmd)
		cmd.setup(self)
		hud.set_sandbox(false)
		tutorial = Tutorial.new()
		add_child(tutorial)
		tutorial.setup(self)
		if not menu_mode:
			if args.has("tutorial") or args.has("tutorialtest"):
				# test: the guided first incident (--tutorial=<step id> jumps in; --tutorialtest plays itself)
				tutorial.auto = args.has("tutorialtest")
				start_tutorial(str(args.tutorial) if args.get("tutorial") is String else "")
			else:
				incident.start(str(args.get("incident", "High")), int(args.get("seed", randi() % 100000)))
	if menu_mode:
		enter_title()
		if args.has("pausemenu"):
			start_incident({"seed": 7})
			await get_tree().create_timer(1.0).timeout
			menu.open_pause()
		if args.has("menutest"):
			_menu_test()
		if args.has("settingstest"):
			_settings_test()
		if args.has("settings"):
			# test (with --menu): open settings on a tab (--settings=1 gameplay, 2 controls, 3 audio)
			menu.open_settings()
			if args.settings is String:
				(menu.settings_screen.find_children("*", "TabContainer", true, false)[0] as TabContainer).current_tab = int(args.settings)
		if args.has("info"):
			# test (with --menu): --info=howto[:tab] or --info=credits[:tab]
			var parts := str(args.info).split(":")
			var tab := int(parts[1]) if parts.size() > 1 else 0
			if parts[0] == "credits":
				menu.open_credits(tab)
			else:
				menu.open_how_to()
				(menu.info_screen.find_children("*", "TabContainer", true, false)[0] as TabContainer).current_tab = tab
		if args.has("setup"):
			# test: open the setup screen, optionally from an incident code (--setup=RF-...)
			var c := SetupScreen.decode(str(args.setup), Weather.recorded_days(), data) if args.setup is String else {}
			open_setup(c)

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
	if args.has("nodry"):
		fire.debug_flags |= 2
	if args.has("nospot"):
		fire.debug_flags |= 4
	if args.has("noshelter"):
		fire.debug_flags |= 8
	if args.has("slopetest"):
		_slope_test_light()
	if args.has("fire"):
		for pt in str(args.fire).split(";"):
			var v: PackedFloat64Array = pt.split_floats(",")
			fire.ignite_at(Vector3(v[0], 0, v[1]))
	if args.has("wetline") and not args.has("wetat"):
		_wet_line()
	if args.has("shot"):
		_shoot(args.shot)
	if args.has("fpslog"):
		_fps_log()


func _wet_line() -> void:
	for part in str(args.wetline).split(";"):
		# test: a line of bucket loads (x1,z1,x2,z2[;...]), as Helitack 331 would lay them
		var v: PackedFloat64Array = part.split_floats(",")
		var a := Vector3(v[0], 0, v[1]) if v.size() >= 4 else Vector3.ZERO
		var b := Vector3(v[2], 0, v[3]) if v.size() >= 4 else Vector3.ZERO
		if str(args.wetline) == "head":
			var hl := _head_line()
			a = hl[0]
			b = hl[1]
			print("wet line on the head ", a, " ", b)
		var n := maxi(int(a.distance_to(b) / AirSupport.DROP_LEN), 1)
		for i in n:
			fire.water_drop(a.lerp(b, float(i) / n), a.lerp(b, float(i + 1) / n), AirSupport.DROP_HALF,
				AirSupport.LOAD_L / (AirSupport.DROP_LEN * AirSupport.DROP_HALF * 2.0), AirSupport.KNOCK_KW)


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
	# 2 cascades over 2.5x the camera distance: shadows were the biggest GPU cost (trees drawn per cascade)
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	if args.has("shadowsplits"):
		sun.directional_shadow_mode = [0, DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, 0, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS][int(args.shadowsplits)]
	shadow_mul = float(args.get("shadowmul", shadow_mul))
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
	sun.directional_shadow_max_distance = clampf(rig.dist * shadow_mul, 500.0, 120000.0)


func _process(_dt: float) -> void:
	if fire:
		_update_sun(fire.w.hour)
	if _auto_r > 0.0 and incident.state == "ground" and crew.on_ground() == Crew.SIZE:
		_auto_ring()
	if args.has("autotrack") and incident and incident.state == "ground" and crew.orders.is_empty() and _auto_r == 0.0 			and incident.open_pts.size() > 0 and fire.t_now >= _auto_air_t2:
		_auto_air_t2 = fire.t_now + 300.0
		var all_dead := incident.dead_pts.size() == incident.open_pts.size()
		crew.order("track" if all_dead else "attack", PackedVector3Array([incident.dead_pts[0] if all_dead else incident.open_pts[0]]))
	if args.has("autotrack") and incident and incident.state == "ground" and not crew.orders.is_empty() 			and crew.orders[0].kind == "edge" and incident.open_pts.size() > 0 and incident.dead_pts.size() == incident.open_pts.size():
		crew.order("track", PackedVector3Array([incident.dead_pts[0]]))
	if args.has("autotrack") and incident and incident.state == "ground" and not crew.orders.is_empty() 			and crew.orders[0].kind == "track_edge" and incident.dead_pts.size() < incident.open_pts.size() and incident.dead_pts.size() * 3 < incident.open_pts.size():
		crew.order("attack", PackedVector3Array([incident.open_pts[0]]))
	if incident and args.has("airrefuel") and not _refuel_done and fmod(fire.w.hour, 24.0) >= float(args.airrefuel) and air.can_refuel_now():
		_refuel_done = true
		air.refuel_now()
		_auto_air_t = fire.t_now + 3600.0
	if incident and args.has("autoair") and incident.state == "ground" and fire.t_now >= _auto_air_t:
		_auto_air_t = fire.t_now + 600.0
		_auto_air()
	if incident and args.has("retline") and _bomb_c == Vector3.INF and incident.state == "ground" and incident.open_pts.size() > 0:
		# test: lay a 1 L/m2 retardant band (80 m wide) straight onto the fuel ahead of the head
		var gl: Array = _bomb_line_at(float(args.retline))
		fire.water_drop(gl[0], gl[1], 40.0, 1.0, 0.0, true)
	if incident and str(args.get("autobomb", "")) == "overhead" and incident.state == "ground":
		# test: request the tankers overhead, draw the run once one reports in
		if not bombers.requested:
			bombers.request()
		elif not _bomb_done and incident.open_pts.size() > 0 and bombers.planes.any(func(p): return p.overhead):
			_bomb_done = true
			print("[%s] tanker overhead, tasking the run" % Weather.clock(fire.w.hour))
			bombers.task(PackedVector3Array(_bomb_line()))
	elif incident and args.has("autobomb") and not _bomb_done and incident.state == "ground" and incident.open_pts.size() > 0:
		_bomb_done = true
		bombers.kind = "water" if str(args.autobomb) == "water" else "retardant"
		bombers.task(PackedVector3Array(_bomb_line()))
	if incident and args.has("autobomb") and _bomb_done and fire.t_now >= _bomb_log_t:
		_bomb_log_t = fire.t_now + 900.0
		print("[%s] %s | %.1f ha" % [Weather.clock(fire.w.hour), bombers.status_text(), fire.burnt_ha()])


func _autoplay_start() -> void:
	## Test driver: insert upwind of the fire, then cut a ring around it (see _auto_ring).
	while incident.state != "brief":
		await get_tree().process_frame
	var w := fire.w
	var from := deg_to_rad(w.dir)
	for k in 16:
		var a := from + (k / 2) * 0.4 * (1.0 if k % 2 == 0 else -1.0)
		var p := incident.site + Vector3(sin(a), 0, -cos(a)) * (float(args.autoplay) + 80.0)
		if incident.set_insertion(p) == "":
			break
	incident.air_on_dispatch = not args.has("noair")
	incident.dispatch()
	_auto_r = float(args.autoplay)


var _auto_air_t := 0.0
var _refuel_done := false
var _auto_air_t2 := 0.0
var _bomb_done := false
var _bomb_c := Vector3.INF
var _bomb_log_t := 0.0


func _auto_air() -> void:
	## Test: drop along the head, a line across the downwind edge of the fire box.
	air.task(PackedVector3Array(_head_line()))


func _bomb_line() -> Array:
	## Test: a line across the wind. Retardant: 600 m long, 200 m downwind of the
	## head; water: 300 m along the head edge itself.
	var ret := bombers.kind == "retardant"
	return _bomb_line_at(float(args.bombgap) if args.has("bombgap") else (200.0 if ret else 10.0), 300.0 if ret else 150.0)


func _bomb_line_at(gap: float, half := 300.0) -> Array:
	var a := deg_to_rad(fire.w.dir)
	var dn := -Vector3(sin(a), 0, -cos(a))        # downwind
	var across := Vector3(-dn.z, 0, dn.x)
	var o := incident.site
	var far := 0.0
	for p in incident.open_pts:
		far = maxf(far, (p - o).dot(dn))
	var c := o + dn * (far + gap)
	print("bomb line %s: %d m downwind of the origin" % [bombers.kind, int(far + gap)])
	_bomb_c = c
	return [c - across * half, c + across * half]


func _head_line() -> Array:
	## Test: a ~120 m line across the head of the fire, just outside it.
	var c := (Vector2(fire._box.get_center()) + Vector2(0.5, 0.5)) * data.cell
	# the head: the open edge furthest from where it started
	var hot := c
	var best := -1.0
	var o := Vector2(incident.site.x, incident.site.z) if incident.site != Vector3.INF else c
	for p in incident.open_pts:
		var d := Vector2(p.x, p.z).distance_to(o)
		if d > best:
			best = d
			hot = Vector2(p.x, p.z)
	c = o
	var dn := (hot - c).normalized() if hot.distance_to(c) > 1.0 else Vector2(0, 1)
	var hp := hot + dn * 12.0
	var half := 60.0 if str(args.get("autoair", "")).to_float() <= 0.0 else str(args.autoair).to_float() * 0.5
	var side := Vector2(-dn.y, dn.x) * half
	return [Vector3(hp.x - side.x, 0, hp.y - side.y), Vector3(hp.x + side.x, 0, hp.y + side.y)]

func _auto_ring() -> void:
	_auto_r_go()
	_auto_r = 0.0


func _auto_r_go() -> void:
	var c := Vector2(fire._box.get_center()) * data.cell
	var r := float(args.autoplay)
	var kind := str(args.get("automode", "cut"))
	if kind == "attack":
		# hug the current fire edge
		r = Vector2(fire._box.size).length() * 0.5 * data.cell + 20.0
	var start := Vector2(crew.head.x, crew.head.z)
	var a0 := (start - c).angle()
	var pts := PackedVector3Array()
	for k in 33:
		var a := a0 + TAU * k / 32.0
		pts.append(Vector3(c.x + cos(a) * r, 0, c.y + sin(a) * r))
	print("autoplay: %s ring r=%.0f m around %s, fire %.1f ha" % [kind, r, c, fire.burnt_ha()])
	if kind == "edge":
		crew.order("attack", PackedVector3Array([pts[0]]))
		return
	if kind == "burn":
		# a 200 m back burn across the fire's path, r m downwind of it
		var to := deg_to_rad(fire.w.dir + 180.0)
		var dv := Vector2(sin(to), -cos(to))
		var mid := c + dv * r
		var side := Vector2(-dv.y, dv.x) * 100.0
		crew.order("burn", PackedVector3Array([Vector3(mid.x - side.x, 0, mid.y - side.y), Vector3(mid.x + side.x, 0, mid.y + side.y)]))
		return
	crew.order(kind, pts)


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


# ---------------------------------------------------------------- front end

func _play_ui(hud_on: bool, cmd_on: bool, rig_on := hud_on) -> void:
	hud.visible = hud_on
	hud.process_mode = Node.PROCESS_MODE_INHERIT if hud_on else Node.PROCESS_MODE_DISABLED
	if cmd:
		cmd.visible = cmd_on
		cmd.process_mode = Node.PROCESS_MODE_INHERIT if cmd_on else Node.PROCESS_MODE_DISABLED
	# the title drives the camera itself
	rig.process_mode = Node.PROCESS_MODE_INHERIT if rig_on else Node.PROCESS_MODE_DISABLED


func enter_title() -> void:
	## Title screen: no incident, a demo fire burning on a spur west of Mt Buller.
	get_tree().paused = false
	_play_ui(false, false)
	if cmd:
		cmd._pick_tool("")
	if tutorial:
		tutorial.stop()
	hud.ignite_btn.button_pressed = false
	incident.stop()
	set_overlay(0)
	terrain.contours = false
	terrain.grid_km = false
	weather.generate("High", 7)
	fire.reset_fire(true)
	fire.set_time((MenuRoot.DEMO_HOUR - Weather.START_HOUR) * 3600.0)
	fire.ignite_at(MenuRoot.DEMO_FIRE)
	fire.turbo_to = fire.t_now + MenuRoot.DEMO_PRERUN
	fire.speed_i = 1
	menu.show_title()


func open_setup(c := {}) -> void:
	## Incident setup over the sand table: no fire burning, the camera free to look around.
	get_tree().paused = false
	_play_ui(false, false, true)
	cmd._pick_tool("")
	tutorial.stop()
	incident.stop()
	fire.reset_fire(true)
	fire.speed_i = 0
	set_overlay(0)
	if c.is_empty():
		c = SetupScreen.load_last()
		c.erase("site")   # a picked spot is for "Continue"; a new setup starts random
		c.seed = randi() % 100000
	var ctr := data.centre()
	rig.look_at_point(ctr + Vector3(-6500.0, 0, 1500.0), 34000.0, 0.0, deg_to_rad(-68.0))
	menu.show_setup(c)


func start_incident(c: Dictionary) -> void:
	c = Incident.full_cfg(c)
	SetupScreen.save_last(c)
	tutorial.stop()
	_play_ui(true, true)
	hud.set_sandbox(false)
	menu._show("play")
	cmd._pick_tool("")
	cmd.result_panel.visible = false
	incident.start_cfg(c)


func restart_incident() -> void:
	cmd._pick_tool("")
	cmd.result_panel.visible = false
	if tutorial.active:
		tutorial.begin()
		return
	incident.start_cfg(incident.cfg)


func start_tutorial(at := "") -> void:
	## The guided first incident (scripts/tutorial.gd); doesn't touch "Continue last setup".
	_play_ui(true, true)
	hud.set_sandbox(false)
	if menu:
		menu._show("play")
	cmd._pick_tool("")
	cmd.result_panel.visible = false
	tutorial.begin(at)


func start_sandbox() -> void:
	_play_ui(true, false)
	if tutorial:
		tutorial.stop()
	incident.stop()
	hud.set_sandbox(true)
	menu._show("play")
	new_day("High")
	rig.look_at_point(data.centre(), 40000.0, 0.0, deg_to_rad(-62.0))
	hud._set_speed(2)


func _menu_test() -> void:
	## test: walk the menu flow with fake key presses and print each state
	var esc := func():
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.pressed = true
		Input.parse_input_event(e)
		for i in 3:
			await get_tree().process_frame
	var say := func(what: String):
		print("menutest %-22s menu=%s paused=%s inc=%s hud=%s cmd=%s speed=%d" % [what, menu.mode, get_tree().paused,
			incident.state, hud.visible, cmd.visible, fire.speed_i])
	await get_tree().create_timer(3.0).timeout
	say.call("title")
	open_setup(SetupScreen.decode("RF-20090207-321-14-H-1680x1060", Weather.recorded_days(), data))
	await get_tree().create_timer(1.0).timeout
	say.call("setup")
	print("menutest code ", SetupScreen.encode(menu.setup_screen.cfg, Weather.recorded_days()), "  |  ", SetupScreen.summary(menu.setup_screen.cfg))
	print("menutest bad site: ", incident.site_check(Vector3(100, 0, 100)), " | ", incident.site_check(Vector3(16800, 0, 10600)))
	start_incident(menu.setup_screen.cfg)
	await get_tree().create_timer(1.0).timeout
	say.call("new incident")
	print("menutest started: rating=%s site=%s strike=%s heli=%s tankers=%s drop_btn=%s bomb_btn=%s weather=%s" % [incident.rating,
		incident.site, Weather.clock(Weather.START_HOUR + fire.first_ignition / 3600.0), air.available, bombers.available,
		cmd.tool_btns["drop"].visible, cmd.tool_btns["bomb"].visible, weather.title])
	print("menutest last saved: ", SetupScreen.summary(SetupScreen.load_last()))
	cmd._pick_tool("cut")
	await esc.call()
	say.call("esc with tool (" + cmd.tool + ")")
	await esc.call()
	say.call("esc -> pause")
	await esc.call()
	say.call("esc -> resume")
	await esc.call()
	menu._on_restart()
	say.call("restart")
	await esc.call()
	menu._on_to_title()
	await get_tree().process_frame
	say.call("quit to title")
	await esc.call()
	say.call("esc on title")
	start_sandbox()
	await get_tree().process_frame
	say.call("sandbox")
	await esc.call()
	say.call("esc in sandbox")
	menu.resume()
	say.call("resume")
	get_tree().quit()


func _settings_test() -> void:
	## test: each graphics preset on the title flyover (fps over 4 s), then the gameplay toggles. Doesn't save.
	await get_tree().create_timer(8.0).timeout
	for p in GameSettings.PRESETS:
		GameSettings.set_preset(p, self)
		await get_tree().create_timer(3.0).timeout
		var f0 := Engine.get_frames_drawn()
		var t0 := Time.get_ticks_msec()
		await get_tree().create_timer(4.0).timeout
		var fps := (Engine.get_frames_drawn() - f0) * 1000.0 / (Time.get_ticks_msec() - t0)
		print("settingstest %-7s fps %.0f  trees %d  shadows %s msaa %d scale %.2f" % [p, fps, trees.trees_total,
			sun.shadow_enabled, get_viewport().msaa_3d, get_viewport().scaling_3d_scale])
	GameSettings.set_value("shadows", 0, self)
	print("settingstest custom -> preset=%s shadows=%s" % [GameSettings.get_value("preset"), sun.shadow_enabled])
	GameSettings.set_preset("High", self)
	start_incident({"seed": 7})
	await get_tree().create_timer(1.0).timeout
	GameSettings.set_value("ghosts", false, self)
	var off: Variant = crew.members[1].node.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.has_meta("ghost"))[0].material_overlay
	GameSettings.set_value("ghosts", true, self)
	var on: Variant = crew.members[1].node.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.has_meta("ghost"))[0].material_overlay
	print("settingstest ghosts off=%s on=%s" % [off, on != null])
	GameSettings.set_value("dispatch_speed", 2, self)
	incident.set_insertion(incident.site + Vector3(400, 0, 0))
	incident.dispatch()
	print("settingstest dispatch speed_i=%d (want 2)" % fire.speed_i)
	GameSettings.load_file()
	get_tree().quit()


func new_day(kind: String) -> void:
	## kind: a generated rating from Weather.KINDS, or a recorded day's file path.
	if kind in Weather.KINDS or not weather.load_csv(kind):
		weather.generate(kind if kind in Weather.KINDS else "Extreme", randi() % 10000)
	fire.reset_fire()
	fire.set_time((Incident.DEFAULT_HOUR - Weather.START_HOUR) * 3600.0)


func set_overlay(n: int) -> void:
	terrain.overlay_mode = n
	if hud: hud.refresh_overlay()


func _print_fire() -> void:
	var w := fire.w
	print("fire @ %s day %d: %.0f ha burnt, %d burning cells, max %.0f kW/m, %d spot fires | %.0fC RH %.0f%% %s %.0f km/h FFDI %.0f" % [
		Weather.clock(w.hour), w.day, fire.burnt_ha(), fire.burning, fire.max_intensity, fire.spots,
		w.temp, w.rh, Weather.compass(w.dir), w.wind, w.ffdi])


func _heli_shot_t(i: int) -> float:
	var st: Dictionary = Helicopter.STEPS[i]
	match st.k:
		"pair", "single": return Helicopter.HOOKUP + Helicopter.DESCENT * 0.5
		"pack": return Helicopter.PACK_RIG + Helicopter.PACK_DESCENT * 0.5
	return st.get("t", 10.0) * 0.5


func _shoot(path: String) -> void:
	for i in 30:
		await get_tree().process_frame
	var guard := 0
	while not trees.is_settled() and guard < 3000:
		await get_tree().process_frame
		guard += 1
	print("trees: ", trees.trees_total, " in ", trees.tiles.size(), " tiles")
	if args.has("autoplay"):
		await _autoplay_start()
	if args.has("tutorialtest"):
		# play the tutorial through its auto actions, to the end or --tutorialstop=<step id>
		var stop_at := str(args.get("tutorialstop", ""))
		var t0 := Time.get_ticks_msec()
		while tutorial.active and not tutorial._failed and Time.get_ticks_msec() - t0 < 480000:
			if stop_at != "" and tutorial.steps[tutorial.i].id == stop_at:
				break
			await get_tree().process_frame
		print("tutorial test: %s at %s, %.1f ha, line %d m, tracked %d m, %s" % [
			tutorial.steps[tutorial.i].id if tutorial.active else "finished", Weather.clock(fire.w.hour),
			fire.burnt_ha(), int(crew.line_m), int(crew.track_m), incident.state])
	if args.has("wetat"):
		fire.turbo_to = fire.t_now + float(args.wetat) * 3600.0
		while fire.t_now < fire.turbo_to:
			await get_tree().process_frame
		print("wet line at ", Weather.clock(fire.w.hour), ", ", fire.burnt_ha(), " ha")
		_wet_line()
	if args.has("ff"):
		var t0 := Time.get_ticks_msec()
		fire.turbo_to = fire.t_now + float(args.ff) * 3600.0
		while fire.t_now < fire.turbo_to:
			await get_tree().process_frame
		for i in 10:
			await get_tree().process_frame
		print("fast-forward %.1f h in %d ms, burnt %.3f ha" % [float(args.ff), Time.get_ticks_msec() - t0, fire.burnt_ha()])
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
	if args.has("camair") and air.requested:
		# follow the bucket heli onto its next drop run, then shoot mid-drop
		var v: PackedFloat64Array = str(args.camair).split_floats(",")
		var want := str(args.get("airstate", "run"))
		var ag := 0
		while ag < 20000:
			ag += 1
			var near := air.state == "to_target" and Vector2(air.global_position.x - air._target_point().x, air.global_position.z - air._target_point().z).length() < 500.0
			fire.speed_i = 1 if near or air.state == want or air.state == "run" else 3
			hud._set_speed(fire.speed_i)
			rig.look_at_point(air.global_position + Vector3(0, -12, 0), v[0], deg_to_rad(v[1]), deg_to_rad(v[2]))
			if air.state == want and (want != "run" or air._dropped) and (want != "dip" or air.timer < 30.0):
				break
			await get_tree().process_frame
		# a chase view: the camera beside and a little above the helicopter
		rig.set_process(false)
		for i in 40:
			var hp := air.global_position
			var off := Vector3(sin(deg_to_rad(v[1])), 0, cos(deg_to_rad(v[1]))) * v[0] + Vector3(0, -sin(deg_to_rad(v[2])) * v[0], 0)
			rig.cam.global_position = hp + off
			rig.cam.look_at(hp + Vector3(0, -14, 0), Vector3.UP)
			rig.cam.near = 0.5
			if i == 20:
				fire.speed_i = 0
				hud._set_speed(0)
			await get_tree().process_frame
		if trees: trees.update_view(rig.cam.global_position, air.global_position)
		for i in 30:
			await get_tree().process_frame
	if args.has("cambomb"):
		# chase the first air tanker onto its run and shoot just after the gate opens
		var v: PackedFloat64Array = str(args.cambomb).split_floats(",")
		var pl: Dictionary = bombers.planes[0]
		var bg := 0
		while bg < 80000 and not (pl.state == "run" and pl.dropped and pl.drop_t < 1.2):
			bg += 1
			fire.speed_i = 1 if pl.state == "run" else 3
			hud._set_speed(fire.speed_i)
			await get_tree().process_frame
		print("bomber: ", bombers.status_text())
		fire.speed_i = 0
		hud._set_speed(0)
		rig.set_process(false)
		var hp: Vector3 = pl.node.global_position
		var off := Vector3(sin(deg_to_rad(v[1])), 0, cos(deg_to_rad(v[1]))) * v[0] * cos(deg_to_rad(v[2])) \
			+ Vector3(0, -sin(deg_to_rad(v[2])) * v[0], 0)
		rig.cam.global_position = hp + off
		rig.cam.look_at(hp + Vector3(0, -15, 0), Vector3.UP)
		rig.cam.near = 0.3
		if trees: trees.update_view(rig.cam.global_position, hp)
		for i in 60:
			await get_tree().process_frame
		if args.has("shot"):
			# diagnostic second frame without smoke and fog
			var vis := fx.smoke.visible
			fx.smoke.visible = false
			var fog := env.fog_enabled
			var vfog := env.volumetric_fog_enabled
			env.fog_enabled = false
			env.volumetric_fog_enabled = false
			for i in 10:
				await get_tree().process_frame
			get_viewport().get_texture().get_image().save_png(str(args.shot).replace(".png", "_clear.png"))
			print("cam ", rig.cam.global_position, " plane ", hp, " ground ", data.height_at(hp.x, hp.z))
			fx.smoke.visible = vis
			env.fog_enabled = fog
			env.volumetric_fog_enabled = vfog
			for i in 10:
				await get_tree().process_frame
	if args.has("camheli") and heli.state != "base":
		# chase view of the rap machine with the second pair on the ropes
		var v: PackedFloat64Array = str(args.camheli).split_floats(",")
		var hg := 0
		var want_si := int(args.get("helistep", 2))
		while hg < 60000 and not (heli.state == "hover" and heli.si == want_si and heli.timer > _heli_shot_t(want_si)):
			hg += 1
			fire.speed_i = 1 if heli.state == "hover" and heli.si >= want_si - 1 else 3
			hud._set_speed(fire.speed_i)
			await get_tree().process_frame
		fire.speed_i = 0
		hud._set_speed(0)
		rig.set_process(false)
		var hp := heli.global_position
		var off := Vector3(sin(deg_to_rad(v[1])), 0, cos(deg_to_rad(v[1]))) * v[0] * cos(deg_to_rad(v[2])) \
			+ Vector3(0, -sin(deg_to_rad(v[2])) * v[0], 0)
		rig.cam.global_position = hp + off
		rig.cam.look_at(hp + Vector3(0, -6, 0), Vector3.UP)
		rig.cam.near = 0.3
		if trees: trees.update_view(rig.cam.global_position, hp)
		for i in 60:
			await get_tree().process_frame
	if args.has("burnpacks"):
		# test: light a fire on the gear packs once they're down and see them lost
		while crew.packs[Crew.PACKS - 1].state != "ground":
			fire.speed_i = 3
			await get_tree().process_frame
		fire.ignite_at(crew.packs[0].pos + Vector3(0, 0, -25), 0)
		fire.turbo_to = fire.t_now + 1800.0
		while fire.t_now < fire.turbo_to:
			await get_tree().process_frame
		print("packs: ", crew.packs.map(func(pk): return pk.state), " kit_lost=", crew.kit_lost, " q=", fire.crew_q.slice(Crew.SIZE, Crew.SIZE + 2))
	if args.has("camcrew") and crew.head != Vector3.INF:
		_apply_hide()
		var spread := PackedStringArray()
		for mb in crew.members:
			spread.append("%.0f" % Vector2(mb.pos.x - crew.head.x, mb.pos.z - crew.head.z).length())
		print("crew offsets from head (m): ", ", ".join(spread), " | ", crew.task_text)
		var v: PackedFloat64Array = str(args.camcrew).split_floats(",")
		var hp: Vector3 = crew.members[2].pos
		rig.look_at_point(hp + Vector3(0, 1.5, 0), v[0], deg_to_rad(v[1]), deg_to_rad(v[2]))
		_on_cam_moved()
		for i in 30:
			await get_tree().process_frame
	if args.has("camret") and _bomb_c != Vector3.INF:
		# test: look down on the tanker line (--autobomb / --retline) to see where it held or burnt through
		_apply_hide()
		print("retardant breaches: %d cells, spots %d" % [fire.ret_breaches, fire.spots])
		var v: PackedFloat64Array = str(args.camret).split_floats(",")
		rig.look_at_point(Vector3(_bomb_c.x, data.height_at(_bomb_c.x, _bomb_c.z), _bomb_c.z), v[0], deg_to_rad(v[1]), deg_to_rad(v[2]))
		_on_cam_moved()
		for i in 30:
			await get_tree().process_frame
	if args.has("slopetest"):
		await _slope_test_measure()
	if args.has("firemap"):
		await fire.debug_png(args.firemap)
	if args.has("wait"):
		# let smoke columns build at normal speed
		fire.speed_i = 1
		await get_tree().create_timer(float(args.wait)).timeout
	for i in 240:
		await get_tree().process_frame
	print("fps: ", Engine.get_frames_per_second())
	if air: print(air.status_text())
	if incident: print("incident: ", incident.state, " | ", incident.outcome, " | untracked edge ", incident.open_m, " m (dead ", incident.dead_m, ") | crew line ", int(crew.line_m), " m, tracked ", int(crew.track_m), " m | ", crew.task_text)
	if fire.first_ignition >= 0.0:
		_print_fire()
		fx.debug_print()
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("shot saved: ", path)
	get_tree().quit()


# ---------------------------------------------------------------- slope vs wind test

var _slope_fires: Array = []   # {c: Vector2i, up: Vector2, kind: String}


func _slope_test_light() -> void:
	## Pick forest slopes of 12-25 deg facing with (windward) or away from (lee) the wind and light them.
	var w := fire.w
	var to := deg_to_rad(w.dir + 180.0)
	var wt := Vector2(sin(to), -cos(to))
	var W := fire.W
	var H := fire.H
	var hs := data.heights
	var got := {"lee": 0, "windward": 0}
	var k := 5   # 50 m baseline
	for y in range(300, H - 300, 37):
		for x in range(300, W - 300, 41):
			var code := fire.fuel_bytes[(y * W + x) * 4 + 3]
			if code == 0 or not fire.lut_rows.has(code) or fire.lut_rows[code][3] > 0.5:
				continue
			var g := Vector2(hs[y * W + x + k] - hs[y * W + x - k], hs[(y + k) * W + x] - hs[(y - k) * W + x]) / (2.0 * k * data.cell)
			var s := rad_to_deg(atan(g.length()))
			if s < 12.0 or s > 25.0:
				continue
			var up := g.normalized()
			var kind := ""
			if up.dot(wt) > 0.85:
				kind = "windward"
			elif up.dot(wt) < -0.85:
				kind = "lee"
			if kind == "" or got[kind] >= 4:
				continue
			# a steady slope 200 m up and down the fall line
			var ok := true
			for dd in [-20, 20]:
				var q := Vector2i(Vector2(x, y) + up * dd)
				var g2 := Vector2(hs[q.y * W + q.x + k] - hs[q.y * W + q.x - k], hs[(q.y + k) * W + q.x] - hs[(q.y - k) * W + q.x]) / (2.0 * k * data.cell)
				if rad_to_deg(atan(g2.length())) < 8.0 or g2.normalized().dot(up) < 0.7:
					ok = false
			if not ok:
				continue
			var far := true
			for f in _slope_fires:
				if Vector2(f.c - Vector2i(x, y)).length() < 250:
					far = false
			if not far:
				continue
			_slope_fires.append({"c": Vector2i(x, y), "up": up, "kind": kind, "slope": s})
			got[kind] += 1
			fire.ignite_at(Vector3(x * data.cell, 0, y * data.cell))
	print("slopetest: wind %s %d km/h, %d fires" % [Weather.compass(w.dir), int(w.wind), _slope_fires.size()])


func _slope_test_measure() -> void:
	var tt: PackedFloat32Array = await fire.read_arrival()
	var sums := {}
	for f in _slope_fires:
		var c: Vector2i = f.c
		var upv: Vector2 = f.up
		var up_m := 0.0
		var down_m := 0.0
		var n := 0
		for y in range(c.y - 120, c.y + 121):
			for x in range(c.x - 120, c.x + 121):
				if tt[y * fire.W + x] > fire.t_now:
					continue
				n += 1
				var along := Vector2(x - c.x, y - c.y).dot(upv) * data.cell
				up_m = maxf(up_m, along)
				down_m = maxf(down_m, -along)
		print("  %-8s slope %4.1f  uphill %5d m  downhill %5d m  %.1f ha" % [f.kind, f.slope, int(up_m), int(down_m), n * data.cell * data.cell / 10000.0])
		var s: Array = sums.get(f.kind, [0.0, 0.0, 0])
		sums[f.kind] = [s[0] + up_m, s[1] + down_m, s[2] + 1]
	for kk in sums:
		var s: Array = sums[kk]
		print("slopetest %s: mean uphill %d m, downhill %d m" % [kk, int(s[0] / s[2]), int(s[1] / s[2])])


# ---------------------------------------------------------------- performance log

func _fps_log() -> void:
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var secs := float(args.fpslog)
	while not trees.is_settled():
		await get_tree().process_frame
	if args.has("autoplay"):
		await _autoplay_start()
	if args.has("fpsat"):
		# jump ahead to this hour of day, then hold a fixed view
		while incident and incident.state != "ground":
			await get_tree().process_frame
		fire.turbo_to = fire.t_now + (float(args.fpsat) - fire.w.hour) * 3600.0
		while fire.t_now < fire.turbo_to:
			await get_tree().process_frame
	_apply_hide()
	var cf: PackedFloat64Array = str(args.get("camfollow", "120,30,-35")).split_floats(",")
	var t0 := Time.get_ticks_msec()
	var next := 1000
	var frames := 0
	var worst := 0.0
	var last := Time.get_ticks_usec()
	var all := []
	while Time.get_ticks_msec() - t0 < secs * 1000.0:
		await get_tree().process_frame
		if incident and incident.state in ["ground", "won", "lost"] and args.has("speed"):
			fire.speed_i = int(args.speed)
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
		frames += 1
		if crew.head != Vector3.INF:
			rig.look_at_point(crew.head, cf[0], deg_to_rad(cf[1]), deg_to_rad(cf[2]))
			_on_cam_moved()
		if Time.get_ticks_msec() - t0 >= next:
			next += 1000
			all.append(frames)
			print("fps %3d  worst %5.1f ms  proc %5.1f ms  cpu %5.1f  gpu %5.1f ms  draws %5d  prims %7dk  objs %5d | %s %s x%d burning %d" % [
				frames, worst, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				RenderingServer.viewport_get_measured_render_time_cpu(vp), RenderingServer.viewport_get_measured_render_time_gpu(vp),
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000,
				Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
				Weather.clock(fire.w.hour), incident.state if incident else "-", int(fire.speed()), fire.burning])
			frames = 0
			worst = 0.0
	all.sort()
	print("fpslog: median %d, min %d" % [all[all.size() / 2], all[0]])
	get_tree().quit()


func _apply_hide() -> void:
	for h in str(args.get("hide", "")).split(",", false):
		match h:
			"smoke": fx.smoke.visible = false
			"flames": fx.flames.visible = false
			"trees": trees.visible = false
			"shadows": sun.shadow_enabled = false
			"fog": env.fog_enabled = false; env.volumetric_fog_enabled = false
			"lines": line_fx.visible = false
			"ui": hud.visible = false; cmd.visible = false
			"ghost":
				for mb in crew.members:
					crew._set_ghost(mb.node, null)
			"glow": env.glow_enabled = false
			"ssao": env.ssao_enabled = false; env.ssil_enabled = false; env.sdfgi_enabled = false
