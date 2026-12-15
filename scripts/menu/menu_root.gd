class_name MenuRoot
extends CanvasLayer
## Front-end screens over the live world: loading cover, title (with a slow
## flyover of a demo fire), and the Esc pause menu. Keeps running while the
## tree is paused.

const DEMO_FIRE := Vector3(16800, 0, 10600)    # forested spur west of Mt Buller
const DEMO_LOOK := Vector3(17000, 0, 11000)    # orbit centre: the fire with Buller behind
const DEMO_HOUR := 12.5
const DEMO_PRERUN := 7200.0                    # s burnt before the title shows

var main: Node
var mode := "loading"          # loading, title, setup, play, pause
var setup_screen: SetupScreen
var settings_screen: SettingsScreen
var info_screen: InfoScreen
var _info_from: Button        # the button to give focus back to when the info screen closes
var _continue_btn: Button
var _continue_lbl: Label
var _t := 0.0
var _cover: ColorRect
var _cover_lbl: Label
var _title: Control
var _pause: Control
var _fade := 0.0
var _title_first: Button
var _pause_btns := {}


func setup(m: Node) -> void:
	main = m
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	var th := UiTheme.get_theme()

	_title = _build_title()
	_title.theme = th
	add_child(_title)
	_pause = _build_pause()
	_pause.theme = th
	add_child(_pause)
	settings_screen = SettingsScreen.new()
	settings_screen.theme = th
	settings_screen.visible = false
	settings_screen.closed.connect(_on_settings_closed)
	setup_screen = SetupScreen.new()
	setup_screen.theme = th
	add_child(setup_screen)
	setup_screen.setup(main)
	setup_screen.start_pressed.connect(func(c): main.start_incident(c))
	setup_screen.back_pressed.connect(func(): main.enter_title())
	add_child(settings_screen)
	settings_screen.setup(main)
	info_screen = InfoScreen.new()
	info_screen.theme = th
	info_screen.visible = false
	info_screen.closed.connect(func(): if _info_from: _info_from.grab_focus())
	add_child(info_screen)
	info_screen.setup(main)

	_cover = ColorRect.new()
	_cover.color = Color(0.03, 0.035, 0.04)
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_cover)
	var cv := VBoxContainer.new()
	cv.set_anchors_preset(Control.PRESET_CENTER)
	cv.grow_horizontal = Control.GROW_DIRECTION_BOTH
	cv.grow_vertical = Control.GROW_DIRECTION_BOTH
	cv.alignment = BoxContainer.ALIGNMENT_CENTER
	_cover.add_child(cv)
	var h := UiTheme.heading("Rappel: Fireline", 48)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cv.add_child(h)
	_cover_lbl = UiTheme.small("Loading the Buller country…", UiTheme.MUTED, 18)
	_cover_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cv.add_child(_cover_lbl)
	_show("loading")


func loading_text(s: String) -> void:
	_cover_lbl.text = s


# ------------------------------------------------------------------ title

func _build_title() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# darkening wash over the left third so the menu reads against the bush
	var wash := TextureRect.new()
	var g := Gradient.new()
	g.set_color(0, Color(0.03, 0.04, 0.05, 0.92))
	g.set_color(1, Color(0.03, 0.04, 0.05, 0.0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_to = Vector2(1, 0)
	gt.width = 256
	gt.height = 4
	wash.texture = gt
	wash.stretch_mode = TextureRect.STRETCH_SCALE
	wash.anchor_bottom = 1.0
	wash.offset_right = 900
	wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(wash)

	var col := VBoxContainer.new()
	col.anchor_bottom = 1.0
	col.offset_left = 80
	col.offset_right = 560
	col.offset_top = 90
	col.offset_bottom = -50
	col.add_theme_constant_override("separation", 6)
	root.add_child(col)

	col.add_child(UiTheme.small("REMOTE AREA RAPPEL CREW  ·  VICTORIAN ALPS", UiTheme.ORANGE, 17))
	col.add_child(UiTheme.heading("Rappel:", 44))
	col.add_child(UiTheme.heading("Fireline", 84))
	col.add_child(UiTheme.stripe(150, UiTheme.ORANGE, 5))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 46)
	col.add_child(gap)

	_continue_btn = _button("Continue last setup", _on_continue)
	col.add_child(_continue_btn)
	_continue_lbl = UiTheme.small("", UiTheme.MUTED, 14)
	_continue_lbl.custom_minimum_size = Vector2(0, 0)
	col.add_child(_continue_lbl)
	for b in [["New incident", _on_new_incident], ["Tutorial", _on_tutorial], ["Free play (sandbox)", _on_sandbox],
			["How to play", open_how_to], ["Settings", open_settings], ["Credits", open_credits], ["Quit", _on_quit]]:
		var btn := _button(b[0], b[1])
		col.add_child(btn)
		if _title_first == null:
			_title_first = btn

	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(fill)
	var ver := Button.new()
	ver.flat = true
	ver.text = "v%s  ·  What's new" % ProjectSettings.get_setting("application/config/version", "dev")
	ver.alignment = HORIZONTAL_ALIGNMENT_LEFT
	ver.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	ver.add_theme_font_size_override("font_size", 15)
	ver.add_theme_color_override("font_color", UiTheme.MUTED)
	ver.pressed.connect(func(): open_credits(1))
	col.add_child(ver)
	col.add_child(UiTheme.small("Terrain, vegetation and fire history © State of Victoria (DEECA), CC BY 4.0", Color(UiTheme.MUTED, 0.7), 13))
	return root


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text.to_upper()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(340, 0)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.pressed.connect(cb)
	return b


func _on_new_incident() -> void:
	main.open_setup()


func _on_tutorial() -> void:
	main.start_tutorial()


func _on_continue() -> void:
	var c := SetupScreen.load_last()
	if not c.is_empty():
		main.start_incident(c)


func _on_sandbox() -> void:
	main.start_sandbox()


func _on_quit() -> void:
	get_tree().quit()


func show_title() -> void:
	_t = 0.0
	var last := SetupScreen.load_last()
	_continue_btn.visible = not last.is_empty()
	_continue_lbl.visible = not last.is_empty()
	if not last.is_empty():
		_continue_lbl.text = "      " + SetupScreen.summary(last)
	_show("title")
	if not last.is_empty():
		_continue_btn.grab_focus()


func show_setup(c: Dictionary) -> void:
	setup_screen.open(c)
	_show("setup")


# ------------------------------------------------------------------ pause

func _build_pause() -> Control:
	var root := ColorRect.new()
	root.color = Color(0.02, 0.025, 0.03, 0.55)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(420, 0)
	root.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	p.add_child(v)
	v.add_child(UiTheme.small("SIM PAUSED", UiTheme.ORANGE, 16))
	v.add_child(UiTheme.heading("Paused", 40))
	v.add_child(UiTheme.stripe(90))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 14)
	v.add_child(gap)
	for b in [["Resume", resume], ["Restart incident", _on_restart], ["New incident", _on_pause_new],
			["Settings", open_settings], ["How to play", open_how_to], ["Quit to title", _on_to_title], ["Quit to desktop", _on_quit]]:
		var btn := _button(b[0], b[1])
		_pause_btns[b[0]] = btn
		v.add_child(btn)
	return root


func open_pause() -> void:
	var in_inc: bool = main.cmd != null and main.cmd.visible
	_pause_btns["Restart incident"].visible = in_inc
	_pause_btns["New incident"].visible = in_inc
	get_tree().paused = true
	_show("pause")
	_pause_btns["Resume"].grab_focus()


func open_settings() -> void:
	settings_screen.open()


func open_how_to() -> void:
	_info_from = get_viewport().gui_get_focus_owner() as Button
	info_screen.open("How to play", InfoScreen.how_to_pages())


func open_credits(tab := 0) -> void:
	_info_from = get_viewport().gui_get_focus_owner() as Button
	info_screen.open("Credits", InfoScreen.credits_pages())
	(info_screen.find_children("*", "TabContainer", true, false)[0] as TabContainer).current_tab = tab


func _on_settings_closed() -> void:
	if mode == "pause":
		_pause_btns["Settings"].grab_focus()
	elif mode == "title":
		_title_first.grab_focus()


func resume() -> void:
	get_tree().paused = false
	_show("play")


func _on_restart() -> void:
	resume()
	main.restart_incident()


func _on_pause_new() -> void:
	resume()
	main.open_setup()


func _on_to_title() -> void:
	get_tree().paused = false
	main.enter_title()


# ------------------------------------------------------------------ common

func _show(m: String) -> void:
	mode = m
	_title.visible = m == "title"
	_pause.visible = m == "pause"
	setup_screen.visible = m == "setup"
	if m != "setup":
		setup_screen.close()
	if m == "title":
		_fade = 1.0
	elif m != "loading":
		_cover.visible = false
	if m == "title":
		_title_first.grab_focus()


func _input(e: InputEvent) -> void:
	if not (e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE):
		return
	if settings_screen.visible:
		settings_screen.close()
		get_viewport().set_input_as_handled()
		return
	if info_screen.visible:
		info_screen.close()
		get_viewport().set_input_as_handled()
		return
	match mode:
		"pause":
			resume()
		"setup":
			if get_viewport().gui_get_focus_owner() is LineEdit:
				get_viewport().gui_get_focus_owner().release_focus()
			else:
				main.enter_title()
		"play":
			# Esc first drops an order tool or the light-fire tool; only then pauses
			if main.cmd and main.cmd.visible and main.cmd.tool != "":
				return
			if main.hud.ignite_btn.button_pressed:
				main.hud.ignite_btn.button_pressed = false
			else:
				open_pause()
		_:
			return
	get_viewport().set_input_as_handled()


func _process(dt: float) -> void:
	if _fade > 0.0 and mode == "title":
		# the cover fades away once the demo fire has had its prerun
		if main.fire.turbo_to <= main.fire.t_now:
			_fade = maxf(_fade - dt * 1.2, 0.0)
		_cover.visible = _fade > 0.0
		_cover.modulate.a = _fade
		_cover.mouse_filter = Control.MOUSE_FILTER_STOP if _fade > 0.5 else Control.MOUSE_FILTER_IGNORE
	if mode != "title":
		return
	# slow drift around the fire, Mt Buller staying behind it
	_t += dt
	var yaw := deg_to_rad(-118.0 + 28.0 * sin(_t * 0.035))
	var dist := 2500.0 + 450.0 * sin(_t * 0.051 + 1.0)
	var pitch := deg_to_rad(-15.0 + 3.0 * sin(_t * 0.027))
	var p := DEMO_LOOK + Vector3(160.0 * sin(_t * 0.02), 0, 120.0 * cos(_t * 0.023))
	main.rig.look_at_point(p, dist, yaw, pitch)
