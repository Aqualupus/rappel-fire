# Remote area rappel crew member: body, rig and PPE. Run in Blender with ROOT set:
#   ROOT = r"D:\Claude training\rappel-fire"; exec(open(ROOT + r"\tools\blender\build_crew.py").read())
# Axes as the aircraft: Blender +Y = forward (Godot -Z), +Z up, origin between
# the feet on the ground. Units are metres; the figure is ~1.78 m tall in boots.
# Body is one skinned mesh (shirt, trousers, belt, pockets) on the armature
# "Rig"; helmet, goggles, head, gloves and boots ride rigidly on their bones.
# Bones (Blender names, .L/.R): root, hips, spine, chest, neck, head,
# shoulder, upper_arm, forearm, hand, thigh, shin, foot, toe.
import math
from mathutils import Vector

g = globals()
exec(open(ROOT + r"\tools\blender\aircraft_lib.py").read(), g)

col = fresh_collection("Crew")
SHIRT = mat("crew_shirt", srgb(236, 178, 20), 0.0, 0.85)
PANTS = mat("crew_pants", srgb(52, 66, 44), 0.0, 0.9)
SKIN = mat("crew_skin", srgb(196, 146, 116), 0.0, 0.6)
HELMET = mat("crew_helmet", srgb(244, 200, 24), 0.0, 0.35)
LEATHER = mat("crew_leather", srgb(42, 32, 26), 0.0, 0.6)
GLOVE = mat("crew_glove", srgb(178, 140, 92), 0.0, 0.8)
WEB = mat("crew_web", srgb(30, 32, 30), 0.0, 0.8)
LENS = mat("crew_lens", srgb(40, 48, 56), 0.3, 0.08)
SOLE = mat("crew_sole", srgb(22, 22, 22), 0.0, 0.9)

# ---------------------------------------------------------------- skeleton
# A-pose: arms ~40 degrees out from the body, which skins more cleanly.
J = {
    "hips": Vector((0, 0.0, 0.97)),
    "spine": Vector((0, 0.0, 1.10)),
    "chest": Vector((0, 0.005, 1.30)),
    "neck": Vector((0, 0.0, 1.49)),
    "head": Vector((0, 0.015, 1.57)),
    "head_top": Vector((0, 0.015, 1.80)),
}
for s, x in (("L", -1.0), ("R", 1.0)):   # faces +Y, so its left is -X
    sh = Vector((0.20 * x, -0.005, 1.425))
    el = sh + Vector((0.185 * x, 0.0, -0.225))
    wr = el + Vector((0.165 * x, 0.03, -0.20))
    J["clav." + s] = Vector((0.03 * x, 0.0, 1.45))
    J["shoulder." + s] = sh
    J["elbow." + s] = el
    J["wrist." + s] = wr
    J["hand_end." + s] = wr + Vector((0.07 * x, 0.012, -0.085))
    J["hip." + s] = Vector((0.095 * x, 0.0, 0.92))
    J["knee." + s] = Vector((0.105 * x, 0.012, 0.51))
    J["ankle." + s] = Vector((0.11 * x, -0.015, 0.095))
    J["toe." + s] = Vector((0.115 * x, 0.13, 0.035))
    J["toe_end." + s] = Vector((0.115 * x, 0.20, 0.035))

# ---------------------------------------------------------------- body (skin modifier)
# (joint, radius across, radius front-back)
SK = [
    ("pelvis", J["hips"] + Vector((0, -0.005, -0.03)), 0.165, 0.115),
    ("waist", J["spine"], 0.150, 0.105),
    ("chest", J["chest"], 0.180, 0.125),
    ("upchest", Vector((0, 0.0, 1.41)), 0.180, 0.115),
    ("neck", J["neck"], 0.066, 0.064),
    ("neck2", J["head"] + Vector((0, -0.01, -0.01)), 0.060, 0.062),
]
LIMBS = []
for s, x in (("L", -1.0), ("R", 1.0)):   # faces +Y, so its left is -X
    LIMBS += [
        ("clav." + s, Vector((0.11 * x, -0.005, 1.43)), 0.085, 0.080),
        ("shoulder." + s, J["shoulder." + s], 0.072, 0.070),
        ("bicep." + s, J["shoulder." + s].lerp(J["elbow." + s], 0.5), 0.060, 0.060),
        ("elbow." + s, J["elbow." + s], 0.050, 0.050),
        ("forearm." + s, J["elbow." + s].lerp(J["wrist." + s], 0.4), 0.052, 0.047),
        ("wrist." + s, J["wrist." + s], 0.040, 0.036),
        ("hip." + s, J["hip." + s] + Vector((0.005 * x, 0, -0.02)), 0.095, 0.10),
        ("thigh." + s, J["hip." + s].lerp(J["knee." + s], 0.45), 0.082, 0.085),
        ("knee." + s, J["knee." + s], 0.058, 0.062),
        ("calf." + s, J["knee." + s].lerp(J["ankle." + s], 0.3), 0.060, 0.066),
        ("ankle." + s, J["ankle." + s] + Vector((0, 0, 0.06)), 0.045, 0.048),
    ]
names = [n for n, *_ in SK + LIMBS]
pts = {n: (p, rx, ry) for n, p, rx, ry in SK + LIMBS}
edges = [("pelvis", "waist"), ("waist", "chest"), ("chest", "upchest"), ("upchest", "neck"), ("neck", "neck2")]
for s in ("L", "R"):
    edges += [("upchest", "clav." + s), ("clav." + s, "shoulder." + s), ("shoulder." + s, "bicep." + s),
              ("bicep." + s, "elbow." + s), ("elbow." + s, "forearm." + s), ("forearm." + s, "wrist." + s),
              ("pelvis", "hip." + s), ("hip." + s, "thigh." + s), ("thigh." + s, "knee." + s),
              ("knee." + s, "calf." + s), ("calf." + s, "ankle." + s)]

me = bpy.data.meshes.new("BodySkel")
me.from_pydata([pts[n][0] for n in names], [(names.index(a), names.index(b)) for a, b in edges], [])
body = bpy.data.objects.new("Body", me)
col.objects.link(body)
skm = body.modifiers.new("skin", "SKIN")
skm.branch_smoothing = 0.6
skm.use_smooth_shade = True
for i, n in enumerate(names):
    sv = me.skin_vertices[0].data[i]
    sv.radius = (pts[n][1], pts[n][2])
    sv.use_root = n == "pelvis"
sub = body.modifiers.new("sub", "SUBSURF")
sub.levels = 2
sub.render_levels = 2
apply_all(col)
for m in (SHIRT, PANTS, SKIN):
    body.data.materials.append(m)


def body_mat(c):
    if c.z > 1.50:
        return 2                         # neck skin above the collar
    if c.z > 0.985:
        return 0                         # shirt (sleeves run to the wrist)
    return 1                             # trousers


for p in body.data.polygons:
    p.material_index = body_mat(p.center)
    p.use_smooth = True


def add_part(name, bm, mats, smooth=True, subsurf=0):
    return new_obj(name, bm, col, mats, smooth=smooth, subsurf=subsurf)


def ring_band(name, centre, rx, ry, h, mats, n=32, t=0.012, sub_lv=1):
    """A belt or cuff: a short open tube around an elliptical section."""
    bm = bmesh.new()
    rows = []
    for k, (dz, grow) in enumerate(((-h / 2, 0.0), (-h / 2, t), (h / 2, t), (h / 2, 0.0))):
        row = []
        for i in range(n):
            a = 2 * math.pi * i / n
            row.append(bm.verts.new(centre + Vector(((rx + grow) * math.cos(a), (ry + grow) * math.sin(a), dz))))
        rows.append(row)
    for r in range(3):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((rows[r][i], rows[r][j], rows[r + 1][j], rows[r + 1][i]))
    return add_part(name, bm, mats, subsurf=sub_lv)


def box(name, c, size, mats, bevel=0.0, rot=(0, 0, 0), subsurf=0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
    if bevel:
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel, segments=2, affect="EDGES")
    ob = add_part(name, bm, mats, subsurf=subsurf)
    ob.rotation_euler = rot
    ob.location = c
    return ob


# shirt details: collar, chest pockets with flaps, cuffs; trouser belt and cargo pockets
ring_band("Collar", Vector((0, -0.006, 1.475)), 0.082, 0.082, 0.03, [SHIRT], t=0.016)
for x in (-1, 1):
    box("Pocket", Vector((0.085 * x, 0.118, 1.30)), (0.07, 0.012, 0.085), [SHIRT], bevel=0.004, rot=(math.radians(-6), 0, 0))
    box("Flap", Vector((0.085 * x, 0.128, 1.345)), (0.074, 0.010, 0.026), [SHIRT], bevel=0.003, rot=(math.radians(-6), 0, 0))
    box("Cargo", Vector((0.17 * x, 0.0, 0.70)), (0.018, 0.10, 0.12), [PANTS], bevel=0.005)
ring_band("Belt", Vector((0, -0.003, 0.985)), 0.158, 0.112, 0.04, [WEB], t=0.01)
box("Buckle", Vector((0, 0.124, 0.985)), (0.05, 0.01, 0.035), [LENS], bevel=0.003)

# radio harness: a chest pouch on webbing straps over the shoulders
box("Radio", Vector((0.0, 0.142, 1.215)), (0.12, 0.05, 0.11), [WEB], bevel=0.008)
for x in (-1, 1):
    tube([Vector((0.055 * x, 0.13, 1.26)), Vector((0.10 * x, 0.10, 1.43)), Vector((0.11 * x, 0.0, 1.47)),
          Vector((0.10 * x, -0.11, 1.40)), Vector((0.07 * x, -0.13, 1.20))], 0.009, n=6, col=col, name="Strap", mats=[WEB])

# join the cloth bits into the skinned body
bpy.ops.object.select_all(action="DESELECT")
cloth = [o for o in col.objects if o.type == "MESH" and o.name.split(".")[0] in ("Collar", "Pocket", "Flap", "Cargo", "Belt", "Buckle", "Radio", "Strap")]
apply_all(col)
# tag each bit with the bone it should follow; automatic weights miss loose islands
TARGET = {"Collar": "chest", "Pocket": "chest", "Flap": "chest", "Radio": "chest", "Strap": "chest",
          "Belt": "hips", "Buckle": "hips"}
for o in cloth:
    n = o.name.split(".")[0]
    if n == "Cargo":
        cx = sum((o.matrix_world @ v.co).x for v in o.data.vertices) / len(o.data.vertices)
        t = "thigh.L" if cx < 0 else "thigh.R"
    else:
        t = TARGET[n]
    o.vertex_groups.new(name="tag:" + t).add(range(len(o.data.vertices)), 1.0, "REPLACE")
for o in cloth:
    o.select_set(True)
body.select_set(True)
bpy.context.view_layer.objects.active = body
bpy.ops.object.join()

# ---------------------------------------------------------------- rigid parts
# head: an egg sculpted by smooth bumps and dents (brow, sockets, cheekbones,
# nose, lips, chin), with separate eyes, brows and ears. Cropped hair shows
# under the helmet at the back and sides.
HAIR = mat("crew_hair", srgb(48, 36, 28), 0.0, 0.9)
EYE = mat("crew_eye", srgb(232, 228, 220), 0.0, 0.3)
IRIS = mat("crew_iris", srgb(60, 42, 28), 0.0, 0.2)
LIP = mat("crew_lip", srgb(170, 110, 96), 0.0, 0.5)
HX, HY, HZ = 0.080, 0.100, 0.116          # half width, depth, height


def gss(x, z, cx, cz, rx, rz):
    return math.exp(-((x - cx) / rx) ** 2 - ((z - cz) / rz) ** 2)


def face_dy(x, z):
    """Forward offset of the face surface at (x, z), head-local metres."""
    ax = abs(x)
    d = 0.0
    d -= 0.014 * gss(ax, z, 0.031, 0.002, 0.017, 0.009)        # eye sockets
    d += 0.004 * gss(ax, z, 0.031, 0.013, 0.015, 0.004)        # upper lids
    d += 0.018 * gss(x, z, 0.0, -0.062, 0.050, 0.045)          # muzzle: keeps the lower face upright
    d += 0.009 * gss(ax, z, 0.028, 0.024, 0.030, 0.009)        # brow ridge
    d += 0.004 * gss(ax, z, 0.0, 0.040, 0.045, 0.020)          # forehead
    d += 0.008 * gss(ax, z, 0.052, -0.016, 0.018, 0.016)       # cheekbones
    d -= 0.004 * gss(ax, z, 0.048, -0.055, 0.014, 0.022)       # cheek hollow
    # nose: a ridge growing from the brow to the tip, then tucking under
    if z < 0.02:
        t = min(1.0, max(0.0, (0.018 - z) / 0.058))
        w = 0.007 + 0.006 * t
        h = 0.003 + 0.020 * t ** 2.0 + 0.006 * math.exp(-((z + 0.034) / 0.009) ** 2)
        fall = 1.0 if z > -0.040 else math.exp(-((z + 0.040) / 0.007) ** 2)
        d += h * math.exp(-(x / w) ** 2) * fall
    d += 0.012 * gss(ax, z, 0.013, -0.037, 0.008, 0.008)       # nostril wings
    d += 0.008 * gss(x, z, 0.0, -0.058, 0.021, 0.006)         # upper lip
    d += 0.008 * gss(x, z, 0.0, -0.071, 0.018, 0.0055)          # lower lip
    d -= 0.005 * gss(x, z, 0.0, -0.0650, 0.022, 0.0025)        # mouth line
    d -= 0.002 * gss(x, z, 0.0, -0.080, 0.016, 0.004)          # under the lip
    d += 0.012 * gss(x, z, 0.0, -0.096, 0.021, 0.013)          # chin
    return d


def head_sx(z):
    return HX * (1.0 - 0.20 * max(0.0, -z / HZ) ** 1.5)       # narrower jaw


def face_y(x, z):
    """Front surface y of the sculpted head at (x, z)."""
    q = 1.0 - (x / head_sx(z)) ** 2 - (z / HZ) ** 2
    return HY * math.sqrt(max(q, 0.0)) + face_dy(x, z)


bm = bmesh.new()
bmesh.ops.create_uvsphere(bm, u_segments=96, v_segments=72, radius=1.0)
# tilt the rings so one follows the hairline (up at the temples, down at the nape)
TILT = math.radians(32)
bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(TILT, 3, "X"))
HAIR_N = Vector((0, -math.sin(TILT), math.cos(TILT)))
for f in bm.faces:
    c = f.calc_center_median()
    f.material_index = 2 if c.dot(HAIR_N) > 0.20 and c.y < 0.45 else 0
for v in bm.verts:
    x, y, z = v.co
    pz = z * HZ
    px = x * head_sx(pz)
    py = y * HY * (1.0 + 0.10 * max(0.0, -y))                   # longer to the back
    if y > 0:
        py += face_dy(px, pz) * min(1.0, y * 2.5)
        px *= 1.0 + 0.06 * y                                    # flatter face
    v.co = Vector((px, py, pz))
bm.normal_update()
head = add_part("Head", bm, [SKIN, LIP, HAIR])
head.location = J["head"] + Vector((0, 0.012, 0.075))
H0 = head.location

# eyes: a white ball with a dark iris cap, set into each socket
for x in (-1, 1):
    ex = 0.031 * x
    ey = face_y(ex, 0.0) + 0.0055
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=16, v_segments=12, radius=0.0115)
    for f in bm.faces:
        f.material_index = 1 if f.calc_center_median().y > 0.0095 else 0
    e = add_part("Eye", bm, [EYE, IRIS])
    e.location = H0 + Vector((ex, ey - 0.0115, 0.002))

# eyebrows: short flattened tubes along the brow ridge
for x in (-1, 1):
    pts = []
    for k in range(5):
        bx = x * (0.016 + 0.0075 * k)
        bz = 0.021 + 0.004 * math.sin(math.pi * k / 4) - 0.001 * k
        pts.append(H0 + Vector((bx, face_y(bx, bz) + 0.0015, bz)))
    br = tube(pts, 0.0028, n=6, col=col, name="Brow", mats=[HAIR])

# ears: a flattened shell with a rolled rim and a hollow, tilted back
for x in (-1, 1):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=20, v_segments=14, radius=1.0)
    for v in bm.verts:
        vx, vy, vz = v.co
        r = math.sqrt(vy * vy + vz * vz)
        w = 0.010 * (0.35 + 0.65 * r)                           # thick rim, thin middle
        if vx > 0:
            w -= 0.004 * max(0.0, 1.0 - r * 1.4)               # concha hollow
        v.co = Vector((vx * w, vy * 0.020 * (1.0 + 0.25 * max(0.0, vz)), vz * 0.032))
    if x < 0:
        bmesh.ops.scale(bm, vec=(-1, 1, 1), verts=bm.verts)
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    e = add_part("Ear", bm, [SKIN], subsurf=1)
    e.location = H0 + Vector((x * (head_sx(-0.01) - 0.002), -0.012, -0.008))
    e.rotation_euler = (math.radians(-12), 0, math.radians(-8 * x))

# helmet: a shell with a short brim all round and a raised ridge; goggles on the brim
bm = bmesh.new()
bmesh.ops.create_uvsphere(bm, u_segments=32, v_segments=16, radius=1.0)
for v in list(bm.verts):
    if v.co.z < -0.05:
        bm.verts.remove(v)
for v in bm.verts:
    x, y, z = v.co
    v.co = Vector((x * 0.113, y * 0.135, max(z, 0.0) * 0.108))
    if z > 0.3:
        v.co.z += 0.006 * math.exp(-(x / 0.08) ** 2) * min(1.0, (z - 0.3) * 4)   # centre ridge
shell = bm.edges[:]
edge = [e for e in bm.edges if e.is_boundary]
ext = bmesh.ops.extrude_edge_only(bm, edges=edge)
brim = [g for g in ext["geom"] if isinstance(g, bmesh.types.BMVert)]
for v in brim:
    d = Vector((v.co.x, v.co.y, 0)).normalized()
    v.co += d * (0.018 if v.co.y > 0 else 0.012) + Vector((0, 0, -0.008))
bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.006)
helmet = add_part("Helmet", bm, [HELMET], subsurf=1)
helmet.location = head.location + Vector((0, -0.004, 0.046))

gog = bmesh.new()
for x in (-1, 1):
    bmesh.ops.create_uvsphere(gog, u_segments=12, v_segments=8, radius=0.032,
                              matrix=Matrix.Translation((0.036 * x, 0.0, 0.0)) @ Matrix.Diagonal((1.0, 0.45, 0.75, 1.0)))
goggles = add_part("Goggles", gog, [LENS], subsurf=0)
goggles.location = helmet.location + Vector((0, 0.121, 0.026))
goggles.rotation_euler = (math.radians(-25), 0, 0)
ring_band("GoggleStrap", helmet.location + Vector((0, 0.0, 0.024)), 0.115, 0.135, 0.020, [WEB], t=0.004, sub_lv=0)


# boots: leather upper on a thick lug sole, laced front
def boot(x):
    bm = bmesh.new()
    # sole outline (u across, v along) and heights
    secs = [(-0.075, 0.050, 0.16), (-0.04, 0.054, 0.20), (0.02, 0.052, 0.20), (0.08, 0.050, 0.10), (0.14, 0.046, 0.075), (0.185, 0.032, 0.06)]
    rows = []
    for v, hw, ht in secs:
        r = []
        for k in range(12):
            a = 2 * math.pi * k / 12
            r.append(bm.verts.new(Vector((hw * math.cos(a), v, 0.035 + (ht - 0.035) * (0.5 + 0.5 * math.sin(a))))))
        rows.append(r)
    for i in range(len(rows) - 1):
        for k in range(12):
            j = (k + 1) % 12
            bm.faces.new((rows[i][k], rows[i][j], rows[i + 1][j], rows[i + 1][k]))
    bm.faces.new(rows[0][::-1])
    bm.faces.new(rows[-1])
    up = add_part("Boot", bm, [LEATHER], subsurf=2)
    up.location = Vector((J["ankle." + ("L" if x < 0 else "R")].x, 0.0, 0.0))
    so = box("Sole", up.location + Vector((0, 0.052, 0.02)), (0.095, 0.255, 0.04), [SOLE], bevel=0.016)
    return up, so


boots = [boot(-1), boot(1)]


# gloves: leather gauntlets with a thumb, slightly cupped
def glove(s, x):
    wr = J["wrist." + s]
    he = J["hand_end." + s]
    d = (he - wr).normalized()
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * 0.085, v.co.y * 0.035, v.co.z * 0.11))
    bmesh.ops.bevel(bm, geom=list(bm.edges), offset=0.012, segments=2, affect="EDGES")
    gl = add_part("Glove", bm, [GLOVE], subsurf=1)
    gl.location = wr.lerp(he, 0.55)
    gl.rotation_euler = Vector((0, 0, -1)).rotation_difference(d).to_euler()
    th = box("Thumb", gl.location + Vector((0, 0.035, 0.02)), (0.022, 0.05, 0.022), [GLOVE], bevel=0.008, subsurf=1)
    cuff = ring_band("Gauntlet", wr + Vector((0, 0, 0.01)), 0.045, 0.042, 0.07, [GLOVE], t=0.008)
    return gl, th, cuff


gloves = [glove("L", -1), glove("R", 1)]
apply_all(col)

# ---------------------------------------------------------------- armature
arm_data = bpy.data.armatures.new("Rig")
rig = bpy.data.objects.new("Rig", arm_data)
col.objects.link(rig)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode="EDIT")
eb = arm_data.edit_bones


def bone(name, head_pt, tail_pt, parent=None, deform=True):
    b = eb.new(name)
    b.head = head_pt
    b.tail = tail_pt
    b.use_deform = deform
    if parent:
        b.parent = eb[parent]
        b.use_connect = (eb[parent].tail - b.head).length < 1e-4
    return b


bone("root", Vector((0, 0, 0)), Vector((0, 0.25, 0)), deform=False)
bone("hips", J["hips"], J["spine"], "root")
bone("spine", J["spine"], J["chest"], "hips")
bone("chest", J["chest"], J["neck"], "spine")
bone("neck", J["neck"], J["head"], "chest")
bone("head", J["head"], J["head_top"], "neck")
for s in ("L", "R"):
    bone("shoulder." + s, J["clav." + s], J["shoulder." + s], "chest")
    bone("upper_arm." + s, J["shoulder." + s], J["elbow." + s], "shoulder." + s)
    bone("forearm." + s, J["elbow." + s], J["wrist." + s], "upper_arm." + s)
    bone("hand." + s, J["wrist." + s], J["hand_end." + s], "forearm." + s)
    bone("thigh." + s, J["hip." + s], J["knee." + s], "hips")
    bone("shin." + s, J["knee." + s], J["ankle." + s], "thigh." + s)
    bone("foot." + s, J["ankle." + s], J["toe." + s], "shin." + s)
    bone("toe." + s, J["toe." + s], J["toe_end." + s], "foot." + s)
# knees and elbows bend the right way: roll so the bend axis is X
bpy.ops.armature.select_all(action="SELECT")
bpy.ops.armature.calculate_roll(type="GLOBAL_POS_Y")
bpy.ops.object.mode_set(mode="OBJECT")

# skin the body with automatic weights
bpy.ops.object.select_all(action="DESELECT")
body = bpy.data.objects["Body"]
body.select_set(True)
rig.select_set(True)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.parent_set(type="ARMATURE_AUTO")
tags = {vg.index: vg.name[4:] for vg in body.vertex_groups if vg.name.startswith("tag:")}
for v in body.data.vertices:
    t = next((tags[g.group] for g in v.groups if g.group in tags), None)
    if t:
        for gi in [g.group for g in v.groups]:
            body.vertex_groups[gi].remove([v.index])
        body.vertex_groups[t].add([v.index], 1.0, "REPLACE")
for name in list(tags.values()):
    body.vertex_groups.remove(body.vertex_groups["tag:" + name])


def to_bone(ob, bname):
    mw = ob.matrix_world.copy()
    ob.parent = rig
    ob.parent_type = "BONE"
    ob.parent_bone = bname
    bpy.context.view_layer.update()
    ob.matrix_world = mw


for o in list(col.objects):
    n = o.name.split(".")[0]
    if n in ("Head", "Ear", "Eye", "Brow", "Helmet", "Goggles", "GoggleStrap"):
        to_bone(o, "head")
for i, s in enumerate(("L", "R")):
    for o in boots[i]:
        to_bone(o, "foot." + s)
    for o in gloves[i]:
        to_bone(o, "hand." + s)

print("crew tris:", tri_count(col))
