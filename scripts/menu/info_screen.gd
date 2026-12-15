class_name InfoScreen
extends Control
## Read-only pages in the settings-screen style: How to play, Credits and the
## changelog (bundled CHANGELOG.md). open() takes a title and [tab name, BBCode] pages.

signal closed

var _title: Label
var _tabs: TabContainer


func setup(_m: Node) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.025, 0.03, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var cc := CenterContainer.new()
	cc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(cc)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(900, minf(get_viewport_rect().size.y - 80.0, 760.0))
	cc.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	_title = UiTheme.heading("", 38)
	v.add_child(_title)
	v.add_child(UiTheme.stripe(90))
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_tabs)
	v.add_child(HSeparator.new())
	var br := HBoxContainer.new()
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	br.add_child(sp)
	var done := Button.new()
	done.text = "BACK"
	done.add_theme_color_override("font_color", UiTheme.YELLOW)
	done.pressed.connect(close)
	br.add_child(done)
	v.add_child(br)


func open(title: String, pages: Array) -> void:
	_title.text = title.to_upper()
	for c in _tabs.get_children():
		_tabs.remove_child(c)
		c.queue_free()
	for pg in pages:
		var m := MarginContainer.new()
		m.name = pg[0]
		for side in ["left", "right", "top"]:
			m.add_theme_constant_override("margin_" + side, 14)
		var t := RichTextLabel.new()
		t.bbcode_enabled = true
		t.text = pg[1]
		t.scroll_active = true
		t.selection_enabled = false
		t.add_theme_font_size_override("normal_font_size", 18)
		t.add_theme_font_size_override("bold_font_size", 18)
		t.add_theme_font_override("bold_font", UiTheme.font(true))
		t.add_theme_color_override("default_color", UiTheme.TEXT)
		m.add_child(t)
		_tabs.add_child(m)
	_tabs.current_tab = 0
	visible = true


func close() -> void:
	visible = false
	closed.emit()


# ---------------------------------------------------------------- content

static func how_to_pages() -> Array:
	var y := "[color=#ffd62e]"
	var keys := ""
	for grp in SettingsScreen.KEYS:
		keys += "[b]%s%s[/color][/b]\n" % [y, str(grp[0]).to_upper()]
		for k in grp[1]:
			keys += "  [b]%s[/b]   %s\n" % [k[0], k[1]]
		keys += "\n"
	return [
		["The job", """[b]%sYOU LEAD A REMOTE AREA RAPPEL CREW[/color][/b]
Five firefighters who go in by helicopter to lightning fires far from roads, while they're still small.

[b]%sAN INCIDENT[/color][/b]
1. A fire tower spots smoke. You get a brief: where the fire is, the weather, and what's available.
2. Pick an insertion point on the map: upwind of the fire, on ground that isn't too steep, between 120 m and 4 km from it. Press Dispatch.
3. The rap machine flies in, does a lap of the fire, and puts the crew and two gear packs down on ropes.
4. Contain the fire: every part of its edge has to be tracked by control line, direct attack or dead edge, and held for 30 minutes.

[b]%sYOU LOSE IF[/color][/b]
Someone is caught in a burnover, the fire grows past the limit for the day's rating, or it isn't contained by 22:00.

[b]%sHOW CREWS DO IT[/color][/b]
Start from a safe anchor (a road, creek, rock or burnt ground) near the back of the fire and work along the flanks toward the head. Cut line where the edge is live; track it where it's dead, which is much faster. Use aircraft to buy time at the head; line on the ground is what holds it.

New to the game? Start with the [b]Tutorial[/b] on the title screen.""" % [y, y, y, y]],
		["Orders and keys", keys + "Most orders: press the key, then drag a path on the ground or click a point. Hold Shift to add the order to the crew's queue instead of replacing what they're doing."],
		["Reading the fire", """[b]%sTHE FIRE'S SHAPE[/color][/b]
The [b]head[/b] runs with the wind and uphill. The [b]heel[/b] backs slowly into the wind. The [b]flanks[/b] spread sideways. Under the canopy the wind is light, so in this country slope often matters more than wind.

[b]%sTHE EDGE ON THE MAP[/color][/b]
Red edge is live: flame or heat close to it. Amber dashes are dead edge: no heat within about 20 m, safe to track. Solid lines are your control line; dashed lines are orders still to do.

[b]%sMAP LAYERS (0 - 7)[/color][/b]
Fuel load, years since fire, times burnt, last burn severity, fuel type, fire spread (hourly lines) and fire intensity. 0 is the plain terrain. C toggles contours, G a 1 km grid.

[b]%sTHE READOUT AND COMPASS[/color][/b]
Point at the map: the top-right panel gives the vegetation and fuel there, and how a fire would run there now, including how much of the open wind reaches the fuel. The compass shows the wind now and, dashed, after the forecast change.

[b]%sINTENSITY[/color][/b]
Hand line holds fires up to about 700 kW/m. Bucket drops knock down flames to about 3,000 kW/m but dry out. Retardant holds a moderate fire for hours, but hot runs and embers can breach it.""" % [y, y, y, y, y]],
	]


static func credits_pages() -> Array:
	var y := "[color=#ffd62e]"
	var credits := """[b]%sRAPPEL: FIRELINE[/color][/b]   v%s

[b]%sDATA[/color][/b]
Vicmap Elevation 10 m DEM, vegetation (EVC), fire history, roads, water and tree density: © State of Victoria (Department of Energy, Environment and Climate Action; Department of Transport and Planning), CC BY 4.0.
Recorded weather days: Open-Meteo.com, from ERA5 reanalysis (Copernicus Climate Change Service), CC BY 4.0.

[b]%sFIRE MODEL[/color][/b]
Fire spread follows the published McArthur Mark 5 forest and CSIRO grassland models and the PHOENIX approach to fuel and embers. The fuel mapping and its values are this game's own estimates.

[b]%sNOT AFFILIATED[/color][/b]
A work of fiction. Not affiliated with or endorsed by the CFA, Forest Fire Management Victoria, DEECA or the developers of PHOENIX. Crews, callsigns, aircraft and people are fictional or generic.

[b]%sENGINE[/color][/b]
Made with Godot Engine (godotengine.org), MIT licence. Copyright (c) 2014-present Godot Engine contributors; (c) 2007-2014 Juan Linietsky, Ariel Manzur.

[b]%sTHANKS[/color][/b]
Shannon, playtester and rappel firefighter, for keeping it real.
Built with Claude Code.""" % [y, ProjectSettings.get_setting("application/config/version", "dev"), y, y, y, y, y]
	return [["Credits", credits], ["What's new", changelog_bbcode()]]


static func changelog_bbcode() -> String:
	## CHANGELOG.md (bundled with the game) turned into BBCode: headings, bullets, bold, code.
	var f := FileAccess.open("res://CHANGELOG.md", FileAccess.READ)
	if f == null:
		return "Changelog not found."
	var out := ""
	var bold := RegEx.create_from_string("\\*\\*(.+?)\\*\\*")
	var code := RegEx.create_from_string("`([^`]+)`")
	for line in f.get_as_text().split("\n"):
		if line.begins_with("# "):
			continue
		line = line.replace("[", "[lb]")
		line = bold.sub(line, "[b]$1[/b]", true)
		line = code.sub(line, "[code]$1[/code]", true)
		if line.begins_with("## "):
			out += "\n[b][color=#ffd62e]%s[/color][/b]\n" % line.substr(3)
		elif line.begins_with("- "):
			out += "  •  %s\n" % line.substr(2)
		elif line.strip_edges() != "":
			out += line + "\n"
	return out.strip_edges()
