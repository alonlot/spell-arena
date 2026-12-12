# Blender (headless): the creatures that are not built on the humanoid skeleton.
#   wolf.glb   a skinned dire wolf: a Skin-modifier body on its own 22-bone armature (automatic weights),
#              rigid head parts (skull, muzzle, jaw, teeth, eyes, ears) and fur tufts that copy the weights
#              of the skin under them. Godot animates the bones procedurally (CreatureRig).
#   bat.glb    a skinned giant cave bat: furry body, big ears, wings (arm and finger bones) with a membrane
#              whose weights blend between the bones.
#   spider.glb rigid parts for the procedurally walking spiders: ceph (head and chest with eyes, fangs and
#              palps), abd (abdomen), femur, tibia, tarsus (leg segments along +Y in Godot; CreatureRig solves
#              the leg IK and places them).
# Materials are names only; Godot swaps them (CharMats). Models face Blender -Y (Godot +Z).
# Output: assets/models/chars/<name>.glb
# Run: blender -b -P game/tools/blender/make_beasts.py [-- --only wolf,bat]
import bpy, bmesh, math, os, sys, random
from mathutils import Vector, Matrix, noise

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_argv = sys.argv
sys.argv = [_argv[0], '--', '--only', '_none_']
import make_creatures as C  # noqa: E402  (helpers only)
sys.argv = _argv
M = C.M
Piece = M.Piece
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
ONLY = ARGS[ARGS.index('--only') + 1].split(',') if '--only' in ARGS else None
TAU = math.pi * 2.0

M.PREVIEW.update({
    'c_wolf_fur': ('wool', (0.38, 0.35, 0.31), 0.95, 0.0), 'c_wolf_tuft': ('wool', (0.42, 0.39, 0.34), 0.95, 0.0),
    'c_wolf_eye': (None, (0.95, 0.6, 0.15), 0.2, 0.0), 'c_nose': (None, (0.03, 0.03, 0.03), 0.3, 0.0),
    'c_gum': (None, (0.35, 0.08, 0.08), 0.5, 0.0), 'c_ear_in': (None, (0.3, 0.22, 0.2), 0.8, 0.0),
    'c_chitin': (None, (0.08, 0.06, 0.05), 0.35, 0.0), 'c_chitin_band': (None, (0.3, 0.15, 0.08), 0.45, 0.0),
    'c_spider_hair': (None, (0.12, 0.1, 0.08), 0.8, 0.0), 'c_spider_eye': (None, (0.02, 0.02, 0.02), 0.05, 0.0),
    'c_abd': (None, (0.1, 0.07, 0.06), 0.4, 0.0), 'c_bat_fur': ('wool', (0.22, 0.17, 0.14), 0.95, 0.0),
    'c_membrane': (None, (0.18, 0.12, 0.11), 0.6, 0.0), 'c_bat_skin': (None, (0.25, 0.17, 0.15), 0.6, 0.0),
    'c_bat_eye': (None, (0.4, 0.05, 0.03), 0.1, 0.0),
})


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    M._mats.clear()


def link(ob):
    bpy.context.scene.collection.objects.link(ob)
    return ob


def select_only(*obs, active=None):
    for o in bpy.data.objects:
        o.select_set(False)
    for o in obs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active or obs[0]


def make_armature(bones):
    """bones: (name, head, tail, parent). The object is called Armature (Godot: Armature/Skeleton3D)."""
    ad = bpy.data.armatures.new('Armature')
    arm = link(bpy.data.objects.new('Armature', ad))
    select_only(arm)
    bpy.ops.object.mode_set(mode='EDIT')
    for nm, h, t, par in bones:
        b = ad.edit_bones.new(nm)
        b.head = Vector(h)
        b.tail = Vector(t)
        b.roll = 0.0
        if par:
            b.parent = ad.edit_bones[par]
            b.use_connect = False
    bpy.ops.object.mode_set(mode='OBJECT')
    return arm


def skin_body(name, V, E, R, root=0, levels=2, mat='c_wolf_fur'):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in V], E, [])
    me.update()
    ob = link(bpy.data.objects.new(name, me))
    sk = ob.modifiers.new('skin', 'SKIN')
    sk.use_smooth_shade = True
    sk.branch_smoothing = 0.6
    for i, r in enumerate(R):
        rr = r if isinstance(r, tuple) else (r, r)
        me.skin_vertices[0].data[i].radius = rr
    me.skin_vertices[0].data[root].use_root = True
    ss = ob.modifiers.new('sub', 'SUBSURF')
    ss.levels = levels
    select_only(ob)
    bpy.ops.object.modifier_apply(modifier='skin')
    bpy.ops.object.modifier_apply(modifier='sub')
    ob.data.materials.append(M.mat(mat))
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob


def add_piece(body, pc):
    """Build a piece (with pc.w weights) and join it into body."""
    ob = pc.build(None)
    for k in set(k for d in pc.w for k in d):
        if k not in ob.vertex_groups:
            ob.vertex_groups.new(name=k)
    for i, d in enumerate(pc.w):
        t = sum(d.values()) or 1.0
        for k, v in d.items():
            if v / t > 1e-3:
                ob.vertex_groups[k].add([i], v / t, 'REPLACE')
    select_only(body, ob, active=body)
    bpy.ops.object.join()
    return body


def rigid(pc, bone):
    M.rigid(pc, {bone: 1.0})
    return pc


def body_weights(ob):
    names = {g.index: g.name for g in ob.vertex_groups}
    return [{names[g.group]: g.weight for g in v.groups if g.weight > 1e-3} for v in ob.data.vertices]


def avg_w(ws):
    out = {}
    for d in ws:
        for k, v in d.items():
            out[k] = out.get(k, 0.0) + v
    t = sum(out.values()) or 1.0
    return {k: v / t for k, v in out.items()}


def tufts(samples, m, seed=1, name='tufts'):
    """Fur tufts: thin three-sided spikes lying along the flow. samples: (point, normal, flow, length, weights)."""
    rnd = random.Random(seed)
    pc = Piece(name, None)
    pc.w = []
    for p, n, flow, L, w in samples:
        f = flow - n * flow.dot(n)
        if f.length < 1e-4:
            f = n.orthogonal()
        f.normalize()
        f = (f + Vector((rnd.uniform(-0.25, 0.25), rnd.uniform(-0.25, 0.25), rnd.uniform(-0.25, 0.25)))).normalized()
        f = (f - n * f.dot(n)).normalized()
        side = n.cross(f).normalized()
        l = L * rnd.uniform(0.7, 1.3)
        wd = l * 0.5
        base = p - n * 0.006
        a = base + side * wd * 0.5
        b = base - side * wd * 0.5
        c = base - f * wd * 0.35 + n * wd * 0.3
        tip = p + f * l * 0.95 + n * l * rnd.uniform(0.06, 0.28)
        ids = [pc.add_v(a), pc.add_v(b), pc.add_v(c), pc.add_v(tip)]
        pc.face([ids[0], ids[1], ids[3]], [(0, 0), (1, 0), (0.5, 1)], m)
        pc.face([ids[1], ids[2], ids[3]], [(1, 0), (0.5, 0), (0.5, 1)], m)
        pc.face([ids[2], ids[0], ids[3]], [(0.5, 0), (0, 0), (0.5, 1)], m)
        for _ in range(4):
            pc.w.append(w)
    return pc


def surface_samples(ob, fn, seed=2):
    """Random points on ob's faces: fn(center, normal) -> (density per m2, length, flow) or None."""
    rnd = random.Random(seed)
    me = ob.data
    W = body_weights(ob) if ob.vertex_groups else None
    out = []
    for poly in me.polygons:
        r = fn(poly.center, poly.normal)
        if not r:
            continue
        dens, L, flow = r
        k = poly.area * dens
        cnt = int(k) + (1 if rnd.random() < k - int(k) else 0)
        if cnt == 0:
            continue
        vs = [me.vertices[i].co for i in poly.vertices]
        w = avg_w([W[i] for i in poly.vertices]) if W else {}
        for _ in range(cnt):
            ws = [rnd.random() + 0.05 for _ in vs]
            s = sum(ws)
            p = sum((v * x for v, x in zip(vs, ws)), Vector()) / s
            out.append((p, poly.normal.copy(), Vector(flow), L, w))
    return out


def piece_samples(pc, fn, w, seed=3):
    rnd = random.Random(seed)
    out = []
    pc.orient()
    for f in pc.f:
        pts = [pc.v[i] for i in f]
        c = sum(pts, Vector()) / len(pts)
        n = (pts[1] - pts[0]).cross(pts[2] - pts[0])
        area = n.length * (0.5 if len(pts) == 3 else 1.0)
        if n.length < 1e-9:
            continue
        n.normalize()
        r = fn(c, n)
        if not r:
            continue
        dens, L, flow = r
        k = area * dens
        cnt = int(k) + (1 if rnd.random() < k - int(k) else 0)
        for _ in range(cnt):
            ws = [rnd.random() + 0.05 for _ in pts]
            s = sum(ws)
            p = sum((v * x for v, x in zip(pts, ws)), Vector()) / s
            out.append((p, n, Vector(flow), L, w))
    return out


def cone(name, base, tip, r, m, n=6, ref='center'):
    base, tip = Vector(base), Vector(tip)
    pc = C.tube(name, [base, base.lerp(tip, 0.5), tip], lambda t: r * (1.0 - t) ** 0.9 + 0.0005, m, n=n)
    return pc


def finish_skinned(body, arm, name):
    select_only(body)
    bpy.ops.object.vertex_group_limit_total(limit=4)
    bpy.ops.object.vertex_group_normalize_all(lock_active=False)
    if body.parent != arm:
        body.parent = arm
    mod = body.modifiers.get('Armature') or body.modifiers.new('Armature', 'ARMATURE')
    mod.object = arm
    body.name = name
    body.data.name = name
    print('TRIS', name, sum(len(p.vertices) - 2 for p in body.data.polygons))
    M.export(name)


# ---------------------------------------------------------------- wolf
def build_wolf():
    reset()
    X = 0.135
    bones = [
        ('hips', (0, 0.62, 0.84), (0, 0.15, 0.82), None),
        ('chest', (0, 0.15, 0.82), (0, -0.4, 0.9), 'hips'),
        ('neck', (0, -0.4, 0.9), (0, -0.72, 1.08), 'chest'),
        ('head', (0, -0.72, 1.08), (0, -1.1, 1.02), 'neck'),
        ('jaw', (0, -0.8, 1.02), (0, -1.06, 0.96), 'head'),
        ('tail1', (0, 0.66, 0.82), (0, 0.84, 0.72), 'hips'),
        ('tail2', (0, 0.84, 0.72), (0, 1.02, 0.58), 'tail1'),
        ('tail3', (0, 1.02, 0.58), (0, 1.2, 0.4), 'tail2'),
    ]
    for s, sd in ((1, 'l'), (-1, 'r')):
        x = X * s
        bones += [
            ('f_upper_' + sd, (x, -0.32, 0.8), (x * 1.05, -0.26, 0.5), 'chest'),
            ('f_lower_' + sd, (x * 1.05, -0.26, 0.5), (x, -0.3, 0.12), 'f_upper_' + sd),
            ('f_paw_' + sd, (x, -0.3, 0.12), (x, -0.46, 0.0), 'f_lower_' + sd),
            ('b_thigh_' + sd, (x * 0.9, 0.52, 0.8), (x * 1.05, 0.36, 0.5), 'hips'),
            ('b_shin_' + sd, (x * 1.05, 0.36, 0.5), (x, 0.58, 0.22), 'b_thigh_' + sd),
            ('b_meta_' + sd, (x, 0.58, 0.22), (x, 0.53, 0.04), 'b_shin_' + sd),
            ('b_paw_' + sd, (x, 0.53, 0.04), (x, 0.4, 0.0), 'b_meta_' + sd),
        ]
    arm = make_armature(bones)
    # body graph for the Skin modifier
    V = [(0, 1.27, 0.38), (0, 1.03, 0.6), (0, 0.8, 0.77), (0, 0.56, 0.84), (0, 0.15, 0.81), (0, -0.28, 0.85),
         (0, -0.52, 0.98), (0, -0.66, 1.06), (0, -0.76, 1.09), (0, -0.24, 0.6)]
    R = [0.045, 0.1, 0.1, (0.19, 0.2), (0.16, 0.18), (0.22, 0.25), 0.2, 0.165, 0.135, (0.15, 0.16)]
    E = [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 8), (5, 9)]
    for s in (1, -1):
        x = X * s
        b = len(V)
        V += [(x * 0.95, -0.3, 0.72), (x * 1.08, -0.25, 0.46), (x, -0.29, 0.11), (x, -0.34, -0.005), (x, -0.47, -0.012)]
        R += [0.135, 0.085, 0.05, 0.062, 0.056]
        E += [(5, b), (b, b + 1), (b + 1, b + 2), (b + 2, b + 3), (b + 3, b + 4)]
        b = len(V)
        V += [(x * 0.85, 0.5, 0.76), (x * 1.1, 0.33, 0.49), (x, 0.63, 0.25), (x, 0.55, -0.005), (x, 0.43, -0.012)]
        R += [0.15, 0.09, 0.045, 0.058, 0.054]
        E += [(3, b), (b, b + 1), (b + 1, b + 2), (b + 2, b + 3), (b + 3, b + 4)]
    body = skin_body('wolf_body', V, E, R, root=4, levels=2, mat='c_wolf_fur')
    # a lean belly, a deep chest, slight shagginess
    for v in body.data.vertices:
        p = v.co
        if p.z < 0.78 and -0.1 < p.y < 0.5 and abs(p.x) < 0.2:
            k = math.exp(-((p.y - 0.2) / 0.25) ** 2)
            p.z += (0.78 - p.z) * 0.35 * k
        n = noise.noise(p * 9.0)
        p += v.normal * n * 0.012
    select_only(body, arm, active=arm)
    bpy.ops.object.parent_set(type='ARMATURE_AUTO')
    M.metric_uv(body)
    # head (rigid on the head and jaw bones)
    pieces = []
    sk = C.ellip('skull', (0, -0.8, 1.11), (0.105, 0.13, 0.095), 'c_wolf_fur', 16, 10)
    pieces.append(rigid(sk, 'head'))
    muz = C.tube('muzzle', [(0, -0.84, 1.1), (0, -0.92, 1.085), (0, -0.99, 1.07), (0, -1.05, 1.055), (0, -1.1, 1.045), (0, -1.125, 1.04)],
                 [0.075, 0.066, 0.056, 0.046, 0.037, 0.026], 'c_wolf_fur', n=12, squash=0.85)
    pieces.append(rigid(muz, 'head'))
    jaw = C.tube('jawb', [(0, -0.82, 1.03), (0, -0.92, 1.0), (0, -1.0, 0.99), (0, -1.08, 0.99)],
                 [0.055, 0.045, 0.034, 0.022], 'c_wolf_fur', n=10, squash=0.6)
    pieces.append(rigid(jaw, 'jaw'))
    tongue = C.ellip('tongue', (0, -0.95, 1.008), (0.022, 0.075, 0.01), 'c_gum', 8, 5)
    pieces.append(rigid(tongue, 'jaw'))
    gum = C.ellip('gum', (0, -0.96, 1.03), (0.03, 0.09, 0.012), 'c_gum', 8, 5)
    pieces.append(rigid(gum, 'head'))
    pieces.append(rigid(C.ellip('nose', (0, -1.135, 1.05), (0.027, 0.022, 0.02), 'c_nose', 10, 6), 'head'))
    for s in (1, -1):
        e = C.ellip('eye', (s * 0.058, -0.9, 1.13), (0.018, 0.015, 0.015), 'c_wolf_eye', 10, 6)
        pieces.append(rigid(e, 'head'))
        brow = C.ellip('brow', (s * 0.055, -0.895, 1.15), (0.03, 0.022, 0.011), 'c_wolf_fur', 8, 5)
        pieces.append(rigid(brow, 'head'))
        # ears: a cupped pyramid, dark inside
        ear = Piece('ear', None)
        b0 = Vector((s * 0.04, -0.79, 1.185))
        b1 = Vector((s * 0.1, -0.8, 1.16))
        bk = Vector((s * 0.075, -0.75, 1.175))
        tip = Vector((s * 0.09, -0.77, 1.31))
        cup = Vector((s * 0.072, -0.805, 1.21))
        ids = [ear.add_v(b0), ear.add_v(b1), ear.add_v(bk), ear.add_v(tip), ear.add_v(cup)]
        def tri(a, b, c, m):
            if s < 0:
                a, b = b, a
            ear.face([ids[a], ids[b], ids[c]], [(0, 0), (1, 0), (0.5, 1)], m)
        tri(0, 4, 3, 'c_ear_in')
        tri(4, 1, 3, 'c_ear_in')
        tri(1, 2, 3, 'c_wolf_fur')
        tri(2, 0, 3, 'c_wolf_fur')
        pieces.append(rigid(ear, 'head'))
        # fangs and teeth
        pieces.append(rigid(cone('fang', (s * 0.026, -1.075, 1.025), (s * 0.024, -1.08, 0.975), 0.009, 'c_tooth'), 'head'))
        pieces.append(rigid(cone('fang', (s * 0.02, -1.06, 0.995), (s * 0.022, -1.055, 1.035), 0.008, 'c_tooth'), 'jaw'))
        for k in range(3):
            y = -1.03 + k * 0.04
            pieces.append(rigid(cone('tooth', (s * 0.036, y, 1.025), (s * 0.036, y, 1.002), 0.006, 'c_tooth', n=4), 'head'))
        pieces.append(rigid(cone('tooth', (s * 0.03, -0.99, 0.99), (s * 0.03, -0.99, 1.012), 0.006, 'c_tooth', n=4), 'jaw'))
    # claws at the front of each paw (where the skin ends up after subdivision)
    vs = [v.co for v in body.data.vertices]
    for s in (1, -1):
        sd = 'l' if s > 0 else 'r'
        for leg, y0 in (('f_paw_', -0.4), ('b_paw_', 0.47)):
            near = [p for p in vs if p.z < 0.08 and abs(p.x - X * s) < 0.08 and abs(p.y - y0) < 0.12]
            tipv = min(near, key=lambda p: p.y)
            for c in (-1, 0, 1):
                cx = X * s + c * 0.02
                b0 = Vector((cx, tipv.y + 0.02, tipv.z + 0.02))
                pieces.append(rigid(cone('claw', b0, b0 + Vector((0, -0.035, -0.03)), 0.008, 'c_claw', n=4), leg + sd))
    # fur: a ruff round the neck, a mane along the back, a bushy tail, short on the legs
    def fur(c, n):
        y, z, ax = c.y, c.z, abs(c.x)
        if c.y > 0.7:      # tail
            d = Vector((0, 1.0, -0.6))
            return (900, 0.075, d)
        if z < 0.55 and ax > 0.06:   # legs
            return (220, 0.03, Vector((0, 0.15, -1)))
        if -0.8 < y < -0.3:          # neck ruff
            return (800, 0.095 if n.z > -0.3 else 0.075, Vector((0, 1.0, -0.35)))
        if n.z > 0.5:                # back mane
            return (520, 0.07, Vector((0, 1.0, 0.1)))
        if n.z < -0.5:               # belly
            return (260, 0.05, Vector((0, 0.3, -1.0)))
        return (420, 0.055, Vector((0, 1.0, -0.4)))
    samp = surface_samples(body, fur, seed=7)
    samp += piece_samples(sk, lambda c, n: (500, 0.04, Vector((0, 1, 0.3))) if n.y > -0.4 else None, {'head': 1.0}, seed=8)
    print('tufts', len(samp))
    pieces.append(tufts(samp, 'c_wolf_tuft', seed=9))
    for pc in pieces:
        add_piece(body, pc)
    finish_skinned(body, arm, 'wolf')


# ---------------------------------------------------------------- bat
def build_bat():
    reset()
    Z = 0.03
    bones = [('body', (0, 0.12, 0.0), (0, -0.1, 0.01), None), ('head', (0, -0.1, 0.012), (0, -0.22, 0.02), 'body')]
    for s, sd in ((1, 'l'), (-1, 'r')):
        bones += [
            ('wing1_' + sd, (s * 0.04, -0.06, Z), (s * 0.2, 0.0, Z), 'body'),
            ('wing2_' + sd, (s * 0.2, 0.0, Z), (s * 0.52, -0.1, Z), 'wing1_' + sd),
            ('wing3_' + sd, (s * 0.52, -0.1, Z), (s * 0.86, -0.06, Z), 'wing2_' + sd),
            ('leg_' + sd, (s * 0.03, 0.1, -0.01), (s * 0.06, 0.2, -0.03), 'body'),
        ]
    arm = make_armature(bones)
    pieces = []
    bodyp = C.ellip('torso', (0, 0.0, 0.0), (0.075, 0.15, 0.068), 'c_bat_fur', 14, 9)
    M.rigid(bodyp, {'body': 1.0})
    pieces.append(bodyp)
    chest = C.ellip('chest', (0, -0.07, 0.008), (0.07, 0.07, 0.062), 'c_bat_fur', 12, 8)
    pieces.append(rigid(chest, 'body'))
    head = C.ellip('head', (0, -0.16, 0.025), (0.055, 0.06, 0.05), 'c_bat_fur', 12, 8)
    pieces.append(rigid(head, 'head'))
    snout = C.tube('snout', [(0, -0.19, 0.02), (0, -0.23, 0.012), (0, -0.255, 0.008)], [0.034, 0.024, 0.014], 'c_bat_skin', n=8)
    pieces.append(rigid(snout, 'head'))
    leaf = Piece('noseleaf', None)
    ids = [leaf.add_v((-0.014, -0.258, 0.012)), leaf.add_v((0.014, -0.258, 0.012)), leaf.add_v((0, -0.262, 0.045))]
    leaf.face(ids, [(0, 0), (1, 0), (0.5, 1)], 'c_bat_skin')
    leaf.face(list(reversed(ids)), [(0.5, 1), (1, 0), (0, 0)], 'c_bat_skin')
    pieces.append(rigid(leaf, 'head'))
    for s in (1, -1):
        pieces.append(rigid(C.ellip('eye', (s * 0.03, -0.2, 0.045), (0.011, 0.01, 0.01), 'c_bat_eye', 8, 5), 'head'))
        pieces.append(rigid(cone('fang', (s * 0.012, -0.245, 0.0), (s * 0.011, -0.247, -0.03), 0.0055, 'c_tooth', n=5), 'head'))
        # big ears: a cupped blade, skin inside
        ear = Piece('ear', None)
        pts = [(s * 0.02, -0.15, 0.065), (s * 0.055, -0.135, 0.06), (s * 0.06, -0.15, 0.13), (s * 0.075, -0.13, 0.19),
               (s * 0.045, -0.165, 0.12)]
        ids = [ear.add_v(p) for p in pts]
        tri = [(0, 1, 4), (1, 2, 4), (2, 3, 4)]
        for a, b, c in tri:
            q = [ids[a], ids[b], ids[c]] if s > 0 else [ids[b], ids[a], ids[c]]
            ear.face(q, [(0, 0), (1, 0), (0.5, 1)], 'c_bat_skin')
            ear.face(list(reversed(q)), [(0.5, 1), (1, 0), (0, 0)], 'c_bat_fur')
        pieces.append(rigid(ear, 'head'))
        # arm bones and fingers
        sh, el, wr = Vector((s * 0.04, -0.06, Z)), Vector((s * 0.2, 0.0, Z)), Vector((s * 0.52, -0.1, Z))
        pieces.append(rigid(C.tube('humerus', C.seg_pts(sh, el, 4), C.bone_profile(0.014, 0.5), 'c_bat_skin', n=6), 'wing1_' + ('l' if s > 0 else 'r')))
        pieces.append(rigid(C.tube('radius', C.seg_pts(el, wr, 5), C.bone_profile(0.011, 0.6), 'c_bat_skin', n=6), 'wing2_' + ('l' if s > 0 else 'r')))
        sd = 'l' if s > 0 else 'r'
        tips = [Vector((s * 0.88, -0.07, Z)), Vector((s * 0.82, 0.13, Z - 0.01)), Vector((s * 0.62, 0.27, Z - 0.01)),
                Vector((s * 0.38, 0.3, Z - 0.01))]
        for t in tips:
            pieces.append(rigid(C.tube('finger', C.seg_pts(wr, t, 5), lambda u: 0.008 * (1 - u * 0.7), 'c_bat_skin', n=5), 'wing3_' + sd))
        pieces.append(rigid(cone('thumb', wr + Vector((0, -0.01, 0.005)), wr + Vector((s * 0.02, -0.06, 0.012)), 0.007, 'c_claw', n=4), 'wing2_' + sd))
        # membrane: an outline with scalloped trailing edge between the finger tips
        outline = [Vector((s * 0.03, -0.09, Z)), Vector((s * 0.2, -0.045, Z)), Vector((s * 0.5, -0.135, Z)), tips[0]]
        prev = tips[0]
        for t in tips[1:] + [Vector((s * 0.07, 0.2, Z - 0.02))]:
            mid = (prev + t) / 2
            inward = Vector((-(t.y - prev.y), (t.x - prev.x), 0)).normalized() * s
            # the edge sags in between the tips
            outline.append(mid - inward * 0.0 + (Vector((s * 0.0, 0.0, 0)) - mid).normalized() * 0.0)
            outline[-1] = mid + (Vector((0, 0, Z)) - mid).normalized() * (prev - t).length * 0.14
            outline[-1].z = Z - 0.015
            outline.append(t)
            prev = t
        outline.append(Vector((s * 0.035, 0.12, Z - 0.01)))
        # densify the outline
        dense = []
        for i in range(len(outline)):
            a, b = outline[i], outline[(i + 1) % len(outline)]
            n = max(1, int((b - a).length / 0.03))
            for k in range(n):
                dense.append(a.lerp(b, k / n))
        bm = bmesh.new()
        vs = [bm.verts.new(p) for p in dense]
        f = bm.faces.new(vs if s > 0 else list(reversed(vs)))
        bmesh.ops.triangulate(bm, faces=[f], quad_method='BEAUTY', ngon_method='BEAUTY')
        for _ in range(2):
            bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=1, use_grid_fill=True)
        bmesh.ops.beautify_fill(bm, faces=bm.faces[:], edges=bm.edges[:])
        segs = [(Vector((0, -0.1, Z)), Vector((0, 0.15, Z)), 'body'), (sh, el, 'wing1_' + sd), (el, wr, 'wing2_' + sd)]
        segs += [(wr, t, 'wing3_' + sd) for t in tips]
        mem = Piece('membrane', None)
        mem.w = []
        for v in bm.verts:
            p = v.co.copy()
            ws = {}
            dmin = 9.0
            for a, b, bn in segs:
                ab = b - a
                t = max(0.0, min(1.0, (p - a).dot(ab) / ab.length_squared))
                dd = (a + ab * t - p).length
                dmin = min(dmin, dd)
                ws[bn] = ws.get(bn, 0.0) + 1.0 / (dd + 0.015) ** 4
            p.z -= min(0.04, dmin * 0.18)
            mem.add_v(p)
            tot = sum(ws.values())
            mem.w.append({k: x / tot for k, x in ws.items() if x / tot > 0.02})
        for f in bm.faces:
            ids = [v.index for v in f.verts]
            mem.face(ids, [(mem.v[i].x, mem.v[i].y) for i in ids], 'c_membrane')
        bm.free()
        pieces.append(mem)
        # legs with hooked feet
        leg = C.tube('leg', [(s * 0.03, 0.1, -0.01), (s * 0.05, 0.16, -0.02), (s * 0.06, 0.21, -0.03)], [0.012, 0.009, 0.007], 'c_bat_skin', n=6)
        pieces.append(rigid(leg, 'leg_' + sd))
        for c in (-1, 0, 1):
            pieces.append(rigid(cone('toe', (s * 0.06 + c * 0.006, 0.21, -0.03), (s * 0.06 + c * 0.008, 0.235, -0.045), 0.004, 'c_claw', n=4), 'leg_' + sd))
    samp = piece_samples(bodyp, lambda c, n: (2600, 0.03, Vector((0, 1, -0.2))), {'body': 1.0}, seed=4)
    samp += piece_samples(chest, lambda c, n: (2600, 0.035, Vector((0, 1, -0.3))), {'body': 1.0}, seed=5)
    samp += piece_samples(head, lambda c, n: (1800, 0.022, Vector((0, 1, 0.2))) if n.y > -0.5 else None, {'head': 1.0}, seed=6)
    pieces.append(tufts(samp, 'c_bat_fur', seed=3))
    print('bat tufts', len(samp))
    # the first piece becomes the object the rest are joined into
    first = pieces[0].build(None)
    first.vertex_groups.new(name='body').add(list(range(len(first.data.vertices))), 1.0, 'REPLACE')
    for pc in pieces[1:]:
        add_piece(first, pc)
    M.metric_uv(first)
    finish_skinned(first, arm, 'bat')


# ---------------------------------------------------------------- spider
def spider_leg(name, length, r0, r1, bristles, seed, claw=False):
    """A leg segment along +Z (Godot +Y) from 0 to length: a knobby joint, a tapering shaft, bristles."""
    rnd = random.Random(seed)
    n = 9
    pts = [Vector((0, 0, length * i / (n - 1))) for i in range(n)]

    def rad(t):
        return (r0 + (r1 - r0) * t) * (1.0 + 0.35 * math.exp(-(t / 0.08) ** 2) + 0.18 * math.exp(-((1 - t) / 0.08) ** 2))

    def matf(i, j):
        return 'c_chitin_band' if i == n - 2 else 'c_chitin'
    pc = C.tube(name, pts, rad, 'c_chitin', n=8, mat_fn=matf)
    if claw:
        tip = Vector((0, 0, length))
        c = cone('claw', tip - Vector((0, 0, 0.01)), tip + Vector((0, 0.03, 0.06)), r1 * 0.9, 'c_claw', n=5)
        _merge(pc, c)
    # bristles: short dark spikes pointing along the segment
    for k in range(bristles):
        t = rnd.uniform(0.1, 0.95)
        a = rnd.uniform(0, TAU)
        d = Vector((math.cos(a), math.sin(a), 0))
        p = Vector((0, 0, length * t)) + d * rad(t) * 0.9
        tip = p + d * rnd.uniform(0.03, 0.07) * (r0 / 0.05) + Vector((0, 0, rnd.uniform(0.04, 0.09))) * (r0 / 0.05)
        _merge(pc, cone('hair', p, tip, 0.006 * (r0 / 0.05), 'c_spider_hair', n=3))
    return pc


def _merge(pc, other):
    other.orient()
    off = len(pc.v)
    pc.v += other.v
    for f, uv, m in zip(other.f, other.uv, other.m):
        pc.f.append([i + off for i in f])
        pc.uv.append(uv)
        pc.m.append(m)


def build_spider():
    reset()
    objs = []
    # cephalothorax: a domed carapace, the head raised in front; eyes, chelicerae with fangs, palps
    def push(p, d):
        q = p.copy()
        if d.y < -0.2:                       # head region, raised
            q.z += 0.05 * (-d.y - 0.2) * max(0.0, d.z + 0.3)
        q.z -= 0.04 * max(0.0, -d.z) ** 2    # flatter underside
        q += d * noise.noise(p * 14.0) * 0.004
        return q
    ceph = C.ellip('ceph', (0, 0, 0), (0.2, 0.27, 0.13), 'c_chitin', 18, 12, push=push)
    for sx, sy, sz, r in ((0.035, -0.245, 0.085, 0.024), (0.075, -0.225, 0.08, 0.016), (0.05, -0.2, 0.115, 0.017),
                          (0.095, -0.18, 0.095, 0.013), (0.02, -0.2, 0.125, 0.012)):
        for s in (1, -1):
            _merge(ceph, C.ellip('eye', (s * sx, sy, sz), (r, r, r), 'c_spider_eye', 10, 6))
    for s in (1, -1):
        che = C.tube('chel', [(s * 0.045, -0.22, 0.0), (s * 0.05, -0.28, -0.05), (s * 0.04, -0.3, -0.12)], [0.05, 0.045, 0.032], 'c_chitin', n=9)
        _merge(ceph, che)
        fang = C.tube('fang', [(s * 0.04, -0.3, -0.12), (s * 0.03, -0.305, -0.17), (s * 0.012, -0.285, -0.2), (0.0, -0.26, -0.205)],
                      lambda t: 0.018 * (1 - t) + 0.001, 'c_claw', n=6)
        _merge(ceph, fang)
        palp = C.tube('palp', [(s * 0.1, -0.2, -0.04), (s * 0.15, -0.32, 0.02), (s * 0.17, -0.42, -0.06), (s * 0.16, -0.46, -0.15)],
                      [0.03, 0.026, 0.024, 0.02], 'c_chitin', n=7)
        _merge(ceph, palp)
        # bristles on the head
    rnd = random.Random(5)
    for k in range(60):
        a = rnd.uniform(0, TAU)
        b = rnd.uniform(0.1, 1.2)
        d = Vector((math.sin(b) * math.cos(a), math.sin(b) * math.sin(a), math.cos(b)))
        p = Vector((d.x * 0.2, d.y * 0.27, d.z * 0.13))
        _merge(ceph, cone('hair', p, p + d * 0.05 + Vector((0, 0.03, 0.01)), 0.005, 'c_spider_hair', n=3))
    ceph.v = [v * 1.2 for v in ceph.v]
    objs.append(ceph.build(None))
    # abdomen: a big egg with a pedicel in front, spinnerets behind, scattered hairs
    def push2(p, d):
        q = p.copy()
        q += d * noise.noise(p * 9.0) * 0.008
        if d.y > 0.85:
            q.y += 0.02
        return q
    abd = C.ellip('abd', (0, 0, 0), (0.3, 0.42, 0.28), 'c_abd', 22, 14, push=push2)
    _merge(abd, C.tube('pedicel', [(0, -0.46, -0.02), (0, -0.38, -0.01)], [0.05, 0.07], 'c_chitin', n=8))
    for s in (1, 0, -1):
        _merge(abd, cone('spin', (s * 0.03, 0.4, -0.06), (s * 0.04, 0.47, -0.08), 0.022, 'c_chitin_band', n=6))
    for k in range(140):
        a = rnd.uniform(0, TAU)
        b = rnd.uniform(0.05, 2.4)
        d = Vector((math.sin(b) * math.cos(a), math.sin(b) * math.sin(a), math.cos(b)))
        p = Vector((d.x * 0.3, d.y * 0.42, d.z * 0.28))
        _merge(abd, cone('hair', p, p + d * rnd.uniform(0.03, 0.06) + Vector((0, 0.04, 0)), 0.0055, 'c_spider_hair', n=3))
    abd.v = [v * 1.25 for v in abd.v]
    objs.append(abd.build(None))
    objs.append(spider_leg('femur', 0.8, 0.075, 0.058, 26, 1).build(None))
    objs.append(spider_leg('tibia', 0.85, 0.058, 0.042, 22, 2).build(None))
    objs.append(spider_leg('tarsus', 0.6, 0.042, 0.022, 12, 3, claw=True).build(None))
    for o in objs:
        M.metric_uv(o)
        print('TRIS', o.name, sum(len(p.vertices) - 2 for p in o.data.polygons))
    select_only(*objs)
    os.makedirs(M.OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(M.OUT, 'spider.glb'), export_format='GLB', export_image_format='NONE',
                              export_animations=False, export_skins=False, export_yup=True)
    print('WROTE spider')


BUILDS = [('wolf', build_wolf), ('bat', build_bat), ('spider', build_spider)]
for nm, fn in BUILDS:
    if ONLY is None or nm in ONLY:
        fn()
