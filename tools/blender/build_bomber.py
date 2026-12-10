# Single-engine air tanker in the style of an Air Tractor AT-802 (low wing,
# turboprop, tailwheel), red and white. Run in Blender with ROOT set:
#   ROOT = r"D:\Claude training\rappel-fire"; exec(open(ROOT + r"\tools\blender\build_bomber.py").read())
# Exports assets/aircraft/bomber.glb. Nodes: Prop (spins about local Z in
# Godot = the flight axis), Gate (retardant release point under the belly).
# Origin is at the wing root; wheels sit on the ground at Blender z -2.05
# (main) and the tail rests ~11 degrees nose-up.
import math
from mathutils import Vector

g = globals()
exec(open(ROOT + r"\tools\blender\aircraft_lib.py").read(), g)

col = fresh_collection("Bomber")
RED = mat("heli_red", srgb(178, 28, 22), 0.15, 0.38)
WHITE = mat("heli_white", srgb(232, 232, 226), 0.05, 0.42)
GLASS = mat("heli_glass", srgb(28, 40, 52), 0.5, 0.06)
DARK = mat("heli_dark", srgb(34, 34, 36), 0.4, 0.55)
METAL = mat("heli_metal", srgb(120, 122, 125), 0.8, 0.35)

KEYS = [
    # y     cz     w     ht    hb    ex
    (4.62, 0.25, 0.10, 0.05, 0.05, 2.0),   # spinner tip
    (4.40, 0.25, 0.50, 0.25, 0.25, 2.0),
    (4.22, 0.25, 0.92, 0.48, 0.50, 2.2),   # cowl lip
    (3.00, 0.25, 1.06, 0.58, 0.60, 2.3),
    (1.60, 0.32, 1.22, 0.74, 0.74, 2.6),   # hopper
    (0.30, 0.38, 1.26, 0.78, 0.74, 2.8),
    (-0.90, 0.44, 1.16, 0.72, 0.64, 2.7),  # cockpit
    (-2.00, 0.48, 0.92, 0.56, 0.46, 2.4),
    (-4.00, 0.56, 0.56, 0.34, 0.30, 2.2),
    (-6.20, 0.74, 0.26, 0.20, 0.15, 2.0),
    (-6.65, 0.80, 0.10, 0.08, 0.06, 2.0),
]
SECS = catmull(KEYS, 0.22)
NR = 28
body = new_obj("Fuselage", loft(SECS, n=NR), col, [RED, WHITE, DARK, METAL], subsurf=1)


def body_rule(y, a):
    if y is None:
        return 0
    if y > 4.25:
        return 3                         # spinner
    if 4.05 < y <= 4.25:
        return 2                         # intake ring
    if 200 < a < 340 and y > -5.0:
        return 1                         # white belly
    if 3.2 < y < 3.6 and 120 < a < 240:
        return 2                         # exhaust panel, left
    if 3.2 < y < 3.6 and (a < 60 or a > 300):
        return 2                         # exhaust panel, right
    return 0


paint_loft(body, SECS, NR, body_rule)

# cockpit canopy and turtle deck behind it
CAN = catmull([
    (0.35, 1.08, 0.30, 0.05, 0.05, 2.0),
    (-0.05, 1.10, 0.92, 0.42, 0.06, 2.2),
    (-0.95, 1.12, 1.00, 0.55, 0.06, 2.5),
    (-1.90, 1.06, 0.78, 0.40, 0.06, 2.3),
    (-3.30, 0.88, 0.26, 0.08, 0.05, 2.0),
], 0.2)
can = new_obj("Canopy", loft(CAN, n=20), col, [GLASS, RED], subsurf=1)
paint_loft(can, CAN, 20, lambda y, a: 1 if (y is None or y < -1.85) else 0)

# exhaust stacks either side of the cowl
for s in (-1, 1):
    tube([(0.50 * s, 3.45, 0.10), (0.68 * s, 3.25, 0.12), (0.78 * s, 2.95, 0.16)], 0.10, 10,
         col, "Exhaust%s" % ("R" if s > 0 else "L"), [DARK])

# ---- wings: 18 m span, low wing with dihedral, white with red tips
for s in (-1, 1):
    tag = "R" if s > 0 else "L"
    wbm = airfoil(None, None, [
        (Vector((0.40 * s, 0.10, -0.18)), 2.45, 0.34, 0.0),
        (Vector((4.50 * s, 0.05, 0.12)), 2.10, 0.26, 0.0),
        (Vector((8.60 * s, -0.05, 0.42)), 1.60, 0.17, 0.0),
        (Vector((9.00 * s, -0.08, 0.45)), 1.40, 0.10, 0.0),
    ], n=12)
    w = new_obj("Wing" + tag, wbm, col, [WHITE, RED])
    paint(w, lambda c, n: 1 if abs(c.x) > 7.6 else 0)
    # flap/aileron hinge line darkening along the trailing edge
    tube([(0.7 * s, -1.08, -0.16), (8.5 * s, -0.86, 0.40)], 0.025, 6, col, "Hinge" + tag, [DARK])

# ---- tail: fin with rudder, tailplane
fin = new_obj("Fin", slab([(-4.95, 0.95), (-5.85, 2.30), (-6.15, 2.48), (-6.62, 2.50),
                           (-6.80, 0.90), (-6.55, 0.60)], 0.16), col, [RED, WHITE], smooth=False)
paint(fin, lambda c, n: 1 if c.z > 2.15 else 0)
for s in (-1, 1):
    tag = "R" if s > 0 else "L"
    tbm = airfoil(None, None, [
        (Vector((0.10 * s, -5.95, 0.86)), 1.25, 0.14, 0.0),
        (Vector((2.65 * s, -6.10, 0.92)), 0.85, 0.08, 0.0),
    ], n=10)
    new_obj("Tailplane" + tag, tbm, col, [WHITE])
    # bracing strut under the tailplane
    tube([(0.12 * s, -5.85, 0.48), (1.55 * s, -6.00, 0.86)], 0.025, 6, col, "TailStrut" + tag, [DARK])

# ---- undercarriage: spring legs to big main wheels, steerable tailwheel
for s in (-1, 1):
    tag = "R" if s > 0 else "L"
    tube([(0.55 * s, 0.55, -0.40), (1.25 * s, 0.95, -1.10), (1.75 * s, 1.15, -1.55)], 0.07, 8,
         col, "Leg" + tag, [DARK])
    wheel("Wheel" + tag, col, (1.95 * s, 1.15, -1.60), 0.45, 0.26, [DARK])
    wheel("Hubcap" + tag, col, (2.09 * s, 1.15, -1.60), 0.20, 0.03, [METAL])
tube([(0, -5.55, 0.40), (0, -5.80, -0.10), (0, -5.95, -0.38)], 0.05, 8, col, "TailLeg", [DARK])
wheel("TailWheel", col, (0, -5.95, -0.43), 0.17, 0.10, [DARK])

# dispersal gate fairing under the hopper
new_obj("GateFairing", loft(catmull([
    (2.20, -0.32, 0.30, 0.05, 0.05, 2.0),
    (1.90, -0.34, 0.72, 0.06, 0.12, 2.6),
    (0.40, -0.34, 0.76, 0.06, 0.13, 2.8),
    (0.05, -0.32, 0.30, 0.05, 0.05, 2.0),
], 0.25), n=16), col, [METAL], subsurf=1)

# ---- 5-blade propeller, 2.9 m across
prop = empty("Prop", col, (0, 4.48, 0.25))
pbm = airfoil(None, None, [
    (Vector((0.18, 0, 0)), 0.22, 0.09, math.radians(55)),
    (Vector((0.80, 0, 0)), 0.28, 0.05, math.radians(65)),
    (Vector((1.42, 0, 0)), 0.18, 0.03, math.radians(78)),
], n=8)
# blades were built in the XY plane; stand them up into the XZ disc
bmesh.ops.rotate(pbm, verts=pbm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2, 3, "X"))
geom = list(pbm.verts) + list(pbm.edges) + list(pbm.faces)
for k in range(1, 5):
    dup = bmesh.ops.duplicate(pbm, geom=geom)
    vs = [e for e in dup["geom"] if isinstance(e, bmesh.types.BMVert)]
    bmesh.ops.rotate(pbm, verts=vs, cent=(0, 0, 0), matrix=Matrix.Rotation(k * 2 * math.pi / 5, 3, "Y"))
new_obj("PropBlades", pbm, col, [DARK], parent=prop)

empty("Gate", col, (0, 1.15, -0.50))

apply_all(col)
result = {"tris": tri_count(col), "objects": len(col.all_objects)}
