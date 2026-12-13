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
- castle_wall_varriation, medieval_blocks_03, clay_roof_tiles_02, grey_roof_tiles, weathered_planks,
  worn_mossy_plasterwall, brown_mud_leaves_01, mossy_rock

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
- wooden_crate_01, wooden_crate_02, wine_barrel_01, wooden_bucket_01, wicker_basket_01, stone_fire_pit,
  wooden_stool_01, tree_stump_01, rock_moss_set_01, rock_moss_set_02, shrub_02, shrub_04, grass_medium_02,
  celandine_01, wooden_ladder, moss_01, rock_face_01

Sky: kloofendal_48d_partly_cloudy_puresky (2k HDRI)

## ambientCG (CC0), https://ambientcg.com

- Leaf001 (used for the leaf atlas)

## Fonts (SIL Open Font License 1.1, see the OFL-*.txt files in fonts/)

- Cinzel by Natanael Gama
- EB Garamond by Georg Duffner and Octavio Pardo
- IM FELL English (roman and italic) by Igino Marini: the spellbook's text
- UnifrakturMaguntia by j. 'mach' wust and Peter Wiegel: the spell names in the spellbook

## Narrator voice

- The old wizard (assets/voice/narrator/, tools/trailer_voice/): recorded with ElevenLabs text to speech, stock voice "George"; the lines were written for this game (assets/voice/narrator/lines.json, tools/make_narrator.py)

## Made for this game

- Trees, bushes, weapons, knight and wizard: Blender scripts in `game/tools/blender/`
- Wizard faces (sculpted heads, eyes, brows, beards), the knight's great helm: `game/tools/blender/make_skinned_chars.py`;
  the painted face and the beard strand textures (`textures/chars/face_*`, `hair_*`): `game/tools/make_face_textures.py`
- Leaf, pine and grass atlases: `game/tools/make_foliage_atlas.py`
- Castle, village and other buildings: built in code in `game/scripts/structures.gd`
- UI blips, the spell-weaving hum, choir and howl layers and a few fallback sounds: made in code in `game/scripts/audio.gd`

- Castle, village and other buildings: built in code in `game/scripts/structures.gd` with the mesh builder
  `game/scripts/geo.gd` and the weathering shader `game/shaders/building.gdshader`
- Dusk and night sky (stars, moon, clouds): `game/shaders/sky.gdshader`
- Ambient sounds, wind, flight loops, choir, whisper and howl layers: made in code in `game/scripts/audio.gd`
- Spell shaders, rune circles, decal textures: `game/shaders/fx/` and `game/scripts/spell_fx.gd`

## Sound effects generated with ElevenLabs

Sound effects generated with ElevenLabs Sound Effects for this game. The files `sfx/<category>_g<n>.ogg`
are made from text prompts by `game/tools/gen_sfx.py` (it holds every prompt and cuts, loops and
loudness-matches the takes). Generated categories:

- Spells, per element (fire, ice, lightning, arcane, nature, shadow, holy, water, earth, wind, void, blood, chaos):
  casts `cast_*`, small impacts `imp_*`, big explosions `blast_*` and `boom`, flight loops `fly_*`
- Spell kinds: `chain`, beam loops `beam_*`, `shield_up`, `shield_hit`, `heal`, `blink`, `wall_stone`, `wall_ice`,
  `wall_energy`, `summon`, `rain_fire`, `rain_ice`, `thunder`, `shatter`, `freeze`, `charge`
- Combat: `swing`, `hit_armor`, `hit_flesh`, `hit_wood`, `bow`, `bow_draw`, `bodyfall`, footsteps `step_stone`,
  `step_grass`, `step_wood`, `step_armor`
- Voices (wordless): `grunt`, `pain`, `death`, `chant`, `whisper`
- Interface: `page`, `forged`, `horn`, `fanfare`, `pickup`, `enchant`, `heartbeat`, `fizzle`
- Ambience loops: `amb_wind`, `amb_forest`, `amb_river`, `amb_torch`, `amb_battle`
- Dungeons: ambience loops `amb_cave`, `amb_crypt`, `amb_flood`; `drip`, `growl`, `stone_grind` (coffin lids),
  traps `spikes`, `pendulum`, `firejet`, `rockfall`; `chest`; the portal loop `beam_portal`

- Creatures (prompts in `game/tools/gen_creature_sfx.py`): `bone_rattle`, `bone_collapse`, `bone_rise`, `ghoul_snarl`,
  `wraith_wail`, `spider_hiss`, `spider_skitter`, `web_shot`, `acid_spit`, `queen_screech`, `wolf_growl`, `wolf_bite`,
  `wolf_howl`, `golem_rumble`, `golem_slam`, `slime_squelch`, `bat_screech`, `bat_flap`, `treant_creak`, `boss_roar`,
  `lich_laugh`

## Sound effects (CC0), https://opengameart.org

The CC0 files `sfx/<category>_<n>.ogg` play as extra variations next to the generated ones (`imp_*`,
`boom`, `heal`, `shatter`, `thunder`, `page`) or alone (`whoosh`, `fire_cast`, `fire_loop`, `zap`, `debris`,
`crunch`, `splash`, `gong`, `metal`, `wood`, `blade`, `flesh`). The files in `sfx/` are cut, trimmed and loudness-matched from these packs by `game/tools/make_sfx.py`:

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

## Music

The files in `music/` are converted, trimmed and loudness-matched by `game/tools/make_music.py` and played by `game/scripts/music.gd`.

From OpenGameArt.org, all CC0 (public domain); credit is not required but given gladly:

- Menu: "Fantasy Orchestral Theme" by Joth, https://opengameart.org/content/fantasy-orchestral-theme
- Explore: "Medieval: The Bard's Tale" (loop version) by RandomMind, https://opengameart.org/content/medieval-the-bards-tale
- Explore: "Medieval: The Old Tower Inn" (loop version) by RandomMind, https://opengameart.org/content/medieval-the-old-tower-inn
- Explore: "Fantasy: Rising Moon" by RandomMind, https://opengameart.org/content/fantasy-rising-moon
- Explore: "The Field Of Dreams" by pauliuw, https://opengameart.org/content/the-field-of-dreams
- Battle: "Battle Theme A" by The Cynic Project (cynicmusic.com, pixelsphere.org), https://opengameart.org/content/battle-theme-a
- Battle: "Determined Pursuit (epic orchestra loop)" by Emma_MA, https://opengameart.org/content/determined-pursuit-epic-orchestra-loop
- Battle: "Fantasy Choir 2" from "Fantasy Choir - 3 orchestral pieces" by cesisco, https://opengameart.org/content/fantasy-choir-3-orchestral-pieces
- Battle: "Laments of the War" by Cethiel, https://opengameart.org/content/laments-of-the-war
- Boss: "Epic Boss Battle" by Juhani Junkala (SubspaceAudio), https://opengameart.org/content/boss-battle-music
- Boss: "Fantasy Choir 3" from "Fantasy Choir - 3 orchestral pieces" by cesisco, https://opengameart.org/content/fantasy-choir-3-orchestral-pieces
- Dungeon: "Dungeon Ambience" by yd, https://opengameart.org/content/dungeon-ambience
- Dungeon: "Echoes of the Past" by isaiah658, https://opengameart.org/content/echoes-of-the-past

Generated for this game with the ElevenLabs sound generation API (the prompts are in `make_music.py`):

- Stings: `sting_wave_start.ogg` (war horn), `sting_wave_clear.ogg` (victory fanfare), `sting_defeat.ogg` (defeat)

## Made for this project (procedural, no third-party content)
- fx/particle_atlas.png: particle sprites for custom spell looks, generated by tools/make_particle_atlas.py

## Characters (skinned knight, wizards, archmage, dummy)

- Skeleton, base body mesh and animations: Universal Animation Library and Universal Animation Library 2 by Quaternius (CC0), https://quaternius.com, downloaded from https://opengameart.org. Clips are retargeted and baked into `models/chars/char_anims.glb` by `game/tools/blender/make_char_anims.py`.
- Armor, robes, hoods, hats, beards, capes and the training dummy are built on that body by `game/tools/blender/make_skinned_chars.py`.
- First-person arms (`models/fp/fp_arm_r.glb`, `fp_arm_l.glb`: sleeve, leather gauntlet glove with cuff, strap, buckle
  and seams, hand and finger bones) are modelled in code by `game/tools/blender/make_fp_arms.py`; no third-party meshes.
  They are lit with the character textures listed below (brown_leather for the glove).
- Character textures in `textures/chars/` are made by `game/tools/make_char_textures.py` from: ambientCG Chainmail004 (CC0, https://ambientcg.com); Poly Haven poly_wool_herringbone, rough_linen, velour_velvet, brown_leather, hessian_230 (CC0, https://polyhaven.com); steel and dark steel are procedural.
- Dungeons (scripts/dungeon_gen.gd, dungeon_kit.gd, structures.gd entrances): all geometry, the cobweb and rune
  textures and the barrier and portal shaders are made in code; they reuse the textures and models listed above.


## Creatures

- Humanoid creatures (skeleton warrior and archer, bone lord, lich, wraith, ghoul, golem, treant, bone pile) are built
  on the same Quaternius UAL2 body and skeleton (CC0) by `game/tools/blender/make_creatures.py`; extra clips (crawl,
  prowl, leap, hover, bow, slam, roar, hook) are made from the Quaternius clips by `make_char_anims.py`.
- Beasts (dire wolf, cave bat, spider parts) are modelled in code by `game/tools/blender/make_beasts.py`; no third-party
  meshes. Slimes are drawn in code (`game/scripts/creature_rig.gd`).
- Creature materials use the Poly Haven (CC0) textures listed above (white_plaster_rough_01 for bone, metal_plate for
  rust, rock_face and mossy_rock for stone, bark_brown_02 for bark) and the character textures; fur, chitin patterns,
  stone cracks, wraith cloth and slime jelly are shaders in `game/scripts/char_mats.gd` and `creature_rig.gd`.
