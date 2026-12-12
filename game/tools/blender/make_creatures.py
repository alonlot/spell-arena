# Blender (headless): humanoid creatures on the same 65-bone Quaternius UAL2 skeleton (CC0) as the knights
# and wizards, so they share the baked clips (char_anims.glb) and the Rig code in Godot:
#   skeleton, skeleton_archer, bone_lord (bones, rusted gear, cloth), lich (bones in a tattered robe),
#   ghoul (the mannequin body made gaunt, a fanged head, claws), wraith (a floating hooded shroud),
#   golem (boulders on the bones), treant (bark logs, twig fingers, a leafy crown).
# Bones, rocks and bark are rigid pieces on their bones; cloth gets weights from the body like the
# robes in make_skinned_chars.py (whose helpers this script reuses). Materials are names only; Godot
# swaps them (CharMats). Also writes bone_pile.glb (a heap of bones for a collapsed skeleton).
# Output: assets/models/chars/<name>.glb
# Run: blender -b -P game/tools/blender/make_creatures.py [-- --only skeleton,golem]
import bpy, bmesh, math, os, sys, random
import numpy as np
from mathutils import Vector, Matrix, noise

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
_argv = sys.argv
sys.argv = [_argv[0], '--', '--only', '_none_']
import make_skinned_chars as M  # noqa: E402  (helpers only: --only _none_ builds nothing)
sys.argv = _argv
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
ONLY = ARGS[ARGS.index('--only') + 1].split(',') if '--only' in ARGS else None
TAU = math.pi * 2.0
Piece = M.Piece
_metric_uv = M.metric_uv


def _metric_uv_safe(ob):
    if len(ob.data.polygons):
        _metric_uv(ob)


M.metric_uv = _metric_uv_safe

M.PREVIEW.update({
    'c_bone': (None, (0.85, 0.8, 0.68), 0.7, 0.0), 'c_bone_dark': (None, (0.55, 0.5, 0.42), 0.7, 0.0),
    'c_socket': (None, (0.02, 0.015, 0.01), 0.9, 0.0), 'c_soul': (None, (0.4, 0.9, 1.0), 0.3, 0.0),
    'c_soul_red': (None, (1.0, 0.3, 0.1), 0.3, 0.0), 'c_tooth': (None, (0.9, 0.86, 0.7), 0.4, 0.0),
    'c_rust': ('dark_steel', (0.45, 0.3, 0.2), 0.7, 0.6), 'c_rag': ('burlap', (0.35, 0.3, 0.25), 0.95, 0.0),
    'c_rag_red': ('wool', (0.35, 0.06, 0.05), 0.95, 0.0), 'c_lich_robe': ('wool', (0.12, 0.08, 0.16), 0.9, 0.0),
    'c_lich_trim': ('linen', (0.55, 0.45, 0.2), 0.7, 0.0), 'c_gold': (None, (0.85, 0.65, 0.25), 0.35, 1.0),
    'c_flesh': ('leather', (0.55, 0.6, 0.5), 0.6, 0.0), 'c_flesh_dark': ('leather', (0.35, 0.38, 0.32), 0.6, 0.0),
    'c_claw': (None, (0.15, 0.13, 0.1), 0.35, 0.0), 'c_wraith': ('wool', (0.08, 0.09, 0.12), 0.9, 0.0),
    'c_stone': (None, (0.5, 0.48, 0.45), 0.9, 0.0), 'c_stone_eye': (None, (1.0, 0.6, 0.2), 0.3, 0.0),
    'c_bark': (None, (0.35, 0.25, 0.18), 0.9, 0.0), 'c_moss': (None, (0.25, 0.4, 0.12), 0.9, 0.0),
    'c_leaf': (None, (0.3, 0.5, 0.15), 0.8, 0.0), 'c_wood_eye': (None, (0.9, 1.0, 0.4), 0.3, 0.0),
    'c_hood': ('wool', (0.25, 0.22, 0.18), 0.9, 0.0),
})


# ---------------------------------------------------------------- geometry helpers
def frames(pts):
    """Parallel-transport frames (tangent, normal, binormal) along a polyline."""
    n = len(pts)
    T = []
    for i in range(n):
        a = pts[max(0, i - 1)]
        b = pts[min(n - 1, i + 1)]
        T.append((b - a).normalized())
    ref = Vector((0, 0, 1)) if abs(T[0].z) < 0.9 else Vector((1, 0, 0))
    N = [(ref - T[0] * ref.dot(T[0])).normalized()]
    for i in range(1, n):
        v = N[-1] - T[i] * N[-1].dot(T[i])
        if v.length < 1e-6:
            v = (ref - T[i] * ref.dot(T[i]))
        N.append(v.normalized())
    B = [t.cross(nn) for t, nn in zip(T, N)]
    return T, N, B


def tube(name, pts, radii, m, n=8, caps=True, squash=1.0, jitter=None, mat_fn=None):
    """A closed tube through pts with radius radii[i] (or a function of t in 0..1). squash flattens it
    along the normal; jitter(p, d, t) -> offset adds bumps."""
    pts = [Vector(p) for p in pts]
    T, N, B = frames(pts)
    rings = []
    k = len(pts)
    for i, p in enumerate(pts):
        t = i / max(1, k - 1)
        r = radii(t) if callable(radii) else radii[i]
        ring = []
        for j in range(n):
            a = TAU * j / n
            d = N[i] * math.cos(a) * squash + B[i] * math.sin(a)
            q = p + d * r
            if jitter:
                q = q + jitter(q, d, t)
            ring.append(q)
        rings.append(ring)
    pc = Piece(name, None)
    ids = pc.loft(rings, mat_fn or (lambda i, j: m))
    if caps:
        pc.cap(ids[-1], pts[-1] + T[-1] * 0.002, m)
        pc.cap(ids[0], pts[0] - T[0] * 0.002, m, flip=True)
    fix_winding(pc, rings[0])
    return pc


def fix_winding(pc, ring0, _unused=None):
    """Lofted rings wind either way: make the first quad (on ring 0) face away from the axis, else flip all."""
    f = pc.f[0]
    a, b, c = pc.v[f[0]], pc.v[f[1]], pc.v[f[2]]
    nrm = (b - a).cross(c - a)
    mid = (a + b + c) / 3
    rc = sum((Vector(p) for p in ring0), Vector()) / len(ring0)
    if nrm.dot(mid - rc) < 0:
        pc.f = [list(reversed(ff)) for ff in pc.f]
        pc.uv = [list(reversed(u)) for u in pc.uv]


def bone_profile(r, knob=0.8, w=0.13):
    """A long bone: thin shaft, knobby ends."""
    def f(t):
        return r * (1.0 + knob * math.exp(-(t / w) ** 2) + knob * math.exp(-((1 - t) / w) ** 2))
    return f


def seg_pts(a, b, n):
    a, b = Vector(a), Vector(b)
    return [a.lerp(b, i / (n - 1)) for i in range(n)]


def ellip(name, center, radii, m, seg=12, rings=8, keep=None, push=None, bones=None):
    pc = M.sphere_piece(name, center, radii, m, seg, rings, keep, push)
    if bones:
        M.rigid(pc, bones)
    return pc


def rock(name, center, axis, r_along, r_perp, m, seed=0, sub=2, rough=0.22):
    """A boulder: an icosphere stretched along axis, its surface broken by noise into flat facets."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=1.0)
    axis = Vector(axis).normalized()
    ref = Vector((0, 0, 1)) if abs(axis.z) < 0.9 else Vector((1, 0, 0))
    u = (ref - axis * ref.dot(axis)).normalized()
    w = axis.cross(u)
    rnd = Vector((seed * 1.37, seed * 2.11, seed * 0.73))
    pc = Piece(name, 'center')
    for v in bm.verts:
        d = v.co.normalized()
        n1 = noise.noise(d * 1.6 + rnd)
        n2 = noise.noise(d * 4.0 + rnd * 2.0)
        s = 1.0 + rough * n1 + rough * 0.35 * n2
        # a few flat cleavage planes, like split stone
        for kk in range(3):
            pn = Vector((math.sin(seed * 3.1 + kk * 2.3), math.cos(seed * 1.7 + kk * 1.9), math.sin(seed + kk * 4.1))).normalized()
            dd = d.dot(pn)
            if dd > 0.55:
                s = min(s, 0.62 / max(dd, 1e-3) * (1.0 + rough * 0.3 * n2))
        # flatten the bottom and the top a little: rocks rest on faces
        p = axis * d.z * r_along * s + u * d.x * r_perp * s + w * d.y * r_perp * s * 0.92
        pc.add_v(Vector(center) + p)
    for f in bm.faces:
        ids = [v.index for v in f.verts]
        uv = [(pc.v[i].x + pc.v[i].y * 0.7, pc.v[i].z + pc.v[i].y * 0.3) for i in ids]
        pc.face(ids, uv, m(pc, ids) if callable(m) else m)
    bm.free()
    return pc


def finish_rigid(base, pieces, name, flat=()):
    """No body: every face of the mannequin is dropped; only the pieces remain. Faces with a material in
    flat get flat shading (broken stone)."""
    ob = M.finish(base, pieces, name, body_mat=lambda f, doms, zc, src: None)
    if flat:
        names = [m.name for m in ob.data.materials]
        for p in ob.data.polygons:
            if names[p.material_index] in flat:
                p.use_smooth = False
    return ob


def B(base, name):
    """Head and tail of a rest bone (armature space)."""
    b = base.arm.data.bones[name]
    mw = base.arm.matrix_world
    return mw @ b.head_local, mw @ b.tail_local


# ---------------------------------------------------------------- bones
FING = ('index', 'middle', 'ring', 'pinky', 'thumb')


def skull(base, P, scale=1.0, eye='c_soul', bone_m='c_bone', jaw_open=0.0, socket='c_socket', fangs=False):
    """Cranium, face with sockets and nose hole, cheekbones, teeth, mandible and glowing eye points."""
    h0, h1 = B(base, 'Head')
    C = Vector((0, 0.006, h0.z + 0.13 * scale))
    s = scale
    eyes = [Vector((x, -0.85, 0.25)).normalized() for x in (0.42, -0.42)]

    def face_m(d):
        for e in eyes:
            if d.dot(e) > 0.935:
                return socket
        if d.y < -0.9 and -0.35 < d.z < 0.02 and abs(d.x) < 0.17:
            return socket
        return bone_m

    def face_push(p, d):
        q = p.copy()
        for e in eyes:
            k = d.dot(e)
            if k > 0.88:
                q -= d * 0.024 * s * ((k - 0.88) / 0.12) ** 0.6
        # brow ridge
        if d.y < -0.6 and 0.3 < d.z < 0.55:
            q += d * 0.006 * s
        return q
    cr = ellip('cranium', C, (0.074 * s, 0.092 * s, 0.084 * s), bone_m, 18, 12,
               keep=lambda d: not (d.y < -0.4 and d.z < 0.38),
               push=lambda p, d: p + Vector((0, 0, 0.01 * s)) * max(0.0, d.z))
    M.rigid(cr, {'Head': 1.0})
    fc = M.sphere_piece('face', C + Vector((0, -0.028 * s, -0.04 * s)), (0.06 * s, 0.066 * s, 0.06 * s), face_m, 20, 14,
                        keep=lambda d: d.y < 0.25, push=face_push)
    M.rigid(fc, {'Head': 1.0})
    P += [cr, fc]
    for sx in (1, -1):
        cb = ellip('cheek', C + Vector((sx * 0.056 * s, -0.05 * s, -0.058 * s)), (0.018 * s, 0.03 * s, 0.014 * s), bone_m, 8, 5,
                   bones={'Head': 1.0})
        P.append(cb)
        e = C + Vector((sx * 0.026 * s, -0.072 * s, -0.026 * s))
        P.append(ellip('eye', e, (0.009 * s, 0.006 * s, 0.009 * s), eye, 8, 5, bones={'Head': 1.0}))
    # teeth: upper row on the maxilla, lower row on the mandible
    zt = C.z - 0.093 * s
    for row, dz in (('up', 0.0), ('lo', -0.014 * s - jaw_open)):
        for k in range(10):
            a = -1.15 + 2.3 * k / 9
            r = 0.034 * s
            p = Vector((math.sin(a) * r, C.y - 0.07 * s + (1 - math.cos(a)) * r * 0.9, zt + dz))
            ln = (0.012 if not fangs or k not in (2, 7) else 0.03) * s
            t = tube('tooth', [p + Vector((0, 0, 0.006 * s if row == 'up' else -0.006 * s)), p - Vector((0, 0, ln * 0.6 if row == 'up' else -ln * 0.6))],
                     lambda tt: 0.0045 * s * (1 - 0.5 * tt), 'c_tooth', 5)
            M.rigid(t, {'Head': 1.0})
            P.append(t)
    # mandible: hinge, ramus down, body forward to the chin
    jaw = []
    for sx in (1, -1):
        jaw.append([C + Vector((sx * 0.058 * s, -0.012 * s, -0.07 * s)), C + Vector((sx * 0.056 * s, -0.022 * s, -0.115 * s - jaw_open)),
                    C + Vector((sx * 0.038 * s, -0.07 * s, -0.122 * s - jaw_open)), C + Vector((0, -0.09 * s, -0.12 * s - jaw_open))])
    pts = jaw[0] + list(reversed(jaw[1][:-1]))
    t = tube('jaw', pts, lambda tt: 0.009 * s, bone_m, 6)
    M.rigid(t, {'Head': 1.0})
    P.append(t)
    return C


def spine(base, P, back=0.045, m='c_bone', r=1.0):
    pts = []
    for nm in ('pelvis', 'spine_01', 'spine_02', 'spine_03', 'neck_01'):
        h, t = B(base, nm)
        pts.append(h)
    pts.append(B(base, 'neck_01')[1])
    zs = np.linspace(pts[0].z + 0.05, pts[-1].z, 15)
    for i, z in enumerate(zs):
        # interpolate along the bone chain
        for k in range(len(pts) - 1):
            if pts[k].z <= z <= pts[k + 1].z:
                f = (z - pts[k].z) / max(1e-6, pts[k + 1].z - pts[k].z)
                c = pts[k].lerp(pts[k + 1], f)
                break
        nm = 'neck_01' if z > 1.48 else ('spine_03' if z > 1.32 else ('spine_02' if z > 1.17 else ('spine_01' if z > 1.05 else 'pelvis')))
        bk = back * (0.6 if z > 1.48 else 1.0)
        rr = (0.02 if z < 1.48 else 0.014) * r
        c = c + Vector((0, bk, 0))
        v = tube('vert', [c - Vector((0, 0, 0.011)), c + Vector((0, 0, 0.011))], lambda t: rr, m, 8)
        sp = tube('proc', [c + Vector((0, rr * 0.6, 0)), c + Vector((0, rr * 0.6 + 0.022 * r, -0.008))], lambda t: 0.006 * r * (1 - 0.6 * t), m, 5)
        for pc in (v, sp):
            M.rigid(pc, {nm: 1.0})
            P.append(pc)


def ribcage(base, P, m='c_bone', r=1.0, n=7, width=1.0, inner_m=None):
    s3 = B(base, 'spine_03')[0]
    for k in range(n):
        z0 = 1.455 - k * 0.045
        a = (0.085 + 0.055 * math.sin(math.pi * (k + 1.5) / (n + 1))) * width
        b = 0.1 + 0.01 * math.sin(math.pi * k / n)
        cy = 0.0
        end = math.pi * (0.94 if k < n - 2 else 0.72)
        for sx in (1, -1):
            pts = []
            for i in range(11):
                ph = 0.12 + (end - 0.12) * i / 10
                x = sx * (a * math.sin(ph) + 0.018)
                y = cy + 0.045 + b * math.cos(ph) * (1.0 if math.cos(ph) < 0 else 0.55)
                z = z0 - 0.06 * (ph / math.pi) ** 1.4
                pts.append(Vector((x, y, z)))
            t = tube('rib', pts, lambda tt: 0.0085 * r * (1 - 0.3 * tt), m, 6, squash=0.55)
            bn = {'spine_03': 1.0} if z0 > 1.33 else {'spine_02': 0.6, 'spine_03': 0.4}
            M.rigid(t, bn)
            P.append(t)
    # sternum
    st = tube('sternum', [Vector((0, -0.105, 1.45)), Vector((0, -0.112, 1.36)), Vector((0, -0.1, 1.27))],
              lambda tt: 0.016 * r * (1 - 0.4 * tt), m, 8, squash=0.4)
    M.rigid(st, {'spine_03': 1.0})
    P.append(st)
    if inner_m:
        core = ellip('core', (0, -0.01, 1.36), (0.045, 0.045, 0.05), inner_m, 10, 7, bones={'spine_03': 1.0})
        P.append(core)


def girdles(base, P, m='c_bone', r=1.0):
    for sx, sd in ((1, 'l'), (-1, 'r')):
        # clavicle and shoulder blade
        c = tube('clav', [Vector((sx * 0.02, -0.085, 1.47)), Vector((sx * 0.1, -0.06, 1.485)), Vector((sx * 0.18, 0.0, 1.47))],
                 lambda t: 0.009 * r, m, 6)
        M.rigid(c, {'clavicle_' + sd: 1.0})
        sc = ellip('scap', (sx * 0.1, 0.115, 1.4), (0.042, 0.007, 0.058), m, 10, 6, bones={'clavicle_' + sd: 0.7, 'spine_03': 0.3})
        P += [c, sc]
        # pelvis wing (ilium) and hip socket
        ic = Vector((sx * 0.085, 0.02, 1.0))
        rot = Matrix.Rotation(-sx * 0.6, 3, 'Z') @ Matrix.Rotation(0.25, 3, 'X')
        il = ellip('ilium', ic, (0.06, 0.01 * r, 0.05), m, 12, 8, keep=lambda d: d.z > -0.35, push=lambda p, d, ic=ic, rot=rot: ic + rot @ (p - ic) + Vector((0, 0, 0.012)) * d.z,
                   bones={'pelvis': 1.0})
        pub = tube('pubis', [Vector((sx * 0.09, 0.0, 0.94)), Vector((sx * 0.04, -0.05, 0.9)), Vector((0, -0.06, 0.9))], lambda t: 0.012 * r, m, 6)
        M.rigid(pub, {'pelvis': 1.0})
        P += [il, pub]
    sac = ellip('sacrum', (0, 0.065, 0.985), (0.035, 0.022, 0.055), m, 8, 6, bones={'pelvis': 1.0})
    P.append(sac)


def limbs(base, P, m='c_bone', r=1.0, claws=None, fingers=True):
    for sd in ('l', 'r'):
        h, t = B(base, 'upperarm_' + sd)
        P.append(_lb('humerus', h, t, 0.0135 * r, m, {'upperarm_' + sd: 1.0}))
        h, t = B(base, 'lowerarm_' + sd)
        for dy in (-0.011, 0.011):
            o = Vector((0, dy, 0))
            P.append(_lb('forearm', h + o * 0.4, t + o, 0.0085 * r, m, {'lowerarm_' + sd: 1.0}, knob=0.5))
        hh, ht = B(base, 'hand_' + sd)
        P.append(ellip('carpal', hh.lerp(ht, 0.5), (0.03, 0.022, 0.012), m, 8, 5, bones={'hand_' + sd: 1.0}))
        if fingers:
            for f in FING:
                f1 = B(base, f + '_01_' + sd)[0]
                mc = tube('meta', seg_pts(hh.lerp(ht, 0.6) + (f1 - hh) * 0.1, f1, 3), lambda tt: 0.0055 * r, m, 5)
                M.rigid(mc, {'hand_' + sd: 1.0})
                P.append(mc)
                for k in (1, 2, 3):
                    a, b = B(base, '%s_0%d_%s' % (f, k, sd))
                    if k == 3:
                        b = B(base, '%s_04_leaf_%s' % (f, sd))[0]
                        if claws:
                            b = a + (b - a) * 1.5
                    rr = 0.0052 * r * (1 - 0.12 * k)
                    ph = tube('phal', seg_pts(a, b, 3), (lambda tt, rr=rr: rr * (1.0 + 0.3 * math.exp(-(tt / 0.2) ** 2))), m, 5)
                    M.rigid(ph, {'%s_0%d_%s' % (f, k, sd): 1.0})
                    P.append(ph)
                    if k == 3 and claws:
                        d = (b - a).normalized()
                        cl = tube('claw', [b - d * 0.004, b + d * 0.035 * claws + Vector((0, 0, -0.012 * claws))],
                                  lambda tt: 0.005 * r * (1 - tt) + 0.0004, 'c_claw', 5)
                        M.rigid(cl, {'%s_03_%s' % (f, sd): 1.0})
                        P.append(cl)
        # legs
        h, t = B(base, 'thigh_' + sd)
        P.append(_lb('femur', h + Vector((0.012 if sd == 'l' else -0.012, 0, -0.02)), t, 0.017 * r, m, {'thigh_' + sd: 1.0}))
        P.append(ellip('patella', t + Vector((0, -0.04, 0.01)), (0.022, 0.012, 0.025), m, 8, 5, bones={'calf_' + sd: 1.0}))
        h, t = B(base, 'calf_' + sd)
        P.append(_lb('tibia', h + Vector((0, -0.008, -0.01)), t, 0.014 * r, m, {'calf_' + sd: 1.0}))
        P.append(_lb('fibula', h + Vector((0.022 if sd == 'l' else -0.022, 0.01, -0.04)), t + Vector((0.02 if sd == 'l' else -0.02, 0.01, 0.01)),
                     0.006 * r, m, {'calf_' + sd: 1.0}, knob=0.6))
        fh, ft = B(base, 'foot_' + sd)
        P.append(ellip('heel', fh + Vector((0, 0.03, -0.065)), (0.028, 0.04, 0.025), m, 8, 5, bones={'foot_' + sd: 1.0}))
        bh, bt = B(base, 'ball_' + sd)
        for k in range(5):
            x = (k - 2) * 0.014
            a = fh + Vector((x * 0.6, -0.03, -0.06))
            b = bh + Vector((x, 0, 0.005))
            c = bt + Vector((x * 1.1, 0, 0.0)) + Vector((0, 0.025 * abs(k - 1) * 0.3, 0))
            mt = tube('metat', seg_pts(a, b, 3), lambda tt: 0.0065 * r, m, 5)
            M.rigid(mt, {'foot_' + sd: 1.0})
            toe = tube('toe', seg_pts(b, c, 3), lambda tt: 0.006 * r * (1 - 0.3 * tt), m, 5)
            M.rigid(toe, {'ball_' + sd: 1.0})
            P += [mt, toe]


def _lb(name, a, b, r, m, bones, knob=0.8):
    t = tube(name, seg_pts(a, b, 9), bone_profile(r, knob), m, 8)
    M.rigid(t, bones)
    return t


def skeleton_body(base, P, r=1.0, eye='c_soul', claws=None, ribs_core=None, m='c_bone'):
    C = skull(base, P, 1.0, eye, m)
    spine(base, P, m=m, r=r)
    ribcage(base, P, m, r, inner_m=ribs_core)
    girdles(base, P, m, r)
    limbs(base, P, m, r, claws)
    return C


# ---------------------------------------------------------------- cloth
def rag_skirt(base, P, z_top, z_bot, front=True, back=True, sides=False, m='c_rag', n=28, flare=0.06, ragged=0.08, seed=0.0, hip=1.0):
    """Tattered strips of cloth hanging from the hips (pelvis + skirt bones)."""
    zs = np.linspace(z_top, z_bot, 9)
    rnd = random.Random(int(seed * 1000) + 7)
    cut = [rnd.uniform(0.0, ragged) for _ in range(n)]
    rings = []
    for k, z in enumerate(zs):
        t = k / (len(zs) - 1)
        rx, ry = (0.165 + flare * t) * hip, (0.125 + flare * 0.8 * t) * hip
        ring = []
        for j in range(n):
            a = TAU * j / n
            rr = 1.0 / math.sqrt((math.sin(a) / rx) ** 2 + (math.cos(a) / ry) ** 2)
            rr *= 1.0 + 0.04 * math.sin(a * 9 + seed) * t
            zz = z + (cut[j] * t * t if k == len(zs) - 1 else cut[j] * t * t * 0.5)
            ring.append(Vector((math.sin(a) * rr, 0.01 - math.cos(a) * rr, zz)))
        rings.append(ring)
    pc = Piece('skirt', 'center')

    def keep(j):
        a = TAU * (j + 0.5) / n
        fr = math.cos(a) > 0.55
        bk = math.cos(a) < -0.55
        sd = not fr and not bk
        return (front and fr) or (back and bk) or (sides and sd)
    ids = [[pc.add_v(p) for p in r] for r in rings]
    for i in range(len(rings) - 1):
        for j in range(n):
            if not keep(j):
                continue
            j2 = (j + 1) % n
            q = [ids[i][j], ids[i][j2], ids[i + 1][j2], ids[i + 1][j]]
            uv = [(j * 0.04, -i * 0.1), ((j + 1) * 0.04, -i * 0.1), ((j + 1) * 0.04, -(i + 1) * 0.1), (j * 0.04, -(i + 1) * 0.1)]
            pc.face(q, uv, m)

    def w(i, p, d):
        sw, s = M.skirt_weights(p, z_top + 0.02, z_top - 0.2)
        return M.mix_w({'pelvis': 1.0}, sw, s)
    pc.w = [w(i, p, None) for i, p in enumerate(pc.v)]
    P.append(pc)


def hood(base, P, m='c_hood', inner='c_socket', scale=1.0, point=0.06, open_face=True, deep=0.0):
    head = base.pts(('Head',), 1.58, 2.0)
    hc = Vector(((head[:, 0].min() + head[:, 0].max()) / 2, (head[:, 1].min() + head[:, 1].max()) / 2, (head[:, 2].min() + head[:, 2].max()) / 2))
    hr = Vector(((head[:, 0].max() - head[:, 0].min()) / 2 + 0.05, (head[:, 1].max() - head[:, 1].min()) / 2 + 0.055,
                 (head[:, 2].max() - head[:, 2].min()) / 2 + 0.045)) * scale

    def push(p, d):
        q = p.copy()
        k = max(0.0, d.y * 0.7 + d.z * 0.7)
        q += Vector((0, point, point * 0.6)) * k ** 3
        if d.y < -0.3:
            q.y -= 0.03 + deep
        return q

    def keep(d):
        face = d.y < -0.42 and -0.8 < d.z < 0.6 and abs(d.x) < 0.78
        return (not face or not open_face) and d.z > -0.85
    h = M.sphere_piece('hood', hc + Vector((0, 0.012, 0.01)), hr, lambda d: m, 20, 14, keep, push)
    M.rigid(h, {'Head': 0.85, 'neck_01': 0.15})
    h.orient(base)
    hin = Piece('hood_in', None)
    hin.v = [hc + (p - hc) * 0.96 for p in h.v]
    hin.f = [list(reversed(f)) for f in h.f]
    hin.uv = [list(reversed(u)) for u in h.uv]
    hin.m = [inner for _ in h.m]
    hin.w = h.w
    P += [h, hin]
    return hc, hr


def mantle(base, P, m='c_hood', n=36, z0=1.62, depth=0.3, ragged=0.05, seed=1.0):
    mz = np.linspace(z0, z0 - depth, 8)
    rnd = random.Random(int(seed * 100))
    cut = [rnd.uniform(0, ragged) for _ in range(n)]
    rings = []
    for k, z in enumerate(mz):
        t = k / (len(mz) - 1)
        rx, ry = 0.105 + 0.3 * t ** 0.7, 0.1 + 0.14 * t ** 0.8
        ring = []
        for j in range(n):
            a = TAU * j / n
            rr = 1.0 / math.sqrt((math.sin(a) / rx) ** 2 + (math.cos(a) / ry) ** 2)
            zz = z + 0.05 * t * abs(math.sin(a)) ** 2 - cut[j] * t * t
            ring.append(Vector((math.sin(a) * rr, 0.01 - math.cos(a) * rr, zz)))
        rings.append(ring)
    pc = Piece('mantle')
    pc.loft(rings, lambda i, j: m)
    M.weights_from_body(base, pc, 6)
    P.append(pc)


def robe(base, P, m='c_lich_robe', trim='c_lich_trim', hem=0.05, ragged=0.1, n=40, flare=1.0, seed=2.0, top=1.56, no_legs=False, cuff=0.13):
    zs = [top, top - 0.03, top - 0.07, top - 0.12, top - 0.18, top - 0.25, top - 0.33, top - 0.41, top - 0.48, 1.02, 0.96, 0.88,
          0.78, 0.66, 0.54, 0.42, 0.30, 0.19, 0.10, hem]
    hip = {}
    rnd = random.Random(int(seed * 10))
    cut = [rnd.uniform(0, ragged) * (0.5 + 0.5 * abs(math.sin(j * 1.7))) for j in range(n)]

    def off(z, a):
        return 0.035 + (0.012 if z > 1.3 else 0.0)

    def skirt(z, ang, c, r):
        if z >= 1.0:
            if abs(z - 1.02) < 0.01:
                hip['c'], hip['r'] = c, r
            return c, r
        c0, r0 = hip['c'], hip['r']
        t = (1.02 - z) / (1.02 - hem)
        rx, ry = 0.2 + 0.15 * flare * t ** 1.1, 0.15 + 0.12 * flare * t ** 1.1
        target = np.array([1.0 / math.sqrt((math.sin(a) / rx) ** 2 + (math.cos(a) / ry) ** 2) for a in ang])
        rr = np.maximum(r0 * (1 - t) + target * t, r if not no_legs else r * 0)
        rr = rr * np.array([1.0 + M.folds(a, 0.07 * t ** 1.2, seed) for a in ang])
        return c0, rr
    rings = M.torso_rings(base, zs, n, off, skirt, 4, 4)
    for k, ring in enumerate(rings):
        if zs[k] < 0.5:
            t = (0.5 - zs[k]) / (0.5 - hem)
            for j, p in enumerate(ring):
                p.z += cut[j] * t * t
    pc = Piece('robe')

    def mf(i, j):
        if i >= len(zs) - 2:
            return trim if ragged < 0.03 else m
        if i == 9:
            return 'c_leather'
        return m
    pc.loft(rings, mf)

    def w(i, p, d):
        sw, s = M.skirt_weights(p, 1.0, 0.78)
        return M.mix_w(d, sw, s)
    M.weights_from_body(base, pc, 4, w)
    P.append(pc)
    for side in ('l', 'r'):
        P.append(M.build_sleeve(base, side, 0.13, 0.7, 18, cuff, 1, m, trim if ragged < 0.03 else m))
    return rings


# ---------------------------------------------------------------- creatures
def build_skeleton(name='skeleton', archer=False):
    base = M.Base()
    P = []
    C = skeleton_body(base, P, 1.0, 'c_soul')
    if not archer:
        # a dented kettle helm and a rotten loincloth on a belt
        hm = ellip('helm', C + Vector((0, 0.004, 0.012)), (0.088, 0.104, 0.092), 'c_rust', 18, 10, keep=lambda d: d.z > -0.08,
                   push=lambda p, d: p + Vector((0, 0, 0.012)) * max(0.0, d.z) ** 4, bones={'Head': 1.0})
        brim = tube('brim', [C + Vector((math.sin(a) * 0.094, -math.cos(a) * 0.11, 0.0)) for a in np.linspace(0, TAU, 25)],
                    lambda t: 0.007, 'c_rust', 5, caps=False, squash=0.4)
        M.rigid(brim, {'Head': 1.0})
        nasal = tube('nasal', [C + Vector((0, -0.112, 0.004)), C + Vector((0, -0.112, -0.045))], lambda t: 0.007, 'c_rust', 5)
        M.rigid(nasal, {'Head': 1.0})
        P += [hm, brim, nasal]
        rag_skirt(base, P, 1.0, 0.62, True, True, False, 'c_rag', ragged=0.12, seed=1.0)
    else:
        hood(base, P, 'c_hood', 'c_socket', 1.0, 0.07)
        mantle(base, P, 'c_hood', depth=0.22, ragged=0.07)
        rag_skirt(base, P, 1.0, 0.7, True, True, True, 'c_rag', ragged=0.1, seed=3.0)
        # quiver on the back with arrows
        q0 = Vector((0.07, 0.15, 1.15))
        q1 = Vector((-0.1, 0.16, 1.55))
        qv = tube('quiver', seg_pts(q0, q1, 4), lambda t: 0.045, 'c_leather', 10)
        strap = tube('strap', [Vector((0.17, -0.02, 1.48)), Vector((0.1, -0.12, 1.3)), Vector((-0.08, -0.11, 1.1)), Vector((-0.15, 0.0, 1.02)),
                               Vector((-0.05, 0.13, 1.0))], lambda t: 0.012, 'c_leather', 5, squash=0.3)
        M.rigid(qv, {'spine_02': 0.5, 'spine_03': 0.5})
        M.weights_from_body(base, strap, 2)
        P += [qv, strap]
        d = (q1 - q0).normalized()
        for k in range(6):
            o = Vector((math.sin(k * 2.1) * 0.022, math.cos(k * 2.1) * 0.022, 0))
            a = q1 - d * 0.05 + o
            ar = tube('arrow', [a, a + d * 0.16], lambda t: 0.004, 'c_wood', 4)
            fl = tube('fletch', [a + d * 0.1, a + d * 0.16], lambda t: 0.012 * (1 - t) + 0.003, 'c_rag_red', 3, squash=0.2)
            M.rigid(ar, {'spine_03': 1.0})
            M.rigid(fl, {'spine_03': 1.0})
            P += [ar, fl]
    finish_rigid(base, P, name)
    M.export(name)


def build_bone_lord():
    base = M.Base()
    P = []
    C = skeleton_body(base, P, 1.35, 'c_soul_red', ribs_core='c_soul_red', m='c_bone_dark')
    # spiked crown
    cr = Piece('crown', None)
    lo, hi = [], []
    for j in range(16):
        a = TAU * j / 16
        r = 0.088
        lo.append(C + Vector((math.sin(a) * r, -math.cos(a) * r * 1.12, 0.035)))
        h = 0.11 if j % 2 == 0 else 0.04
        hi.append(C + Vector((math.sin(a) * r * 1.08, -math.cos(a) * r * 1.2, 0.035 + h)))
    ids = cr.loft([lo, hi], lambda i, j: 'c_gold')
    M.rigid(cr, {'Head': 1.0})
    cr2 = Piece('crown_in', None)
    cr2.v = list(cr.v)
    cr2.f = [list(reversed(f)) for f in cr.f]
    cr2.uv = [list(reversed(u)) for u in cr.uv]
    cr2.m = list(cr.m)
    cr2.w = cr.w
    P += [cr, cr2]
    # spiked pauldrons
    for sx, sd in ((1, 'l'), (-1, 'r')):
        c = Vector((sx * 0.22, 0.01, 1.5))
        pd = ellip('pauldron', c, (0.12, 0.13, 0.09), 'c_rust', 16, 10, keep=lambda d: d.z > -0.2,
                   push=lambda p, d: p + Vector((0, 0, 0.0)), bones={'clavicle_' + sd: 0.4, 'upperarm_' + sd: 0.6})
        P.append(pd)
        for k in range(3):
            base_p = c + Vector((sx * (0.03 + 0.04 * k), 0.03 - 0.04 * k, 0.07 - 0.015 * k))
            sp = tube('spike', [base_p, base_p + Vector((sx * 0.04, 0.0, 0.1))], lambda t: 0.018 * (1 - t) + 0.001, 'c_rust', 6)
            M.rigid(sp, {'clavicle_' + sd: 0.4, 'upperarm_' + sd: 0.6})
            P.append(sp)
    # mail skirt and a torn cape
    rag_skirt(base, P, 1.04, 0.55, True, True, True, 'c_mail', ragged=0.06, seed=4.0, hip=1.05)
    cape = Piece('cape')
    rows = []
    for k in range(10):
        t = k / 9
        z = 1.47 - 1.25 * t
        rnd = random.Random(k)
        row = []
        for j in range(12):
            u = j / 11 - 0.5
            x = u * (0.36 + 0.3 * t)
            y = 0.16 + 0.05 * t + 0.02 * math.sin(j * 1.3 + k)
            zz = z + (rnd.uniform(0, 0.18) if k == 9 else 0.0)
            row.append(Vector((x, y, zz)))
        rows.append(row)
    cape.loft(rows, lambda i, j: 'c_rag_red', closed=False)

    def cape_w(i, p, d):
        t = max(0.0, min(1.0, (1.47 - p.z) / 1.25))
        return {'spine_03': max(0.0, 1 - t * 3), 'cape_1': min(1.0, t * 3) * (1 - t), 'cape_2': t}
    cape.w = [cape_w(i, p, None) for i, p in enumerate(cape.v)]
    cb = Piece('cape_back', None)
    cb.v = [p + Vector((0, 0.004, 0)) for p in cape.v]
    cb.f = [list(reversed(f)) for f in cape.f]
    cb.uv = [list(reversed(u)) for u in cape.uv]
    cb.m = list(cape.m)
    cb.w = cape.w
    P += [cape, cb]
    finish_rigid(base, P, 'bone_lord')
    M.export('bone_lord')


def build_lich():
    base = M.Base()
    P = []
    C = skull(base, P, 1.0, 'c_soul', 'c_bone_dark', jaw_open=0.012)
    # hands stay bony: arms are covered by the sleeves
    limbs(base, P, 'c_bone_dark', 1.0, claws=0.8)
    robe(base, P, 'c_lich_robe', 'c_lich_trim', hem=0.04, ragged=0.12, seed=5.0)
    hood(base, P, 'c_lich_robe', 'c_socket', 1.05, 0.09, deep=0.01)
    mantle(base, P, 'c_lich_trim', depth=0.18, ragged=0.04, seed=2.0)
    # circlet with a soul gem, an amulet on the chest
    circ = tube('circlet', [C + Vector((math.sin(a) * 0.082, -math.cos(a) * 0.098, 0.03 - 0.02 * math.cos(a))) for a in np.linspace(0, TAU, 25)],
                lambda t: 0.006, 'c_gold', 5, caps=False)
    M.rigid(circ, {'Head': 1.0})
    gem = ellip('gem', C + Vector((0, -0.104, 0.058)), (0.012, 0.008, 0.016), 'c_soul', 8, 5, bones={'Head': 1.0})
    am = ellip('amulet', (0, -0.15, 1.33), (0.03, 0.012, 0.038), 'c_soul', 10, 6, bones={'spine_03': 1.0})
    amr = tube('amulet_rim', [Vector((math.sin(a) * 0.036, -0.152, 1.33 + math.cos(a) * 0.045)) for a in np.linspace(0, TAU, 17)],
               lambda t: 0.005, 'c_gold', 5, caps=False)
    M.rigid(amr, {'spine_03': 1.0})
    P += [circ, gem, am, amr]
    finish_rigid(base, P, 'lich')
    M.export('lich')


def build_wraith():
    base = M.Base()
    P = []
    C = skull(base, P, 0.95, 'c_soul', 'c_bone_dark', jaw_open=0.02)
    limbs_hands_only(base, P)
    robe(base, P, 'c_wraith', 'c_wraith', hem=0.25, ragged=0.35, seed=7.0, flare=0.7, no_legs=True, cuff=0.04)
    hood(base, P, 'c_wraith', 'c_socket', 1.15, 0.14, deep=0.03)
    mantle(base, P, 'c_wraith', depth=0.34, ragged=0.16, seed=6.0)
    finish_rigid(base, P, 'wraith')
    M.export('wraith')


def limbs_hands_only(base, P):
    for sd in ('l', 'r'):
        hh, ht = B(base, 'hand_' + sd)
        P.append(ellip('carpal', hh.lerp(ht, 0.5), (0.03, 0.022, 0.012), 'c_bone_dark', 8, 5, bones={'hand_' + sd: 1.0}))
        h, t = B(base, 'lowerarm_' + sd)
        for dy in (-0.011, 0.011):
            o = Vector((0, dy, 0))
            P.append(_lb('forearm', h.lerp(t, 0.5) + o * 0.4, t + o, 0.0085, 'c_bone_dark', {'lowerarm_' + sd: 1.0}, knob=0.5))
        for f in FING:
            for k in (1, 2, 3):
                a, b = B(base, '%s_0%d_%s' % (f, k, sd))
                if k == 3:
                    b = B(base, '%s_04_leaf_%s' % (f, sd))[0]
                    b = a + (b - a) * 2.2
                elif f != 'thumb':
                    b = a + (b - a) * 1.25
                ph = tube('phal', seg_pts(a, b, 3), lambda tt: 0.0055 * (1 - 0.5 * tt * (k == 3)), 'c_bone_dark', 5)
                M.rigid(ph, {'%s_0%d_%s' % (f, k, sd): 1.0})
                P.append(ph)


def build_ghoul():
    base = M.Base()
    P = []
    # gaunt: pull every body vertex toward its bone's axis (limbs and trunk), stretch the fingers
    me = base.body.data
    arm = base.arm
    for v in me.vertices:
        d = base.dom[v.index]
        if d not in arm.data.bones:
            continue
        b = arm.data.bones[d]
        h, t = b.head_local, b.tail_local
        ax = (t - h)
        L = ax.length
        if L < 1e-5:
            continue
        ax = ax / L
        p = v.co.copy()
        s = (p - h).dot(ax)
        foot = h + ax * s
        off = p - foot
        k = 1.0
        if d.startswith(('upperarm', 'lowerarm', 'thigh', 'calf')):
            k = 0.68
        elif d.startswith(('spine', 'pelvis')):
            k = 0.82
        elif d.startswith(FING):
            k = 0.85
        q = foot + off * k
        if d.startswith(FING):
            hh = arm.data.bones['hand_' + d[-1]].head_local
            q.x = hh.x + (q.x - hh.x) * 1.35
        v.co = q
    base.P = np.array([v.co[:] for v in me.vertices])
    C = skull(base, P, 1.06, 'c_soul_red', 'c_flesh', jaw_open=0.025, socket='c_socket', fangs=True)
    # ears
    for sx in (1, -1):
        e = tube('ear', [C + Vector((sx * 0.07, 0.01, 0.0)), C + Vector((sx * 0.12, 0.04, 0.05))], lambda t: 0.022 * (1 - t) + 0.002,
                 'c_flesh', 6, squash=0.3)
        M.rigid(e, {'Head': 1.0})
        P.append(e)
    # ribs pressing through the skin, a ridge of vertebrae
    ribcage(base, P, 'c_flesh_dark', 1.1, n=6, width=0.92)
    spine(base, P, back=0.06, m='c_flesh_dark', r=1.0)
    for sd in ('l', 'r'):
        for f in FING:
            a = B(base, '%s_03_%s' % (f, sd))[0]
            b = B(base, '%s_04_leaf_%s' % (f, sd))[0]
            hh = B(base, 'hand_' + sd)[0]
            a = hh + (a - hh) * 1.35
            b = hh + (b - hh) * 1.35
            d = (b - a).normalized()
            cl = tube('claw', [b - d * 0.01, b + d * 0.06 + Vector((0, 0, -0.025))], lambda tt: 0.007 * (1 - tt) + 0.0005, 'c_claw', 5)
            M.rigid(cl, {'%s_03_%s' % (f, sd): 1.0})
            P.append(cl)
    rag_skirt(base, P, 1.0, 0.72, True, True, False, 'c_rag', ragged=0.12, seed=8.0, hip=0.9)

    def body_mat(f, doms, zc, src):
        d = max(set(doms), key=doms.count)
        if d in ('Head',) or (d == 'neck_01' and zc > 1.6):
            return None
        return 'c_flesh_dark' if src == 'M_Joints' else 'c_flesh'
    M.finish(base, P, 'ghoul', body_mat=body_mat)
    M.export('ghoul')


def build_golem():
    base = M.Base()
    P = []
    rs = [0]

    def R(name, c, axis, ra, rp, bones, sub=2, rough=0.22):
        rs[0] += 1
        pc = rock(name, c, axis, ra, rp, 'c_stone', rs[0], sub, rough * 1.6)
        M.rigid(pc, bones)
        P.append(pc)
    R('pelvis', (0, 0.02, 0.98), (1, 0, 0), 0.2, 0.13, {'pelvis': 1.0})
    R('belly', (0, -0.01, 1.13), (1, 0, 0), 0.19, 0.14, {'spine_01': 1.0})
    R('chest', (0, 0.03, 1.36), (1, 0, 0), 0.32, 0.22, {'spine_02': 0.3, 'spine_03': 0.7})
    R('back', (0, 0.15, 1.45), (1, 0, 0), 0.22, 0.12, {'spine_03': 1.0})
    R('head', (0, -0.06, 1.62), (0, 0, 1), 0.1, 0.1, {'Head': 1.0})
    for sx in (1, -1):
        e = ellip('eye', (sx * 0.035, -0.172, 1.635), (0.02, 0.008, 0.009), 'c_stone_eye', 8, 5, bones={'Head': 1.0})
        P.append(e)
    for sx, sd in ((1, 'l'), (-1, 'r')):
        R('shoulder', (sx * 0.28, 0.02, 1.5), (sx, 0, 0.3), 0.17, 0.15, {'clavicle_' + sd: 0.3, 'upperarm_' + sd: 0.7})
        h, t = B(base, 'upperarm_' + sd)
        R('uarm', h.lerp(t, 0.55), t - h, 0.16, 0.11, {'upperarm_' + sd: 1.0})
        h, t = B(base, 'lowerarm_' + sd)
        R('farm', h.lerp(t, 0.55), t - h, 0.17, 0.13, {'lowerarm_' + sd: 1.0})
        hh, ht = B(base, 'hand_' + sd)
        R('fist', hh + (ht - hh).normalized() * 0.09, ht - hh, 0.1, 0.1, {'hand_' + sd: 1.0})
        for f in ('index', 'middle', 'ring', 'thumb'):
            a, b = B(base, f + '_02_' + sd)
            R('knuck', a, b - a, 0.035, 0.03, {f + '_02_' + sd: 1.0}, sub=1, rough=0.15)
        h, t = B(base, 'thigh_' + sd)
        R('thigh', h.lerp(t, 0.5), t - h, 0.22, 0.13, {'thigh_' + sd: 1.0})
        h, t = B(base, 'calf_' + sd)
        R('shin', h.lerp(t, 0.5), t - h, 0.21, 0.12, {'calf_' + sd: 1.0})
        fh, ft = B(base, 'foot_' + sd)
        R('foot', fh + Vector((0, -0.05, -0.05)), (0, 1, 0), 0.14, 0.08, {'foot_' + sd: 1.0})
        bh, bt = B(base, 'ball_' + sd)
        R('toe', bh.lerp(bt, 0.5), (0, 1, 0), 0.07, 0.055, {'ball_' + sd: 1.0}, sub=1)
    # glowing core between the chest stones
    P.append(ellip('core', (0, -0.16, 1.33), (0.06, 0.03, 0.07), 'c_stone_eye', 10, 6, bones={'spine_03': 1.0}))
    finish_rigid(base, P, 'golem', flat=('c_stone',))
    M.export('golem')


def build_treant():
    base = M.Base()
    P = []
    rnd = random.Random(11)

    def bark_j(q, d, t, amp=0.015, f=9.0):
        return d * amp * (noise.noise(q * f) + 0.4 * noise.noise(q * f * 2.7))

    def moss_fn(pc_rings_top):
        return None

    def log(name, a, b, r0, r1, bones, n=9, segs=6, amp=0.018):
        pts = seg_pts(a, b, segs)
        pc = tube(name, pts, lambda t: r0 + (r1 - r0) * t, 'c_bark', n, jitter=lambda q, d, t: bark_j(q, d, t, amp),
                  mat_fn=lambda i, j: 'c_moss' if (j in (0, 1, n - 1) and rnd.random() < 0.35) else 'c_bark')
        if isinstance(bones, dict):
            M.rigid(pc, bones)
        else:
            pc.w = [bones(p) for p in pc.v]
        P.append(pc)
        return pc
    # trunk: pelvis to neck, wide and gnarled, bending with the spine
    def trunk_w(p):
        z = p.z
        if z < 1.05:
            return {'pelvis': 1.0}
        if z < 1.17:
            return {'pelvis': (1.17 - z) / 0.12, 'spine_01': (z - 1.05) / 0.12}
        if z < 1.31:
            return {'spine_01': (1.31 - z) / 0.14, 'spine_02': (z - 1.17) / 0.14}
        if z < 1.47:
            return {'spine_02': (1.47 - z) / 0.16, 'spine_03': (z - 1.31) / 0.16}
        return {'spine_03': 1.0}
    zs = np.linspace(0.9, 1.62, 10)
    rings = []
    for k, z in enumerate(zs):
        t = k / 9
        rx = 0.2 + 0.07 * math.sin(t * math.pi * 0.9) + (0.04 if t > 0.75 else 0.0)
        ry = 0.15 + 0.04 * math.sin(t * math.pi)
        ring = []
        for j in range(16):
            a = TAU * j / 16
            p = Vector((math.sin(a) * rx, 0.02 - math.cos(a) * ry, z))
            p += Vector((math.sin(a), -math.cos(a), 0)) * 0.035 * (noise.noise(p * 7.0) + 0.5 * noise.noise(p * 19.0))
            ring.append(p)
        rings.append(ring)
    tr = Piece('trunk', 'center')
    tr.loft(rings, lambda i, j: 'c_moss' if (i > 6 and j in (7, 8, 9)) or (i < 2 and j % 5 == 0) else 'c_bark')
    tr.w = [trunk_w(p) for p in tr.v]
    fix_winding(tr, rings[0])
    P.append(tr)
    # head: a gnarled knot with hollow eyes, a mossy beard
    hd = rock('head', (0, -0.02, 1.7), (0, 0, 1), 0.14, 0.11, 'c_bark', 3, 2, 0.15)
    M.rigid(hd, {'Head': 1.0})
    P.append(hd)
    for sx in (1, -1):
        P.append(ellip('eye', (sx * 0.045, -0.125, 1.72), (0.018, 0.01, 0.012), 'c_wood_eye', 8, 5, bones={'Head': 1.0}))
    for k in range(7):
        x = (k - 3) * 0.025
        log('beard', Vector((x, -0.1, 1.64)), Vector((x * 1.3, -0.13, 1.45 - 0.04 * abs(k - 3))), 0.014, 0.004, {'Head': 1.0}, 5, 3, 0.004)
        P[-1].m = ['c_moss'] * len(P[-1].m)
    # crown: branches from the head and shoulders, leaf cards at their ends
    leaves = Piece('leaves', None)
    tips = []
    for k in range(9):
        a = TAU * k / 9 + rnd.uniform(-0.2, 0.2)
        root = Vector((math.sin(a) * 0.06, 0.03 - math.cos(a) * 0.05, 1.76))
        mid = root + Vector((math.sin(a) * 0.18, -math.cos(a) * 0.12 + 0.06, 0.22 + rnd.uniform(0, 0.08)))
        tip = mid + Vector((math.sin(a) * 0.16, -math.cos(a) * 0.1 + 0.05, 0.14 + rnd.uniform(0, 0.1)))
        log('branch', root, mid, 0.03, 0.018, {'Head': 1.0}, 6, 4, 0.006)
        log('twig', mid, tip, 0.018, 0.005, {'Head': 1.0}, 5, 3, 0.003)
        tips.append((tip, 'Head'))
        tips.append((mid.lerp(tip, 0.4) + Vector((0, 0, 0.04)), 'Head'))
    for sx, sd in ((1, 'l'), (-1, 'r')):
        for k in range(3):
            root = Vector((sx * (0.2 + 0.03 * k), 0.06 + 0.03 * k, 1.52))
            tip = root + Vector((sx * (0.12 + 0.06 * k), 0.1 + 0.05 * k, 0.32 - 0.06 * k))
            log('sbranch', root, tip, 0.025, 0.006, {'spine_03': 1.0}, 6, 4, 0.005)
            tips.append((tip, 'spine_03'))
    lw = []
    for tip, bone in tips:
        for c in range(5):
            cen = tip + Vector((rnd.uniform(-0.1, 0.1), rnd.uniform(-0.1, 0.1), rnd.uniform(-0.05, 0.1)))
            ang = rnd.uniform(0, TAU)
            s = rnd.uniform(0.16, 0.24)
            ax = Vector((math.cos(ang), math.sin(ang), rnd.uniform(-0.3, 0.3))).normalized() * s
            ay = Vector((0, 0, 1)).cross(ax).normalized() * s * 0.9 + Vector((0, 0, s * 0.4))
            ids = [leaves.add_v(cen - ax - ay), leaves.add_v(cen + ax - ay), leaves.add_v(cen + ax + ay), leaves.add_v(cen - ax + ay)]
            leaves.face(ids, [(0, 0), (1, 0), (1, 1), (0, 1)], 'c_leaf')
            lw += [{bone: 1.0}] * 4
    leaves.w = lw
    P.append(leaves)
    # limbs: bark logs; hands of long twig fingers; root feet
    for sx, sd in ((1, 'l'), (-1, 'r')):
        h, t = B(base, 'upperarm_' + sd)
        log('uarm', h + Vector((-sx * 0.05, 0, 0)), t, 0.075, 0.06, {'upperarm_' + sd: 1.0})
        h, t = B(base, 'lowerarm_' + sd)
        log('farm', h, t + (t - h).normalized() * 0.03, 0.065, 0.05, {'lowerarm_' + sd: 1.0})
        hh, ht = B(base, 'hand_' + sd)
        log('palm', hh, ht + (ht - hh).normalized() * 0.04, 0.05, 0.04, {'hand_' + sd: 1.0}, 8, 3, 0.008)
        for f in ('index', 'middle', 'ring', 'thumb'):
            for k in (1, 2, 3):
                a, b = B(base, '%s_0%d_%s' % (f, k, sd))
                if k == 3:
                    b = B(base, '%s_04_leaf_%s' % (f, sd))[0]
                d = (b - a)
                a2 = hh + (a - hh) * 1.3
                b2 = a2 + d * 1.6
                log('twigf', a2, b2, 0.018 - 0.004 * k, 0.014 - 0.004 * k, {'%s_0%d_%s' % (f, k, sd): 1.0}, 6, 3, 0.003)
        h, t = B(base, 'thigh_' + sd)
        log('thigh', h + Vector((0, 0, 0.04)), t, 0.1, 0.08, {'thigh_' + sd: 1.0})
        h, t = B(base, 'calf_' + sd)
        log('shin', h, t, 0.085, 0.09, {'calf_' + sd: 1.0})
        fh, ft = B(base, 'foot_' + sd)
        for k in range(4):
            a = -0.9 + 0.6 * k + (0.4 if sx < 0 else 0.0)
            d = Vector((math.sin(a) * sx * 0.6, -math.cos(a), 0))
            r0 = fh + Vector((0, 0, -0.05))
            r1 = r0 + d * 0.16 + Vector((0, 0, -0.05))
            r2 = r1 + d * 0.12 + Vector((0, 0, -0.02))
            log('root', r0, r1, 0.05, 0.03, {'foot_' + sd: 1.0}, 6, 3, 0.006)
            log('root2', r1, r2, 0.03, 0.008, {'foot_' + sd: 0.4, 'ball_' + sd: 0.6}, 5, 3, 0.004)
    finish_rigid(base, P, 'treant')
    M.export('treant')


def build_bone_pile():
    """A heap of loose bones and a skull (static) left by a collapsed skeleton."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    M._mats.clear()
    rnd = random.Random(3)
    P = []
    for k in range(16):
        L = rnd.uniform(0.18, 0.42)
        a = rnd.uniform(0, TAU)
        c = Vector((rnd.uniform(-0.35, 0.35), rnd.uniform(-0.35, 0.35), 0.03 + 0.03 * (k % 3)))
        d = Vector((math.cos(a), math.sin(a), rnd.uniform(-0.15, 0.15))).normalized()
        P.append(tube('bone', seg_pts(c - d * L / 2, c + d * L / 2, 7), bone_profile(rnd.uniform(0.011, 0.017)), 'c_bone', 7))
    for k in range(6):
        c = Vector((rnd.uniform(-0.25, 0.25), rnd.uniform(-0.25, 0.25), 0.03))
        a = rnd.uniform(0, TAU)
        pts = [c + Vector((math.cos(a + u) * 0.1, math.sin(a + u) * 0.1, 0.03 * math.sin(u * 2))) for u in np.linspace(0, 2.2, 8)]
        P.append(tube('rib', pts, lambda t: 0.008, 'c_bone', 5, squash=0.55))
    sk = M.sphere_piece('skull', (0.05, -0.04, 0.1), (0.075, 0.09, 0.08), lambda d: 'c_socket' if (d.y < -0.8 and abs(d.x) > 0.25 and d.z > 0) else 'c_bone', 16, 10)
    P.append(sk)
    objs = [pc.build() for pc in P]
    for o in bpy.data.objects:
        o.select_set(o in objs)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    objs[0].name = 'bone_pile'
    print('TRIS bone_pile', sum(len(p.vertices) - 2 for p in objs[0].data.polygons))
    os.makedirs(M.OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(M.OUT, 'bone_pile.glb'), export_format='GLB', export_image_format='NONE',
                              export_animations=False, export_skins=False, export_yup=True)
    print('WROTE bone_pile')


BUILDS = [('skeleton', build_skeleton), ('skeleton_archer', lambda: build_skeleton('skeleton_archer', True)),
          ('bone_lord', build_bone_lord), ('lich', build_lich), ('wraith', build_wraith), ('ghoul', build_ghoul),
          ('golem', build_golem), ('treant', build_treant), ('bone_pile', build_bone_pile)]
for nm, fn in BUILDS:
    if ONLY is None or nm in ONLY:
        fn()
