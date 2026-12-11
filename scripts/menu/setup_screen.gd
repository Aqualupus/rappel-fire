class_name SetupScreen
extends Control
## Incident setup, laid out like a briefing sheet over the sand-table map:
## weather, strike (random or picked on the map) and time, resources, seed /
## incident code. Produces a config for Incident.start_cfg.

signal start_pressed(cfg: Dictionary)
signal back_pressed

const HOURS := [9, 10, 11, 12, 13, 14, 15, 16, 17]
const LAST_PATH := "user://last_incident.json"
const MARKER := "inc_setup_site"   # "inc" prefix: cleared when an incident starts

var main: Node
var cfg := {}
var _days: Array = []          # [[path, title], ...] recorded days
var _weather_pick: OptionButton
var _weather_info: Label
var _random_chk: CheckBox
var _map_chk: CheckBox
var _site_lbl: Label
var _hour_pick: OptionButton
var _heli_chk: CheckBox
var _tank_chk: CheckBox
var _seed_edit: LineEdit
var _code_edit: LineEdit
var _code_lbl: Label
var _syncing := false


func setup(m: Node) -> void:
	main = m
	_days = Weather.recorded_days()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # clicks off the sheet reach the map

	var sheet := PanelContainer.new()
	add_child(sheet)
	sheet.set_anchor_and_offset(SIDE_LEFT, 0.0, 40)
	sheet.set_anchor_and_offset(SIDE_TOP, 0.0, 40)
	sheet.set_anchor_and_offset(SIDE_RIGHT, 0.0, 600)
	sheet.set_anchor_and_offset(SIDE_BOTTOM, 1.0, -40)
	var outer := VBoxContainer.new()
	sheet.add_child(outer)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 5)
	sc.add_child(v)

	v.add_child(UiTheme.small("FIRST ATTACK  ·  REMOTE AREA", UiTheme.ORANGE, 16))
	v.add_child(UiTheme.heading("Incident setup", 38))
	v.add_child(UiTheme.stripe(110))
	v.add_child(HSeparator.new())

	# 1 weather
	v.add_child(UiTheme.section(1, "Weather"))
	_weather_pick = OptionButton.new()
	for k in Weather.KINDS:
		if k == "Catastrophic":
			continue   # waits for ground crews
		_weather_pick.add_item("%s day (generated)%s" % [k, "  ·  hard" if k == "Extreme" else ""])
	_weather_pick.add_separator("Recorded days")
	for d in _days:
		_weather_pick.add_item(d[1])
	_weather_pick.item_selected.connect(func(_i): _changed())
	v.add_child(_weather_pick)
	_weather_info = UiTheme.small("", UiTheme.MUTED, 16)
	_weather_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_weather_info)
	v.add_child(HSeparator.new())

	# 2 strike
	v.add_child(UiTheme.section(2, "Lightning strike"))
	var grp := ButtonGroup.new()
	_random_chk = CheckBox.new()
	_random_chk.text = "Random remote strike"
	_random_chk.button_group = grp
	_random_chk.toggled.connect(func(on): if on: _changed())
	v.add_child(_random_chk)
	_map_chk = CheckBox.new()
	_map_chk.text = "Pick the spot on the map"
	_map_chk.button_group = grp
	_map_chk.toggled.connect(func(on): if on: _changed())
	v.add_child(_map_chk)
	_site_lbl = UiTheme.small("", UiTheme.MUTED, 16)
	_site_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_site_lbl)
	var hr := HBoxContainer.new()
	hr.add_child(UiTheme.small("Time of strike  ", UiTheme.TEXT, 18))
	_hour_pick = OptionButton.new()
	for h in HOURS:
		_hour_pick.add_item("%02d:00" % h)
	_hour_pick.item_selected.connect(func(_i): _changed())
	hr.add_child(_hour_pick)
	v.add_child(hr)
	v.add_child(UiTheme.small("Spotted from a fire tower about 40 min later. Aircraft stand down at last light, ~20:30.", UiTheme.MUTED, 14))
	v.add_child(HSeparator.new())

	# 3 resources
	v.add_child(UiTheme.section(3, "Resources"))
	var rc := UiTheme.small("Rappel crew (5) and the rap machine: always", UiTheme.MUTED, 16)
	v.add_child(rc)
	_heli_chk = CheckBox.new()
	_heli_chk.text = "%s  ·  medium heli, 1,200 L bucket" % AirSupport.CALLSIGN
	_heli_chk.toggled.connect(func(_on): _changed())
	v.add_child(_heli_chk)
	_tank_chk = CheckBox.new()
	_tank_chk.text = "Air tankers from Mansfield  ·  2 x 3,100 L"
	_tank_chk.toggled.connect(func(_on): _changed())
	v.add_child(_tank_chk)
	v.add_child(HSeparator.new())

	# 4 seed + code
	v.add_child(UiTheme.section(4, "Seed and incident code"))
	var sr := HBoxContainer.new()
	sr.add_theme_constant_override("separation", 8)
	_seed_edit = LineEdit.new()
	_seed_edit.custom_minimum_size = Vector2(130, 0)
	_seed_edit.max_length = 6
	_seed_edit.text_changed.connect(func(_t): _changed())
	sr.add_child(_seed_edit)
	var dice := _small_btn("New seed", _new_seed)
	sr.add_child(dice)
	v.add_child(sr)
	var cr := HBoxContainer.new()
	cr.add_theme_constant_override("separation", 8)
	_code_edit = LineEdit.new()
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.placeholder_text = "Paste a code and press Enter"
	_code_edit.text_submitted.connect(_load_code)
	cr.add_child(_code_edit)
	cr.add_child(_small_btn("Copy", _copy_code))
	v.add_child(cr)
	_code_lbl = UiTheme.small("Same code = same weather, strike and fire.", UiTheme.MUTED, 14)
	_code_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_code_lbl)

	outer.add_child(HSeparator.new())   # Back / Start stay in view below the scrolling form
	var br := HBoxContainer.new()
	var back := _small_btn("Back", func(): back_pressed.emit())
	br.add_child(back)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	br.add_child(sp)
	var go := Button.new()
	go.text = "START  ›"
	go.add_theme_font_size_override("font_size", 26)
	go.add_theme_color_override("font_color", UiTheme.YELLOW)
	go.pressed.connect(func(): start_pressed.emit(cfg.duplicate()))
	br.add_child(go)
	outer.add_child(br)


func _copy_code() -> void:
	DisplayServer.clipboard_set(_code_edit.text)
	_code_lbl.text = "Copied. Send it to someone to play the same fire."
	_code_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))


func _new_seed() -> void:
	_seed_edit.text = str(randi() % 100000)
	_changed()


func _small_btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text.to_upper()
	b.add_theme_font_size_override("font_size", 17)
	b.pressed.connect(cb)
	return b


# ------------------------------------------------------------------ state

func open(c: Dictionary) -> void:
	## Show the sheet filled in from c (defaults for anything missing).
	cfg = Incident.full_cfg(c)
	_fill_controls()
	_changed()


func _fill_controls() -> void:
	_syncing = true
	var wi := 1
	var w := str(cfg.weather)
	if w in Weather.KINDS:
		wi = mini(Weather.KINDS.find(w), 2)
	else:
		for i in _days.size():
			if _days[i][0] == w:
				wi = 4 + i   # 3 ratings + separator
	_weather_pick.select(wi)
	var picked: bool = cfg.site is Vector3 and cfg.site != Vector3.INF
	_map_chk.button_pressed = picked
	_random_chk.button_pressed = not picked
	_hour_pick.select(maxi(HOURS.find(int(cfg.hour)), 0))
	_heli_chk.button_pressed = bool(cfg.heli)
	_tank_chk.button_pressed = bool(cfg.tankers)
	_seed_edit.text = str(cfg.seed)
	_syncing = false
	if picked:
		_site_lbl.text = "Strike placed. Click the map to move it."
		_site_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	_show_marker()


func _changed() -> void:
	if _syncing:
		return
	var wi := _weather_pick.selected
	cfg.weather = Weather.KINDS[wi] if wi < 3 else _days[wi - 4][0]
	cfg.hour = HOURS[maxi(_hour_pick.selected, 0)]
	cfg.heli = _heli_chk.button_pressed
	cfg.tankers = _tank_chk.button_pressed
	cfg.seed = int(_seed_edit.text) if _seed_edit.text.is_valid_int() else 0
	if _random_chk.button_pressed:
		cfg.site = Vector3.INF
	_show_marker()
	_weather_info.text = _weather_text()
	if _random_chk.button_pressed:
		_site_lbl.text = "Somewhere remote: steep forest at least a few km from roads, picked by the seed."
		_site_lbl.add_theme_color_override("font_color", UiTheme.MUTED)
	elif cfg.site == Vector3.INF:
		_site_lbl.text = ">> Click the map to place the strike. Right-drag rotates, wheel zooms."
		_site_lbl.add_theme_color_override("font_color", UiTheme.YELLOW)
	if not _code_edit.has_focus():
		_code_edit.text = encode(cfg, _days)


func _weather_text() -> String:
	var w := Weather.new()
	var rating := ""
	if str(cfg.weather) in Weather.KINDS:
		w.generate(str(cfg.weather), int(cfg.seed))
		rating = str(cfg.weather)
	elif w.load_csv(str(cfg.weather)):
		rating = Incident.rating_of(w)
	var at := w.at((float(cfg.hour) - Weather.START_HOUR) * 3600.0 + 2400.0)
	var s := "Peak FFDI %d (%s).  When the smoke is spotted: %.0f°C, RH %.0f%%, %s %.0f km/h." % [
		w.day_max_ffdi(1), Weather.rating(w.day_max_ffdi(1))[0], at.temp, at.rh, Weather.compass(at.dir), at.wind]
	if rating in ["Extreme", "Catastrophic"]:
		s += "\nRap crews rarely go in on days like this. A crew on its own seldom holds a fire this hot."
	if w.source != "":
		s += "\nRecorded weather: Open-Meteo.com ERA5, CC BY 4.0."
	return s


func _show_marker() -> void:
	main.line_fx.remove_marker(MARKER)
	if cfg.get("site") is Vector3 and cfg.site != Vector3.INF:
		main.line_fx.marker(MARKER, cfg.site, "⚡ Lightning strike", Color(1.0, 0.55, 0.2), 26)


func close() -> void:
	if main.line_fx:
		main.line_fx.remove_marker(MARKER)


func _unhandled_input(e: InputEvent) -> void:
	if not visible or not _map_chk.button_pressed:
		return
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
		var cam: Camera3D = main.rig.cam
		var hit: Variant = main.data.raycast(cam.project_ray_origin(e.position), cam.project_ray_normal(e.position))
		if hit == null:
			return
		get_viewport().set_input_as_handled()
		var p := hit as Vector3
		var why: String = main.incident.site_check(p)
		if why != "":
			_site_lbl.text = "Can't start a fire there: " + why
			_site_lbl.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
			return
		cfg.site = Vector3(roundf(p.x / 10.0) * 10.0, p.y, roundf(p.z / 10.0) * 10.0)
		var d: Dictionary = main.data.describe(main.data.cell_of(p))
		_site_lbl.text = "Strike at %d m in %s. Click again to move it." % [int(p.y), str(d.get("fuel_type", "forest")).to_lower()]
		_site_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
		_changed()


# ------------------------------------------------------------------ codes

static func encode(c: Dictionary, days: Array) -> String:
	## RF-<weather>-<seed>-<hour>-<resources>-<site>, e.g. RF-H-48213-13-HT-R
	## weather: M/H/E or a recorded day's date (20090207); resources: H heli, T tankers, 0 none;
	## site: R random or x.z in tens of metres (1680x1060).
	var w := str(c.weather)
	var wc := w.substr(0, 1) if w in Weather.KINDS else w.get_file().substr(0, 10).replace("-", "")
	var res := ("H" if c.heli else "") + ("T" if c.tankers else "")
	var site := "R"
	if c.site is Vector3 and c.site != Vector3.INF:
		site = "%dx%d" % [roundi(c.site.x / 10.0), roundi(c.site.z / 10.0)]
	return "RF-%s-%d-%d-%s-%s" % [wc, int(c.seed), int(c.hour), res if res != "" else "0", site]


static func decode(code: String, days: Array, data: TerrainData) -> Dictionary:
	## {} if the code doesn't parse.
	var p := code.strip_edges().to_upper().split("-")
	if p.size() != 6 or p[0] != "RF" or not p[2].is_valid_int() or not p[3].is_valid_int():
		return {}
	var c := {"seed": int(p[2]), "hour": clampi(int(p[3]), HOURS[0], HOURS[-1]),
		"heli": "H" in p[4], "tankers": "T" in p[4], "site": Vector3.INF}
	var w := ""
	for k in Weather.KINDS:
		if k.substr(0, 1) == p[1]:
			w = k
	for d in days:
		if str(d[0]).get_file().substr(0, 10).replace("-", "") == p[1]:
			w = d[0]
	if w == "" or w == "Catastrophic":
		return {}
	c.weather = w
	if p[5] != "R":
		var xz := p[5].split("X")
		if xz.size() != 2 or not xz[0].is_valid_int() or not xz[1].is_valid_int():
			return {}
		var x := float(xz[0]) * 10.0
		var z := float(xz[1]) * 10.0
		c.site = Vector3(x, data.height_at(x, z), z)
	return c


func _load_code(code: String) -> void:
	var c := decode(code, _days, main.data)
	_code_edit.release_focus()
	if c.is_empty():
		_code_lbl.text = "That code doesn't look right. It should look like RF-H-48213-13-HT-R."
		_code_lbl.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
		return
	_code_lbl.text = "Code loaded."
	_code_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	open(c)
	if c.site != Vector3.INF:
		_site_lbl.text = "Strike from the code."


static func summary(c: Dictionary) -> String:
	var w := str(c.weather)
	var wt := w + " day" if w in Weather.KINDS else w.get_file().get_basename().substr(11).replace("_", " ").capitalize() + " (" + w.get_file().substr(0, 10) + ")"
	var res := []
	if c.heli: res.append("Helitack")
	if c.tankers: res.append("tankers")
	return "%s  ·  #%d  ·  strike %02d:00  ·  %s  ·  %s" % [wt, int(c.seed), int(c.hour),
		"picked site" if c.site is Vector3 and c.site != Vector3.INF else "random site",
		" + ".join(res) if not res.is_empty() else "crew only"]


static func save_last(c: Dictionary) -> void:
	var o := c.duplicate()
	if o.site is Vector3:
		o.site = [o.site.x, o.site.y, o.site.z] if o.site != Vector3.INF else null
	var f := FileAccess.open(LAST_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(o))


static func load_last() -> Dictionary:
	if not FileAccess.file_exists(LAST_PATH):
		return {}
	var o: Variant = JSON.parse_string(FileAccess.get_file_as_string(LAST_PATH))
	if not (o is Dictionary) or not o.has("weather"):
		return {}
	var s: Variant = o.get("site")
	o.site = Vector3(s[0], s[1], s[2]) if s is Array and s.size() == 3 else Vector3.INF
	o.seed = int(o.get("seed", 1))
	o.hour = int(o.get("hour", Incident.DEFAULT_HOUR))
	if not (str(o.weather) in Weather.KINDS) and not FileAccess.file_exists(str(o.weather)):
		return {}
	return o
