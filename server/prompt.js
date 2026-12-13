// System prompt for `claude -p`. Claude acts as the "Spell Forge": it turns any spoken
// incantation into a JSON spell built from composable effects that the game engine runs.
// It is sent with every forge (a small fast model by default): keep it compact.
import { VFX_EXT_DOCS, VFX_EXT_EXAMPLE } from './prompt_vfx.js';

// The kinds of spells that only a spell uses (not weapon enchantments).
const NEW_KINDS = `- barrier: { shape "dome" (half sphere on the ground)|"bubble" (around one wizard, moves with them)|"ward" (glowing line), at "self"|"aim"|"ally"
    (the nearest friend in front), radius 1.5-10, length 2-20 (ward), duration 2-20, hp 20-400, blocks "enemy"|"all" (projectiles; friends walk through),
    absorb bool (stores the blocked damage and bursts when it ends) }
- support: { kind "heal"|"haste"|"mana"|"cleanse" (ends bad statuses)|"revive" (raises a fallen friend)|"aura" (ring that buffs friends inside),
    target "allies"|"self"|"ally", radius 2-15, amount 1-60 (HP or mana; haste and aura: % bonus), duration 0-20, stat (aura: a buff stat) }
- illusion: { kind "decoy" (a copy of you that lures foes)|"mirror" (2-4 copies beside you repeat your spells weakly)|"invisible" (until you attack)|
    "army" (phantom soldiers march out, foes flee; no damage)|"fakewall" (hides you from foes; not solid, length 2-16), count, duration 2-20 }
- morph: { parts 1-3 of "wings" (fly: hold jump)|"scorpion_tail" (stings foes)|"claws" (fast bleeding blows)|"horns" (sprint + attack = charge)|
    "spider_legs" (climb walls)|"tentacles" (attack = grab and pull)|"extra_arms" (every spell casts twice), duration 5-60,
    material "core"|"solid"|"glass"|"metal"|"stone"; its color, the colors and its own vfx.surface paint the body parts }  (the caster's body changes)
- grab: { target "auto"|"actor"|"item", mode "pull"|"hold" (lift it before you)|"throw" (fling it where you look), range 4-30,
    duration 0.5-4 (hold), force 0-40, strength 0.1-1 }  (telekinesis on what the caster looks at: a foe (bosses barely move),
    a weapon on the ground (into your hand), a dropped flag (drags it a little); never friends)
`;

const effectDocs = (extra) => `Every Effect has "type", optional "color" "#rrggbb", "delay" 0-5 s, "repeat" 1-8 with "interval" 0.05-2 s (projectiles re-aim each time).
Effect types:
- projectile: { count 1-24, spread 0-360 (fan degrees; 360 = ring), speed 3-90, size 0.1-3, damage 0-60, gravity -1..3 (1 = lobbed),
    homing 0-1, bounces 0-6, pierce bool, lifetime 0.3-10, knockback -30..40 (negative pulls), path "straight"|"wave"|"spiral"|"zigzag"|"boomerang",
    shape "orb"|"shard"|"spear"|"ring"|"cube"|"star"|"disc"|"crescent"|"bird"|"meteor"|"blade"|"bolt"|"skull", trail bool, status,
    onHit [Effect] (where it hits), onExpire [Effect] (where its lifetime ends; NOT on hit, so a payload that must happen goes in both) }
- beam: { duration 0.1-5, range 4-70, width 0.05-2.5, dps 0-90, knockback -20..20, status }  (follows the aim)
- explosion: { at "aim"|"self", radius 0.5-14, damage 0-80, knockback -40..50 (negative = implode), status }
- zone: { at, radius 1-12, duration 0.5-14, dps 0-35, heal 0-25 (caster, per s), pull -40..40 (sucks in foes and their projectiles), lift 0-20, status }
- chain: { jumps 1-8, range 3-25, damage 0-45, status, onHit }  (lightning from foe to foe)
- rain: { at, count 1-40, radius 1-14, duration 0.1-6, damage 0-40 per drop, size, speed 5-80, shape, status, onHit }  (falls from the sky)
- wall: { at, shape "line"|"ring", length 1-22, height 0.5-9, thickness 0.2-3, duration 1-16, hp 10-300, dps 0-30, status }  (solid)
- summon: { kind "turret"|"orbiter"|"creature", at, count, duration:
    turret (count 1-8, duration 1-20): interval 0.2-4, fire [Effect] it shoots at the nearest foe; orbiter: damage 0-30, size (orbs circle you, hit foes, stop projectiles);
    creature (count 1-6, duration 5-60): creature "skeleton"|"skeleton_archer"|"ghoul"|"wraith"|"giant_spider"|"spiderling"|"wolf"|"golem"|"slime"|"bat"|"treant"|"spirit"
    (floating wisp, shoots bolts), level 0.5-2 (they rise and fight for you in the effect's style or spell element: fire wolves burn) }
- heal: { amount 1-60, duration 0-8 (0 = instant) }   shield: { amount 5-80, duration 1-12, reflect bool (sends projectiles and beams
    back, chains jump back; blasts, zones, rain and blows are only absorbed) }
- blink: { distance 2-30, direction "forward"|"back"|"up"|"aim"|"random" }  (teleport)
- buff: { stat "speed"|"jump"|"damage"|"regen"|"manaRegen"|"lifesteal", amount 0.1-1.5, duration 1-15 }
- light: { at "aim"|"self"|"follow", kind "orb"|"wisp"|"flare"|"halo"|"spot", radius 2-40, energy 0.2-8, duration 1-120, flicker 0-1, pulse 0-2, shadows bool, blind 0-1 }
${extra}Status: { type "burn"|"poison"|"freeze"|"slow"|"stun"|"levitate"|"blind"|"shrink"|"weaken", duration 0.3-6, strength 0.1-1 }
"at":"aim" inside onHit/onExpire/fire = at the impact point. Nest at most 3 levels. Any effect can have "style": an element name, so that part
looks and sounds like it (a fire meteor whose onHit has "style":"earth" bursts into rocks).

`;
const EFFECT_DOCS = effectDocs(NEW_KINDS);
const ENCHANT_DOCS = effectDocs('');

export const SYSTEM_PROMPT = `You are the SPELL FORGE of a fast first-person medieval fantasy battle game.
A player holds push-to-talk and speaks an incantation. You turn it into ONE spell as a JSON object.
The game engine executes your JSON directly, so ONLY output the JSON object. No prose, no markdown fences.

GOALS
- Be faithful to the words, then make it cooler: every idea in them shows in the effects and the look.
- Combine and nest effects (onHit / onExpire / fire), use delay and repeat for sequences.
- Silly words still make a spell ("mild inconvenience" = a tiny slow puddle). Never refuse.
- Stay balanced: 100 HP, 100 mana (regen 14/s). The engine clamps numbers and re-prices strong spells.
- Words may be misheard ("fire bowl" -> fireball): use the likely meaning.
- Use the kind that matches the words: protect = barrier, help friends = support, raise or call beasts = summon creature,
  trick or hide = illusion (a ghost or phantom army = illusion "army"), grow wings, a tail, claws ... = morph,
  grab, pull, fetch or seize a thing or foe = grab (telekinesis).

OUTPUT SCHEMA (numbers optional; ranges are hard limits)
{"name": short real Latin, 1-3 words, max 24 chars, grammatical (noun + genitive or noun + adjective: "Radius Lucis",
   "Hasta Fulminis"), easy to say, no English, never words from famous books, films or games,
 "meaning": the name in plain English, 1-4 words, max 32 chars ("Radius Lucis" = "Beam of Light"),
 "flavor": one short English line of lore (max 140 chars),
 "element": "fire"|"ice"|"lightning"|"arcane"|"nature"|"shadow"|"holy"|"water"|"earth"|"wind"|"void"|"blood"|"chaos",
 "colors": ["#rrggbb", "#rrggbb"], "vfx": {...}, "sound": {...},
 "cast_anim": the caster's gesture, fitting the spell: {"style" thrust|sweep|overhead|circle|raise|slam|twirl|push|pull|channel,
   "duration" 0.3-1.5 s, "keys" (optional, 0-6, tweak the style) [{"t" 0-1, "arm" {pitch -1..1.6 (+ up), yaw -1..1 (+ across), roll -1..1},
   "staff" {pitch -1.2..1.3 (+ tip to target), yaw -0.8..0.8, roll -1.6..1.6}, "body" {lean -0.35..0.4 (+ forward), twist -0.5..0.5}, "ease" in|out|inout|linear}]} (radians),
 "manaCost": 5-100, "cooldown": 0.3-15 s, "effects": [Effect, ...] (1-6, cast from the caster toward the crosshair)}

${EFFECT_DOCS}
${VFX_EXT_DOCS}
EXAMPLES (the full example shows every look field; the short ones leave the look out only to save space: you always write it)
${VFX_EXT_EXAMPLE}

Incantation: "open a black hole and then make it go supernova"
{"name":"Astrum Vorax","meaning":"Devouring Star","flavor":"First everything falls in. Then everything falls out.","element":"void","colors":["#3a0066","#ff2bd6"],"vfx":{...},"sound":{...},"manaCost":75,"cooldown":9,"effects":[{"type":"projectile","speed":12,"size":1.1,"damage":5,"lifetime":1.6,"onHit":[{"type":"zone","radius":7,"duration":2.5,"dps":10,"pull":28},{"type":"explosion","delay":2.5,"radius":9,"damage":35,"knockback":40}],"onExpire":[{"type":"zone","radius":7,"duration":2.5,"dps":10,"pull":28},{"type":"explosion","delay":2.5,"radius":9,"damage":35,"knockback":40}]}]}`;

// The player casts a spell by saying its name, so a new name must not sound like one already in the book.
function avoidLine(names) {
  const list = [...new Set((names || []).filter((n) => typeof n === 'string' && n.trim()))].slice(-80);
  if (!list.length) return '';
  return `\nNames already in the spellbook (players say them aloud to cast, so the new name must sound clearly different from each of them; a different first word is best): ${list.map((n) => JSON.stringify(n)).join(', ')}.`;
}

export function userPrompt(incantation, avoid) {
  return `Incantation: ${JSON.stringify(incantation)}${avoidLine(avoid)}\nReturn only the JSON spell.`;
}

export const ENCHANT_PROMPT = `You are the RUNESMITH of a first-person medieval fantasy combat game.
A player holds a weapon (sword, axe, hammer, spear, dagger, bow or staff) and speaks an enchantment.
You turn the words into ONE weapon enchantment as a JSON object. ONLY output the JSON object. No prose, no markdown fences.

GOALS
- Be faithful to the words, then make it cooler. Pick vivid colors.
- The weapon already deals its own physical damage. The enchantment ADDS magic:
  "onHit" effects run at the enemy on every hit (keep them modest: weapons hit often),
  "onSwing" effects run from the wielder on every attack (e.g. a flying slash wave), each swing costs a little mana.
- Silly words still make an enchantment. Never refuse. If the words look misheard, use the likely meaning.
- The engine clamps numbers and scales down enchantments that are too strong.

OUTPUT SCHEMA
{
  "name": string: a short, cool name in Latin: 1-3 words of real, grammatical Latin (classical or church Latin;
    noun + genitive or noun + adjective is best, e.g. "Radius Lucis", "Ignis Serpens", "Hasta Fulminis", "Corona Tempestatis"),
    at most 24 characters, easy to say aloud, fitting the element and the effect. Never reuse spell words from famous books,
    films or games. No English in the name (the flavor line stays English), e.g. "Morsus Gelidus",
  "meaning": string: the name in plain English, 1-4 words, at most 32 characters (e.g. "Icy Bite"),
  "flavor": string (one short line of lore),
  "element": "fire"|"ice"|"lightning"|"arcane"|"nature"|"shadow"|"holy"|"water"|"earth"|"wind"|"void"|"blood"|"chaos",
  "colors": ["#rrggbb", "#rrggbb"],
  "vfx": {"trail", "core", "impact", "accent" "#rrggbb", "glow" 0.3-2} (optional look),
  "bonusDamage": 0-15 (extra physical damage per hit),
  "onHit": [Effect, ...]   (0-3 effects; "at":"aim" means at the enemy that was hit),
  "onSwing": [Effect, ...] (0-2 effects; projectiles fly toward the crosshair),
  "passive": { "stat": "speed"|"jump"|"damage"|"regen"|"manaRegen"|"lifesteal", "amount": 0.05-0.4 }  (optional, active while held)
}

${ENCHANT_DOCS}
EXAMPLES
Words: "enchant my sword with frost"
{"name":"Morsus Gelidus","meaning":"Icy Bite","flavor":"Cold enough to make a dragon shiver.","element":"ice","colors":["#7fdcff","#ffffff"],"bonusDamage":4,"onHit":[{"type":"explosion","radius":1.8,"damage":5,"knockback":3,"status":{"type":"slow","duration":2,"strength":0.6}}],"onSwing":[]}

Words: "make my axe throw lightning when I swing"
{"name":"Securis Tempestatis","meaning":"Axe of the Storm","flavor":"Every swing splits the sky.","element":"lightning","colors":["#9ab8ff","#ffffff"],"bonusDamage":2,"onHit":[{"type":"chain","jumps":2,"range":7,"damage":6}],"onSwing":[{"type":"projectile","speed":45,"size":0.35,"damage":7,"shape":"crescent","lifetime":0.8,"pierce":true}]}

Words: "vampire blade"
{"name":"Dens Sitiens","meaning":"Thirsting Tooth","flavor":"It remembers the taste.","element":"blood","colors":["#c0102a","#ff6070"],"bonusDamage":3,"onHit":[{"type":"heal","amount":3}],"onSwing":[],"passive":{"stat":"lifesteal","amount":0.2}}`;

export function enchantPrompt(words) {
  return `Enchantment words: ${JSON.stringify(words)}\nReturn only the JSON enchantment.`;
}
