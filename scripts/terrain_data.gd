class_name TerrainData
extends RefCounted
## Loads the real-world grids built by tools/*.py (run tools/pack_game.py last)
## and exposes them as GPU textures plus CPU lookups.
## World space: x = east, z = south, y = up, metres, origin at the map's NW
## corner; cell (0,0)'s centre is at (cell/2, cell/2).

const DIR := "res://data/"

var width: int
var height: int
var cell: float
var min_h: float
var max_h: float
var meta: Dictionary
var grid_meta: Dictionary
var fuel_meta: Dictionary
var season_now: int

var heights: PackedFloat32Array
var cover: PackedByteArray    # RGBA: fuel type, surface x10, road class, water
var history: PackedByteArray  # RGBA: years since fire, severity, burn count, density|type<<4
var evc: PackedByteArray
var fuel_elevated: PackedByteArray
var fuel_bark: PackedByteArray

var height_tex: ImageTexture
var cover_tex: ImageTexture
var history_tex: ImageTexture
var fuel_lut_tex: ImageTexture  # 256x1: ground colour per fuel code
var mask_tex: ImageTexture      # 10 m RGBA8: canopy fraction, grass fraction, recent severe burn
var lines_tex: ImageTexture     # 5 m RG8: road mask, water mask (softened)
var mask: PackedByteArray


func load_all() -> void:
	var t0 := Time.get_ticks_msec()
	meta = _json(DIR + "dem.json")
	grid_meta = _json(DIR + "grid/grid.json")
	fuel_meta = _json(DIR + "fuel_types.json")
	season_now = int(fuel_meta.get("game_season", 2027))
	width = int(meta.width)
	height = int(meta.height)
	cell = float(meta.cell_m)
	min_h = float(meta.min)
	max_h = float(meta.max)

	var hb := _bytes(DIR + "dem.r32")
	heights = hb.to_float32_array()
	cover = _bytes(DIR + "grid/cover.rgba8")
	history = _bytes(DIR + "grid/history.rgba8")
	evc = _bytes(DIR + "grid/evc.u8")
	fuel_elevated = _bytes(DIR + "grid/fuel_elevated.u8")
	fuel_bark = _bytes(DIR + "grid/fuel_bark.u8")

	height_tex = ImageTexture.create_from_image(
		Image.create_from_data(width, height, false, Image.FORMAT_RF, hb))
	cover_tex = ImageTexture.create_from_image(
		Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, cover))
	history_tex = ImageTexture.create_from_image(
		Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, history))
	mask = _bytes(DIR + "grid/mask10.rgba8")
	mask_tex = ImageTexture.create_from_image(
		Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, mask))
	var lines_img := Image.create_from_data(width * 2, height * 2, false, Image.FORMAT_RG8,
		_bytes(DIR + "grid/lines5.rg8"))
	lines_tex = ImageTexture.create_from_image(lines_img)
	_build_lut()
	print("TerrainData: %dx%d cells loaded in %d ms" % [width, height, Time.get_ticks_msec() - t0])


func _build_lut() -> void:
	# Ground tone per PHOENIX fuel code, as seen from above (litter + understorey + canopy).
	var cols := {
		0: Color(0.42, 0.40, 0.37),
		8: Color(0.33, 0.37, 0.22), 7: Color(0.27, 0.35, 0.18), 45: Color(0.35, 0.36, 0.23),
		12: Color(0.18, 0.29, 0.14), 11: Color(0.12, 0.24, 0.11), 13: Color(0.20, 0.30, 0.16),
		18: Color(0.43, 0.44, 0.30), 9: Color(0.47, 0.46, 0.28), 2: Color(0.31, 0.37, 0.22),
		5: Color(0.37, 0.37, 0.26), 14: Color(0.25, 0.33, 0.18), 16: Color(0.58, 0.56, 0.38),
		20: Color(0.66, 0.60, 0.36),
	}
	var lut := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	for x in 256:
		lut.set_pixel(x, 0, cols.get(x, Color(1, 0, 1)))
	fuel_lut_tex = ImageTexture.create_from_image(lut)


# ---------------------------------------------------------------- queries

func size_m() -> Vector2:
	return Vector2(width * cell, height * cell)


func centre() -> Vector3:
	var s := size_m() * 0.5
	return Vector3(s.x, height_at(s.x, s.y), s.y)


func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(int(floor(p.x / cell)), int(floor(p.z / cell)))


func in_map(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < width and c.y < height


func height_at(x: float, z: float) -> float:
	## Bilinear between cell centres (matches GPU linear sampling).
	var fx := clampf(x / cell - 0.5, 0.0, width - 1.001)
	var fz := clampf(z / cell - 0.5, 0.0, height - 1.001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var i := iz * width + ix
	return lerpf(lerpf(heights[i], heights[i + 1], tx),
		lerpf(heights[i + width], heights[i + width + 1], tx), tz)


func raycast(origin: Vector3, dir: Vector3, max_dist := 120000.0) -> Variant:
	## March a ray against the heightmap. Returns the hit Vector3 or null.
	var sz := size_m()
	var t := 0.0
	if origin.y > max_h and dir.y < 0.0:
		t = (origin.y - max_h) / -dir.y
	var prev_t := t
	while t < max_dist:
		var p := origin + dir * t
		var inside := p.x >= 0 and p.z >= 0 and p.x <= sz.x and p.z <= sz.y
		var gh := height_at(p.x, p.z) if inside else min_h - 50.0
		if inside and p.y <= gh:
			var lo := prev_t
			var hi := t
			for k in 14:
				var mid := (lo + hi) * 0.5
				var q := origin + dir * mid
				if q.y <= height_at(q.x, q.z):
					hi = mid
				else:
					lo = mid
			return origin + dir * hi
		if dir.y >= 0.0 and p.y > max_h:
			return null
		prev_t = t
		t += maxf(cell * 0.5, (p.y - gh) * 0.5)
	return null


func describe(c: Vector2i) -> Dictionary:
	if not in_map(c):
		return {}
	var i := c.y * width + c.x
	var o := i * 4
	var ei := evc[i]
	var e: Variant = grid_meta.evc[ei] if ei > 0 and ei < grid_meta.evc.size() else null
	var ft := str(cover[o])
	var yrs := history[o]
	return {
		"height": heights[i],
		"evc": e.name if e else "No native vegetation mapped (cleared land)",
		"fuel_type": fuel_meta.types[ft].name if fuel_meta.types.has(ft) else "?",
		"surface": cover[o + 1] / 10.0,
		"elevated": fuel_elevated[i] / 10.0,
		"bark": fuel_bark[i] / 10.0,
		"last_burn": 0 if yrs == 255 else season_now - yrs,
		"severity": grid_meta.burn_severity[history[o + 1]].code,
		"burn_type": ["", "bushfire", "planned burn"][(history[o + 3] >> 4) & 3],
		"burn_count": history[o + 2],
		"road": cover[o + 2],
		"water": cover[o + 3],
		"tree_density": ["none", "sparse", "medium", "dense"][history[o + 3] & 15],
	}


# ---------------------------------------------------------------- io

static func _bytes(path: String) -> PackedByteArray:
	var b := FileAccess.get_file_as_bytes(path)
	if b.is_empty():
		push_error("TerrainData: missing or empty " + path)
	return b


static func _json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))
