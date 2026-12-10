# Shared helpers for the aircraft build scripts. Run inside Blender:
#   exec(open(r"...\aircraft_lib.py").read(), g)
# Axes: Blender +Y = nose, +Z = up, +X = right (starboard). The glTF exporter
# turns that into Godot's -Z forward, +Y up, +X right. Units are metres.
import bpy
import bmesh
import math
from mathutils import Vector, Matrix


def fresh_collection(name):
    """Make (or empty) a collection for one aircraft and make it active."""
    col = bpy.data.collections.get(name)
    if col:
        for o in list(col.all_objects):
            bpy.data.objects.remove(o, do_unlink=True)
        for me in [m for m in bpy.data.meshes if m.users == 0]:
            bpy.data.meshes.remove(me)
    else:
        col = bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(col)
    lc = bpy.context.view_layer.layer_collection.children[name]
    bpy.context.view_layer.active_layer_collection = lc
    return col


def mat(name, rgb, metal=0.0, rough=0.5, emit=None):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*rgb, 1.0)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1.0)
        b.inputs["Emission Strength"].default_value = 3.0
    m.diffuse_color = (*rgb, 1.0)
    return m


def srgb(r, g, b):
    """sRGB 0-255 -> linear, so colours can be picked by eye."""
    f = lambda c: (c / 255.0) ** 2.2
    return (f(r), f(g), f(b))


def link(obj, col):
    col.objects.link(obj)
    return obj


def new_obj(name, bm, col, mats=(), smooth=True, subsurf=0, parent=None):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in mats:
        me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    col.objects.link(ob)
    if smooth:
        for p in me.polygons:
            p.use_smooth = True
    if subsurf:
        md = ob.modifiers.new("sub", "SUBSURF")
        md.levels = subsurf
        md.render_levels = subsurf
    if parent:
        ob.parent = parent
    return ob


def ring(y, cz, w, ht, hb, n, ex=2.6, cx=0.0):
    """Superellipse cross-section at station y. ht/hb are heights above and
    below cz, w the full width. ex > 2 squares it off."""
    pts = []
    for i in range(n):
        a = 2.0 * math.pi * i / n
        c, s = math.cos(a), math.sin(a)
        x = (w * 0.5) * math.copysign(abs(c) ** (2.0 / ex), c)
        hz = ht if s >= 0 else hb
        z = hz * math.copysign(abs(s) ** (2.0 / ex), s)
        pts.append(Vector((cx + x, y, cz + z)))
    return pts


def catmull(keys, step):
    """Resample (y, cz, w, ht, hb, ex) keys, nose first, every `step` metres."""
    out = []
    for i in range(len(keys) - 1):
        p0 = keys[max(i - 1, 0)]
        p1, p2 = keys[i], keys[i + 1]
        p3 = keys[min(i + 2, len(keys) - 1)]
        n = max(int(abs(p1[0] - p2[0]) / step), 1)
        for k in range(n):
            t = k / n
            row = []
            for j in range(6):
                a, b, c, d = p0[j], p1[j], p2[j], p3[j]
                row.append(0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                                  + (-a + 3 * b - 3 * c + d) * t ** 3))
            out.append(tuple(row))
    out.append(keys[-1])
    return out


def mirror_y(bm):
    """Flip a mesh front-to-back (for rotors that turn the other way)."""
    for v in bm.verts:
        v.co.y = -v.co.y
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def wheel(name, col, centre, r, width, mats, parent=None):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=16, radius1=r, radius2=r, depth=width)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 2, 3, "Y"))
    bmesh.ops.translate(bm, verts=bm.verts, vec=Vector(centre))
    return new_obj(name, bm, col, mats, parent=parent)


def loft(sections, n=24, cap=True):
    """sections: list of (y, cz, w, ht, hb[, ex]) from nose to tail."""
    bm = bmesh.new()
    rings = []
    for s in sections:
        ex = s[5] if len(s) > 5 else 2.6
        rings.append([bm.verts.new(p) for p in ring(s[0], s[1], s[2], s[3], s[4], n, ex)])
    for a, b in zip(rings, rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap:
        bm.faces.new(list(reversed(rings[0])))
        bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def slab(profile, thick, axis="x", offset=0.0):
    """Extrude a 2D outline (list of (u, v)) into a flat plate. axis "x": the
    outline is in the YZ plane (fins); axis "z": in the XY plane (wings)."""
    bm = bmesh.new()
    lo, hi = [], []
    for u, v in profile:
        if axis == "x":
            lo.append(bm.verts.new((offset - thick / 2, u, v)))
            hi.append(bm.verts.new((offset + thick / 2, u, v)))
        else:
            lo.append(bm.verts.new((u, v, offset - thick / 2)))
            hi.append(bm.verts.new((u, v, offset + thick / 2)))
    n = len(profile)
    bm.faces.new(lo)
    bm.faces.new(list(reversed(hi)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def airfoil(root, tip, span_pts, n=10, axis="x"):
    """A tapered wing/blade lofted between chordwise airfoil rings.
    span_pts: list of (station_pos Vector, chord, thick, twist) along the span;
    the chord lies along Y (forward), thickness along Z."""
    bm = bmesh.new()
    rings = []
    for pos, chord, th, twist in span_pts:
        r = []
        for i in range(n):
            a = 2.0 * math.pi * i / n
            # simple symmetric foil: blunt nose at +Y
            u = math.cos(a)
            v = math.sin(a)
            yy = chord * (0.5 * u + 0.0)
            zz = th * 0.5 * v * (1.0 - 0.6 * max(-u, 0.0))
            p = Vector((0.0, yy, zz))
            p.rotate(Matrix.Rotation(twist, 3, "X"))
            r.append(bm.verts.new(pos + p))
        rings.append(r)
    for a, b in zip(rings, rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def tube(points, r, n=8, col=None, name="tube", mats=()):
    """Polyline tube through 3D points (a cheap curve bevel)."""
    bm = bmesh.new()
    rings = []
    pts = [Vector(p) for p in points]
    for k, p in enumerate(pts):
        d = (pts[min(k + 1, len(pts) - 1)] - pts[max(k - 1, 0)]).normalized()
        up = Vector((0, 0, 1)) if abs(d.z) < 0.9 else Vector((1, 0, 0))
        a = d.cross(up).normalized()
        b = d.cross(a).normalized()
        rings.append([bm.verts.new(p + (a * math.cos(t) + b * math.sin(t)) * r)
                      for t in [2 * math.pi * i / n for i in range(n)]])
    for a_, b_ in zip(rings, rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a_[i], a_[j], b_[j], b_[i]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return new_obj(name, bm, col, mats)


def paint_loft(ob, secs, n, rule):
    """Paint a loft() mesh by station and ring angle, so colour edges follow
    the mesh lines instead of stair-stepping. rule(y, ang) -> material index,
    where ang is degrees around the section: 0 = right side, 90 = top,
    180 = left, 270 = belly. End caps get rule(None, None)."""
    m = (len(secs) - 1) * n
    for p in ob.data.polygons:
        f = p.index
        if f < m:
            k, i = divmod(f, n)
            y = 0.5 * (secs[k][0] + secs[k + 1][0])
            p.material_index = rule(y, 360.0 * (i + 0.5) / n)
        else:
            p.material_index = rule(None, None)


def paint(ob, rule):
    """rule(face_centre: Vector, normal: Vector) -> material index."""
    for p in ob.data.polygons:
        p.material_index = rule(p.center, p.normal)


def empty(name, col, loc, parent=None):
    e = bpy.data.objects.new(name, None)
    e.location = loc
    e.empty_display_size = 0.5
    col.objects.link(e)
    if parent:
        e.parent = parent
    return e


def apply_all(col):
    """Apply modifiers so the export and the poly count match what we see."""
    dg = bpy.context.evaluated_depsgraph_get()
    for o in [o for o in col.objects if o is not None]:
        if o.type == "MESH" and o.modifiers:
            ev = o.evaluated_get(dg)
            me = bpy.data.meshes.new_from_object(ev)
            o.modifiers.clear()
            old = o.data
            o.data = me
            if old.users == 0:
                bpy.data.meshes.remove(old)


def tri_count(col):
    n = 0
    for o in col.all_objects:
        if o.type == "MESH":
            n += sum(len(p.vertices) - 2 for p in o.data.polygons)
    return n


def export_glb(col, path):
    lc = bpy.context.view_layer.layer_collection.children[col.name]
    bpy.context.view_layer.active_layer_collection = lc
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", use_active_collection=True,
        use_active_collection_with_nested=True, export_apply=True,
        export_yup=True, export_cameras=False, export_lights=False)


def preview(col, path, cam_loc, look_at, lens=35, res=(960, 540)):
    """Quick EEVEE still of one collection, other aircraft hidden."""
    sc = bpy.context.scene
    for c in sc.collection.children:
        c.hide_render = c != col
    cam = bpy.data.objects.get("PreviewCam")
    if not cam:
        cam = bpy.data.objects.new("PreviewCam", bpy.data.cameras.new("PreviewCam"))
        sc.collection.objects.link(cam)
    cam.data.lens = lens
    cam.location = cam_loc
    d = Vector(look_at) - Vector(cam_loc)
    cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sun = bpy.data.objects.get("PreviewSun")
    if not sun:
        sun = bpy.data.objects.new("PreviewSun", bpy.data.lights.new("PreviewSun", "SUN"))
        sc.collection.objects.link(sun)
        sun.data.energy = 4.0
        sun.rotation_euler = (math.radians(50), 0, math.radians(30))
    if not sc.world:
        sc.world = bpy.data.worlds.new("World")
    sc.world.use_nodes = True
    bg = sc.world.node_tree.nodes.get("Background")
    bg.inputs[0].default_value = (0.45, 0.55, 0.7, 1.0)
    bg.inputs[1].default_value = 0.8
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
