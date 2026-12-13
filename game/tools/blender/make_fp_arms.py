# Blender (headless): the first-person arms (own work, CC0). One skinned arm per side: a leather glove
# with real fingers (three bones each, a thumb on its own base), welted seams on the back of the hand and
# along the fingers, a gauntlet cuff with a strap and a brass buckle, and the robe's bell sleeve with folds
# and a trim band (its hem on its own bone, so Godot can swing it).
# The glove is built from overlapping closed shapes (palm, thenar, fingers, wrist), fused by a voxel remesh,
# smoothed and thinned, then weighted to the bones by distance along each finger (joints blend over a few mm).
# Design space is Godot's (+Y up, the arm points along -Z, palm down, the right thumb toward -X); the
# exporter's Y-up conversion is undone at point creation, so Godot gets exactly these coordinates.
# Materials are names only (Godot swaps them in FPArm): c_glove, c_glove_dark, c_seam, c_brass, c_robe, c_robe_trim.
# Output: assets/models/fp/fp_arm_r.glb, fp_arm_l.glb.
# Run: blender -b -P game/tools/blender/make_fp_arms.py [-- --preview DIR]
import bpy, bmesh, math, os, sys
from mathutils import Vector, Matrix, Quaternion
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
OUT = os.path.join(ROOT, 'assets', 'models', 'fp')
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
PREVIEW = ARGS[ARGS.index('--preview') + 1] if '--preview' in ARGS else None
TAU = math.pi * 2.0

# ---------------------------------------------------------------- the hand, in design space (right hand)
# MCP (knuckle) joint centres, the finger's yaw (+ toward the thumb), phalanx lengths, radii at base and tip.
FINGERS = {
    'index': dict(mcp=(-0.0285, 0.0015, -0.086), yaw=0.07, L=(0.043, 0.026, 0.021), r=(0.0099, 0.0084)),
    'middle': dict(mcp=(-0.0090, 0.0035, -0.0905), yaw=0.0, L=(0.047, 0.029, 0.022), r=(0.0103, 0.0087)),
    'ring': dict(mcp=(0.0105, 0.0015, -0.0865), yaw=-0.06, L=(0.044, 0.028, 0.021), r=(0.0097, 0.0082)),
    'pinky': dict(mcp=(0.0280, -0.0025, -0.0775), yaw=-0.16, L=(0.034, 0.021, 0.019), r=(0.0086, 0.0072)),
}
# thumb: base (CMC) inside the palm near the wrist, pointing forward, out and a little down; the nail faces out
THUMB = dict(cmc=(-0.020, -0.010, -0.016), dir=(-0.62, -0.22, -0.75), L=(0.046, 0.032, 0.028), r=(0.0122, 0.0094),
             nail=(-0.62, 0.72, -0.3))
ARM_L = (0.29, 0.265)     # upper arm, forearm
SLEEVE_HEM = 0.05         # z of the sleeve's hem (behind the wrist)


def V(*a):
    return Vector(a[0] if len(a) == 1 else a)


def finger_dir(f):
    a = f['yaw']
    return V(-math.sin(a), -0.035, -math.cos(a)).normalized()


def chain(name):
    """Joint points of a finger or the thumb (base .. tip), design space."""
    if name == 'thumb':
        p = V(THUMB['cmc'])
        d = V(THUMB['dir']).normalized()
        pts = [p]
        for L in THUMB['L']:
            p = p + d * L
            pts.append(p)
        return pts
    f = FINGERS[name]
    p = V(f['mcp'])
    d = finger_dir(f)
    pts = [p]
    for L in f['L']:
        p = p + d * L
        pts.append(p)
    return pts


def radii(name):
    return THUMB['r'] if name == 'thumb' else FINGERS[name]['r']


# ---------------------------------------------------------------- mesh pieces
class Piece:
    def __init__(self, name):
        self.name = name
        self.v = []
        self.f = []
        self.m = []

    def add(self, p):
        self.v.append(Vector(p))
        return len(self.v) - 1

    def loft(self, rings, mat, closed=True, flip=False):
        ids = [[self.add(p) for p in r] for r in rings]
        n = len(rings[0])
        cols = n if closed else n - 1
        for i in range(len(rings) - 1):
            for j in range(cols):
                j2 = (j + 1) % n
                q = [ids[i][j], ids[i][j2], ids[i + 1][j2], ids[i + 1][j]]
                if flip:
                    q.reverse()
                self.f.append(q)
                self.m.append(mat(i, j) if callable(mat) else mat)
        return ids

    def cap(self, ring, center, mat, flip=False):
        c = self.add(center)
        n = len(ring)
        for j in range(n):
            q = [ring[j], ring[(j + 1) % n], c]
            if flip:
                q.reverse()
            self.f.append(q)
            self.m.append(mat)

    def obj(self, mirror):
        """A Blender object (design space -> Blender: x, -z, y; mirrored in x for the left arm)."""
        me = bpy.data.meshes.new(self.name)
        s = -1.0 if mirror else 1.0
        faces = [list(reversed(f)) if mirror else f for f in self.f]
        me.from_pydata([(p.x * s, -p.z, p.y) for p in self.v], [], faces)
        me.update()
        names = []
        for m in self.m:
            if m not in names:
                names.append(m)
        for nm in names:
            me.materials.append(material(nm))
        for i, poly in enumerate(me.polygons):
            poly.material_index = names.index(self.m[i])
            poly.use_smooth = True
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def frame(d, up=V(0, 1, 0)):
    """Two unit vectors across direction d (x across, y toward up)."""
    d = d.normalized()
    x = up.cross(d)
    if x.length < 1e-4:
        x = V(1, 0, 0).cross(d)
    x.normalize()
    y = d.cross(x).normalized()
    return x, y


def tube(pc, pts, rad_fn, mat, n=20, up=V(0, 1, 0), caps=(True, True), squash=(1.0, 1.0), bulge=None):
    """A closed tube through the points with radius rad_fn(t) (t 0..1 along), rounded caps."""
    rings = []
    total = sum((pts[k + 1] - pts[k]).length for k in range(len(pts) - 1))
    acc = 0.0
    samples = []
    for k in range(len(pts) - 1):
        a, b = pts[k], pts[k + 1]
        seg = (b - a).length
        m = max(2, int(seg / 0.003))
        for i in range(m if k < len(pts) - 2 else m + 1):
            t = i / m
            samples.append((a.lerp(b, t), (acc + seg * t) / total, (b - a).normalized()))
        acc += seg
    for p, t, d in samples:
        x, y = frame(d, up)
        r = rad_fn(t)
        ring = []
        for j in range(n):
            a = TAU * j / n
            ca, sa = math.cos(a), math.sin(a)
            ry = r * (squash[0] if sa > 0 else squash[1])
            rr = r * 1.06
            extra = bulge(t, a) if bulge else 0.0
            ring.append(p + x * (ca * (rr + extra)) + y * (sa * (ry + extra)))
        rings.append(ring)
    # rounded ends: shrink rings onto a half sphere
    def end_rings(p, d, r, sgn):
        x, y = frame(d, up)
        out = []
        for k in range(1, 5):
            th = k / 5 * math.pi / 2
            c = p + d * (sgn * math.sin(th) * r * 0.95)
            rr = math.cos(th)
            out.append([c + x * (math.cos(TAU * j / n) * r * 1.06 * rr) + y * (math.sin(TAU * j / n) * r * rr * (squash[0] if math.sin(TAU * j / n) > 0 else squash[1])) for j in range(n)])
        return out, p + d * (sgn * r * 0.95)
    if caps[1]:
        p, t, d = samples[-1]
        ex, tip = end_rings(p, d, rad_fn(1.0), 1.0)
        rings += ex
    if caps[0]:
        p, t, d = samples[0]
        ex, tip0 = end_rings(p, d, rad_fn(0.0), -1.0)
        rings = list(reversed(ex)) + rings
    ids = pc.loft(rings, mat)
    if caps[1]:
        pc.cap(ids[-1], tip, mat)
    if caps[0]:
        pc.cap(ids[0], tip0, mat, flip=True)
    return ids


def ellipsoid(pc, c, axes, radii_, mat, seg=20, rings=12):
    """axes: three unit vectors; radii_ along them."""
    grid = []
    for i in range(rings + 1):
        th = math.pi * i / rings
        row = []
        for j in range(seg):
            ph = TAU * j / seg
            d = (axes[0] * (math.sin(th) * math.cos(ph) * radii_[0]) + axes[1] * (math.sin(th) * math.sin(ph) * radii_[1])
                 + axes[2] * (math.cos(th) * radii_[2]))
            row.append(c + d)
        grid.append(row)
    ids = [[pc.add(p) for p in r] for r in grid]
    for i in range(rings):
        for j in range(seg):
            j2 = (j + 1) % seg
            pc.f.append([ids[i][j], ids[i + 1][j], ids[i + 1][j2], ids[i][j2]])
            pc.m.append(mat)


# ---------------------------------------------------------------- materials (preview colors only)
_mats = {}
PREV = {'c_glove': (0.32, 0.2, 0.12), 'c_glove_dark': (0.16, 0.1, 0.06), 'c_seam': (0.1, 0.06, 0.04),
        'c_brass': (0.85, 0.62, 0.3), 'c_robe': (0.3, 0.2, 0.55), 'c_robe_trim': (0.85, 0.65, 0.3)}


def material(name):
    if name in _mats:
        return _mats[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value = (*PREV[name], 1)
    m.diffuse_color = (*PREV[name], 1)
    _mats[name] = m
    return m


# ---------------------------------------------------------------- the glove (fused)
def palm_ring(z_s, s, n=28):
    """A ring of the palm at s (0 wrist .. 1 knuckles): a rounded box, the back a little arched."""
    w = 0.058 + 0.031 * math.sin(min(1.0, s * 1.15) * math.pi / 2)
    up = 0.0135 - 0.002 * s
    dn = 0.0165 - 0.003 * s
    # the end rounds over toward the knuckles (no ledge where the fingers start)
    if s > 0.72:
        k = math.sqrt(max(0.0, 1.0 - ((s - 0.72) / 0.3) ** 2))
        up *= 0.45 + 0.55 * k
        dn *= 0.45 + 0.55 * k
        w *= 0.93 + 0.07 * k
    cx = -0.001 + 0.001 * s
    pts = []
    for j in range(n):
        a = TAU * j / n
        ca, sa = math.cos(a), math.sin(a)
        e = 2.0 / 2.25
        x = math.copysign(abs(ca) ** e, ca) * w / 2
        y = math.copysign(abs(sa) ** e, sa) * (up if sa > 0 else dn)
        # the back arches (higher over the middle knuckles), the palm hollows a little
        y += (0.003 * (1 - (2 * x / w) ** 2)) if sa > 0 else (0.002 * (1 - (2 * x / w) ** 2))
        # the knuckle line slants: the little finger side ends shorter
        zz = z_s(x)
        pts.append(V(cx + x, y + 0.0005, zz))
    return pts


def build_glove():
    pc = Piece('glove')
    # palm: lofted from the wrist to the knuckle line (slanted to follow the MCP joints)
    xs = [FINGERS[k]['mcp'][0] for k in ('index', 'middle', 'ring', 'pinky')]
    zs = [FINGERS[k]['mcp'][2] for k in ('index', 'middle', 'ring', 'pinky')]

    def knuckle_z(x):
        if x <= xs[0]:
            return zs[0]
        for k in range(3):
            if x <= xs[k + 1]:
                t = (x - xs[k]) / (xs[k + 1] - xs[k])
                return zs[k] + (zs[k + 1] - zs[k]) * t
        return zs[3] + (x - xs[3]) * 0.4
    rings = []
    for i in range(15):
        s = i / 14
        rings.append(palm_ring(lambda x, s=s: 0.004 + (knuckle_z(x) + 0.006 - 0.004) * s, s))
    ids = pc.loft(rings, 'c_glove')
    pc.cap(ids[0], sum(rings[0], Vector()) / len(rings[0]), 'c_glove', flip=True)
    pc.cap(ids[-1], sum(rings[-1], Vector()) / len(rings[-1]), 'c_glove')
    # fingers: from a little inside the palm to the rounded tip; joints a touch thicker, pads below
    for name in FINGERS:
        pts = chain(name)
        r0, r1 = radii(name)
        L = sum(FINGERS[name]['L'])
        d = (pts[1] - pts[0]).normalized()
        start = pts[0] - d * 0.02
        j1 = FINGERS[name]['L'][0] / L
        j2 = (FINGERS[name]['L'][0] + FINGERS[name]['L'][1]) / L

        def rad(t, r0=r0, r1=r1, j1=j1, j2=j2):
            r = r0 + (r1 - r0) * t
            r *= 1.0 + 0.07 * math.exp(-((t - j1) / 0.05) ** 2) + 0.05 * math.exp(-((t - j2) / 0.05) ** 2)
            r *= 1.0 - 0.06 * math.exp(-((t - (j1 + j2) / 2) / 0.07) ** 2)
            return r

        def bump(t, a, j1=j1):
            # knuckle on the back at the base (a = pi/2 is the back), pads on the palm side
            k = max(0.0, math.sin(a)) ** 3 * 0.0018 * math.exp(-((t - 0.0) / 0.06) ** 2)
            pad = max(0.0, -math.sin(a)) ** 2 * 0.0008
            return k + pad
        tube(pc, [start, pts[1], pts[2], pts[3]], rad, 'c_glove', squash=(0.9, 0.97), bulge=bump)
        # the knuckle itself, on the back of the hand
        ellipsoid(pc, pts[0] + V(0, 0.004, 0.002), (V(1, 0, 0), V(0, 0, 1), V(0, 1, 0)), (r0 * 0.95, r0 * 1.0, r0 * 0.75), 'c_glove', 14, 8)
    # thumb, with the thenar mound along its first bone
    tp = chain('thumb')
    nail = V(THUMB['nail']).normalized()
    r0, r1 = radii('thumb')
    tube(pc, [tp[0] + (tp[0] - tp[1]).normalized() * 0.004, tp[1], tp[2], tp[3]],
         lambda t: (r0 * 1.25 + (r1 - r0 * 1.25) * min(1.0, t * 1.6)) if t < 0.35 else r0 + (r1 - r0) * t,
         'c_glove', up=nail, squash=(0.85, 1.0))
    d = (tp[1] - tp[0]).normalized()
    x, y = frame(d, nail)
    ellipsoid(pc, tp[0].lerp(tp[1], 0.45) - y * 0.004 + x * 0.004, (x, y, d), (0.0155, 0.0135, 0.031), 'c_glove')
    # hypothenar (little finger side of the palm)
    ellipsoid(pc, V(0.025, -0.0095, -0.042), (V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)), (0.012, 0.0095, 0.03), 'c_glove')
    # wrist, running into the cuff
    tube(pc, [V(0, 0.0, -0.02), V(0, -0.001, 0.06)], lambda t: 0.0255, 'c_glove', squash=(0.86, 0.9), caps=(True, True))
    ob = pc.obj(False)
    return ob


def fuse(ob, voxel=0.00075, tris=9000):
    bpy.context.view_layer.objects.active = ob
    for o in bpy.data.objects:
        o.select_set(o == ob)
    m = ob.modifiers.new('rm', 'REMESH')
    m.mode = 'VOXEL'
    m.voxel_size = voxel
    m.use_smooth_shade = True
    bpy.ops.object.modifier_apply(modifier='rm')
    m = ob.modifiers.new('sm', 'SMOOTH')
    m.factor = 0.55
    m.iterations = 10
    bpy.ops.object.modifier_apply(modifier='sm')
    n = len(ob.data.polygons)
    m = ob.modifiers.new('dec', 'DECIMATE')
    m.ratio = min(1.0, tris / max(1, n * 2))
    bpy.ops.object.modifier_apply(modifier='dec')
    me = ob.data
    me.materials.clear()
    me.materials.append(material('c_glove'))
    for p in me.polygons:
        p.use_smooth = True
        p.material_index = 0
    print('GLOVE TRIS', sum(len(p.vertices) - 2 for p in me.polygons))


# ---------------------------------------------------------------- weights
def smoothstep(a, b, x):
    t = max(0.0, min(1.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def seg_proj(p, a, b):
    ab = b - a
    t = (p - a).dot(ab) / ab.length_squared
    return t, (a + ab * max(0.0, min(1.0, t)) - p).length


def chain_weights(p, name, side):
    """(distance to the chain's surface, {bone: weight}) for a design-space point."""
    pts = chain(name)
    r0, r1 = radii(name)
    total = sum((pts[k + 1] - pts[k]).length for k in range(3))
    best = None
    s = 0.0
    acc = 0.0
    for k in range(3):
        t, dist = seg_proj(p, pts[k], pts[k + 1])
        L = (pts[k + 1] - pts[k]).length
        rr = r0 + (r1 - r0) * (acc + L * max(0, min(1, t))) / total
        if best is None or dist - rr < best[0]:
            best = (dist - rr, acc + L * t)
        acc += L
    d, s = best
    Ls = THUMB['L'] if name == 'thumb' else FINGERS[name]['L']
    J = [0.0, Ls[0], Ls[0] + Ls[1]]
    h = 0.0065 if name != 'thumb' else 0.009
    w1 = smoothstep(J[0] - h, J[0] + h * 0.6, s)       # hand -> 01
    w2 = smoothstep(J[1] - h, J[1] + h, s)             # 01 -> 02
    w3 = smoothstep(J[2] - h, J[2] + h, s)             # 02 -> 03
    b = lambda i: '%s_0%d_%s' % (name, i, side)
    out = {'hand_' + side: 1 - w1, b(1): w1 * (1 - w2), b(2): w2 * (1 - w3), b(3): w3}
    if name == 'thumb':
        # the thumb's first bone carries the thenar mound with the hand
        out = {'hand_' + side: (1 - w1) * 0.5, b(1): w1 * (1 - w2) + (1 - w1) * 0.5, b(2): w2 * (1 - w3), b(3): w3}
    return d, out


def glove_weights(p, side):
    best_d = 9.0
    best_w = None
    for name in list(FINGERS) + ['thumb']:
        d, w = chain_weights(p, name, side)
        if d < best_d:
            best_d, best_w = d, w
    w = {}
    # near a finger's surface (and past the palm), the finger takes it
    if best_w is not None and best_d < 0.0045:
        k = smoothstep(0.0045, 0.0015, best_d)
        for b, v in best_w.items():
            w[b] = w.get(b, 0.0) + v * k
        w['hand_' + side] = w.get('hand_' + side, 0.0) + (1 - k)
    else:
        w['hand_' + side] = 1.0
    # the wrist blends into the forearm
    lw = smoothstep(-0.004, 0.032, p.z)
    if lw > 0:
        w = {b: v * (1 - lw) for b, v in w.items()}
        w['lowerarm_' + side] = w.get('lowerarm_' + side, 0.0) + lw
    return w


def assign(ob, wfn, side, mirror):
    s = -1.0 if mirror else 1.0
    groups = {}
    for v in ob.data.vertices:
        p = V(v.co.x * s, v.co.z, -v.co.y)       # back to design space
        for b, x in wfn(p, side).items():
            if x <= 1e-3:
                continue
            if b not in groups:
                groups[b] = ob.vertex_groups.get(b) or ob.vertex_groups.new(name=b)
            groups[b].add([v.index], x, 'REPLACE')


# ---------------------------------------------------------------- seams, cuff, sleeve
def project_line(bvh, pts_from, pts_dir, lift=0.00045):
    out = []
    for p, d in zip(pts_from, pts_dir):
        hit = bvh.ray_cast(p, d, 0.08)
        if hit[0] is None:
            continue
        out.append(hit[0] + hit[1] * lift)
    return out


def seams(glove_ob, mirror):
    """Welted seams: three 'points' on the back of the hand, the sides of each finger. Projected on the fused glove."""
    s = -1.0 if mirror else 1.0
    bm = bmesh.new()
    bm.from_mesh(glove_ob.data)
    bm.transform(Matrix(((s, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1))))  # to design space
    bvh = BVHTree.FromBMesh(bm)
    pc = Piece('seams')
    lines = []
    # points on the back: from the gaps between the knuckles toward the wrist
    names = ['index', 'middle', 'ring', 'pinky']
    for k in range(3):
        a = V(FINGERS[names[k]]['mcp']).lerp(V(FINGERS[names[k + 1]]['mcp']), 0.5)
        src = [V(a.x * (1 - t * 0.25), 0.06, a.z + 0.008 + t * 0.052) for t in [i / 14 for i in range(15)]]
        lines.append(project_line(bvh, src, [V(0, -1, 0)] * len(src)))
    # (seams along the finger sides read as grooves at this size: left out)
    for name in []:
        pts = chain(name)
        d = (pts[1] - pts[0]).normalized()
        x, y = frame(d)
        for sg in (-1.0, 1.0):
            src = []
            dirs = []
            for i in range(20):
                t = 0.08 + 0.84 * i / 19
                L = (pts[3] - pts[0]).length
                c = pts[0] + (pts[3] - pts[0]).normalized() * (L * t)
                src.append(c + x * (sg * 0.03) + y * 0.0015)
                dirs.append(x * -sg)
            ln = project_line(bvh, src, dirs)
            if len(ln) > 3:
                lines.append(ln)
    for ln in lines:
        if len(ln) < 3:
            continue
        tube(pc, ln, lambda t: 0.00075, 'c_seam', n=5, caps=(True, True))
    bm.free()
    return pc


def cuff():
    """The gauntlet cuff: a flared leather tube with a rolled rim, a strap and a brass buckle."""
    pc = Piece('cuff')
    n = 32
    z0, z1 = 0.012, 0.09
    def ell(z, k, grow=0.0):
        t = max(0.0, min(1.0, (z - z0) / (z1 - z0)))
        ax = 0.0295 + 0.016 * t ** 1.4 + grow
        ay = 0.0255 + 0.014 * t ** 1.4 + grow
        return [V(math.cos(TAU * j / n) * ax, math.sin(TAU * j / n) * ay - 0.001, z) for j in range(n)]
    zs = [z0 + (z1 - z0) * i / 12 for i in range(13)]
    outer = [ell(z, 0) for z in zs]
    inner = [ell(z, 0, -0.0022) for z in reversed(zs)]
    # rolled rim at the open end, and the closed top edge
    rim = []
    for k in range(1, 6):
        a = math.pi * k / 6
        rim.append(ell(z1 + math.sin(a) * 0.0018, 0, -0.0011 + math.cos(a) * 0.0011))
    top = []
    for k in range(1, 6):
        a = math.pi * k / 6
        top.append(ell(z0 - math.sin(a) * 0.0014, 0, -0.0011 - math.cos(a) * 0.0011))
    rings = outer + rim + inner + top
    pc.loft(rings + [rings[0]], 'c_glove')
    # strap around the wrist end
    zs2 = [0.03, 0.031, 0.043, 0.044]
    srings = []
    for i, z in enumerate(zs2):
        g = 0.0016 if 0 < i < 3 else 0.0002
        srings.append(ell(z, 0, g))
    pc.loft(srings, 'c_glove_dark')
    # brass buckle on the back of the wrist (a small frame)
    c = V(0.0, 0.028 + 0.004, 0.037)
    for (a, b) in [((-0.007, -0.006), (0.007, -0.006)), ((0.007, -0.006), (0.007, 0.006)),
                   ((0.007, 0.006), (-0.007, 0.006)), ((-0.007, 0.006), (-0.007, -0.006)), ((0.0, -0.006), (0.0, 0.006))]:
        pa = c + V(a[0], 0, a[1])
        pb = c + V(b[0], 0, b[1])
        tube(pc, [pa, pb], lambda t: 0.0011, 'c_brass', n=6)
    return pc


def cuff_weights(p, side):
    lw = smoothstep(0.004, 0.03, p.z)
    return {'hand_' + side: (1 - lw) * 0.6, 'lowerarm_' + side: 1 - (1 - lw) * 0.6}


def sleeve():
    """The robe's bell sleeve from behind the wrist to past the elbow, with folds and a trim band."""
    pc = Piece('sleeve')
    n = 40
    zs = []
    z = SLEEVE_HEM
    while z < 0.4:
        zs.append(z)
        z += 0.006 if z < SLEEVE_HEM + 0.04 else 0.018
    rings = []
    for i, z in enumerate(zs):
        u = (z - SLEEVE_HEM) / 0.3
        base = 0.083 - 0.026 * smoothstep(0.0, 0.45, u) + 0.004 * smoothstep(0.6, 1.0, u)
        amp = 0.0085 * (1 - smoothstep(0.0, 0.7, u)) + 0.0035
        ring = []
        for j in range(n):
            a = TAU * j / n
            f = (0.55 * math.sin(6 * a + 0.4 + z * 9) + 0.3 * math.sin(11 * a + 1.7 - z * 14) + 0.25 * math.sin(3 * a + 0.9 + z * 5))
            r = base + amp * f
            # compression folds near the elbow (rings bunch up)
            r += 0.003 * math.sin(z * 120 + a) * smoothstep(0.15, 0.3, z) * (1 - smoothstep(0.3, 0.4, z))
            ring.append(V(math.cos(a) * r * 1.02, math.sin(a) * r * 0.97 - 0.006 * (1 - u), z))
        rings.append(ring)
    trim_rows = sum(1 for z in zs if z < SLEEVE_HEM + 0.026)
    pc.loft(rings, lambda i, j: 'c_robe_trim' if i < trim_rows - 1 else 'c_robe')
    # a rolled hem edge
    hem = rings[0]
    rr = []
    for k in range(1, 6):
        a = math.pi * k / 6
        rr.append([p + (V(p.x, p.y, 0).normalized() * (-math.sin(a) * 0.0025)) + V(0, 0, -math.cos(a) * 0.0 - math.sin(a) * 0.0028) for p in hem])
    pc.loft([hem] + rr, 'c_robe_trim')
    return pc


def sleeve_weights(p, side):
    up = smoothstep(0.23, 0.31, p.z)
    hem = 1 - smoothstep(SLEEVE_HEM, 0.17, p.z)
    w = {'upperarm_' + side: up, 'lowerarm_' + side: (1 - up) * (1 - 0.75 * hem), 'sleeve_' + side: (1 - up) * 0.75 * hem}
    return w


# ---------------------------------------------------------------- armature
def bone_list():
    """(name, head, tail, parent, up) in design space, without the side suffix."""
    b = [('upperarm', V(0, 0, ARM_L[0] + ARM_L[1]), V(0, 0, ARM_L[1]), None, V(0, 1, 0)),
         ('lowerarm', V(0, 0, ARM_L[1]), V(0, 0, 0), 'upperarm', V(0, 1, 0)),
         ('hand', V(0, 0, 0), V(-0.009, 0.0035, -0.09), 'lowerarm', V(0, 1, 0)),
         ('sleeve', V(0, 0, 0.17), V(0, 0, SLEEVE_HEM), 'lowerarm', V(0, 1, 0))]
    for name in list(FINGERS) + ['thumb']:
        pts = chain(name)
        up = V(THUMB['nail']).normalized() if name == 'thumb' else V(0, 1, 0)
        for k in range(3):
            b.append(('%s_0%d' % (name, k + 1), pts[k], pts[k + 1], 'hand' if k == 0 else '%s_0%d' % (name, k), up))
    return b


def armature(side, mirror):
    s = -1.0 if mirror else 1.0
    B = lambda p: Vector((p.x * s, -p.z, p.y))
    ad = bpy.data.armatures.new('Arm_' + side)
    ob = bpy.data.objects.new('Arm_' + side, ad)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode='EDIT')
    for name, h, t, par, up in bone_list():
        eb = ad.edit_bones.new(name + '_' + side)
        eb.head = B(h)
        eb.tail = B(t)
        eb.align_roll(B(up))
        if par:
            eb.parent = ad.edit_bones[par + '_' + side]
            eb.use_connect = False
    bpy.ops.object.mode_set(mode='OBJECT')
    return ob


# ---------------------------------------------------------------- build one arm
def metric_uv(ob, scale=1.0):
    bpy.context.view_layer.objects.active = ob
    for o in bpy.data.objects:
        o.select_set(o == ob)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.002, scale_to_bounds=False)
    bpy.ops.object.mode_set(mode='OBJECT')
    me = ob.data
    uv = me.uv_layers.active.data
    a3 = sum(p.area for p in me.polygons)
    a2 = 0.0
    for p in me.polygons:
        pts = [uv[l].uv for l in p.loop_indices]
        acc = 0.0
        for k in range(len(pts)):
            x1, y1 = pts[k]
            x2, y2 = pts[(k + 1) % len(pts)]
            acc += x1 * y2 - x2 * y1
        a2 += abs(acc) / 2
    k = math.sqrt(a3 / max(a2, 1e-12)) * scale
    for d in uv:
        d.uv = d.uv * k


def lofted_uv(ob):
    """Cylindrical UVs for the cuff and the sleeve (around x along, z down), metric."""
    me = ob.data
    if not me.uv_layers:
        me.uv_layers.new(name='UVMap')
    uv = me.uv_layers.active.data
    for p in me.polygons:
        cs = [me.vertices[me.loops[l].vertex_index].co for l in p.loop_indices]
        a0 = math.atan2(cs[0].z, cs[0].x)
        for l, co in zip(p.loop_indices, cs):
            a = math.atan2(co.z, co.x)
            if a - a0 > math.pi:
                a -= TAU
            elif a0 - a > math.pi:
                a += TAU
            r = math.hypot(co.x, co.z)
            uv[l].uv = (a * 0.07, co.y)


def build_arm(mirror):
    side = 'l' if mirror else 'r'
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mats.clear()
    arm = armature(side, mirror)
    glove = build_glove()
    if mirror:
        glove.scale.x = -1
        bpy.context.view_layer.objects.active = glove
        for o in bpy.data.objects:
            o.select_set(o == glove)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    fuse(glove)
    bm = bmesh.new()
    bm.from_mesh(glove.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(glove.data)
    bm.free()
    metric_uv(glove)
    assign(glove, glove_weights, side, mirror)
    objs = [glove]
    sm = seams(glove, mirror)
    so = sm.obj(mirror)
    # seams take the weights of the glove under them
    gbm = bmesh.new()
    gbm.from_mesh(glove.data)
    gbvh = BVHTree.FromBMesh(gbm)
    gvs = glove.data.vertices
    for v in so.data.vertices:
        loc, nrm, fi, dist = gbvh.find_nearest(v.co)
        face = glove.data.polygons[fi]
        vi = min(face.vertices, key=lambda k: (gvs[k].co - v.co).length)
        for g in gvs[vi].groups:
            name = glove.vertex_groups[g.group].name
            vg = so.vertex_groups.get(name) or so.vertex_groups.new(name=name)
            vg.add([v.index], g.weight, 'REPLACE')
    gbm.free()
    metric_uv(so)
    objs.append(so)
    for pc, wf in ((cuff(), cuff_weights), (sleeve(), sleeve_weights)):
        ob = pc.obj(mirror)
        assign(ob, wf, side, mirror)
        lofted_uv(ob)
        objs.append(ob)
    for o in bpy.data.objects:
        o.select_set(o in objs)
    bpy.context.view_layer.objects.active = glove
    bpy.ops.object.join()
    glove.name = 'fp_arm_' + side
    bpy.ops.object.vertex_group_limit_total(limit=4)
    bpy.ops.object.vertex_group_normalize_all(lock_active=False)
    glove.parent = arm
    md = glove.modifiers.new('Armature', 'ARMATURE')
    md.object = arm
    print('TRIS', side, sum(len(p.vertices) - 2 for p in glove.data.polygons))
    return arm, glove


def export(side):
    os.makedirs(OUT, exist_ok=True)
    for o in bpy.data.objects:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, 'fp_arm_%s.glb' % side), export_format='GLB',
                              export_image_format='NONE', export_animations=False, export_skins=True,
                              export_apply=False, export_yup=True, export_def_bones=False,
                              export_influence_nb=4, export_morph=False)
    print('WROTE', side)


def preview(path, arm, poses):
    """Workbench stills of the arm in a few finger poses (checks the shapes, not the look)."""
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_WORKBENCH'
    sc.display.shading.light = 'STUDIO'
    sc.display.shading.color_type = 'MATERIAL'
    sc.display.shading.show_cavity = True
    sc.render.resolution_x = 900
    sc.render.resolution_y = 700
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
    cam.data.lens = 70
    sc.collection.objects.link(cam)
    sc.camera = cam
    for i, (pose, eye) in enumerate(poses):
        for pb in arm.pose.bones:
            pb.rotation_mode = 'QUATERNION'
            pb.rotation_quaternion = (1, 0, 0, 0)
        for bone, (axis, ang) in pose.items():
            pb = arm.pose.bones.get(bone)
            if pb is None:
                continue
            rest = pb.bone.matrix_local.to_3x3()
            la = (rest.inverted() @ Vector((axis.x, -axis.z, axis.y))).normalized()
            pb.rotation_quaternion = Quaternion(la, ang) @ pb.rotation_quaternion
        bpy.context.view_layer.update()
        t = Vector((-0.0, 0.05, 0.0))
        cam.location = Vector(eye)
        cam.rotation_euler = (t - cam.location).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(path, 'fp_prev_%d.png' % i)
        bpy.ops.render.render(write_still=True)


def main():
    for mirror in (False, True):
        arm, glove = build_arm(mirror)
        side = 'l' if mirror else 'r'
        if PREVIEW and not mirror:
            os.makedirs(PREVIEW, exist_ok=True)
            curl = {}
            for f in FINGERS:
                for k, a in enumerate((1.1, 1.4, 0.7)):
                    curl['%s_0%d_r' % (f, k + 1)] = (V(1, 0, 0), -a)
            poses = [({}, (0.25, 0.25, 0.18)), ({}, (-0.05, -0.3, -0.05)), (curl, (0.22, 0.22, 0.2)), ({}, (-0.2, 0.15, 0.2))]
            preview(PREVIEW, arm, poses)
        export(side)


main()
