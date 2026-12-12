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

If `claude` fails, the server uses a simple keyword spell or enchantment instead and the game shows a warning.

## Multiplayer

The native game has LAN and internet multiplayer for 2 or more players (ENet, UDP port **7777**).

1. Every player runs their own spell server (`npm start`) and their own Claude Code login. Each player forges their own spells. The game sends the finished spell to the other players, so they see and hear it the same way.
2. One player opens the menu, types a name and clicks **Host co-op**, **Host PvP** or **Host practice**.
3. The other players type the host's IP address and click **Join**.
4. Everybody waits in the lobby. It shows each player with ping (and team in PvP). Players tick **I am ready**. The host can change the mode, kick a player, and click **Start** when all are ready (or **Force start**). The pause menu of the host has **Back to lobby**.
5. A player who joins during a match comes straight into it.

| Mode | What it is |
|---|---|
| Co-op | All players defend the castle against the waves together. A dead player comes back after 4 seconds. |
| PvP | Every wizard is on their own team. Kills show as a score at the top. |
| Practice | Training dummies, no deaths. Use it to show your spells to friends. |

Chat: in the lobby press **Enter** to type. In a match press **T**, type, then **Enter** (Esc closes). Hold the **backtick** key (`` ` ``, under Esc) for the scoreboard: kills, deaths and ping of every player. Tab stays the spellbook.

Up to 8 players. Names must be different (the host adds a number). The host and all players must run the same game version. When the host leaves, the others go back to the menu with a message. A player who stops answering is dropped after a few seconds.

From the command line (after `--`): `--host coop|pvp|practice` (opens the lobby), `--join <IP>`, `--name <name>`, `--port <port>`, and `--start practice` to skip the menu.

For play over the internet, the host must forward UDP port 7777 on the router, or all players use a VPN such as Tailscale or ZeroTier.

How it works: the host owns the enemies, all damage, status effects, shields and deaths. Each player moves their own wizard. A spell goes over the network as its JSON and every game plays it, but only the host applies the damage.

- **Checked spells.** The host cleans every spell from another player with the same rules as a forged spell (it asks its own spell server, `POST /api/validate`, and has a built-in copy of the rules when the server does not answer). Numbers are clamped and strong spells cost more mana and have a longer cooldown. The host also checks the mana and cooldown of each player, so a changed game cannot cast faster or stronger.
- **Smooth movement.** Other wizards and enemies are drawn about 100 ms in the past, between two received positions. If packets come late, the game guesses ahead for a moment and then glides back, instead of jumping.
- **Lag compensation.** Your own spells show at once. When the host gets your spell, it plays it as you saw the world: projectiles fly ahead by half your ping (at most 150 ms), and instant hits (explosions at the aim point, chains, the first tick of a beam, weapon blows) are checked against where the targets were on your screen (at most 350 ms back).
- **Your weapon.** The others see the weapon in your hand and the glow of its enchantment.

## Spell looks and sounds

Each of the 13 elements (fire, ice, lightning, arcane, nature, shadow, holy, water, earth, wind, void, blood, chaos) has its own particles, light, trail, decal (scorch, frost, crater, moss, splat), and sound layers. Claude can also set:

- `style` on any effect: that part looks and sounds like another element (a fire meteor that bursts into rocks).
- `vfx.intensity` (0.5 to 2), `vfx.trail` (`ribbon`, `sparks`, `smoke`, `none`), `vfx.sky` (`darken`, `storm`, `blood`, `golden`: the light of the world changes for a moment), `vfx.sfx` (a signature sound: `roar`, `crackle`, `chime`, `boom`, `whisper`, `choir`, `thunder`, `shatter`, `splash`, `howl`).
- 13 projectile shapes: orb, shard, spear, ring, cube, star, disc, crescent, bird, meteor, blade, bolt, skull. The browser version shows the 5 new shapes as an orb.

The native game also has rune circles under casts, branching lightning bolts, shockwave distortion, screen flash and a short hit-stop on big impacts, shadow-casting spell lights, and lit volumetric mist over the river, lake and forests (quality 2 only). Big explosions are heard later when they are far away (speed of sound).

## Controls

| Input | Action |
|---|---|
| Hold **V** or **Mouse 4** | Push to talk: speak a spell or an enchantment |
| **Enter** | Type instead of speaking |
| **Right click** or **Q** | Cast the selected spell (it comes out of your book) |
| **Left click** (hold to repeat) | Attack with your weapon |
| **1–6** / mouse wheel | Select a spell slot |
| **E** | Take a weapon |
| **WASD**, **Space**, **Shift** | Move, jump, sprint |
| **Tab** or **B** | Open the spellbook |
| **M** | Map of the vale |
| **Esc** | Pause |
| **T** | Chat (network game) |
| Hold **backtick** (`` ` ``) | Scoreboard (network game) |

**Battle** sends waves of knights and wizards at the castle, with an Archmage every 5 waves. **Practice** starts you in the castle yard with training dummies, and you cannot die.

## Spellbook

You hold the book in your left hand. When Claude forges a spell, the page turns and the new spell is drawn on it. Press **Tab** to open the full book:

- **Spells** tab: every spell Claude wrote, newest first. Put any spell into a slot. In the browser version you can also tear out the page.
- **Enchantments** tab: every enchantment. Apply one to the weapon in your hand (30 mana).

The book is saved on the server in `data/spellbook.json` and `data/enchantments.json`, so it stays after a restart.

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
| `summon` | Turrets that cast effects, or orbiters that circle you and block projectiles |
| `heal`, `shield` (can reflect), `blink`, `buff` | Self effects |

Status effects: burn, poison, freeze, slow, stun, levitate, blind, shrink, weaken.

An enchantment is `{ bonusDamage, onHit: [effects], onSwing: [effects], passive: { stat, amount } }`, with the same effect types.

To change how Claude designs spells or enchantments, edit `server/prompt.js`. To forget everything, delete the files in `data/`.

## Project layout

```
server.js                    HTTP server, claude -p runner, spellbook and enchantment cache
server/prompt.js             Spell Forge and Runesmith system prompts (schema + examples)
server/fallback.js           Keyword spells when claude is not available
server/transcribe.js         Local speech-to-text (Whisper) for the native game
public/js/spell-schema.js    Shared validator and balancer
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
game/scripts/mp.gd           Multiplayer (host, join, lobby, chat, sync, lag compensation)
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
# (also with --host pvp or --host practice)
godot --headless --path . -- --host coop --mptest host
godot --headless --path . -- --join 127.0.0.1 --mptest client
# the same with lag: a proxy adds 60 ms each way, the client joins through it
python3 tools/udp_lag.py --listen 7778 --to 7777 --delay 60 --jitter 12
godot --headless --path . -- --join 127.0.0.1 --port 7778 --mptest client
```

## Known limits

- Multiplayer was tested with up to 4 game processes on one computer, with a proxy that adds 120 ms of ping, jitter and 1% packet loss, not over a real internet connection. The host decides all hits. With lag compensation a hit you see is usually a hit, but when you are the target, a spell can still reach you a moment after you stepped away on your screen.
- The host checks the numbers, mana and cooldown of every spell, but not how a player moves. A changed game could still move too fast. Play with people you trust.
- In multiplayer, weapons on the ground are local to each player.
- The enemy AI does not do real path finding. A knight or wizard that cannot reach you for a few seconds steps out of a puff of smoke at a new place.
- The characters (knight, wizard) are made from rigid parts in Blender by script, with no skinned skeleton. They look correct at play distance but not in close-up.
- The native game was tested on a software GPU (no real graphics card). Speed on real hardware is not measured. If it is slow, lower the window size or edit the `quality` value in `game/scripts/main.gd` (2 = high, 1 = medium).
- Speech-to-text was tested with a synthetic voice. With a real voice in a noisy room, it can mishear words. You can see the words it heard on the screen, and you can type with **Enter**.
- Browser version: the vale has about 490k triangles. A normal desktop GPU is fine.
