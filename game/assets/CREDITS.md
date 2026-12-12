# Asset credits

All third-party assets in this folder are free to use in any project.

## Poly Haven (CC0, public domain), https://polyhaven.com

Textures (1k and 2k):
- leafy_grass
- forest_leaves_02
- rocky_trail
- rock_face
- coast_sand_01
- snow_02
- rocks_ground_01
- castle_wall_slates
- medieval_blocks_02
- cobblestone_floor_01
- roof_slates_02
- white_plaster_rough_01
- medieval_wood
- thatch_roof_angled
- wood_planks
- bark_brown_02
- metal_plate
- fabric_leather_02
- quatrefoil_jacquard_fabric

Models:
- rock_07
- boulder_01
- namaqualand_boulder_02
- dead_tree_trunk
- fern_02
- large_castle_door
- Lantern_01
- Barrel_01
- WoodenTable_01
- kite_shield
- ornate_medieval_dagger
- ornate_medieval_mace
- painted_wooden_bench
- modular_wooden_pier

Sky: kloofendal_48d_partly_cloudy_puresky (2k HDRI)

## ambientCG (CC0), https://ambientcg.com

- Leaf001 (used for the leaf atlas)

## Fonts (SIL Open Font License 1.1, see the OFL-*.txt files in fonts/)

- Cinzel by Natanael Gama
- EB Garamond by Georg Duffner and Octavio Pardo

## Made for this game

- Trees, bushes, weapons, knight and wizard: Blender scripts in `game/tools/blender/`
- Leaf, pine and grass atlases: `game/tools/make_foliage_atlas.py`
- Castle, village and other buildings: built in code in `game/scripts/structures.gd`
- Ambient sounds, wind, flight loops, choir, whisper and howl layers: made in code in `game/scripts/audio.gd`
- Spell shaders, rune circles, decal textures: `game/shaders/fx/` and `game/scripts/spell_fx.gd`

## Sound effects (CC0), https://opengameart.org

The files in `sfx/` are cut, trimmed and loudness-matched from these packs by `game/tools/make_sfx.py`:

- 150 Combat Sound Effects (`150gameeffectsounds.zip`), /content/150-combat-sound-effects. A CC0 collection with sounds from CoMiGo (Bleeps and Bloops), Kenney (Impact Sounds, RPG Audio, Sci-fi Sounds), Kronbits (200 Free SFX) and lentikula (Basic, Druid and Healing Spell Impacts). See the LICENSES.txt file in the pack.
- 80 CC0 RPG SFX, /content/80-cc0-rpg-sfx
- 100 CC0 SFX, /content/100-cc0-sfx
- 100 CC0 SFX #2, /content/100-cc0-sfx-2
- 3 Dark Magic Spells, /content/3-dark-magic-spells
- Cure Magic, /content/cure-magic
- Ice Breaking/Shattering, /content/ice-breakingshattering
- Fire Staff Sound Effects (LEGIT Audio), /content/fire-staff-sound-effects
- Fire Crackling, /content/fire-crackling
- Swishes Sound Pack, /content/swishes-sound-pack

## Characters (skinned knight, wizards, archmage, dummy)

- Skeleton, base body mesh and animations: Universal Animation Library and Universal Animation Library 2 by Quaternius (CC0), https://quaternius.com, downloaded from https://opengameart.org. Clips are retargeted and baked into `models/chars/char_anims.glb` by `game/tools/blender/make_char_anims.py`.
- Armor, robes, hoods, hats, beards, capes and the training dummy are built on that body by `game/tools/blender/make_skinned_chars.py`.
- Character textures in `textures/chars/` are made by `game/tools/make_char_textures.py` from: ambientCG Chainmail004 (CC0, https://ambientcg.com); Poly Haven poly_wool_herringbone, rough_linen, velour_velvet, brown_leather, hessian_230 (CC0, https://polyhaven.com); steel and dark steel are procedural.
