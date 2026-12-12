# Blender (headless): rigid-part characters (plate knight, robed wizard) for procedural animation.
# Each part is its own object with the origin on its joint, parented in a hierarchy:
#   pelvis > torso > head, upper_arm_l/r > lower_arm > hand > grip ; pelvis > thigh_l/r > shin > foot
# Facing Blender +Y, which is Godot -Z after glTF export. Right side = +X.
# Run: blender -b -P game/tools/blender/make_characters.py [-- --preview DIR]
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blib, bpy
from mathutils import Vector, Matrix

PREVIEW = None
if '--' in sys.argv:
    a = sys.argv[sys.argv.index('--') + 1:]
    if '--preview' in a:
        PREVIEW = a[a.index('--preview') + 1]

# joints (right side; left mirrors x)
J = dict(pelvis=(0, 0, 0.98), torso=(0, 0, 1.06), head=(0, 0, 1.55),
         upper_arm=(0.235, 0, 1.44), lower_arm=(0.25, 0, 1.15), hand=(0.255, 0.01, 0.89),
         thigh=(0.105, 0, 0.94), shin=(0.105, 0.01, 0.53), foot=(0.105, 0, 0.1))


def M():
    return dict(
        steel=blib.material('armor_steel', color=(0.62, 0.63, 0.66), rough=0.35, metal=1.0),
        mail=blib.material('mail', color=(0.35, 0.36, 0.38), rough=0.55, metal=1.0),
        tabard=blib.material('tabard', color=(0.55, 0.08, 0.07), rough=0.85),
        leather=blib.material('leather', color=(0.28, 0.16, 0.08), rough=0.75),
        gold=blib.material('gold', color=(0.95, 0.7, 0.3), rough=0.3, metal=1.0),
        visor=blib.material('visor', color=(0.01, 0.01, 0.01), rough=0.6),
        skin=blib.material('skin', color=(0.75, 0.55, 0.45), rough=0.6),
        beard=blib.material('beard', color=(0.75, 0.74, 0.72), rough=0.9),
        robe=blib.material('robe', color=(0.18, 0.12, 0.42), rough=0.9),
        robe_trim=blib.material('robe_trim', color=(0.8, 0.62, 0.25), rough=0.6),
        eye=blib.material('eye_glow', color=(0.5, 0.9, 1.0), rough=0.3),
        cloth_dark=blib.material('cloth_dark', color=(0.12, 0.1, 0.09), rough=0.9),
    )


def mirror(p, side):
    return (p[0] * side, p[1], p[2])


def tube(name, mat, pts, sides=12, cap=True):
    mb = blib.MeshBuilder()
    mb.tube(pts, mat, sides=sides, v_scale=2, u_scale=2, cap=cap)
    return mb.build(name)


def ell(name, mat, loc, scale, seg=16, rings=10):
    return blib.prim('sphere', name, mat, loc=loc, scale=scale, segments=seg, ring_count=rings)


def oval_tube(name, mat, rings, sides=16, cap_top=False, cap_bottom=False):
    """rings: [(z, rx, ry, cy)] elliptic cross sections stacked along Z."""
    mb = blib.MeshBuilder()
    idx = []
    for k, (z, rx, ry, cy) in enumerate(rings):
        row = []
        for s in range(sides + 1):
            a = s / sides * math.tau
            row.append(mb.add_vert((math.cos(a) * rx, cy + math.sin(a) * ry, z)))
        idx.append(row)
    for k in range(len(rings) - 1):
        for s in range(sides):
            mb.face([idx[k][s], idx[k][s + 1], idx[k + 1][s + 1], idx[k + 1][s]],
                    [(s / sides * 2, k * 0.5), ((s + 1) / sides * 2, k * 0.5), ((s + 1) / sides * 2, (k + 1) * 0.5), (s / sides * 2, (k + 1) * 0.5)], mat)
    for cap, k in ((cap_bottom, 0), (cap_top, len(rings) - 1)):
        if cap:
            z, rx, ry, cy = rings[k]
            c = mb.add_vert((0, cy, z))
            for s in range(sides):
                f = [idx[k][s], idx[k][s + 1], c] if k else [idx[k][s + 1], idx[k][s], c]
                mb.face(f, [(0, 0), (1, 0), (0.5, 1)], mat)
    return mb.build(name)


def part(name, objs, joint):
    ob = blib.join(objs, name) if len(objs) > 1 else objs[0]
    if len(objs) == 1:
        blib.apply_mods(ob)
        ob.name = name
    blib.set_origin(ob, joint)
    return ob


def parent(child, par):
    child.parent = par
    child.matrix_parent_inverse = par.matrix_world.inverted()


def grip(name, hand, loc, rot):
    e = bpy.data.objects.new(name, None)
    e.empty_display_size = 0.1
    bpy.context.scene.collection.objects.link(e)
    e.location = loc
    e.rotation_euler = rot
    parent(e, hand)
    return e


def limbs(m, style):
    """Arms and legs for both sides. Returns dict of parts."""
    P = {}
    for side, sfx in ((1, 'r'), (-1, 'l')):
        sh = Vector(mirror(J['upper_arm'], side)); el = Vector(mirror(J['lower_arm'], side))
        wr = Vector(mirror(J['hand'], side))
        hp = Vector(mirror(J['thigh'], side)); kn = Vector(mirror(J['shin'], side)); an = Vector(mirror(J['foot'], side))
        if style == 'knight':
            ua = [tube('ua', m['mail'], [(tuple(sh), 0.062), (tuple(el + Vector((0, 0, 0.05))), 0.056)]),
                  tube('rerebrace', m['steel'], [(tuple(sh - Vector((0, 0, 0.1))), 0.064), (tuple(el + Vector((0, 0, 0.06))), 0.059)], cap=False),
                  ell('pauldron', m['steel'], tuple(sh + Vector((0.02 * side, 0, 0.02))), (0.11, 0.115, 0.085)),
                  ell('pauldron2', m['steel'], tuple(sh + Vector((0.035 * side, 0, -0.045))), (0.1, 0.105, 0.06))]
            la = [ell('couter', m['steel'], tuple(el), (0.062, 0.07, 0.065)),
                  tube('vambrace', m['steel'], [(tuple(el - Vector((0, 0, 0.03))), 0.054), (tuple(wr + Vector((0, 0, 0.05))), 0.046), (tuple(wr + Vector((0, 0, 0.02))), 0.058)], cap=False)]
            hd = [ell('fist', m['steel'], tuple(wr + Vector((0, 0.012, -0.07))), (0.047, 0.055, 0.065)),
                  ell('thumb', m['leather'], tuple(wr + Vector((-0.03 * side, 0.045, -0.06))), (0.02, 0.03, 0.022))]
            th = [tube('thigh', m['mail'], [(tuple(hp + Vector((0, 0, 0.04))), 0.088), (tuple(kn + Vector((0, 0, 0.03))), 0.068)]),
                  oval_tube('cuisse', m['steel'], [(z, 0.08 - 0.012 * t, 0.075 - 0.01 * t, 0.012) for t, z in ((0, 0), (1, -0.3))])]
            th[1].location = hp - Vector((0, 0, 0.04))
            sn = [ell('poleyn', m['steel'], tuple(kn + Vector((0, 0.018, 0))), (0.064, 0.07, 0.07)),
                  tube('greave', m['steel'], [(tuple(kn - Vector((0, 0, 0.03))), 0.062), (tuple(kn - Vector((0, 0, 0.22))), 0.058), (tuple(an + Vector((0, 0, 0.04))), 0.046)], cap=False)]
            ft = [ell('sabaton', m['steel'], tuple(an + Vector((0, 0.06, -0.045))), (0.06, 0.14, 0.055)),
                  ell('heel', m['leather'], tuple(an + Vector((0, -0.04, -0.06))), (0.05, 0.055, 0.04))]
        else:
            ua = [tube('sleeve_u', m['robe'], [(tuple(sh + Vector((0, 0, 0.03))), 0.07), (tuple(el), 0.078)])]
            la = [tube('sleeve_l', m['robe'], [(tuple(el + Vector((0, 0, 0.02))), 0.075), (tuple(wr + Vector((0, 0, 0.08))), 0.1), (tuple(wr + Vector((0, 0, 0.03))), 0.115)], cap=False),
                  tube('cuff', m['robe_trim'], [(tuple(wr + Vector((0, 0, 0.045))), 0.112), (tuple(wr + Vector((0, 0, 0.025))), 0.117)], cap=False)]
            hd = [ell('hand', m['skin'], tuple(wr + Vector((0, 0.01, -0.06))), (0.04, 0.05, 0.06))]
            th = [tube('leg_u', m['cloth_dark'], [(tuple(hp), 0.075), (tuple(kn), 0.06)])]
            sn = [tube('leg_l', m['cloth_dark'], [(tuple(kn), 0.058), (tuple(an + Vector((0, 0, 0.08))), 0.05)]),
                  tube('boot', m['leather'], [(tuple(an + Vector((0, 0, 0.18))), 0.06), (tuple(an), 0.056)], cap=False)]
            ft = [ell('shoe', m['leather'], tuple(an + Vector((0, 0.05, -0.045))), (0.055, 0.13, 0.05))]
        P['upper_arm_' + sfx] = part('upper_arm_' + sfx, ua, sh)
        P['lower_arm_' + sfx] = part('lower_arm_' + sfx, la, el)
        P['hand_' + sfx] = part('hand_' + sfx, hd, wr)
        P['thigh_' + sfx] = part('thigh_' + sfx, th, hp)
        P['shin_' + sfx] = part('shin_' + sfx, sn, kn)
        P['foot_' + sfx] = part('foot_' + sfx, ft, an)
    return P


def knight():
    m = M()
    pelvis = part('pelvis', [
        oval_tube('faulds', m['steel'], [(1.07, 0.17, 0.13, 0), (0.98, 0.185, 0.14, 0), (0.86, 0.2, 0.15, 0)]),
        oval_tube('skirt', m['tabard'], [(1.0, 0.19, 0.145, 0), (0.8, 0.21, 0.16, 0), (0.62, 0.22, 0.165, 0)]),
        oval_tube('belt', m['leather'], [(1.045, 0.178, 0.137, 0), (1.0, 0.182, 0.14, 0)]),
        ell('buckle', m['gold'], (0, 0.14, 1.022), (0.03, 0.012, 0.025)),
    ], J['pelvis'])
    torso = part('torso', [
        oval_tube('mail_core', m['mail'], [(1.04, 0.16, 0.12, 0), (1.25, 0.19, 0.135, 0.005), (1.42, 0.21, 0.13, 0), (1.5, 0.12, 0.09, 0)], cap_top=True),
        oval_tube('surcoat', m['tabard'], [(1.04, 0.172, 0.13, 0), (1.25, 0.2, 0.147, 0.008), (1.38, 0.205, 0.142, 0.004), (1.43, 0.19, 0.125, 0)]),
        ell('breast', m['steel'], (0, 0.045, 1.3), (0.17, 0.11, 0.14)),
        tube('gorget', m['steel'], [((0, 0, 1.43), 0.11), ((0, 0, 1.53), 0.075)], cap=False),
        blib.prim('cube', 'cross_v', m['gold'], loc=(0, 0.155, 1.25), scale=(0.022, 0.005, 0.1)),
        blib.prim('cube', 'cross_h', m['gold'], loc=(0, 0.156, 1.28), scale=(0.07, 0.005, 0.02)),
    ], J['torso'])
    head = part('head', [
        tube('helm', m['steel'], [((0, 0, 1.52), 0.118), ((0, 0, 1.62), 0.125), ((0, 0, 1.73), 0.12), ((0, 0, 1.79), 0.09), ((0, 0, 1.815), 0.03)], sides=16),
        oval_tube('slit', m['visor'], [(1.665, 0.12, 0.128, 0.0), (1.69, 0.12, 0.128, 0.0)], sides=16),
        blib.prim('cube', 'nasal', m['gold'], loc=(0, 0.126, 1.61), scale=(0.012, 0.008, 0.085)),
        blib.prim('cube', 'brow', m['gold'], loc=(0, 0.0, 1.7), scale=(0.124, 0.124, 0.008)),
        blib.prim('cone', 'crest', m['tabard'], loc=(0, -0.03, 1.86), rot=(0.35, 0, 0), scale=(0.02, 0.07, 0.09), vertices=6),
    ], J['head'])
    P = limbs(m, 'knight')
    return assemble(pelvis, torso, head, P, 'knight')


def wizard():
    m = M()
    pelvis = part('pelvis', [
        oval_tube('robe_skirt', m['robe'], [(1.06, 0.18, 0.14, 0), (0.8, 0.24, 0.2, 0), (0.4, 0.3, 0.27, 0), (0.06, 0.34, 0.31, 0)]),
        oval_tube('hem', m['robe_trim'], [(0.12, 0.333, 0.303, 0), (0.06, 0.343, 0.313, 0)]),
        oval_tube('rope', m['robe_trim'], [(1.05, 0.185, 0.145, 0), (1.01, 0.19, 0.15, 0)]),
        tube('rope_end', m['robe_trim'], [((0.06, 0.14, 1.02), 0.012), ((0.08, 0.15, 0.8), 0.01)]),
    ], J['pelvis'])
    torso = part('torso', [
        oval_tube('robe_top', m['robe'], [(1.04, 0.17, 0.13, 0), (1.25, 0.19, 0.14, 0), (1.42, 0.2, 0.13, 0), (1.5, 0.1, 0.08, 0)], cap_top=True),
        oval_tube('mantle', m['robe_trim'], [(1.33, 0.235, 0.16, 0), (1.43, 0.22, 0.145, 0), (1.5, 0.12, 0.1, 0)]),
        ell('amulet', m['eye'], (0, 0.15, 1.3), (0.025, 0.012, 0.03)),
    ], J['torso'])
    head = part('head', [
        ell('hood', m['robe'], (0, -0.01, 1.65), (0.14, 0.14, 0.165)),
        tube('hood_peak', m['robe'], [((0, -0.06, 1.72), 0.09), ((0, -0.13, 1.78), 0.04), ((0, -0.2, 1.8), 0.008)], sides=10),
        blib.prim('torus', 'hood_rim', m['robe_trim'], loc=(0, 0.1, 1.635), rot=(math.pi / 2 - 0.15, 0, 0), scale=(0.095, 0.13, 0.095), major_radius=1.0, minor_radius=0.16, major_segments=20, minor_segments=6),
        ell('void', m['visor'], (0, 0.09, 1.635), (0.092, 0.06, 0.125)),
        ell('eye_l', m['eye'], (-0.032, 0.153, 1.655), (0.016, 0.006, 0.009)),
        ell('eye_r', m['eye'], (0.032, 0.153, 1.655), (0.016, 0.006, 0.009)),
        tube('scarf', m['robe'], [((0, 0, 1.47), 0.12), ((0, 0.01, 1.55), 0.1)], sides=12, cap=False),
    ], J['head'])
    P = limbs(m, 'wizard')
    return assemble(pelvis, torso, head, P, 'wizard')


def assemble(pelvis, torso, head, P, name):
    root = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(root)
    parent(pelvis, root)
    parent(torso, pelvis)
    parent(head, torso)
    for s in 'rl':
        parent(P['upper_arm_' + s], torso)
        parent(P['lower_arm_' + s], P['upper_arm_' + s])
        parent(P['hand_' + s], P['lower_arm_' + s])
        parent(P['thigh_' + s], pelvis)
        parent(P['shin_' + s], P['thigh_' + s])
        parent(P['foot_' + s], P['shin_' + s])
    # weapon mounts: weapon +Z points forward (+Y) out of the fist
    wr = Vector(J['hand'])
    grip('grip_r', P['hand_r'], (wr.x, wr.y + 0.01, wr.z - 0.07), (-math.pi / 2, 0, 0))
    grip('grip_l', P['hand_l'], (-wr.x, wr.y + 0.01, wr.z - 0.07), (-math.pi / 2, 0, 0))
    objs = [o for o in bpy.context.scene.objects]
    print(f'CHAR {name}: parts={len(objs)} tris={blib.tri_count(objs)}')
    return root


for name, fn in (('knight', knight), ('wizard', wizard)):
    blib.reset()
    root = fn()
    blib.export(name, images=False)
    if PREVIEW:
        # a pose check: bend right arm and left leg
        sc = bpy.context.scene
        sc.objects['lower_arm_r'].rotation_euler.x = 1.0
        sc.objects['upper_arm_r'].rotation_euler.x = 0.5
        sc.objects['thigh_l'].rotation_euler.x = 0.5
        sc.objects['shin_l'].rotation_euler.x = -0.7
        blib.preview(os.path.join(PREVIEW, 'c_' + name + '.png'), target=(0, 0, 1.0), dist=3.6, size=400, elev=0.1, azim=1.1)
print('CHARS DONE')
