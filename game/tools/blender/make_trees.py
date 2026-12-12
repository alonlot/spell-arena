# Blender (headless): procedural oak / pine / bush models with bark mesh and alpha leaf cards.
# Run: blender -b -P game/tools/blender/make_trees.py [-- --preview DIR]
# Vertex color: R = wind sway weight, G = random phase, B = 1 on leaves.
import sys, os, math, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blib
from mathutils import Vector, Matrix, Quaternion

PREVIEW = None
if '--' in sys.argv:
    a = sys.argv[sys.argv.index('--') + 1:]
    if '--preview' in a:
        PREVIEW = a[a.index('--preview') + 1]


def rnd_dir(rng, base, spread):
    v = Vector(base).normalized() + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))) * spread
    return v.normalized()


def card(mb, mat, center, normal, up, w, h, col, nor_fn, uv=((0, 0), (1, 0), (1, 1), (0, 1)), base_at_center=False):
    n = Vector(normal).normalized()
    u = Vector(up)
    u = (u - n * u.dot(n)).normalized()
    r = u.cross(n).normalized()
    c = Vector(center)
    if base_at_center:
        p0 = c - r * w / 2; p1 = c + r * w / 2; p2 = p1 + u * h; p3 = p0 + u * h
    else:
        p0 = c - r * w / 2 - u * h / 2; p1 = c + r * w / 2 - u * h / 2
        p2 = c + r * w / 2 + u * h / 2; p3 = c - r * w / 2 + u * h / 2
    pts = [p0, p1, p2, p3]
    mb.quad(pts, mat, uv=uv, col=[col(p) for p in pts], nor=[nor_fn(p) for p in pts])


def make_oak(name, seed, height=11.0):
    rng = random.Random(seed)
    bark = blib.material('bark', tex='bark_brown_02', rough=0.95)
    leaves = blib.material('leaves', alpha_png='leaf_cluster.png', rough=0.7)
    mb = blib.MeshBuilder()
    trunk_h = height * rng.uniform(0.38, 0.46)
    r0 = height * 0.045
    lean = Vector((rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), 0))

    def sway(p):
        return min(1.0, max(0.0, (p.z - trunk_h * 0.6) / (height * 0.6))) * 0.6

    def bark_col(p):
        return (sway(p), 0.0, 0.0, 1.0)

    # trunk with root flare
    pts = []
    for i in range(7):
        t = i / 6
        z = trunk_h * t
        flare = 1.0 + 0.7 * max(0, 1 - t * 4) ** 2
        p = Vector((0, 0, z)) + lean * t * t
        pts.append((tuple(p - Vector((0, 0, 0.3 if i == 0 else 0))), r0 * flare * (1 - 0.35 * t)))
    blib_len = mb.tube(pts, bark, sides=10, v_scale=0.35, u_scale=2.0, col_fn=bark_col, cap=False)
    top = Vector(pts[-1][0])
    tips = []

    def branch(start, direction, length, radius, depth):
        pts = [(tuple(start), radius)]
        p = Vector(start)
        d = Vector(direction)
        segs = 4
        for i in range(1, segs + 1):
            d = (d + Vector((rng.uniform(-0.25, 0.25), rng.uniform(-0.25, 0.25), rng.uniform(-0.1, 0.2)))).normalized()
            p = p + d * (length / segs)
            pts.append((tuple(p), radius * (1 - 0.7 * i / segs)))
        mb.tube(pts, bark, sides=6 if depth == 0 else 5, v_scale=0.35, u_scale=1.0, col_fn=bark_col, cap=True)
        if depth < 3:
            nsub = rng.randint(2, 3) if depth < 2 else rng.randint(1, 2)
            for k in range(nsub):
                j = rng.randint(1, segs)
                sp = Vector(pts[j][0])
                sd = rnd_dir(rng, d + Vector((0, 0, 0.5)), 0.9)
                branch(sp, sd, length * rng.uniform(0.5, 0.7), pts[j][1] * 0.8, depth + 1)
        if depth < 2:
            return
        for j in range(2, segs + 1):
            tips.append(Vector(pts[j][0]))

    nmain = rng.randint(4, 5)
    for k in range(nmain):
        ang = k / nmain * math.tau + rng.uniform(-0.4, 0.4)
        d = Vector((math.cos(ang), math.sin(ang), rng.uniform(0.6, 1.2))).normalized()
        start = top - Vector((0, 0, rng.uniform(0, trunk_h * 0.25)))
        branch(start, d, height * rng.uniform(0.32, 0.42), r0 * 0.6, 0)
    # central leader
    branch(top, Vector((0.1, 0, 1)), height * 0.4, r0 * 0.55, 1)

    # crown shape: ellipsoid around tips
    cc = sum(tips, Vector()) / len(tips)
    leaf_n = 0
    for tp in tips:
        for k in range(rng.randint(3, 5)):
            c = tp + Vector((rng.uniform(-1.0, 1.0), rng.uniform(-1.0, 1.0), rng.uniform(-0.5, 0.9)))
            out = (c - cc)
            out.z *= 0.6
            out = out.normalized() if out.length > 0.01 else Vector((0, 0, 1))
            nrm = rnd_dir(rng, out, 1.3)
            s = rng.uniform(1.3, 2.1)
            phase = rng.random()
            sw = max(0.3, min(1.0, (c - top).length / (height * 0.5)))
            col = lambda p, ph=phase, sw=sw: (sw, ph, 1.0, 1.0)
            # normals point out of the crown so the crown lights like a volume
            nf = lambda p: ((p - cc) * Vector((1, 1, 1.4)) + Vector((0, 0, 1.5))).normalized()
            up = rnd_dir(rng, out + Vector((0, 0, 0.6)), 0.6)
            card(mb, leaves, c, nrm, up, s, s, col, nf)
            leaf_n += 1
    ob = mb.build(name)
    print(f'TREE {name}: tips={len(tips)} cards={leaf_n} tris={blib.tri_count([ob])} h={height}')
    return ob


def make_pine(name, seed, height=14.0):
    rng = random.Random(seed)
    bark = blib.material('pine_bark', tex='bark_brown_02', color=(0.7, 0.6, 0.55), rough=0.95)
    needles = blib.material('needles', alpha_png='pine_branch.png', rough=0.75)
    mb = blib.MeshBuilder()
    r0 = height * 0.028

    def bark_col(p):
        return (min(1, max(0, p.z / height - 0.3)) * 0.5, 0, 0, 1)

    pts = []
    for i in range(9):
        t = i / 8
        flare = 1.0 + 0.6 * max(0, 1 - t * 6) ** 2
        pts.append(((rng.uniform(-0.04, 0.04) * t * 4, rng.uniform(-0.04, 0.04) * t * 4, height * t - (0.3 if i == 0 else 0)), r0 * flare * max(0.05, 1 - t)))
    mb.tube(pts, bark, sides=8, v_scale=0.3, u_scale=2.0, col_fn=bark_col, cap=True)

    z = height * rng.uniform(0.16, 0.22)
    cards = 0
    while z < height * 0.97:
        t = z / height
        L = height * 0.36 * (1 - t) ** 0.95 + 0.5
        nb = max(7, int(13 - t * 5)) + rng.randint(0, 2)
        off = rng.random() * math.tau
        for k in range(nb):
            ang = off + k / nb * math.tau + rng.uniform(-0.25, 0.25)
            out = Vector((math.cos(ang), math.sin(ang), 0))
            droop = rng.uniform(0.15, 0.4) - t * 0.2
            axis = (out + Vector((0, 0, -droop))).normalized()
            base = Vector((0, 0, z)) + out * r0 * (1 - t)
            side = out.cross(Vector((0, 0, 1))).normalized()
            phase = rng.random()
            col = lambda p, ph=phase: (min(1.0, 0.2 + (p - base).length / 5.0), ph, 1.0, 1.0)
            nf = lambda p: ((p - Vector((0, 0, p.z))) + Vector((0, 0, 0.9)) * max(1.0, (p - Vector((0, 0, p.z))).length)).normalized()
            w = L * 0.85
            # flat card (normal mostly up) and a tilted cross card
            for tilt in (0.0, rng.choice((-0.9, 0.9))):
                n = Vector((0, 0, 1))
                q = Quaternion(axis, tilt)
                n = q @ (axis.cross(side).normalized() * -1 if axis.cross(side).z < 0 else axis.cross(side).normalized())
                card(mb, needles, base, n, axis, w * (1 if tilt == 0 else 0.75), L, col, nf, base_at_center=True)
                cards += 1
        z += rng.uniform(0.34, 0.5) * (1.1 - t * 0.4)
    # top spike
    for k in range(3):
        ang = k / 3 * math.pi
        n = Vector((math.cos(ang), math.sin(ang), 0))
        card(mb, needles, Vector((0, 0, height * 0.93)), n, Vector((0, 0, 1)), 0.8, height * 0.12,
             lambda p: (0.9, 0.5, 1, 1), lambda p: Vector((0, 0, 1)), base_at_center=True)
        cards += 1
    ob = mb.build(name)
    print(f'TREE {name}: cards={cards} tris={blib.tri_count([ob])} h={height}')
    return ob


def make_bush(name, seed):
    rng = random.Random(seed)
    leaves = blib.material('leaves', alpha_png='leaf_cluster.png', rough=0.7)
    bark = blib.material('bark', tex='bark_brown_02', rough=0.95)
    mb = blib.MeshBuilder()
    for k in range(5):
        a = rng.uniform(0, math.tau)
        d = Vector((math.cos(a) * 0.5, math.sin(a) * 0.5, 1)).normalized()
        mb.tube([((0, 0, -0.1), 0.05), (tuple(d * 0.8), 0.03), (tuple(d * 1.3), 0.01)], bark, sides=4, col_fn=lambda p: (p.z * 0.3, 0, 0, 1))
    cc = Vector((0, 0, 0.8))
    for k in range(16):
        c = cc + Vector((rng.uniform(-0.9, 0.9), rng.uniform(-0.9, 0.9), rng.uniform(-0.5, 0.6)))
        n = rnd_dir(rng, c - cc + Vector((0, 0, 0.3)), 1.2)
        s = rng.uniform(1.1, 1.6)
        ph = rng.random()
        card(mb, leaves, c, n, rnd_dir(rng, (0, 0, 1), 0.8), s, s,
             lambda p, ph=ph: (min(1, p.z * 0.4), ph, 1, 1), lambda p: ((p - cc) + Vector((0, 0, 0.8))).normalized())
    ob = mb.build(name)
    print(f'TREE {name}: tris={blib.tri_count([ob])}')
    return ob


JOBS = [
    ('oak_a', lambda: make_oak('oak_a', 11, 11.0)),
    ('oak_b', lambda: make_oak('oak_b', 23, 9.5)),
    ('oak_c', lambda: make_oak('oak_c', 37, 12.5)),
    ('pine_a', lambda: make_pine('pine_a', 5, 14.0)),
    ('pine_b', lambda: make_pine('pine_b', 9, 11.0)),
    ('pine_c', lambda: make_pine('pine_c', 17, 17.0)),
    ('bush_a', lambda: make_bush('bush_a', 3)),
]

for name, fn in JOBS:
    blib.reset()
    ob = fn()
    blib.export(name, images=False)
    if PREVIEW and name in ('oak_a', 'pine_a', 'bush_a'):
        h = ob.dimensions.z
        blib.preview(os.path.join(PREVIEW, name + '.png'), target=(0, 0, h * 0.5), dist=h * 1.6, size=420, elev=0.12)
print('TREES DONE')
