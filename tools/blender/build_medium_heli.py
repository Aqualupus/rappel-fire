# Medium twin helicopter in the style of a Bell 412 (rap machine), red and
# white. Run in Blender with ROOT set to the rappel-fire folder:
#   ROOT = r"D:\Claude training\rappel-fire"; exec(open(ROOT + r"\tools\blender\build_medium_heli.py").read())
# Exports assets/aircraft/medium_heli.glb. Nodes the game drives:
#   MainRotor (spins about its local up), TailRotor (spins about its local X),
#   DoorL / DoorR (rope anchors), Hook (cargo hook).
import math
from mathutils import Vector

g = globals()
exec(open(ROOT + r"\tools\blender\aircraft_lib.py").read(), g)

col = fresh_collection("MediumHeli")
RED = mat("heli_red", srgb(178, 28, 22), 0.15, 0.38)
WHITE = mat("heli_white", srgb(232, 232, 226), 0.05, 0.42)
GLASS = mat("heli_glass", srgb(28, 40, 52), 0.5, 0.06)
DARK = mat("heli_dark", srgb(34, 34, 36), 0.4, 0.55)
METAL = mat("heli_metal", srgb(120, 122, 125), 0.8, 0.35)
BEACON = mat("heli_beacon", srgb(255, 30, 20), 0.0, 0.4, emit=(1.0, 0.05, 0.02))


# ---- fuselage: nose at +Y, cabin floor at z -0.9, tail boom to y -8.5
KEYS = [
    # y     cz     w     ht    hb    ex
    # blunt, rounded nose: the belly line runs nearly flat to the front and
    # the top slopes down to it (an earlier low, pointed tip looked hooked)
    (4.48, -0.30, 0.40, 0.24, 0.30, 2.0),
    (4.38, -0.28, 1.30, 0.50, 0.58, 2.2),
    (4.08, -0.22, 1.95, 0.72, 0.70, 2.4),
    (3.60, -0.12, 2.25, 0.92, 0.80, 2.6),
    (3.10, -0.02, 2.35, 1.12, 0.88, 2.7),
    (2.50,  0.08, 2.45, 1.22, 0.98, 3.0),
    (1.20,  0.10, 2.50, 1.20, 1.00, 3.2),
    (-1.20, 0.10, 2.50, 1.20, 1.00, 3.2),
    (-2.30, 0.18, 2.40, 1.13, 0.88, 3.0),
    (-3.20, 0.40, 1.85, 0.95, 0.55, 2.6),
    (-4.10, 0.58, 1.00, 0.52, 0.36, 2.2),
    (-5.00, 0.65, 0.70, 0.37, 0.32, 2.0),
    (-8.10, 0.76, 0.42, 0.22, 0.20, 2.0),
    (-8.55, 0.80, 0.30, 0.16, 0.16, 2.0),
]
SECS = catmull(KEYS, 0.22)
NR = 32
body = new_obj("Fuselage", loft(SECS, n=NR), col, [RED, WHITE, GLASS], subsurf=1)


def body_rule(y, a):
    if y is None:
        return 1
    # windscreen: upper front between the nose cone and the roof
    if 2.40 < y < 3.85 and 25 < a < 155:
        return 2
    # side windows (just above the flank line): cockpit door, sliding cabin door
    if a < 36 or 144 < a < 180:
        if 1.35 < y < 2.30 or -1.30 < y < 0.75:
            return 2
    return 1


paint_loft(body, SECS, NR, body_rule)

# Contractor-style scheme: white cabin, then red from a line slanting back
# from the roof behind the cabin door down to the belly (red aft body, boom
# and fin), with a thin red pinstripe just ahead of it. The mesh is cut along
# those slanted planes first so the colour edges are straight, not stepped.
SLANT = 0.64          # metres further back per metre lower
bm = bmesh.new()
bm.from_mesh(body.data)
for off in (0.0, 0.22, 0.36):
    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:],
                           plane_co=(0, -1.9 + off, 0.1), plane_no=(0, 1, -SLANT))
for f in bm.faces:
    if f.material_index == 2:
        continue
    c = f.calc_center_median()
    d = c.y + 1.9 - SLANT * (c.z - 0.1)
    f.material_index = 0 if (d < 0.0 or 0.22 < d < 0.36) else 1
bm.to_mesh(body.data)
bm.free()

# engine and transmission fairing on the roof
fair = new_obj("EngineFairing", loft(catmull([
    (1.90, 1.22, 0.50, 0.05, 0.05, 2.0),
    (1.40, 1.26, 1.35, 0.33, 0.10, 2.4),
    (0.50, 1.30, 1.50, 0.50, 0.10, 2.8),
    (-1.50, 1.30, 1.56, 0.55, 0.10, 2.8),
    (-2.80, 1.24, 1.30, 0.44, 0.10, 2.6),
    (-3.60, 1.05, 0.80, 0.28, 0.10, 2.3),
    (-4.05, 0.92, 0.35, 0.12, 0.08, 2.0),
], 0.3), n=20), col, [WHITE, DARK], subsurf=1)
# intake grilles on the sides of the fairing
paint(fair, lambda c, n: 1 if (abs(n.x) > 0.7 and 0.4 < c.y < 1.3 and c.z > 1.35) else 0)

for s in (-1, 1):
    tube([(0.42 * s, -2.45, 1.70), (0.50 * s, -2.85, 1.86), (0.62 * s, -3.15, 1.92)],
         0.12, 10, col, "Exhaust%s" % ("R" if s > 0 else "L"), [DARK])

# mast and anti-collision beacon
tube([(0, -0.3, 1.75), (0, -0.3, 2.12)], 0.14, 10, col, "Mast", [METAL])
tube([(0, -3.3, 1.42), (0, -3.3, 1.55)], 0.07, 8, col, "Beacon", [BEACON])

# ---- main rotor, 4 blades, 14 m across, turning anticlockwise from above
rot = empty("MainRotor", col, (0, -0.3, 2.18))
hub_bm = bmesh.new()
bmesh.ops.create_cone(hub_bm, cap_ends=True, segments=12, radius1=0.42, radius2=0.30, depth=0.26)
hub = new_obj("Hub", hub_bm, col, [METAL], parent=rot)
blade_bm = airfoil(None, None, [
    (Vector((0.35, 0, 0)), 0.30, 0.10, 0.0),
    (Vector((1.0, 0, 0)), 0.46, 0.08, 0.10),
    (Vector((6.75, 0, 0)), 0.46, 0.06, 0.0),
    (Vector((7.0, -0.05, 0)), 0.36, 0.05, 0.0),
], n=10)
blades = []
geom = list(blade_bm.verts) + list(blade_bm.edges) + list(blade_bm.faces)
for k in range(1, 4):
    dup = bmesh.ops.duplicate(blade_bm, geom=geom)
    vs = [e for e in dup["geom"] if isinstance(e, bmesh.types.BMVert)]
    bmesh.ops.rotate(blade_bm, verts=vs, cent=(0, 0, 0),
                     matrix=Matrix.Rotation(k * math.pi / 2, 3, "Z"))
blades = new_obj("Blades", blade_bm, col, [DARK], parent=rot)
blades.data.polygons.foreach_set("use_smooth", [True] * len(blades.data.polygons))

# ---- tail: fin, stabiliser, tail rotor on the left of the fin
fin = new_obj("Fin", slab([(-7.35, 0.92), (-8.25, 2.55), (-8.92, 2.62), (-8.78, 0.92),
                            (-8.62, 0.36), (-7.95, 0.58)], 0.20), col, [RED, WHITE],
              smooth=False)
stab = new_obj("Stabiliser", slab([(-1.55, -5.15), (1.55, -5.15), (1.55, -5.75),
                                    (-1.55, -5.75)], 0.09, axis="z", offset=0.70),
               col, [WHITE], smooth=False)
tube([(-0.22, -8.42, 2.02), (-0.42, -8.42, 2.02)], 0.12, 10, col, "TailGearbox", [METAL])
trot = empty("TailRotor", col, (-0.48, -8.42, 2.02))
tr_bm = airfoil(None, None, [
    (Vector((-1.30, 0, 0)), 0.20, 0.04, 0.0),
    (Vector((1.30, 0, 0)), 0.20, 0.04, 0.0),
], n=8)
# built with span along X and thickness along Z; swap them so the blades sweep
# a disc in the YZ plane, then fix the normals the mirror flipped
for v in tr_bm.verts:
    v.co = Vector((v.co.z, v.co.y, v.co.x))
bmesh.ops.recalc_face_normals(tr_bm, faces=tr_bm.faces)
new_obj("TailBlades", tr_bm, col, [DARK], parent=trot)
tube([(0, -8.05, 0.55), (0, -8.35, 0.05), (0, -8.55, 0.0)], 0.04, 6, col, "TailSkid", [DARK])

# ---- skids and cross tubes
for s in (-1, 1):
    tag = "R" if s > 0 else "L"
    tube([(1.35 * s, 2.70, -1.70), (1.35 * s, 2.50, -1.90), (1.35 * s, 2.15, -2.00),
          (1.35 * s, -1.95, -2.00), (1.35 * s, -2.10, -1.96)], 0.075, 8, col, "Skid" + tag, [DARK])
    for y in (1.30, -1.15):
        tube([(1.35 * s, y, -1.98), (1.30 * s, y, -1.60), (1.10 * s, y, -1.15),
              (0.80 * s, y, -0.96), (0.0, y, -0.90)], 0.06, 8, col, "Cross%s%d" % (tag, int(y > 0)), [DARK])
    # step under the doors
    new_obj("Step" + tag, slab([(0.6, -1.45), (-1.2, -1.45), (-1.2, -1.53), (0.6, -1.53)], 0.28,
                               offset=1.30 * s), col, [DARK], smooth=False)

# anchors the game hangs ropes and the longline from (Godot: x, y=z, z=-y)
empty("DoorL", col, (-1.32, -0.55, -0.55))
empty("DoorR", col, (1.32, -0.55, -0.55))
empty("Hook", col, (0, -0.3, -1.20))

apply_all(col)
result = {"tris": tri_count(col), "objects": len(col.all_objects)}
