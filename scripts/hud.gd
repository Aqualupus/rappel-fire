class_name Hud
extends CanvasLayer
## Planning HUD: overlay buttons, toggles, and a readout for the cell under the cursor.

const OVERLAYS := ["Terrain", "Fuel load", "Years since fire", "Times burnt", "Last burn severity", "Fuel type",
	"Fire spread", "Fire intensity"]

var main: Node
var info: Label
var mode_lbl: Label
var buttons: Array[Button] = []
var _last_mouse := Vector2(-1, -1)
var clock_lbl: Label
var wx_lbl: Label
var rating_lbl: Label
var rating_box: PanelContainer
var forecast_lbl: Label
var fire_lbl: Label
var speed_btns: Array[Button] = []
var ignite_btn: Button
var day_pick: OptionButton
var _last_speed := 2
var _painting := false
var _last_lit := Vector3.INF
var _hover_cell := Vector2i(-1, -1)
var _day_max := {}
var sandbox_rows: Array[Control] = []
var _help: Label
const HELP_COMMON := "WASD pan · right-drag / Q E rotate · wheel zoom · R F tilt · middle-drag grab · Shift fast\nSpace pause · , . slower/faster · "
const CREDITS := "Elevation, vegetation, fire history, roads © State of Victoria (DEECA, DTP), CC BY 4.0"


func setup(m: Node) -> void:
	main = m
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var bar := HBoxContainer.new()
	bar.position = Vector2(12, 12)
	bar.add_theme_constant_override("separation", 6)
	root.add_child(bar)
	for i in OVERLAYS.size():
		var b := Button.new()
		b.text = "%d  %s" % [i, OVERLAYS[i]]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): main.set_overlay(i))
		bar.add_child(b)
		buttons.append(b)
	var sep := VSeparator.new()
	bar.add_child(sep)
	for t in [["C  Contours", "contours"], ["G  1 km grid", "grid_km"]]:
		var b := Button.new()
		b.text = t[0]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		var prop: String = t[1]
		b.toggled.connect(func(on): main.terrain.set(prop, on))
		b.set_meta("prop", prop)
		bar.add_child(b)

	mode_lbl = Label.new()
	mode_lbl.position = Vector2(14, 52)
	_style(mode_lbl, 15)
	root.add_child(mode_lbl)

	_build_fire_panel(root)

	var panel := PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = -360
	panel.offset_right = -12
	panel.offset_top = 12
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(panel)
	info = Label.new()
	info.custom_minimum_size = Vector2(330, 0)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style(info, 14)
	panel.add_child(info)

	# compass just left of the info panel, under the overlay buttons
	var comp := Compass.new()
	comp.anchor_left = 1.0
	comp.anchor_right = 1.0
	comp.offset_left = -500
	comp.offset_top = 50
	root.add_child(comp)
	comp.setup(main)

	var help := Label.new()
	help.anchor_top = 1.0
	help.anchor_bottom = 1.0
	help.offset_top = -66
	help.offset_left = 14
	_help = help
	_style(help, 13)
	root.add_child(help)
	refresh_overlay()
	set_sandbox(true)


func _build_fire_panel(root: Control) -> void:
	var panel := PanelContainer.new()
	panel.position = Vector2(12, 84)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.07, 0.72)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	root.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	panel.add_child(v)

	clock_lbl = Label.new()
	_style(clock_lbl, 22)
	v.add_child(clock_lbl)
	var sp := HBoxContainer.new()
	v.add_child(sp)
	for i in FireSim.SPEEDS.size():
		var b := Button.new()
		b.text = "Pause" if i == 0 else "%dx" % int(FireSim.SPEEDS[i])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): _set_speed(i))
		sp.add_child(b)
		speed_btns.append(b)

	rating_box = PanelContainer.new()
	var rb := StyleBoxFlat.new()
	rb.set_corner_radius_all(4)
	rb.set_content_margin_all(4)
	rating_box.add_theme_stylebox_override("panel", rb)
	rating_lbl = Label.new()
	rating_lbl.add_theme_font_size_override("font_size", 15)
	rating_lbl.add_theme_color_override("font_color", Color(0.05, 0.05, 0.05))
	rating_box.add_child(rating_lbl)
	v.add_child(rating_box)
	wx_lbl = Label.new()
	_style(wx_lbl, 14)
	v.add_child(wx_lbl)
	forecast_lbl = Label.new()
	_style(forecast_lbl, 13)
	forecast_lbl.add_theme_color_override("font_color", Color(0.85, 0.88, 0.95))
	v.add_child(forecast_lbl)

	var row := HBoxContainer.new()
	v.add_child(row)
	ignite_btn = Button.new()
	ignite_btn.text = "I  Light fire"
	ignite_btn.toggle_mode = true
	ignite_btn.focus_mode = Control.FOCUS_NONE
	row.add_child(ignite_btn)
	var rst := Button.new()
	rst.text = "Put out all"
	rst.focus_mode = Control.FOCUS_NONE
	rst.pressed.connect(func(): main.fire.reset_fire())
	row.add_child(rst)
	var row2 := HBoxContainer.new()
	v.add_child(row2)
	sandbox_rows.append(row)
	sandbox_rows.append(row2)
	day_pick = OptionButton.new()
	day_pick.focus_mode = Control.FOCUS_NONE
	var picks := []
	for k in Weather.KINDS:
		day_pick.add_item(k + " (generated)")
		picks.append(k)
	day_pick.add_separator("Recorded days")
	picks.append("")
	for r in Weather.recorded_days():
		day_pick.add_item(r[1])
		picks.append(r[0])
	var cur: String = main.weather.path if main.weather.path != "" else main.weather.kind
	day_pick.select(maxi(picks.find(cur), 0))
	row2.add_child(day_pick)
	var nd := Button.new()
	nd.focus_mode = Control.FOCUS_NONE
	nd.text = "Load day"
	nd.pressed.connect(func(): main.new_day(picks[day_pick.selected]); _day_max.clear())
	row2.add_child(nd)
	var gw := CheckBox.new()
	gw.text = "Gust-matched wind"
	gw.tooltip_text = "Recorded days come from ERA5 reanalysis, whose hourly mean winds run well below
weather-station winds in the mountains. On: wind = max(mean, gust / 1.5)."
	gw.button_pressed = main.weather.gust_wind
	gw.focus_mode = Control.FOCUS_NONE
	gw.toggled.connect(func(on): main.weather.gust_wind = on; _day_max.clear())
	row2.add_child(gw)
	fire_lbl = Label.new()
	_style(fire_lbl, 14)
	fire_lbl.add_theme_color_override("font_color", Color(1.0, 0.8, 0.6))
	v.add_child(fire_lbl)
	_set_speed(main.fire.speed_i)


func set_sandbox(on: bool) -> void:
	## Free play: light fires, put them out, load any weather day. Hidden during incidents.
	for r in sandbox_rows:
		r.visible = on
	if not on:
		ignite_btn.button_pressed = false
	_help.text = (HELP_COMMON + ("I light fire (click or drag) · " if on else "V move · L cut line · B back burn · K direct attack · T track dead edge · X bucket drops · H hold · Tab find crew · ")
		+ "6 fire spread · 7 intensity\n" + CREDITS)


func _set_speed(i: int) -> void:
	if i > 0:
		_last_speed = i
	main.fire.speed_i = i
	for k in speed_btns.size():
		speed_btns[k].set_pressed_no_signal(k == i)


func _style(l: Label, size: int) -> void:
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 4)


func refresh_overlay() -> void:
	for i in buttons.size():
		buttons[i].set_pressed_no_signal(i == main.terrain.overlay_mode)


func _unhandled_key_input(e: InputEvent) -> void:
	if not (e is InputEventKey and e.pressed and not e.echo):
		return
	if e.keycode == KEY_SPACE:
		_set_speed(_last_speed if main.fire.speed_i == 0 else 0)
	elif e.keycode == KEY_PERIOD:
		_set_speed(mini(maxi(main.fire.speed_i, 0) + 1, FireSim.SPEEDS.size() - 1))
	elif e.keycode == KEY_COMMA:
		_set_speed(maxi(main.fire.speed_i - 1, 1))
	elif e.keycode == KEY_I:
		ignite_btn.button_pressed = not ignite_btn.button_pressed
	elif e.keycode >= KEY_0 and e.keycode <= KEY_7:
		main.set_overlay(e.keycode - KEY_0)
	elif e.keycode == KEY_C:
		main.terrain.contours = not main.terrain.contours
	elif e.keycode == KEY_G:
		main.terrain.grid_km = not main.terrain.grid_km


func _unhandled_input(e: InputEvent) -> void:
	# light fires with the left button: click for a spot, drag for a line (back burns)
	if not ignite_btn.button_pressed:
		return
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		_painting = e.pressed
		_last_lit = Vector3.INF
		if e.pressed:
			_light(e.position)
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseMotion and _painting:
		_light(e.position)


func _light(mp: Vector2) -> void:
	var rig: CamRig = main.rig
	var hit: Variant = main.data.raycast(rig.cam.project_ray_origin(mp), rig.cam.project_ray_normal(mp))
	if hit == null:
		return
	var p: Vector3 = hit
	if _last_lit != Vector3.INF:
		var step := maxf(rig.dist * 0.004, 12.0)
		var d := Vector2(p.x - _last_lit.x, p.z - _last_lit.z)
		if d.length() < step:
			return
		var n := int(d.length() / 10.0)
		for k in range(1, n):
			main.fire.ignite_at(_last_lit.lerp(p, float(k) / n), 0)
	main.fire.ignite_at(p, 1 if _last_lit != Vector3.INF else 2)
	_last_lit = p


func _refresh_fire_panel() -> void:
	var f: FireSim = main.fire
	var w: Dictionary = f.w
	clock_lbl.text = "Day %d   %s" % [w.day, Weather.clock(w.hour)]
	if main.weather.date != "":
		clock_lbl.text = "%s   %s" % [main.weather.date_label(w.day), Weather.clock(w.hour)]
	if not _day_max.has(w.day):
		_day_max[w.day] = main.weather.day_max_ffdi(w.day)
	var r := Weather.rating(w.ffdi)
	var rmax := Weather.rating(_day_max[w.day])
	rating_lbl.text = "  Fire danger now: %s (FFDI %d)   ·   today: %s  " % [r[0].to_upper(), w.ffdi, rmax[0].to_upper()]
	(rating_box.get_theme_stylebox("panel") as StyleBoxFlat).bg_color = r[1]
	wx_lbl.text = "%.0f°C   RH %.0f%%   wind %s %.0f km/h   DF %.1f   curing %.0f%%   (at %d m)" % [
		w.temp, w.rh, Weather.compass(w.dir), w.wind, w.df, w.curing, Weather.H_REF]
	forecast_lbl.text = main.weather.forecast(f.t_now) + "   ·   " + main.weather.title
	if f.first_ignition < 0.0:
		fire_lbl.text = "No fire. Press I, then click the map to light one."
	else:
		var hrs := (f.t_now - f.first_ignition) / 3600.0
		fire_lbl.text = "%s   %.0f ha burnt   ·   %d cells flaming   ·   peak %s kW/m   ·   %d spot fires   ·   %.1f h since ignition" % [
			"BURNING" if f.active else "OUT", f.burnt_ha(), f.burning, _thousands(f.max_intensity), f.spots, hrs]


static func _thousands(v: float) -> String:
	var s := str(int(v))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out


func _process(_dt: float) -> void:
	_refresh_fire_panel()
	var rig: CamRig = main.rig
	var alt: float = rig.cam.global_position.y - main.data.height_at(rig.cam.global_position.x, rig.cam.global_position.z)
	mode_lbl.text = "%s   ·   view %.1f km   ·   %d m above ground   ·   %d trees   ·   %d fps" % [
		"TABLETOP" if rig.is_tabletop() else "FIELD", rig.dist / 1000.0, alt,
		main.trees.trees_total if main.trees.visible else 0, Engine.get_frames_per_second()]
	var mp := get_viewport().get_mouse_position()
	if mp == _last_mouse and Engine.get_process_frames() % 15 != 0:
		return
	_last_mouse = mp
	var hit: Variant = main.data.raycast(rig.cam.project_ray_origin(mp), rig.cam.project_ray_normal(mp))
	if hit == null:
		info.text = "Point at the map for details."
		main.terrain.set_hover(Vector2i(-10, -10))
		return
	var c: Vector2i = main.data.cell_of(hit)
	main.terrain.set_hover(c)
	var d: Dictionary = main.data.describe(c)
	if d.is_empty():
		return
	var lines := PackedStringArray()
	lines.append("Elevation %d m   ·   cell %d, %d" % [d.height, c.x, c.y])
	lines.append("Vegetation: %s" % d.evc)
	lines.append("Fuel type: %s" % d.fuel_type)
	lines.append("Fuel  surface %.1f  ·  elevated %.1f  ·  bark %.1f t/ha" % [d.surface, d.elevated, d.bark])
	if d.last_burn > 0:
		lines.append("Last burnt %d (%s), %s" % [d.last_burn, d.burn_type, d.severity.replace("_", " ").to_lower()])
		lines.append("Burnt %d time(s) since 1903" % d.burn_count)
	else:
		lines.append("No mapped fire since 1903")
	lines.append("Tree cover: %s%s%s" % [d.tree_density,
		"   ·   road/track class %d" % d.road if d.road > 0 else "",
		"   ·   water" if d.water > 0 else ""])
	var pr: Dictionary = main.fire.predict(c)
	if pr.get("burns", false):
		lines.append("")
		lines.append("If fire reached here now (%.0f°C, RH %.0f%%%s):" % [pr.temp, pr.rh,
			", grass moisture %.0f%%" % pr.moisture if pr.grass else ", local FFDI %.0f" % pr.ffdi])
		lines.append("Head fire %.2f km/h  ·  flames %.1f m  ·  %s kW/m" % [pr.ros, pr.flame, _thousands(pr.intensity)])
		var sh: float = pr.get("shelter", 1.0)
		lines.append("Wind at the fuel: %d%% of open (%s)" % [int(sh * 100.0), "sheltered lee / gully" if sh < 0.7 else ("exposed" if sh > 1.0 else "open slope")])
	elif not pr.is_empty():
		lines.append("")
		lines.append("Won't carry fire (no fuel)")
	info.text = "\n".join(lines)
