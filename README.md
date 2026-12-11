# Spell Arena: Greywatch Vale

A first-person 3D medieval battle game. Hold **V**, say any spell out loud, and Claude (`claude -p`) designs it on the spot. Each new spell is written into your spellbook. You can also find weapons around the vale and say an enchantment for them, which Claude forges too.

- "fireball" works. So does "a swarm of angry ice bees that freeze whatever they sting" or "a spinning wheel of cheese that explodes into mice".
- "enchant my sword with chain lightning" gives your weapon an enchantment: extra damage, effects on every hit, effects on every swing, or a bonus while you hold it.
- Words you said before cast at once (they are in your spellbook). New words take about 2 to 9 s to forge.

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

```bash
npm install
npm start
```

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

If `claude` fails, the server uses a simple keyword spell or enchantment instead and the game shows a warning.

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

**Battle** sends waves of knights and wizards at the castle, with an Archmage every 5 waves. **Practice** starts you in the castle yard with training dummies, and you cannot die.

## Spellbook

You hold the book in your left hand. When Claude forges a spell, the page turns and the new spell is drawn on it. Press **Tab** to open the full book:

- **Spells** tab: every spell Claude wrote, newest first. Put any spell into a slot, or tear out the page.
- **Enchantments** tab: every enchantment. Apply one to the weapon in your hand (30 mana), or tear out the page.

The book is saved on the server in `data/spellbook.json` and `data/enchantments.json`, so it stays after a restart.

## How the AI works

1. The browser records your words while you hold the key. Words that start with *enchant, imbue, infuse, bless, curse* or *empower* (or contain *enchant*) go to `POST /api/enchant`. All other words go to `POST /api/spell`.
2. The server runs `claude -p --model haiku --tools "" --system-prompt-file <prompt>` with your words on stdin. Tools are off; Claude only writes JSON.
3. `public/js/spell-schema.js` validates the JSON: it clamps every number, limits nesting, and re-prices strong spells (more power means more mana and a longer cooldown, and damage is scaled down above a power cap). Enchantments have their own caps: max 3 on-hit effects, max 2 on-swing effects, short freeze and stun, and a mana cost on each swing that has effects.
4. The result is saved in the book and sent to the game, which runs it in `public/js/spells.js`.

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
server.js                  HTTP server, claude -p runner, spellbook and enchantment cache
server/prompt.js           Spell Forge and Runesmith system prompts (schema + examples)
server/fallback.js         Keyword spells when claude is not available
public/js/spell-schema.js  Shared validator and balancer (server + browser)
public/js/spells.js        Spell engine (runs the effect trees)
public/js/main.js          Game loop, input, waves, push-to-talk, enchanting, pickups
public/js/voice.js         Push-to-talk speech recognition
public/js/terrain.js       Heightmap, river, lake, roads, forests, place names
public/js/world.js         Castle, village, ruins, shrine, windmill, trees, grass, water, sky
public/js/physics.js       Collision grid (terrain, boxes, cylinders)
public/js/weapons.js       Weapon stats, models, pickups
public/js/minimap.js       Minimap and full map
public/js/bot.js           Knight and wizard AI
public/js/player.js        First-person controller, weapon attacks, the book in your hand
public/js/models.js        Wizard, knight and spellbook models
public/js/vfx.js           Particles, lights, shockwaves
public/js/audio.js         Procedural sound effects
scripts/test-schema.js     Validator tests (npm test)
```

## Known limits

- Single player only.
- The enemy AI does not do real path finding. A knight or wizard that cannot reach you for a few seconds steps out of a puff of smoke at a new place.
- The vale has about 490k triangles. A normal desktop GPU is fine. A weak laptop GPU can be slow; lower the browser window size if it is.
