class_name Crew
extends Node3D
## A five-person remote-area rappel crew working to the crew leader's orders.
##
## Orders (each a path drawn on the ground):
##   move    walk the path
##   cut     rakehoe a 1-2 m line to mineral earth along the path
##   burn    walk the path with drip torches, lighting a back burn on the fire side
##   attack  direct attack along a drawn path: scratch line, knocking down
##           flames the crew can handle with hand tools
##   edge    (attack with a single click) work the open fire edge from that point:
##           the crew keeps moving to the nearest uncontained edge, knocking it
##           down and scratching line, until nothing they can reach is open
##   track   track a dead edge along a path: no flame or heat within ~20 m, so the
##           crew walks it spread out in a line into the black, scratching where
##           needed. Much faster than direct attack; stops where the edge is live.
##   track_edge (track with a single click) follow the dead edge from that point
##
## Work rates follow published hand-crew figures: about 45 m of line an hour per
## firefighter in light fuel on flat ground, slower in heavy or shrubby fuel, on
## slopes and as fatigue builds. A hand line holds fire burning below ~700 kW/m.

signal message(text: String, level: int)   # 0 info, 1 caution, 2 danger (slows the sim), 3 danger without slowing
signal injured(who: String)

const SIZE := 5
const ROLES := ["Crew leader", "Senior firefighter", "Firefighter", "Firefighter", "Firefighter"]
const NAMES := ["Mel", "Tom", "Priya", "Jack", "Sione"]
const RAP_CALLSIGNS := ["Heyfield Rap A", "Heyfield Rap B", "Ovens Rap A", "Ovens Rap B"]
const SPACING := 4.0
const HAND_LINE_KW := 700.0     # a rakehoe line stops flames up to ~1.5 m
const TRACK_KW := 300.0         # a tracked dead edge: scratched where needed, holds smouldering edge
const TRACK_RATE := 4.0         # x the line cutting rate (capped at walking speed)
const TRACK_SPREAD := 5.0       # m between crew members strung out into the black
const ATTACK_KW := 500.0        # hand tools knock down fire below this (suppression band)
const LINE_PER_PERSON := 90.0   # m/h, light fuel, flat (doubled on a rappel firefighter's advice)
const BURN_OFFSET := 12.0       # m from the line, on the fire side
const STEP := 5.0               # s of sim time per work step
const PACKS := 2                # gear packs lowered after the crew (water, saw fuel, rations, spares)
const KIT_LOST_FATIGUE := 1.35  # x fatigue with the packs burnt (no spare water or rations)
const KIT_LOST_CUT := 0.85      # x line rate with the packs burnt (no saw fuel, spare tools)
const CREW_SCENE := preload("res://assets/crew/crew.glb")

var main: Node
var data: TerrainData
var fire: FireSim
var fx: LineFx
var callsign := "Heyfield Rap A"
var members: Array = []         # {node, pos, fat, state, role, name, legs, tool, torch, flame, phase, moving}
var head := Vector3.INF
var show_ghosts := true          # gameplay setting: outlines through the trees
var trail := PackedVector3Array()
var orders: Array = []
var task_text := "Standing by at base"
var line_m := 0.0
var track_m := 0.0
var burn_m := 0.0
var near_misses := 0
var _oid := 0
var _acc := 0.0
var _last_t := 0.0
var _warned := {}               # member index -> sim time of the last warning
var _line_pts: Array = []       # finished control lines (draped), to check back-burn anchors
var _mats := {}
var packs: Array = []           # {node, pos, state: base|aboard|lower|ground|burnt}
var kit_lost := false


func setup(m: Node) -> void:
	main = m
	data = m.data
	fire = m.fire
	fx = m.line_fx
	_last_t = fire.t_now
	_make_mats()
	for i in SIZE:
		var node := _make_member(i)
		node.visible = false
		add_child(node)
		members.append({"node": node, "pos": Vector3.INF, "fat": 0.0, "state": "base", "role": ROLES[i],
			"name": NAMES[i], "phase": randf() * TAU, "moving": 0.0, "working": false})
	for i in PACKS:
		var pn := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.75, 0.55, 0.45)
		pn.mesh = bm
		pn.material_override = _mats.gear
		pn.visible = false
		pn.top_level = true
		add_child(pn)
		packs.append({"node": pn, "pos": Vector3.INF, "state": "base"})


func reset() -> void:
	head = Vector3.INF
	trail = PackedVector3Array()
	orders.clear()
	line_m = 0.0
	track_m = 0.0
	burn_m = 0.0
	near_misses = 0
	_line_pts.clear()
	_warned.clear()
	task_text = "Standing by at base"
	for mb in members:
		mb.state = "base"
		_set_ghost(mb.node, _mats.ghost_lead if mb.role == ROLES[0] else _mats.ghost)
		mb.fat = 0.0
		mb.pos = Vector3.INF
		mb.node.visible = false
	kit_lost = false
	for pk in packs:
		pk.state = "base"
		pk.pos = Vector3.INF
		pk.node.visible = false
		pk.node.material_override = _mats.gear
	fx.clear_prefix("crew")
	_last_t = fire.t_now


# ---------------------------------------------------------------- rappel (driven by the helicopter)

func on_ground() -> int:
	var n := 0
	for mb in members:
		if mb.state == "ground":
			n += 1
	return n


func able() -> int:
	var n := 0
	for mb in members:
		if mb.state == "ground":
			n += 1
	return n


func board() -> void:
	for mb in members:
		mb.state = "aboard"
		mb.node.visible = false
	for pk in packs:
		pk.state = "aboard"
		pk.node.visible = false
	task_text = "Aboard the helicopter"


func rappel_pose(i: int, p: Vector3) -> void:
	var mb: Dictionary = members[i]
	mb.state = "rappel"
	mb.pos = p
	mb.node.visible = true


func pack_pose(i: int, p: Vector3) -> void:
	var pk: Dictionary = packs[i]
	pk.state = "lower"
	pk.pos = p
	pk.node.visible = true
	pk.node.global_position = p + Vector3(0, -0.3, 0)


func pack_land(i: int, p: Vector3) -> void:
	var pk: Dictionary = packs[i]
	pk.state = "ground"
	pk.erase("black")
	pk.pos = Vector3(p.x, data.height_at(p.x, p.z), p.z)
	pk.node.visible = true
	pk.node.global_position = pk.pos + Vector3(0, 0.27, 0)
	if i == PACKS - 1:
		message.emit("%s: both gear packs on the ground." % callsign, 0)
		fx.marker("crew_packs", pk.pos, "▣ Gear packs", Color(1.0, 0.75, 0.35), 18)


func land(i: int, p: Vector3) -> void:
	var mb: Dictionary = members[i]
	mb.state = "ground"
	mb.pos = Vector3(p.x, data.height_at(p.x, p.z), p.z)
	if head == Vector3.INF:
		head = mb.pos
		trail = PackedVector3Array([head])
		task_text = "On the ground"
	if on_ground() == SIZE:
		message.emit("%s: all five on the ground." % callsign, 0)


# ---------------------------------------------------------------- orders

func order(kind: String, pts: PackedVector3Array, queue := false) -> bool:
	if head == Vector3.INF or able() == 0:
		message.emit("The crew isn't on the ground yet.", 1)
		return false
	if pts.is_empty():
		return false
	if not queue:
		for o in orders:
			fx.clear("crew_plan_%d" % o.id)
		orders.clear()
	var d := fx.drape(pts, 2.0)
	if kind == "attack" and pts.size() == 1:
		kind = "edge"
	if kind == "track" and pts.size() == 1:
		kind = "track_edge"
	var o := {"id": _oid, "kind": kind, "pts": d, "cum": _cumulative(d), "prog": 0.0, "painted": 0.0,
		"lit": -1e9, "out": -1e9, "phase": "approach", "work": 0.0}
	o.len = o.cum[o.cum.size() - 1]
	_oid += 1
	orders.append(o)
	if d.size() > 1:
		fx.set_line("crew_plan_%d" % o.id, d, {"move": "plan_move", "cut": "plan_cut", "burn": "plan_burn", "attack": "plan_attack", "track": "plan_track"}[kind])
	if kind == "edge" or kind == "track_edge":
		o.trail = PackedVector3Array()
		o.paint_from = Vector3.INF
	if kind == "burn":
		_check_burn(d)
	var what: String = {"move": "moving", "cut": "cutting line", "burn": "back burning", "attack": "direct attack",
		"edge": "working the fire edge", "track": "tracking dead edge", "track_edge": "tracking the dead edge"}[kind]
	message.emit("%s: copy, %s (%s)." % [callsign, what, _dist_text(o.len)] if o.len > 1.0 else "%s: copy, %s." % [callsign, what], 0)
	return true


func hold() -> void:
	for o in orders:
		fx.clear("crew_plan_%d" % o.id)
	orders.clear()
	task_text = "Holding"
	message.emit("%s: holding." % callsign, 0)


func _check_burn(d: PackedVector3Array) -> void:
	var w: Dictionary = fire.w
	if w.wind > 25.0 or w.ffdi > 25.0:
		message.emit("Caution: back burning with %s wind %.0f km/h, FFDI %d. It may run and jump the line." % [
			Weather.compass(w.dir), w.wind, w.ffdi], 1)
	if not _anchored(d[0]) and not _anchored(d[d.size() - 1]):
		message.emit("Caution: the back burn doesn't start or end on a control line or a break.", 1)


func _anchored(p: Vector3) -> bool:
	if not fire.is_fire_cell(data.cell_of(p)):
		return true
	for line: PackedVector3Array in _line_pts:
		for q in line:
			if Vector2(q.x - p.x, q.z - p.z).length() < 25.0:
				return true
	for o in orders:
		if o.kind == "cut" or o.kind == "attack" or o.kind == "track":
			for q: Vector3 in o.pts:
				if Vector2(q.x - p.x, q.z - p.z).length() < 25.0:
					return true
	return false


# ---------------------------------------------------------------- simulation

func _process(delta: float) -> void:
	var dt := fire.t_now - _last_t
	_last_t = fire.t_now
	if dt < 0.0 or dt > 7200.0:
		dt = 0.0
	if head != Vector3.INF:
		_acc += dt
		while _acc >= STEP:
			_acc -= STEP
			_step(STEP)
		_check_safety()
		var pts := []
		for mb in members:
			pts.append(mb.pos if mb.state == "ground" else Vector3.INF)
		for pk in packs:
			pts.append(pk.pos if pk.state == "ground" else Vector3.INF)
		fire.set_query(pts)
	_animate(delta, dt)
	if head != Vector3.INF:
		fx.marker("crew_marker", Vector3(head.x, data.height_at(head.x, head.z), head.z), "▲ " + callsign, Color(0.55, 0.85, 1.0), 26)


func _step(dt: float) -> void:
	var o: Dictionary = orders[0] if not orders.is_empty() else {}
	var activity := "rest"
	if o.is_empty():
		task_text = "Holding" if task_text != "On the ground" else task_text
	elif o.phase == "approach":
		var target: Vector3 = o.pts[0]
		var d := Vector2(target.x - head.x, target.z - head.z).length()
		if d < 3.0:
			o.phase = "work"
		else:
			var v := _walk_speed(head, target)
			head = _toward(head, target, v * dt)
			activity = "walk"
			task_text = "Walking in to start (%s to go)" % _dist_text(d)
	if not o.is_empty() and o.phase == "work":
		activity = _work(o, dt)
		if o.get("done", false):
			_finish(o)
	_fatigue(dt, activity)
	_follow_trail()


func _work(o: Dictionary, dt: float) -> String:
	var kind: String = o.kind
	if kind == "edge" or kind == "track_edge":
		return _work_edge(o, dt)
	if o.len < 1.0:
		# a point: mop up around it
		o.work += dt
		if fire.t_now - o.out >= 20.0:
			o.out = fire.t_now
			fire.put_out(o.pts[0], 3, ATTACK_KW)
			for mb in members:
				if mb.state == "ground":
					fire.put_out(mb.pos, 1, ATTACK_KW)
		task_text = "Mopping up (%d min)" % int(o.work / 60.0)
		if o.work >= 900.0:
			o.done = true
		return "work"
	var rate := 0.0
	var act := "work"
	match kind:
		"move":
			rate = _walk_speed(head, _point_at(o, o.prog + 5.0))
			act = "walk"
		"cut":
			rate = _cut_rate(head)
		"attack":
			rate = _cut_rate(head) * 1.3
		"track":
			rate = _track_rate(head, _point_at(o, o.prog + 5.0))
			if main.incident and main.incident.hot_near(_point_at(o, o.prog + 10.0), 20.0):
				rate = 0.0
				if not o.get("warned", false):
					o.warned = true
					message.emit("%s: live fire on this section, it needs direct attack (K) before we can track it." % callsign, 1)
			else:
				o.warned = false
		"burn":
			rate = _walk_speed(head, _point_at(o, o.prog + 5.0)) * 0.5
			act = "burn"
	var p0: float = o.prog
	o.prog = minf(o.len, o.prog + rate * dt)
	head = _point_at(o, o.prog)
	var done: bool = o.prog >= o.len - 0.01
	if kind == "cut" or kind == "attack" or kind == "track":
		if o.prog - o.painted >= 10.0 or done:
			fire.paint_line(_point_at(o, o.painted), head, TRACK_KW if kind == "track" else HAND_LINE_KW)
			if kind == "track":
				fire.put_out(head, 2, ATTACK_KW)
				track_m += o.prog - o.painted
			else:
				line_m += o.prog - o.painted
			o.painted = o.prog
			fx.set_line("crew_cut_%d" % o.id, _slice(o, o.prog), "tracked" if kind == "track" else "cut")
		if kind == "attack" and fire.t_now - o.out >= 15.0:
			o.out = fire.t_now
			fire.put_out(head, 2, ATTACK_KW)
			for mb in members:
				if mb.state == "ground":
					fire.put_out(mb.pos, 1, ATTACK_KW)
	elif kind == "burn":
		var c := _fire_centre()
		var d: float = o.prog - maxf(o.lit, 0.0) if o.lit > -1e8 else 1e9
		if d >= 10.0 or done:
			var t := (_point_at(o, o.prog + 2.0) - _point_at(o, o.prog - 2.0))
			var n := Vector3(-t.z, 0.0, t.x).normalized()
			if c != Vector3.INF and n.dot(c - head) < 0.0:
				n = -n
			fire.ignite_at(head + n * BURN_OFFSET, 0)
			burn_m += o.prog - maxf(o.lit, 0.0) if o.lit > -1e8 else 0.0
			o.lit = o.prog
			fx.set_line("crew_burn_%d" % o.id, _offset_slice(o, o.prog, c), "burnt_line")
	var label: String = {"move": "Walking", "cut": "Cutting line", "attack": "Direct attack", "burn": "Back burning", "track": "Tracking dead edge"}[kind]
	var r_h := rate * 3600.0
	task_text = "%s: %s of %s   (%s/h)" % [label, _dist_text(o.prog), _dist_text(o.len), _dist_text(r_h)]
	if done:
		o.done = true
	if p0 == o.prog and rate <= 0.0:
		task_text = "%s: stalled%s" % [label, ", live fire ahead (needs direct attack)" if kind == "track" else ""]
	return act


func _work_edge(o: Dictionary, dt: float) -> String:
	## Follow the open fire edge: go to the nearest open edge cell (preferring ones
	## close by, so the crew works along the edge), knock it down, scratch line behind.
	var inc: Incident = main.incident
	var track: bool = o.kind == "track_edge"
	var pts: PackedVector3Array = inc.dead_pts if track else inc.open_pts
	var who := "Tracking" if track else "Working the edge"
	var best := Vector3.INF
	var bd := 1e9
	# edge cells the crew has just worked: skip them until the next containment check shows them again
	var done: Array = o.get("done_pts", []).filter(func(q): return fire.t_now - q[1] < 150.0)
	o.done_pts = done
	for p in pts:
		var skip := false
		for q in done:
			var dq: Vector3 = q[0]
			if Vector2(p.x - dq.x, p.z - dq.z).length() < 12.0:
				skip = true
				break
		if skip:
			continue
		var d := Vector2(p.x - head.x, p.z - head.z).length()
		if d < bd:
			bd = d
			best = p
	o.work += dt
	if best == Vector3.INF:
		o.paint_from = Vector3.INF
		if track:
			if o.work > 60.0:
				o.done = true
				o.live_left = inc.open_pts.size() > inc.dead_pts.size()
			task_text = "Tracking: looking for dead edge"
			return "rest"
		task_text = "Working the edge: no open edge right now, patrolling for flare-ups"
		return "rest"
	# stand a few metres outside the burning cell, on the unburnt side
	var target := best
	var act := "work"
	var rate: float
	if bd > 25.0:
		rate = _walk_speed(head, target)
		act = "walk"
		task_text = "%s: moving to the next %s edge (%s)" % [who, "dead" if track else "open", _dist_text(bd)]
		o.paint_from = Vector3.INF
	else:
		if track:
			rate = _track_rate(head, target)
			task_text = "Tracking dead edge: strung out into the black   (%s/h)" % _dist_text(rate * 3600.0)
		else:
			rate = _cut_rate(head) * 2.5
			task_text = "Working the edge: knocking down and scratching line   (%s/h)" % _dist_text(rate * 3600.0)
		if o.paint_from == Vector3.INF:
			o.paint_from = head
	var np := _toward(head, target, rate * dt)
	np.y = data.height_at(np.x, np.z)
	if act == "work":
		var seg := Vector2(np.x - o.paint_from.x, np.z - o.paint_from.z).length()
		if seg >= 8.0:
			fire.paint_line(o.paint_from, np, TRACK_KW if track else HAND_LINE_KW)
			if track:
				track_m += seg
			else:
				line_m += seg
			o.trail.append(np)
			o.paint_from = np
			fx.set_line("crew_cut_%d" % o.id, o.trail, "tracked" if track else "cut")
		if fire.t_now - o.out >= 10.0:
			o.out = fire.t_now
			fire.put_out(np, 2, ATTACK_KW)
			for mb in members:
				if mb.state == "ground":
					fire.put_out(mb.pos, 1, ATTACK_KW)
		if Vector2(target.x - np.x, target.z - np.z).length() < 6.0:
			# reached it: make sure the spot itself is scratched / tracked, however short the move
			fire.paint_line(o.paint_from, np, TRACK_KW if track else HAND_LINE_KW)
			fire.put_out(np, 2, ATTACK_KW)
			var sl := Vector2(np.x - o.paint_from.x, np.z - o.paint_from.z).length()
			if track:
				track_m += maxf(sl, data.cell)
			else:
				line_m += sl
			o.paint_from = np
			done.append([target, fire.t_now])
			o.done_pts = done
	head = np
	return act


func _finish(o: Dictionary) -> void:
	fx.clear("crew_plan_%d" % o.id)
	if o.kind == "cut" or o.kind == "attack":
		_line_pts.append(o.pts)
	elif (o.kind == "edge" or o.kind == "track_edge") and o.trail.size() > 1:
		_line_pts.append(o.trail)
	var what: String = {"move": "In position", "cut": "Line complete", "attack": "Direct attack section complete",
		"burn": "Back burn lit", "edge": "No more open edge we can reach", "track": "Dead edge tracked",
		"track_edge": "No more dead edge to track" + (". The rest is live: it needs direct attack" if o.get("live_left", false) else "")}[o.kind]
	message.emit("%s: %s%s." % [callsign, what, " (%s)" % _dist_text(o.len) if o.len > 1.0 and o.kind != "move" else ""], 0)
	orders.pop_front()
	if orders.is_empty():
		task_text = "Holding"


func _fatigue(dt: float, act: String) -> void:
	var heat: float = 1.0 + maxf(fire.w.temp - 28.0, 0.0) * 0.04
	# a fit crew can work a long shift; hot, steep work wears them down within ~8-10 hours
	var per_h: float = {"rest": -0.15, "walk": 0.035, "work": 0.075, "burn": 0.05}[act]
	if per_h > 0.0:
		per_h *= heat * (1.0 + 0.015 * _slope_deg(head))
		if kit_lost:
			per_h *= KIT_LOST_FATIGUE
	var tired := []
	for i in members.size():
		var mb: Dictionary = members[i]
		if mb.state != "ground":
			continue
		var r := per_h * (0.7 if i == 0 and act == "work" else 1.0)   # the leader supervises
		var before: float = mb.fat
		mb.fat = clampf(mb.fat + r * dt / 3600.0, 0.0, 1.0)
		if before < 0.8 and mb.fat >= 0.8:
			tired.append(mb.name)
	if not tired.is_empty():
		message.emit("%s close to exhausted. Give the crew a break (Hold) soon." % (", ".join(tired) + (" are" if tired.size() > 1 else " is")), 1)


func _follow_trail() -> void:
	if trail.is_empty() or trail[trail.size() - 1].distance_to(head) >= 1.0:
		trail.append(head)
		if trail.size() > 80:
			trail = trail.slice(trail.size() - 80)


# ---------------------------------------------------------------- safety

func _check_safety() -> void:
	if fire.crew_q.is_empty():
		return
	_check_packs()
	var close := []
	var nearest := 1e9
	for i in members.size():
		var mb: Dictionary = members[i]
		if mb.state != "ground" or i >= fire.crew_q.size():
			continue
		var q: Dictionary = fire.crew_q[i]
		var safe_black: bool = q.burnt and not q.burning
		if (q.burning and q.hot > 800.0) or (q.near <= 10.0 and q.hot > 3000.0 and not safe_black):
			mb.state = "injured"
			_set_ghost(mb.node, _mats.ghost_hurt)
			message.emit("BURNOVER: %s (%s) has been caught by the fire." % [mb.name, mb.role], 2)
			injured.emit(mb.name)
			continue
		if q.near < 50.0 and not safe_black:
			close.append(mb.name)
			nearest = minf(nearest, q.near)
	if close.is_empty():
		_warned.erase("crew")
		return
	var last: float = _warned.get("crew", -1e9)
	if fire.t_now - last > 300.0:
		_warned["crew"] = fire.t_now
		if nearest < 20.0:
			near_misses += 1
		# red, but no slowdown: the crew is usually close because they're working the edge (tester feedback)
		message.emit("Fire within %d m of %s! Get them into the black or away from the fire." % [int(nearest), ", ".join(close)], 3)


func _check_packs() -> void:
	## The gear packs sit where they were lowered; if the fire runs over the
	## insertion site they burn (a later mechanic will let the crew move them).
	for k in packs.size():
		var pk: Dictionary = packs[k]
		var qi := SIZE + k
		if pk.state != "ground" or qi >= fire.crew_q.size():
			continue
		var q: Dictionary = fire.crew_q[qi]
		# packs put down in the black are safe: only a burn after they landed counts
		if not pk.has("black"):
			pk.black = q.burnt and not q.burning
			continue
		if q.burning or (q.burnt and not pk.black) or (q.near <= 5.0 and q.hot > 1500.0):
			pk.state = "burnt"
			pk.node.material_override = _mats.gear_burnt
			if not kit_lost:
				kit_lost = true
				fx.marker("crew_packs", pk.pos, "▣ Gear packs (burnt)", Color(1.0, 0.35, 0.25), 18)
				message.emit("The insertion site has burnt over: %s's gear packs are lost (water, saw fuel, rations, spares). The crew will tire faster and cut slower." % callsign, 2)


# ---------------------------------------------------------------- terrain helpers

func _slope_deg(p: Vector3) -> float:
	var e := 5.0
	var gx := (data.height_at(p.x + e, p.z) - data.height_at(p.x - e, p.z)) / (2.0 * e)
	var gz := (data.height_at(p.x, p.z + e) - data.height_at(p.x, p.z - e)) / (2.0 * e)
	return rad_to_deg(atan(Vector2(gx, gz).length()))


func _walk_speed(a: Vector3, b: Vector3) -> float:
	## Tobler's hiking function along a->b, slowed off-track and by fatigue. m/s.
	var d := Vector2(b.x - a.x, b.z - a.z).length()
	var grade := 0.0
	if d > 0.5:
		grade = (data.height_at(b.x, b.z) - data.height_at(a.x, a.z)) / d
	var kmh := 6.0 * exp(-3.5 * absf(grade + 0.05))
	var c := data.cell_of(a)
	var i := c.y * data.width + c.x
	var terrain := 0.6
	if data.in_map(c):
		if data.cover[i * 4 + 2] > 0:
			terrain = 1.0
		elif data.mask[i * 4 + 1] > 128:
			terrain = 0.8
	return maxf(kmh * terrain * (1.0 - 0.4 * _fat_avg()) / 3.6, 0.05)


func _track_rate(p: Vector3, toward: Vector3) -> float:
	return minf(_cut_rate(p) * TRACK_RATE, _walk_speed(p, toward) * 0.8)


func _cut_rate(p: Vector3) -> float:
	## m/s of rakehoe line for the crew here.
	var c := data.cell_of(p)
	if not data.in_map(c):
		return 0.0
	var i := c.y * data.width + c.x
	var surf := data.cover[i * 4 + 1] / 10.0
	var elev := data.fuel_elevated[i] / 10.0
	var code := data.cover[i * 4]
	var grass: bool = fire.lut_rows.has(code) and fire.lut_rows[code][3] > 0.5
	var fuel := 1.0 / (1.0 + 0.03 * surf) if grass else 1.0 / (1.0 + 0.05 * surf + 0.2 * elev)
	if code == 0 or surf <= 0.0:
		fuel = 2.0   # rock / bare ground / road: little to cut, just walk it
	var n := 0
	for k in members.size():
		if members[k].state == "ground" and k > 0:
			n += 1
	var per_h := n * LINE_PER_PERSON * fuel * exp(-0.02 * _slope_deg(p)) * (1.0 - 0.5 * _fat_avg())
	if kit_lost:
		per_h *= KIT_LOST_CUT
	return per_h / 3600.0


func _fat_avg() -> float:
	var s := 0.0
	var n := 0
	for mb in members:
		if mb.state == "ground":
			s += mb.fat
			n += 1
	return s / n if n > 0 else 0.0


func _fire_centre() -> Vector3:
	if fire._box.size == Vector2i.ZERO:
		return Vector3.INF
	var c := Vector2(fire._box.get_center()) * data.cell
	return Vector3(c.x, 0.0, c.y)


static func _cumulative(pts: PackedVector3Array) -> PackedFloat32Array:
	var cum := PackedFloat32Array([0.0])
	for i in range(1, pts.size()):
		cum.append(cum[i - 1] + Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length())
	return cum


func _point_at(o: Dictionary, s: float) -> Vector3:
	var pts: PackedVector3Array = o.pts
	var cum: PackedFloat32Array = o.cum
	s = clampf(s, 0.0, o.len)
	var i := cum.bsearch(s)
	if i <= 0:
		return pts[0]
	if i >= pts.size():
		return pts[pts.size() - 1]
	var k := (s - cum[i - 1]) / maxf(cum[i] - cum[i - 1], 1e-4)
	return pts[i - 1].lerp(pts[i], k)


func _slice(o: Dictionary, s: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var cum: PackedFloat32Array = o.cum
	for i in o.pts.size():
		if cum[i] > s:
			break
		out.append(o.pts[i])
	out.append(_point_at(o, s))
	return out


func _offset_slice(o: Dictionary, s: float, c: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var cum: PackedFloat32Array = o.cum
	var i := 0
	while i < o.pts.size() and cum[i] <= s:
		var t := _point_at(o, cum[i] + 2.0) - _point_at(o, cum[i] - 2.0)
		var n := Vector3(-t.z, 0.0, t.x).normalized()
		if c != Vector3.INF and n.dot(c - o.pts[i]) < 0.0:
			n = -n
		var q: Vector3 = o.pts[i] + n * BURN_OFFSET
		out.append(Vector3(q.x, data.height_at(q.x, q.z), q.z))
		i += 3
	return out


static func _toward(a: Vector3, b: Vector3, d: float) -> Vector3:
	var v := Vector2(b.x - a.x, b.z - a.z)
	if v.length() <= d:
		return b
	var p := Vector2(a.x, a.z) + v.normalized() * d
	return Vector3(p.x, 0.0, p.y)


static func _dist_text(m: float) -> String:
	return "%d m" % int(m) if m < 1000.0 else "%.1f km" % (m / 1000.0)


# ---------------------------------------------------------------- looks

func _make_mats() -> void:
	var defs := {"shirt": Color(0.95, 0.72, 0.08), "pants": Color(0.20, 0.27, 0.17), "helmet": Color(0.97, 0.80, 0.10),
		"lead_helmet": Color(0.95, 0.95, 0.93), "skin": Color(0.78, 0.58, 0.46), "pack": Color(0.25, 0.26, 0.24),
		"tool": Color(0.35, 0.30, 0.25), "torch": Color(0.75, 0.10, 0.08), "hurt": Color(0.9, 0.1, 0.1),
		"gear": Color(0.85, 0.30, 0.08), "gear_burnt": Color(0.07, 0.06, 0.05)}
	for k in defs:
		var m := StandardMaterial3D.new()
		m.albedo_color = defs[k]
		m.roughness = 0.8
		_mats[k] = m
	var f := StandardMaterial3D.new()
	f.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	f.albedo_color = Color(1.0, 0.55, 0.1)
	f.emission_enabled = true
	f.emission = Color(1.0, 0.5, 0.1)
	f.emission_energy_multiplier = 3.0
	_mats.flame = f
	# ghost silhouettes where trees or terrain hide someone
	var g := ShaderMaterial.new()
	g.shader = load("res://shaders/ghost.gdshader")
	g.render_priority = 2
	_mats.ghost = g
	var gl := g.duplicate()
	gl.set_shader_parameter("color", Color(1.0, 1.0, 1.0, 0.6))
	_mats.ghost_lead = gl
	var gh := g.duplicate()
	gh.set_shader_parameter("color", Color(1.0, 0.25, 0.2, 0.7))
	_mats.ghost_hurt = gh


func _make_member(i: int) -> Node3D:
	# The rigged crew model (tools/blender/build_crew.py, build_kit.py,
	# anim_crew.py): baked actions idle, walk, run, cut, burn, saw, rappel,
	# injured, played in place; the node is moved by _animate.
	var root := Node3D.new()
	root.name = "FF%d" % i
	var model: Node3D = CREW_SCENE.instantiate()
	root.add_child(model)
	var kit := {}
	var meshes: Array[MeshInstance3D] = []
	_collect(model, kit, meshes)
	for mi in meshes:
		mi.material_overlay = _mats.ghost_lead if i == 0 else _mats.ghost
		mi.set_meta("ghost", true)
		if i == 0 and mi.name == "Helmet":
			mi.material_override = _mats.lead_helmet
	for k in kit:
		kit[k].visible = false
	var ap: AnimationPlayer = model.find_child("AnimationPlayer", true, false)
	for an in ap.get_animation_list():
		ap.get_animation(an).loop_mode = Animation.LOOP_LINEAR
	ap.play("idle")
	ap.seek(randf() * 3.0, true)
	var flame := MeshInstance3D.new()
	var fm := SphereMesh.new()
	fm.radius = 0.05
	fm.height = 0.14
	flame.mesh = fm
	flame.material_override = _mats.flame
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var wick: Node3D = model.find_child("Wick", true, false)
	(wick if wick else root).add_child(flame)
	root.set_meta("anim", ap)
	root.set_meta("kit", kit)
	root.set_meta("flame", flame)
	return root


func _collect(n: Node, kit: Dictionary, meshes: Array[MeshInstance3D]) -> void:
	for c in n.get_children():
		if c is MeshInstance3D:
			meshes.append(c)
		var nm := String(c.name)
		if nm.begins_with("Kit_"):
			var key := nm.substr(4).get_slice("_", 0).get_slice(".", 0)   # Rakehoe, Pulaski, DripTorch, Chainsaw, Harness, LegLoop
			if key == "LegLoop":
				key = "Harness%d" % kit.size()
			kit[key] = c
		_collect(c, kit, meshes)


func _set_ghost(n: Node, m: Material) -> void:
	## Outline seen through trees. Remembered per member so it can be switched off and on (show_ghosts).
	n.set_meta("ghost_mat", m)
	_apply_ghost(n, m if show_ghosts else null)


func _apply_ghost(n: Node, m: Material) -> void:
	for c in n.get_children():
		if c is MeshInstance3D and c.has_meta("ghost"):
			c.material_overlay = m
		_apply_ghost(c, m)


func set_show_ghosts(on: bool) -> void:
	show_ghosts = on
	for mb in members:
		var m: Variant = mb.node.get_meta("ghost_mat", _mats.ghost_lead if mb.role == ROLES[0] else _mats.ghost)
		_apply_ghost(mb.node, m if on else null)


func _animate(delta: float, sim_dt: float) -> void:
	var o: Dictionary = orders[0] if not orders.is_empty() else {}
	var working: bool = not o.is_empty() and o.phase == "work" and o.kind != "move"
	var burning: bool = not o.is_empty() and o.kind == "burn" and o.phase == "work"
	var tracking: bool = working and (o.kind == "track" or o.kind == "track_edge")
	var track_side := Vector3.ZERO
	if tracking:
		# across the direction of travel, pointing into the burnt ground
		var tv := head - _trail_point(6.0)
		tv.y = 0.0
		if tv.length() < 0.5:
			tv = Vector3(0, 0, 1)
		track_side = Vector3(-tv.z, 0.0, tv.x).normalized()
		var fc := _fire_centre()
		if fc != Vector3.INF and track_side.dot(fc - head) < 0.0:
			track_side = -track_side
	var idle_pts := [Vector3(0, 0, 0), Vector3(2.5, 0, 1.5), Vector3(-2.5, 0, 1.8), Vector3(1.0, 0, 3.5), Vector3(-1.5, 0, -2.2), Vector3(3.2, 0, -1.4)]
	for i in members.size():
		var mb: Dictionary = members[i]
		var node: Node3D = mb.node
		var ap: AnimationPlayer = node.get_meta("anim")
		var kit: Dictionary = node.get_meta("kit")
		var speed := maxf(sim_dt / maxf(delta, 1e-4), 0.0)     # game seconds per real second
		if mb.state == "rappel":
			node.global_position = mb.pos
			node.rotation = Vector3.ZERO
			_pose(node, ap, kit, "rappel", minf(speed, 4.0))
			continue
		if mb.state != "ground" and mb.state != "injured":
			continue
		node.visible = true
		if mb.state == "injured":
			node.global_position = Vector3(mb.pos.x, data.height_at(mb.pos.x, mb.pos.z), mb.pos.z)
			node.rotation.x = 0.0
			node.rotation.z = 0.0
			_pose(node, ap, kit, "injured", minf(speed, 4.0))
			continue
		var target: Vector3
		if tracking:
			target = head + track_side * (i * TRACK_SPREAD)
			target.y = data.height_at(target.x, target.z)
		elif o.is_empty() or (o.phase == "work" and o.len < 1.0 and o.kind != "edge" and o.kind != "track_edge"):
			target = head + idle_pts[i] * (3.0 if not o.is_empty() else 1.0)
		else:
			target = _trail_point(i * SPACING)
		var prev: Vector3 = mb.pos
		var dist := Vector2(target.x - prev.x, target.z - prev.z).length()
		var catch_up := maxf(dist / 0.25, 1.4) * maxf(sim_dt / maxf(delta, 1e-4), 1.0)
		var np := _toward(prev, target, catch_up * delta) if dist > 0.3 else prev
		np.y = data.height_at(np.x, np.z)
		mb.pos = np
		var moved := Vector2(np.x - prev.x, np.z - prev.z)
		mb.moving = lerpf(mb.moving, clampf(moved.length() / maxf(delta, 1e-4) / 1.4, 0.0, 1.0), 0.2)
		node.global_position = np
		if moved.length() > 0.02:
			node.rotation.y = lerp_angle(node.rotation.y, atan2(-moved.x, -moved.y), 0.2)
		elif working and i > 0:
			var t := (_trail_point(i * SPACING - 2.0) - np)
			if t.length() > 0.1:
				node.rotation.y = lerp_angle(node.rotation.y, atan2(-t.x, -t.z), 0.1)
		node.rotation.x = 0.0
		node.rotation.z = 0.0
		# pick the action: walking/running by ground speed, the work action
		# where the crew is at it, else idle; played at the game's time rate
		var v := moved.length() / maxf(delta, 1e-4)             # m per real second
		var act := "idle"
		var rate := minf(speed, 4.0)
		if burning and i < 2:
			act = "burn"
			rate = clampf(v / 1.4, 0.0, 4.0)
		elif working and not burning and i > 0 and speed > 0.0 and mb.moving < 0.6:
			act = "chop" if i == PULASKI else "cut"
		elif mb.moving > 0.08:
			act = "run" if v > 2.4 else "walk"
			rate = clampf(v / (3.4 if act == "run" else 1.4), 0.3, 4.0)
		_pose(node, ap, kit, act, rate)
		var fl: Node3D = node.get_meta("flame")
		fl.visible = act == "burn"
		fl.scale = Vector3.ONE * (0.8 + 0.4 * randf())


const PULASKI := 2      # this member carries a pulaski (chops roots) instead of a rakehoe
const KIT_FOR := {"cut": ["Rakehoe"], "chop": ["Pulaski"], "burn": ["DripTorch"], "saw": ["Chainsaw"], "rappel": ["Harness"]}


func _pose(node: Node3D, ap: AnimationPlayer, kit: Dictionary, act: String, rate: float) -> void:
	ap.speed_scale = rate
	if ap.current_animation == act:
		return
	ap.play(act, 0.25)
	var show: Array = KIT_FOR.get(act, [])
	for k: String in kit:
		var on := false
		for want: String in show:
			if k.begins_with(want):
				on = true
		kit[k].visible = on
	if act != "burn":
		var fl: Node3D = node.get_meta("flame")
		fl.visible = false


func _trail_point(back: float) -> Vector3:
	if trail.is_empty():
		return head
	var need := back
	var p := head
	var i := trail.size() - 1
	while i >= 0:
		var q := trail[i]
		var d := Vector2(q.x - p.x, q.z - p.z).length()
		if d >= need:
			return p.lerp(q, need / maxf(d, 1e-4))
		need -= d
		p = q
		i -= 1
	return p
