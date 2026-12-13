# Blender (headless): "The Archivist", the undead librarian-archmage boss (about 4.6 m tall, he floats).
# Built on his own skeleton (71 bones: a hunched spine, long arms with two-bone fingers, a jaw, eight
# chains of skirt bones, a back cape, two stole strips and hanging sleeves), so Godot can pose every
# bone procedurally (boss_archivist_rig.gd): breathing, a reading tilt of the head, quill writing,
# slams, a stagger and spring-driven cloth. The humanoid clips of the shared skeleton would not fit a
# floating, hunched, long-armed body, and every motion of his is custom anyway.
#   archivist.glb       the skinned body: skull in a deep hood, wispy beard, layered robe (an outer robe
#                       open at the front over an inner robe), shoulder mantle, a fan collar of rusted gold
#                       ribs and parchment, a back cape cut into tatters, a stole of inked runes, bony
#                       hands with gold rings, a giant quill in the right hand, candles on the shoulders,
#                       a chain belt with hanging books and a scroll case.
#                       Vertex color red = how much the shader's wind moves a vertex (hems, tatters).
#   archivist_book.glb  the grimoire, open flat: cover_l / cover_r (hinged at the spine, the page blocks
#                       are their children), spine, gold corners, clasps and an eye sigil on the cover.
#   archivist_sockets.json  named points (Godot model space) and their bones: candle flames, eyes, the
#                       quill nib, the palms, the chain anchors on the belt.
# Materials are names only (a_*); Godot builds them (boss_archivist_rig.gd). Models face Blender -Y
# (Godot +Z). Run: blender -b -P game/tools/blender/make_boss_archivist.py [-- --preview out.png]
import bpy, bmesh, math, os, sys, random, json
from mathutils import Vector, Matrix, noise

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_argv = sys.argv
sys.argv = [_argv[0], '--', '--only', '_none_']
import make_beasts as BZ  # noqa: E402  (helpers only: builds nothing)
sys.argv = _argv
C = BZ.C
M = BZ.M
Piece = M.Piece
TAU = math.pi * 2.0
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
PREVIEW = ARGS[ARGS.index('--preview') + 1] if '--preview' in ARGS else ''
PREVIEW_VIEW = ARGS[ARGS.index('--view') + 1] if '--view' in ARGS else 'front'
OUT = M.OUT
V = Vector

# Blender preview colors (texture, color, roughness, metal); Godot makes the real materials.
M.PREVIEW.update({
    'a_robe': ('wool', (0.05, 0.045, 0.09), 0.85, 0.0), 'a_robe_in': ('wool', (0.22, 0.05, 0.05), 0.9, 0.0),
    'a_trim': (None, (0.55, 0.4, 0.16), 0.45, 0.8), 'a_mantle': ('velvet', (0.08, 0.06, 0.1), 0.8, 0.0),
    'a_parch': (None, (0.72, 0.62, 0.44), 0.85, 0.0), 'a_bone': (None, (0.8, 0.74, 0.6), 0.65, 0.0),
    'a_socket': (None, (0.01, 0.01, 0.012), 0.95, 0.0), 'a_eye': (None, (0.5, 0.95, 1.0), 0.2, 0.0),
    'a_gold': (None, (0.62, 0.45, 0.2), 0.4, 1.0), 'a_iron': (None, (0.2, 0.18, 0.17), 0.6, 0.9),
    'a_rune': (None, (0.3, 0.9, 1.0), 0.3, 0.0), 'a_wax': (None, (0.85, 0.8, 0.66), 0.5, 0.0),
    'a_wick': (None, (0.05, 0.04, 0.03), 0.9, 0.0), 'a_leather': ('leather', (0.2, 0.09, 0.06), 0.6, 0.0),
    'a_feather': (None, (0.12, 0.11, 0.12), 0.7, 0.0), 'a_ink': (None, (0.3, 0.9, 1.0), 0.2, 0.0),
    'a_page': (None, (0.78, 0.68, 0.5), 0.9, 0.0), 'a_beard': (None, (0.62, 0.62, 0.6), 0.9, 0.0),
    'a_hood_in': (None, (0.012, 0.01, 0.014), 0.95, 0.0),
})


def rnd(seed):
    return random.Random(seed)


# ---------------------------------------------------------------- skeleton
SKIRT_N = 8
SKIRT_TOP = 1.92
SKIRT_HEM = 0.02           # the wisp tips (he floats: no feet, the robe thins out into tatters)
SPINE = [V((0, 0.02, 1.86)), V((0, 0.0, 2.22)), V((0, -0.1, 2.62)), V((0, -0.26, 2.98)), V((0, -0.46, 3.28))]
NECK = [V((0, -0.46, 3.28)), V((0, -0.66, 3.5))]
HEAD = [V((0, -0.66, 3.5)), V((0, -0.8, 3.92))]


def arm_pts(s):
    """Shoulder, elbow, wrist, knuckles of the arm on side s (+1 = left, at +X). Narrow, sloping shoulders
    and long arms: the hands hang to the knees of a man who has none."""
    sh = V((0.55 * s, -0.36, 3.06))
    el = V((0.84 * s, -0.46, 2.1))
    wr = V((0.92 * s, -0.9, 1.26))
    kn = V((0.94 * s, -1.06, 1.02))
    return sh, el, wr, kn


def robe_prof(t):
    """Robe width along its length (0 = waist, 1 = the wisp tips): it swells a little, then tapers."""
    return 1.0 + 0.3 * math.sin(math.pi * min(1.0, t * 1.1)) * (1.0 - 0.3 * t) - 0.32 * t * t


FINGER_DEF = [  # name, spread (m across the knuckles), length f1, f2, curl: long, bony, tapering
    ('index', 0.065, 0.21, 0.28, 0.25), ('middle', 0.022, 0.24, 0.31, 0.3), ('ring', -0.022, 0.22, 0.28, 0.35),
    ('pinky', -0.062, 0.17, 0.22, 0.42)]


def skeleton_def():
    bones = [('root', (0, 0, 0), (0, 0, 0.4), None),
             ('pelvis', SPINE[0], SPINE[1], 'root'),
             ('spine1', SPINE[1], SPINE[2], 'pelvis'),
             ('spine2', SPINE[2], SPINE[3], 'spine1'),
             ('chest', SPINE[3], SPINE[4], 'spine2'),
             ('neck', NECK[0], NECK[1], 'chest'),
             ('head', HEAD[0], HEAD[1], 'neck'),
             ('jaw', (0, -0.72, 3.62), (0, -0.98, 3.55), 'head')]
    for s, sd in ((1, 'l'), (-1, 'r')):
        sh, el, wr, kn = arm_pts(s)
        bones += [('clav_' + sd, (0.1 * s, -0.4, 3.18), sh, 'chest'),
                  ('uparm_' + sd, sh, el, 'clav_' + sd),
                  ('forearm_' + sd, el, wr, 'uparm_' + sd),
                  ('hand_' + sd, wr, kn, 'forearm_' + sd)]
        hd = (kn - wr).normalized()
        for nm, sp, l1, l2, curl in FINGER_DEF:
            b0 = kn + V((0, sp, 0))
            d1 = (hd + V((-s * curl * 0.25, 0, -0.05))).normalized()
            b1 = b0 + d1 * l1
            d2 = (d1 + V((-s * curl * 0.55, 0, -0.05))).normalized()
            b2 = b1 + d2 * l2
            bones += [('%s1_%s' % (nm, sd), b0, b1, 'hand_' + sd), ('%s2_%s' % (nm, sd), b1, b2, '%s1_%s' % (nm, sd))]
        t0 = wr + (kn - wr) * 0.45 + V((-0.04 * s, -0.06, 0))
        t1 = t0 + V((-0.07 * s, -0.1, -0.08))
        t2 = t1 + V((-0.03 * s, -0.08, -0.08))
        bones += [('thumb1_' + sd, t0, t1, 'hand_' + sd), ('thumb2_' + sd, t1, t2, 'thumb1_' + sd)]
        # the bell sleeve hangs from the elbow
        bones += [('sleeve1_' + sd, el + V((0, 0.02, -0.1)), el + V((0.04 * s, 0.05, -0.62)), 'uparm_' + sd),
                  ('sleeve2_' + sd, el + V((0.04 * s, 0.05, -0.62)), el + V((0.06 * s, 0.08, -1.12)), 'sleeve1_' + sd)]
    for k in range(SKIRT_N):
        p = skirt_chain(k)
        par = 'pelvis'
        for j in range(3):
            nm = 'skirt%d_%d' % (k, j + 1)
            bones.append((nm, p[j], p[j + 1], par))
            par = nm
    cp = [V((0, 0.3, 3.12)), V((0, 0.45, 2.3)), V((0, 0.56, 1.4)), V((0, 0.62, 0.6))]
    par = 'chest'
    for j in range(3):
        nm = 'cape%d' % (j + 1)
        bones.append((nm, cp[j], cp[j + 1], par))
        par = nm
    for s, sd in ((1, 'l'), (-1, 'r')):
        sp = stole_pts(s)
        bones += [('stole1_' + sd, sp[0], sp[1], 'chest'), ('stole2_' + sd, sp[1], sp[2], 'stole1_' + sd)]
    return bones


def skirt_chain(k):
    a = TAU * k / SKIRT_N
    d = V((math.sin(a), -math.cos(a), 0))
    rx0, ry0 = 0.46, 0.4
    pts = []
    for t in (0.0, 0.33, 0.66, 1.0):
        rx = rx0 * robe_prof(t)
        ry = ry0 * robe_prof(t)
        z = SKIRT_TOP + (SKIRT_HEM - SKIRT_TOP) * t
        pts.append(V((d.x * rx, d.y * ry + 0.02, z)))
    return pts


def stole_pts(s):
    return [V((0.2 * s, -0.66, 3.12)), V((0.22 * s, -0.7, 2.3)), V((0.22 * s, -0.62, 1.42))]


BONES = {}


def make_armature():
    defs = skeleton_def()
    for nm, h, t, par in defs:
        BONES[nm] = (V(h), V(t))
    return BZ.make_armature(defs)


def seg_dist(p, a, b):
    ab = b - a
    t = max(0.0, min(1.0, (p - a).dot(ab) / max(ab.length_squared, 1e-9)))
    return (p - (a + ab * t)).length, t


def env_w(p, names, power=4.0, floor=0.02):
    """Weights from the distance to each candidate bone segment (an envelope)."""
    out = {}
    for nm in names:
        a, b = BONES[nm]
        d, _ = seg_dist(p, a, b)
        out[nm] = 1.0 / (max(d, floor) ** power)
    t = sum(out.values())
    out = {k: v / t for k, v in out.items() if v / t > 0.02}
    t = sum(out.values())
    return {k: v / t for k, v in out.items()}


def rigid(pc, bone):
    pc.w = [{bone: 1.0} for _ in pc.v]
    return pc


def env_piece(pc, names, power=4.0):
    pc.w = [env_w(p, names, power) for p in pc.v]
    return pc


# ---------------------------------------------------------------- shapes
def ring_pts(center, ax_x, ax_y, rx, ry, n, fn=None, a0=0.0, a1=TAU, closed=True):
    pts = []
    cnt = n if closed else n + 1
    for j in range(cnt):
        a = a0 + (a1 - a0) * j / n
        r = fn(a) if fn else 1.0
        pts.append(center + ax_x * math.sin(a) * rx * r - ax_y * math.cos(a) * ry * r)
    return pts


def folds(a, amp, seed):
    return 1.0 + amp * (0.55 * math.sin(7 * a + seed) + 0.3 * math.sin(13 * a + 1.7 + seed) + 0.25 * math.sin(4 * a + 0.6 + seed * 2))


def ribbon(name, pts, widths, side, m, ref):
    """A flat strip through pts, width along the side vector(s)."""
    pc = Piece(name, ref)
    rows = []
    for i, p in enumerate(pts):
        w = widths(i / max(1, len(pts) - 1)) if callable(widths) else widths[i]
        sv = side(i) if callable(side) else side
        rows.append([p - sv * w * 0.5, p + sv * w * 0.5])
    pc.loft(rows, (lambda i, j: m) if not callable(m) else m, closed=False)
    return pc


def cyl(name, a, b, r, m, n=10, caps=True, r2=None):
    a, b = V(a), V(b)
    rr = r2 if r2 is not None else r
    return C.tube(name, [a, a.lerp(b, 0.5), b], lambda t: r + (rr - r) * t, m, n=n, caps=caps)


# ---------------------------------------------------------------- body parts
def build_skirts(P):
    """The inner robe (a full circle) and the outer robe (open at the front), both to the hem."""
    rows_in, rows_out = [], []
    nz = 18
    for layer, rows in (('in', rows_in), ('out', rows_out)):
        n = 56 if layer == 'out' else 44
        a0, a1 = (0.42, TAU - 0.42) if layer == 'out' else (0.0, TAU)
        closed = layer == 'in'
        for i in range(nz + 1):
            t = i / nz
            z = SKIRT_TOP + 0.05 + (SKIRT_HEM - SKIRT_TOP - 0.05) * t
            rx = 0.47 * robe_prof(t)
            ry = 0.41 * robe_prof(t)
            if layer == 'in':
                rx *= 0.92
                ry *= 0.92
            amp = 0.02 + 0.07 * t
            ring = []
            cnt = n if closed else n + 1
            for j in range(cnt):
                a = a0 + (a1 - a0) * j / n
                f = folds(a, amp, 1.3 if layer == 'out' else 4.1)
                zz = z
                if i == nz:
                    # a ragged, uneven hem: longer at the back
                    zz += 0.08 * noise.noise(V((math.cos(a) * 3.0, math.sin(a) * 3.0, 7.1 if layer == 'out' else 2.2))) - 0.12 * max(0.0, math.cos(a + math.pi)) * (1.0 if layer == 'out' else 0.0)
                    zz += 0.06 * abs(math.sin(a * 9.0 + 0.4)) ** 6
                ring.append(V((math.sin(a) * rx * f, -math.cos(a) * ry * f + 0.03, zz)))
            rows.append(ring)
        pc = Piece('skirt_' + layer, 'center')
        trim_rows = nz - 1
        mat = 'a_robe' if layer == 'out' else 'a_robe_in'
        pc.loft(rows, lambda i, j, mm=mat: mm, closed=closed)
        P.append(skirt_weights(pc))
    # the open edges of the outer robe: a gold band with a line of glowing runes
    for s in (1, -1):
        a = 0.42 if s > 0 else TAU - 0.42
        pts = []
        for i in range(int(nz * 0.7) + 1):   # (stops above the wisps)
            pts.append(rows_out[i][0 if s > 0 else -1])
        band = Piece('edge', None)
        rr = []
        for p in pts:
            d = V((p.x, p.y - 0.03, 0)).normalized()
            tang = V((0, 0, 1)).cross(d) * s
            rr.append([p + d * 0.012 + tang * 0.0, p + d * 0.012 + tang * 0.11])
        band.loft(rr, lambda i, j: 'a_rune', closed=False)
        P.append(skirt_weights(band))


def skirt_weights(pc):
    ws = []
    for p in pc.v:
        a = math.atan2(p.x, -(p.y - 0.03)) % TAU
        f = a / TAU * SKIRT_N
        k0 = int(math.floor(f)) % SKIRT_N
        k1 = (k0 + 1) % SKIRT_N
        u = f - math.floor(f)
        t = max(0.0, min(1.0, (SKIRT_TOP - p.z) / (SKIRT_TOP - SKIRT_HEM)))
        segw = []
        for j in range(3):
            c = (j + 0.5) / 3.0
            segw.append(max(0.0, 1.0 - abs(t - c) * 2.2) + 1e-4)
        st = sum(segw)
        segw = [x / st for x in segw]
        top = max(0.0, 1.0 - t * 5.0)
        d = {}
        for k, wk in ((k0, 1.0 - u), (k1, u)):
            for j in range(3):
                nm = 'skirt%d_%d' % (k, j + 1)
                d[nm] = d.get(nm, 0.0) + wk * segw[j] * (1.0 - top)
        d['pelvis'] = d.get('pelvis', 0.0) + top
        ws.append(d)
    pc.w = ws
    return pc


def torso_center(z):
    """Spine point at height z (rest pose)."""
    pts = SPINE
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        if a.z <= z <= b.z:
            t = (z - a.z) / (b.z - a.z)
            return a.lerp(b, t), (b - a).normalized()
    return (pts[-1], (pts[-1] - pts[-2]).normalized()) if z > pts[-1].z else (pts[0], (pts[1] - pts[0]).normalized())


def build_torso(P):
    """The robe's upper body: waist to shoulders, following the hunched spine."""
    rows = []
    zs = [1.84, 2.05, 2.3, 2.55, 2.8, 3.0, 3.15, 3.27, 3.36]
    radii = [(0.46, 0.4), (0.43, 0.37), (0.42, 0.36), (0.44, 0.37), (0.47, 0.39), (0.5, 0.4), (0.49, 0.37), (0.42, 0.33), (0.29, 0.24)]
    n = 40
    for z, (rx, ry) in zip(zs, radii):
        c, tdir = torso_center(z)
        ax_y = V((0, 1, 0))
        ring = []
        for j in range(n):
            a = TAU * j / n
            f = folds(a, 0.012, 2.0)
            # flat front, rounder back, a hump between the shoulder blades
            hump = 0.08 * max(0.0, math.cos(a - math.pi)) ** 2 * math.exp(-((z - 2.95) / 0.3) ** 2)
            ring.append(c + V((math.sin(a) * rx * f, -math.cos(a) * ry * f + hump, 0)))
        rows.append(ring)
    pc = Piece('torso', 'center')
    pc.loft(rows, lambda i, j: 'a_robe_in' if (j < 5 or j > n - 5) and i < 7 else 'a_robe', closed=True)
    names = ['pelvis', 'spine1', 'spine2', 'chest', 'neck', 'clav_l', 'clav_r', 'uparm_l', 'uparm_r']
    pc.w = []
    for p in pc.v:
        w = env_w(p, names, 3.0, 0.08)
        pc.w.append(w)
    P.append(pc)


MANTLE_DROP = 0.34


def mantle_ring(t):
    z = 3.42 - 0.62 * t - 0.1 * t * t
    c = V((0, -0.5 + 0.34 * t, z))
    return z, c, 0.28 + 0.5 * t ** 0.85, 0.25 + 0.33 * t ** 0.85


def mantle_top(x, y):
    """The mantle's surface height above the point (x, y) (for things that sit on the shoulders)."""
    best, bz = 9.0, 3.3
    for i in range(101):
        t = i / 100
        z, c, rx, ry = mantle_ring(t)
        a = math.atan2(x / rx, -(y - c.y) / ry)
        px, py = math.sin(a) * rx, -math.cos(a) * ry + c.y
        d = (px - x) ** 2 + (py - y) ** 2
        if d < best:
            best, bz = d, z - MANTLE_DROP * math.sin(a) ** 2 * t
    return bz


def build_mantle(P):
    """A heavy shoulder mantle: neck to the upper arms, folds and a ragged gold-trimmed hem."""
    rows = []
    n = 48
    steps = 7
    for i in range(steps + 1):
        t = i / steps
        z, c, rx, ry = mantle_ring(t)
        ring = []
        for j in range(n):
            a = TAU * j / n
            f = folds(a, 0.03 + 0.05 * t, 3.3)
            zz = 0.0
            if i == steps:
                zz = 0.06 * noise.noise(V((math.cos(a) * 4, math.sin(a) * 4, 3.3))) + 0.08 * abs(math.sin(a * 6 + 1.0)) ** 8
                zz -= 0.1 * max(0.0, math.cos(a)) * 0.0
            # drapes much lower over the shoulders (the sides): they slope away from the neck
            drop = MANTLE_DROP * abs(math.sin(a)) ** 2 * t
            ring.append(c + V((math.sin(a) * rx * f, -math.cos(a) * ry * f, -drop - zz)))
        rows.append(ring)
    pc = Piece('mantle', 'center')
    pc.loft(rows, lambda i, j: 'a_trim' if i == steps - 1 else 'a_mantle', closed=True)
    names = ['neck', 'chest', 'clav_l', 'clav_r', 'uparm_l', 'uparm_r', 'spine2']
    pc.w = [env_w(p, names, 3.0, 0.1) for p in pc.v]
    P.append(pc)


def build_collar(P):
    """A tall fan collar behind the head: rusted gold ribs with parchment stretched between them."""
    nrib = 9
    base_c = V((0, -0.36, 3.34))
    ribs = []
    for k in range(nrib):
        u = k / (nrib - 1)
        a = math.radians(-108 + 216 * u)        # around the back of the neck (0 = straight back)
        out = V((math.sin(a), math.cos(a), 0))
        b0 = base_c + out * 0.32 + V((0, 0, -0.04))
        h = 0.5 + 0.3 * math.cos(a) ** 2         # tallest behind the head: a fan that frames the hood, not a sail
        tip = base_c + out * (0.62 + 0.14 * abs(math.sin(a))) + V((0, 0.1, h))
        mid = b0.lerp(tip, 0.5) + out * 0.12
        ribs.append([b0, mid, tip])
        r = C.tube('rib', [b0, b0.lerp(mid, 0.5), mid, mid.lerp(tip, 0.6), tip], lambda t: 0.038 * (1 - 0.7 * t) + 0.007, 'a_gold', n=7)
        P.append(rigid(r, 'chest'))
        # a knob and a spike at the tip
        P.append(rigid(C.ellip('knob', tip, (0.04, 0.04, 0.04), 'a_gold', 8, 5), 'chest'))
        P.append(rigid(cyl('spike', tip, tip + (tip - mid).normalized() * 0.17, 0.02, 'a_gold', 6, True, 0.002), 'chest'))
    # membranes: parchment panels between ribs, slightly sagging, torn at the top
    for k in range(nrib - 1):
        A, B = ribs[k], ribs[k + 1]
        rows = []
        m = 6
        for i in range(m + 1):
            t = i / m
            pa = qbez(A, t)
            pb = qbez(B, t)
            row = []
            for j in range(5):
                u = j / 4
                p = pa.lerp(pb, u)
                sag = math.sin(u * math.pi) * 0.05
                p += (base_c - p).normalized() * sag
                if i == m:
                    p.z -= 0.1 * abs(math.sin(u * math.pi)) + 0.05 * noise.noise(p * 7.0)
                row.append(p)
            rows.append(row)
        pc = Piece('membrane', base_c)
        pc.loft(rows, lambda i, j: 'a_parch', closed=False)
        P.append(rigid(pc, 'chest'))
    # a gold band at the base of the collar
    band = C.tube('cband', [base_c + V((math.sin(math.radians(a)), math.cos(math.radians(a)), 0)) * 0.36 + V((0, 0, -0.03)) for a in range(-105, 106, 10)],
                  lambda t: 0.035, 'a_gold', n=6, caps=True)
    P.append(rigid(band, 'chest'))


def qbez(pts, t):
    a, b, c = pts
    return a * (1 - t) ** 2 + b * 2 * t * (1 - t) + c * t * t


def build_head(P, S):
    """An elongated skull with deep sockets and glowing eyes, a jaw, a deep hood and a wispy beard."""
    hb, ht = BONES['head']
    up = (ht - hb).normalized()
    fwd = V((0, -1, 0))
    cen = hb + up * 0.2 + V((0, -0.06, 0))
    s = 2.15
    eyes = [V((x, -0.85, 0.22)).normalized() for x in (0.42, -0.42)]

    def face_m(d):
        for e in eyes:
            if d.dot(e) > 0.93:
                return 'a_socket'
        if d.y < -0.9 and -0.38 < d.z < 0.0 and abs(d.x) < 0.16:
            return 'a_socket'
        return 'a_bone'

    def face_push(p, d):
        q = p.copy()
        for e in eyes:
            k = d.dot(e)
            if k > 0.86:
                q -= d * 0.03 * s * ((k - 0.86) / 0.14) ** 0.6
        if d.y < -0.6 and 0.25 < d.z < 0.55:
            q += d * 0.008 * s          # brow ridge
        if d.z < -0.2:
            q += V((0, 0, -0.03 * s)) * (-d.z)   # a long face
        q -= V((d.x * 0.012 * s, 0, 0)) * max(0.0, -d.z)   # hollow cheeks
        return q
    cr = C.ellip('cranium', cen, (0.074 * s, 0.096 * s, 0.088 * s), 'a_bone', 18, 12,
                 keep=lambda d: not (d.y < -0.4 and d.z < 0.38), push=lambda p, d: p + V((0, 0.02 * s * max(0.0, d.y), 0.012 * s * max(0.0, d.z))))
    P.append(rigid(cr, 'head'))
    fc = M.sphere_piece('face', cen + V((0, -0.03 * s, -0.045 * s)), (0.062 * s, 0.068 * s, 0.066 * s), face_m, 22, 16,
                        keep=lambda d: d.y < 0.25, push=face_push)
    P.append(rigid(fc, 'head'))
    for sx in (1, -1):
        P.append(rigid(C.ellip('cheek', cen + V((sx * 0.058 * s, -0.052 * s, -0.064 * s)), (0.016 * s, 0.03 * s, 0.013 * s), 'a_bone', 8, 5), 'head'))
        e = cen + V((sx * 0.027 * s, -0.07 * s, -0.03 * s))
        P.append(rigid(C.ellip('eye', e, (0.011 * s, 0.008 * s, 0.011 * s), 'a_eye', 10, 6), 'head'))
        S['eye_' + ('l' if sx > 0 else 'r')] = ('head', e + V((0, -0.01, 0)))
    zt = cen.z - 0.105 * s
    for row, dz, bone in (('up', 0.0, 'head'), ('lo', -0.016 * s, 'jaw')):
        for k in range(10):
            a = -1.1 + 2.2 * k / 9
            r = 0.033 * s
            p = V((math.sin(a) * r, cen.y - 0.074 * s + (1 - math.cos(a)) * r * 0.9, zt + dz))
            ln = 0.014 * s
            sg = 1 if row == 'up' else -1
            t = C.tube('tooth', [p + V((0, 0, 0.006 * s * sg)), p - V((0, 0, ln * 0.6 * sg))], lambda tt: 0.005 * s * (1 - 0.5 * tt), 'a_bone', 5)
            P.append(rigid(t, bone))
    jaw = []
    for sx in (1, -1):
        jaw.append([cen + V((sx * 0.06 * s, -0.012 * s, -0.075 * s)), cen + V((sx * 0.057 * s, -0.022 * s, -0.125 * s)),
                    cen + V((sx * 0.038 * s, -0.072 * s, -0.135 * s)), cen + V((0, -0.094 * s, -0.132 * s))])
    pts = jaw[0] + list(reversed(jaw[1][:-1]))
    P.append(rigid(C.tube('mandible', pts, lambda tt: 0.011 * s, 'a_bone', 6), 'jaw'))
    # the hood: a deep shell open at the face, its tip falling back
    hc = cen + V((0, 0.05, 0.03))

    def hood_push(p, d):
        q = p.copy()
        if d.z > 0.3 and d.y > -0.2:
            q += V((0, 0.12, 0.1)) * (d.z - 0.3) * max(0.0, d.y + 0.2) * 2.0
        # a tall pointed peak, leaning back
        pk = max(0.0, (d.z - 0.3) / 0.7) ** 2.2
        q += V((0, 0.16, 0.36)) * pk
        q -= V((d.x, 0, 0)) * 0.08 * pk
        q += d * 0.012 * noise.noise(p * 9.0)
        if d.y < -0.55:
            q += V((0, -0.06, 0)) * (-(d.y + 0.55))
        return q
    for layer, scale, m in (('out', 1.0, 'a_mantle'), ('in', 0.94, 'a_hood_in')):
        hd = M.sphere_piece('hood_' + layer, hc, (0.27 * scale, 0.3 * scale, 0.3 * scale), m, 26, 16,
                            keep=lambda d: not (d.y < -0.35 and d.z > -0.75 and abs(d.x) < 0.8), push=hood_push)
        names = ['head', 'neck']
        hd.w = []
        for p in hd.v:
            k = max(0.0, min(1.0, (p.z - (hc.z - 0.25)) / 0.25))
            hd.w.append({'head': k, 'neck': 1.0 - k} if k < 0.999 else {'head': 1.0})
        P.append(hd)
    # the beard: thin grey wisps from the chin
    rr = rnd(7)
    chin = cen + V((0, -0.092 * s, -0.14 * s))
    for k in range(11):
        u = (k / 10) * 2 - 1
        b0 = chin + V((u * 0.08, 0.02 * abs(u), 0.02))
        ln = 0.55 + 0.55 * (1 - abs(u)) * rr.uniform(0.7, 1.1)
        pts = []
        for i in range(7):
            t = i / 6
            pts.append(b0 + V((u * 0.06 * t + 0.03 * math.sin(t * 5 + k), -0.08 * t - 0.05 * t * t, -ln * t)))
        pc = ribbon('beard', pts, lambda t: 0.05 * (1 - t) + 0.004, V((1, 0, 0)), 'a_beard', b0 + V((0, 0.4, -0.3)))
        pc.w = []
        for p in pc.v:
            t = max(0.0, min(1.0, (b0.z - p.z) / ln))
            pc.w.append({'jaw': 1.0 - t * 0.6, 'head': 0.0001 + t * 0.6})
        P.append(pc)
    return cen


def build_arm(P, S, s, sd):
    sh, el, wr, kn = arm_pts(s)
    # the bell sleeve: shoulder to past the wrist, the opening hanging low
    n = 28
    rows = []
    axis = [sh + V((0, 0.02, 0.06)), sh.lerp(el, 0.5), el, el.lerp(wr, 0.45), el.lerp(wr, 0.78)]
    rads = [0.18, 0.18, 0.2, 0.26, 0.33]
    for i, (p, r) in enumerate(zip(axis, rads)):
        nxt = axis[min(i + 1, len(axis) - 1)]
        prv = axis[max(i - 1, 0)]
        tdir = (nxt - prv).normalized()
        ref = V((0, 0, 1)) if abs(tdir.z) < 0.9 else V((1, 0, 0))
        nx = (ref - tdir * ref.dot(tdir)).normalized()
        ny = tdir.cross(nx)
        ring = []
        for j in range(n):
            a = TAU * j / n
            f = folds(a, 0.04 + 0.03 * i, 1.1 + s)
            q = p + (nx * math.cos(a) + ny * math.sin(a)) * r * f
            hang = max(0.0, -(q - p).z / max(r, 1e-3))
            q += V((0, 0, -1)) * hang * (0.08 * i) ** 1.0
            if i == len(axis) - 1:
                q += V((0, 0, -0.05)) * abs(math.sin(a * 4 + s)) ** 6 + tdir * 0.03 * noise.noise(q * 6)
            ring.append(q)
        rows.append(ring)
    pc = Piece('sleeve', 'center')
    pc.loft(rows, lambda i, j: 'a_trim' if i == len(axis) - 2 else 'a_robe', closed=True)
    pc.w = []
    for p in pc.v:
        w = env_w(p, ['clav_' + sd, 'uparm_' + sd, 'forearm_' + sd], 3.0, 0.08)
        # the low hanging part follows the sleeve bones
        d_el = (p - el).length
        below = max(0.0, min(1.0, ((el.z - 0.1) - p.z) / 0.5)) * max(0.0, min(1.0, 1.0 - (p - wr).length / 0.6 + 0.4))
        below = min(1.0, below)
        lowness = max(0.0, min(1.0, (el.z - p.z) / 0.9))
        sv = below * 0.75
        if sv > 0.02:
            w = {k: v * (1 - sv) for k, v in w.items()}
            w['sleeve1_' + sd] = w.get('sleeve1_' + sd, 0.0) + sv * (1 - lowness * 0.6)
            w['sleeve2_' + sd] = w.get('sleeve2_' + sd, 0.0) + sv * lowness * 0.6
        pc.w.append(w)
    P.append(pc)
    # forearm bones (radius, ulna) showing at the cuff, then the hand
    hd = (kn - wr).normalized()
    side = hd.cross(V((0, 0, 1))).normalized()
    for off in (0.025, -0.025):
        a = el.lerp(wr, 0.55) + side * off
        b = wr + side * off * 0.8
        P.append(rigid(C.tube('ulna', C.seg_pts(a, b, 5), C.bone_profile(0.02, 0.6), 'a_bone', 7), 'forearm_' + sd))
    # carpals and a palm of dry skin over the metacarpals
    P.append(rigid(C.ellip('carpal', wr + hd * 0.05, (0.045, 0.04, 0.035), 'a_bone', 9, 6), 'hand_' + sd))
    for nm, sp, l1, l2, curl in FINGER_DEF:
        b0, b1 = BONES['%s1_%s' % (nm, sd)]
        _, b2 = BONES['%s2_%s' % (nm, sd)]
        mc0 = wr + hd * 0.06 + V((0, sp * 0.5, 0))
        P.append(rigid(C.tube('meta', C.seg_pts(mc0, b0, 4), C.bone_profile(0.013, 0.5), 'a_bone', 6), 'hand_' + sd))
        P.append(rigid(C.tube('phal', C.seg_pts(b0, b1, 5), lambda t: 0.0125 * (1.0 - 0.3 * t) * (1.0 + 0.45 * math.exp(-((1 - t) / 0.12) ** 2)), 'a_bone', 6), '%s1_%s' % (nm, sd)))
        mid = b1.lerp(b2, 0.55)
        P.append(rigid(C.tube('phal', C.seg_pts(b1, mid, 4), lambda t: 0.0095 * (1.0 - 0.25 * t) * (1.0 + 0.4 * math.exp(-((1 - t) / 0.14) ** 2)), 'a_bone', 6), '%s2_%s' % (nm, sd)))
        tipd = (b2 - mid).normalized()
        P.append(rigid(C.tube('claw', [mid, mid.lerp(b2, 0.5), b2 + tipd * 0.05], lambda t: 0.0085 * (1 - t) + 0.0008, 'a_bone', 6), '%s2_%s' % (nm, sd)))
        if nm in ('index', 'ring'):
            ring_c = b0.lerp(b1, 0.45)
            P.append(rigid(C.tube('ring', [ring_c + (b1 - b0).normalized() * -0.012, ring_c + (b1 - b0).normalized() * 0.012], lambda t: 0.019, 'a_gold', 8), '%s1_%s' % (nm, sd)))
    t0, t1 = BONES['thumb1_' + sd]
    _, t2 = BONES['thumb2_' + sd]
    P.append(rigid(C.tube('thumb', C.seg_pts(t0, t1, 4), C.bone_profile(0.014, 0.5), 'a_bone', 6), 'thumb1_' + sd))
    P.append(rigid(C.tube('thumb', [t1, t1.lerp(t2, 0.5), t2 + (t2 - t1).normalized() * 0.02], lambda t: 0.012 * (1 - t) + 0.002, 'a_bone', 6), 'thumb2_' + sd))
    S['palm_' + sd] = ('hand_' + sd, wr.lerp(kn, 0.6) + V((0, -0.03, -0.04)))
    S['wrist_' + sd] = ('forearm_' + sd, wr)
    return hd


def build_quill(P, S):
    """A giant quill held in the right fist: the shaft through the fingers, a dark feather above, the nib
    (glowing ink) below."""
    sh, el, wr, kn = arm_pts(-1)
    grip = wr.lerp(kn, 0.8) + V((0.0, -0.06, -0.02))
    up = V((-0.25, 0.2, 1.0)).normalized()
    top = grip + up * 1.05
    nib = grip - up * 0.32
    P.append(rigid(cyl('shaft', nib + up * 0.06, top, 0.016, 'a_bone', 8, True, 0.006), 'hand_r'))
    P.append(rigid(cyl('nib', nib, nib + up * 0.08, 0.002, 'a_ink', 8, True, 0.016), 'hand_r'))
    S['quill_tip'] = ('hand_r', nib)
    side = up.cross(V((0, -1, 0))).normalized()
    for sgn, wmax in ((1, 0.15), (-1, 0.09)):
        rows = []
        for i in range(10):
            t = i / 9
            p = grip + up * (0.22 + 0.83 * t)
            w = wmax * math.sin(min(1.0, t * 1.15) * math.pi) ** 0.7 * (1.0 + 0.15 * math.sin(t * 23.0))
            curve = V((0, 0.05, 0)) * math.sin(t * math.pi)
            rows.append([p + curve, p + curve + side * sgn * w + V((0, 0.02, -0.03 * t))])
        pc = Piece('vane', None)
        pc.loft(rows, lambda i, j: 'a_feather', closed=False)
        P.append(rigid(pc, 'hand_r'))


def build_cape(P):
    """A back cape from the shoulders, close to the robe, cut into ragged pointed strips."""
    rr = rnd(3)
    strips = 9
    for k in range(strips):
        u0 = k / strips
        u1 = (k + 1) / strips
        rows = []
        n = 12
        ln = rr.uniform(0.78, 1.0)
        for i in range(n + 1):
            t = i / n
            z = 3.14 - (3.14 - 0.55) * t * ln
            y = 0.3 + 0.32 * t ** 0.8
            half = 0.36 + 0.12 * t
            row = []
            for uu in (u0, u1):
                x = (uu * 2 - 1) * half
                yy = y + 0.12 * (1 - (uu * 2 - 1) ** 2) * (1 - t) + 0.04 * math.sin(uu * 17 + t * 3)
                zz = z
                if i == n:
                    zz += rr.uniform(-0.05, 0.12)
                row.append(V((x, yy, zz)))
            if i == n:
                # a ragged point
                wd = row[1].x - row[0].x
                row[0].x += wd * 0.42
                row[1].x -= wd * 0.42
            if t > 0.45:
                gap = (t - 0.45) * 0.07
                row[0].x += gap
                row[1].x -= gap
            rows.append(row)
        pc = Piece('cape', V((0, -1.0, 1.8)))
        pc.loft(rows, lambda i, j: 'a_robe', closed=False)
        pc.w = [env_w(p, ['chest', 'cape1', 'cape2', 'cape3'], 3.0, 0.1) for p in pc.v]
        P.append(pc)


def build_stole(P):
    """Two strips hanging from the neck down the front, written with glowing runes."""
    for s, sd in ((1, 'l'), (-1, 'r')):
        sp = stole_pts(s)
        pts = []
        for i in range(10):
            t = i / 9
            if t < 0.5:
                p = sp[0].lerp(sp[1], t * 2)
            else:
                p = sp[1].lerp(sp[2], (t - 0.5) * 2)
            # lie on the robe: push out in front of the torso
            c, _ = torso_center(p.z)
            p = p + V((0, -0.06, 0))
            pts.append(p)
        rows = []
        for i, p in enumerate(pts):
            w = 0.2 + 0.03 * (i / 9)
            rows.append([p + V((-w * 0.5, 0, 0)), p + V((-w * 0.18, 0, 0)), p + V((w * 0.18, 0, 0)), p + V((w * 0.5, 0, 0))])
        last = rows[-1]
        rows.append([last[0] + V((0, 0, -0.03)), last[1] + V((0.0, 0, -0.1)), last[2] + V((0, 0, -0.1)), last[3] + V((0, 0, -0.03))])
        pc = Piece('stole', V((0, 0.5, 2.4)))
        pc.loft(rows, lambda i, j: 'a_rune' if j == 1 and 0 < i < 10 else 'a_parch', closed=False)
        pc.w = [env_w(p, ['chest', 'stole1_' + sd, 'stole2_' + sd], 3.0, 0.08) for p in pc.v]
        P.append(pc)


def build_belt(P, S):
    """A belt of chain links with hanging books, a scroll case and keys."""
    z = 1.9
    n = 30
    for k in range(n):
        a = TAU * k / n
        p = V((math.sin(a) * 0.475, -math.cos(a) * 0.415 + 0.03, z + 0.015 * math.sin(a * 3)))
        tang = V((math.cos(a) * 0.475, math.sin(a) * 0.415, 0)).normalized()
        link = Piece('link', 'center')
        rows = []
        for i in range(8):
            b = TAU * i / 8
            c = p + tang * math.cos(b) * 0.05 + (V((0, 0, 1)) if k % 2 == 0 else V((math.sin(a), -math.cos(a), 0))) * math.sin(b) * 0.032
            ring = []
            for j in range(5):
                g = TAU * j / 5
                dd = (c - p).normalized()
                nrm = dd.cross(tang.cross(dd) if k % 2 == 0 else tang).normalized()
                ring.append(c + dd * math.cos(g) * 0.011 + tang.cross(dd).normalized() * math.sin(g) * 0.011)
            rows.append(ring)
        rows.append(rows[0])
        link.loft(rows, lambda i, j: 'a_iron', closed=True)
        P.append(rigid(link, 'pelvis'))
    # hanging books (two), a scroll case, a key ring
    for (ang, sz, col) in ((1.25, (0.16, 0.05, 0.22), 'a_leather'), (1.75, (0.13, 0.045, 0.18), 'a_leather')):
        p = V((math.sin(ang) * 0.53, -math.cos(ang) * 0.47, z - 0.22))
        bk = Piece('hbook', 'center')
        x, y, zz = sz
        cs = [V((sx * x * 0.5, sy * y * 0.5, sz2 * zz * 0.5)) for sz2 in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
        rot = Matrix.Rotation(ang, 3, 'Z') @ Matrix.Rotation(0.15, 3, 'Y')
        ids = [bk.add_v(p + rot @ c) for c in cs]
        quads = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
        for qi, q in enumerate(quads):
            bk.face([ids[i] for i in q], [(0, 0), (x, 0), (x, zz), (0, zz)], col if qi not in (4,) else 'a_page')
        P.append(rigid(bk, 'pelvis'))
        P.append(rigid(cyl('strap', V((math.sin(ang) * 0.5, -math.cos(ang) * 0.45, z)), p + V((0, 0, zz * 0.5)), 0.008, 'a_iron', 5), 'pelvis'))
    a2 = -1.4
    p2 = V((math.sin(a2) * 0.55, -math.cos(a2) * 0.47, z - 0.28))
    P.append(rigid(cyl('scroll', p2 + V((0, 0, 0.22)), p2 - V((0, 0, 0.2)), 0.055, 'a_leather', 10), 'pelvis'))
    P.append(rigid(cyl('scap', p2 + V((0, 0, 0.22)), p2 + V((0, 0, 0.26)), 0.06, 'a_gold', 10), 'pelvis'))
    P.append(rigid(cyl('scap', p2 - V((0, 0, 0.2)), p2 - V((0, 0, 0.24)), 0.06, 'a_gold', 10), 'pelvis'))
    S['chain_l'] = ('pelvis', V((0.42, -0.32, z - 0.02)))
    S['chain_r'] = ('pelvis', V((-0.42, -0.32, z - 0.02)))


def build_candles(P, S):
    """Candle stubs melted onto the shoulders (their flames are made in Godot)."""
    rr = rnd(11)
    spots = [(1, 0.4, -0.38, 0.36), (1, 0.52, -0.28, 0.24), (1, 0.3, -0.2, 0.2), (-1, 0.44, -0.32, 0.3), (-1, 0.55, -0.22, 0.18)]
    for k, (s, x, y, h) in enumerate(spots):
        sd = 'l' if s > 0 else 'r'
        base = V((x * s, y, mantle_top(x * s, y) - 0.02))
        r = rr.uniform(0.045, 0.065)
        top = base + V((rr.uniform(-0.02, 0.02), rr.uniform(-0.02, 0.02), h))

        def jit(q, d, t, r=r, k=k):
            return d * r * 0.12 * noise.noise(q * 18 + V((k, 0, 0)))
        body = C.tube('candle', C.seg_pts(base, top, 6), lambda t: r * (1.0 + 0.25 * (1 - t) ** 3), 'a_wax', n=10, jitter=jit)
        P.append(rigid(body, 'clav_' + sd))
        # wax drips down the side
        for j in range(3):
            a = rr.uniform(0, TAU)
            d = V((math.cos(a), math.sin(a), 0))
            p0 = top + d * r * 0.95 + V((0, 0, -0.01))
            p1 = p0 + V((0, 0, -rr.uniform(0.06, 0.16))) + d * 0.01
            P.append(rigid(C.tube('drip', [p0, p0.lerp(p1, 0.5), p1], lambda t: 0.014 * (1 - t * 0.4), 'a_wax', 6), 'clav_' + sd))
        P.append(rigid(cyl('wick', top, top + V((0, 0, 0.035)), 0.005, 'a_wick', 5), 'clav_' + sd))
        S['candle%d' % k] = ('clav_' + sd, top + V((0, 0, 0.07)))
    # a pool of melted wax on each shoulder
    for s, sd in ((1, 'l'), (-1, 'r')):
        P.append(rigid(C.ellip('waxpool', V((0.43 * s, -0.3, mantle_top(0.43 * s, -0.3))), (0.17, 0.13, 0.035), 'a_wax', 12, 6), 'clav_' + sd))


# ---------------------------------------------------------------- the body
TATTER_N = 11   # wisps around the robe (archivist.gdshader cuts them; the inner robe's sit between the outer's)


def sway_colors(ob):
    """Vertex color red: how much the shader's wind moves this vertex (0 on the body, 1 at the hems).
    On the robe: green = how far down the robe (0 waist .. 1 the wisp tips), blue / alpha = the angle around
    it as 0.5 + 0.5 cos / sin (smooth across the seam), for the shader's tattered hem."""
    me = ob.data
    names = {g.index: g.name for g in ob.vertex_groups}
    if 'Col' in me.color_attributes:
        me.color_attributes.remove(me.color_attributes['Col'])
    col = me.color_attributes.new('Col', 'FLOAT_COLOR', 'POINT')
    mats = [m.name for m in me.materials]
    vmat = [None] * len(me.vertices)
    for p in me.polygons:
        for vi in p.vertices:
            vmat[vi] = mats[p.material_index]
    for v in me.vertices:
        sw = 0.0
        for g in v.groups:
            nm = names[g.group]
            if nm.startswith('skirt'):
                sw += g.weight * (0.25 + 0.75 * int(nm[-1]) / 3.0)
            elif nm.startswith('cape'):
                sw += g.weight * int(nm[-1]) / 3.0
            elif nm.startswith('sleeve'):
                sw += g.weight * (0.5 + 0.5 * int(nm[6]) / 2.0)
            elif nm.startswith('stole'):
                sw += g.weight * 0.35 * int(nm[5])
        m = vmat[v.index]
        if m == 'a_beard':
            sw = max(sw, min(1.0, (3.4 - v.co.z) / 0.9))
        if m == 'a_mantle' and v.co.z < 2.85:
            sw = max(sw, 0.25)
        if m in ('a_bone', 'a_gold', 'a_iron', 'a_wax', 'a_wick', 'a_eye', 'a_ink', 'a_leather', 'a_feather'):
            sw = 0.0
        g, b, al = 0.0, 0.5, 0.5
        if m in ('a_robe', 'a_robe_in') and any(names[gr.group].startswith('skirt') for gr in v.groups):
            g = max(0.0, min(1.0, (SKIRT_TOP - v.co.z) / (SKIRT_TOP - SKIRT_HEM)))
            a = math.atan2(v.co.x, -(v.co.y - 0.03)) + (math.pi / TATTER_N if m == 'a_robe_in' else 0.0)
            b, al = 0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)
        col.data[v.index].color = (min(1.0, sw), g, b, al)
    me.color_attributes.active_color = col


def build_body():
    BZ.reset()
    arm = make_armature()
    P = []
    S = {}
    build_skirts(P)
    build_torso(P)
    build_mantle(P)
    build_collar(P)
    build_head(P, S)
    for s, sd in ((1, 'l'), (-1, 'r')):
        build_arm(P, S, s, sd)
    build_quill(P, S)
    build_cape(P)
    build_stole(P)
    build_belt(P, S)
    build_candles(P, S)
    objs = []
    for pc in P:
        ob = pc.build(None)
        for k in set(k for d in pc.w for k in d):
            if k not in ob.vertex_groups:
                ob.vertex_groups.new(name=k)
        for i, d in enumerate(pc.w):
            t = sum(d.values()) or 1.0
            for k, v in d.items():
                if v / t > 1e-3:
                    ob.vertex_groups[k].add([i], v / t, 'REPLACE')
        objs.append(ob)
    BZ.select_only(*objs, active=objs[0])
    bpy.ops.object.join()
    body = bpy.context.active_object
    body.name = 'archivist'
    body.data.name = 'archivist'
    # merge the material slots that join made per piece
    me = body.data
    uniq = []
    remap = []
    for m in me.materials:
        nm = m.name.split('.')[0]
        if nm not in uniq:
            uniq.append(nm)
        remap.append(uniq.index(nm))
    idx = [remap[p.material_index] for p in me.polygons]
    me.materials.clear()
    for nm in uniq:
        me.materials.append(M.mat(nm))
    me.polygons.foreach_set('material_index', idx)
    me.update()
    BZ.select_only(body)
    bpy.ops.object.vertex_group_limit_total(limit=4)
    bpy.ops.object.vertex_group_normalize_all(lock_active=False)
    for p in me.polygons:
        p.use_smooth = True
    sway_colors(body)
    body.parent = arm
    mod = body.modifiers.new('Armature', 'ARMATURE')
    mod.object = arm
    print('TRIS archivist', sum(len(p.vertices) - 2 for p in me.polygons), 'BONES', len(arm.data.bones))
    return body, arm, S


def export_glb(name, skins=True):
    os.makedirs(OUT, exist_ok=True)
    for o in bpy.data.objects:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + '.glb'), export_format='GLB', export_image_format='NONE',
                              export_animations=False, export_skins=skins, export_apply=False, export_yup=True,
                              export_def_bones=False, export_influence_nb=4, export_morph=False,
                              export_vertex_color='ACTIVE', export_all_vertex_colors=False)
    print('WROTE', name)


def write_sockets(S):
    out = {}
    for k, (bone, p) in S.items():
        out[k] = {'bone': bone, 'pos': [round(p.x, 4), round(p.z, 4), round(-p.y, 4)]}
    with open(os.path.join(OUT, 'archivist_sockets.json'), 'w') as f:
        json.dump(out, f, indent=1, sort_keys=True)
    print('WROTE sockets', len(out))


# ---------------------------------------------------------------- the grimoire
BOOK_W = 1.0
BOOK_H = 1.32


def box_piece(name, x0, x1, y0, y1, z0, z1, m, side_m=None, bev=0.0):
    pc = Piece(name, 'center')
    cs = [V((x, y, z)) for z in (z0, z1) for y in (y0, y1) for x in (x0, x1)]
    ids = [pc.add_v(c) for c in cs]
    quads = [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]
    for qi, q in enumerate(quads):
        pts = [pc.v[ids[i]] for i in q]
        uv = [(p.x + p.y, p.z) for p in pts] if qi >= 2 else [(p.x, p.y) for p in pts]
        mm = m if (side_m is None or qi in (0, 1)) else side_m
        pc.face([ids[i] for i in q], uv, mm)
    return pc


def obj_of(pcs, name):
    obs = [pc.build(None) for pc in pcs]
    BZ.select_only(*obs, active=obs[0])
    if len(obs) > 1:
        bpy.ops.object.join()
    ob = bpy.context.active_object
    ob.name = name
    ob.data.name = name
    for p in ob.data.polygons:
        p.use_smooth = False
    return ob


def build_book():
    BZ.reset()
    W, H = BOOK_W, BOOK_H
    T = 0.05            # cover thickness
    PT = 0.15           # page block thickness
    covers = {}
    for s, nm in ((-1, 'cover_l'), (1, 'cover_r')):
        x0, x1 = (min(0.0, s * W), max(0.0, s * W))
        pcs = [box_piece('cv', x0, x1, 0.0, T, -H * 0.5, H * 0.5, 'a_leather')]
        # gold corners and an edge band
        for cz in (-1, 1):
            cx = s * W
            pcs.append(box_piece('corner', min(cx, cx - s * 0.16), max(cx, cx - s * 0.16), -0.006, T + 0.012,
                                 cz * H * 0.5 - (0.16 if cz > 0 else 0.0), cz * H * 0.5 + (0.0 if cz > 0 else 0.16), 'a_gold'))
        # raised bosses on the outside (the back, +Y in Blender = -Z in Godot)
        for bx, bz in ((0.25, 0.4), (0.75, 0.4), (0.25, -0.4), (0.75, -0.4)):
            pcs.append(C.ellip('boss', V((s * bx * W, T + 0.01, bz * H * 0.8)), (0.045, 0.03, 0.045), 'a_gold', 10, 6))
        if s > 0:
            # the front cover's sigil: an eye in a ring of gold, its iris a rune
            c = V((0.5 * W, T + 0.012, 0.0))
            ring = C.tube('sring', [c + V((math.cos(a) * 0.22, 0, math.sin(a) * 0.22)) for a in [TAU * k / 24 for k in range(25)]],
                          lambda t: 0.018, 'a_gold', n=6, caps=False)
            pcs.append(ring)
            eye = Piece('eye', c + V((0, -0.5, 0)))
            pts = []
            for k in range(16):
                a = TAU * k / 16
                pts.append(c + V((math.cos(a) * 0.15, 0.012, math.sin(a) * 0.06 * (1.0 if k < 8 else 1.0))))
            cid = eye.add_v(c + V((0, 0.02, 0)))
            ids = [eye.add_v(p) for p in pts]
            for k in range(16):
                eye.face([cid, ids[k], ids[(k + 1) % 16]], [(0.5, 0.5), (0, 0), (1, 0)], 'a_rune')
            pcs.append(eye)
            # the clasp tongue reaching past the edge
            pcs.append(box_piece('clasp', W - 0.02, W + 0.14, -0.02, T + 0.02, -0.07, 0.07, 'a_gold'))
        # the page block (child of the cover so it closes with it)
        bx0, bx1 = (min(-0.02 * s, s * (W - 0.035)), max(-0.02 * s, s * (W - 0.035)))
        blk = box_piece('block', bx0, bx1, -PT, 0.0, -H * 0.5 + 0.035, H * 0.5 - 0.035, 'a_page', 'a_page')
        ob = obj_of(pcs, nm)
        bo = obj_of([blk], 'block_' + nm[-1])
        bo.parent = ob
        covers[nm] = ob
    # the spine: a rounded back with raised bands
    sp = Piece('spine', V((0, -1, 0)))
    rows = []
    for i in range(9):
        z = -H * 0.5 + H * i / 8
        row = []
        for j in range(9):
            a = math.pi * j / 8
            r = 0.1 + (0.012 if i in (2, 4, 6) else 0.0)
            row.append(V((math.cos(a) * r, T + math.sin(a) * r * 0.55, z)))
        rows.append(row)
    sp.loft(rows, lambda i, j: 'a_leather', closed=False)
    spo = obj_of([sp], 'spine')
    for p in spo.data.polygons:
        p.use_smooth = True
    export_glb('archivist_book', skins=False)


# ---------------------------------------------------------------- preview (Cycles, for checking shapes)
PREVIEW_COLORS = {'a_eye': (0.5, 0.95, 1.0, 30.0), 'a_rune': (0.3, 0.9, 1.0, 6.0), 'a_ink': (0.3, 0.9, 1.0, 12.0)}


def preview(path, view):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 20
    sc.render.resolution_x = 640
    sc.render.resolution_y = 800
    w = bpy.data.worlds.new('w')
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes['Background'].inputs['Color'].default_value = (0.02, 0.022, 0.03, 1)
    w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
    for m in bpy.data.materials:
        if m.name in PREVIEW_COLORS and m.use_nodes:
            r, g, b, e = PREVIEW_COLORS[m.name]
            bs = m.node_tree.nodes.get('Principled BSDF')
            bs.inputs['Emission Color'].default_value = (r, g, b, 1)
            bs.inputs['Emission Strength'].default_value = e
    for nm, loc, en, col in (('key', (3.5, -4.5, 5.0), 1800, (1.0, 0.75, 0.5)), ('rim', (-3.0, 4.0, 5.5), 1600, (0.5, 0.7, 1.0)),
                             ('fill', (-4.0, -3.0, 2.0), 400, (1.0, 0.9, 0.8))):
        L = bpy.data.lights.new(nm, 'POINT')
        L.energy = en
        L.color = col
        L.shadow_soft_size = 0.6
        o = bpy.data.objects.new(nm, L)
        sc.collection.objects.link(o)
        o.location = loc
    t = V((0, -0.4, 2.3))
    if view == 'side':
        cam_pos = V((7.5, -2.5, 2.8))
    elif view == 'back':
        cam_pos = V((-2.5, 7.5, 3.0))
    else:
        cam_pos = V((2.4, -7.6, 2.6))
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
    cam.data.lens = 40
    sc.collection.objects.link(cam)
    cam.location = cam_pos
    cam.rotation_euler = (t - cam_pos).to_track_quat('-Z', 'Y').to_euler()
    sc.camera = cam
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


body, arm, S = build_body()
if PREVIEW:
    preview(PREVIEW, PREVIEW_VIEW)
else:
    write_sockets(S)
    export_glb('archivist')
    build_book()
