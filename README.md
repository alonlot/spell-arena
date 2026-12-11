# Spell Arena

A first-person 3D wizard arena. Hold **V**, say any spell out loud, and Claude (`claude -p`) designs it on the spot. Then you throw it at enemy wizards.

- "fireball" works. So does "a swarm of angry ice bees that freeze whatever they sting", "build me a castle with a cannon", or "teleport behind them and explode".
- Claude turns your words into a spell made of composable effects. The game runs that spell.
- A spell you said before casts at once (it is saved in your spellbook). New words take about 2–4 s to forge.

## Run it

You need Node 18+ and [Claude Code](https://claude.com/claude-code) installed and logged in (`claude` on your PATH).

```bash
npm install
npm start
```

Open http://127.0.0.1:5173 in **Chrome or Edge** (voice uses the browser's Web Speech API). Allow the microphone. Other browsers can still play: press **Enter** to type a spell.

### Options (environment variables)

| Variable | Default | What it does |
|---|---|---|
| `SPELL_MODEL` | `haiku` | Model for `claude -p`. `haiku` is fastest. `sonnet` or `opus` give richer spells but take longer. |
| `PORT` | `5173` | HTTP port |
| `HOST` | `127.0.0.1` | Bind address |
| `CLAUDE_BIN` | `claude` | Path to the Claude Code CLI |
| `SPELL_TIMEOUT_MS` | `60000` | Time limit for one forge |
| `SPELL_PARALLEL` | `3` | Max `claude -p` processes at once |

If `claude` fails, the server uses a simple keyword spell instead and the game shows a warning.

## Controls

| Input | Action |
|---|---|
| Hold **V** or **Mouse 4** | Push to talk: speak a spell |
| **Enter** | Type a spell |
| **Left click** | Cast the selected slot |
| **1–6** / mouse wheel | Select a slot |
| **WASD**, **Space**, **Shift** | Move, jump, sprint |
| **Tab** | Spellbook (click a spell to put it in the selected slot) |
| **Esc** | Pause |

**Battle** sends waves of enemy wizards, with an Archmage every 5 waves. **Practice** gives you training dummies and you cannot die.

## How the AI spells work

1. The browser records your words while you hold the key and sends the text to `POST /api/spell`.
2. The server runs `claude -p --model haiku --tools "" --system-prompt-file data/system-prompt.txt` with your words on stdin. Tools are off; Claude only writes JSON.
3. `public/js/spell-schema.js` validates the JSON: it clamps every number, limits nesting to 3 levels, and re-prices strong spells (more power means more mana and a longer cooldown, and damage is scaled down above a power cap).
4. The spell is saved in `data/spellbook.json` and sent to the game, which runs it in `public/js/spells.js`.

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

To change how Claude designs spells, edit `server/prompt.js`. To forget all spells, delete `data/spellbook.json`.

## Project layout

```
server.js              HTTP server, claude -p runner, spellbook cache
server/prompt.js       Spell Forge system prompt (schema + examples)
server/fallback.js     Keyword spells when claude is not available
public/js/spell-schema.js  Shared validator and balancer (server + browser)
public/js/spells.js    Spell engine (runs the effect trees)
public/js/main.js      Game loop, input, waves, push-to-talk flow
public/js/voice.js     Push-to-talk speech recognition
public/js/world.js     Low-poly arena
public/js/bot.js       Enemy wizard AI
public/js/player.js    First-person controller
public/js/vfx.js       Particles, lights, shockwaves
public/js/audio.js     Procedural sound effects
scripts/test-schema.js Validator tests (npm test)
```
