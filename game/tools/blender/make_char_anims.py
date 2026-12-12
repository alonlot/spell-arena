# Blender (headless): one animation library for every skinned character.
# Sources (CC0, Quaternius "Universal Animation Library" 1 and 2, from opengameart.org), unzipped into
# game/assets/src/models/ual1 and ual2 (ignored by git). Both use the same 65-bone humanoid rig; clips
# from library 1 come from its FBX and are retargeted onto the library 2 armature through world-space
# deltas from the rest pose (the rest poses match), resampled to 30 fps. A few clips are combined
# (strike + recovery) or get procedural layers (panic arms).
# Output: assets/models/chars/char_anims.glb (armature "Armature" + actions, no mesh).
# Run: blender -b -P game/tools/blender/make_char_anims.py
import bpy, os, math, sys
from mathutils import Matrix, Vector, Quaternion

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
SRC = os.path.join(ROOT, 'assets', 'src', 'models')
UAL1 = os.path.join(SRC, 'ual1', 'Animation Library[Standard]', 'Unreal Engine', 'AL_Standard.fbx')
UAL2 = os.path.join(SRC, 'ual2', 'Universal Animation Library 2 [Standard]', 'Unreal-Godot', 'UAL2_Standard.glb')
OUT = os.path.join(ROOT, 'assets', 'models', 'chars')
FPS = 30
TAU = math.pi * 2.0

# name: (loop, [(library, clip, speed)], overlay)
CLIPS = {
    'idle': (True, [(1, 'Idle_Loop', 1.0)], None),
    'idle_sword': (True, [(1, 'Sword_Idle', 1.0)], None),
    'idle_shield': (True, [(2, 'Idle_Shield_Loop', 1.0)], None),
    'walk': (True, [(1, 'Walk_Loop', 1.0)], None),
    'jog': (True, [(1, 'Jog_Fwd_Loop', 1.0)], None),
    'sprint': (True, [(1, 'Sprint_Loop', 1.0)], None),
    'jump_start': (False, [(1, 'Jump_Start', 1.0)], None),
    'jump_loop': (True, [(1, 'Jump_Loop', 1.0)], None),
    'jump_land': (False, [(1, 'Jump_Land', 1.0)], None),
    'cast_enter': (False, [(1, 'Spell_Simple_Enter', 1.0)], None),
    'cast_idle': (True, [(1, 'Spell_Simple_Idle_Loop', 1.0)], None),
    'cast_shoot': (False, [(1, 'Spell_Simple_Shoot', 1.0)], None),
    'cast_exit': (False, [(1, 'Spell_Simple_Exit', 1.0)], None),
    'throw': (False, [(2, 'OverhandThrow', 1.0)], None),
    'sword_a': (False, [(2, 'Sword_Regular_A', 1.0), (2, 'Sword_Regular_A_Rec', 1.0)], None),
    'sword_b': (False, [(2, 'Sword_Regular_B', 1.0), (2, 'Sword_Regular_B_Rec', 1.0)], None),
    'sword_c': (False, [(1, 'Sword_Attack', 1.0)], None),
    'block': (False, [(2, 'Sword_Block', 1.0)], None),
    'shield_bash': (False, [(2, 'Shield_OneShot', 1.0)], None),
    'hit_chest': (False, [(1, 'Hit_Chest', 1.0)], None),
    'hit_head': (False, [(1, 'Hit_Head', 1.0)], None),
    'stagger': (False, [(2, 'Idle_Shield_Break', 1.0)], None),
    'stun': (True, [(2, 'Zombie_Idle_Loop', 1.0)], 'daze'),
    'levitate': (True, [(1, 'Swim_Idle_Loop', 1.0)], None),
    'panic': (True, [(1, 'Sprint_Loop', 0.8), (1, 'Sprint_Loop', 0.8)], 'panic'),
    'knockback': (False, [(2, 'Hit_Knockback', 1.0)], None),
    'get_up': (False, [(2, 'LayToIdle', 1.0)], None),
    'death': (False, [(1, 'Death01', 1.0)], None),
    'roll': (False, [(1, 'Roll', 1.0)], None),
    'punch': (False, [(1, 'Punch_Cross', 1.0)], None),
    'crouch_idle': (True, [(1, 'Crouch_Idle_Loop', 1.0)], None),
    # creatures (skeletons, ghouls, wraiths, golems, treants, liches)
    'zombie_idle': (True, [(2, 'Zombie_Idle_Loop', 1.0)], None),
    'zombie_walk': (True, [(2, 'Zombie_Walk_Fwd_Loop', 1.0)], None),
    'zombie_scratch': (False, [(2, 'Zombie_Scratch', 1.0)], None),
    'crouch_walk': (True, [(1, 'Crouch_Fwd_Loop', 1.0)], None),
    'prowl': (True, [(1, 'Sprint_Loop', 1.0)], 'prowl'),
    'leap_start': (False, [(2, 'NinjaJump_Start', 1.0)], None),
    'leap_air': (True, [(2, 'NinjaJump_Idle_Loop', 1.0)], None),
    'leap_land': (False, [(2, 'NinjaJump_Land', 1.0)], None),
    'hover': (True, [(1, 'Idle_Loop', 1.0)], 'hover'),
    'bow_aim': (True, [(1, 'Idle_Loop', 1.0)], 'bow'),
    'bow_shoot': (False, [(1, 'Idle_Loop', 2.4)], 'bow_shoot'),
    'slam': (False, [(1, 'Idle_Loop', 1.6)], 'slam'),
    'roar': (False, [(1, 'Idle_Loop', 1.15)], 'roar'),
    'hook': (False, [(2, 'Melee_Hook', 1.0), (2, 'Melee_Hook_Rec', 1.0)], None),
    'jab': (False, [(1, 'Punch_Jab', 1.0)], None),
}


def load():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 24
    bpy.ops.import_scene.gltf(filepath=UAL2)
    tgt = bpy.data.objects['Armature']
    tgt.name = 'Armature'
    lib2 = {a.name[:-len('_Armature')]: a for a in bpy.data.actions if a.name.endswith('_Armature')}
    before = set(bpy.data.objects)
    bpy.ops.import_scene.fbx(filepath=UAL1)
    fbx_fps = bpy.context.scene.render.fps
    src = [o for o in bpy.data.objects if o not in before and o.type == 'ARMATURE'][0]
    lib1 = {a.name.split('|')[-1]: a for a in bpy.data.actions if '|' in a.name}
    for o in list(bpy.data.objects):
        if o.type == 'MESH':
            bpy.data.objects.remove(o)
    print('fbx fps', fbx_fps)
    return tgt, src, lib1, lib2, fbx_fps


def rest_world(arm):
    return {b.name: arm.matrix_world @ b.matrix_local for b in arm.data.bones}


def sample(arm, action, frame):
    arm.animation_data_create()
    arm.animation_data.action = action
    sc = bpy.context.scene
    f = int(math.floor(frame))
    sc.frame_set(f, subframe=frame - f)
    return {pb.name: arm.matrix_world @ pb.matrix for pb in arm.pose.bones}


def rot_about(m_dict, bones, R, pivot):
    T = Matrix.Translation(pivot) @ R.to_matrix().to_4x4() @ Matrix.Translation(-pivot)
    for b in bones:
        m_dict[b] = T @ m_dict[b]


def descendants(arm, name):
    out = []
    def rec(b):
        out.append(b.name)
        for c in b.children:
            rec(c)
    rec(arm.data.bones[name])
    return out


def aim_bone(arm, P, name, direction, strength=1.0):
    """Rotate bone (and its children) so its Y axis points along direction (armature space)."""
    m = P[name]
    y = m.to_3x3().col[1].normalized()
    q = y.rotation_difference(direction.normalized())
    q = Quaternion().slerp(q, strength)
    rot_about(P, descendants(arm, name), q, m.translation.copy())


def overlay(kind, arm, P, t):
    """Procedural layers on top of a sampled pose (armature space matrices). t = seconds."""
    if kind == 'panic':
        # arms thrown up and flailing, head shaking, back arched a little
        for side, s in (('l', 1.0), ('r', -1.0)):
            ph = t * 11.0 + (0.0 if s > 0 else 1.9)
            up = Vector((s * (0.55 + 0.25 * math.sin(ph)), -0.25 + 0.35 * math.sin(ph * 0.5 + 1.0), 0.85))
            aim_bone(arm, P, 'upperarm_' + side, up, 0.9)
            el = P['upperarm_' + side].to_3x3().col[1].normalized()
            fore = (el + Vector((s * 0.2 * math.sin(ph + 1.3), -0.5, 0.35 + 0.4 * math.sin(ph * 1.3)))).normalized()
            aim_bone(arm, P, 'lowerarm_' + side, fore, 0.85)
        head = P['Head'].translation.copy()
        q = Quaternion(Vector((0, 0, 1)), 0.35 * math.sin(t * 9.0))
        rot_about(P, descendants(arm, 'neck_01'), q, P['neck_01'].translation.copy())
        q2 = Quaternion(Vector((1, 0, 0)), 0.12)
        rot_about(P, descendants(arm, 'spine_03'), q2, P['spine_03'].translation.copy())
    elif kind in CREATURE_OVERLAYS:
        CREATURE_OVERLAYS[kind](arm, P, t)
    elif kind == 'daze':
        # slow head roll on top of the hunched sway
        q = Quaternion(Vector((0, 1, 0)), 0.18 * math.sin(t * 2.6))
        rot_about(P, descendants(arm, 'neck_01'), q, P['neck_01'].translation.copy())


def _smooth(x):
    x = min(1.0, max(0.0, x))
    return x * x * (3 - 2 * x)


def _bend(arm, P, bone, axis, ang):
    q = Quaternion(Vector(axis), ang)
    rot_about(P, descendants(arm, bone), q, P[bone].translation.copy())


def _reach(arm, P, side, upper, fore, w):
    aim_bone(arm, P, 'upperarm_' + side, Vector(upper), w)
    aim_bone(arm, P, 'lowerarm_' + side, Vector(fore), w)


def ov_prowl(arm, P, t):
    # a beast's lope: the back bent low, arms swinging down to the ground in step with the legs
    ph = t / (20.0 / 30.0) * TAU
    _bend(arm, P, 'spine_01', (1, 0, 0), 0.55)
    _bend(arm, P, 'neck_01', (1, 0, 0), -0.45)
    for side, s in (('l', 1.0), ('r', -1.0)):
        sw = math.sin(ph + (0.0 if s > 0 else math.pi))
        _reach(arm, P, side, (s * 0.25, -0.35 * sw - 0.1, -0.9), (s * 0.15, -0.7 * sw - 0.35, -0.75), 0.85)


def ov_hover(arm, P, t):
    # floating with claws reaching forward, swaying slowly
    om = TAU / 2.5        # Idle_Loop lasts 2.5 s: the sway loops with it
    sw = math.sin(t * om)
    _bend(arm, P, 'spine_01', (1, 0, 0), 0.18 + 0.04 * sw)
    _bend(arm, P, 'neck_01', (1, 0, 0), 0.12)
    for side, s in (('l', 1.0), ('r', -1.0)):
        k = math.sin(t * om + (0.0 if s > 0 else 1.3))
        _reach(arm, P, side, (s * 0.45, -0.75, -0.35 + 0.08 * k), (s * 0.2, -0.95, -0.05 + 0.12 * k), 0.85)
    for side in ('l', 'r'):
        # legs trail back and hang loose
        aim_bone(arm, P, 'thigh_' + side, Vector((0, 0.35, -1)), 0.7)
        aim_bone(arm, P, 'calf_' + side, Vector((0, 0.6, -1)), 0.7)


def _bow_pose(arm, P, w, pull):
    # left arm holds the bow out at the target; the right hand draws the string to the chin
    _bend(arm, P, 'spine_01', (0, 0, 1), 0.5 * w)
    _bend(arm, P, 'neck_01', (0, 0, 1), -0.45 * w)
    _reach(arm, P, 'l', (0.25, -1.0, 0.12), (0.18, -1.0, 0.1), w)
    aim_bone(arm, P, 'upperarm_r', Vector((-0.35, 0.35 + 0.5 * pull, 0.08)), w)
    el = P['lowerarm_r'].translation
    chin = P['Head'].translation + Vector((-0.02, -0.12 + 0.2 * (1 - pull), -0.06))
    aim_bone(arm, P, 'lowerarm_r', chin - el, w)


def ov_bow(arm, P, t):
    _bow_pose(arm, P, 1.0, 1.0)


def ov_bow_shoot(arm, P, t):
    # release: the drawing hand snaps back and opens, then returns to the string
    pull = 1.0 + 0.35 * math.sin(min(1.0, t / 0.25) * math.pi)
    _bow_pose(arm, P, 1.0, min(1.3, pull) if t < 0.25 else max(0.2, 1.0 - (t - 0.25) * 2.0))


def ov_slam(arm, P, t):
    # both fists raised overhead, then smashed down in front (impact at ~0.62 s)
    up = _smooth(t / 0.5)
    down = _smooth((t - 0.5) / 0.14)
    back = _smooth((t - 1.05) / 0.4)
    w = (1.0 - back)
    bend = (-0.25 * up + 0.85 * down) * w
    _bend(arm, P, 'spine_01', (1, 0, 0), bend)
    for side, s in (('l', 1.0), ('r', -1.0)):
        if down <= 0.0:
            _reach(arm, P, side, (s * 0.25, 0.15, 1.0), (s * 0.12, 0.35, 1.0), up * w)
        else:
            u = Vector((s * 0.25, 0.15, 1.0)).lerp(Vector((s * 0.12, -0.8, -0.45)), down)
            f = Vector((s * 0.12, 0.35, 1.0)).lerp(Vector((s * 0.05, -0.55, -0.85)), down)
            _reach(arm, P, side, u, f, w)
    for side in ('l', 'r'):
        aim_bone(arm, P, 'thigh_' + side, Vector((0, -0.35, -1)), 0.5 * down * w)
        aim_bone(arm, P, 'calf_' + side, Vector((0, 0.25, -1)), 0.5 * down * w)


def ov_roar(arm, P, t):
    # chest out, arms flung wide, head thrown back, shaking
    k = _smooth(t / 0.35) * (1.0 - _smooth((t - 1.6) / 0.45))
    tr = 0.03 * math.sin(t * 40.0) * k
    _bend(arm, P, 'spine_01', (1, 0, 0), -0.3 * k)
    _bend(arm, P, 'neck_01', (1, 0, 0), -0.5 * k + tr)
    for side, s in (('l', 1.0), ('r', -1.0)):
        _reach(arm, P, side, (s * 0.85, -0.25, 0.4 + tr), (s * 0.7, -0.45, 0.65), k)


CREATURE_OVERLAYS = {'prowl': ov_prowl, 'hover': ov_hover, 'bow': ov_bow, 'bow_shoot': ov_bow_shoot,
                     'slam': ov_slam, 'roar': ov_roar}


def bake(name, loop, parts, kind, tgt, src, lib1, lib2, fbx_fps):
    R_t = rest_world(tgt)
    R_s = rest_world(src)
    frames = []      # list of (armature, action, source frame, rest dict)
    for lib, clip, speed in parts:
        act = (lib1 if lib == 1 else lib2).get(clip)
        if act is None:
            raise RuntimeError('missing clip %s' % clip)
        arm = src if lib == 1 else tgt
        fps = fbx_fps if lib == 1 else 24
        f0, f1 = act.frame_range
        dur = (f1 - f0) / fps / speed
        n = max(2, int(round(dur * FPS)) + 1)
        for i in range(n if not frames else n):
            if frames and i == 0:
                continue
            frames.append((arm, act, f0 + (f1 - f0) * i / (n - 1), R_s if lib == 1 else R_t))
    new = bpy.data.actions.new(name)
    tgt.animation_data_create()
    tw_inv = tgt.matrix_world.inverted()
    bones = tgt.data.bones
    keys = {b.name: ([], [], []) for b in bones}
    # sample all first (assigning actions to the target changes its pose)
    poses = []
    for arm, act, f, R in frames:
        Wp = sample(arm, act, f)
        P = {}
        for b in bones:
            if b.name not in Wp:
                P[b.name] = tw_inv @ R_t[b.name]
                continue
            D = Wp[b.name] @ R[b.name].inverted()
            P[b.name] = tw_inv @ (D @ R_t[b.name])
        poses.append(P)
    for i, P in enumerate(poses):
        if kind:
            overlay(kind, tgt, P, i / FPS)
        for b in bones:
            if b.parent:
                rest_rel = b.parent.matrix_local.inverted() @ b.matrix_local
                basis = rest_rel.inverted() @ P[b.parent.name].inverted() @ P[b.name]
            else:
                basis = b.matrix_local.inverted() @ P[b.name]
            loc, rot, _sc = basis.decompose()
            keys[b.name][0].append(loc)
            keys[b.name][1].append(rot)
    # write fcurves (quaternion continuity)
    for b in bones:
        locs, rots, _ = keys[b.name]
        for k in range(1, len(rots)):
            if rots[k].dot(rots[k - 1]) < 0.0:
                rots[k] = -rots[k]
        moving = any((l - locs[0]).length > 1e-4 for l in locs) or locs[0].length > 1e-4
        dp = 'pose.bones["%s"]' % b.name
        chans = [('rotation_quaternion', 4, [tuple(r) for r in rots])]
        if moving:
            chans.append(('location', 3, [tuple(l) for l in locs]))
        for path, n, vals in chans:
            for c in range(n):
                fc = new.fcurves.new(dp + '.' + path, index=c, action_group=b.name)
                fc.keyframe_points.add(len(vals))
                co = []
                for i, v in enumerate(vals):
                    co += [float(i), v[c]]
                fc.keyframe_points.foreach_set('co', co)
                for kp in fc.keyframe_points:
                    kp.interpolation = 'LINEAR'
    new.use_fake_user = True
    print('CLIP', name, len(poses), 'frames', 'loop' if loop else '')
    return new


def main():
    tgt, src, lib1, lib2, fbx_fps = load()
    for pb in tgt.pose.bones:
        pb.rotation_mode = 'QUATERNION'
    out_actions = []
    for name, (loop, parts, kind) in CLIPS.items():
        out_actions.append(bake(name, loop, parts, kind, tgt, src, lib1, lib2, fbx_fps))
    # keep only the new clips and the target armature
    for a in list(bpy.data.actions):
        if a not in out_actions:
            bpy.data.actions.remove(a)
    for o in list(bpy.data.objects):
        if o != tgt:
            bpy.data.objects.remove(o)
    sc = bpy.context.scene
    sc.render.fps = FPS
    tgt.animation_data.action = None
    for a in out_actions:
        tr = tgt.animation_data.nla_tracks.new()
        tr.name = a.name
        st = tr.strips.new(a.name, 0, a)
        tr.mute = True
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, 'char_anims.glb'), export_format='GLB',
                              export_animations=True, export_animation_mode='NLA_TRACKS', export_force_sampling=False,
                              export_def_bones=False, export_optimize_animation_size=True, export_skins=True)
    print('WROTE', os.path.join(OUT, 'char_anims.glb'))


main()
