class_name CommandUi
extends CanvasLayer
## Incident screens: the briefing, the crew leader's order panel, the radio log
## and the after-action report. Orders are drawn on the ground with the left
## mouse button (drag for a path; Shift adds to the crew's queue).

const TOOLS := {
	"move": ["V", "Move", "Walk the crew along a path"],
	"cut": ["L", "Cut line", "Rakehoe a control line along the path"],
	"burn": ["B", "Back burn", "Light along the path, on the fire side, with drip torches"],
	"attack": ["K", "Direct attack", "Click the fire edge: the crew works along the open edge from there, knocking down low flames. Or drag a path"],
	"track": ["T", "Track dead edge", "Click a dead (amber) edge: the crew strings out into the black and tracks it, much faster than direct attack. Or drag a path. Not for live edge"],
	"drop": ["X", "Bucket drops", "Click a spot or drag along an edge: the bucket heli cycles drops on it (one ~50 m load per run)"],
	"bomb": ["Z", "Bombing run", "Drag a line: the two air tankers work along it, ~150 m per load. Retardant goes on unburnt fuel ahead of the fire; water/foam knocks flames down. Toggle the load with the Load button"],
}
const LEVEL_COL := [Color(0.85, 0.9, 1.0), Color(1.0, 0.85, 0.35), Color(1.0, 0.35, 0.3), Color(1.0, 0.35, 0.3)]

var main: Node
var inc: Incident
var tool := ""
var _drawing := false
var _draft := PackedVector3Array()
var _queue := false

var brief_panel: PanelContainer
var brief_lbl: Label
var dispatch_btn: Button
var rating_pick: OptionButton
var crew_panel: PanelContainer
var crew_lbl: Label
var task_lbl: Label
var contain_lbl: Label
var air_lbl: Label
var air_chk: CheckBox
var brief_new_btn: Button
var air_btn: Button
var ref_btn: Button
var bomb_lbl: Label
var load_btn: Button
var bars: Array[ProgressBar] = []
var names: Array[Label] = []
var tool_btns := {}
var log_lbl: RichTextLabel
var result_panel: PanelContainer
var result_lbl: Label
var tip_lbl: Label


func setup(m: Node) -> void:
	main = m
	inc = m.incident
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# --- briefing (top centre)
	brief_panel = _panel(root)
	brief_panel.anchor_left = 0.5
	brief_panel.anchor_right = 0.5
	brief_panel.anchor_top = 1.0
	brief_panel.anchor_bottom = 1.0
	brief_panel.offset_left = -560
	brief_panel.offset_right = 170
	brief_panel.offset_top = -330
	brief_panel.offset_bottom = -80
	brief_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var bv := VBoxContainer.new()
	brief_panel.add_child(bv)
	var title := Label.new()
	title.text = "INCIDENT  ·  Lightning fire, remote country"
	_style(title, 20, Color(1.0, 0.75, 0.4))
	bv.add_child(title)
	brief_lbl = Label.new()
	brief_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	brief_lbl.custom_minimum_size = Vector2(700, 0)
	_style(brief_lbl, 14)
	bv.add_child(brief_lbl)
	var br := HBoxContainer.new()
	bv.add_child(br)
	dispatch_btn = Button.new()
	dispatch_btn.text = "Dispatch %s  (Enter)" % main.crew.callsign
	dispatch_btn.focus_mode = Control.FOCUS_NONE
	dispatch_btn.pressed.connect(func(): inc.dispatch())
	br.add_child(dispatch_btn)
	air_chk = CheckBox.new()
	air_chk.text = "Request %s with the crew" % AirSupport.CALLSIGN
	air_chk.button_pressed = true
	air_chk.focus_mode = Control.FOCUS_NONE
	air_chk.toggled.connect(func(on: bool): inc.air_on_dispatch = on)
	br.add_child(air_chk)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	br.add_child(sp)
	rating_pick = OptionButton.new()
	rating_pick.focus_mode = Control.FOCUS_NONE
	# Rap crews go in on Moderate to High days; Extreme is a long shot. They
	# never go in on Catastrophic days (that waits for ground crews).
	for k in Weather.KINDS:
		if k == "Catastrophic":
			continue
		rating_pick.add_item(k + " day" + (" (hard)" if k == "Extreme" else ""))
	rating_pick.select(1)
	br.add_child(rating_pick)
	var ni := Button.new()
	ni.text = "New incident"
	ni.focus_mode = Control.FOCUS_NONE
	ni.pressed.connect(_new_incident)
	br.add_child(ni)
	brief_new_btn = ni
	if main.menu:
		rating_pick.visible = false   # the setup screen picks the weather

	# --- crew panel (bottom centre)
	crew_panel = _panel(root)
	crew_panel.anchor_left = 0.5
	crew_panel.anchor_right = 0.5
	crew_panel.anchor_top = 1.0
	crew_panel.anchor_bottom = 1.0
	crew_panel.offset_left = -560
	crew_panel.offset_right = 170
	crew_panel.offset_top = -270
	crew_panel.offset_bottom = -80
	crew_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var cv := VBoxContainer.new()
	crew_panel.add_child(cv)
	var top := HBoxContainer.new()
	cv.add_child(top)
	crew_lbl = Label.new()
	_style(crew_lbl, 16, Color(0.6, 0.88, 1.0))
	top.add_child(crew_lbl)
	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp2)
	contain_lbl = Label.new()
	_style(contain_lbl, 15)
	top.add_child(contain_lbl)
	task_lbl = Label.new()
	_style(task_lbl, 14)
	cv.add_child(task_lbl)
	var arow := HBoxContainer.new()
	cv.add_child(arow)
	air_lbl = Label.new()
	_style(air_lbl, 13, Color(0.6, 0.8, 1.0))
	air_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arow.add_child(air_lbl)
	air_btn = Button.new()
	air_btn.text = "Request heli"
	air_btn.focus_mode = Control.FOCUS_NONE
	air_btn.pressed.connect(func(): main.air.request(); _refresh_live())
	arow.add_child(air_btn)
	var rel := Button.new()
	rel.text = "Release drops"
	rel.tooltip_text = "Stop the bucket heli's current tasking (it holds near the fire)"
	rel.focus_mode = Control.FOCUS_NONE
	rel.pressed.connect(func(): if main.air.requested: main.air.release())
	arow.add_child(rel)
	ref_btn = Button.new()
	ref_btn.text = "Refuel now"
	ref_btn.tooltip_text = "Quiet spell: send the bucket heli to refuel early. It then stands by at base until you task drops."
	ref_btn.focus_mode = Control.FOCUS_NONE
	ref_btn.pressed.connect(func(): main.air.refuel_now(); _refresh_live())
	arow.add_child(ref_btn)
	var brow := HBoxContainer.new()
	cv.add_child(brow)
	bomb_lbl = Label.new()
	_style(bomb_lbl, 13, Color(1.0, 0.7, 0.72))
	bomb_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bomb_lbl.clip_text = true
	brow.add_child(bomb_lbl)
	var req := Button.new()
	req.text = "Request overhead"
	req.tooltip_text = "Launch the air tankers to circle the fire at 2000 ft. When they report overhead, draw the run (Z) where the fire is by then."
	req.focus_mode = Control.FOCUS_NONE
	req.pressed.connect(func(): main.bombers.request())
	brow.add_child(req)
	load_btn = Button.new()
	load_btn.focus_mode = Control.FOCUS_NONE
	load_btn.tooltip_text = "Load for the next bombing run you draw: retardant (ahead of the fire, lasts for hours) or water/foam (knocks flames down, dries out)"
	load_btn.pressed.connect(func(): main.bombers.kind = "water" if main.bombers.kind == "retardant" else "retardant"; _refresh_live())
	brow.add_child(load_btn)
	var brel := Button.new()
	brel.text = "Release tankers"
	brel.focus_mode = Control.FOCUS_NONE
	brel.tooltip_text = "Stop the air tankers' tasking (loaded aircraft hold near the fire)"
	brel.pressed.connect(func(): main.bombers.release())
	brow.add_child(brel)
	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 10)
	cv.add_child(mrow)
	for i in Crew.SIZE:
		var mb := VBoxContainer.new()
		mb.custom_minimum_size = Vector2(104, 0)
		mrow.add_child(mb)
		var nl := Label.new()
		_style(nl, 12)
		mb.add_child(nl)
		names.append(nl)
		var pb := ProgressBar.new()
		pb.max_value = 100
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(98, 8)
		mb.add_child(pb)
		bars.append(pb)
	var orow := HFlowContainer.new()   # wraps onto a second line rather than widening the panel
	orow.custom_minimum_size = Vector2(700, 0)
	cv.add_child(orow)
	for k in TOOLS:
		var b := Button.new()
		b.text = "%s  %s" % [TOOLS[k][0], TOOLS[k][1]]
		b.tooltip_text = TOOLS[k][2]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_pick_tool.bind(k))
		orow.add_child(b)
		tool_btns[k] = b
	var hb := Button.new()
	hb.text = "H  Hold"
	hb.focus_mode = Control.FOCUS_NONE
	hb.pressed.connect(func(): main.crew.hold())
	orow.add_child(hb)
	var fb := Button.new()
	fb.text = "Tab  Find crew"
	fb.focus_mode = Control.FOCUS_NONE
	fb.pressed.connect(_focus_crew)
	orow.add_child(fb)

	tip_lbl = Label.new()
	tip_lbl.anchor_left = 0.5
	tip_lbl.anchor_right = 0.5
	tip_lbl.anchor_top = 1.0
	tip_lbl.anchor_bottom = 1.0
	tip_lbl.offset_left = -560
	tip_lbl.offset_top = -268
	_style(tip_lbl, 14, Color(1.0, 1.0, 0.75))
	root.add_child(tip_lbl)

	# --- radio log (right, above the help text)
	var lp := _panel(root)
	lp.anchor_left = 1.0
	lp.anchor_right = 1.0
	lp.anchor_top = 1.0
	lp.anchor_bottom = 1.0
	lp.offset_left = -420
	lp.offset_right = -12
	lp.offset_top = -330
	lp.offset_bottom = -80
	lp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_lbl = RichTextLabel.new()
	log_lbl.bbcode_enabled = true
	log_lbl.scroll_following = true
	log_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_lbl.add_theme_font_size_override("normal_font_size", 13)
	lp.add_child(log_lbl)

	# --- result
	result_panel = _panel(root)
	result_panel.anchor_left = 0.5
	result_panel.anchor_right = 0.5
	result_panel.anchor_top = 0.5
	result_panel.anchor_bottom = 0.5
	result_panel.offset_left = -280
	result_panel.offset_right = 280
	result_panel.offset_top = -150
	var rv := VBoxContainer.new()
	result_panel.add_child(rv)
	result_lbl = Label.new()
	result_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result_lbl.custom_minimum_size = Vector2(540, 0)
	_style(result_lbl, 16)
	rv.add_child(result_lbl)
	var rr := HBoxContainer.new()
	rv.add_child(rr)
	var again := Button.new()
	again.text = "New incident"
	again.focus_mode = Control.FOCUS_NONE
	again.pressed.connect(_new_incident)
	rr.add_child(again)
	var keep := Button.new()
	keep.text = "Keep watching"
	keep.focus_mode = Control.FOCUS_NONE
	keep.pressed.connect(func(): result_panel.visible = false)
	rr.add_child(keep)
	if main.menu:
		var tt := Button.new()
		tt.text = "Title screen"
		tt.focus_mode = Control.FOCUS_NONE
		tt.pressed.connect(main.enter_title)
		rr.add_child(tt)

	inc.changed.connect(_refresh)
	_refresh()


func _panel(root: Control) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.07, 0.78)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", sb)
	root.add_child(p)
	return p


func _style(l: Label, size: int, col := Color(1, 1, 1)) -> void:
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 4)


func set_resources(heli: bool, tankers: bool) -> void:
	## Hide the controls for aircraft the incident setup left out.
	air_chk.button_pressed = heli
	air_chk.visible = heli
	air_btn.get_parent().visible = heli
	load_btn.get_parent().visible = tankers
	tool_btns["drop"].visible = heli
	tool_btns["bomb"].visible = tankers


func set_tutorial(on: bool) -> void:
	## The tutorial fixes the incident: no weather pick, no new incident, and 331 is
	## requested later in the lesson rather than with the crew.
	if on:
		air_chk.button_pressed = false
		air_chk.visible = false
	rating_pick.visible = not on and main.menu == null
	brief_new_btn.visible = not on


func _new_incident() -> void:
	result_panel.visible = false
	if main.menu:
		main.open_setup()
		return
	_pick_tool("")
	inc.start(Weather.KINDS[rating_pick.selected], randi() % 100000)


func _pick_tool(k: String) -> void:
	tool = "" if tool == k else k
	for t in tool_btns:
		tool_btns[t].set_pressed_no_signal(t == tool)
	_drawing = false
	_draft = PackedVector3Array()
	main.line_fx.clear("crew_draft")
	if tool != "":
		main.hud.ignite_btn.button_pressed = false


func _focus_crew() -> void:
	var c: Crew = main.crew
	var p: Vector3 = c.head if c.head != Vector3.INF else (main.heli.global_position if main.heli.visible else inc.site)
	if p == Vector3.INF:
		return
	main.rig.look_at_point(Vector3(p.x, main.data.height_at(p.x, p.z), p.z), 400.0, main.rig.yaw, deg_to_rad(-35.0))


# ---------------------------------------------------------------- input

func _unhandled_key_input(e: InputEvent) -> void:
	if not (e is InputEventKey and e.pressed and not e.echo):
		return
	match e.keycode:
		KEY_V: _pick_tool("move")
		KEY_L: _pick_tool("cut")
		KEY_B: _pick_tool("burn")
		KEY_K: _pick_tool("attack")
		KEY_X: _pick_tool("drop")
		KEY_Z: _pick_tool("bomb")
		KEY_T: _pick_tool("track")
		KEY_H: main.crew.hold()
		KEY_TAB: _focus_crew()
		KEY_ESCAPE: _pick_tool("")
		KEY_ENTER, KEY_KP_ENTER: inc.dispatch()
		_: return
	get_viewport().set_input_as_handled()


func _unhandled_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton or e is InputEventMouseMotion):
		return
	if inc.state == "brief" and e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
		var p: Variant = _pick(e.position)
		if p != null:
			var why := inc.set_insertion(p)
			if why != "":
				inc._say(why, 1)
		get_viewport().set_input_as_handled()
		return
	if tool == "":
		return
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			var p: Variant = _pick(e.position)
			if p == null:
				return
			_drawing = true
			_queue = e.shift_pressed
			_draft = PackedVector3Array([p])
		elif _drawing:
			_drawing = false
			_issue()
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseMotion and _drawing:
		var p: Variant = _pick(e.position)
		if p == null:
			return
		var step := maxf(main.rig.dist * 0.006, 5.0)
		if (p as Vector3).distance_to(_draft[_draft.size() - 1]) >= step:
			_draft.append(p)
			main.line_fx.set_line("crew_draft", main.line_fx.drape(_draft), "draft")


func _pick(mp: Vector2) -> Variant:
	var cam: Camera3D = main.rig.cam
	return main.data.raycast(cam.project_ray_origin(mp), cam.project_ray_normal(mp))


func _issue() -> void:
	main.line_fx.clear("crew_draft")
	var pts := _draft
	_draft = PackedVector3Array()
	if pts.is_empty():
		return
	if pts.size() < 2 and (tool == "cut" or tool == "burn"):
		inc._say("Drag along the ground to draw the line.", 1)
		return
	if tool == "drop":
		main.air.task(_simplify(pts))
		return
	if tool == "bomb":
		main.bombers.task(_simplify(pts))
		return
	main.crew.order(tool, _simplify(pts), _queue)


static func _simplify(pts: PackedVector3Array) -> PackedVector3Array:
	if pts.size() < 3:
		return pts
	var out := PackedVector3Array([pts[0]])
	for i in range(1, pts.size() - 1):
		var a := out[out.size() - 1]
		var b := pts[i]
		var c := pts[i + 1]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var bc := Vector2(c.x - b.x, c.z - b.z)
		if ab.length() > 40.0 or absf(ab.angle_to(bc)) > 0.15:
			out.append(b)
	out.append(pts[pts.size() - 1])
	return out


# ---------------------------------------------------------------- display

func _process(_dt: float) -> void:
	if Engine.get_process_frames() % 6 == 0:
		_refresh_live()


func _refresh() -> void:
	var st := inc.state
	brief_panel.visible = st == "prerun" or st == "brief" or st == "none"
	crew_panel.visible = st == "inbound" or st == "ground" or st == "won" or st == "lost"
	var ended := st == "won" or st == "lost"
	if ended and not _seen_result:
		_seen_result = true
		result_panel.visible = true
		result_lbl.text = "\n".join(inc.report)
		result_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6) if st == "won" else Color(1.0, 0.6, 0.5))
	elif not ended:
		_seen_result = false
		result_panel.visible = false
	dispatch_btn.disabled = st != "brief" or inc.insert_at == Vector3.INF
	var lines := PackedStringArray()
	for m in inc.messages.slice(maxi(inc.messages.size() - 12, 0)):
		var hr: float = Weather.START_HOUR + m[0] / 3600.0
		lines.append("[color=#%s]%s  %s[/color]" % [LEVEL_COL[m[2]].to_html(false), Weather.clock(hr), m[1]])
	log_lbl.text = "\n".join(lines)
	_refresh_live()


var _seen_result := false


func _refresh_live() -> void:
	var st := inc.state
	var f: FireSim = main.fire
	var w: Dictionary = f.w
	if brief_panel.visible:
		if st == "prerun":
			brief_lbl.text = "Smoke reported... (the fire has been burning unseen)"
		else:
			var lines := PackedStringArray()
			lines.append("Fire: about %.1f ha, burning in %s." % [maxf(f.burnt_ha(), 0.1), main.data.describe(main.data.cell_of(inc.site)).get("fuel_type", "forest")])
			lines.append("Weather now: %.0f°C, RH %.0f%%, %s %.0f km/h, FFDI %d (%s).  %s" % [
				w.temp, w.rh, Weather.compass(w.dir), w.wind, w.ffdi, Weather.rating(w.ffdi)[0], main.weather.forecast(f.t_now)])
			dispatch_btn.text = "Dispatch %s  (Enter)" % main.crew.callsign
			lines.append("%s (%d, rappel) on standby. Fly-in: about %d min after dispatch. Rappel needs ground under %d°, 120 m - 4 km from the fire." % [
				main.crew.callsign, Crew.SIZE, int((Helicopter.SPINUP + 900.0) / 60.0), 32])
			lines.append("%s (light helitack, %d L bucket) can come too: about %d min to the first drop, daylight only." % [
				AirSupport.CALLSIGN, int(AirSupport.LOAD_L), int((AirSupport.SPINUP + 600.0) / 60.0)])
			lines.append("Win: the whole fire edge tracked (control line, direct attack or dead edge), held 30 min. Lose: a burnover, more than %d ha, or not contained by 22:00." % int(Incident.ESCAPE_HA.get(inc.rating, 40.0)))
			lines.append("" if inc.insert_at != Vector3.INF else ">> Click the map to choose an insertion point.")
			brief_lbl.text = "\n".join(lines)
	if crew_panel.visible:
		var c: Crew = main.crew
		var h: Helicopter = main.heli
		var hs := ""
		match h.state:
			"spinup": hs = "Helicopter starting up, over the fire in %d min" % int(h.eta / 60.0)
			"outbound": hs = "Helicopter inbound, %d min" % int(maxf(h.eta - Helicopter.RECON, 0.0) / 60.0)
			"recon": hs = "Helicopter doing a lap of the fire"
			"approach": hs = "Helicopter coming to the hover"
			"hover":
				var packs := 0
				for pk in c.packs:
					if pk.state == "ground":
						packs += 1
				hs = "Rappelling: %d of %d down" % [c.on_ground(), Crew.SIZE] if c.on_ground() < Crew.SIZE \
					else "Lowering gear packs: %d of %d down" % [packs, Crew.PACKS]
		crew_lbl.text = "%s  ·  %s" % [c.callsign, hs if hs != "" else "%d on the ground" % c.on_ground()]
		air_lbl.text = main.air.status_text()
		air_btn.visible = not main.air.requested
		ref_btn.disabled = not main.air.can_refuel_now()
		bomb_lbl.text = main.bombers.status_text()
		load_btn.text = "Load: %s" % ("Retardant" if main.bombers.kind == "retardant" else "Water/foam")
		task_lbl.text = c.task_text + ("   ·   %d more order(s) queued" % (c.orders.size() - 1) if c.orders.size() > 1 else "")
		if inc.contained:
			contain_lbl.text = "EDGE TRACKED %d / %d min" % [int((f.t_now - inc.contained_since) / 60.0), int(Incident.HOLD / 60.0)]
			contain_lbl.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5))
		elif st == "ground" or st == "inbound":
			contain_lbl.text = "Untracked edge %s (live %s, dead %s)  ·  %.1f / %d ha" % [Crew._dist_text(inc.open_m), Crew._dist_text(inc.open_m - inc.dead_m),
				Crew._dist_text(inc.dead_m), f.burnt_ha(), int(Incident.ESCAPE_HA.get(inc.rating, 40.0))]
			contain_lbl.add_theme_color_override("font_color", Color(1.0, 0.6, 0.45))
		for i in Crew.SIZE:
			var mb: Dictionary = c.members[i]
			names[i].text = "%s%s" % [mb.name, " (lead)" if i == 0 else ("  INJURED" if mb.state == "injured" else "")]
			bars[i].value = mb.fat * 100.0
			bars[i].modulate = Color(0.5, 0.9, 0.5).lerp(Color(1.0, 0.3, 0.2), mb.fat)
	if tool != "":
		tip_lbl.text = "%s: %s. Drag on the ground%s.%s Esc: cancel." % [TOOLS[tool][1], TOOLS[tool][2],
			" (or click a point)" if tool in ["move", "attack", "drop", "track", "bomb"] else "", "" if tool in ["drop", "bomb"] else " Shift: add to queue."]
	else:
		tip_lbl.text = ""
