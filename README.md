# Spell Arena: Greywatch Vale

A first-person 3D medieval battle game. Hold **V**, say any spell out loud, and Claude (`claude -p`) designs it on the spot. Each new spell is written into your spellbook. You can also find weapons around the vale and say an enchantment for them, which Claude forges too.

- "fireball" works. So does "a swarm of angry ice bees that freeze whatever they sting" or "a spinning wheel of cheese that explodes into mice".
- "enchant my sword with chain lightning" gives your weapon an enchantment: extra damage, effects on every hit, effects on every swing, or a bonus while you hold it.
- Words you said before cast at once (they are in your spellbook). New words take about 2 to 9 s to forge.

There are two clients. Both use the same server, the same spellbook and the same spell rules:

| Client | Folder | Graphics |
|---|---|---|
| **Native game (Godot 4.6)** | `game/` | PBR textures, real-time shadows, SSAO, SSIL, volumetric fog, HDR sky, wind on trees and grass, water with refraction. This is the main version. |
| Browser version (three.js) | `public/` | Simpler graphics. Runs in Chrome or Edge with no install. |

## The map

Greywatch Vale is a 260 m × 260 m valley with mountains on all sides:

| Place | What is there |
|---|---|
| Castle Greywatch | Walls, towers, gatehouse, keep, wall walk, training yard. The armory has a **longsword** and a **maul**. |
| Millbrook | Village with timber houses, market and a blacksmith. The forge has a **war axe**. |
| River and bridge | Stone bridge and a ford with stepping stones. Deep water slows you. |
| Old Watchtower | Ruins on a hill. A **longbow** lies on a pedestal. |
| Whispering Woods | Standing stones with glowing runes. A **spear** is in the circle. |
| Mirror Lake | Dock and rowboat. A **dagger** is at the end of the dock. |
| Forests, farm, windmill, camp | Southfold Forest, Thornwood, fields, a turning windmill, a campfire |

Weapons stand in pillars of light and show on the map. Press **E** to take one. Your old weapon stays on the ground.

## Run it

You need Node 18+ and [Claude Code](https://claude.com/claude-code) installed and logged in (`claude` on your PATH).

### 1. Start the spell server

```bash
npm install
npm start
```

`npm install` also installs local speech-to-text for the native game (Whisper through transformers.js, about 750 MB in `node_modules`). At the first start the server downloads the Whisper model (`Xenova/whisper-base.en`, about 80 MB) from huggingface.co. After that, speech-to-text runs on your CPU with no network. Your voice does not go to a cloud service.

### 2a. Play the native game (recommended)

1. Download **Godot 4.6** (standard version, not .NET) from https://godotengine.org/download.
2. Open Godot, click **Import**, and select `game/project.godot`.
3. Press **F5** (Run). The first import of the textures takes 1 to 3 minutes.

The game connects to the server at `http://127.0.0.1:5173`. To use a different address, set the environment variable `SPELL_SERVER` before you start Godot. The game uses your default microphone. If it finds no microphone, press **Enter** and type your spells.

To make a standalone `.exe` or Linux binary, use **Project > Export** in Godot (Godot asks you to download the export templates one time).

### 2b. Play in the browser

Open http://127.0.0.1:5173 in **Chrome or Edge** (voice uses the browser's Web Speech API). Allow the microphone. Other browsers can still play: press **Enter** to type.

### Options (environment variables)

| Variable | Default | What it does |
|---|---|---|
| `SPELL_MODEL` | `haiku` | Model for `claude -p`. `haiku` is fastest. `sonnet` or `opus` give richer spells but take longer. |
| `PORT` | `5173` | HTTP port |
| `HOST` | `127.0.0.1` | Bind address |
| `CLAUDE_BIN` | `claude` | Path to the Claude Code CLI |
| `SPELL_TIMEOUT_MS` | `60000` | Time limit for one forge |
| `SPELL_PARALLEL` | `3` | Max `claude -p` processes at once |
| `WHISPER_MODEL` | `Xenova/whisper-base.en` | Speech-to-text model for the native game. `Xenova/whisper-small.en` is more accurate and slower. |
| `NO_STT` | | Set to `1` to not load speech-to-text at start |
| `ELEVENLABS_API_KEY` | | Optional. With a key, every forged spell gets its own generated cast, flight and impact sounds (ElevenLabs sound effects, about 3 short generations per new spell). Without it the built-in element sounds play. |
| `SPELL_SOUNDS` | | Set to `0` to turn generated spell sounds off even with a key |

Behind an HTTPS proxy, Node's `fetch` needs `NODE_USE_ENV_PROXY=1` to reach the sound service.

If `claude` fails, the server uses a simple keyword spell or enchantment instead and the game shows a warning.

## Multiplayer

The native game has LAN and internet multiplayer for 2 or more players (ENet, UDP port **7777**).

1. Every player runs their own spell server (`npm start`) and their own Claude Code login. Each player forges their own spells. The game sends the finished spell to the other players, so they see and hear it the same way.
2. One player opens the menu, types a name and clicks **Host co-op**, **Host PvP** or **Host practice**.
3. The other players type the host's IP address and click **Join**.
4. Everybody waits in the lobby. It shows each player with ping (and team in PvP). Players tick **I am ready**. The host can change the mode and the **Time** (day, dusk, night, or a day and night cycle), kick a player, and click **Start** when all are ready (or **Force start**). The pause menu of the host has **Back to lobby**. Everybody sees the host's sky: it is sent when you join and every 10 seconds.
5. A player who joins during a match comes straight into it.

| Mode | What it is |
|---|---|
| Co-op | All players defend the castle against the waves together. A dead player comes back after 4 seconds. |
| PvP | Every wizard is on their own team. Kills show as a score at the top. |
| Practice | Training dummies, no deaths. Use it to show your spells to friends. |

Chat: in the lobby press **Enter** to type. In a match press **T**, type, then **Enter** (Esc closes). Hold the **backtick** key (`` ` ``, under Esc) for the scoreboard: kills, deaths and ping of every player. Tab stays the spellbook.

Up to 8 players. Names must be different (the host adds a number). The host and all players must run the same game version. When the host leaves, the others go back to the menu with a message. A player who stops answering is dropped after a few seconds.

From the command line (after `--`): `--host coop|pvp|practice` (opens the lobby), `--join <IP>`, `--name <name>`, `--port <port>`, `--start practice` to skip the menu, `--time day|dusk|night|dawn|<hour 0-24>` to set the time of day, and `--cycle <minutes>` for a day and night cycle (one day takes that many real minutes).

For play over the internet, the host must forward UDP port 7777 on the router, or all players use a VPN such as Tailscale or ZeroTier.

How it works: the host owns the enemies, all damage, status effects, shields and deaths. Each player moves their own wizard. A spell goes over the network as its JSON and every game plays it, but only the host applies the damage.

- **Checked spells.** The host cleans every spell from another player with the same rules as a forged spell (it asks its own spell server, `POST /api/validate`, and has a built-in copy of the rules when the server does not answer). Numbers are clamped and strong spells cost more mana and have a longer cooldown. The host also checks the mana and cooldown of each player, so a changed game cannot cast faster or stronger.
- **Smooth movement.** Other wizards and enemies are drawn about 100 ms in the past, between two received positions. If packets come late, the game guesses ahead for a moment and then glides back, instead of jumping.
- **Lag compensation.** Your own spells show at once. When the host gets your spell, it plays it as you saw the world: projectiles fly ahead by half your ping (at most 150 ms), and instant hits (explosions at the aim point, chains, the first tick of a beam, weapon blows) are checked against where the targets were on your screen (at most 350 ms back).
- **Your weapon.** The others see the weapon in your hand and the glow of its enchantment.
- **Custom looks and sounds.** A spell's particle layers, surface formulas and shape travel inside its JSON (checked and size-limited like everything else). Its generated sound files are sent once per spell (at most 150 KB, checked as mp3, rate limited).

## Spell looks and sounds

Each of the 13 elements (fire, ice, lightning, arcane, nature, shadow, holy, water, earth, wind, void, blood, chaos) has its own particles, light, trail, decal (scorch, frost, crater, moss, splat), and sound layers. Claude can also set:

- `style` on any effect: that part looks and sounds like another element (a fire meteor that bursts into rocks).
- `vfx.intensity` (0.5 to 2), `vfx.trail` (`ribbon`, `sparks`, `smoke`, `none`), `vfx.sky` (`darken`, `storm`, `blood`, `golden`: the light of the world changes for a moment), `vfx.sfx` (a signature sound: `roar`, `crackle`, `chime`, `boom`, `whisper`, `choir`, `thunder`, `shatter`, `splash`, `howl`).
- 13 projectile shapes: orb, shard, spear, ring, cube, star, disc, crescent, bird, meteor, blade, bolt, skull. The browser version shows the 5 new shapes as an orb.

### Custom looks (designed by Claude for every spell)

Claude is also the VFX artist and sound designer: every spell gets its own look on top of its element. All of it is optional, checked by `public/js/vfx-ext.js` and `public/js/vfx-surface.js` on the server and again in the game (`game/scripts/spell_rules.gd` for the host, `vfx_layers.gd`, `spell_shader.gd`, `spell_shapes.gd` while drawing).

- `vfx.accent`: a third color (c3) next to the two spell colors (c1, c2). Also `vfx.core`, `vfx.impact`, `vfx.density`, `vfx.trailLength`, `vfx.glow`, `vfx.charge` (wind-up before the release).
- `vfx.layers`: up to 8 particle emitters, each for one phase: `cast` (at the hand), `flight` (follows each projectile, or along a beam), `impact` (at hits and blasts), `linger` (over zones, walls, rain, shields and light spells). Each has a sprite kind (spark, ember, flame, smoke, petal, feather, rune, snowflake ... 20 kinds), a motion (burst, spiral, orbit, rise, trail, swarm, vortex ... 12 motions), count or rate, life, speed, size over life, 1 to 3 colors over life, gravity, drag, turbulence, spin, glow, blend, and an optional light (it shares the pool of spell lights). When a spell has layers, the built-in element particles are thinned so the look stays clean.
- `vfx.surface`: small math formulas (`color`, `alpha`, `glow`, `distort`) that paint projectile cores, beams, zone discs, energy walls, shields, turrets and light orbs, for example `mix(c2, c1, fbm(p * 4.0 + t))`. Only numbers, a fixed list of variables (uv, p, t, r, a, fres, seed, c1, c2, c3) and functions (sin, mix, noise, fbm, voronoi, swirl, rings, pulse, hue ...) are allowed; the game translates them into shader code itself and falls back to the element look when a formula is invalid.
- `vfx.form`: up to 8 parts (sphere, spike, ring, blade, horn, wing, cube, torus, crystal, tail, skull, eye, crown, rune) with position, rotation, scale, color, material (core, solid, glass, metal, stone), spin and pulse. A form replaces the projectile `shape`.
- Any effect can have its own `vfx` with layers, surface and form (it wins over the spell's for that effect).
- `sound`: `{cast, flight, impact}` prompts for generated sounds. With `ELEVENLABS_API_KEY` the server makes them right after the forge (`data/sounds/`, served at `/api/sounds/`); the game downloads them in the background and plays them instead of the element sounds.

The native game also has rune circles under casts, branching lightning bolts, shockwave distortion, screen flash and a short hit-stop on big impacts, shadow-casting spell lights, and lit volumetric mist over the river, lake and forests (quality 2 only). Big explosions are heard later when they are far away (speed of sound).

## Controls

| Input | Action |
|---|---|
| Hold **V** or **Mouse 4** | Push to talk: speak a new spell or an enchantment (turns to the Spell Creator page) |
| Say a spell's name | On a spell page: cast a spell from your book (Latin name or English meaning) |
| **Mouse wheel** or **[ ]** | Turn the pages of the book in your hand |
| **Enter** | The spell line: type a spell's name to cast it, or new words to forge a spell (see Typed spells) |
| **Right click** or **Q** | Cast the spell on the open page (on the Creator page: the selected slot) |
| **Left click** (hold to repeat) | Attack with your weapon |
| **1–6** | Select a spell slot (the book turns to that spell) |
| **E** | Take a weapon |
| **WASD**, **Space**, **Shift** | Move, jump, sprint |
| **Tab** or **B** | Open the spellbook |
| **M** | Map of the vale |
| **Esc** | Pause |
| **T** | Chat (network game). A line that starts with **/** is a typed spell, not chat |
| **O** | Offer the open spell page to the wizard you look at (network game) |
| **Y** / **N** | Accept / decline a spell page someone offers you |
| Hold **backtick** (`` ` ``) | Scoreboard (network game) |

**Battle** sends waves of knights and wizards at the castle, with an Archmage every 5 waves. **Practice** starts you in the castle yard with training dummies, and you cannot die.

## Tutorial

Click **Tutorial** in the main menu (the game also offers it once, the first time you start it). It is a short lesson in the castle yard, about 3 to 5 minutes, one instruction at a time at the top of the screen:

1. Walk and look around. 2. Open and close the big book (**Tab**). 3. Forge your first spell on the Spell Creator page (hold **V** and say "a ball of fire"). 4. Turn the pages to it. 5. Cast it by saying its name. 6. Cast it with **Q** or the right mouse button. 7. Hit three training dummies. 8. Forge a spell of another kind (a shield or helpers). 9. Cast it.

Each step waits until you really did it. Without a microphone the lesson teaches typed spells instead. If the spell forge cannot be reached, the book gives you a ready spell and the lesson goes on. To skip it, press **Esc** and click **Skip tutorial**.

## Typed spells

For players with no microphone or in a noisy room. Press **Enter** to open the spell line, type, and press **Enter** again (**Esc** cancels). It works like speaking with **V**:

- New words ("a storm of burning ravens") forge a new spell, written on a new page.
- A spell's name or meaning ("Telum Ignis", "fire bolt") casts that spell, with the same forgiving match as the voice. The page that is open is matched most easily.
- "Enchant my sword with ..." forges an enchantment for the weapon in your hand.

In a network game **T** is the chat and **Enter** stays the spell line. A chat line that starts with **/** ("/a ball of fire") goes to the spell line, not to the other players.

While the forge works (a few seconds), the Spell Creator page glows, your words are written on it, and runes of ink write themselves line by line, with a soft quill sound and small sparks. When the spell comes, the page binds with a flash and the book turns to it. If the forge fails, the ink fades and the page says why. You can move and fight the whole time.

## Spellbook

You hold the book in your left hand. Page 1 is the **Spell Creator**: hold **V** and say what your spell does. Claude forges it, gives it a short Latin name with an English meaning ("Radius Lucis", "Beam of Light"), and writes it on a new page.

Every other page is one spell. Turn the pages with the mouse wheel. When the book is open on a spell page, it listens: you do not hold a key, you say the spell's name and it is cast. Any spell in the book works, by its Latin name, its English meaning or the words that first made it. The open page is heard most easily, so turn to the spells you use most.

- The game sends the book's names to the speech-to-text as a hint, so Latin comes back as Latin. On test recordings, 44 of 44 names were cast, and normal talk ("watch out, he is behind you") cast nothing.
- Listening stops while an enemy says a spell name aloud, while you type, and while the pause menu is open.
- Do you not want an open microphone? In the pause menu, set **Spell pages** to **Hold V and say a spell's name**.
- The forge is told the names already in your book, so a new name does not sound like an old one.

Press **Tab** to open the full book:

- **Spells** tab: every spell Claude wrote, newest first. Put any spell into a slot, **Pin** it, get its **Share code**, or **Tear out page** (the game asks first).
- **Enchantments** tab: every enchantment. Apply one to the weapon in your hand (30 mana).

### Your spellbook

The native game saves your book on your computer in `user://spellbook.json` (Godot's user folder, for example `~/.local/share/godot/app_userdata/Spell Arena/` on Linux or `%APPDATA%\Godot\app_userdata\Spell Arena\` on Windows). It keeps the page order and your pins, and it loads when the game starts. The first time, the game takes over the spells your spell server remembers (`data/spellbook.json` of the server).

- Every page read from the file goes through the same rules as a forged spell, so an edited file cannot make a spell stronger than the forge would.
- The book holds 60 pages. When a new page comes into a full book, the oldest page that is not pinned leaves it (the game tells you which).
- Tests and screenshots (`--autotest`, `--mptest`, `--shot`, a `tools/*.gd` script ...) never read or write your book. `--book <path>` makes the game use another file.
- **Share code**: copies a short text (it starts with `SPELL1-`) that holds the spell. A friend pastes it in their book (**Add to my book**). The code is checked: a damaged, cut or too big code is refused, and the spell is cleaned like a forged one.

The browser version keeps its book on the server, in `data/spellbook.json` and `data/enchantments.json`.

## Trading spells

In a network game you can give a spell page to another player:

- Turn to the page, look at the other wizard (within 14 m) and press **O**. Or press **Esc** and use **Give page** (a list of pages and players).
- The other player sees the offer at the top of the screen and presses **Y** (accept) or **N** (decline). An accepted page is copied into their book. You see their answer. An offer waits 30 seconds.
- The host checks every offer: both players are in the match and near each other, at most one offer every 4 seconds per player, at most 3 offers waiting for one player, and the size. It cleans the spell with the same rules as any spell from another computer, and the receiving game cleans it again.
- **Torn pages** (PvP): when you defeat another wizard, you may tear a page out of their book: the last forged spell they cast. It comes as an offer you can keep (**Y**) or leave (**N**). The enemy wizards of the battle and the dungeons only cast built-in spells, so they drop no pages.

## How the AI works

1. The native game records your microphone while you hold the key and sends the sound to `POST /api/transcribe` (local Whisper). The browser version uses the browser's speech recognition.
2. Words that start with *enchant, imbue, infuse, bless, curse* or *empower* (or contain *enchant*) go to `POST /api/enchant`. All other words go to `POST /api/spell`.
3. The server runs `claude -p --model haiku --tools "" --system-prompt-file <prompt>` with your words on stdin. Tools are off; Claude only writes JSON.
4. `public/js/spell-schema.js` validates the JSON: it clamps every number, limits nesting, and re-prices strong spells (more power means more mana and a longer cooldown, and damage is scaled down above a power cap). Enchantments have their own caps: max 3 on-hit effects, max 2 on-swing effects, short freeze and stun, and a mana cost on each swing that has effects.
5. The result is saved in the book and sent to the game, which runs it (`game/scripts/spells.gd` in the native game, `public/js/spells.js` in the browser).

A spell is a list of effects. Effects can nest (`onHit`, `onExpire`, `fire`) and can use `delay`, `repeat` and `interval`:

| Effect | Does |
|---|---|
| `projectile` | count, spread, speed, size, gravity, homing, bounces, pierce, paths (wave, spiral, zigzag, boomerang), 8 shapes |
| `beam` | Channeled ray that follows your aim |
| `explosion` | Radius damage and knockback (negative knockback pulls) |
| `zone` | Lingering area: damage, heal, pull (also pulls enemy projectiles), lift |
| `chain` | Lightning that jumps between enemies |
| `rain` | Things fall from the sky over an area |
| `wall` | Line or ring of walls that block movement and projectiles |
| `summon` | Turrets that cast effects, orbiters that circle you and block projectiles, or creatures that fight for you (skeletons, wolves, wraiths, golems ...; they rise from a rune circle and leave when their time is up) |
| `heal`, `shield` (can reflect), `blink`, `buff` | Self effects |
| `barrier` | A dome, a bubble that follows a wizard, or a glowing ward line. Friends walk through; it stops enemy projectiles, beams and lightning, and can store the damage and burst when it ends |
| `support` | Heal, haste, mana, cleanse or revive yourself or your friends, or an aura ring that buffs friends inside it |
| `illusion` | A decoy that lures foes, mirror copies that repeat your spells weakly, invisibility until you attack, a phantom army that makes foes flee, or a fake wall that hides you |
| `morph` | Up to 3 body parts for a while: wings (hold jump to fly, costs mana), a scorpion tail (stings), claws (fast bleeding blows), horns (sprint and attack to charge), spider legs (climb walls), tentacles (attack grabs and pulls), extra arms (each spell is cast twice) |

Presets with one spell of each newer kind: *Tholus Sanctus* (dome), *Circulus Medicus* (healing aura), *Ossa Surgite* (skeletons), *Imago Fallax* (decoys and invisibility), *Alae Phoenicis* (wings and a tail). In the browser the newer kinds are simple stand-ins (a shield, a heal, a buff, turrets).

Status effects: burn, poison, freeze, slow, stun, levitate, blind, shrink, weaken.

An enchantment is `{ bonusDamage, onHit: [effects], onSwing: [effects], passive: { stat, amount } }`, with the same effect types.

To change how Claude designs spells or enchantments, edit `server/prompt.js`. To forget everything, delete the files in `data/`.

## Project layout

```
server.js                    HTTP server, claude -p runner, spellbook and enchantment cache
server/prompt.js             Spell Forge and Runesmith system prompts (schema + examples)
server/prompt_vfx.js         The look and sound part of the Spell Forge prompt (custom looks, its full example)
server/spell_sounds.js       Generated spell sounds (ElevenLabs) and the /api/sounds/ routes
server/fallback.js           Keyword spells when claude is not available
server/transcribe.js         Local speech-to-text (Whisper) for the native game
public/js/spell-schema.js    Shared validator and balancer
public/js/vfx-ext.js         Validator of the custom looks (particle layers, shapes, sound prompts)
public/js/vfx-surface.js     Parser and checker of surface formulas
scripts/export-presets.js    Writes the enemy spell presets to game/data/presets.json

game/project.godot           Native game (Godot 4.6, Forward+ renderer)
game/scripts/main.gd         Builds the world, then the game. Test options (see below)
game/scripts/game.gd         Game flow, input, waves, slots, spellbook, forge calls
game/scripts/player.gd       First-person controller, weapon arm, the book in your hand
game/scripts/spells.gd       Spell engine (runs the effect trees)
game/scripts/enemy.gd        Knight and wizard AI
game/scripts/rig.gd          Character animation (walk, swing, cast, death)
game/scripts/world.gd        Terrain mesh, sky, sun, fog, water
game/scripts/terrain_data.gd Heightmap, river, lake, roads, forests, place names
game/scripts/structures.gd   Castle, village, bridge, ruins, shrine, windmill, dock, farm
game/scripts/foliage.gd      Trees, bushes, ferns, rocks, grass (MultiMesh)
game/scripts/ui.gd           HUD, menus, lobby, spellbook screen, minimap and map
game/scripts/audio.gd        Sound mixer: CC0 samples in game/assets/sfx/ plus sounds made in code
game/scripts/spell_fx.gd     Spell visuals per element (projectiles, trails, explosions, runes, decals, sky)
game/scripts/spell_look.gd   Custom looks: palette, seed, merged look of an effect, warm-up of a new spell
game/scripts/vfx_layers.gd   Custom particle layers (GPU particles, one shader computes the motion)
game/scripts/spell_shader.gd Surface formulas: parser, checker, shader generation
game/scripts/spell_shapes.gd Composed projectile bodies (vfx.form)
game/scripts/spell_sounds.gd Downloads, caches and plays the generated spell sounds
game/scripts/spell_lights.gd Pool of real lights shared by all spells
game/scripts/mp.gd           Multiplayer (host, join, lobby, chat, sync, lag compensation)
game/scripts/spell_store.gd  The saved spellbook (user://spellbook.json) and spell share codes
game/scripts/spell_trade.gd  Spell pages between players, torn pages (PvP)
game/scripts/book_forge.gd   The forge wait shown in the hand-held book
game/scripts/tutorial.gd     The guided first lesson
game/scripts/spell_rules.gd  Copy of the spell rules of spell-schema.js, for the host when the server does not answer
game/scripts/voice.gd        Microphone push-to-talk
game/shaders/                Terrain, water, foliage wind, grass, banners
game/assets/                 Textures, HDR sky, 3D models, fonts (see game/assets/CREDITS.md)
game/tools/                  Asset scripts: download (Poly Haven), Blender model builders, screenshot test
```

### Tests for the native game

```bash
cd game
godot --headless --path . -- --autotest      # fights waves, casts every preset spell, swings every weapon
tools/shot.sh out.png --start practice       # renders one screenshot (Linux, needs xvfb-run)
# network test: start the host, then the client; each prints MPTEST lines, then PASS or FAIL, and quits
# (also with --host pvp or --host practice; co-op also checks spell trading, see scripts/trade_mptest.gd)
godot --headless --path . -- --host coop --mptest host
godot --headless --path . -- --join 127.0.0.1 --mptest client
# the same with lag: a proxy adds 60 ms each way, the client joins through it
python3 tools/udp_lag.py --listen 7778 --to 7777 --delay 60 --jitter 12
godot --headless --path . -- --join 127.0.0.1 --port 7778 --mptest client
# tutorial, typed spells, the forge wait, the saved book and share codes (fake forge, prints UX TEST DONE fails=0)
godot --headless --path . --fixed-fps 30 -s res://tools/ux_test.gd -- --start practice --quality 1 --book user://ux_test_book.json
# GDScript copy of the spell rules must match spell-schema.js (prints "mismatches 0")
bash tools/check_spell_rules.sh
# cast spells saved as JSON (e.g. from data/spellbook.json, one spell per file) at a practice dummy;
# add --out /abs/prefix --times 0.3,1.0 with xvfb-run (no --headless) to save side-view screenshots
godot --headless --path . --fixed-fps 30 -s tools/cast_files.gd -- --spells /dir/with/json --start practice
# a file may add {"test": {...}} (foes, held keys, attacks, camera; see the tool) and the tool then prints what the
# newer kinds did: projectiles blocked, HP healed, creatures summoned, foes chasing a decoy, flight height, tail stings
```

Spoken names (no microphone needed):

```
godot --headless --path . -s tools/match_test.gd      # name matching on misheard words (MATCH TEST DONE fails=0)
godot --headless --path . -s tools/vad_test.gd        # voice detection on made-up sound
godot --headless --path . --fixed-fps 30 -s res://tools/book_test.gd -- --start practice --quality 1   # pages, flips, casts
# real recordings: D/manifest.json lists 16 kHz s16 files with the text said and the spell wanted
godot --headless --path . -s tools/speech_test.gd -- --dir D --step vad
node game/tools/speech_heard.mjs D --hints              # from the repository folder
godot --headless --path . -s tools/speech_test.gd -- --dir D --step match
```

Server side: `npm test` (spell schema, custom looks, prompt size).

## Known limits

- Multiplayer was tested with up to 4 game processes on one computer, with a proxy that adds 120 ms of ping, jitter and 1% packet loss, not over a real internet connection. The host decides all hits. With lag compensation a hit you see is usually a hit, but when you are the target, a spell can still reach you a moment after you stepped away on your screen.
- The host checks the numbers, mana and cooldown of every spell, but not how a player moves. A changed game could still move too fast. Play with people you trust.
- In multiplayer, weapons on the ground are local to each player.
- The enemy AI does not do real path finding. A knight or wizard that cannot reach you for a few seconds steps out of a puff of smoke at a new place.
- The characters (knight, wizard) are made from rigid parts in Blender by script, with no skinned skeleton. They look correct at play distance but not in close-up.
- The native game was tested on a software GPU (no real graphics card). Speed on real hardware is not measured. If it is slow, lower the window size or edit the `quality` value in `game/scripts/main.gd` (2 = high, 1 = medium).
- Speech-to-text was tested with a synthetic voice. With a real voice in a noisy room, it can mishear words. You can see the words it heard on the screen, and you can type with **Enter**.
- Browser version: the vale has about 490k triangles. A normal desktop GPU is fine.
