# Blender (headless): skinned characters on the Quaternius UAL2 mannequin rig (CC0).
# The mannequin (segmented body, 65 bones) is the base: its segments become plate armour for the knight;
# cloth (robe, hood, tabard, cape) and armour pieces are lofted around the body, fitted to it, and get
# their bone weights from the nearest mannequin surface (smoothed), or from extra cloth bones:
#   skirt_0..7 (around the hips, driven in Godot so robes and tabards clear the legs), cape_1, cape_2.
# Every mesh gets metric UVs (1 unit = 1 m) so tiling PBR textures keep one scale; Godot swaps the
# materials by name (CharMats in game/scripts/char_mats.gd). Faces Blender -Y (Godot +Z).
# Output: assets/models/chars/{knight,wizard,archmage}.glb (+ dummy.glb, not skinned).
# Run: blender -b -P game/tools/blender/make_skinned_chars.py [-- --only knight] [-- --blend DIR]
import bpy, bmesh, math, os, sys
import numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
UAL2 = os.path.join(ROOT, 'assets', 'src', 'models', 'ual2', 'Universal Animation Library 2 [Standard]', 'Unreal-Godot', 'UAL2_Standard.glb')
OUT = os.path.join(ROOT, 'assets', 'models', 'chars')
TEXC = os.path.join(ROOT, 'assets', 'textures', 'chars')
TEXW = os.path.join(ROOT, 'assets', 'src', 'textures')
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
ONLY = ARGS[ARGS.index('--only') + 1].split(',') if '--only' in ARGS else None
BLEND = ARGS[ARGS.index('--blend') + 1] if '--blend' in ARGS else None
TAU = math.pi * 2.0
FINGERS = ('index', 'middle', 'ring', 'pinky', 'thumb')
SKIRT_N = 8

# ---------------------------------------------------------------- materials (preview look only; Godot replaces them)
PREVIEW = {
    'c_steel': ('steel', (0.7, 0.7, 0.72), 0.3, 1.0), 'c_dark_steel': ('dark_steel', (0.3, 0.3, 0.32), 0.4, 1.0),
    'c_mail': ('mail', (0.5, 0.5, 0.52), 0.45, 1.0), 'c_tabard': ('wool', (0.55, 0.1, 0.1), 0.85, 0.0),
    'c_trim': ('linen', (0.85, 0.7, 0.3), 0.7, 0.0), 'c_robe': ('wool', (0.25, 0.15, 0.45), 0.9, 0.0),
    'c_robe_trim': ('linen', (0.85, 0.65, 0.3), 0.7, 0.0), 'c_leather': ('leather', (0.4, 0.25, 0.15), 0.6, 0.0),
    'c_dark_cloth': ('wool', (0.12, 0.1, 0.09), 0.9, 0.0), 'c_skin': (None, (0.72, 0.52, 0.42), 0.55, 0.0),
    'c_beard': (None, (0.62, 0.6, 0.57), 0.9, 0.0), 'c_eye': (None, (0.5, 0.9, 1.0), 0.3, 0.0),
    'c_brass': (None, (0.85, 0.62, 0.3), 0.3, 1.0), 'c_visor': (None, (0.02, 0.02, 0.02), 0.8, 0.0),
    'c_cape': ('wool', (0.4, 0.08, 0.08), 0.9, 0.0), 'c_plume': ('velvet', (0.7, 0.1, 0.1), 0.8, 0.0),
    'c_hat': ('wool', (0.25, 0.15, 0.45), 0.9, 0.0), 'c_wood': ('medieval_wood', (0.5, 0.35, 0.2), 0.8, 0.0),
    'c_burlap': ('burlap', (0.7, 0.6, 0.4), 0.9, 0.0), 'c_straw': ('thatch_roof_angled', (0.85, 0.72, 0.4), 0.9, 0.0),
    'c_rope': (None, (0.55, 0.45, 0.3), 0.9, 0.0), 'c_thread': (None, (0.08, 0.06, 0.05), 0.9, 0.0),
    'c_gem': (None, (0.4, 0.8, 1.0), 0.1, 0.0), 'c_fur': ('wool', (0.45, 0.38, 0.3), 1.0, 0.0),
}
_mats = {}


def mat(name):
    if name in _mats:
        return _mats[name]
    tex, col, rough, metal = PREVIEW[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*col, 1)
    b.inputs['Roughness'].default_value = rough
    b.inputs['Metallic'].default_value = metal
    if tex and BLEND:
        p = os.path.join(TEXC, tex + '_diff.jpg')
        if not os.path.exists(p):
            p = os.path.join(TEXW, tex, tex + '_diff.jpg')
        if os.path.exists(p):
            ti = nt.nodes.new('ShaderNodeTexImage')
            ti.image = bpy.data.images.load(p, check_existing=True)
            mix = nt.nodes.new('ShaderNodeMix')
            mix.data_type = 'RGBA'
            mix.blend_type = 'MULTIPLY'
            mix.inputs['Factor'].default_value = 1.0
            mix.inputs[6].default_value = (*col, 1)
            nt.links.new(ti.outputs['Color'], mix.inputs[7])
            nt.links.new(mix.outputs[2], b.inputs['Base Color'])
    _mats[name] = m
    return m


# ---------------------------------------------------------------- base: mannequin + armature
class Base:
    def __init__(self):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        _mats.clear()
        bpy.ops.import_scene.gltf(filepath=UAL2)
        for o in list(bpy.data.objects):
            if o.name.startswith('Icosphere'):
                bpy.data.objects.remove(o)
        self.arm = bpy.data.objects['Armature']
        self.body = bpy.data.objects['Mannequin']
        self.arm.animation_data_clear()
        for a in list(bpy.data.actions):
            bpy.data.actions.remove(a)
        for pb in self.arm.pose.bones:
            pb.matrix_basis.identity()
        self.add_bones()
        me = self.body.data
        while len(me.uv_layers) > 1:
            me.uv_layers.remove(me.uv_layers[-1])
        me.uv_layers[0].name = 'UVMap'
        self.names = [g.name for g in self.body.vertex_groups]
        n = len(me.vertices)
        self.W = np.zeros((n, len(self.names)))
        for v in me.vertices:
            for g in v.groups:
                self.W[v.index, g.group] = g.weight
        self.P = np.array([v.co[:] for v in me.vertices])
        self.dom = [self.names[i] for i in self.W.argmax(1)]
        # BVH of the body without the fingers (cloth never follows a finger)
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.verts.ensure_lookup_table()
        drop = [f for f in bm.faces if any(self.dom[v.index].startswith(FINGERS) for v in f.verts)]
        bmesh.ops.delete(bm, geom=drop, context='FACES_ONLY')
        bmesh.ops.triangulate(bm, faces=bm.faces[:])
        bm.verts.ensure_lookup_table()
        bm.faces.ensure_lookup_table()
        self.tri_bm = bm
        self.bvh = BVHTree.FromBMesh(bm)
        self.pieces = []

    def add_bones(self):
        bpy.context.view_layer.objects.active = self.arm
        bpy.ops.object.mode_set(mode='EDIT')
        eb = self.arm.data.edit_bones
        pel = eb['pelvis']
        for i in range(SKIRT_N):
            a = TAU * i / SKIRT_N
            d = Vector((math.sin(a), -math.cos(a), 0.0))
            b = eb.new('skirt_%d' % i)
            b.head = Vector((d.x * 0.13, d.y * 0.10 + 0.01, 0.99))
            b.tail = b.head + d * 0.10 + Vector((0, 0, -0.85))
            b.parent = pel
            b.use_deform = True
            b.roll = 0.0
        s3 = eb['spine_03']
        c1 = eb.new('cape_1')
        c1.head = Vector((0, 0.15, 1.44))
        c1.tail = Vector((0, 0.2, 1.0))
        c1.parent = s3
        c2 = eb.new('cape_2')
        c2.head = c1.tail.copy()
        c2.tail = Vector((0, 0.24, 0.45))
        c2.parent = c1
        c2.use_connect = True
        bpy.ops.object.mode_set(mode='OBJECT')

    # body point sets -----------------------------------------------------
    def pts(self, prefixes, zmin=-9, zmax=9):
        sel = [i for i, d in enumerate(self.dom) if d.startswith(tuple(prefixes))]
        p = self.P[sel]
        return p[(p[:, 2] >= zmin) & (p[:, 2] <= zmax)]

    def weights_at(self, co):
        """Bone weights of the nearest body surface point (barycentric)."""
        loc, nor, fi, dist = self.bvh.find_nearest(co)
        f = self.tri_bm.faces[fi]
        a, b, c = [v.co for v in f.verts]
        w = barycentric(loc, a, b, c)
        out = np.zeros(len(self.names))
        for k, v in enumerate(f.verts):
            out += w[k] * self.W[v.index]
        return out


def barycentric(p, a, b, c):
    v0, v1, v2 = b - a, c - a, p - a
    d00, d01, d11 = v0.dot(v0), v0.dot(v1), v1.dot(v1)
    d20, d21 = v2.dot(v0), v2.dot(v1)
    den = d00 * d11 - d01 * d01
    if abs(den) < 1e-12:
        return (1.0, 0.0, 0.0)
    v = (d11 * d20 - d01 * d21) / den
    w = (d00 * d21 - d01 * d20) / den
    return (1.0 - v - w, v, w)


def support(pts2, ang, n):
    """Convex support radius of 2D points pts2 (k, 2) in directions ang (n,)."""
    if len(pts2) == 0:
        return np.zeros(n)
    dirs = np.stack([np.sin(ang), -np.cos(ang)], 1)
    return (pts2 @ dirs.T).max(0)


def smooth_circ(r, k=2, it=2):
    for _ in range(it):
        r = sum(np.roll(r, s) for s in range(-k, k + 1)) / (2 * k + 1)
    return r


def ring_fit(base_pts, z, n, dz=0.025, center=None, minr=0.0, off=0.0, sk=2, sit=2):
    """Radii (n) around a vertical axis at height z fitted to the body points (support function)."""
    sl = base_pts[np.abs(base_pts[:, 2] - z) < dz]
    c = np.array(center if center is not None else ((sl[:, :2].min(0) + sl[:, :2].max(0)) / 2 if len(sl) else (0, 0)))
    ang = np.linspace(0, TAU, n, endpoint=False)
    r = support(sl[:, :2] - c, ang, n) if len(sl) else np.full(n, minr)
    r = np.maximum(smooth_circ(r, sk, sit), minr) + off
    return c, ang, r


# ---------------------------------------------------------------- mesh building
class Piece:
    """A mesh under construction: verts, faces with per-corner UVs and material names, bone weights."""

    def __init__(self, name, ref='body'):
        self.name = name
        self.ref = ref     # 'body' (away from the nearest body point), 'center', a Vector, or None (keep)
        self.oriented = False
        self.v = []
        self.f = []
        self.uv = []
        self.m = []
        self.w = None     # per vertex dict bone -> weight, filled later

    def add_v(self, p):
        self.v.append(Vector(p))
        return len(self.v) - 1

    def face(self, idx, uvs, m):
        self.f.append(list(idx))
        self.uv.append([tuple(u) for u in uvs])
        self.m.append(m)

    def loft(self, rings, mat_fn, closed=True, flip=False):
        """rings: list of lists of points. mat_fn(i, j) -> material for the quad below ring i, column j."""
        nr, n = len(rings), len(rings[0])
        ids = [[self.add_v(p) for p in r] for r in rings]
        # u: arc length along the first ring, v: mean distance between rings
        cols = n if closed else n - 1
        us = [0.0]
        for j in range(cols):
            us.append(us[-1] + (Vector(rings[nr // 2][(j + 1) % n]) - Vector(rings[nr // 2][j])).length)
        vs = [0.0]
        for i in range(nr - 1):
            d = sum((Vector(rings[i + 1][j]) - Vector(rings[i][j])).length for j in range(n)) / n
            vs.append(vs[-1] + d)
        for i in range(nr - 1):
            for j in range(cols):
                j2 = (j + 1) % n
                q = [ids[i][j], ids[i][j2], ids[i + 1][j2], ids[i + 1][j]]
                uv = [(us[j], -vs[i]), (us[j + 1], -vs[i]), (us[j + 1], -vs[i + 1]), (us[j], -vs[i + 1])]
                if flip:
                    q.reverse()
                    uv.reverse()
                self.face(q, uv, mat_fn(i, j))
        return ids

    def cap(self, ring_ids, center, m, flip=False):
        c = self.add_v(center)
        n = len(ring_ids)
        for j in range(n):
            a, b = ring_ids[j], ring_ids[(j + 1) % n]
            q = [a, b, c] if not flip else [b, a, c]
            uv = [(self.v[k].x, self.v[k].y) for k in q]
            self.face(q, uv, m)

    def orient(self, base=None):
        """Turn every face so its normal points away from the reference (outside)."""
        if self.oriented or self.ref is None:
            return
        self.oriented = True
        cen = sum(self.v, Vector()) / max(1, len(self.v))
        for k, f in enumerate(self.f):
            pts = [self.v[i] for i in f]
            nrm = Vector()
            for a in range(len(pts)):
                p, q = pts[a], pts[(a + 1) % len(pts)]
                nrm += Vector(((p.y - q.y) * (p.z + q.z), (p.z - q.z) * (p.x + q.x), (p.x - q.x) * (p.y + q.y)))
            c = sum(pts, Vector()) / len(pts)
            if self.ref == 'body' and base is not None:
                r = base.bvh.find_nearest(c)[0]
            elif self.ref == 'center':
                r = cen
            elif isinstance(self.ref, Vector):
                r = self.ref
            else:
                continue
            if nrm.dot(c - r) < 0:
                self.f[k] = list(reversed(f))
                self.uv[k] = list(reversed(self.uv[k]))

    def build(self, base=None):
        self.orient(base)
        me = bpy.data.meshes.new(self.name)
        me.from_pydata([tuple(p) for p in self.v], [], self.f)
        me.update()
        uvl = me.uv_layers.new(name='UVMap')
        names = []
        for m in self.m:
            if m not in names:
                names.append(m)
        for nm in names:
            me.materials.append(mat(nm))
        li = 0
        for pi, poly in enumerate(me.polygons):
            poly.material_index = names.index(self.m[pi])
            for k, l in enumerate(poly.loop_indices):
                uvl.data[l].uv = self.uv[pi][k]
        for p in me.polygons:
            p.use_smooth = True
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def sphere_piece(name, center, radii, m, seg=16, rings=10, keep=None, push=None):
    """Ellipsoid piece. keep(dir) -> bool filters faces by the direction of the face center."""
    pc = Piece(name, 'center')
    grid = []
    for i in range(rings + 1):
        th = math.pi * i / rings
        row = []
        for j in range(seg):
            ph = TAU * j / seg
            d = Vector((math.sin(th) * math.sin(ph), -math.sin(th) * math.cos(ph), math.cos(th)))
            p = Vector(center) + Vector((d.x * radii[0], d.y * radii[1], d.z * radii[2]))
            if push:
                p = push(p, d)
            row.append(p)
        grid.append(row)
    ids = [[pc.add_v(p) for p in r] for r in grid]
    for i in range(rings):
        for j in range(seg):
            j2 = (j + 1) % seg
            th = math.pi * (i + 0.5) / rings
            ph = TAU * (j + 0.5) / seg
            d = Vector((math.sin(th) * math.sin(ph), -math.sin(th) * math.cos(ph), math.cos(th)))
            if keep and not keep(d):
                continue
            q = [ids[i][j], ids[i][j2], ids[i + 1][j2], ids[i + 1][j]]
            r = max(radii)
            uv = [(j / seg * TAU * r, -i / rings * math.pi * r), ((j + 1) / seg * TAU * r, -i / rings * math.pi * r),
                  ((j + 1) / seg * TAU * r, -(i + 1) / rings * math.pi * r), (j / seg * TAU * r, -(i + 1) / rings * math.pi * r)]
            pc.face(q, uv, m if not callable(m) else m(d))
    return pc


# ---------------------------------------------------------------- weights
def weights_from_body(base, pc, smooth_it=4, blend=None):
    """Per-vertex weights from the nearest body point, then smoothed over the piece's edges.
    blend(i, p, w) may return a replacement weight vector (numpy, len(base.names) + extra)."""
    W = np.array([base.weights_at(p) for p in pc.v])
    adj = [set() for _ in pc.v]
    for f in pc.f:
        for k in range(len(f)):
            a, b = f[k], f[(k + 1) % len(f)]
            adj[a].add(b)
            adj[b].add(a)
    for _ in range(smooth_it):
        W2 = W.copy()
        for i, nb in enumerate(adj):
            if nb:
                W2[i] = 0.5 * W[i] + 0.5 * W[list(nb)].mean(0)
        W = W2
    pc.w = []
    for i, p in enumerate(pc.v):
        d = {base.names[k]: float(W[i, k]) for k in np.nonzero(W[i] > 1e-3)[0]}
        if blend:
            d = blend(i, p, d)
        pc.w.append(d)


def rigid(pc, bones):
    pc.w = [dict(bones) for _ in pc.v]


def skirt_weights(p, top=1.02, full=0.86):
    """Weights for cloth below the hips: pelvis at the top, skirt bones by angle further down."""
    a = math.atan2(p.x, -p.y) % TAU
    ws = {}
    for i in range(SKIRT_N):
        ai = TAU * i / SKIRT_N
        c = math.cos(a - ai)
        if c > 0:
            ws['skirt_%d' % i] = c ** 6
    t = sum(ws.values())
    s = min(1.0, max(0.0, (top - p.z) / (top - full)))
    s = s * s * (3 - 2 * s)
    out = {k: v / t * s for k, v in ws.items()}
    out['pelvis'] = out.get('pelvis', 0.0) + (1.0 - s)
    return out, s


def mix_w(a, b, t):
    out = {}
    for k, v in a.items():
        out[k] = out.get(k, 0.0) + v * (1 - t)
    for k, v in b.items():
        out[k] = out.get(k, 0.0) + v * t
    return out


def finish(base, pieces, name, keep_body_faces=None, body_mat=None):
    """Join the body (filtered) and the pieces into one skinned object parented to the armature."""
    arm = base.arm
    body = base.body
    # body: material per face, delete hidden parts
    me = body.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    names = []
    out_mats = []
    for f in bm.faces:
        doms = [base.dom[v.index] for v in f.verts]
        zc = sum(v.co.z for v in f.verts) / len(f.verts)
        m = body_mat(f, doms, zc, me.materials[f.material_index].name)
        out_mats.append(m)
    drop = [f for f, m in zip(bm.faces, out_mats) if m is None]
    # the finger knuckle balls are very dense: replace them with small low-poly balls
    knuckles = []
    seen = set()
    for f, m in zip(bm.faces, out_mats):
        if m is None or f.index in seen:
            continue
        doms = [base.dom[v.index] for v in f.verts]
        if not (me.materials[f.material_index].name == 'M_Joints' and all(d.startswith(FINGERS) for d in doms)):
            continue
        comp, stack = [], [f]
        seen.add(f.index)
        while stack:
            g = stack.pop()
            comp.append(g)
            for e in g.edges:
                for g2 in e.link_faces:
                    if g2.index not in seen:
                        seen.add(g2.index)
                        stack.append(g2)
        vs = {v.index: v for g in comp for v in g.verts}
        cen = sum((v.co for v in vs.values()), Vector()) / len(vs)
        rad = max((v.co - cen).length for v in vs.values())
        wsum = {}
        for vi in vs:
            for k in np.nonzero(base.W[vi] > 1e-3)[0]:
                wsum[base.names[k]] = wsum.get(base.names[k], 0.0) + base.W[vi, k]
        kn = sphere_piece('knuckle', cen, (rad, rad, rad), out_mats[comp[0].index], 8, 5)
        tot = sum(wsum.values())
        rigid(kn, {k: v / tot for k, v in wsum.items()})
        knuckles.append(kn)
        drop += comp
    drop = list(set(drop))
    allm = sorted(set(m for m in out_mats if m))
    dropset = set(drop)
    keep_idx = [allm.index(out_mats[i]) for i, f in enumerate(bm.faces) if f not in dropset]
    bmesh.ops.delete(bm, geom=drop, context='FACES')
    loose = [v for v in bm.verts if not v.link_faces]
    bmesh.ops.delete(bm, geom=loose, context='VERTS')
    bm.to_mesh(me)
    me.materials.clear()
    for m in allm:
        me.materials.append(mat(m))
    # set the slots only now: the source mesh has fewer slots and indices past them get clamped
    assert len(keep_idx) == len(me.polygons)
    me.polygons.foreach_set('material_index', keep_idx)
    me.update()
    metric_uv(body)
    objs = [body]
    for pc in pieces + knuckles:
        ob = pc.build(base)
        for k in set(k for d in pc.w for k in d):
            if k not in ob.vertex_groups:
                ob.vertex_groups.new(name=k)
        for i, d in enumerate(pc.w):
            t = sum(d.values()) or 1.0
            for k, v in d.items():
                if v / t > 1e-3:
                    ob.vertex_groups[k].add([i], v / t, 'REPLACE')
        objs.append(ob)
    for o in bpy.data.objects:
        o.select_set(False)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    body.name = name
    body.data.name = name
    bpy.ops.object.vertex_group_limit_total(limit=4)
    bpy.ops.object.vertex_group_normalize_all(lock_active=False)
    # merge duplicate materials (join keeps one slot per material already)
    if body.parent != arm:
        body.parent = arm
    mod = body.modifiers.get('Armature') or body.modifiers.new('Armature', 'ARMATURE')
    mod.object = arm
    for p in body.data.polygons:
        p.use_smooth = True
    print('TRIS', name, sum(len(p.vertices) - 2 for p in body.data.polygons))
    return body


def metric_uv(ob):
    """Smart UV project, then scale so one UV unit is one metre."""
    bpy.context.view_layer.objects.active = ob
    for o in bpy.data.objects:
        o.select_set(o == ob)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(55), island_margin=0.002, scale_to_bounds=False)
    bpy.ops.object.mode_set(mode='OBJECT')
    me = ob.data
    uv = me.uv_layers.active.data
    a3 = sum(p.area for p in me.polygons)
    a2 = 0.0
    for p in me.polygons:
        pts = [uv[l].uv for l in p.loop_indices]
        s = 0.0
        for k in range(len(pts)):
            x1, y1 = pts[k]
            x2, y2 = pts[(k + 1) % len(pts)]
            s += x1 * y2 - x2 * y1
        a2 += abs(s) / 2
    k = math.sqrt(a3 / max(a2, 1e-9))
    for d in uv:
        d.uv = d.uv * k


def decimate_dense(ob, base):
    """The mannequin's finger joints are very dense: thin them out (vertex group limited collapse)."""
    me = ob.data
    vg = ob.vertex_groups.new(name='_dense')
    idx = []
    for v in me.vertices:
        gs = sorted(v.groups, key=lambda g: -g.weight)
        if gs and ob.vertex_groups[gs[0].group].name.startswith(FINGERS):
            idx.append(v.index)
    vg.add(idx, 1.0, 'REPLACE')
    m = ob.modifiers.new('dec', 'DECIMATE')
    m.ratio = 0.22
    m.vertex_group = '_dense'
    m.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier='dec')
    ob.vertex_groups.remove(ob.vertex_groups['_dense'])


def export(name):
    os.makedirs(OUT, exist_ok=True)
    for o in bpy.data.objects:
        o.select_set(True)
    if BLEND:
        os.makedirs(BLEND, exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(BLEND, name + '.blend'))
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + '.glb'), export_format='GLB', export_image_format='NONE',
                              export_animations=False, export_skins=True, export_apply=False, export_yup=True,
                              export_def_bones=False, export_influence_nb=4, export_morph=False)
    print('WROTE', name)


# ---------------------------------------------------------------- shared garment builders
def folds(a, amp, seed=0.0):
    return amp * (0.55 * math.sin(7 * a + seed) + 0.3 * math.sin(12 * a + 1.7 + seed) + 0.25 * math.sin(4 * a + 0.6 + seed * 2))


def torso_rings(base, zs, n, off_fn, skirt_fn=None, sk=2, sit=2):
    """Rings around the trunk from the top z down; the trunk points exclude the arms and the head."""
    trunk = base.pts(('pelvis', 'spine', 'neck', 'clavicle', 'thigh', 'calf', 'foot', 'Head'))
    trunk = trunk[np.abs(trunk[:, 0]) < 0.24]
    rings = []
    for z in zs:
        c, ang, r = ring_fit(trunk, z, n, dz=0.03, minr=0.06, sk=sk, sit=sit)
        r = r + np.array([off_fn(z, a) for a in ang])
        if skirt_fn:
            c, r = skirt_fn(z, ang, c, r)
        rings.append([Vector((c[0] + math.sin(a) * rr, c[1] - math.cos(a) * rr, z)) for a, rr in zip(ang, r)])
    return rings


def build_sleeve(base, side, x0, x1, n, flare, trim, mat_main, mat_trim, off=0.03, hang=0.05):
    """Sleeve along the T-pose arm (x axis), flaring into a bell at the wrist."""
    s = 1 if side == 'l' else -1
    arm = base.pts(('upperarm_' + side, 'lowerarm_' + side, 'clavicle_' + side))
    pc = Piece('sleeve_' + side)
    xs = np.linspace(x0, x1, 11)
    rings = []
    for k, x in enumerate(xs):
        t = k / (len(xs) - 1)
        sl = arm[np.abs(arm[:, 0] * s - x) < 0.03]
        c = sl[:, 1:].mean(0) if len(sl) else np.array([0.065, 1.44])
        ang = np.linspace(0, TAU, n, endpoint=False)
        dirs = np.stack([np.sin(ang), np.cos(ang)], 1)        # (y, z)
        r = (sl[:, 1:] - c) @ dirs.T
        r = smooth_circ(r.max(0) if len(sl) else np.full(n, 0.05)) + off
        b = max(0.0, (t - 0.45) / 0.55)
        r = r + flare * b * b
        ring = []
        for a, rr in zip(ang, r):
            y = c[0] + math.sin(a) * rr
            z = c[1] + math.cos(a) * rr - hang * b * b * (1 - math.cos(a)) * 0.5
            ring.append(Vector((x * s, y, z)))
        rings.append(ring)
    if s < 0:
        rings = [list(reversed(r)) for r in rings]
    pc.loft(rings, lambda i, j: mat_trim if i >= len(rings) - 2 - trim else mat_main, flip=s < 0)
    weights_from_body(base, pc, 6)
    return pc


# ---------------------------------------------------------------- knight
def build_knight():
    base = Base()
    P = []
    n = 36
    # tabard: front and back panels over the trunk, hanging to above the knees
    for side, sgn in (('front', -1), ('back', 1)):
        pc = Piece('tabard_' + side)
        trunk = base.pts(('pelvis', 'spine', 'clavicle', 'thigh', 'Head', 'neck'))
        trunk = trunk[np.abs(trunk[:, 0]) < 0.22]
        zs = list(np.linspace(1.47, 0.98, 9)) + list(np.linspace(0.94, 0.5, 7))
        xs = np.linspace(-0.19, 0.19, 11)
        rows = []
        for z in zs:
            row = []
            hw = 0.15 + 0.04 * min(1.0, max(0.0, (1.47 - z) / 0.12)) if z > 1.3 else 0.19
            hw = hw + (0.02 * (0.98 - z) / 0.5 if z < 0.98 else 0.0)
            for x in xs:
                xx = x / 0.19 * hw
                zq = max(z, 0.98)
                sl = trunk[(np.abs(trunk[:, 2] - zq) < 0.03) & (np.abs(trunk[:, 0] - xx) < 0.035)]
                if z <= 0.98:
                    sl2 = trunk[(np.abs(trunk[:, 2] - 0.99) < 0.03) & (np.abs(trunk[:, 0] - xx) < 0.05)]
                    sl = sl2 if len(sl2) else sl
                if sgn < 0:
                    y = (sl[:, 1].min() if len(sl) else -0.12) - 0.028
                else:
                    y = (sl[:, 1].max() if len(sl) else 0.12) + 0.028
                if z < 0.98:
                    y += sgn * 0.02 * (0.98 - z) / 0.5 + folds(x * 9.0, 0.012 * (0.98 - z) / 0.5, 1.0 if sgn > 0 else 0.0)
                row.append(Vector((xx, y, z)))
            rows.append(row)
        if sgn > 0:
            rows = [list(reversed(r)) for r in rows]
        def tab_mat(i, j, sgn=sgn, rows=rows):
            z = (rows[i][0].z + rows[i + 1][0].z) / 2
            if i == len(rows) - 2 or j in (0, len(xs) - 2):
                return 'c_trim'
            jj = j if sgn < 0 else len(xs) - 2 - j
            # heraldic cross (front and back)
            if jj in (4, 5) and 0.74 < z < 1.42:
                return 'c_trim'
            if 1.12 < z < 1.2 and 1 <= jj <= 8:
                return 'c_trim'
            return 'c_tabard'
        pc.loft(rows, tab_mat, closed=False)

        def bl(i, p, d):
            sw, s = skirt_weights(p, 1.0, 0.9)
            return mix_w(d, sw, s)
        weights_from_body(base, pc, 4, bl)
        P.append(pc)
    # belt with a buckle
    belt = Piece('belt')
    rings = torso_rings(base, [1.035, 0.995], n, lambda z, a: 0.045)
    belt.loft(rings, lambda i, j: 'c_leather')
    bk = sphere_piece('buckle', (0, rings[0][0].y - 0.012, 1.015), (0.035, 0.012, 0.03), 'c_brass', 8, 5)
    weights_from_body(base, belt, 2)
    weights_from_body(base, bk, 0)
    P += [belt, bk]
    # helmet: sugarloaf great helm with an eye slit and a brass cross, rigid on the head
    head = base.pts(('Head', 'neck'), 1.5, 2.0)
    zs = [1.48, 1.52, 1.56, 1.60, 1.64, 1.675, 1.69, 1.705, 1.72, 1.735, 1.76, 1.79, 1.82, 1.845, 1.865, 1.88]
    hc = (head[:, 0].mean(), head[:, 1].mean())
    rings = []
    rtop = None
    for z in zs:
        zq = min(z, 1.80)
        c, ang, r = ring_fit(head, zq, n, dz=0.03, center=hc, minr=0.07)
        r = np.maximum(r + 0.035, 0.125)
        if z < 1.56:
            r = r + (1.56 - z) * 0.35
        if z > 1.80:
            k = (z - 1.80) / 0.085
            r = r * math.sqrt(max(0.0, 1 - k * k)) * (1 - 0.15 * k) + 0.004
        slit = abs(z - 1.705) < 0.005
        ring = []
        for a, rr in zip(ang, r):
            front = math.cos(a) > 0.3
            if slit and front:
                rr -= 0.012
            ring.append(Vector((hc[0] + math.sin(a) * rr, hc[1] - math.cos(a) * rr, z)))
        rings.append(ring)
    helm = Piece('helm')

    def helm_mat(i, j):
        a = TAU * (j + 0.5) / n
        z = (zs[i] + zs[i + 1]) / 2
        front = math.cos(a)
        if 1.69 <= z <= 1.72 and front > 0.3:
            return 'c_visor'
        if (abs(math.sin(a)) < 0.06 and front > 0 and z < 1.85 and not (1.69 <= z <= 1.72)) or 1.735 <= z <= 1.76:
            return 'c_brass'
        if i == 0:
            return 'c_brass'
        return 'c_steel'
    ids = helm.loft(rings, helm_mat)
    helm.cap(ids[-1], (hc[0], hc[1], 1.885), 'c_steel', flip=True)
    rigid(helm, {'Head': 1.0})
    P.append(helm)
    # crest plume on top (team colour)
    pl = Piece('plume', 'center')
    prs = []
    for k in range(7):
        t = k / 6
        y = hc[1] - 0.1 + 0.32 * t
        z = 1.885 + 0.07 * math.sin(t * math.pi) - 0.08 * t * t
        w = 0.012 + 0.01 * math.sin(t * math.pi)
        h = 0.06 * math.sin(t * math.pi * 0.9 + 0.2) + 0.01
        prs.append([Vector((-w, y, z - 0.01)), Vector((0, y, z + h)), Vector((w, y, z - 0.01)), Vector((0, y, z - 0.02))])
    pl.loft(prs, lambda i, j: 'c_plume')
    rigid(pl, {'Head': 1.0})
    P.append(pl)
    # pauldrons (dome and two lames) on each shoulder
    for side, s in (('l', 1), ('r', -1)):
        cen = Vector((s * 0.205, 0.06, 1.455))
        dome = sphere_piece('pauldron_' + side, cen, (0.13, 0.135, 0.11), 'c_steel', 18, 10,
                            keep=lambda d, s=s: d.z > -0.25 and d.x * s > -0.35,
                            push=lambda p, d: p + Vector((0, 0, 0.012)) * max(0.0, d.z))
        for li in range(2):
            lame = Piece('lame_%s%d' % (side, li))
            rr = []
            x0 = 0.26 + li * 0.05
            for x in (x0, x0 + 0.06):
                ring = []
                for j in range(14):
                    a = -0.2 * math.pi + 1.2 * math.pi * j / 13
                    r = 0.085 - li * 0.006
                    ring.append(Vector((s * x, 0.065 + math.cos(a) * r * 1.05, 1.44 + math.sin(a) * r)))
                rr.append(ring)
            if s < 0:
                rr = [list(reversed(r)) for r in rr]
            lame.loft(rr, lambda i, j: 'c_steel', closed=False, flip=s < 0)
            rigid(lame, {'upperarm_' + side: 0.85, 'clavicle_' + side: 0.15})
            P.append(lame)
        rigid(dome, {'upperarm_' + side: 0.6, 'clavicle_' + side: 0.4})
        P.append(dome)
        # rim on the dome edge
        # couter (elbow) and poleyn (knee)
        cou = sphere_piece('couter_' + side, (s * 0.468, 0.1, 1.441), (0.05, 0.04, 0.05), 'c_steel', 12, 7,
                           keep=lambda d: d.y > -0.2)
        rigid(cou, {'upperarm_' + side: 0.5, 'lowerarm_' + side: 0.5})
        pol = sphere_piece('poleyn_' + side, (s * 0.089, -0.045, 0.535), (0.065, 0.04, 0.06), 'c_steel', 12, 7,
                           keep=lambda d: d.y < 0.25)
        rigid(pol, {'thigh_' + side: 0.5, 'calf_' + side: 0.5})
        # gauntlet cuff
        cuff = Piece('cuff_' + side)
        rr = []
        for x, r in ((0.69, 0.048), (0.73, 0.055), (0.765, 0.068)):
            rr.append([Vector((s * x, 0.065 + math.sin(a) * r, 1.441 + math.cos(a) * r)) for a in np.linspace(0, TAU, 14, endpoint=False)])
        if s < 0:
            rr = [list(reversed(r)) for r in rr]
        cuff.loft(rr, lambda i, j: 'c_steel', flip=s < 0)
        rigid(cuff, {'lowerarm_' + side: 0.6, 'hand_' + side: 0.4})
        P += [cou, pol, cuff]
    # cape from the shoulders
    cape = Piece('cape')
    back = base.pts(('spine', 'clavicle', 'pelvis', 'Head', 'neck'))
    zs = np.linspace(1.47, 0.42, 14)
    xs = np.linspace(-1, 1, 13)
    rows = []
    for z in zs:
        t = (1.47 - z) / 1.05
        hw = 0.19 + 0.13 * min(1.0, t * 1.6)
        row = []
        for x in xs:
            xx = x * hw
            sl = back[(np.abs(back[:, 2] - max(z, 1.25)) < 0.04) & (np.abs(back[:, 0] - xx) < 0.05)]
            y0 = (sl[:, 1].max() if len(sl) else 0.13) + 0.045
            y = max(y0, 0.16 + 0.06 * t) + folds(x * 2.5, 0.025 * t, 0.3) + 0.03 * x * x
            zz = z + 0.03 * x * x * (1 - t)
            row.append(Vector((xx, y, zz)))
        rows.append([r for r in reversed(row)])
    cape.loft(rows, lambda i, j: 'c_cape', closed=False)

    def cape_w(i, p, d):
        z = p.z
        if z > 1.38:
            return mix_w(d, {'spine_03': 1.0}, 0.5)
        if z > 1.0:
            t = (1.38 - z) / 0.38
            return mix_w({'spine_03': 1.0}, {'cape_1': 1.0}, min(1.0, t * 1.2))
        t = (1.0 - z) / 0.5
        return mix_w({'cape_1': 1.0}, {'cape_2': 1.0}, min(1.0, t))
    weights_from_body(base, cape, 2, cape_w)
    P.append(cape)

    def body_mat(f, doms, zc, src):
        d = max(set(doms), key=doms.count)
        if d == 'Head' and zc > 1.56:
            return None          # inside the helmet
        if d.startswith(FINGERS) or d.startswith('hand'):
            return 'c_dark_steel' if src == 'M_Main' else 'c_leather'
        if src == 'M_Joints':
            return 'c_mail'
        if d.startswith(('foot', 'ball')):
            return 'c_steel'
        return 'c_steel'
    finish(base, P, 'knight', body_mat=body_mat)
    export('knight')


# ---------------------------------------------------------------- wizard
def build_wizard(name='wizard', archmage=False, hat=True):
    base = Base()
    P = []
    n = 40
    robe_m = 'c_robe'
    trim_m = 'c_robe_trim'
    # robe: one loft from the neck to the hem, fitted to the trunk, then a flared skirt with folds
    zs = [1.56, 1.53, 1.49, 1.44, 1.38, 1.31, 1.23, 1.15, 1.08, 1.02, 0.96, 0.88, 0.78, 0.66, 0.54, 0.42, 0.30, 0.19, 0.10, 0.045]

    def off(z, a):
        return 0.03 + (0.012 if z > 1.3 else 0.0)

    hip = {}

    def skirt(z, ang, c, r):
        if z >= 1.0:
            if abs(z - 1.02) < 0.01:
                hip['c'], hip['r'] = c, r
            return c, r
        c0, r0 = hip['c'], hip['r']
        t = (1.02 - z) / (1.02 - 0.045)
        rx, ry = 0.20 + 0.17 * t ** 1.1, 0.15 + 0.13 * t ** 1.1
        target = np.array([1.0 / math.sqrt((math.sin(a) / rx) ** 2 + (math.cos(a) / ry) ** 2) for a in ang])
        rr = np.maximum(r0 * (1 - t) + target * t, r)
        rr = rr * np.array([1.0 + folds(a, 0.06 * t ** 1.2) for a in ang])
        return c0, rr
    rings = torso_rings(base, zs, n, off, skirt, 4, 4)
    for k, ring in enumerate(rings):
        if zs[k] < 0.2:
            for j, p in enumerate(ring):
                a = TAU * j / n
                p.z += 0.012 * math.sin(5 * a + 1.0)
    robe = Piece('robe')

    def robe_mat(i, j):
        a = TAU * (j + 0.5) / n
        if i >= len(zs) - 3:
            return trim_m
        if abs(math.sin(a)) < 0.09 and math.cos(a) > 0:
            return trim_m
        if 9 <= i <= 9:
            return 'c_leather'      # belt band
        return robe_m
    robe.loft(rings, robe_mat)

    def robe_w(i, p, d):
        sw, s = skirt_weights(p, 1.0, 0.78)
        return mix_w(d, sw, s)
    weights_from_body(base, robe, 4, robe_w)
    P.append(robe)
    # sash knot at the belt
    knot = sphere_piece('knot', (0.06, rings[9][0].y - 0.02, 1.0), (0.035, 0.025, 0.03), trim_m, 8, 6)
    weights_from_body(base, knot, 0)
    P.append(knot)
    for side in ('l', 'r'):
        P.append(build_sleeve(base, side, 0.13, 0.725, 20, 0.11 if not archmage else 0.14, 1, robe_m, trim_m))
    # hood (or the archmage's high collar and hood) and a mantle over the shoulders
    head = base.pts(('Head',), 1.58, 2.0)
    hc = Vector(((head[:, 0].min() + head[:, 0].max()) / 2, (head[:, 1].min() + head[:, 1].max()) / 2, (head[:, 2].min() + head[:, 2].max()) / 2))
    hr = Vector(((head[:, 0].max() - head[:, 0].min()) / 2 + 0.045, (head[:, 1].max() - head[:, 1].min()) / 2 + 0.05,
                 (head[:, 2].max() - head[:, 2].min()) / 2 + 0.04))

    def hood_push(p, d):
        # a soft point at the back of the hood, and the front edge pulled forward around the face
        q = p.copy()
        k = max(0.0, d.y * 0.7 + d.z * 0.7)
        q += Vector((0, 0.06, 0.03)) * k ** 3
        if d.y < -0.3:
            q.y -= 0.025
        return q

    def hood_keep(d):
        face = d.y < -0.45 and d.z > -0.75 and d.z < 0.62 and abs(d.x) < 0.8
        return not face and d.z > -0.8
    hood = sphere_piece('hood', hc + Vector((0, 0.012, 0.005)), hr, lambda d: robe_m, 20, 14, hood_keep, hood_push)
    rigid(hood, {'Head': 0.85, 'neck_01': 0.15})
    hood.orient(base)
    hin = Piece('hood_in', None)
    hin.v = [hc + (p - hc) * 0.97 for p in hood.v]
    hin.f = [list(reversed(f)) for f in hood.f]
    hin.uv = [list(reversed(u)) for u in hood.uv]
    hin.m = ['c_dark_cloth' for _ in hood.m]
    hin.w = hood.w
    P += [hood, hin]
    # mantle: short cape over the shoulders, scalloped hem
    mant = Piece('mantle')
    mz = [1.61, 1.57, 1.52, 1.47, 1.42, 1.37, 1.33]
    trunk = base.pts(('spine', 'clavicle', 'neck', 'upperarm'))
    mr = []
    for k, z in enumerate(mz):
        t = k / (len(mz) - 1)
        rx, ry = 0.105 + 0.30 * t ** 0.7, 0.10 + 0.13 * t ** 0.8
        ring = []
        for j in range(n):
            a = TAU * j / n
            r = 1.0 / math.sqrt((math.sin(a) / rx) ** 2 + (math.cos(a) / ry) ** 2)
            zz = z - (0.03 * (0.5 + 0.5 * math.cos(a * 8)) if k == len(mz) - 1 else 0.0) + 0.05 * t * abs(math.sin(a)) ** 2
            ring.append(Vector((math.sin(a) * r, 0.01 - math.cos(a) * r, zz)))
        mr.append(ring)
    hem_m = 'c_fur' if archmage else trim_m
    mant.loft(mr, lambda i, j: hem_m if i >= len(mz) - (3 if archmage else 2) else robe_m)
    weights_from_body(base, mant, 6)
    P.append(mant)
    # beard and glowing eyes
    beard = Piece('beard')
    br = []
    nk = 10
    blen = 0.34 if archmage else 0.27
    for k in range(nk):
        t = k / (nk - 1)
        z = hc.z - 0.05 - blen * t
        w = 0.06 * (1 - t) ** 0.75 + 0.007 + 0.01 * math.sin(t * math.pi)
        d = 0.038 * (1 - 0.65 * t) + 0.008
        y = hc.y - hr.y * 0.6 - 0.055 * math.sin(t * math.pi * 0.6)
        ring = []
        for j in range(16):
            a = TAU * j / 16
            wav = 1.0 + (0.1 * math.sin(a * 7 + k * 0.9) + 0.05 * math.sin(a * 11 - k * 1.7)) * (0.3 + t)
            ring.append(Vector((hc.x + math.sin(a) * w * wav, y + 0.015 - math.cos(a) * d * wav, z)))
        br.append(ring)
    ids = beard.loft(br, lambda i, j: 'c_beard')
    beard.cap(ids[-1], (hc.x, br[-1][0].y + 0.01, br[-1][0].z - 0.03), 'c_beard')
    beard.cap(ids[0], (hc.x, br[0][0].y + 0.02, br[0][0].z + 0.01), 'c_beard')
    rigid(beard, {'Head': 1.0})
    P.append(beard)
    yf = hc.y - hr.y + 0.05          # the front of the face
    for s in (1, -1):
        eye = sphere_piece('eye', (hc.x + s * 0.034, yf - 0.013, hc.z - 0.005), (0.009, 0.005, 0.006), 'c_eye', 8, 5)
        brow = sphere_piece('brow', (hc.x + s * 0.037, yf - 0.014, hc.z + 0.017), (0.026, 0.013, 0.009), 'c_beard', 8, 5)
        mous = sphere_piece('moustache', (hc.x + s * 0.03, yf - 0.03, hc.z - 0.055), (0.036, 0.017, 0.013), 'c_beard', 8, 5)
        for pc in (eye, brow, mous):
            rigid(pc, {'Head': 1.0})
            P.append(pc)
    nose = sphere_piece('nose', (hc.x, yf - 0.018, hc.z - 0.03), (0.013, 0.02, 0.027), 'c_skin', 8, 6)
    rigid(nose, {'Head': 1.0})
    P.append(nose)
    if not archmage and hat:
        # wide-brimmed pointed hat over the hood
        hat = Piece('hat')
        top = hc.z + hr.z * 0.3
        hrs = []
        for k in range(10):
            t = k / 9
            r = 0.16 * (1 - t) ** 1.15 + 0.004
            z = top + 0.36 * t
            off_y = 0.11 * t * t
            hrs.append([Vector((hc.x + math.sin(a) * r, hc.y + off_y - math.cos(a) * r, z)) for a in np.linspace(0, TAU, 20, endpoint=False)])
        ids = hat.loft(hrs, lambda i, j: 'c_robe_trim' if i == 1 else 'c_hat')
        hat.cap(ids[-1], hrs[-1][0], 'c_hat', flip=True)
        brim = []
        for r, dz in ((0.16, 0.0), (0.23, -0.012), (0.29, -0.03), (0.33, -0.05)):
            brim.append([Vector((hc.x + math.sin(a) * r * 1.05, hc.y - math.cos(a) * r, top + dz + 0.02 * math.cos(a))) for a in np.linspace(0, TAU, 20, endpoint=False)])
        hat.loft(brim, lambda i, j: 'c_hat')
        rigid(hat, {'Head': 1.0})
        P.append(hat)
    elif archmage:
        # crown of gilded points with gems
        cr = Piece('crown')
        top = hc.z + hr.z * 0.45
        lo, hi = [], []
        for j in range(24):
            a = TAU * j / 24
            r = 0.135
            lo.append(Vector((hc.x + math.sin(a) * r, hc.y + 0.01 - math.cos(a) * r, top)))
            h = 0.09 if j % 3 == 0 else 0.035
            hi.append(Vector((hc.x + math.sin(a) * r * 1.03, hc.y + 0.01 - math.cos(a) * r * 1.03, top + h)))
        cr.loft([hi, lo], lambda i, j: 'c_brass')
        rigid(cr, {'Head': 1.0})
        P.append(cr)
        for j in range(0, 24, 6):
            a = TAU * j / 24
            g = sphere_piece('gem', (hc.x + math.sin(a) * 0.14, hc.y + 0.01 - math.cos(a) * 0.14, top + 0.025), (0.012, 0.012, 0.014), 'c_gem', 8, 5)
            rigid(g, {'Head': 1.0})
            P.append(g)

    def body_mat(f, doms, zc, src):
        d = max(set(doms), key=doms.count)
        if d.startswith(('pelvis', 'spine', 'clavicle', 'upperarm')):
            return None
        if d in ('Head', 'neck_01'):
            return 'c_skin' if zc > 1.55 else None
        if d.startswith(FINGERS) or d.startswith('hand'):
            return 'c_skin'
        if d.startswith(('foot', 'ball')):
            return 'c_leather'
        if d.startswith('calf') and zc < 0.2:
            return 'c_leather'
        return 'c_dark_cloth'
    finish(base, P, name, body_mat=body_mat)
    export(name)


# ---------------------------------------------------------------- training dummy (static)
def build_dummy():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mats.clear()
    P = []
    # post and feet
    post = Piece('post')
    n = 10
    rr = [[Vector((math.sin(a) * 0.055, -math.cos(a) * 0.055, z)) for a in np.linspace(0, TAU, n, endpoint=False)] for z in (0.0, 1.0, 1.95)]
    ids = post.loft(rr, lambda i, j: 'c_wood')
    post.cap(ids[-1], (0, 0, 1.95), 'c_wood', flip=True)
    P.append(post)
    for k in range(2):
        foot = Piece('foot%d' % k)
        a = math.pi / 2 * k
        dx, dy = math.cos(a), math.sin(a)
        box(foot, Vector((0, 0, 0.05)), Vector((dx * 0.45, dy * 0.45, 0)), Vector((-dy * 0.05, dx * 0.05, 0)), 0.05, 'c_wood')
        P.append(foot)
    # cross bar (arms)
    bar = Piece('bar')
    box(bar, Vector((0, 0, 1.38)), Vector((0.5, 0, 0)), Vector((0, 0.035, 0)), 0.035, 'c_wood')
    P.append(bar)
    # burlap torso stuffed with straw, tied with rope
    body = Piece('sack')
    zs = np.linspace(0.78, 1.5, 10)
    rings = []
    for k, z in enumerate(zs):
        t = k / (len(zs) - 1)
        rx = 0.17 + 0.06 * math.sin(t * math.pi) - (0.05 if t > 0.92 else 0)
        ry = 0.13 + 0.04 * math.sin(t * math.pi) - (0.04 if t > 0.92 else 0)
        rings.append([Vector((math.sin(a) * rx * (1 + 0.04 * math.sin(a * 5 + k)), -math.cos(a) * ry * (1 + 0.04 * math.cos(a * 3 + k)), z)) for a in np.linspace(0, TAU, 20, endpoint=False)])
    ids = body.loft(rings, lambda i, j: 'c_burlap')
    body.cap(ids[0], (0, 0, 0.76), 'c_burlap')
    body.cap(ids[-1], (0, 0, 1.52), 'c_burlap', flip=True)
    P.append(body)
    for z, r in ((0.9, 1.0), (1.2, 1.02), (1.45, 0.75)):
        rope = Piece('rope')
        t = (z - 0.78) / 0.72
        rx = (0.17 + 0.06 * math.sin(t * math.pi)) * r + 0.008
        ry = (0.13 + 0.04 * math.sin(t * math.pi)) * r + 0.008
        rr = [[Vector((math.sin(a) * rx, -math.cos(a) * ry, z + dz)) for a in np.linspace(0, TAU, 20, endpoint=False)] for dz in (0.012, -0.012)]
        rope.loft(rr, lambda i, j: 'c_rope')
        P.append(rope)
    # straw arms over the bar, and straw tufts at the ends and the neck
    for s in (1, -1):
        arm = Piece('arm')
        rr = []
        for k, x in enumerate(np.linspace(0.12, 0.42, 5)):
            r = 0.06 - k * 0.006
            rr.append([Vector((s * x, math.sin(a) * r, 1.38 + math.cos(a) * r)) for a in np.linspace(0, TAU, 10, endpoint=False)])
        if s < 0:
            rr = [list(reversed(r)) for r in rr]
        arm.loft(rr, lambda i, j: 'c_burlap', flip=s < 0)
        P.append(arm)
        tuft = Piece('tuft')
        for k in range(9):
            a = TAU * k / 9
            base_p = Vector((s * 0.42, math.sin(a) * 0.03, 1.38 + math.cos(a) * 0.03))
            tip = base_p + Vector((s * (0.09 + 0.03 * math.sin(k)), math.sin(a) * 0.05, math.cos(a) * 0.05 - 0.02))
            straw_blade(tuft, base_p, tip, 0.012)
        P.append(tuft)
    neck = Piece('neck_tuft')
    for k in range(12):
        a = TAU * k / 12
        bp = Vector((math.sin(a) * 0.06, -math.cos(a) * 0.05, 1.5))
        straw_blade(neck, bp, bp + Vector((math.sin(a) * 0.07, -math.cos(a) * 0.06, 0.07 + 0.02 * math.sin(k * 2.3))), 0.014)
    P.append(neck)
    # sack head with stitched eyes and mouth
    head = sphere_piece('head', (0, 0, 1.68), (0.13, 0.12, 0.14), 'c_burlap', 16, 10,
                        push=lambda p, d: p + Vector((0, 0, 0.03)) * max(0.0, d.z) ** 4)
    P.append(head)
    for (x, z, w, h) in ((-0.045, 1.71, 0.025, 0.004), (-0.045, 1.71, 0.004, 0.025), (0.045, 1.71, 0.025, 0.004), (0.045, 1.71, 0.004, 0.025), (0.0, 1.635, 0.04, 0.003)):
        st = Piece('stitch')
        y = -0.12 * math.sqrt(max(0.0, 1 - (x / 0.13) ** 2 - ((z - 1.68) / 0.14) ** 2)) - 0.003
        ang = 0.785 if h < w and z > 1.7 else (-0.785 if z > 1.7 else 0.0)
        ca, sa = math.cos(ang), math.sin(ang)
        c = Vector((x, y, z))
        u = Vector((ca * w, 0, sa * w))
        v = Vector((-sa * h, 0, ca * h))
        st.face([st.add_v(c - u - v), st.add_v(c + u - v), st.add_v(c + u + v), st.add_v(c - u + v)], [(0, 0), (1, 0), (1, 1), (0, 1)], 'c_thread')
        P.append(st)
    for pc in P:
        if pc.name == 'stitch':
            pc.ref = Vector((0, 0, 1.68))
        elif pc.name in ('tuft', 'neck_tuft'):
            pc.ref = None
        elif pc.ref == 'body':
            pc.ref = 'center'
    objs = [pc.build() for pc in P]
    for o in objs:
        if o.name.startswith(('post', 'foot', 'bar', 'sack', 'arm', 'head')):
            metric_uv(o)
    for o in bpy.data.objects:
        o.select_set(o in objs)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    objs[0].name = 'dummy'
    print('TRIS dummy', sum(len(p.vertices) - 2 for p in objs[0].data.polygons))
    export('dummy')


def box(pc, c, ax, ay, hz, m):
    az = Vector((0, 0, hz))
    corners = [c + sx * ax + sy * ay + sz * az for sz in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
    ids = [pc.add_v(p) for p in corners]
    quads = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    for q in quads:
        pts = [corners[k] for k in q]
        e1 = (pts[1] - pts[0]).length
        e2 = (pts[3] - pts[0]).length
        pc.face([ids[k] for k in q], [(0, 0), (e1, 0), (e1, e2), (0, e2)], m)


def straw_blade(pc, a, b, w):
    d = (b - a).normalized()
    side = d.cross(Vector((0, 0, 1)))
    if side.length < 1e-3:
        side = Vector((1, 0, 0))
    side = side.normalized() * w
    ids = [pc.add_v(a - side), pc.add_v(a + side), pc.add_v(b + side * 0.2), pc.add_v(b - side * 0.2)]
    pc.face(ids, [(0, 0), (0.05, 0), (0.05, 0.12), (0, 0.12)], 'c_straw')
    pc.face(list(reversed(ids)), [(0, 0.12), (0.05, 0.12), (0.05, 0), (0, 0)], 'c_straw')


for nm, fn in (('knight', build_knight), ('wizard', lambda: build_wizard('wizard', False)),
               ('wizard_hood', lambda: build_wizard('wizard_hood', False, False)),
               ('archmage', lambda: build_wizard('archmage', True)), ('dummy', build_dummy)):
    if ONLY is None or nm in ONLY:
        fn()
