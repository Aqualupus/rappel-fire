class_name TreeBuilder
extends RefCounted
## Procedural eucalypts and understorey for the Victorian high country.
## Every archetype gets a near mesh (trunk + branches + leaf-clump cards) and,
## for the canopy trees, a cheap far mesh (prism trunk + crossed crown cards).
## Surface 0 = bark (vertex colour = bark tone, UV.y = height up the stem),
## surface 1 = foliage cards (UV into the leaf atlas).

enum { ASH, STRINGY, WHITEGUM, SNOWGUM, FERN, SHRUB, STAG }
const NAMES := ["alpine ash", "stringybark/messmate", "manna/candlebark", "snow gum",
	"tree fern", "shrub", "dead stag"]

# height m, trunk radius m, crown start (fraction of height), crown radius (fraction of height),
# stems, crookedness, bark colours (lower, upper), foliage tint, branch count, clumps per branch
const SPEC := {
	ASH:      {"h": 40.0, "r": 0.55, "crown": 0.62, "cr": 0.20, "stems": 1, "crook": 0.03,
		"bark0": Color(0.32, 0.29, 0.25), "bark1": Color(0.80, 0.78, 0.70), "stocking": 0.25,
		"leaf": Color(0.80, 0.92, 0.70), "branches": 7, "clumps": 3},
	STRINGY:  {"h": 24.0, "r": 0.45, "crown": 0.42, "cr": 0.34, "stems": 1, "crook": 0.10,
		"bark0": Color(0.36, 0.31, 0.27), "bark1": Color(0.45, 0.40, 0.35), "stocking": 1.0,
		"leaf": Color(0.85, 0.90, 0.72), "branches": 8, "clumps": 3},
	WHITEGUM: {"h": 28.0, "r": 0.50, "crown": 0.45, "cr": 0.35, "stems": 1, "crook": 0.08,
		"bark0": Color(0.55, 0.52, 0.47), "bark1": Color(0.90, 0.88, 0.82), "stocking": 0.12,
		"leaf": Color(0.80, 0.90, 0.78), "branches": 8, "clumps": 3},
	SNOWGUM:  {"h": 9.0, "r": 0.22, "crown": 0.35, "cr": 0.45, "stems": 3, "crook": 0.30,
		"bark0": Color(0.62, 0.60, 0.52), "bark1": Color(0.88, 0.86, 0.80), "stocking": 0.0,
		"leaf": Color(0.78, 0.92, 0.88), "branches": 4, "clumps": 3},
	SHRUB:    {"h": 2.4, "r": 0.04, "crown": 0.15, "cr": 0.55, "stems": 4, "crook": 0.25,
		"bark0": Color(0.30, 0.25, 0.20), "bark1": Color(0.35, 0.30, 0.24), "stocking": 1.0,
		"leaf": Color(0.70, 0.80, 0.55), "branches": 0, "clumps": 2},
	STAG:     {"h": 30.0, "r": 0.45, "crown": 0.55, "cr": 0.18, "stems": 1, "crook": 0.07,
		"bark0": Color(0.30, 0.29, 0.28), "bark1": Color(0.68, 0.67, 0.64), "stocking": 0.0,
		"leaf": Color(1, 1, 1), "branches": 5, "clumps": 0},
}

static var leaf_tex: ImageTexture
static var crown_tex: ImageTexture
static var frond_tex: ImageTexture


# =================================================================== textures

static func make_textures() -> void:
	leaf_tex = ImageTexture.create_from_image(_leaf_image(512, 72, 0.0))
	crown_tex = ImageTexture.create_from_image(_crown_image(256))
	frond_tex = ImageTexture.create_from_image(_frond_image(256))


static func _leaf_image(size: int, sprays: int, seed_off: float) -> Image:
	## Four round, gappy clumps of pendulous lance-shaped leaves (one per quadrant),
	## so each card reads as a clump of foliage rather than a square.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234 + int(seed_off)
	var q := size / 2
	for quad in 4:
		var qc := Vector2((quad % 2) * q + q * 0.5, (quad / 2) * q + q * 0.42)
		for s in sprays / 4:
			var a := rng.randf() * TAU
			var r := sqrt(rng.randf()) * q * 0.30
			var cx := qc.x + cos(a) * r
			var cy := qc.y + sin(a) * r * 0.8
			var n := rng.randi_range(4, 7)
			for k in n:
				var ang := deg_to_rad(rng.randf_range(60.0, 120.0))  # hang downwards
				var len := rng.randf_range(0.10, 0.17) * q
				var wid := len * rng.randf_range(0.14, 0.2)
				var g := rng.randf_range(0.6, 1.0)
				var col := Color(0.40 * g + 0.10, 0.50 * g + 0.12, 0.30 * g + 0.08)
				if rng.randf() < 0.1:
					col = col.lerp(Color(0.62, 0.52, 0.30), 0.5)  # a few dry leaves
				_leaf(img, Vector2(cx, cy) + Vector2(rng.randf_range(-3, 3), rng.randf_range(-3, 3)),
					ang + rng.randf_range(-0.2, 0.2), len, wid, col)
	_fix_alpha_bleed(img)
	img.generate_mipmaps()
	return img


static func _leaf(img: Image, base: Vector2, ang: float, len: float, wid: float, col: Color) -> void:
	var dir := Vector2(cos(ang), sin(ang))
	var nrm := Vector2(-dir.y, dir.x)
	# slight sickle curve
	var bend := wid * 0.8
	var steps := int(len)
	var sz := img.get_size()
	for i in steps:
		var t := float(i) / steps
		var half := wid * sin(PI * pow(t, 0.7)) * 0.5
		var c := base + dir * (t * len) + nrm * (bend * t * t)
		for j in range(-int(ceil(half)), int(ceil(half)) + 1):
			var p := c + nrm * j
			var x := int(p.x)
			var y := int(p.y)
			if x < 0 or y < 0 or x >= sz.x or y >= sz.y:
				continue
			var shade := 1.0 - 0.25 * absf(j) / maxf(half, 0.5)
			img.set_pixel(x, y, Color(col.r * shade, col.g * shade, col.b * shade, 1.0))


static func _crown_image(size: int) -> Image:
	## Whole-crown silhouette for far cards: clumpy, gappy, eucalypt-like.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for k in 70:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * 0.40
		var c := Vector2(0.5 + cos(a) * r, 0.42 + sin(a) * r * 0.75) * size
		var rad := rng.randf_range(0.04, 0.085) * size
		var g := rng.randf_range(0.6, 1.0)
		var col := Color(0.22 * g + 0.05, 0.30 * g + 0.07, 0.17 * g + 0.04)
		for y in range(int(c.y - rad), int(c.y + rad) + 1):
			for x in range(int(c.x - rad), int(c.x + rad) + 1):
				if x < 0 or y < 0 or x >= size or y >= size:
					continue
				var d := Vector2(x, y).distance_to(c) / rad
				if d < 1.0 and rng.randf() > d * 0.55:
					var sh := 0.75 + 0.25 * (1.0 - (y - c.y + rad) / (2.0 * rad))
					img.set_pixel(x, y, Color(col.r * sh, col.g * sh, col.b * sh, 1.0))
	_fix_alpha_bleed(img)
	img.generate_mipmaps()
	return img


static func _frond_image(size: int) -> Image:
	## Tree-fern frond: a midrib with pinnae, drawn along the texture's x axis.
	var img := Image.create(size, size / 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var h := size / 4
	for x in size:
		var t := float(x) / size
		var span := (1.0 - t) * 0.9 * h * 0.5 * (0.4 + 0.6 * sin(PI * minf(t * 1.6, 1.0)))
		var y0 := h / 2
		for y in h:
			var dy := absf(y - y0)
			var pinna := fmod(x * 0.25, 1.0) < 0.6
			if dy < 1.0 or (dy < span and pinna and dy > 0.5):
				var g := 0.85 + 0.15 * sin(x * 0.3)
				img.set_pixel(x, y, Color(0.22 * g, 0.42 * g, 0.16 * g, 1.0))
	_fix_alpha_bleed(img)
	img.generate_mipmaps()
	return img


static func _fix_alpha_bleed(img: Image) -> void:
	## Give transparent texels the average leaf colour so mipmaps don't fringe white/black.
	var sz := img.get_size()
	for y in sz.y:
		for x in sz.x:
			var c := img.get_pixel(x, y)
			if c.a < 0.01:
				img.set_pixel(x, y, Color(0.24, 0.32, 0.18, 0.0))


# =================================================================== impostors

static func bake_impostor(mesh: ArrayMesh, host: Node, px_h := 512) -> Dictionary:
	## Render the near mesh side-on into a texture, so far trees are a picture of
	## the same tree. Returns {tex, w, h, y0} in model units.
	var aabb := mesh.get_aabb()
	var w := maxf(aabb.size.x, aabb.size.z) * 1.02
	var h := aabb.size.y * 1.02
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.size = Vector2i(maxi(16, int(px_h * w / h) / 4 * 4), px_h)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.msaa_3d = Viewport.MSAA_4X
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.5
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 20, 0)
	sun.light_energy = 0.3
	vp.add_child(sun)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	vp.add_child(mi)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = h
	var cx := aabb.position.x + aabb.size.x * 0.5
	var cz := aabb.position.z + aabb.size.z * 0.5
	cam.position = Vector3(cx, aabb.position.y + aabb.size.y * 0.5, cz + 200.0)
	cam.near = 1.0
	cam.far = 400.0
	vp.add_child(cam)
	host.add_child(vp)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	img.convert(Image.FORMAT_RGBA8)
	_bleed(img)
	img.generate_mipmaps()
	return {"tex": ImageTexture.create_from_image(img), "w": w, "h": h, "y0": aabb.position.y, "cx": cx, "cz": cz}


static func _bleed(img: Image) -> void:
	## Transparent texels take the average opaque colour, so mipmaps don't darken edges.
	var sz := img.get_size()
	var sum := Color(0, 0, 0)
	var n := 0
	var data := img.get_data()
	for i in range(0, data.size(), 4):
		if data[i + 3] > 128:
			sum += Color8(data[i], data[i + 1], data[i + 2])
			n += 1
	var avg := sum / maxf(n, 1)
	for i in range(0, data.size(), 4):
		if data[i + 3] <= 128:
			data[i] = int(avg.r * 255)
			data[i + 1] = int(avg.g * 255)
			data[i + 2] = int(avg.b * 255)
			data[i + 3] = 0
		else:
			data[i + 3] = 255
	img.set_data(sz.x, sz.y, false, Image.FORMAT_RGBA8, data)


static func impostor_mesh(info: Dictionary) -> ArrayMesh:
	## Two crossed quads showing the baked picture.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w: float = info.w
	var h: float = info.h
	var y0: float = info.y0
	var c := Vector3(info.cx, 0, info.cz)
	var centre := c + Vector3(0, y0 + h * 0.6, 0)
	var n_leaf := [0]
	for k in 2:
		var ax := (Vector3.RIGHT if k == 0 else Vector3.BACK) * (w * 0.5)
		var up := Vector3(0, h, 0)
		var b := c + Vector3(0, y0, 0)
		_quad(st, b - ax, b + ax, b + ax + up, b - ax + up, Vector2(0, 1), Vector2(1, 0), Color(1, 1, 1), centre, n_leaf)
	var m := ArrayMesh.new()
	st.commit(m)
	return m


# =================================================================== meshes

static func build(arch: int, far := false, variant := 1) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = variant * 7919 + arch * 104729 + (1 if far else 0)
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SurfaceTool.new()
	leaf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n_leaf := [0]
	match arch:
		FERN:
			_fern(bark, leaf, rng, n_leaf)
		_:
			if far:
				_far_tree(arch, bark, leaf, rng, n_leaf)
			else:
				_tree(arch, bark, leaf, rng, n_leaf)
	var mesh := ArrayMesh.new()
	bark.index()             # merge shared ring vertices so trunks shade smoothly
	bark.generate_normals()
	bark.commit(mesh)
	if n_leaf[0] > 0:
		leaf.commit(mesh)
	return mesh


static func _tree(arch: int, bark: SurfaceTool, leaf: SurfaceTool, rng: RandomNumberGenerator, n_leaf: Array) -> void:
	var s: Dictionary = SPEC[arch]
	var h: float = s.h
	for stem in s.stems:
		var lean := Vector3.ZERO
		if s.stems > 1:
			var a: float = TAU * stem / s.stems + rng.randf_range(-0.4, 0.4)
			lean = Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.25, 0.5)
		var sh: float = h * (1.0 if stem == 0 else rng.randf_range(0.7, 0.95))
		var r: float = s.r * (1.0 if s.stems == 1 else rng.randf_range(0.6, 1.0))
		# stem path
		var pts: Array[Vector3] = []
		var rads: Array[float] = []
		var segs := 7 if arch != SHRUB else 3
		var p := Vector3.ZERO
		var dir := (Vector3.UP + lean).normalized()
		for i in segs + 1:
			var t := float(i) / segs
			pts.append(p)
			rads.append(r * lerpf(1.0, 0.18, pow(t, 0.8)) * (1.55 if i == 0 else (1.08 if i == 1 else 1.0)))  # root flare
			dir = (dir + Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)) * s.crook).normalized()
			if arch == SNOWGUM:
				dir = (dir + Vector3.UP * 0.15).normalized()
			p += dir * (sh / segs)
		_tube(bark, pts, rads, 3 if arch == SHRUB else (5 if arch == SNOWGUM else 8), s, sh)
		# branches in the crown
		var crown_y: float = s.crown
		var nb: int = s.branches
		var top := pts[pts.size() - 1]
		var cr: float = h * s.cr
		for b in nb:
			var t := lerpf(crown_y, 0.92, float(b) / maxf(nb - 1, 1)) + rng.randf_range(-0.04, 0.04)
			var base := _along(pts, t)
			var a := rng.randf() * TAU
			var out := Vector3(cos(a), rng.randf_range(0.5, 1.1), sin(a)).normalized()
			var blen := cr * rng.randf_range(0.6, 1.1) * (1.0 - 0.4 * (t - crown_y))
			var mid := base + out * blen * 0.55 + Vector3(0, blen * 0.1, 0)
			var tip := base + out * blen
			var br := r * 0.28 * (1.0 - t * 0.5)
			_tube(bark, [base, mid, tip] as Array[Vector3], [br, br * 0.6, br * 0.25] as Array[float], 4, s, sh, t)
			if arch == STAG:
				continue
			# twigs of foliage around the outer half of each branch
			var crown_c := top - Vector3(0, cr * 0.35, 0)
			for c in s.clumps + 1:
				var cp := mid.lerp(tip, rng.randf_range(0.2, 1.15)) + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 0.7), rng.randf_range(-1, 1)) * cr * 0.22
				_clump(leaf, cp, cr * rng.randf_range(0.38, 0.56), rng, s.leaf, crown_c, n_leaf)
		if arch != STAG and s.clumps > 0:
			# fill the crown volume (an open, flat-topped eucalypt crown)
			var crown_c := top - Vector3(0, cr * 0.35, 0)
			var fill := 4 if arch != SHRUB else 5
			for c in fill:
				var a := rng.randf() * TAU
				var rr := sqrt(rng.randf()) * cr * 0.7
				var off := Vector3(cos(a) * rr, rng.randf_range(-0.45, 0.25) * cr, sin(a) * rr)
				_clump(leaf, crown_c + off, cr * rng.randf_range(0.38, 0.6), rng, s.leaf, crown_c, n_leaf)


static func _far_tree(arch: int, bark: SurfaceTool, leaf: SurfaceTool, rng: RandomNumberGenerator, n_leaf: Array) -> void:
	var s: Dictionary = SPEC[arch]
	var h: float = s.h
	var cr: float = h * s.cr * 0.95
	var crown_c := Vector3(0, h * lerpf(s.crown, 1.0, 0.55), 0)
	var stem_top := crown_c.y if arch != STAG else h
	var dim := s.duplicate()
	dim.bark1 = (s.bark0 as Color).lerp(s.bark1, 0.45)  # far trunks read darker through the canopy
	_tube(bark, [Vector3.ZERO, Vector3(0, stem_top, 0)] as Array[Vector3], [s.r * 0.8, s.r * 0.2] as Array[float], 3, dim, h)
	if arch == STAG:
		return
	var ch: float = h * (1.0 - s.crown) * 0.75 + cr * 0.3
	for k in 3:
		var a := PI * k / 3.0 + rng.randf() * 0.3
		var ax := Vector3(cos(a), 0, sin(a)) * cr
		var up := Vector3(0, ch, 0)
		var c := crown_c - up * 0.45
		_quad(leaf, c - ax, c + ax, c + ax + up, c - ax + up, Vector2(0, 1), Vector2(1, 0), s.leaf, crown_c, n_leaf)


static func _fern(bark: SurfaceTool, leaf: SurfaceTool, rng: RandomNumberGenerator, n_leaf: Array) -> void:
	var s := {"bark0": Color(0.16, 0.12, 0.09), "bark1": Color(0.22, 0.17, 0.12), "stocking": 1.0}
	var h := rng.randf_range(2.5, 4.0)
	_tube(bark, [Vector3.ZERO, Vector3(0.1, h * 0.5, 0.05), Vector3(0.15, h, 0.1)] as Array[Vector3],
		[0.16, 0.14, 0.15] as Array[float], 6, s, h)
	var top := Vector3(0.15, h, 0.1)
	var n := 12
	for f in n:
		var a := TAU * f / n + rng.randf_range(-0.15, 0.15)
		var out := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-out.z, 0, out.x)
		var flen := rng.randf_range(2.2, 3.0)
		var segs := 4
		var prev := top
		for i in segs:
			var t0 := float(i) / segs
			var t1 := float(i + 1) / segs
			# arch up then droop
			var p1 := top + out * (flen * t1) + Vector3(0, 0.9 * t1 - 1.6 * t1 * t1, 0)
			var w0 := 0.45 * (1.0 - t0 * 0.7)
			var w1 := 0.45 * (1.0 - t1 * 0.7)
			_quad(leaf, prev - side * w0, prev + side * w0 * 0.0 - side * 0.0 + side * w0, p1 + side * w1, p1 - side * w1,
				Vector2(t0, 1), Vector2(t1, 0), Color(1, 1, 1), top - Vector3(0, 0.5, 0), n_leaf)
			prev = p1


static func _along(pts: Array[Vector3], t: float) -> Vector3:
	var f := clampf(t, 0.0, 1.0) * (pts.size() - 1)
	var i := mini(int(f), pts.size() - 2)
	return pts[i].lerp(pts[i + 1], f - i)


static func _tube(st: SurfaceTool, pts: Array[Vector3], rads: Array[float], sides: int, s: Dictionary, tree_h: float, t0 := 0.0) -> void:
	var rings := []
	for i in pts.size():
		var d: Vector3
		if i < pts.size() - 1:
			d = (pts[i + 1] - pts[i]).normalized()
		else:
			d = (pts[i] - pts[i - 1]).normalized()
		var a := d.cross(Vector3.FORWARD if absf(d.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
		var b := d.cross(a)
		var ring := []
		for k in sides + 1:
			var ang := TAU * k / sides
			ring.append(pts[i] + (a * cos(ang) + b * sin(ang)) * rads[i])
		rings.append(ring)
	for i in pts.size() - 1:
		for k in sides:
			var v := [rings[i][k], rings[i][k + 1], rings[i + 1][k + 1], rings[i + 1][k]]
			var ys := [pts[i].y, pts[i].y, pts[i + 1].y, pts[i + 1].y]
			for idx in [0, 1, 2, 0, 2, 3]:
				var y: float = ys[idx]
				var frac := clampf(y / tree_h, 0.0, 1.0)
				var stock_t := smoothstep(s.stocking * 0.9, s.stocking * 1.1 + 0.01, frac)
				var c: Color = (s.bark0 as Color).lerp(s.bark1, stock_t)
				st.set_color(c)
				st.set_uv(Vector2(float(k + (1 if idx in [1, 2] else 0)) / sides, y))
				st.add_vertex(v[idx])


static func _clump(st: SurfaceTool, c: Vector3, size: float, rng: RandomNumberGenerator, tint: Color, crown_c: Vector3, n_leaf: Array) -> void:
	## Three crossed leaf cards, each showing a random quarter of the leaf atlas.
	for k in 3:
		var yaw := rng.randf() * TAU
		var tilt := rng.randf_range(-0.5, 0.5)
		var ax := Vector3(cos(yaw), 0, sin(yaw))
		var up := Vector3(0, 1, 0).rotated(ax, tilt)
		var hw := ax * size * 0.5
		var hu := up * size * 0.5
		var u0 := rng.randi_range(0, 1) * 0.5
		var v0 := rng.randi_range(0, 1) * 0.5
		var col := tint * rng.randf_range(0.85, 1.1)
		_quad(st, c - hw - hu, c + hw - hu, c + hw + hu, c - hw + hu,
			Vector2(u0, v0 + 0.5), Vector2(u0 + 0.5, v0), col, crown_c, n_leaf)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		uv_lo: Vector2, uv_hi: Vector2, col: Color, crown_c: Vector3, n_leaf: Array) -> void:
	## uv_lo = UV at a (bottom-left), uv_hi = UV at c (top-right). Normals point out of
	## the crown so cards shade like a soft volume.
	var uvs := [uv_lo, Vector2(uv_hi.x, uv_lo.y), uv_hi, Vector2(uv_lo.x, uv_hi.y)]
	var vs := [a, b, c, d]
	for idx in [0, 1, 2, 0, 2, 3]:
		var v: Vector3 = vs[idx]
		var n := (v - crown_c)
		n = (n.normalized() + Vector3.UP * 0.6).normalized() if n.length() > 0.01 else Vector3.UP
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(uvs[idx])
		st.add_vertex(v)
	n_leaf[0] += 1
