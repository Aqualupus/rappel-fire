class_name GameSettings
extends RefCounted
## Player settings: graphics, gameplay, camera and audio. Saved to user://settings.cfg,
## applied live. High = what the game did before there were settings.

const PATH := "user://settings.cfg"
const PRESETS := ["Low", "Medium", "High", "Ultra"]
const GFX_KEYS := ["shadows", "trees", "smoke", "ssao", "glow", "aa", "scale"]
const GFX := {
	"Low": {"shadows": 1, "trees": 0, "smoke": 0.5, "ssao": false, "glow": true, "aa": 0, "scale": 0.75},
	"Medium": {"shadows": 1, "trees": 1, "smoke": 0.75, "ssao": false, "glow": true, "aa": 1, "scale": 1.0},
	"High": {"shadows": 2, "trees": 2, "smoke": 1.0, "ssao": true, "glow": true, "aa": 2, "scale": 1.0},
	"Ultra": {"shadows": 3, "trees": 3, "smoke": 1.0, "ssao": true, "glow": true, "aa": 3, "scale": 1.0},
}
const SHADOW_NAMES := ["Off", "Near only", "2 cascades", "4 cascades"]
const TREE_NAMES := ["Low", "Medium", "High", "Ultra"]
const TREES := [[300.0, 2000.0, 200.0], [400.0, 2600.0, 300.0], [520.0, 3200.0, 420.0], [700.0, 4200.0, 600.0]]
const AA_NAMES := ["Off", "FXAA", "MSAA 2x", "MSAA 4x"]
const WINDOW_NAMES := ["Windowed", "Borderless fullscreen", "Exclusive fullscreen"]
const FPS_CAPS := [0, 30, 60, 90, 120, 144]
const SPEED_NAMES := ["", "1x (real time)", "5x", "30x", "120x"]
const BUSES := ["Effects", "Radio", "Ambient"]

const DEFAULTS := {
	"preset": "High", "window": 0, "vsync": true, "fps_cap": 0,
	"shadows": 2, "trees": 2, "smoke": 1.0, "ssao": true, "glow": true, "aa": 2, "scale": 1.0,
	"dispatch_speed": 3, "pause_urgent": false, "ghosts": true, "xray": true,
	"rot_sens": 1.0, "zoom_sens": 1.0, "invert_tilt": false, "edge_pan": false,
	"vol_master": 80.0, "vol_effects": 100.0, "vol_radio": 100.0, "vol_ambient": 100.0,
}

static var values := {}
static var _loaded := false


static func get_value(k: String) -> Variant:
	if not _loaded:
		load_file()
	return values.get(k, DEFAULTS.get(k))


static func load_file() -> void:
	_loaded = true
	values = DEFAULTS.duplicate()
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	for k in DEFAULTS:
		if cf.has_section_key("settings", k):
			var v: Variant = cf.get_value("settings", k)
			if typeof(v) == typeof(DEFAULTS[k]) or (DEFAULTS[k] is float and v is int):
				values[k] = v


static func save() -> void:
	var cf := ConfigFile.new()
	for k in values:
		cf.set_value("settings", k, values[k])
	cf.save(PATH)


static func set_value(k: String, v: Variant, main: Node) -> void:
	if not _loaded:
		load_file()
	values[k] = v
	if k in GFX_KEYS:
		values.preset = _matching_preset()
	apply_key(k, main)


static func set_preset(p: String, main: Node) -> void:
	if not _loaded:
		load_file()
	values.preset = p
	if GFX.has(p):
		values.merge(GFX[p], true)
		for k in GFX_KEYS:
			apply_key(k, main)


static func reset(main: Node) -> void:
	values = DEFAULTS.duplicate()
	_loaded = true
	apply_all(main)


static func _matching_preset() -> String:
	for p in PRESETS:
		var same := true
		for k in GFX_KEYS:
			if not is_equal_approx(float(values[k]), float(GFX[p][k])):
				same = false
		if same:
			return p
	return "Custom"


static func apply_all(main: Node) -> void:
	if not _loaded:
		load_file()
	_ensure_buses()
	for k in DEFAULTS:
		apply_key(k, main)


static func apply_key(k: String, main: Node) -> void:
	var v: Variant = values.get(k, DEFAULTS.get(k))
	var vp: Viewport = main.get_viewport()
	var headless := DisplayServer.get_name() == "headless"
	match k:
		"window":
			if headless or main.args.has("shot") or main.args.has("fpslog"):
				return
			DisplayServer.window_set_mode([DisplayServer.WINDOW_MODE_WINDOWED, DisplayServer.WINDOW_MODE_FULLSCREEN,
				DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN][int(v)])
		"vsync":
			if not headless:
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if v else DisplayServer.VSYNC_DISABLED)
		"fps_cap":
			Engine.max_fps = int(v)
		"shadows":
			if main.args.has("shadowsplits") or main.args.has("shadowmul"):
				return   # test args win
			var i := int(v)
			main.sun.shadow_enabled = i > 0
			main.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if i == 3 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			main.shadow_mul = [2.5, 1.2, 2.5, 3.0][i]
			main._on_cam_moved()
		"trees":
			var t: Array = TREES[clampi(int(v), 0, 3)]
			main.trees.set_detail(t[0], t[1], t[2])
		"smoke":
			main.fx.detail = float(v)
		"ssao":
			main.env.ssao_enabled = bool(v)
		"glow":
			main.env.glow_enabled = bool(v)
		"aa":
			var i := int(v)
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if i == 1 else Viewport.SCREEN_SPACE_AA_DISABLED
			vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][i]
		"scale":
			var s := float(v)
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if s < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
			vp.scaling_3d_scale = s
		"ghosts":
			main.crew.set_show_ghosts(bool(v))
		"xray":
			main.line_fx.set_xray(bool(v))
		"rot_sens":
			main.rig.rot_sens = float(v)
		"zoom_sens":
			main.rig.zoom_sens = float(v)
		"invert_tilt":
			main.rig.invert_tilt = bool(v)
		"edge_pan":
			main.rig.edge_pan = bool(v)
		"vol_master", "vol_effects", "vol_radio", "vol_ambient":
			_ensure_buses()
			var bus := "Master" if k == "vol_master" else k.substr(4).capitalize()
			var bi := AudioServer.get_bus_index(bus)
			if bi >= 0:
				var lin := float(v) / 100.0
				AudioServer.set_bus_volume_db(bi, linear_to_db(maxf(lin, 0.0001)))
				AudioServer.set_bus_mute(bi, lin <= 0.001)


static func _ensure_buses() -> void:
	## Buses for the sound that's coming: effects (rotors, saws, fire), radio, ambient (wind, birds).
	for b in BUSES:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, "Master")
