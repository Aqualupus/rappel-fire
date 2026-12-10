class_name Compass
extends Control
## HUD compass: the top of the dial is the way the camera faces. Shows the
## cardinal points, the wind now (solid arrow, pointing where it blows to) and,
## before a forecast wind change, where the wind will blow after it (dashed).

const R := 52.0

var main: Node
var _font: Font


func setup(m: Node) -> void:
	main = m
	custom_minimum_size = Vector2(R * 2 + 16, R * 2 + 34)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = get_theme_default_font()


func heading() -> float:
	## Degrees the camera faces, 0 = north, clockwise.
	return fposmod(-rad_to_deg(main.rig.yaw), 360.0)


func _process(_dt: float) -> void:
	queue_redraw()


func _dir(bearing: float, h: float) -> Vector2:
	var a := deg_to_rad(bearing - h)
	return Vector2(sin(a), -cos(a))


func _draw() -> void:
	if main == null:
		return
	var c := Vector2(R + 8, R + 8)
	var h := heading()
	draw_circle(c, R, Color(0.08, 0.09, 0.1, 0.62))
	draw_arc(c, R, 0, TAU, 48, Color(1, 1, 1, 0.35), 1.5, true)
	for k in 16:
		var b := k * 22.5
		var d := _dir(b, h)
		var inner := R - (9.0 if k % 4 == 0 else (6.0 if k % 2 == 0 else 3.5))
		draw_line(c + d * inner, c + d * (R - 1.0), Color(1, 1, 1, 0.55), 1.2, true)
	for p in [[0.0, "N"], [90.0, "E"], [180.0, "S"], [270.0, "W"]]:
		var d := _dir(p[0], h)
		var fs := 15 if p[1] == "N" else 12
		var col := Color(1.0, 0.45, 0.35) if p[1] == "N" else Color(0.92, 0.92, 0.9)
		var ts := _font.get_string_size(p[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(_font, c + d * (R - 19.0) + Vector2(-ts.x * 0.5, ts.y * 0.32), p[1],
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	# view direction marker at the top
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -R - 7), c + Vector2(-5, -R + 1), c + Vector2(5, -R + 1)]),
		Color(1, 1, 1, 0.85))
	var f: FireSim = main.fire
	var w: Dictionary = f.w
	if w.is_empty():
		return
	# forecast change: dashed arrow for the wind after it
	var wx: Weather = main.weather
	var hr: float = Weather.START_HOUR + f.t_now / 3600.0
	if wx._table.is_empty() and hr < wx.change_h:
		var after: Dictionary = wx.at((wx.change_h + 0.5 - Weather.START_HOUR) * 3600.0)
		_arrow(c, _dir(after.dir + 180.0, h), Color(0.55, 0.8, 1.0, 0.85), true)
	_arrow(c, _dir(w.dir + 180.0, h), Color(1.0, 0.85, 0.3), false)
	var txt := "%s %d km/h" % [Weather.compass(w.dir), int(w.wind)]
	var ts := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	draw_string(_font, Vector2(c.x - ts.x * 0.5, c.y + R + 20), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
		Color(1.0, 0.88, 0.45))


func _arrow(c: Vector2, d: Vector2, col: Color, dashed: bool) -> void:
	## Wind arrow through the centre, head on the downwind side.
	var a := c - d * (R - 16.0)
	var b := c + d * (R - 14.0)
	if dashed:
		draw_dashed_line(a, b, col, 2.0, 5.0, true, true)
	else:
		draw_line(a, b, col, 3.0, true)
	var n := Vector2(-d.y, d.x)
	draw_colored_polygon(PackedVector2Array([b + d * 6.0, b - d * 6.0 + n * 6.0, b - d * 6.0 - n * 6.0]), col)
