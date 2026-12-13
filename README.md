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
| Castle Greywatch | Walls, towers, gatehouse, keep, wall walk, training yard. The armory has a **longsword** and a **maul**. Blue banners. |
| Castle Emberhold | The second castle, across the river in the south, with red banners. Same walls and keep, its gate faces west. Capture the flag is played between the two castles. |
| Millbrook | Village with timber houses, market and a blacksmith. The forge has a **war axe**. |
| River and bridge | Stone bridge and a ford with stepping stones. Deep water slows you. |
| Old Watchtower | Ruins on a hill. A **longbow** lies on a pedestal. |
| Whispering Woods | Standing stones with glowing runes. A **spear** is in the circle. |
| Mirror Lake | Dock and rowboat. A **dagger** is at the end of the dock. |
| Forests, farm, windmill, camp | Southfold Forest, Thornwood, fields, a turning windmill, a campfire |

Weapons stand in pillars of light and show on the map. Press **E** to take one. Your old weapon stays on the ground.

## Install

Download the zip for your computer from the release page, unzip it and run the game. There is nothing else to install to play.

| Computer | Zip | Start |
|---|---|---|
| Windows 10/11 (64-bit) | `SpellArena-<version>-windows.zip` | `SpellArena.exe` |
| Linux (x86_64) | `SpellArena-<version>-linux.zip` | `./SpellArena.x86_64` |
| macOS 11 or newer | `SpellArena-<version>-macos.zip` | `Spell Arena.app` |

- **To join a friend's game** you need nothing else. Your friend's computer forges your spells and turns your voice into text.
- **To host a game** (or to play alone with spells forged by Claude), the computer needs [Claude Code](https://claude.com/claude-code) installed and logged in. Open **Setup** in the menu and click **Check hosting**: it starts the spell server that comes with the game and asks Claude for one tiny answer. If it says Claude Code is not installed or did not answer, install it, run `claude` once in a terminal to log in, and click **Check hosting** again.
- Without Claude Code you can still play and even host: spells are then simple keyword spells, and the game says so.
- **Setup** opens by itself the first time. It also has your name, a microphone level bar and **Test my voice**.
- The first time a computer hosts, it downloads the speech model (about 75 MB, Whisper base.en from huggingface.co). Setup and the host box show the progress. After that speech-to-text runs on the host's CPU with no network.
- **Windows:** when the firewall asks, allow Spell Arena on **private networks** (UDP ports 7777 for the game and 7778 to find games on the network). Without that, friends cannot see or join your game.
- **macOS:** the app is not signed. The first time, open it, then go to **System Settings > Privacy & Security** and click **Open Anyway**. Or run `xattr -dr com.apple.quarantine "Spell Arena.app"` in Terminal. The game is an Intel (x86_64) build; Apple silicon Macs run it with Rosetta 2 (macOS offers to install it). The zip has a Node.js for Apple silicon Macs. To host on an Intel Mac, install Node.js 18 or newer from nodejs.org (speech-to-text is not available there).

What is in the zip: the game, `README.txt`, `CREDITS.md`, and a `server/` folder (inside the app on macOS) with the spell server (`server/app`) and a portable Node.js (`server/node`). The game starts and stops this server by itself.

### Build the zips

```bash
game/tools/build_release.sh            # linux windows macos, or name one of them
```

It needs Godot 4.6.1 with its export templates (set `GODOT` to the binary if `godot` is not on your PATH), npm, curl, xz, zip and unzip. It exports the presets in `game/export_presets.cfg`, installs the server's npm packages for each platform (only the CPU speech runtime of that platform), adds a Node.js 22 checked against nodejs.org's checksums, and writes `build/SpellArena-<version>-<platform>.zip` (the `build/` folder is not in git). The Whisper model is not in the zip; the host downloads it once.

## Run from source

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

To make the release zips (game plus spell server), see [Build the zips](#build-the-zips).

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
| `DATA_DIR` | `data/` | Folder for spellbooks and the forge cache |
| `MODEL_CACHE_DIR` | transformers.js default | Folder for the speech model |
| `FORGE_PER_MIN_PLAYER`, `FORGE_BURST`, `FORGE_PER_DAY_PLAYER` | `0` (no limit), `4`, `0` (no limit) | Optional forge limits per player. The forge has no limit unless you set one (see [Hosting](#hosting-and-the-spell-server)) |
| `NO_STT` | | Set to `1` to not load speech-to-text at start |
| `ELEVENLABS_API_KEY` | | Optional. With a key, every forged spell gets its own generated cast, flight and impact sounds (ElevenLabs sound effects, about 3 short generations per new spell). Without it the built-in element sounds play. |
| `SPELL_SOUNDS` | | Set to `0` to turn generated spell sounds off even with a key |

Behind an HTTPS proxy, Node's `fetch` needs `NODE_USE_ENV_PROXY=1` to reach the sound service.

If `claude` fails, the server uses a simple keyword spell or enchantment instead and the game shows a warning.

## Multiplayer

The native game has multiplayer on your local network for 2 to 12 players (8 by default) (ENet, UDP port **7777**; games are found on UDP port **7778**).

1. One player clicks **Host game** in the menu and picks a name, the mode, the most players and an optional password. That computer is the host: it starts its spell server and forges the spells of every player (see [Hosting](#hosting-and-the-spell-server)).
2. The other players click **Join game**. Games on the network show in a list; click **Join**. Or type the host's IP address (the host box in the lobby shows it) and click **Join**.
3. Players who do not host need no Claude Code and no server. They speak or type their spells as usual; the host forges them and turns their voice into text.
4. Everybody waits in the lobby. It shows each player with ping (and team in PvP). Players tick **I am ready**. In capture the flag the lobby shows each player's team (Blue or Red). The host can change the mode and the **Time** (day, dusk, night, or a day and night cycle), kick a player, and click **Start** when all are ready (or **Force start**). The pause menu of the host has **Back to lobby**. Everybody sees the host's sky: it is sent when you join and every 10 seconds.
5. A player who joins during a match comes straight into it.

| Mode | What it is |
|---|---|
| Co-op | All players defend the castle against the waves together. A dead player comes back after 4 seconds. |
| PvP | Every wizard is on their own team. Kills show as a score at the top. |
| Practice | Training dummies, no deaths. Use it to show your spells to friends. |
| Capture the flag | Two teams, Blue in Castle Greywatch and Red in Castle Emberhold, 1v1 up to 4v4 (the host keeps the teams even). See [Capture the flag](#capture-the-flag). |

Chat: in the lobby press **Enter** to type. In a match press **T**, type, then **Enter** (Esc closes). Hold the **backtick** key (`` ` ``, under Esc) for the scoreboard: kills, deaths and ping of every player. Tab stays the spellbook.

Up to 8 players by default; the host can allow 2 to 12. Names must be different (the host adds a number). The host and all players must run the same game version. When the host leaves, the others go back to the menu with a message. A player who stops answering is dropped after a few seconds.

From the command line (after `--`): `--host coop|pvp|practice|dungeon|ctf` (opens the lobby), `--join <IP>`, `--name <name>`, `--port <port>`, `--password <word>`, `--no_server` (host without starting a spell server), `--start practice` to skip the menu, `--time day|dusk|night|dawn|<hour 0-24>` to set the time of day, and `--cycle <minutes>` for a day and night cycle (one day takes that many real minutes).

The game is made for one local network. Joining by IP also works through a VPN that puts the computers on one network (for example Tailscale or ZeroTier); the game list only shows games on the same network.

How it works: the host owns the enemies, all damage, status effects, shields and deaths. Each player moves their own wizard. A spell goes over the network as its JSON and every game plays it, but only the host applies the damage.

- **Checked spells.** The host cleans every spell from another player with the same rules as a forged spell (it asks its own spell server, `POST /api/validate`, and has a built-in copy of the rules when the server does not answer). Numbers are clamped and strong spells cost more mana and have a longer cooldown. The host also checks the mana and cooldown of each player, so a changed game cannot cast faster or stronger.
- **Smooth movement.** Other wizards and enemies are drawn about 100 ms in the past, between two received positions. If packets come late, the game guesses ahead for a moment and then glides back, instead of jumping.
- **Lag compensation.** Your own spells show at once. When the host gets your spell, it plays it as you saw the world: projectiles fly ahead by half your ping (at most 150 ms), and instant hits (explosions at the aim point, chains, the first tick of a beam, weapon blows) are checked against where the targets were on your screen (at most 350 ms back).
- **Your weapon.** The others see the weapon in your hand and the glow of its enchantment.
- **Custom looks and sounds.** A spell's particle layers, surface formulas and shape travel inside its JSON (checked and size-limited like everything else). Its generated sound files are sent once per spell (at most 150 KB, checked as mp3, rate limited).

## Hosting and the spell server

The host's computer is the server for its game. When you click **Host game**, the game starts its spell server (`server.js` with the Node.js from the zip, or `node` from your PATH when you run from source) as a child process on `127.0.0.1:5173`. It stops the server when you stop hosting (a few seconds after you leave the lobby) and when the game quits. If a spell server already answers on that port (for example `npm start`), the game uses it and leaves it running. The host box in the lobby shows the host's network addresses, the port, the state of the spell server, and a **Retry** button.

- **Forging.** Only the host needs Claude Code. Every spell and enchantment is forged with `claude -p` on the host (the model is set with `SPELL_MODEL`, see the options table). Players who join send their words to the host over the game connection; the host forges them and sends back the spell, which the guest checks with the same rules. If `claude` is missing or fails, the server makes a simple keyword spell and the game says so.
- **Speech.** A guest's recorded voice goes to the host over the game connection (at most 15 s per spell), and the host's Whisper turns it into text.
- **Limits per player.** The forge has no limit: every player can forge as many spells as they want. Each forge uses the host's Claude Code account, so many forges use the host's Claude usage faster. A host can set optional limits with `FORGE_PER_MIN_PLAYER`, `FORGE_BURST` and `FORGE_PER_DAY_PLAYER`. The host transcribes at most 40 recordings per minute for each guest, and the server caps the size of every request (spell text, audio 30 s, JSON bodies).
- **Spellbooks.** Each player has their own spellbook on the host (`data/players/<id>.json` in the server's data folder; the id is a random number the game makes once). The host's own spells are in the normal spellbook. In the zip builds the data folder is the game's user folder (`server_data`), with the speech model (`speech_model`) and the server log (`spell_server.log`) next to it.
- **Password.** With a password, a player who gives a wrong one cannot join. The host can kick players from the lobby.
- **Firewall.** The host must accept UDP 7777 (game) and UDP 7778 (game list). If friends cannot see the game in the list, they can still try joining by IP.

User folder of the game: `%APPDATA%\Godot\app_userdata\Spell Arena` on Windows, `~/.local/share/godot/app_userdata/Spell Arena` on Linux, `~/Library/Application Support/Godot/app_userdata/Spell Arena` on macOS.

### Dedicated server (optional)

A spare computer can run matches with no player of its own:

```bash
godot --headless --path game -- --dedicated --host coop --port 7777 --quality 1 [--password secret]
# or with the exported game:  ./SpellArena.x86_64 --headless -- --dedicated --host coop
```

It starts its spell server and answers on the game list like any host. The match starts when all players are ready, and the server goes back to the lobby when the last player leaves. That computer needs Claude Code logged in.

### Voice chat

Network games have proximity voice chat: you hear each wizard from where they stand. A voice is at full volume up to 3 m, then quieter (5 m -3 dB, 10 m -7 dB, 20 m -12 dB, 30 m -17 dB) and silent from 40 m. It is panned left or right by direction, and muffled and a little quieter behind a wall or a hill. Players in a dungeon are far below the vale, so the vale does not hear them. In the lobby everybody hears everybody (no positions yet). A small speaker sign shows above a wizard who speaks, and the line above your spell bar shows your microphone (live, muted, off) and who speaks.

| Mode (pause menu or lobby) | What it does |
|---|---|
| Open mic (default) | Sends when you speak (it learns your room's noise, keeps 400 ms after you stop, so words are not cut) |
| Push to talk | Hold **C** to talk |
| Off | Sends and hears nothing |

Holding **V** (the spell key) also sends your voice in every mode except Off, so the others hear your incantations. **K** mutes your microphone. The pause menu has the voice volume, a mute box for each player, and **I use headphones**.

Use headphones. Without them the other players' voices come out of your speakers and back into your microphone. The game guards against it (while it plays other voices, your microphone needs a clearly louder voice to open, and a spoken spell name that starts while they speak must be clearly louder than them), so their words do not cast your spells and do not loop back. But it is a guess of how loud your speakers are, not an echo canceller: loud speakers next to the microphone can still send some of their voices back, and while a friend talks you may need to speak a little louder to cast by voice. Tick **I use headphones** to turn the guard off.

The voice is 16 kHz, 4-bit ADPCM (about 70 kbit/s for each player while they speak; Godot has no Opus), sent through the host on its own channel, so it never slows the game messages. The host checks who sent it, its size and rate, and sends it only to players within about 48 m. Lost packets are faded over, not clicked.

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

## Elements and the world

Spells change the world, and elements combine, so a clever spell can beat a plain damage spell. The rules work from the element and the shape (projectile, explosion, zone, beam, chain, rain, wall) that every forged spell has; a part's `style` counts as its element.

- **Fire burns plants.** Fire that lands near grass, bushes or trees sets them alight. Flames spread slowly to the neighbours (one fire burns at most about 20 things; at most 36 burn at once), hurt and set burning whoever stands in them, and leave charred trunks and scorched ground. Fire on ice melts it at once.
- **Water and ice put fires out** (steam), and so does rain of any element but fire. Water and rain make actors **wet** for 8 s (drips and a sheen); swimming does too.
- **Ice freezes water.** Ice that hits the river or the lake freezes a disc of walkable ice. Swimmers caught in it are lifted onto it, frozen. After about 20 s it cracks, then breaks, and whoever stands on it falls in.
- **Lightning in water.** Lightning that hits water shocks everyone in the water nearby; lightning on a wet target jumps to the wet ones around it. Your own side is spared.
- **Earth raises rock.** Earth blasts and zones (and big earth missiles) raise a rock column with a lower block beside it, like a step, so you can climb it. It throws up whoever stands where it rises and crumbles after 15 s. An earth wall gets two rock steps on your side. Walkers path around them. Only wizards raise rock: the earth attacks of enemies and monsters do not.
- **Wind** fans fires downwind (they jump to the plants there), blows fog zones away (shadow, void, blood, nature) and turns enemy missiles aside.

Combos (a short word pops up so you learn them):

| State of the target | Hit by | Result |
| --- | --- | --- |
| wet | lightning | **Conducted!** +50% and it jumps to the wet and the swimmers near |
| wet | ice | **Frozen!** frozen for 1.5 s |
| wet | fire | **Steam!** half damage, dried |
| frozen | earth or a physical blow (weapons, arrows) | **Shatter!** +50% +8 damage, the ice breaks |
| burning | water or ice | **Doused!** the fire goes out |
| burning | wind | **Fanned!** the flames jump to those near |
| poisoned | fire | **Ignite!** a small burst of fire around the target |

In multiplayer the host decides every reaction and sends the changes (what burns, the ice, the rocks, wet actors, the word pops) to the others, and the whole state to a player who joins during a match. A new match puts the world back. Dungeons have no plants and no open water: there the combos and the rocks work, the burning and the ice do not.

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
| Hold **C** / **K** | Voice chat: push to talk / mute your microphone (network game) |

Every key can be changed in **Settings > Controls** (the HUD hints follow your keys).

**Gamepad**: left stick moves, right stick looks, **RT** casts the open page, **LT** swings the weapon, **LB / RB** turn pages, **Y** opens the book, hold **B** to speak a spell, **A** jumps, **X** takes a weapon, **Back** opens the map, **Start** the menu, **L3** sprints, **R3** offers the open page, the D-pad drinks flasks (up, down) and answers an offer (right yes, left no). In menus the D-pad or left stick moves, **A** picks, **B** goes back, **LB / RB** change the settings tab. The HUD shows gamepad hints when you used the gamepad last.

## Settings

**Settings** is in the main menu and the pause menu. Everything is saved in `user://settings.cfg` and applied at once.

- **Graphics**: presets Low, Medium and High (changing one option makes it Custom); window, fullscreen or borderless window; VSync; max FPS; an FPS counter; render scale with bilinear, FSR 1 or FSR 2 upscaling; anti-aliasing (FXAA, TAA, MSAA); shadows; SSAO, SSIL, SSR, glow, volumetric fog; foliage and grass; view distance; the number of spell lights. High is the game's full look. A `--quality` on the command line wins over the saved graphics.
- **Controls**: mouse sensitivity, invert Y, field of view (60 to 110), gamepad look speed, dead zones and invert Y, and every key (two keys and one gamepad input per action; a red line shows a key used twice; "Reset keys to defaults").
- **Audio**: master and music volume, the narrator's volume (0 turns him off), enemies speaking their spells, how spell pages listen.
- **The narrator**: an old wizard talks you through the tutorial and has a dry word at some moments (your first deaths, a huge spell, asking for a thousand of something, the crypts, capture the flag, the Archivist). One line at a time, never chatty, with subtitles. The lines are recorded files in `game/assets/voice/narrator/` (text in `lines.json`, recorded again with `game/tools/make_narrator.py`).
- **Accessibility**: subtitles (on by default: the words other wizards speak to make or cast a spell, with their name; voice chat is not written out) and text size (small, normal, large).
- **Report a bug** (also in the pause menu) saves a folder `bug_reports/<date-time>` in the game's user folder with the game's log, your settings (without your name or ids), the game version, OS and graphics chip, the last 200 messages and your own note, and opens it. Nothing is sent anywhere.

**Battle** sends waves of knights and wizards at the castle, with an Archmage every 5 waves. **Practice** starts you in the castle yard with training dummies, and you cannot die. **Capture the flag vs a bot** (next to Practice Yard in the main menu) is a 1v1 against an enemy wizard.

## Capture the flag

Each castle has a flag on a stone stand in its courtyard: blue in Castle Greywatch (north), red in Castle Emberhold (south, across the bridge). You start, and come back 4 seconds after you fall, in your own castle yard.

- **Take** the enemy flag: walk into it. You carry it on your back and everybody sees it (a glow trail follows you).
- A carrier walks **10% slower** and **cannot blink**: a blink spell fizzles with a message (no mana is spent).
- **Capture**: bring the enemy flag to your own stand. It only counts while your own flag is home on its stand.
- When a carrier falls, the flag drops where they fell (never under the ground; a flag that falls in deep water floats to the nearest bank). Walk into your own dropped flag to send it home. An enemy who walks into it carries it on. A dropped flag goes home by itself after 30 seconds (a countdown shows over it).
- **3 captures win.** After 15 minutes the team with more captures wins; if it is even, sudden death: the next capture wins.
- The top of the screen shows the score, the clock and both flags (home, carried by whom, dropped with the seconds left). Big messages and sounds tell you when a flag is taken, dropped, returned or captured. Markers at the screen edge and on the minimap and map show where the flags are.

Offline, **Capture the flag vs a bot** in the main menu: you are Blue, an enemy wizard is Red. It goes for your flag, carries it home, chases you when you have its flag, runs to its dropped flag and defends its stand, casting its spells at you on the way. It has no blink spells. Over the network, host a game and pick **Capture the flag** as the mode (1v1 up to 4v4). The host decides every touch with its own copy of the players' positions; a late joiner gets the score, the clock and the flags at once.

## The Archivist (a boss who reads your spellbook)

In the dungeons the Archivist can wait at the end instead of the usual boss (in the Sunken Ruins on even levels and in the Crypt every third level). He is an undead librarian-archmage, about 4.4 m tall, floating over the floor with a grimoire on chains at his side and a halo of pages around him.

- **He reads your spellbook.** The game notes every spell each player casts during the dungeon run. When the fight starts, and again at 66% and 33% of his health, he reads the spells you cast most (a glowing thread runs from his book to your hand) and Claude forges a **counter spell** for them (`POST /api/counter`). He writes its name in his book, a large page with *"in answer to <your spell>"* rises beside his head, and he casts it. The feed says: *The Archivist answers <your spell> with <his spell>*.
- **Fair counters.** He is never immune: his resistance to an element he studied is at most 40%. Counter spells cannot summon, morph, make illusions, blink or revive. When the forge cannot answer, he writes an offline counter (the feed line says "(offline)"). He reads at most 3 times in a fight. Change your spells and his answers stop fitting.
- **His attacks**: a book slam (an orange rune ring on the floor before it lands: jump or step out), a page storm (volleys of flying pages), a chain that grabs a wizard, pulls them in and throws them, and bolts from his book. At each phase he staggers and the room's traps wake.
- In multiplayer the host decides everything; the others see his reading, his page, his casts and his death.

To meet him at once: `-- --start practice --boss archivist` (18 m ahead of you), or `-- --boss archivist` with a dungeon.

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
| `summon` | Turrets that cast effects, orbiters that circle you and block projectiles, or creatures that fight for you (skeletons, wolves, wraiths, golems, wisp spirits that shoot bolts ...; they rise from a rune circle and leave when their time is up). Creatures take the spell's element (its `style`, else the spell element): fire wolves glow with embers and set foes burning, ice ones have a frost rim and slow, lightning ones crackle and stun, shadow ones smoke, holy ones wear a halo, poison ones drip. Their blows count as that element, so world combos work (fire on a poisoned foe bursts, lightning on a wet one conducts). They keep a thin team ring |
| `heal`, `shield`, `blink`, `buff` | Self effects. A reflecting shield (`reflect: true`) sends projectiles back, cuts a beam at you and sends the rest back at its caster for as long as it lasts (paid from the shield), and makes a chain jump back to its caster; explosions, zones, rain and melee blows are only absorbed |
| `grab` | Telekinesis on what you look at (aim assist, never through walls): `mode` pull (brings a foe to your feet), hold (lifts it in front of you for `duration`) or throw (lifts, then flings it with `force`; a body only takes damage when it slams into the ground or a wall, at most 18). `target` auto, actor or item; `range` 4 to 30; `strength` decides how far heavy bodies move (bosses barely move). Friends are only taken by `target: actor` with `mode: pull`. A weapon on the ground flies to your hand (like pressing E); other items (group `grabbable`, see `game/scripts/grab.gd`) follow their own rule, for example a dragged flag. The host decides who is taken |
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
server.js                    HTTP server: routes, size limits, speech queue (started by the hosting game)
server/forge.js              The forge: claude -p with one repair try, keyword spell when it fails, self-test
server/forge_cli.js          Runs claude -p (model, timeout, parallel limit)
server/books.js              Spellbooks: the host's, one per guest, and the shared forge cache
server/guard.js              Rate limits per IP and per player, daily count per player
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
game/scripts/world_react.gd  Spells change the world: fire, ice, rock, wet and the combos (world_fire.gd, world_terrain.gd)
game/scripts/enemy.gd        Knight and wizard AI
game/scripts/rig.gd          Character animation (walk, swing, cast, death)
game/scripts/world.gd        Terrain mesh, sky, sun, fog, water
game/scripts/terrain_data.gd Heightmap, river, lake, roads, forests, place names
game/scripts/structures.gd   Castles, village, bridge, ruins, shrine, windmill, dock, farm, flag stands
game/scripts/ctf.gd          Capture the flag: rules (host), teams, spawns, state sync, safe flag drops
game/scripts/ctf_flag.gd     A flag: pole, waving cloth, light, beam; home, carried, dropped
game/scripts/ctf_bot.gd      The enemy wizard of capture the flag vs a bot
game/scripts/ctf_hud.gd      Capture the flag HUD: score, clock, flag lines, big messages, markers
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
game/scripts/mp.gd           Multiplayer (host, join, lobby, chat, sync, lag compensation, forging for guests)
game/scripts/net.gd          Calls to the spell server; a guest's calls go through the host
game/scripts/offline_forge.gd Keyword spells in the game when no server answers
game/scripts/lan.gd          Finding games on the network (UDP 7778)
game/scripts/local_server.gd Starts and stops the spell server for a host
game/scripts/play_menu.gd    Host game, Join game, the host box in the lobby
game/scripts/setup_screen.gd First-run setup: name, microphone, voice test, hosting check
game/scripts/dedicated.gd    Dedicated server mode (--dedicated)
game/export_presets.cfg      Linux, Windows and macOS exports (used by game/tools/build_release.sh)
game/scripts/spell_store.gd  The saved spellbook (user://spellbook.json) and spell share codes
game/scripts/spell_trade.gd  Spell pages between players, torn pages (PvP)
game/scripts/book_forge.gd   The forge wait shown in the hand-held book
game/scripts/tutorial.gd     The guided first lesson
game/scripts/spell_rules.gd  Copy of the spell rules of spell-schema.js, for the host when the server does not answer
game/scripts/grab.gd         The grab effect (telekinesis): targets, pull/hold/throw, items in group "grabbable", tether
game/scripts/element_ally.gd Summoned creatures in their spell's element: look, light, particles, element blows
game/scripts/voice.gd        Microphone push-to-talk (and the one reader of the microphone)
game/scripts/voice_chat.gd   Proximity voice chat (sending, host relay, 3D voices, echo guard)
game/scripts/voice_codec.gd  Voice chat codec (16 kHz IMA ADPCM, resampler, test voice)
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
# (both sides also talk through a made-up microphone with 10% packet loss and check the voice chat;
# a third process "-- --join 127.0.0.1 --mptest vlisten" checks that the host relays one guest to another)
# voice chat codec, resampler, hearing curve and jitter buffer (add -- --wav speech.wav for a real voice)
godot --headless --path . -s tools/voicechat_test.gd
# the same with lag: a proxy adds 60 ms each way, the client joins through it
python3 tools/udp_lag.py --listen 7778 --to 7777 --delay 60 --jitter 12
godot --headless --path . -- --join 127.0.0.1 --port 7778 --mptest client
# tutorial, typed spells, the forge wait, the saved book and share codes (fake forge, prints UX TEST DONE fails=0)
godot --headless --path . --fixed-fps 30 -s res://tools/ux_test.gd -- --start practice --quality 1 --book user://ux_test_book.json
# settings: presets, camera, key rebinding, fake gamepad, subtitles, text size, bug report, broken files (SETTINGS TEST DONE fails=0)
godot --headless --path . --fixed-fps 30 -s res://tools/settings_test.gd -- --start practice --quality 1 --settings user://settings_test.cfg
# the narrator: lines and recordings, tutorial steps, gaps and repeats, volume (NARRATOR TEST DONE fails=0)
godot --headless --path . --fixed-fps 30 -s res://tools/narrator_test.gd -- --start practice --quality 1 --narrator
godot --headless --path . --fixed-fps 30 -s res://tools/anim_test.gd -- --start practice --quality 1   # first-person arms, grips, gestures; foot IK, foot slide, knockdowns
godot --headless --path . --fixed-fps 30 -s res://tools/boss_test.gd -- --start practice --quality 1   # the Archivist: every attack, 3 counters, phases, death
godot --headless --path . -s res://tools/boss_mptest.gd -- --host coop --port 7944 --bmp host --no_server
godot --headless --path . -s res://tools/boss_mptest.gd -- --join 127.0.0.1 --port 7944 --bmp client --no_server
godot --headless --fixed-fps 60 --path . -s tools/dungeon_test.gd -- --seed 3 --boss archivist
# subtitles over the network (host first; each prints WORDS host/client PASS)
godot --headless --path . -s res://tools/words_mptest.gd -- --host coop --port 7899 --name Hosta --wrole host
godot --headless --path . -s res://tools/words_mptest.gd -- --join 127.0.0.1 --port 7899 --name Guesto --wrole client
# GDScript copy of the spell rules must match spell-schema.js (prints "mismatches 0")
bash tools/check_spell_rules.sh
# world reactions (fire, ice, lightning in water, earth, wind, combos, ms per frame): "WORLD TEST DONE pass=N fail=0"
godot --headless --path . --fixed-fps 30 -s res://tools/world_test.gd -- --start practice --quality 1
# grab (pull, hold, throw, weapons, walls, bosses, friends, drag-only items), element summons, reflected beams and chains
# ("SPELLS3 TEST DONE pass=N fail=0"); --s3net host / client (host first, no --fixed-fps) checks grabs across the network
godot --headless --path . --fixed-fps 30 -s res://tools/spells3_test.gd -- --start practice --quality 1
godot --headless --path . -s res://tools/spells3_test.gd -- --host coop --port 7933 --s3net host --quality 1
godot --headless --path . -s res://tools/spells3_test.gd -- --join 127.0.0.1 --port 7933 --s3net client --quality 1
# the same over the network: the client joins a running match and must see the same world (no --fixed-fps)
godot --headless --path . -s res://tools/world_test.gd -- --host coop --port 7866 --wnet host --quality 1
godot --headless --path . -s res://tools/world_test.gd -- --join 127.0.0.1 --port 7866 --wnet client --quality 1
# capture the flag, single player with the bot: fair paths between the castles, spawns, take, carry (10% slower),
# blink fizzles, capture rules, drop on death, return by touch, auto return, win at 3, the clock, safe drops,
# the bot scores when you stand still and a scripted player beats it ("CTF TEST DONE pass=N fail=0", --only part,...)
godot --headless --path . --fixed-fps 30 -s res://tools/ctf_test.gd -- --start ctf --quality 1
# capture the flag over the network: host, guest, then a late joiner some 40 s later (each prints CTFNET <role> PASS)
godot --headless --path . -s res://tools/ctf_mptest.gd -- --host ctf --port 7922 --name Hosta --crole host --quality 1
godot --headless --path . -s res://tools/ctf_mptest.gd -- --join 127.0.0.1 --port 7922 --name Guesto --crole client --quality 1
godot --headless --path . -s res://tools/ctf_mptest.gd -- --join 127.0.0.1 --port 7922 --name Latey --crole late --quality 1
# draw calls, lights, colliders of the castles and the frame time (ms) of a scene
godot --headless --path . -s res://tools/ctf_perf.gd -- --start practice --quality 1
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

Hosting and LAN play (two game processes; the host starts the spell server, the guest finds the host by LAN discovery, speaks a recorded 16 kHz s16 file through it, forges a spell through the host's `claude -p`, and plays):

```bash
godot --headless --path . -- --host coop --port 7856 --quality 1 --dtest lanhost --name Hostess
godot --headless --path . -- --quality 1 --dtest lanclient --name Guest --pcm /abs/words.pcm
# a dungeon party with a listen host: --host dungeon on the host, and on the guest
godot --headless --path . -- --quality 1 --dtest dclient --join 127.0.0.1 --port 7856
# dedicated server tests: --dedicated --host coop --dtest server, then --join ... --dtest client
```

The same commands work with the exported game (`./SpellArena.x86_64 --headless -- ...`).

Server side: `npm test` (spell schema, custom looks, prompt size, `claude -p` forge with a fake `claude`, server limits and per-player spellbooks).

## Known limits

- Hosting, LAN discovery and the release zips were tested on Linux only, with all game processes on one computer. The Windows and macOS zips are built but not run. A real network with a firewall between two computers was not tested.
- Multiplayer was tested with up to 4 game processes on one computer, with a proxy that adds 120 ms of ping, jitter and 1% packet loss, not over a real internet connection. The host decides all hits. With lag compensation a hit you see is usually a hit, but when you are the target, a spell can still reach you a moment after you stepped away on your screen.
- The host checks the numbers, mana and cooldown of every spell, but not how a player moves. A changed game could still move too fast. Play with people you trust.
- In multiplayer, weapons on the ground are local to each player (so a grab only brings a weapon to its own caster, on that computer).
- The enemy AI does not do real path finding. A knight or wizard that cannot reach you for a few seconds steps out of a puff of smoke at a new place.
- The characters (knight, wizard) are made from rigid parts in Blender by script, with no skinned skeleton. They look correct at play distance but not in close-up.
- The native game was tested on a software GPU (no real graphics card). Speed on real hardware is not measured. If it is slow, lower the window size or edit the `quality` value in `game/scripts/main.gd` (2 = high, 1 = medium).
- Voice chat was tested with made-up and synthetic (espeak) voices and simulated packet loss, not with real microphones over the internet. ADPCM is plain next to Opus (about 26 dB SNR on speech) and uses more bandwidth: when 8 players near each other all talk at once, each player downloads about 0.5 Mbit/s and the host uploads about 4 Mbit/s. The echo guard is a level guess, not an echo canceller: use headphones.
- Speech-to-text was tested with a synthetic voice. With a real voice in a noisy room, it can mishear words. You can see the words it heard on the screen, and you can type with **Enter**.
- Browser version: the vale has about 490k triangles. A normal desktop GPU is fine.
