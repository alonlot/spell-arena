#!/usr/bin/env python3
"""Downloads the CC0 source assets (Poly Haven, ambientCG) into game/assets/src.
All assets are CC0 (public domain). Run: python3 game/tools/fetch_assets.py"""
import io, json, os, sys, urllib.request, zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets')
UA = {'User-Agent': 'spell-arena-asset-fetch/1.0'}

# texture name -> resolution
TEXTURES = {
    # terrain
    'leafy_grass': '2k', 'forest_leaves_02': '1k', 'rocky_trail': '1k', 'rock_face': '2k',
    'coast_sand_01': '1k', 'snow_02': '1k', 'rocks_ground_01': '1k',
    # castle and village
    'castle_wall_slates': '2k', 'medieval_blocks_02': '1k', 'cobblestone_floor_01': '2k',
    'roof_slates_02': '1k', 'white_plaster_rough_01': '1k', 'medieval_wood': '1k',
    'thatch_roof_angled': '1k', 'wood_planks': '1k',
    # nature and characters
    'bark_brown_02': '1k', 'metal_plate': '1k', 'fabric_leather_02': '1k', 'quatrefoil_jacquard_fabric': '1k',
    # architecture pass: rubble castle stone, ashlar trims, real roof tiles, weathered wood and plaster
    'castle_wall_varriation': '2k', 'medieval_blocks_03': '1k', 'clay_roof_tiles_02': '1k', 'grey_roof_tiles': '1k',
    'weathered_planks': '1k', 'worn_mossy_plasterwall': '1k', 'brown_mud_leaves_01': '1k', 'mossy_rock': '1k',
}
MAPS = {'Diffuse': 'diff', 'nor_gl': 'nor_gl', 'arm': 'arm'}
MODELS = ['rock_07', 'boulder_01', 'namaqualand_boulder_02', 'dead_tree_trunk', 'fern_02', 'large_castle_door',
          'Lantern_01', 'Barrel_01', 'WoodenTable_01', 'kite_shield', 'ornate_medieval_dagger',
          'ornate_medieval_mace', 'painted_wooden_bench', 'modular_wooden_pier',
          # props and ground cover
          'wooden_crate_01', 'wooden_crate_02', 'wine_barrel_01', 'wooden_bucket_01', 'wicker_basket_01',
          'stone_fire_pit', 'wooden_lantern_01', 'wooden_stool_01', 'tree_stump_01', 'rock_moss_set_01',
          'rock_moss_set_02', 'shrub_02', 'shrub_04', 'grass_medium_02', 'celandine_01', 'wooden_axe',
          'wooden_ladder', 'moss_01', 'dry_branches_medium_01', 'rock_face_01']
HDRI = ('kloofendal_48d_partly_cloudy_puresky', '2k')
AMBIENTCG = ['Leaf001_1K-JPG']


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        return r.read()


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(data)


def fetch(url, path):
    if os.path.exists(path):
        return
    print('  ', os.path.relpath(path, ROOT))
    save(path, get(url))


def main():
    for name, res in TEXTURES.items():
        print('texture', name)
        files = json.loads(get(f'https://api.polyhaven.com/files/{name}'))
        for key, short in MAPS.items():
            url = files[key][res]['jpg']['url']
            fetch(url, os.path.join(ROOT, 'src/textures', name, f'{name}_{short}.jpg'))
    for name in MODELS:
        print('model', name)
        files = json.loads(get(f'https://api.polyhaven.com/files/{name}'))
        g = files['gltf']['1k']['gltf']
        base = os.path.join(ROOT, 'src/models', name)
        fetch(g['url'], os.path.join(base, f'{name}.gltf'))
        for rel, inc in g.get('include', {}).items():
            fetch(inc['url'], os.path.join(base, rel))
    name, res = HDRI
    print('hdri', name)
    files = json.loads(get(f'https://api.polyhaven.com/files/{name}'))
    fetch(files['hdri'][res]['hdr']['url'], os.path.join(ROOT, 'src/hdri', f'{name}_{res}.hdr'))
    for z in AMBIENTCG:
        out = os.path.join(ROOT, 'src/ambientcg', z)
        if os.path.isdir(out):
            continue
        print('ambientcg', z)
        zipfile.ZipFile(io.BytesIO(get(f'https://ambientcg.com/get?file={z}.zip'))).extractall(out)
    print('done')


if __name__ == '__main__':
    sys.exit(main())
