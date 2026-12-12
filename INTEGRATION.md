# Custom spell looks: integration guide

Four systems let the AI design how each spell looks and sounds. They live in new files only; this
guide lists the edits needed in files owned by other agents. Function names below refer to the current
`spells.gd` / `spell_fx.gd` / `audio.gd` / `mp.gd` / `game.gd`; adapt them to the rewritten versions.

| System | Game (Godot) | Server / shared JS |
|---|---|---|
| Particle layers (`vfx.layers`) | `game/scripts/vfx_layers.gd` (`VfxLayers`), atlas `game/assets/fx/particle_atlas.png` (`game/tools/make_particle_atlas.py`) | `public/js/vfx-ext.js` |
| Surface formulas (`vfx.surface`) | `game/scripts/spell_shader.gd` (`SpellShader`) | `public/js/vfx-surface.js` |
| Composed shapes (`vfx.form`) | `game/scripts/spell_shapes.gd` (`SpellShapes`) | `public/js/vfx-ext.js` |
| Generated sounds (`sound`) | `game/scripts/spell_sounds.gd` (`SpellSounds`) | `server/spell_sounds.js` |
| Helpers (palette, seed, merged look, warm-up) | `game/scripts/spell_look.gd` (`SpellLook`) | `server/prompt_vfx.js` (prompt text) |

Tests: `node scripts/test-vfx-ext.js`, `godot --headless --path game --script tools/look_unit_test.gd`,
visual: `xvfb-run -a -s "-screen 0 1280x720x24" godot --path game --resolution 960x540 --fixed-fps 30 --script tools/look_test.gd -- --out /tmp/look` (add `--stress` for 20 spells at once).

## 1. Server

### server/prompt.js
```js
import { VFX_EXT_DOCS, VFX_EXT_EXAMPLE } from './prompt_vfx.js';
// in EFFECT_DOCS (after the LOOK AND SOUND block) or in SYSTEM_PROMPT before EXAMPLES:
${VFX_EXT_DOCS}
// add one more example at the end of the EXAMPLES list of SYSTEM_PROMPT:
${VFX_EXT_EXAMPLE}
// in the OUTPUT SCHEMA lines, mention:  "vfx": {..., "accent", "layers", "surface", "form"}, "sound": {...}
```
`VFX_EXT_DOCS` is about 1800 characters; the example is about 1800 more. If prompt length matters, keep the
docs and drop the example for the enchant prompt (enchantments do not need it).

### public/js/spell-schema.js
```js
import { normVfxExt, normSound } from './vfx-ext.js';
// normalizeSpell(): after `vfx: normVfx(r.vfx),` build the object, then
spell.vfx = { ...spell.vfx, ...normVfxExt(r.vfx) };
const sound = normSound(r.sound); if (sound) spell.sound = sound;
// normEffect(): optional per-effect look (wins over the spell's for that effect)
if (e.vfx && typeof e.vfx === 'object') { const x = normVfxExt(e.vfx); if (Object.keys(x).length) base.vfx = x; }
// normVfx(): keep the SPELLS agent's "accent" ("#rrggbb"): it is c3 of the palette.
```
`normVfxExt` drops invalid surface formulas (same grammar as the game), clamps every number, and limits
layers and parts to 8. `applyLookExt(raw, spell)` does the spell-level part in one call.
`effectPower()` needs no change: looks never change balance.

### server.js (routes)
```js
import { startSpellSounds, handleSoundRequest, configure as configureSounds } from './server/spell_sounds.js';
configureSounds({ dataDir: DATA });
// in the http handler, first line inside try:
if (handleSoundRequest(req, res, url)) return;
// in the /api/spell route, after `book[key] = result.spell; saveBook(kind);` (kind === 'spell' only):
startSpellSounds(result.spell, key, (urls) => { if (book[key]) { book[key].soundUrls = urls; saveBook('spell'); } });
// for cached spells that have "sound" but no files yet (generation was off or failed), the same call works:
if (book[key].sound && !book[key].soundUrls) startSpellSounds(book[key], key, (urls) => { book[key].soundUrls = urls; saveBook('spell'); });
```
`startSpellSounds` sets `spell.soundId` (12 hex chars) synchronously, so the response already carries it;
files appear in `data/sounds/<soundId>_<cast|impact|flight>.mp3` a few seconds later.
Routes: `GET /api/sounds/<soundId>.json` -> `{id, pending, sounds: {cast: url, ...}}`, `GET /api/sounds/<file>.mp3`.
Env: `ELEVENLABS_API_KEY` (missing = skip silently, one log line), `SPELL_SOUNDS=0` turns it off.
Behind an HTTPS proxy (this container) Node's fetch needs `NODE_USE_ENV_PROXY=1`.
Durations: cast 1.3 s, impact 2.2 s, flight 3.0 s loop (`loop: true` with `eleven_text_to_sound_v2`, retried without
loop if refused), 96 kbps: about 80 KB per spell.

## 2. Game: spells.gd / spell_fx.gd

Common values per cast (compute once in `cast()` and keep in ctx, or compute where needed):
```gdscript
var pal := SpellLook.palette(ctx.spell)      # [c1, c2, c3] Colors (c3 = vfx.accent)
var sd := SpellLook.seed_of(ctx.spell)       # name hash: same settings never look identical
var look := SpellLook.ext(ctx.spell, e)      # {layers, surface, form}: the effect's own vfx wins
```

**cast()** (after `fx.cast_flourish`):
```gdscript
VfxLayers.attach("cast", SpellLook.ext(spell).get("layers"), caster_hand_node_or_aim.origin, pal, sd, {dir = aim.dir})
```

**add_projectile()** (where the body is built):
```gdscript
var smat := SpellShader.material_for(look.get("surface"), pal, "sphere", sd)   # null = normal look
var form := SpellShapes.build(look.get("form"), pal, smat, sd)                    # null = normal shape
if form and not plain:
    form.scale = Vector3.ONE * size
    node.add_child(form)            # instead of fx.build_projectile(...)
    # orient the node along its velocity like the FACING shapes (form -Z = forward)
elif smat and not plain:
    body.mesh.material_override = smat   # normal shape, custom surface
if i < 6:   # only the first projectiles of a multi-shot carry layers
    p.layers = VfxLayers.attach("flight", look.get("layers"), node, pal, sd, {density = 1.0 / sqrt(maxf(n, 1))})
```
The flight set follows the node and stops by itself when the node is freed (trail particles finish their
life), so **_kill_projectile()** needs nothing (or `VfxLayers.stop(p.layers)` to stop early).
When a projectile has flight layers, consider skipping the default ribbon/sparks trail if the layers include a `trail` motion.

**_impact() / explode()**:
```gdscript
VfxLayers.attach("impact", look.get("layers"), pos, pal, sd, {dir = normal, scale = clampf(radius / 3.0, 0.4, 3.0)})
```
Blast shells/domes can use `SpellShader.material_for(look.get("surface"), pal, "sphere", sd, true)` (unique: animate `fade`).

**spawn_zone() / _remove_zone()**:
```gdscript
z.layers = VfxLayers.attach("linger", look.get("layers"), center, pal, sd, {duration = duration, scale = radius / 3.0})
var zm := SpellShader.material_for(look.get("surface"), pal, "disc", sd, true)  # ground disc (PlaneMesh, UV 0..1 over the disc)
# dome/aura: "sphere" variant. Fade out: zm.set_shader_parameter("fade", k)
# _remove_zone: VfxLayers.stop(z.layers)
```

**spawn_beam() / _update_beam()**:
```gdscript
var bm := SpellShader.material_for(look.get("surface"), pal, "beam", sd, true)  # cylinder along its local Y, UV.y along the beam
bm.set_shader_parameter("uv_scale", Vector2(1.0, length / 2.0))               # keep patterns from stretching
b.layers = VfxLayers.attach("flight", look.get("layers"), start, pal, sd, {line = length, dir = dir})
# every frame:  VfxLayers.set_line(b.layers, start, end)   ; at the end: VfxLayers.stop(b.layers)
```

**spawn_wall()**: `SpellShader.material_for(surface, pal, "wall", sd, true)` for energy walls (UV 0..1 over the face),
and one `"linger"` set per wall effect (not per segment) with `{duration = duration, scale = length / 6.0}`.

**rain()**: one `"linger"` set over the area `{duration = duration, scale = radius / 3.0}`; drops use the form/surface like
projectiles (only the first 4 drops get flight layers, `density = 0.3`), impacts every 4th drop.

**shield / summon orbiters**: `"sphere"` variant surface for the bubble/orbs; orbiters can use the form.

**Lights**: each layer may ask for a light; `VfxLayers` allows 6 at once (`MAX_LIGHTS`), separate from
`spells.gd`'s `_lit` counter. If the light budget must be shared, read `VfxLayers._lights`.

**Warm-up** (no stutter at the first cast; also starts the sound download):
```gdscript
SpellLook.warm(spell, Game.I)   # in game.gd forge() after `book[key] = spell`, in mp.gd when a spell is first received,
                                # and once per slot spell at game start
```
`SpellShader` caches compiled shaders by hash; `VfxLayers` caches process/draw materials.

Variants of `SpellShader.material_for(surface, palette, variant, seed, unique)`:
`sphere` (cores, auras, shields, blasts; r = projected radius, fres = rim), `billboard` (camera-facing quad),
`beam` (cylinder along Y), `disc` (ground plane), `wall` (energy wall), and `<variant>_lit` (lit, alpha-blended).
Uniforms you may animate on a unique material: `fade` (0..1), `energy` (glow multiplier), `uv_scale`, `distort_amount`.

## 3. audio.gd hooks (SOUND agent)

`SpellSounds` never touches `audio.gd`; it plays through its own pool on the `SFX` bus.
```gdscript
# game.gd setup():
SpellSounds.ensure(self)
SpellSounds.I.base = net.base
# audio.gd cast_sound(spell, pos): play the custom cast sound and soften or skip the element layers
if SpellSounds.play_for(spell, "cast", pos):
    return            # or keep the element sound at -8 dB under it
# spells.gd, where the impact/explosion sound is played (audio.impact_sound / explosion_sound):
if not SpellSounds.play_for(ctx.spell, "impact", pos, clampf(radius / 4.0, 0.6, 1.4)):
    Game.I.audio.explosion_sound(st, pos, power, sig)
# spells.gd add_projectile(), instead of Game.I.audio.flight_loop(st, shape, node):
if SpellSounds.flight_for(ctx.spell, node) == null:
    Game.I.audio.flight_loop(st, shape, node)
```

## 4. mp.gd hooks (MULTIPLAYER agent)

The look fields travel inside the spell JSON already. Two changes in `_sanitize`/`_clean_list`:
```gdscript
# _sanitize(): keep the sound id (validated) and cap the vfx size (the game clamps all values itself)
if SpellSounds.valid_id(sp.get("soundId", "")): out.soundId = sp.soundId
if JSON.stringify(out.vfx).length() > 12000: out.vfx = {}
# _clean_list(): keep a per-effect look
elif v is Dictionary and k == "vfx" and JSON.stringify(v).length() < 6000:
    c[k] = v
```
Sound files need one extra RPC (sent once per spell id, before or after the first rcast):
```gdscript
var _sent_sounds := {}
func send_cast(spell, aim):
    ...
    var sid := SpellSounds.id_of(spell)
    if active and sid != "" and not _sent_sounds.has(sid) and SpellSounds.I:
        var blob := SpellSounds.I.pack_bytes(sid)      # <= 150 KB, empty while the files are not ready yet
        if not blob.is_empty():
            _sent_sounds[sid] = true
            rsounds.rpc(sid, blob)

@rpc("any_peer", "call_remote", "reliable")
func rsounds(sid: String, blob: PackedByteArray) -> void:
    # rate-limit per sender (for example 1 per 2 s and 30 ids per peer); unpack validates everything
    if SpellSounds.I: SpellSounds.I.unpack_bytes(sid, blob)
```
Also call `SpellLook.warm(spell, g())` the first time a remote spell is seen in `rcast`/`ecast`.

## 5. Security notes

- Surface formulas never reach shader code directly: the GDScript tokenizer only accepts numbers (max 8 digits,
  max 10000), whitelisted names and `+ - * / ( ) , .`; the parser type-checks and limits to 150 nodes, about 12 nesting levels,
  300 characters; code generation prints numbers itself and maps names to fixed identifiers. Division,
  `sqrt`, `pow`, `exp`, `tan` are guarded; outputs are NaN-checked and clamped. A final check rejects any shader
  the renderer cannot compile; then the normal element look is used and one warning is printed.
- Layer and shape values are clamped again in GDScript; budgets: 300 particles per layer, 1500 per set,
  24000 live, 96 sets, 6 layer lights; LOD thins streams with distance.
- Sound blobs from other players: id must be 12 hex chars, total <= 150 KB, each file must decode as mp3.
