# Blender (headless): reduce Poly Haven models to game budgets and export .glb.
# Run: blender -b -P game/tools/blender/process_models.py
import bpy, os
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', '..', 'assets', 'src', 'models')
OUT = os.path.join(HERE, '..', '..', 'assets', 'models')
# name -> target triangle count (0 = keep)
TARGET = {
    'rock_07': 2500, 'boulder_01': 4000, 'namaqualand_boulder_02': 4000, 'dead_tree_trunk': 4000,
    'fern_02': 0, 'large_castle_door': 0, 'Lantern_01': 5000, 'Barrel_01': 0, 'WoodenTable_01': 0,
    'kite_shield': 4000, 'ornate_medieval_dagger': 0, 'ornate_medieval_mace': 0,
    'painted_wooden_bench': 0, 'modular_wooden_pier': 20000,
    'wooden_crate_01': 1500, 'wooden_crate_02': 1500, 'wine_barrel_01': 2500, 'wooden_bucket_01': 1500,
    'wicker_basket_01': 2500, 'stone_fire_pit': 3000, 'wooden_lantern_01': 3000, 'wooden_stool_01': 1500,
    'tree_stump_01': 3000, 'rock_moss_set_01': 6000, 'rock_moss_set_02': 6000, 'shrub_02': 6000,
    'shrub_04': 6000, 'grass_medium_02': 3000, 'celandine_01': 2500, 'wooden_axe': 1000,
    'wooden_ladder': 1500, 'moss_01': 2000, 'dry_branches_medium_01': 2500, 'rock_face_01': 6000,
}
# optional: only process the names given after "--"
import sys
if '--' in sys.argv:
    only = sys.argv[sys.argv.index('--') + 1:]
    TARGET = {k: v for k, v in TARGET.items() if k in only}

def tris(objs):
    n = 0
    for o in objs:
        if o.type == 'MESH':
            for p in o.data.polygons: n += len(p.vertices) - 2
    return n

os.makedirs(OUT, exist_ok=True)
for name, target in TARGET.items():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, name, name + '.gltf'))
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    before = tris(meshes)
    if target and before > target:
        ratio = target / before
        for o in meshes:
            m = o.modifiers.new('dec', 'DECIMATE')
            m.ratio = ratio
            m.use_collapse_triangulate = True
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.modifier_apply(modifier='dec')
    after = tris(meshes)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name.lower() + '.glb'), export_format='GLB', export_image_format='JPEG', export_jpeg_quality=88)
    print(f'MODEL {name}: {before} -> {after} tris')
