class_name SettingsScreen
extends Control
## Settings: Graphics, Gameplay, Controls (key list), Audio. Changes apply at once
## and are saved when the screen closes.

signal closed

const KEYS := [
	["Camera", [
		["W A S D / arrows", "Pan"], ["Middle-drag", "Grab and pan"], ["Right-drag / Q E", "Rotate"],
		["Wheel", "Zoom toward the cursor"], ["R F", "Tilt"], ["Shift", "Move faster"]]],
	["Time", [["Space", "Pause / resume the sim"], [", .", "Slower / faster"]]],
	["Crew orders", [
		["V", "Move"], ["L", "Cut line"], ["B", "Back burn"], ["K", "Direct attack"], ["T", "Track dead edge"],
		["H", "Hold"], ["Tab", "Find the crew"], ["Enter", "Dispatch (on the brief)"], ["Shift + drag", "Add to the crew's queue"]]],
	["Aircraft", [["X", "Bucket drops (Helitack)"], ["Z", "Bombing run (air tankers)"]]],
	["Map", [["0 - 7", "Map overlays"], ["C", "Contours"], ["G", "1 km grid"], ["I", "Light fire (free play)"], ["Esc", "Cancel a tool, then pause"]]],
]

var main: Node
var _preset: OptionButton
var _ctl := {}          # setting key -> control, for refreshing after a preset / reset
var _building := false


func setup(m: Node) -> void:
	main = m
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.025, 0.03, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var cc := CenterContainer.new()
	cc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(cc)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(940, minf(get_viewport_rect().size.y - 80.0, 780.0))
	cc.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	v.add_child(UiTheme.heading("Settings", 38))
	v.add_child(UiTheme.stripe(90))

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(tabs)
	_building = true
	tabs.add_child(_graphics_tab())
	tabs.add_child(_gameplay_tab())
	tabs.add_child(_controls_tab())
	tabs.add_child(_audio_tab())
	_building = false

	v.add_child(HSeparator.new())
	var br := HBoxContainer.new()
	var rs := Button.new()
	rs.text = "RESET TO DEFAULTS"
	rs.add_theme_font_size_override("font_size", 17)
	rs.pressed.connect(_on_reset)
	br.add_child(rs)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	br.add_child(sp)
	var done := Button.new()
	done.text = "DONE"
	done.add_theme_color_override("font_color", UiTheme.YELLOW)
	done.pressed.connect(close)
	br.add_child(done)
	v.add_child(br)


func _on_reset() -> void:
	GameSettings.reset(main)
	refresh()


func open() -> void:
	refresh()
	visible = true


func close() -> void:
	GameSettings.save()
	visible = false
	closed.emit()


# ------------------------------------------------------------------ tabs

func _page(title: String) -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.name = title
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_theme_constant_override("h_separation", 24)
	g.add_theme_constant_override("v_separation", 10)
	sc.add_child(g)
	return sc


func _grid(sc: ScrollContainer) -> GridContainer:
	return sc.get_child(0) as GridContainer


func _label(g: GridContainer, text: String, hint := "") -> void:
	var l := UiTheme.small(text, UiTheme.TEXT, 18)
	l.custom_minimum_size = Vector2(300, 0)
	l.tooltip_text = hint
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	g.add_child(l)


func _heading(g: GridContainer, text: String) -> void:
	var l := UiTheme.small(text.to_upper(), UiTheme.ORANGE, 15)
	g.add_child(l)
	g.add_child(Control.new())


func _option(g: GridContainer, key: String, text: String, items: Array, hint := "") -> OptionButton:
	_label(g, text, hint)
	var o := OptionButton.new()
	o.custom_minimum_size = Vector2(300, 0)
	o.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for it in items:
		o.add_item(str(it))
	o.item_selected.connect(func(i): if not _building: _put(key, i))
	g.add_child(o)
	_ctl[key] = o
	return o


func _check(g: GridContainer, key: String, text: String, hint := "") -> CheckBox:
	_label(g, text, hint)
	var c := CheckBox.new()
	c.text = ""
	c.toggled.connect(func(on): if not _building: _put(key, on))
	g.add_child(c)
	_ctl[key] = c
	return c


func _slider(g: GridContainer, key: String, text: String, lo: float, hi: float, step: float, fmt: String, hint := "", mul := 1.0) -> HSlider:
	_label(g, text, hint)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(260, 0)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var val := UiTheme.small("", UiTheme.MUTED, 17)
	val.custom_minimum_size = Vector2(70, 0)
	s.value_changed.connect(func(x):
		val.text = fmt % (x * mul)
		if not _building:
			_put(key, x)
	)
	s.set_meta("val", val)
	s.set_meta("fmt", fmt)
	s.set_meta("mul", mul)
	h.add_child(s)
	h.add_child(val)
	g.add_child(h)
	_ctl[key] = s
	return s


func _graphics_tab() -> Control:
	var sc := _page("Graphics")
	var g := _grid(sc)
	_heading(g, "Quality")
	_label(g, "Preset", "Low / Medium for weaker graphics cards. High is how the game shipped.")
	_preset = OptionButton.new()
	_preset.custom_minimum_size = Vector2(300, 0)
	_preset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for p in GameSettings.PRESETS:
		_preset.add_item(p)
	_preset.add_item("Custom")
	_preset.set_item_disabled(GameSettings.PRESETS.size(), true)
	_preset.item_selected.connect(_on_preset)
	g.add_child(_preset)
	_option(g, "shadows", "Shadows", GameSettings.SHADOW_NAMES, "The biggest cost. Near only keeps shadows close to the camera.")
	_option(g, "trees", "Tree detail", GameSettings.TREE_NAMES, "How far out full trees and distant tree cards are drawn.")
	_slider(g, "smoke", "Smoke and flame detail", 0.25, 1.0, 0.05, "%.0f%%", "Share of smoke and flame particles drawn.", 100.0)
	_check(g, "ssao", "Ambient occlusion", "Soft shading in gullies and under trees.")
	_check(g, "glow", "Fire glow", "Bloom on hot flames.")
	_option(g, "aa", "Anti-aliasing", GameSettings.AA_NAMES)
	_slider(g, "scale", "Render scale", 0.5, 1.0, 0.05, "%.0f%%", "Below 100% draws the 3D view smaller and upscales it with FSR: faster, softer.", 100.0)
	_heading(g, "Display")
	_option(g, "window", "Window", GameSettings.WINDOW_NAMES)
	_check(g, "vsync", "V-sync")
	var caps := []
	for c in GameSettings.FPS_CAPS:
		caps.append("No cap" if c == 0 else "%d fps" % c)
	_option(g, "fps_cap", "Frame rate cap", caps)
	return sc


func _on_preset(i: int) -> void:
	if _building or i >= GameSettings.PRESETS.size():
		return
	GameSettings.set_preset(GameSettings.PRESETS[i], main)
	refresh()


func _gameplay_tab() -> Control:
	var sc := _page("Gameplay")
	var g := _grid(sc)
	_heading(g, "Time")
	_option(g, "dispatch_speed", "Speed after dispatch", GameSettings.SPEED_NAMES.slice(1), "Sim speed once the crew is on its way.")
	_check(g, "pause_urgent", "Pause on urgent radio calls", "Burnovers and lost gear. Off: the sim drops to real time instead. (Fire-close warnings never slow the sim.)")
	_heading(g, "Map")
	_check(g, "ghosts", "Crew outlines through trees")
	_check(g, "xray", "Control lines through the canopy", "Cut and tracked line shows through the trees from a distance.")
	_heading(g, "Camera")
	_slider(g, "rot_sens", "Rotate speed", 0.25, 2.5, 0.05, "%.2fx")
	_slider(g, "zoom_sens", "Zoom step", 0.25, 2.0, 0.05, "%.2fx")
	_check(g, "invert_tilt", "Invert tilt (right-drag)")
	_check(g, "edge_pan", "Pan at the screen edge")
	return sc


func _controls_tab() -> Control:
	var sc := ScrollContainer.new()
	sc.name = "Controls"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 40)
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(cols)
	var left := VBoxContainer.new()
	var right := VBoxContainer.new()
	for c in [left, right]:
		c.add_theme_constant_override("separation", 4)
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cols.add_child(c)
	for i in KEYS.size():
		var col: VBoxContainer = left if i < 2 or i == 3 else right
		col.add_child(UiTheme.small(str(KEYS[i][0]).to_upper(), UiTheme.ORANGE, 15))
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 16)
		for kv in KEYS[i][1]:
			var k := UiTheme.small(kv[0], UiTheme.YELLOW, 17)
			k.custom_minimum_size = Vector2(160, 0)
			g.add_child(k)
			g.add_child(UiTheme.small(kv[1], UiTheme.TEXT, 17))
		col.add_child(g)
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, 10)
		col.add_child(gap)
	right.add_child(UiTheme.small("Changing keys comes later.", UiTheme.MUTED, 14))
	return sc


func _audio_tab() -> Control:
	var sc := _page("Audio")
	var g := _grid(sc)
	_slider(g, "vol_master", "Master", 0, 100, 1, "%.0f")
	_slider(g, "vol_effects", "Effects", 0, 100, 1, "%.0f", "Rotors, chainsaws, fire.")
	_slider(g, "vol_radio", "Radio", 0, 100, 1, "%.0f")
	_slider(g, "vol_ambient", "Ambient", 0, 100, 1, "%.0f", "Wind, birds, bush.")
	g.add_child(UiTheme.small("No sound in the game yet: these are ready for when it arrives.", UiTheme.MUTED, 14))
	return sc


# ------------------------------------------------------------------ values

func _put(key: String, v: Variant) -> void:
	if key == "dispatch_speed":
		v = int(v) + 1
	elif key == "fps_cap":
		v = GameSettings.FPS_CAPS[int(v)]
	elif v is int and GameSettings.DEFAULTS[key] is float:
		v = float(v)
	GameSettings.set_value(key, v, main)
	_refresh_preset()


func _refresh_preset() -> void:
	var p := str(GameSettings.get_value("preset"))
	var i := GameSettings.PRESETS.find(p)
	_preset.select(i if i >= 0 else GameSettings.PRESETS.size())


func refresh() -> void:
	_building = true
	for key in _ctl:
		var c: Control = _ctl[key]
		var v: Variant = GameSettings.get_value(key)
		if c is OptionButton:
			var i := int(v)
			if key == "dispatch_speed":
				i -= 1
			elif key == "fps_cap":
				i = maxi(GameSettings.FPS_CAPS.find(int(v)), 0)
			(c as OptionButton).select(i)
		elif c is CheckBox:
			(c as CheckBox).button_pressed = bool(v)
		elif c is HSlider:
			(c as HSlider).value = float(v)
			var lbl: Label = c.get_meta("val")
			lbl.text = str(c.get_meta("fmt")) % (float(v) * float(c.get_meta("mul")))
	_refresh_preset()
	_building = false
