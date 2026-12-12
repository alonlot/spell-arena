# Blender (headless): procedural medieval weapons. Grip center at origin, blade/head along +Z
# (Godot +Y after glTF export). Materials are named and replaced by the game's material library.
# Run: blender -b -P game/tools/blender/make_weapons.py [-- --preview DIR]
import sys, os, math, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blib, bmesh, bpy
from mathutils import Vector

PREVIEW = None
if '--' in sys.argv:
    a = sys.argv[sys.argv.index('--') + 1:]
    if '--preview' in a:
        PREVIEW = a[a.index('--preview') + 1]


def mats():
    return dict(
        steel=blib.material('steel', color=(0.72, 0.73, 0.75), rough=0.32, metal=1.0),
        dark_steel=blib.material('dark_steel', color=(0.3, 0.31, 0.33), rough=0.45, metal=1.0),
        leather=blib.material('leather', color=(0.28, 0.16, 0.08), rough=0.75),
        wood=blib.material('wood', color=(0.42, 0.27, 0.15), rough=0.7),
        gold=blib.material('gold', color=(0.95, 0.7, 0.3), rough=0.3, metal=1.0),
        string=blib.material('string', color=(0.85, 0.8, 0.7), rough=0.9),
        crystal=blib.material('crystal', color=(0.4, 0.75, 1.0), rough=0.1),
    )


def blade(mb, mat, z0, z1, width_fn, thick_fn, steps=14, edge_mat=None):
    """Diamond cross-section blade from z0 to z1. width_fn/thick_fn take t in 0..1."""
    rings = []
    for i in range(steps + 1):
        t = i / steps
        z = z0 + (z1 - z0) * t
        w = width_fn(t) / 2
        th = thick_fn(t) / 2
        ring = [(w, 0, z), (0, th, z), (-w, 0, z), (0, -th, z)]
        rings.append([mb.add_vert(p) for p in ring])
    L = z1 - z0
    for i in range(steps):
        for s in range(4):
            a, b = rings[i][s], rings[i][(s + 1) % 4]
            c, d = rings[i + 1][(s + 1) % 4], rings[i + 1][s]
            v0 = i / steps * L; v1 = (i + 1) / steps * L
            u0 = 0.0 if s % 2 == 0 else 0.5
            u1 = 0.5 if s % 2 == 0 else 0.0
            mb.face([a, b, c, d], [(u0, v0), (u1, v0), (u1, v1), (u0, v1)], mat)
    # base cap
    r = rings[0]
    mb.face([r[3], r[2], r[1], r[0]], [(0, 0)] * 4, mat)


def profile_solid(mb, mat, pts2d, thick_fn, axis='y'):
    """Extrude a (possibly concave) 2D profile in XZ, symmetric along Y with per-vertex thickness."""
    bm = bmesh.new()
    vs = [bm.verts.new((x, 0, z)) for x, z in pts2d]
    f = bm.faces.new(vs)
    res = bmesh.ops.triangulate(bm, faces=[f])
    bm.verts.index_update()
    tris = [[v.index for v in t.verts] for t in res['faces']]
    n = len(pts2d)
    top = [mb.add_vert((x, thick_fn(x, z) / 2, z)) for x, z in pts2d]
    bot = [mb.add_vert((x, -thick_fn(x, z) / 2, z)) for x, z in pts2d]
    uv = lambda i: (pts2d[i][0] * 2, pts2d[i][1] * 2)
    for t in tris:
        # orient consistently: check winding in XZ
        (x0, z0), (x1, z1), (x2, z2) = pts2d[t[0]], pts2d[t[1]], pts2d[t[2]]
        cross = (x1 - x0) * (z2 - z0) - (z1 - z0) * (x2 - x0)
        a = t if cross < 0 else t[::-1]
        mb.face([top[i] for i in a], [uv(i) for i in a], mat)
        b = a[::-1]
        mb.face([bot[i] for i in b], [uv(i) for i in b], mat)
    # sides
    area = sum(pts2d[i][0] * pts2d[(i + 1) % n][1] - pts2d[(i + 1) % n][0] * pts2d[i][1] for i in range(n))
    for i in range(n):
        j = (i + 1) % n
        q = [top[i], bot[i], bot[j], top[j]] if area > 0 else [top[j], bot[j], bot[i], top[i]]
        mb.face(q, [(0, 0), (0, 0.05), (0.05, 0.05), (0.05, 0)], mat)
    bm.free()


def grip_wrap(mb, mat, z0, z1, r, sides=8, x=0.0):
    pts = []
    n = 10
    for i in range(n + 1):
        z = z0 + (z1 - z0) * i / n
        pts.append(((x, 0, z), r * (1.0 + 0.08 * (i % 2))))
    mb.tube(pts, mat, sides=sides, v_scale=4, cap=False)


def sword():
    M = mats(); mb = blib.MeshBuilder()
    grip_wrap(mb, M['leather'], -0.11, 0.1, 0.017)
    mb.tube([((0, 0, -0.16), 0.001), ((0, 0, -0.155), 0.026), ((0, 0, -0.13), 0.03), ((0, 0, -0.11), 0.018)], M['gold'], sides=10, cap=True)
    # crossguard: curved bar along X
    gp = []
    for i in range(9):
        t = i / 8 * 2 - 1
        gp.append(((t * 0.11, 0, 0.11 + 0.02 * t * t), 0.012 * (1.1 - 0.3 * abs(t))))
    mb.tube(gp, M['gold'], sides=8, cap=True)
    mb.tube([((0, 0, 0.098), 0.022), ((0, 0, 0.125), 0.024)], M['gold'], sides=8, cap=True)
    blade(mb, M['steel'], 0.12, 0.98, lambda t: 0.052 * (1 - 0.25 * t) if t < 0.85 else 0.052 * 0.79 * (1 - (t - 0.85) / 0.15) + 0.001,
          lambda t: 0.009 * (1 - 0.5 * t) + 0.001)
    return mb.build('sword')


def axe():
    M = mats(); mb = blib.MeshBuilder()
    mb.tube([((0, 0, -0.4), 0.019), ((0, 0, 0.0), 0.017), ((0, 0, 0.44), 0.018)], M['wood'], sides=8, v_scale=2)
    grip_wrap(mb, M['leather'], -0.36, -0.16, 0.021)
    # bearded axe head profile in XZ (blade toward +X)
    prof = [(-0.035, 0.40), (0.04, 0.405), (0.11, 0.43), (0.175, 0.47), (0.195, 0.455), (0.205, 0.39), (0.2, 0.3),
            (0.186, 0.22), (0.165, 0.15), (0.14, 0.16), (0.11, 0.21), (0.08, 0.27), (0.05, 0.31), (-0.035, 0.32)]
    profile_solid(mb, M['dark_steel'], prof, lambda x, z: 0.004 if x > 0.175 else 0.032 - 0.13 * max(0, x))
    # bright honed edge strip
    edge = [(0.17, 0.455), (0.188, 0.462), (0.198, 0.45), (0.207, 0.39), (0.202, 0.3), (0.188, 0.22), (0.167, 0.15),
            (0.152, 0.158), (0.172, 0.22), (0.185, 0.3), (0.19, 0.39), (0.182, 0.44)]
    profile_solid(mb, M['steel'], edge, lambda x, z: 0.006)
    mb.tube([((0, 0, 0.30), 0.027), ((0, 0, 0.42), 0.027)], M['dark_steel'], sides=8)
    mb.tube([((-0.03, 0, 0.33), 0.001), ((-0.035, 0, 0.335), 0.02), ((-0.06, 0, 0.36), 0.02), ((-0.065, 0, 0.365), 0.001)], M['dark_steel'], sides=6)
    return mb.build('axe')


def hammer():
    M = mats(); mb = blib.MeshBuilder()
    mb.tube([((0, 0, -0.45), 0.02), ((0, 0, 0.45), 0.019)], M['wood'], sides=8, v_scale=2)
    grip_wrap(mb, M['leather'], -0.42, -0.2, 0.023)
    mb.tube([((0, 0, -0.47), 0.026), ((0, 0, -0.43), 0.03)], M['dark_steel'], sides=8)
    ob = mb.build('hammer')
    head = blib.prim('cube', 'hammer_head', M['dark_steel'], loc=(0.03, 0, 0.42), scale=(0.11, 0.06, 0.07), bevel=0.012)
    face = blib.prim('cyl', 'hammer_face', M['steel'], loc=(0.15, 0, 0.42), rot=(0, math.pi / 2, 0), scale=(0.058, 0.058, 0.02), vertices=12)
    spike = blib.prim('cone', 'hammer_spike', M['dark_steel'], loc=(-0.13, 0, 0.42), rot=(0, -math.pi / 2, 0), scale=(0.04, 0.03, 0.08), vertices=8)
    straps = blib.prim('cube', 'hammer_strap', M['dark_steel'], loc=(0, 0, 0.32), scale=(0.028, 0.028, 0.06), bevel=0.005)
    return blib.join([ob, head, face, spike, straps], 'hammer')


def spear():
    M = mats(); mb = blib.MeshBuilder()
    mb.tube([((0, 0, -1.0), 0.018), ((0, 0, 0.9), 0.016)], M['wood'], sides=8, v_scale=1.5)
    grip_wrap(mb, M['leather'], -0.15, 0.15, 0.02)
    mb.tube([((0, 0, -1.04), 0.001), ((0, 0, -1.02), 0.02), ((0, 0, -0.96), 0.02)], M['dark_steel'], sides=8)
    mb.tube([((0, 0, 0.86), 0.022), ((0, 0, 0.97), 0.017), ((0, 0, 1.0), 0.012)], M['dark_steel'], sides=8)
    blade(mb, M['steel'], 0.98, 1.32, lambda t: 0.075 * math.sin(math.pi * min(1, t * 0.9 + 0.12)) * (1 - t) ** 0.3 + 0.002,
          lambda t: 0.014 * (1 - t) + 0.002, steps=10)
    return mb.build('spear')


def bow():
    M = mats(); mb = blib.MeshBuilder()
    # recurve limb along Z, bending toward -X (string at +X... archer pulls toward -X)
    pts = []
    n = 24
    for i in range(n + 1):
        t = i / n * 2 - 1           # -1..1
        z = t * 0.72
        x = -0.12 * (1 - t * t) + 0.05 * max(0, abs(t) - 0.8) / 0.2
        r = 0.02 * (1 - 0.6 * abs(t)) + 0.006
        pts.append(((x, 0, z), r))
    mb.tube(pts, M['wood'], sides=8, v_scale=2)
    grip_wrap(mb, M['leather'], -0.08, 0.08, 0.029, x=-0.12)
    top = Vector(pts[-1][0]); bot = Vector(pts[0][0])
    mb.tube([(tuple(bot), 0.003), (tuple(top), 0.003)], M['string'], sides=4, cap=False)
    return mb.build('bow')


def staff():
    M = mats(); mb = blib.MeshBuilder()
    rng = random.Random(4)
    pts = []
    for i in range(17):
        t = i / 16
        z = -0.9 + t * 1.75
        pts.append(((math.sin(t * 9) * 0.012 + rng.uniform(-0.006, 0.006), math.cos(t * 7) * 0.01, z), 0.022 * (1.15 - 0.3 * t) * (1 + 0.15 * math.sin(t * 40))))
    mb.tube(pts, M['wood'], sides=8, v_scale=1.5)
    grip_wrap(mb, M['leather'], -0.12, 0.12, 0.026)
    # claws holding the crystal
    for k in range(4):
        a = k / 4 * math.tau
        c = []
        for i in range(6):
            t = i / 5
            rad = 0.02 + 0.06 * math.sin(t * math.pi * 0.9)
            c.append(((math.cos(a) * rad, math.sin(a) * rad, 0.83 + t * 0.2), 0.012 * (1 - 0.7 * t)))
        mb.tube(c, M['wood'], sides=5)
    ob = mb.build('staff')
    gem = blib.prim('ico', 'staff_crystal', M['crystal'], loc=(0, 0, 0.94), scale=(0.045, 0.045, 0.075), subdivisions=1, smooth=False)
    return blib.join([ob, gem], 'staff')


JOBS = [('sword', sword), ('axe', axe), ('hammer', hammer), ('spear', spear), ('bow', bow), ('staff', staff)]
for name, fn in JOBS:
    blib.reset()
    ob = fn()
    print(f'WEAPON {name}: tris={blib.tri_count([ob])} dims={tuple(round(d, 2) for d in ob.dimensions)}')
    blib.export(name, images=False)
    if PREVIEW:
        h = ob.dimensions.z
        blib.preview(os.path.join(PREVIEW, 'w_' + name + '.png'), target=(0, 0, (ob.bound_box[0][2] + ob.bound_box[1][2]) / 2), dist=h * 1.5 + 0.3, size=300, elev=0.1, azim=-1.4)
print('WEAPONS DONE')
