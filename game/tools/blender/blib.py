# Shared helpers for the procedural Blender scripts (trees, weapons, characters).
# Blender is Z-up. The glTF exporter converts to Godot's Y-up.
import bpy, math, os, random
from mathutils import Vector, Matrix

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
TEX = os.path.join(ROOT, 'assets', 'src', 'textures')
OWN_TEX = os.path.join(ROOT, 'assets', 'textures')
OUT = os.path.join(ROOT, 'assets', 'models')


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mat_cache.clear()


# ---------------------------------------------------------------- materials
_mat_cache = {}


def _img(path, non_color=False):
    img = bpy.data.images.load(path, check_existing=True)
    if non_color:
        img.colorspace_settings.name = 'Non-Color'
    return img


def material(name, tex=None, color=(0.8, 0.8, 0.8), rough=0.8, metal=0.0, alpha_png=None, scale=1.0):
    """tex = Poly Haven texture name (diff + nor_gl). alpha_png = own RGBA texture (alpha clip)."""
    if name in _mat_cache:
        return _mat_cache[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes['Principled BSDF']
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    bsdf.inputs['Base Color'].default_value = (*color, 1)
    if tex:
        d = os.path.join(TEX, tex, f'{tex}_diff.jpg')
        n = os.path.join(TEX, tex, f'{tex}_nor_gl.jpg')
        ti = nt.nodes.new('ShaderNodeTexImage'); ti.image = _img(d)
        nt.links.new(ti.outputs['Color'], bsdf.inputs['Base Color'])
        if os.path.exists(n):
            tn = nt.nodes.new('ShaderNodeTexImage'); tn.image = _img(n, True)
            nm = nt.nodes.new('ShaderNodeNormalMap')
            nt.links.new(tn.outputs['Color'], nm.inputs['Color'])
            nt.links.new(nm.outputs['Normal'], bsdf.inputs['Normal'])
    if alpha_png:
        ti = nt.nodes.new('ShaderNodeTexImage'); ti.image = _img(os.path.join(OWN_TEX, alpha_png))
        nt.links.new(ti.outputs['Color'], bsdf.inputs['Base Color'])
        nt.links.new(ti.outputs['Alpha'], bsdf.inputs['Alpha'])
        m.blend_method = 'CLIP'
        m.alpha_threshold = 0.4
        m.use_backface_culling = False
    _mat_cache[name] = m
    return m


# ---------------------------------------------------------------- mesh builder
class MeshBuilder:
    """Collect polygons with per-corner UVs, normals and colors, then make one object."""

    def __init__(self):
        self.verts = []
        self.faces = []      # (vert indices)
        self.uvs = []        # per face: list of (u, v)
        self.cols = []       # per face: list of (r, g, b, a)
        self.nors = []       # per face: list of Vector or None
        self.mats = []       # per face: material slot index
        self.slots = []      # material objects

    def slot(self, mat):
        if mat not in self.slots:
            self.slots.append(mat)
        return self.slots.index(mat)

    def add_vert(self, p):
        self.verts.append(Vector(p))
        return len(self.verts) - 1

    def face(self, idx, uv, mat, col=None, nor=None):
        self.faces.append(tuple(idx))
        self.uvs.append(uv)
        self.cols.append(col or [(1, 1, 1, 1)] * len(idx))
        self.nors.append(nor)
        self.mats.append(self.slot(mat))

    # A tapered tube along points [(pos, radius)], with cylindrical UVs.
    def tube(self, pts, mat, sides=8, v_scale=1.0, u_scale=1.0, col_fn=None, cap=True, v0=0.0):
        rings = []
        length = v0
        prev = None
        n = len(pts)
        for i, (p, r) in enumerate(pts):
            p = Vector(p)
            if i < n - 1:
                d = (Vector(pts[i + 1][0]) - p).normalized()
            else:
                d = (p - Vector(pts[i - 1][0])).normalized()
            if 0 < i < n - 1:
                d = ((Vector(pts[i + 1][0]) - p).normalized() + (p - Vector(pts[i - 1][0])).normalized()).normalized()
            up = Vector((0, 0, 1)) if abs(d.z) < 0.95 else Vector((1, 0, 0))
            a = d.cross(up).normalized()
            b = d.cross(a).normalized()
            if prev is not None:
                length += (p - prev).length
            prev = p
            ring = []
            for s in range(sides + 1):
                t = s / sides * math.tau
                q = p + (a * math.cos(t) + b * math.sin(t)) * r
                ring.append((self.add_vert(q), s / sides * u_scale, length * v_scale, (a * math.cos(t) + b * math.sin(t))))
            rings.append((ring, p))
        for i in range(n - 1):
            r0, r1 = rings[i][0], rings[i + 1][0]
            for s in range(sides):
                idx = [r0[s][0], r0[s + 1][0], r1[s + 1][0], r1[s][0]]
                uv = [(r0[s][1], r0[s][2]), (r0[s + 1][1], r0[s + 1][2]), (r1[s + 1][1], r1[s + 1][2]), (r1[s][1], r1[s][2])]
                cols = None
                if col_fn:
                    cols = [col_fn(self.verts[k]) for k in idx]
                self.face(idx, uv, mat, cols)
        if cap:
            last, c = rings[-1]
            ci = self.add_vert(c + (c - rings[-2][1]).normalized() * pts[-1][1] * 0.5)
            for s in range(sides):
                idx = [last[s][0], last[s + 1][0], ci]
                cols = [col_fn(self.verts[k]) for k in idx] if col_fn else None
                self.face(idx, [(last[s][1], 1), (last[s + 1][1], 1), (0.5, 1.05)], mat, cols)
        return length

    def quad(self, corners, mat, uv=((0, 0), (1, 0), (1, 1), (0, 1)), col=None, nor=None):
        idx = [self.add_vert(c) for c in corners]
        self.face(idx, list(uv), mat, col, nor)

    def build(self, name, smooth=True):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(v) for v in self.verts], [], self.faces)
        for m in self.slots:
            me.materials.append(m)
        uvl = me.uv_layers.new(name='UVMap')
        cl = me.color_attributes.new('Col', 'FLOAT_COLOR', 'CORNER')
        li = 0
        custom = []
        any_custom = any(n is not None for n in self.nors)
        for fi, poly in enumerate(me.polygons):
            poly.material_index = self.mats[fi]
            poly.use_smooth = smooth
            for k, loop in enumerate(poly.loop_indices):
                uvl.data[loop].uv = self.uvs[fi][k]
                cl.data[loop].color = self.cols[fi][k]
            if any_custom:
                for k in range(poly.loop_total):
                    n = self.nors[fi][k] if self.nors[fi] is not None else poly.normal
                    custom.append(tuple(n))
        me.validate()
        if any_custom and len(custom) == len(me.loops):
            me.normals_split_custom_set(custom)
        me.update()
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


# ---------------------------------------------------------------- primitives as objects
def prim(kind, name, mat, loc=(0, 0, 0), scale=(1, 1, 1), rot=(0, 0, 0), parent=None, bevel=0.0, smooth=True, **kw):
    ops = {
        'cube': bpy.ops.mesh.primitive_cube_add,
        'cyl': bpy.ops.mesh.primitive_cylinder_add,
        'cone': bpy.ops.mesh.primitive_cone_add,
        'sphere': bpy.ops.mesh.primitive_uv_sphere_add,
        'ico': bpy.ops.mesh.primitive_ico_sphere_add,
        'torus': bpy.ops.mesh.primitive_torus_add,
    }
    ops[kind](**kw)
    ob = bpy.context.active_object
    ob.name = name
    ob.location = loc
    ob.rotation_euler = rot
    ob.scale = scale
    ob.data.materials.append(mat)
    if smooth:
        for p in ob.data.polygons:
            p.use_smooth = True
    apply_tf(ob)
    if bevel:
        m = ob.modifiers.new('bev', 'BEVEL'); m.width = bevel; m.segments = 2; m.limit_method = 'ANGLE'
    if parent is not None:
        ob.parent = parent
    return ob


def apply_tf(ob):
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def apply_mods(ob):
    bpy.context.view_layer.objects.active = ob
    for m in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


def join(objs, name):
    for o in objs:
        apply_mods(o)
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    ob = bpy.context.active_object
    ob.name = name
    return ob


def set_origin(ob, point):
    """Move object origin to world point without moving the geometry."""
    point = Vector(point)
    ob.data.transform(Matrix.Translation(-(point - ob.location)))
    ob.location = point


def box_uv(ob, size=1.0):
    """Simple cube projection UVs (world units / size)."""
    me = ob.data
    if not me.uv_layers:
        me.uv_layers.new(name='UVMap')
    uvl = me.uv_layers.active
    for poly in me.polygons:
        n = poly.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        for li in poly.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            if ax == 0:
                uvl.data[li].uv = (co.y / size, co.z / size)
            elif ax == 1:
                uvl.data[li].uv = (co.x / size, co.z / size)
            else:
                uvl.data[li].uv = (co.x / size, co.y / size)


def export(path_name, objs=None, images=True):
    os.makedirs(OUT, exist_ok=True)
    if objs is not None:
        bpy.ops.object.select_all(action='DESELECT')
        for o in objs:
            o.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=os.path.join(OUT, path_name + '.glb'), export_format='GLB',
        use_selection=objs is not None, export_image_format='AUTO' if images else 'NONE', export_jpeg_quality=88,
        export_vertex_color='ACTIVE', export_all_vertex_colors=False, export_apply=True)


def tri_count(objs):
    n = 0
    for o in objs:
        if o.type == 'MESH':
            for p in o.data.polygons:
                n += len(p.vertices) - 2
    return n


def preview(path, target=(0, 0, 1), dist=6.0, size=512, elev=0.25, azim=0.6):
    """Quick Cycles CPU render for checking shapes."""
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 24
    sc.render.resolution_x = size
    sc.render.resolution_y = size
    sc.render.film_transparent = False
    w = bpy.data.worlds.new('w'); sc.world = w
    w.use_nodes = True
    w.node_tree.nodes['Background'].inputs['Color'].default_value = (0.55, 0.65, 0.8, 1)
    w.node_tree.nodes['Background'].inputs['Strength'].default_value = 0.9
    sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN'))
    sun.data.energy = 3.5
    sun.rotation_euler = (0.7, 0.2, 0.8)
    sc.collection.objects.link(sun)
    t = Vector(target)
    cam_pos = t + Vector((math.cos(azim) * math.cos(elev), math.sin(azim) * math.cos(elev), math.sin(elev))) * dist
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
    sc.collection.objects.link(cam)
    cam.location = cam_pos
    cam.rotation_euler = (t - cam_pos).to_track_quat('-Z', 'Y').to_euler()
    sc.camera = cam
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    for o in (sun, cam):
        bpy.data.objects.remove(o)
