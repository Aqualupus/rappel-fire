# Baked crew animations on the "Rig" from build_crew.py. Run after it, with ROOT set:
#   exec(open(ROOT + r"\tools\blender\anim_crew.py").read())
# Every action is keyed on whole poses (all bones each key) at 24 fps, in place:
# the game moves the node, so no root motion. Loops end on their first pose.
#
# Bone axes (checked by probing the rig): +X flexes any bone forward (thigh
# swings forward, spine leans forward, head nods, elbow bends); the knee bends
# with -X. Z is abduction and Y twist, mirrored between sides, so poses here
# give them for the LEFT side and R gets them negated by side().
import math
from mathutils import Euler, Vector

rig = bpy.data.objects["Rig"]
FPS = 24
bpy.context.scene.render.fps = FPS
for pb in rig.pose.bones:
    pb.rotation_mode = "XYZ"
BONES = [pb.name for pb in rig.pose.bones]
THIGH, SHIN = 0.41, 0.415


def side(pose, s, bone, x=0.0, ab=0.0, tw=0.0):
    sg = 1.0 if s == "L" else -1.0
    pose[bone + "." + s] = (x, tw * sg, ab * sg)


def other(s):
    return "R" if s == "L" else "L"


def stand(arms=True):
    p = {}
    if arms:
        for s in "LR":
            side(p, s, "upper_arm", 0, -32)
            side(p, s, "forearm", 12)
    return p


def crouch(p, a, spread=0.0):
    """Bend both knees by a degrees with the feet still flat; drops the hips."""
    for s in "LR":
        side(p, s, "thigh", a, spread)
        side(p, s, "shin", -2 * a)
        side(p, s, "foot", a)
    p["@hips"] = (0, -(THIGH + SHIN) * (1 - math.cos(math.radians(a))), 0)
    return p


def merge(*ps):
    out = {}
    for p in ps:
        out.update(p)
    return out


def make(name, keys, loop=True):
    """keys: [(frame, pose)]. Pose maps bone -> (x, y, z) degrees; '@bone' is a
    location in the bone's rest frame (hips: y is up)."""
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rig.animation_data_create()
    rig.animation_data.action = act
    for f, pose in keys:
        for b in BONES:
            pb = rig.pose.bones[b]
            r = pose.get(b, (0, 0, 0))
            pb.rotation_euler = Euler([math.radians(v) for v in r], "XYZ")
            pb.location = Vector(pose.get("@" + b, (0, 0, 0)))
            pb.keyframe_insert("rotation_euler", frame=f, group=b)
            if b in ("hips", "root"):
                pb.keyframe_insert("location", frame=f, group=b)
    act.use_frame_range = True
    act.frame_start = keys[0][0]
    act.frame_end = keys[-1][0]
    act.use_cyclic = loop
    return act


def mirror(pose):
    out = {}
    for k, v in pose.items():
        if k.endswith(".L") or k.endswith(".R"):
            out[k[:-1] + other(k[-1])] = (v[0], -v[1], -v[2])
        elif k.startswith("@"):
            out[k] = v
        else:
            out[k] = (v[0], -v[1], -v[2])         # centre bones: twist/lean flip
    return out


def gait(n, contact, passing):
    """A two-step loop from a left-foot contact pose and a right-leg passing pose."""
    q = n // 4
    return [(0, contact), (q, passing), (2 * q, mirror(contact)), (3 * q, mirror(passing)), (n, contact)]


# ---------------------------------------------------------------- idle
idle = []
for k, (br, look) in enumerate(((0, 0), (1.5, 6), (0, 10), (1.5, 0), (0, -8), (1.5, -4), (0, 0))):
    p = stand()
    p["chest"] = (br, 0, 0)
    p["neck"] = (-br * 0.5, look * 0.4, 0)
    p["head"] = (2, look * 0.6, 0)
    side(p, "L", "thigh", 0, 2)
    side(p, "R", "thigh", 0, 3)
    idle.append((k * 24, p))
make("idle", idle)

# ---------------------------------------------------------------- walk (~1.4 m/s)
def walk_poses(arm_swing=1.0, lean=3.0):
    c = {"hips": (0, 5, 0), "spine": (lean, -3, 0), "chest": (0, -4, 0), "@hips": (0, -0.022, 0), "head": (-lean, 3, 0)}
    side(c, "L", "thigh", 24); side(c, "L", "shin", -4); side(c, "L", "foot", 8)
    side(c, "R", "thigh", -14); side(c, "R", "shin", -16); side(c, "R", "foot", -16)
    side(c, "L", "upper_arm", -16 * arm_swing, -32); side(c, "L", "forearm", 10)
    side(c, "R", "upper_arm", 20 * arm_swing, -32); side(c, "R", "forearm", 28)
    m = {"spine": (lean, 0, 0), "@hips": (0, 0.012, 0), "head": (-lean, 0, 0)}
    side(m, "L", "thigh", 0); side(m, "L", "shin", -3); side(m, "L", "foot", 0)
    side(m, "R", "thigh", 20); side(m, "R", "shin", -58); side(m, "R", "foot", 8)
    for s in "LR":
        side(m, s, "upper_arm", 2, -32); side(m, s, "forearm", 16)
    return c, m


make("walk", gait(28, *walk_poses()))

# ---------------------------------------------------------------- run (catching up)
c = {"hips": (0, 8, 0), "spine": (10, -5, 0), "chest": (2, -6, 0), "@hips": (0, -0.035, 0), "head": (-10, 5, 0)}
side(c, "L", "thigh", 38); side(c, "L", "shin", -18); side(c, "L", "foot", 6)
side(c, "R", "thigh", -22); side(c, "R", "shin", -45); side(c, "R", "foot", -25)
side(c, "L", "upper_arm", -35, -30); side(c, "L", "forearm", 75)
side(c, "R", "upper_arm", 40, -30); side(c, "R", "forearm", 85)
m = {"spine": (10, 0, 0), "@hips": (0, 0.03, 0), "head": (-10, 0, 0)}
side(m, "L", "thigh", 4); side(m, "L", "shin", -20); side(m, "L", "foot", 0)
side(m, "R", "thigh", 45); side(m, "R", "shin", -105); side(m, "R", "foot", 10)
for s in "LR":
    side(m, s, "upper_arm", 2, -30); side(m, s, "forearm", 80)
make("run", gait(16, c, m))

# ---------------------------------------------------------------- rakehoe: cutting line
# Left foot forward, tool swung from over the right shoulder into the ground
# ahead, then dragged back to the feet to scrape the bar.
def cut_base():
    p = crouch({}, 14, 6)
    side(p, "L", "thigh", 26, 6); side(p, "L", "shin", -30); side(p, "L", "foot", 6)
    side(p, "R", "thigh", 2, 8); side(p, "R", "shin", -26); side(p, "R", "foot", 22)
    return p


up = merge(cut_base(), {"spine": (8, -12, 0), "chest": (4, -14, 0), "head": (6, 14, 0)})
side(up, "R", "upper_arm", 68, -14, 10); side(up, "R", "forearm", 70)
side(up, "L", "upper_arm", 62, -36, -10); side(up, "L", "forearm", 55)
hit = merge(cut_base(), {"spine": (34, 4, 0), "chest": (12, 4, 0), "head": (-10, -4, 0)})
side(hit, "R", "upper_arm", 55, -18); side(hit, "R", "forearm", 18)
side(hit, "L", "upper_arm", 48, -36); side(hit, "L", "forearm", 24)
drag = merge(cut_base(), {"spine": (30, 0, 0), "chest": (10, 0, 0), "head": (-6, 0, 0)})
side(drag, "R", "upper_arm", 22, -20); side(drag, "R", "forearm", 50)
side(drag, "L", "upper_arm", 30, -30); side(drag, "L", "forearm", 62)
make("cut", [(0, up), (9, hit), (14, hit), (26, drag), (40, up)])
CUT_SLIDE = [(0, 0.46), (9, 0.30), (14, 0.30), (26, 0.50), (40, 0.46)]   # right hand along the handle, butt = 0

# ---------------------------------------------------------------- pulaski: chopping
# Overhead axe chop into roots ahead of the left foot, then the adze grubs back
# toward the feet. Left hand stays at the butt; the right slides down the handle
# to meet it on the swing and back up for the grub.
cup = merge(cut_base(), {"spine": (-4, -16, 0), "chest": (-2, -14, 0), "head": (10, 14, 0)})
side(cup, "L", "upper_arm", 92, -30, -20); side(cup, "L", "forearm", 84)
side(cup, "R", "upper_arm", 120, -30); side(cup, "R", "forearm", 60)
chit = merge(cut_base(), {"spine": (40, 4, 0), "chest": (14, 2, 0), "head": (-12, -4, 0)})
side(chit, "L", "upper_arm", 46, -30); side(chit, "L", "forearm", 10)
side(chit, "R", "upper_arm", 50, -20); side(chit, "R", "forearm", 20)
grub = merge(cut_base(), {"spine": (36, 0, 0), "chest": (12, 0, 0), "head": (-8, 0, 0)})
side(grub, "L", "upper_arm", 22, -28); side(grub, "L", "forearm", 46)
side(grub, "R", "upper_arm", 30, -20); side(grub, "R", "forearm", 50)
make("chop", [(0, cup), (8, chit), (12, chit), (22, grub), (34, cup)])
CHOP_SLIDE = [(0, 0.55), (8, 0.18), (12, 0.18), (22, 0.48), (34, 0.55)]

# ---------------------------------------------------------------- drip torch
# Walking with the torch in the right hand, wand tipped forward to the ground;
# the left arm swings as normal.
fixed = []
for f, p in gait(28, *walk_poses(arm_swing=0.8, lean=5)):
    p = dict(p)                             # mirrored keys must keep the torch arm
    side(p, "R", "upper_arm", 18 + (3 if f in (7, 21) else 0), -26, 12)
    side(p, "R", "forearm", 42)
    side(p, "R", "hand", -10)
    p["head"] = (12, -8, 0)
    fixed.append((f, p))
make("burn", fixed)

# ---------------------------------------------------------------- chainsaw: sawyer at a log
def saw_pose(push):
    p = crouch({}, 32, 10)
    side(p, "L", "thigh", 40, 12); side(p, "L", "shin", -60)
    p["spine"] = (28 + push, 6, 0)
    p["chest"] = (8 + push * 0.5, 4, 0)
    p["head"] = (8, -6, 0)
    side(p, "R", "upper_arm", 40 + push, -24, -10); side(p, "R", "forearm", 50 - push)
    side(p, "L", "upper_arm", 62 + push, -38, -8); side(p, "L", "forearm", 38 - push)
    return p


make("saw", [(0, saw_pose(0)), (10, saw_pose(5)), (14, saw_pose(5.5)), (24, saw_pose(0))])

# ---------------------------------------------------------------- rappel descent
# Hanging on the rope: guide hand (left) up on the rope above, brake hand
# (right) low at the hip feeding rope, legs a little forward and apart.
def rap(feed):
    p = {"hips": (-10, 0, 0), "spine": (6, 0, 0), "chest": (4, 0, 0), "neck": (10, 0, 0), "head": (24, 0, 0)}
    for s in "LR":
        side(p, s, "thigh", 32, 8)
        side(p, s, "shin", -28)
        side(p, s, "foot", -10)
    side(p, "L", "upper_arm", 150, -38); side(p, "L", "forearm", 30)
    side(p, "R", "upper_arm", -20 + feed * 10, -24); side(p, "R", "forearm", 70 - feed * 20)
    return p


make("rappel", [(0, rap(0)), (12, rap(1)), (24, rap(0)), (36, rap(0.5)), (48, rap(0))])

# ---------------------------------------------------------------- injured: down on the ground
def down(br):
    p = {"hips": (-90, 0, 0), "@hips": (0, -0.83, 0), "chest": (br, 0, 0), "neck": (14, 0, 0), "head": (10, -25, 0)}
    side(p, "R", "thigh", 45, 4); side(p, "R", "shin", -80); side(p, "R", "foot", 30)
    side(p, "L", "thigh", 4, 6); side(p, "L", "shin", -6); side(p, "L", "foot", -20)
    side(p, "L", "upper_arm", -4, -14); side(p, "L", "forearm", 25)
    side(p, "R", "upper_arm", 0, -20); side(p, "R", "forearm", 10)
    return p


make("injured", [(0, down(0)), (36, down(3)), (72, down(0))])

# ---------------------------------------------------------------- fit the hand tools
# Each tool from build_kit.py is turned about the grip so that, at one key
# frame of its working action, two of its local axes point where they should
# in the world. Done after the poses so retuning an action re-fits its tool.
from mathutils import Matrix


def _basis(a, b):
    a = a.normalized()
    b = (b - a * a.dot(b)).normalized()
    return Matrix((a, b, a.cross(b))).transposed()


FIT_M = {}


def fit_tool(name, action, frame, a_loc, a_world, b_loc, b_world, hand="hand.R"):
    ob = bpy.data.objects.get(name)
    if not ob:
        return
    rig.animation_data.action = bpy.data.actions[action]
    bpy.context.scene.frame_set(frame)
    bpy.context.view_layer.update()
    pb = rig.pose.bones[hand]
    g = rig.matrix_world @ pb.matrix @ Matrix.Translation((0, pb.length * 0.55, 0))
    gr = g.to_3x3().normalized()
    q = _basis(Vector(a_world), Vector(b_world)) @ _basis(gr @ Vector(a_loc), gr @ Vector(b_loc)).transposed()
    gp = g.translation
    mw = ob.matrix_world.copy()
    m = mw.inverted() @ Matrix.Translation(gp) @ q.to_4x4() @ Matrix.Translation(-gp) @ mw
    ob.data.transform(m)
    ob.data.update()
    FIT_M[name] = m


def grip_point(action, frame, hand):
    pb = rig.pose.bones[hand]
    rig.animation_data.action = bpy.data.actions[action]
    bpy.context.scene.frame_set(frame)
    return (rig.matrix_world @ pb.matrix @ Matrix.Translation((0, pb.length * 0.55, 0))).translation


# rakehoe: at the strike the head is on the ground ahead, hoe edge down
gp = grip_point("cut", 9, "hand.L")
fit_tool("Kit_Rakehoe", "cut", 9, (1, 0, 0), Vector((0.05, 1.05, 0.02)) - gp, (0, 0, 1), (0, 0, -1), "hand.L")
# pulaski: axe bit buried in the ground ahead of the left foot
gp = grip_point("chop", 8, "hand.L")
fit_tool("Kit_Pulaski", "chop", 8, (1, 0, 0), Vector((0.02, 0.95, 0.05)) - gp, (0, 0, 1), (0, 0.35, -1), "hand.L")
# drip torch: canister hanging, tipped so the spout runs forward and down
fit_tool("Kit_DripTorch", "burn", 0, (0, 1, 0), (0, -0.25, -1), (0, 0, 1), (0, 1, -0.6))
# chainsaw: bar forward and down into the cut, motor below the rear handle
fit_tool("Kit_Chainsaw", "saw", 0, (1, 0, 0), (0, 1, -0.35), (0, 1, 0), (0, 0, -1))

# ---------------------------------------------------------------- two-handed swings
# The tool's path is keyed directly: where the left (butt) hand holds it and
# which way the handle and blade point. Every frame both arms are IK'd onto it
# (left hand to the butt grip, right fist sliding along the handle), each fist
# turned so its knuckles run along the handle, and the result is baked.
def _smooth(keys, f):
    for (f0, v0), (f1, v1) in zip(keys, keys[1:]):
        if f0 <= f <= f1:
            u = (f - f0) / max(1, f1 - f0)
            u = u * u * (3 - 2 * u)
            return v0, v1, u
    return keys[-1][1], keys[-1][1], 0.0


def _frame(g, d, blade):
    x = Vector(d).normalized()
    z = Vector(blade)
    z = (z - x * x.dot(z)).normalized()
    y = z.cross(x)
    m = Matrix((x, y, z)).transposed().to_4x4()
    m.translation = Vector(g)
    return m


def _solve_hand(side_, want, axis, tgt):
    """Iterate the IK target so the fist's grip point lands on want, knuckles along axis."""
    hand = rig.pose.bones["hand." + side_]
    tgt.location = want
    err = Vector((1, 0, 0))
    for it in range(8):
        bpy.context.view_layer.update()
        mh = rig.matrix_world @ hand.matrix
        wrist = mh.translation.copy()
        cur = mh.to_3x3().normalized() @ Vector((1, 0, 0))
        if side_ == "L":
            cur = -cur                       # mirrored bone: knuckles run the other way
        q = cur.rotation_difference(axis).to_matrix().to_4x4()
        hand.matrix = rig.matrix_world.inverted() @ (Matrix.Translation(wrist) @ q @ Matrix.Translation(-wrist) @ mh)
        bpy.context.view_layer.update()
        gp = (rig.matrix_world @ hand.matrix @ Matrix.Translation((0, hand.length * 0.55, 0))).translation
        err = want - gp
        if err.length < 0.004:
            break
        tgt.location = tgt.location + err
    return err.length


def swing(action, tool, path, slide):
    """path: [(frame, (grip point, handle direction, blade direction))] in world
    (rig at the origin facing +Y); slide: [(frame, t)] right hand from butt 0 to head end 1."""
    ob = bpy.data.objects.get(tool)
    if not ob:
        return
    act = bpy.data.actions[action]
    rig.animation_data.action = act
    arm = [b + "." + s_ for s_ in "LR" for b in ("upper_arm", "forearm", "hand")]
    for fc in list(_fcurves(act)):
        if any('pose.bones["%s"]' % b in fc.data_path for b in arm):
            _remove_fcurve(act, fc)
    b0, h1 = SLIDE[tool]
    tg, poles, cons = {}, [], []
    for s_, px in (("L", -0.75), ("R", 0.75)):
        t = bpy.data.objects.new("SwingTgt." + s_, None)
        pl = bpy.data.objects.new("SwingPole." + s_, None)
        for o in (t, pl):
            ob.users_collection[0].objects.link(o)
        pl.location = (px, -0.25, 0.55)      # elbows down and out
        c = rig.pose.bones["forearm." + s_].constraints.new("IK")
        c.target, c.pole_target, c.chain_count = t, pl, 2
        c.pole_angle = math.radians(-90 if s_ == "R" else -90)
        tg[s_] = t
        poles.append(pl)
        cons.append((s_, c))
    baked, worst = [], {"L": 0.0, "R": 0.0}
    for f in range(int(act.frame_start), int(act.frame_end) + 1):
        bpy.context.scene.frame_set(f)
        (g0, d0, bl0), (g1, d1, bl1), u = _smooth(path, f)
        g = Vector(g0).lerp(Vector(g1), u)
        d = Vector(d0).normalized().lerp(Vector(d1).normalized(), u)
        bl = Vector(bl0).normalized().lerp(Vector(bl1).normalized(), u)
        D = _frame(g, d, bl)
        ax = D.to_3x3() @ Vector((1, 0, 0))
        # the tool rides the left fist: put the fist where the tool frame needs it
        hand = rig.pose.bones["hand.L"]
        bpy.context.view_layer.update()
        K = (rig.matrix_world @ hand.matrix).inverted() @ (ob.matrix_world @ FIT_M[tool] @ GRIP_L)
        HL = D @ K.inverted()
        tg["L"].location = HL.translation
        err = 1.0
        for it in range(8):
            bpy.context.view_layer.update()
            hand.matrix = rig.matrix_world.inverted() @ HL
            bpy.context.view_layer.update()
            e = D.translation - (ob.matrix_world @ FIT_M[tool] @ GRIP_L).translation
            err = e.length
            if err < 0.004:
                break
            tg["L"].location = tg["L"].location + e
        worst["L"] = max(worst["L"], err)
        tf = ob.matrix_world @ FIT_M[tool] @ GRIP_L
        t0, t1, us = _smooth(slide, f)
        x = b0 + (t0 + (t1 - t0) * us) * (h1 - b0)
        want = tf @ Vector((x, 0, 0))
        worst["R"] = max(worst["R"], _solve_hand("R", want, tf.to_3x3().normalized() @ Vector((1, 0, 0)), tg["R"]))
        row = []
        for bn in arm:
            pb = rig.pose.bones[bn]
            m = rig.convert_space(pose_bone=pb, matrix=pb.matrix, from_space="POSE", to_space="LOCAL")
            row.append(m.to_euler("XYZ"))
        baked.append((f, row))
    for s_, c in cons:
        rig.pose.bones["forearm." + s_].constraints.remove(c)
    for o in list(tg.values()) + poles:
        bpy.data.objects.remove(o, do_unlink=True)
    for f, row in baked:
        for bn, e in zip(arm, row):
            pb = rig.pose.bones[bn]
            pb.rotation_euler = e
            pb.keyframe_insert("rotation_euler", frame=f, group=bn)
    print("swing", action, "worst miss cm  L", round(worst["L"] * 100, 1), " R", round(worst["R"] * 100, 1))


def _fcurves(act):
    if hasattr(act, "fcurves"):
        return act.fcurves
    out = []
    for layer in act.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                out.extend(bag.fcurves)
    return out


def _remove_fcurve(act, fc):
    if hasattr(act, "fcurves"):
        act.fcurves.remove(fc)
        return
    for layer in act.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                if fc in bag.fcurves[:]:
                    bag.fcurves.remove(fc)
                    return


# rakehoe: raised over the right shoulder, struck into the ground ahead, dragged back
UP = ((0.16, 0.22, 1.10), (0.50, -0.35, 1.0), (0, 1, 0.3))
HIT = ((0.02, 0.32, 0.84), (0.03, 0.73, -0.82), (0, 0.2, -1))
DRAG = ((0.14, 0.14, 0.98), (-0.08, 0.50, -0.95), (0, 0.2, -1))
swing("cut", "Kit_Rakehoe", [(0, UP), (9, HIT), (14, HIT), (26, DRAG), (40, UP)], CUT_SLIDE)
# pulaski: overhead, axe bit into the roots ahead, then grub back with the adze
UP = ((0.12, 0.14, 1.28), (0.40, -0.45, 1.0), (0, 1, 0.6))
HIT = ((0.0, 0.30, 0.82), (0.02, 0.62, -0.78), (0, 0.4, -1))
GRUB = ((0.12, 0.14, 0.98), (-0.06, 0.55, -0.85), (0, -0.4, 1))
swing("chop", "Kit_Pulaski", [(0, UP), (8, HIT), (12, HIT), (22, GRUB), (34, UP)], CHOP_SLIDE)

# a marker at the drip torch wick, where the game puts the flame
tob = bpy.data.objects.get("Kit_DripTorch")
if tob:
    wv = {i for p in tob.data.polygons if p.material_index == 2 for i in p.vertices}
    wc = sum((tob.data.vertices[i].co for i in wv), Vector()) / max(1, len(wv))
    wick = bpy.data.objects.new("Wick", None)
    tob.users_collection[0].objects.link(wick)
    wick.parent = tob
    wick.location = wc

rig.animation_data.action = bpy.data.actions["idle"]
bpy.context.scene.frame_set(0)
print("crew actions:", [a.name for a in bpy.data.actions])
