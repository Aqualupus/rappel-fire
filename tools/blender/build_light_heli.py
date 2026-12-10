# Light single-engine helicopter in the style of an AS350 "Squirrel"
# (Helitack 331), red and white. Run in Blender with ROOT set:
#   ROOT = r"D:\Claude training\rappel-fire"; exec(open(ROOT + r"\tools\blender\build_light_heli.py").read())
# Exports assets/aircraft/light_heli.glb. Nodes the game drives:
#   MainRotor (3 blades, turns CLOCKWISE seen from above, unlike the Bell),
#   TailRotor (spins about local X), Hook (longline attachment).
import math
from mathutils import Vector

g = globals()
exec(open(ROOT + r"\tools\blender\aircraft_lib.py").read(), g)

col = fresh_collection("LightHeli")
RED = mat("heli_red", srgb(178, 28, 22), 0.15, 0.38)
WHITE = mat("heli_white", srgb(232, 232, 226), 0.05, 0.42)
GLASS = mat("heli_glass", srgb(28, 40, 52), 0.5, 0.06)
DARK = mat("heli_dark", srgb(34, 34, 36), 0.4, 0.55)
METAL = mat("heli_metal", srgb(120, 122, 125), 0.8, 0.35)
BEACON = mat("heli_beacon", srgb(255, 30, 20), 0.0, 0.4, emit=(1.0, 0.05, 0.02))

KEYS = [
    # y     cz     w     ht    hb    ex
    (3.35, -0.22, 0.30, 0.14, 0.14, 2.0),
    (3.20, -0.18, 1.00, 0.50, 0.42, 2.0),
    (2.80, -0.05, 1.55, 0.86, 0.56, 2.1),
    (2.10,  0.08, 1.80, 1.00, 0.68, 2.2),
    (1.00,  0.12, 1.86, 1.02, 0.72, 2.5),
    (-0.30, 0.12, 1.86, 1.00, 0.72, 2.6),
    (-1.20, 0.20, 1.62, 0.92, 0.60, 2.5),
    (-2.20, 0.38, 1.22, 0.74, 0.42, 2.4),
    (-2.90, 0.48, 0.62, 0.40, 0.28, 2.1),
    (-3.50, 0.50, 0.42, 0.25, 0.22, 2.0),
    (-7.20, 0.60, 0.28, 0.15, 0.14, 2.0),
    (-7.60, 0.62, 0.20, 0.10, 0.10, 2.0),
]
SECS = catmull(KEYS, 0.2)
NR = 32
body = new_obj("Fuselage", loft(SECS, n=NR), col, [RED, WHITE, GLASS], subsurf=1)


def body_rule(y, a):
    if y is None:
        return 0
    # the big bubble canopy wraps from below the flanks over the top, with a
    # painted roof strip over the cabin and a painted nose cap
    if 1.20 < y < 3.10 and (a < 70 or a > 110 or y > 2.2) and (a < 200 or a > 340):
        return 2
    # cabin door windows
    if -0.55 < y < 1.10 and (a < 45 or 135 < a < 180):
        return 2
    if y > -2.4 and 215 < a < 325:
        return 1
    if -6.4 < y < -6.0:
        return 1
    return 0


paint_loft(body, SECS, NR, body_rule)

new_obj("Cowling", loft(catmull([
    (0.95, 1.00, 0.40, 0.05, 0.05, 2.0),
    (0.50, 1.05, 1.10, 0.28, 0.10, 2.4),
    (-0.80, 1.08, 1.25, 0.40, 0.10, 2.7),
    (-2.00, 1.00, 1.00, 0.32, 0.10, 2.5),
    (-2.85, 0.84, 0.45, 0.14, 0.08, 2.0),
], 0.3), n=20), col, [WHITE], subsurf=1)
tube([(0.40, -2.30, 1.05), (0.58, -2.75, 1.08), (0.70, -3.05, 1.10)], 0.13, 10, col, "Exhaust", [DARK])
tube([(0, -0.35, 1.40), (0, -0.35, 1.62)], 0.11, 10, col, "Mast", [METAL])
tube([(0, -2.55, 1.18), (0, -2.55, 1.30)], 0.06, 8, col, "Beacon", [BEACON])

# ---- main rotor: 3 blades, 10.7 m across, clockwise from above
rot = empty("MainRotor", col, (0, -0.35, 1.68))
hub_bm = bmesh.new()
bmesh.ops.create_cone(hub_bm, cap_ends=True, segments=12, radius1=0.30, radius2=0.22, depth=0.22)
new_obj("Hub", hub_bm, col, [METAL], parent=rot)
blade_bm = airfoil(None, None, [
    (Vector((0.25, 0, 0)), 0.22, 0.08, 0.0),
    (Vector((0.8, 0, 0)), 0.35, 0.06, 0.08),
    (Vector((5.15, 0, 0)), 0.35, 0.045, 0.0),
    (Vector((5.35, -0.04, 0)), 0.28, 0.04, 0.0),
], n=10)
geom = list(blade_bm.verts) + list(blade_bm.edges) + list(blade_bm.faces)
for k in range(1, 3):
    dup = bmesh.ops.duplicate(blade_bm, geom=geom)
    vs = [e for e in dup["geom"] if isinstance(e, bmesh.types.BMVert)]
    bmesh.ops.rotate(blade_bm, verts=vs, cent=(0, 0, 0),
                     matrix=Matrix.Rotation(k * 2 * math.pi / 3, 3, "Z"))
mirror_y(blade_bm)   # leading edge to -Y: clockwise rotation
new_obj("Blades", blade_bm, col, [DARK], parent=rot)

# ---- tail: stabiliser with end fins, upper and ventral fin, rotor on the left
new_obj("Stabiliser", slab([(-1.05, -5.75), (1.05, -5.75), (1.05, -6.25), (-1.05, -6.25)],
                           0.08, axis="z", offset=0.62), col, [WHITE], smooth=False)
for s in (-1, 1):
    new_obj("EndFin%s" % ("R" if s > 0 else "L"),
            slab([(-5.80, 0.40), (-5.95, 0.95), (-6.30, 0.95), (-6.25, 0.40)], 0.05,
                 offset=1.05 * s), col, [RED], smooth=False)
fin = new_obj("Fin", slab([(-6.70, 0.70), (-7.35, 1.85), (-7.75, 1.90), (-7.65, 0.70),
                           (-7.70, 0.10), (-7.35, 0.05), (-7.00, 0.48)], 0.16), col,
              [RED, WHITE], smooth=False)
paint(fin, lambda c, n: 1 if c.z > 1.6 else 0)
tube([(-0.12, -7.45, 1.15), (-0.30, -7.45, 1.15)], 0.09, 10, col, "TailGearbox", [METAL])
trot = empty("TailRotor", col, (-0.34, -7.45, 1.15))
tr_bm = airfoil(None, None, [
    (Vector((-0.93, 0, 0)), 0.16, 0.035, 0.0),
    (Vector((0.93, 0, 0)), 0.16, 0.035, 0.0),
], n=8)
for v in tr_bm.verts:
    v.co = Vector((v.co.z, v.co.y, v.co.x))
bmesh.ops.recalc_face_normals(tr_bm, faces=tr_bm.faces)
new_obj("TailBlades", tr_bm, col, [DARK], parent=trot)

# ---- skids
for s in (-1, 1):
    tag = "R" if s > 0 else "L"
    # low skids: the Squirrel sits close to the ground
    tube([(1.05 * s, 2.00, -1.20), (1.05 * s, 1.82, -1.36), (1.05 * s, 1.50, -1.40),
          (1.05 * s, -1.35, -1.40), (1.05 * s, -1.50, -1.36)], 0.06, 8, col, "Skid" + tag, [DARK])
    for y in (0.95, -0.85):
        tube([(1.05 * s, y, -1.38), (1.00 * s, y, -1.10), (0.80 * s, y, -0.80),
              (0.55 * s, y, -0.65), (0.0, y, -0.60)], 0.05, 8, col, "Cross%s%d" % (tag, int(y > 0)), [DARK])

empty("Hook", col, (0, -0.35, -0.80))

apply_all(col)
result = {"tris": tri_count(col), "objects": len(col.all_objects)}
