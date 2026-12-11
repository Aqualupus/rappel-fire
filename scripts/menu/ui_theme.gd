class_name UiTheme
extends RefCounted
## The "ops-room briefing" look shared by every menu screen:
## dark slate panels, hi-vis orange / yellow accents, condensed type.

const SLATE := Color(0.075, 0.09, 0.105, 0.94)
const SLATE_HI := Color(0.13, 0.155, 0.18, 0.96)
const LINE := Color(0.26, 0.30, 0.34)
const ORANGE := Color(1.0, 0.47, 0.12)
const YELLOW := Color(1.0, 0.84, 0.18)
const TEXT := Color(0.92, 0.93, 0.94)
const MUTED := Color(0.60, 0.65, 0.70)

static var _theme: Theme
static var _font: Font
static var _font_bold: Font


static func font(bold := false) -> Font:
	if _font == null:
		# Bahnschrift ships with Windows 10/11 and has condensed cuts; fall back to Godot's default.
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Bahnschrift SemiCondensed", "Bahnschrift", "Arial Narrow", "Segoe UI"])
		_font = f
		var b := SystemFont.new()
		b.font_names = f.font_names
		b.font_weight = 700
		_font_bold = b
	return _font_bold if bold else _font


static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 18

	var panel := _box(SLATE, 0)
	panel.border_width_left = 4
	panel.border_color = ORANGE
	panel.set_content_margin_all(22)
	t.set_stylebox("panel", "PanelContainer", panel)

	var normal := _box(Color(0, 0, 0, 0), 0)
	normal.content_margin_left = 16
	normal.content_margin_right = 16
	normal.content_margin_top = 8
	normal.content_margin_bottom = 8
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = SLATE_HI
	hover.border_width_left = 4
	hover.border_color = ORANGE
	var pressed := hover.duplicate() as StyleBoxFlat
	pressed.bg_color = ORANGE.darkened(0.55)
	var disabled := normal.duplicate() as StyleBoxFlat
	var focus := hover.duplicate() as StyleBoxFlat
	focus.bg_color = Color(0, 0, 0, 0)
	focus.border_color = YELLOW
	for k in [["normal", normal], ["hover", hover], ["pressed", pressed], ["disabled", disabled], ["focus", focus], ["hover_pressed", pressed]]:
		t.set_stylebox(k[0], "Button", k[1])
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", YELLOW)
	t.set_color("font_pressed_color", "Button", YELLOW)
	t.set_color("font_focus_color", "Button", YELLOW)
	t.set_color("font_disabled_color", "Button", Color(MUTED, 0.5))
	t.set_font("font", "Button", font(true))
	t.set_font_size("font_size", "Button", 22)

	t.set_color("font_color", "Label", TEXT)

	# form controls: OptionButton, LineEdit, CheckBox / radio, popups
	var field := _box(SLATE_HI, 2)
	field.content_margin_left = 10
	field.content_margin_right = 10
	field.content_margin_top = 5
	field.content_margin_bottom = 5
	field.border_width_bottom = 2
	field.border_color = LINE
	var field_hi := field.duplicate() as StyleBoxFlat
	field_hi.border_color = ORANGE
	for ty in ["OptionButton", "LineEdit"]:
		t.set_stylebox("normal", ty, field)
		t.set_stylebox("hover", ty, field_hi)
		t.set_stylebox("pressed", ty, field_hi)
		t.set_stylebox("focus", ty, field_hi)
		t.set_stylebox("read_only", ty, field)
		t.set_color("font_color", ty, TEXT)
		t.set_color("font_hover_color", ty, YELLOW)
		t.set_font("font", ty, font())
		t.set_font_size("font_size", ty, 18)
	t.set_color("caret_color", "LineEdit", YELLOW)
	t.set_color("selection_color", "LineEdit", Color(ORANGE, 0.45))
	t.set_stylebox("normal", "CheckBox", _box(Color(0, 0, 0, 0), 0))
	t.set_stylebox("hover", "CheckBox", _box(Color(0, 0, 0, 0), 0))
	t.set_stylebox("pressed", "CheckBox", _box(Color(0, 0, 0, 0), 0))
	t.set_stylebox("hover_pressed", "CheckBox", _box(Color(0, 0, 0, 0), 0))
	t.set_stylebox("focus", "CheckBox", _box(Color(0, 0, 0, 0), 0))
	t.set_color("font_color", "CheckBox", TEXT)
	t.set_color("font_hover_color", "CheckBox", YELLOW)
	t.set_color("font_pressed_color", "CheckBox", TEXT)
	t.set_color("font_hover_pressed_color", "CheckBox", YELLOW)
	t.set_color("font_focus_color", "CheckBox", TEXT)
	t.set_font("font", "CheckBox", font())
	t.set_font_size("font_size", "CheckBox", 18)
	t.set_icon("unchecked", "CheckBox", _tick_icon(false, false))
	t.set_icon("checked", "CheckBox", _tick_icon(false, true))
	t.set_icon("radio_unchecked", "CheckBox", _tick_icon(true, false))
	t.set_icon("radio_checked", "CheckBox", _tick_icon(true, true))
	t.set_constant("h_separation", "CheckBox", 10)
	var pop := _box(SLATE_HI, 0)
	pop.set_content_margin_all(6)
	pop.border_width_left = 3
	pop.border_color = ORANGE
	t.set_stylebox("panel", "PopupMenu", pop)
	t.set_stylebox("hover", "PopupMenu", _box(ORANGE.darkened(0.5), 0))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", YELLOW)
	t.set_color("font_separator_color", "PopupMenu", ORANGE)
	t.set_font("font", "PopupMenu", font())
	t.set_font_size("font_size", "PopupMenu", 17)
	# tabs: flat, orange underline on the open one
	var tab_off := _box(Color(0, 0, 0, 0), 0)
	tab_off.content_margin_left = 16
	tab_off.content_margin_right = 16
	tab_off.content_margin_top = 6
	tab_off.content_margin_bottom = 8
	var tab_on := tab_off.duplicate() as StyleBoxFlat
	tab_on.border_width_bottom = 3
	tab_on.border_color = ORANGE
	var tab_hov := tab_off.duplicate() as StyleBoxFlat
	tab_hov.bg_color = SLATE_HI
	t.set_stylebox("tab_selected", "TabContainer", tab_on)
	t.set_stylebox("tab_unselected", "TabContainer", tab_off)
	t.set_stylebox("tab_hovered", "TabContainer", tab_hov)
	t.set_stylebox("tab_focus", "TabContainer", _box(Color(0, 0, 0, 0), 0))
	var tpanel := _box(Color(0, 0, 0, 0), 0)
	tpanel.border_width_top = 1
	tpanel.border_color = LINE
	tpanel.content_margin_top = 16
	t.set_stylebox("panel", "TabContainer", tpanel)
	t.set_color("font_selected_color", "TabContainer", YELLOW)
	t.set_color("font_unselected_color", "TabContainer", MUTED)
	t.set_color("font_hovered_color", "TabContainer", TEXT)
	t.set_font("font", "TabContainer", font(true))
	t.set_font_size("font_size", "TabContainer", 20)
	var track := _box(LINE, 2)
	track.content_margin_top = 2
	track.content_margin_bottom = 2
	var filled := _box(ORANGE, 2)
	filled.content_margin_top = 2
	filled.content_margin_bottom = 2
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", filled)
	t.set_stylebox("grabber_area_highlight", "HSlider", filled)
	t.set_stylebox("separator", "HSeparator", _line())
	t.set_constant("separation", "HSeparator", 14)
	_theme = t
	return t


static func _tick_icon(radio: bool, on: bool) -> ImageTexture:
	## 20 px box / radio drawn in code: outline always visible on slate, orange fill when on.
	const N := 20
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var c := (N - 1) / 2.0
	for y in N:
		for x in N:
			var col := Color(0, 0, 0, 0)
			if radio:
				var d := Vector2(x - c, y - c).length()
				if d <= 8.5 and d >= 6.8:
					col = MUTED
				elif on and d <= 4.6:
					col = ORANGE
			else:
				var e := maxf(absf(x - c), absf(y - c))
				if e <= 8.5 and e >= 6.9:
					col = MUTED
				elif on and e <= 4.8:
					col = ORANGE
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


static func _box(c: Color, r: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(r)
	return s


static func _line() -> StyleBoxLine:
	var s := StyleBoxLine.new()
	s.color = LINE
	s.thickness = 1
	return s


static func heading(text: String, size := 40) -> Label:
	## Condensed caps title with the hi-vis underline.
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_override("font", font(true))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", TEXT)
	return l


static func section(num: int, text: String) -> HBoxContainer:
	## "1  WEATHER" row heading on a briefing form.
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var n := Label.new()
	n.text = str(num)
	n.add_theme_font_override("font", font(true))
	n.add_theme_font_size_override("font_size", 22)
	n.add_theme_color_override("font_color", ORANGE)
	h.add_child(n)
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_override("font", font(true))
	l.add_theme_font_size_override("font_size", 19)
	l.add_theme_color_override("font_color", TEXT)
	h.add_child(l)
	return h


static func small(text: String, col := MUTED, size := 15) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


static func stripe(w := 120.0, col := ORANGE, h := 4.0) -> ColorRect:
	var r := ColorRect.new()
	r.color = col
	r.custom_minimum_size = Vector2(w, h)
	r.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return r
