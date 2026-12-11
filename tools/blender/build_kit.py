# Crew kit: rakehoe, pulaski, drip torch, chainsaw, rappel harness with descender.
# Run after build_crew.py (same globals) and before anim_crew.py:
#   exec(open(ROOT + r"\tools\blender\build_kit.py").read())
# Hand tools are built in a grip frame at the right glove, then bone-parented to
# hand.R; the game shows only the one each member is using. Grip frame axes
# are the hand bone's: X across the knuckles (the handle runs along it),
# Y towards the fingertips, Z out of the back of the hand towards the thumb.
# Harness parts ride the hips and thighs. The rope itself is drawn by the game.
import math
from mathutils import Matrix, Vector

STEEL = mat("kit_steel", srgb(70, 72, 76), 0.8, 0.45)
WOOD = mat("kit_wood", srgb(150, 108, 66), 0.0, 0.7)
TORCH_RED = mat("kit_torch_red", srgb(178, 34, 26), 0.2, 0.45)
ALU = mat("kit_alu", srgb(180, 184, 188), 0.9, 0.3)
WICK = mat("kit_wick", srgb(40, 30, 24), 0.0, 1.0)
SAW_BODY = mat("kit_saw_body", srgb(232, 118, 26), 0.0, 0.5)
SAW_DARK = mat("kit_saw_dark", srgb(36, 36, 38), 0.1, 0.6)
HARNESS = mat("kit_harness", srgb(160, 28, 30), 0.0, 0.8)
ROPE = mat("kit_rope", srgb(214, 206, 180), 0.0, 0.9)


def grip_frame(bname, along=0.55):
    b = rig.data.bones[bname]
    return rig.matrix_world @ b.matrix_local @ Matrix.Translation((0, b.length * along, 0))


def faces_of(bm, verts, mi):
    vs = set(verts)
    for f in bm.faces:
        if all(v in vs for v in f.verts):
            f.material_index = mi


def kbox(bm, c, size, mi, rot=Matrix.Identity(3)):
    r = bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation(c) @ rot.to_4x4() @ Matrix.Diagonal((*size, 1.0)))
    faces_of(bm, r["verts"], mi)


def kcyl(bm, a, b, r, mi, n=12, r2=None):
    a, b = Vector(a), Vector(b)
    d = b - a
    rot = Vector((0, 0, 1)).rotation_difference(d.normalized()).to_matrix().to_4x4()
    res = bmesh.ops.create_cone(bm, cap_ends=True, segments=n, radius1=r, radius2=r if r2 is None else r2,
                                depth=d.length, matrix=Matrix.Translation((a + b) / 2) @ rot)
    faces_of(bm, res["verts"], mi)


def kpipe(bm, pts, r, mi, n=8):
    """Tube through points: a cylinder per segment with a ball at each joint."""
    for p, q in zip(pts, pts[1:]):
        kcyl(bm, p, q, r, mi, n)
    for p in pts[1:-1]:
        res = bmesh.ops.create_uvsphere(bm, u_segments=n, v_segments=max(4, n // 2), radius=r, matrix=Matrix.Translation(p))
        faces_of(bm, res["verts"], mi)


def kring(bm, c, rx, ry, r, mi, rot=Matrix.Identity(3), n=24, m=6):
    """A torus (elliptical) in the local XY plane."""
    rows = []
    for i in range(n):
        a = 2 * math.pi * i / n
        ctr = Vector((rx * math.cos(a), ry * math.sin(a), 0))
        out = Vector((math.cos(a) * ry, math.sin(a) * rx, 0)).normalized()
        row = []
        for j in range(m):
            b = 2 * math.pi * j / m
            p = ctr + out * (r * math.cos(b)) + Vector((0, 0, r * math.sin(b)))
            row.append(bm.verts.new(Vector(c) + rot @ p))
        rows.append(row)
    for i in range(n):
        for j in range(m):
            f = bm.faces.new((rows[i][j], rows[(i + 1) % n][j], rows[(i + 1) % n][(j + 1) % m], rows[i][(j + 1) % m]))
            f.material_index = mi


def finish(name, bm, mats, frame, bone_name, smooth=True):
    bm.transform(frame)
    ob = add_part(name, bm, mats, smooth=smooth)
    for p in ob.data.polygons:
        p.use_smooth = smooth
    to_bone(ob, bone_name)
    return ob


GRIP = grip_frame("hand.R")
GRIP_L = grip_frame("hand.L")
# Long-handled tools are held at the butt by the left hand (bone-parented to
# hand.L); the right hand slides along the handle (IK, baked in anim_crew.py).
# SLIDE gives each tool's handle in its grip frame: x of the butt and the head end.
SLIDE = {}

# ---------------------------------------------------------------- rakehoe
# Ash handle ~1.2 m, left hand just above the butt, steel plate head: hoe edge
# on one side, six rake tines on the other.
bm = bmesh.new()
H0 = 0.76    # head offset from the left hand
kcyl(bm, (-0.12, 0, 0), (H0 + 0.30, 0, 0), 0.016, 1, n=10)
kcyl(bm, (H0 + 0.28, 0, 0), (H0 + 0.36, 0, 0), 0.022, 0, n=10)          # ferrule
kbox(bm, (H0 + 0.37, 0, 0.0), (0.008, 0.25, 0.11), 0)                  # plate
kbox(bm, (H0 + 0.37, 0, 0.058), (0.012, 0.25, 0.008), 0)               # hoe edge bead
for k in range(6):
    kbox(bm, (H0 + 0.37, -0.105 + 0.042 * k, -0.08), (0.009, 0.012, 0.055), 0)
kbox(bm, (H0 + 0.355, 0, 0), (0.03, 0.06, 0.05), 0)                     # socket
rakehoe = finish("Kit_Rakehoe", bm, [STEEL, WOOD], GRIP_L, "hand.L")
SLIDE["Kit_Rakehoe"] = (-0.12, H0 + 0.30)

# ---------------------------------------------------------------- pulaski
# ~0.9 m hickory handle; head with an axe bit (edge along the handle) on one
# side and an adze (edge across it) on the other.
bm = bmesh.new()
kcyl(bm, (-0.10, 0, 0), (0.86, 0, 0), 0.017, 1, n=10)
kbox(bm, (0.84, 0, 0), (0.065, 0.048, 0.075), 0)                        # eye
kbox(bm, (0.84, 0, 0.085), (0.055, 0.030, 0.10), 0)                     # axe cheek
kbox(bm, (0.84, 0, 0.145), (0.090, 0.010, 0.035), 0)                    # axe bit
kbox(bm, (0.84, 0, -0.075), (0.050, 0.050, 0.08), 0)                    # adze neck
kbox(bm, (0.84, 0, -0.125), (0.022, 0.080, 0.035), 0)                   # adze blade
pulaski = finish("Kit_Pulaski", bm, [STEEL, WOOD], GRIP_L, "hand.L")
SLIDE["Kit_Pulaski"] = (-0.10, 0.80)

# ---------------------------------------------------------------- drip torch
# Aluminium-and-red fuel canister hanging below the hand, carry handle in the
# fist, and a spout with an anti-flashback loop ending at the wick.
bm = bmesh.new()
kcyl(bm, (0, 0.05, 0), (0, 0.33, 0), 0.075, 0, n=20)                   # canister
kcyl(bm, (0, 0.045, 0), (0, 0.055, 0), 0.078, 1, n=20)                 # top rim
kcyl(bm, (0, 0.325, 0), (0, 0.335, 0), 0.078, 1, n=20)                 # bottom rim
kcyl(bm, (-0.06, 0, 0), (0.06, 0, 0), 0.014, 1, n=8)                   # carry handle
kcyl(bm, (-0.055, 0, 0), (-0.055, 0.05, 0), 0.008, 1, n=6)
kcyl(bm, (0.055, 0, 0), (0.055, 0.05, 0), 0.008, 1, n=6)
spout = [Vector((0, 0.06, 0.05)), Vector((0, 0.02, 0.12)), Vector((0, 0.03, 0.22)), Vector((0, 0.07, 0.27)),
         Vector((0, 0.11, 0.24)), Vector((0, 0.10, 0.19)), Vector((0, 0.06, 0.20)), Vector((0, 0.06, 0.30)),
         Vector((0, 0.14, 0.45))]
kpipe(bm, spout, 0.009, 1, n=8)
kcyl(bm, (0, 0.14, 0.45), (0, 0.17, 0.48), 0.014, 2, n=8)              # wick
torch = finish("Kit_DripTorch", bm, [TORCH_RED, ALU, WICK], GRIP, "hand.R")

# ---------------------------------------------------------------- chainsaw
# Right hand on the rear handle; motor housing below and ahead of it, a 50 cm
# bar out the front, and the wrap-round front handle for the left hand.
bm = bmesh.new()
kbox(bm, (0.17, 0.085, 0), (0.30, 0.17, 0.14), 0)                       # housing
kbox(bm, (0.17, 0.17, 0), (0.30, 0.03, 0.12), 1)                        # base
kbox(bm, (0.10, 0.085, 0.072), (0.12, 0.10, 0.008), 1)                  # side cover vents
kcyl(bm, (-0.12, 0, 0), (0.05, 0, 0), 0.016, 1, n=8)                    # rear handle
kcyl(bm, (-0.12, 0, 0), (-0.12, 0.12, 0), 0.016, 1, n=8)
kcyl(bm, (-0.12, 0.12, 0), (0.03, 0.15, 0), 0.016, 1, n=8)
kbox(bm, (0.70, 0.13, 0), (0.56, 0.075, 0.007), 2)                      # bar
kbox(bm, (0.70, 0.13, 0), (0.575, 0.088, 0.005), 1)                     # chain
kpipe(bm, [Vector((0.24, 0.17, -0.09)), Vector((0.26, -0.02, -0.09)), Vector((0.28, -0.04, 0.0)),
           Vector((0.26, -0.02, 0.09)), Vector((0.24, 0.10, 0.09))], 0.013, 1, n=8)   # front handle
kbox(bm, (0.33, 0.02, 0), (0.012, 0.10, 0.13), 1)                       # chain brake guard
saw = finish("Kit_Chainsaw", bm, [SAW_BODY, SAW_DARK, STEEL], GRIP, "hand.R")

# ---------------------------------------------------------------- rappel harness
# Waist belt below the shirt belt, leg loops on each thigh, a front bridge, a
# screwgate karabiner and a figure-8 descender with a short brake tail of rope.
hz = 0.925
bm = bmesh.new()
kring(bm, (0, -0.004, hz), 0.172, 0.128, 0.012, 0, m=4)
kbox(bm, (0, 0.13, hz - 0.01), (0.07, 0.014, 0.05), 0)                 # front buckle pad
kpipe(bm, [Vector((0.0, 0.136, hz - 0.03)), Vector((0.0, 0.14, hz - 0.08))], 0.009, 0, n=6)   # belay loop
kring(bm, (0, 0.152, hz - 0.11), 0.024, 0.04, 0.005, 1, rot=Matrix.Rotation(math.pi / 2, 3, "Y"), n=16, m=6)   # karabiner
kring(bm, (0, 0.165, hz - 0.19), 0.022, 0.03, 0.007, 1, rot=Matrix.Rotation(math.pi / 2, 3, "Y"), n=16, m=6)   # 8: big ring
kring(bm, (0, 0.165, hz - 0.135), 0.011, 0.012, 0.006, 1, rot=Matrix.Rotation(math.pi / 2, 3, "Y"), n=12, m=6)  # 8: small ring
kpipe(bm, [Vector((0.0, 0.17, hz - 0.21)), Vector((0.06, 0.15, hz - 0.30)), Vector((0.16, 0.06, hz - 0.36)),
           Vector((0.20, -0.06, hz - 0.42))], 0.0055, 2, n=6)         # brake tail to the right hip
harness = finish("Kit_Harness", bm, [HARNESS, ALU, ROPE], Matrix.Identity(4), "hips")

for s, x in (("L", -1.0), ("R", 1.0)):
    c = J["hip." + s].lerp(J["knee." + s], 0.28)
    bm = bmesh.new()
    kring(bm, c, 0.092, 0.095, 0.011, 0, rot=Matrix.Rotation(math.radians(12), 3, "X"), m=4)
    kpipe(bm, [c + Vector((0, 0.095, 0.02)), Vector((0.03 * x, 0.135, hz - 0.035))], 0.009, 0, n=6)
    finish("Kit_LegLoop." + s, bm, [HARNESS], Matrix.Identity(4), "thigh." + s)

print("kit tris:", sum(len(o.data.polygons) for o in col.objects if o.name.startswith("Kit_")))
