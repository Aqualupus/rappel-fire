class_name Tutorial
extends Node
## Guided first incident: Mel, the crew leader, talks the player through one
## Moderate-day fire. The script is data (_build_steps): each step shows a card,
## says its radio line, and waits for its done() check, holding the sim where
## the player has to act. See docs/tutorial_design.md.

const CFG := {"weather": "Moderate", "seed": 5, "hour": 9.0, "heli": true, "tankers": false}
const VOICE := "Mel"
const RUN_SPEED := 2              # FireSim.SPEEDS index (5x) the sim resumes at after a hold

var main: Node
var active := false
var auto := false                 # test: each step performs its own action (--tutorialtest)
var steps: Array = []
var i := -1
var _snap := {}                   # camera and counters when the step began
var _held := false
var _t := 0.0                     # real seconds in this step
var _suggest := Vector3.INF
var _failed := false
var _skip_to := ""

var _layer: CanvasLayer
var _card: PanelContainer
var _count: Label
var _title: Label
var _body: Label
var _hint: Label
var _next_btn: Button
var _skip_btn: Button
var _again_btn: Button
var _title_btn: Button


func setup(m: Node) -> void:
	main = m
	steps = _build_steps()
	_build_ui()


# ---------------------------------------------------------------- running

func begin(at := "") -> void:
	## Start (or restart) the tutorial incident, optionally jumping to a step id.
	active = true
	_failed = false
	_skip_to = at
	_suggest = Vector3.INF
	main.incident.start_cfg(CFG)
	main.cmd.set_tutorial(true)               # sets air_on_dispatch off: 331 comes in the heli lesson
	i = -1
	_layer.visible = true
	_go(0)


func stop() -> void:
	if not active:
		return
	active = false
	_release()
	main.cmd.set_tutorial(false)
	_layer.visible = false
	main.line_fx.clear("tut_suggest")
	i = -1


func _go(n: int) -> void:
	if i >= 0 and i < steps.size():
		if auto:
			print("tutorial: done %s at %s" % [steps[i].id, Weather.clock(main.fire.w.hour)])
		_release()
	i = n
	if i >= steps.size():
		_to_title()
		return
	var s: Dictionary = steps[i]
	_t = 0.0
	_snap = {"dist": main.rig.dist, "yaw": main.rig.yaw, "pitch": main.rig.pitch, "pivot": main.rig.pivot,
		"line": main.crew.line_m, "track": main.crew.track_m, "drops": main.air.drops}
	if s.has("enter"):
		s.enter.call()
	if s.get("hold", false):
		_held = true
		main.fire.speed_i = 0
		main.hud._set_speed(0)
	if s.has("say") and main.incident.state != "none":
		main.incident._say("%s: %s" % [VOICE, s.say], 0)
	_show_step(s)
	if auto:
		print("tutorial: step %d %s" % [i, s.id])


func _release() -> void:
	## End a hold: start the clock again for the steps that let the sim run.
	if _held:
		_held = false
		if main.incident.state in ["inbound", "ground"]:
			main.fire.speed_i = 4 if auto else maxi(main.fire.speed_i, RUN_SPEED)
			main.hud._set_speed(main.fire.speed_i)


func _process(delta: float) -> void:
	if not active or i < 0 or i >= steps.size():
		return
	_t += delta
	var inc: Incident = main.incident
	if inc.state == "lost" and not _failed:
		_fail()
		return
	if _failed:
		return
	var s: Dictionary = steps[i]
	# jumping in at a step (--tutorial=id): earlier steps do their auto action and pass
	var skipping: bool = _skip_to != "" and s.id != _skip_to
	if _skip_to != "" and s.id == _skip_to:
		_skip_to = ""
	if (auto or skipping) and s.has("auto") and _t > (0.3 if skipping else 1.0):
		s.auto.call()
	if s.done.call() or (s.get("next", false) and (skipping or (auto and _t > 1.0))):
		_go(i + 1)


func _fail() -> void:
	_failed = true
	_release()
	main.cmd.result_panel.visible = false     # the card says it, with Try again
	_count.text = "TUTORIAL"
	_title.text = "The fire got away"
	_body.text = main.incident.outcome + "\n\nIt happens to everyone. Run it again: get the line in at the head early and keep the crew working."
	_hint.text = ""
	_next_btn.visible = false
	_skip_btn.visible = false
	_again_btn.visible = true
	_title_btn.visible = true
	if auto:
		print("tutorial: lost at step %s: %s" % [steps[i].id, main.incident.outcome])


# ---------------------------------------------------------------- card

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 15                         # over the HUD, under the menus (20)
	_layer.visible = false
	add_child(_layer)
	var top := MarginContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	top.add_theme_constant_override("margin_top", 70)
	top.grow_horizontal = Control.GROW_DIRECTION_BOTH
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(top)
	_card = PanelContainer.new()
	_card.theme = UiTheme.get_theme()
	_card.custom_minimum_size = Vector2(560, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiTheme.SLATE
	sb.border_color = UiTheme.ORANGE
	sb.border_width_left = 4
	sb.set_content_margin_all(14)
	sb.content_margin_left = 18
	_card.add_theme_stylebox_override("panel", sb)
	top.add_child(_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	_card.add_child(v)
	_count = UiTheme.small("", UiTheme.ORANGE, 14)
	v.add_child(_count)
	_title = UiTheme.heading("", 26)
	v.add_child(_title)
	_body = UiTheme.small("", UiTheme.TEXT, 17)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(540, 0)
	v.add_child(_body)
	_hint = UiTheme.small("", UiTheme.YELLOW, 15)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_hint)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	v.add_child(row)
	_next_btn = _btn("Next", func(): _go(i + 1))
	_again_btn = _btn("Try again", func(): begin())
	_title_btn = _btn("Title screen", _to_title)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_skip_btn = _btn("Skip step", func(): _go(i + 1))
	var exit_btn := _btn("Exit tutorial", _to_title)
	for b in [_next_btn, _again_btn, _title_btn, fill, _skip_btn, exit_btn]:
		row.add_child(b)


func _btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text.to_upper()
	b.focus_mode = Control.FOCUS_NONE         # keep keys for the game
	b.pressed.connect(cb)
	return b


func _show_step(s: Dictionary) -> void:
	_count.text = "TUTORIAL  ·  %d / %d" % [i + 1, steps.size()]
	_title.text = s.title
	_body.text = s.body
	_hint.text = "Sim paused until you do it." if s.get("hold", false) else ""
	var info: bool = s.get("next", false)
	_next_btn.visible = info
	_next_btn.text = "TITLE SCREEN" if i == steps.size() - 1 else "NEXT"
	_skip_btn.visible = not info
	_again_btn.visible = false
	_title_btn.visible = false


func _to_title() -> void:
	stop()
	if main.menu:
		main.enter_title()


# ---------------------------------------------------------------- helpers

func _crew_doing(kinds: Array) -> bool:
	for o in main.crew.orders:
		if o.kind in kinds:
			return true
	return false


func _suggest_insertion() -> void:
	## A workable spot upwind of the fire, marked on the map during the brief.
	var inc: Incident = main.incident
	var from: float = deg_to_rad(main.fire.w.dir)
	for k in 24:
		var a: float = from + (k / 2) * 0.35 * (1.0 if k % 2 == 0 else -1.0)
		for r in [260.0, 340.0, 420.0]:
			var p: Vector3 = inc.site + Vector3(sin(a), 0, -cos(a)) * r
			p.y = main.data.height_at(p.x, p.z)
			if main.data.in_map(main.data.cell_of(p)) and main.crew._slope_deg(p) < 22.0:
				_suggest = p
				main.line_fx.marker("tut_suggest", p, "Suggested insertion", Color(1.0, 0.84, 0.18), 22)
				return


func _auto_track() -> void:
	## Test: queue tracking from the first dead edge point, or move on if there isn't one yet.
	var inc: Incident = main.incident
	if inc.dead_pts.size() > 0:
		main.crew.order("track", PackedVector3Array([inc.dead_pts[0]]))
	elif _t > 20.0:
		_go(i + 1)


func _auto_work() -> void:
	## Test: what a player keeps doing while the fire's open: track dead edge whenever
	## there is some (much faster than line), else cut close around the live edge.
	if _t < 2.0 or _crew_doing(["track", "track_edge"]):
		return
	var inc: Incident = main.incident
	var head: Vector3 = main.crew.head
	if inc.dead_pts.size() > 0:
		var best: Vector3 = inc.dead_pts[0]
		for p in inc.dead_pts:
			if p.distance_to(head) < best.distance_to(head):
				best = p
		main.crew.order("track", PackedVector3Array([best]))
	elif inc.open_pts.size() > 0 and main.crew.orders.is_empty():
		main.crew.order("cut", _ring(30.0))
	_t = 0.0


func _ring(extra: float) -> PackedVector3Array:
	## Test: a closed line around the fire box, starting next to the crew.
	var c: Vector2 = Vector2(main.fire._box.get_center()) * main.data.cell
	var r: float = Vector2(main.fire._box.size).length() * 0.5 * main.data.cell + extra
	var a0: float = (Vector2(main.crew.head.x, main.crew.head.z) - c).angle()
	var pts := PackedVector3Array()
	for k in 33:
		var a: float = a0 + TAU * k / 32.0
		pts.append(Vector3(c.x + cos(a) * r, 0, c.y + sin(a) * r))
	return pts


# ---------------------------------------------------------------- the script

func _build_steps() -> Array:
	var inc := func() -> Incident: return main.incident
	var rig := func() -> CamRig: return main.rig
	return [
		{"id": "report", "title": "Fire report",
			"body": "A fire tower has spotted smoke. Stand by while the report comes in.",
			"done": func(): return inc.call().state == "brief"},
		{"id": "welcome", "next": true, "done": func(): return false, "title": "Welcome to the crew",
			"say": "G'day. I'm Mel, I lead this rap crew. We've got a small lightning fire in steep country, which is exactly what we're for. I'll talk you through it.",
			"body": "You command a five-person remote area rappel crew. You'll size up the fire from the air, pick where to put the crew in, then build line to contain it.\n\nThe sim is paused while we look around."},
		{"id": "zoom", "hold": true, "title": "Camera: zoom",
			"body": "Roll the mouse wheel to zoom in and out. You can go from the whole 25 km map down to the crew's boots.",
			"done": func(): return absf(log(rig.call().dist / _snap.dist)) > 0.5,
			"auto": func(): rig.call().look_at_point(rig.call().pivot, _snap.dist * 0.5)},
		{"id": "rotate", "hold": true, "title": "Camera: turn",
			"body": "Press Q or E, or hold the right mouse button and drag, to turn the view.",
			"done": func(): return absf(angle_difference(rig.call().yaw, _snap.yaw)) > 0.5,
			"auto": func(): rig.call().look_at_point(rig.call().pivot, rig.call().dist, _snap.yaw + 0.8)},
		{"id": "tilt", "hold": true, "title": "Camera: tilt",
			"body": "Press R or F to tilt between a map view and a low view along the ground.",
			"done": func(): return absf(rig.call().pitch - _snap.pitch) > 0.14,
			"auto": func(): rig.call().look_at_point(rig.call().pivot, rig.call().dist, rig.call().yaw, _snap.pitch + 0.25)},
		{"id": "pan", "hold": true, "title": "Camera: move",
			"body": "Use W A S D, or drag with the middle mouse button, to move the view across the map. Hold Shift to move faster.",
			"done": func(): return rig.call().pivot.distance_to(_snap.pivot) > maxf(_snap.dist * 0.12, 60.0),
			"auto": func(): rig.call().look_at_point(_snap.pivot + Vector3(_snap.dist * 0.3, 0, 0), rig.call().dist)},
		{"id": "overlay", "hold": true, "title": "Map layers",
			"body": "Keys 1 to 7 colour the map: fuel load, years since fire, times burnt, last burn severity, fuel type, fire spread and fire intensity. Try one now.",
			"done": func(): return main.terrain.overlay_mode != 0,
			"auto": func(): main.set_overlay(1)},
		{"id": "overlay_off", "hold": true, "title": "Back to the ground",
			"body": "Press 0 for the plain terrain again. C toggles contours and G a 1 km grid.",
			"done": func(): return main.terrain.overlay_mode == 0,
			"auto": func(): main.set_overlay(0)},
		{"id": "readout", "next": true, "done": func(): return false, "title": "Reading the country",
			"say": "Before we go anywhere, look at what the fire's burning in and what the weather's doing.",
			"body": "Point at the map: the panel at the top right shows the elevation, vegetation and fuel under the cursor, and how a fire would run there right now.\n\nTop left is the weather and fire danger. The compass shows north and where the wind is blowing to; a dashed arrow is the wind after the change."},
		{"id": "find_fire", "hold": true, "title": "Find the fire",
			"say": "Right, let's have a look at it.",
			"body": "The fire is under the 🔥 marker. Move in until you're within a couple of kilometres of it.",
			"done": func(): return Vector2(rig.call().pivot.x - inc.call().site.x, rig.call().pivot.z - inc.call().site.z).length() < 1500.0 and rig.call().dist < 4000.0,
			"auto": func(): rig.call().look_at_point(inc.call().site, 2200.0)},
		{"id": "size_up", "next": true, "done": func(): return false, "title": "Size it up",
			"say": "See how it's stretched out with the wind? That's the head, the fast end. The back end's the heel and the sides are the flanks. Upslope it'll run faster too.",
			"body": "The head runs with the wind and up slopes; the heel backs slowly into the wind; the flanks spread sideways. A crew usually starts from a safe anchor near the heel and works along the flanks to pinch off the head.\n\nSlope matters as much as wind in this country: under the canopy the wind is light, so a fire runs uphill hard."},
		{"id": "insert", "hold": true, "title": "Pick the insertion point",
			"say": "Find us somewhere to rap in. Upwind of the fire, close but not too close, and not on a cliff.",
			"body": "Click the map to choose where the crew rappels in. The yellow marker is a good spot if you want one. It has to be within 4 km of the fire, at least 120 m from it, and not too steep.",
			"enter": func(): _suggest_insertion(),
			"done": func(): return inc.call().insert_at != Vector3.INF,
			"auto": func(): inc.call().set_insertion(_suggest)},
		{"id": "dispatch", "hold": true, "title": "Send the crew",
			"body": "Press Dispatch (or Enter). The rap machine spins up, flies in, does a recon lap over the fire, then puts us down in pairs.",
			"done": func(): return inc.call().state == "inbound",
			"auto": func(): inc.call().dispatch()},
		{"id": "inbound", "title": "Inbound",
			"say": "Here we go. Gear up.",
			"body": "Time runs now. Use the speed buttons (or , and .) to speed up the flight. Space pauses. Tab finds the crew when they're down.",
			"enter": func(): main.line_fx.clear("tut_suggest"),
			"done": func(): return inc.call().state == "ground"},
		{"id": "anchor", "next": true, "done": func(): return false, "title": "On the ground",
			"say": "All down, gear packs too. We'll anchor off something that won't burn and cut line along the flank toward the head.",
			"body": "An anchor point is somewhere the fire can't get around: a road, a creek, rock, or ground that's already burnt. Starting from one means the fire can't outflank the line behind you.\n\nA rap crew cuts about 100 m of hand line an hour. Line holds fire up to about 700 kW/m."},
		{"id": "cut", "hold": true, "title": "Cut line",
			"body": "Press L, then drag a path on the ground (or click points) for the line. Run it around the fire a few tens of metres out from the edge, starting near the crew. Release to send the order.",
			"done": func(): return _crew_doing(["cut"]) or main.crew.line_m > _snap.line + 1.0,
			"auto": func(): main.crew.order("cut", _ring(80.0))},
		{"id": "cutting", "title": "Building line",
			"say": "Rakehoes out. Scrape it right down to mineral earth.",
			"body": "Watch the crew work. The solid line is cut; the dashed line is still to do. Speed up time if you like.",
			"done": func(): return main.crew.line_m >= _snap.line + 80.0},
		{"id": "heli", "hold": true, "title": "Call in the bucket",
			"say": "That head's running a bit. Let's get Helitack 331 to knock it down while we cut.",
			"body": "Press X, then click the head of the fire (or drag a line along it). Helitack 331 spins up, fills its 1,200 L bucket from the nearest dam and works along it. It won't drop within 30 m of the crew.",
			"done": func(): return main.air.requested and (not main.air.segs.is_empty() or main.air.drops > 0),
			"auto": func(): main.air.task(PackedVector3Array([inc.call().open_pts[0] if inc.call().open_pts.size() > 0 else inc.call().site]))},
		{"id": "heli_drop", "title": "Bucket away",
			"body": "Water knocks flames down and wets the fuel, but it dries out: line on the ground is what holds a fire. Keep the crew cutting.",
			"done": func(): return main.air.drops > _snap.drops},
		{"id": "track", "hold": true, "title": "Track the dead edge",
			"say": "Where it's gone quiet, we don't need full line. We string out and track the dead edge: no flame, no heat within 10 to 30 metres.",
			"body": "Amber dashes on the fire edge are dead edge; red is still live. Press T and click an amber edge (hold Shift to add it to the crew's queue after the line). Tracking is several times faster than cutting, but only where the fire is out.",
			"done": func(): return _crew_doing(["track", "track_edge"]) or main.crew.track_m > _snap.track + 1.0,
			"auto": _auto_track},
		{"id": "tracking", "title": "Mopping up",
			"body": "The crew spreads out into the black and works the edge. Keep line going at the head while the heel is tracked.",
			"done": func(): return main.crew.track_m >= _snap.track + 40.0 or inc.call().contained or inc.call().state == "won",
			"auto": _auto_work},
		{"id": "contain", "title": "Close it off",
			"say": "Nearly there. Every bit of edge needs line, wet-down or tracking before we call it contained.",
			"body": "The panel at the bottom shows the untracked edge left. The fire is contained when none is left, and it has to hold for 30 minutes. Give the crew orders until it's all closed.",
			"done": func(): return inc.call().contained or inc.call().state == "won",
			"auto": _auto_work},
		{"id": "finish", "next": true, "title": "Contained",
			"say": "That's it held. Good work. Next time you'll be on your own.",
			"body": "That's the job: size up, insert, anchor, line at the head, air to buy time, track the dead edge, hold it.\n\nNew incident on the title screen gives you random fires on any day. Air tankers, back burns and direct attack are in the controls list on the command panel.",
			"enter": func(): main.cmd.result_panel.visible = false,
			"done": func(): return false},
	]
