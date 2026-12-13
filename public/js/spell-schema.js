// Shared spell schema: used by the server (to validate Claude output) and by the game
// (as a defensive second pass). A spell is a tree of composable effects.
import { normVfxExt, normSound } from './vfx-ext.js';

export const EFFECT_TYPES = [
  'projectile', 'beam', 'explosion', 'zone', 'chain', 'rain',
  'wall', 'summon', 'heal', 'shield', 'blink', 'buff', 'light',
  'barrier', 'support', 'illusion', 'morph', 'grab',
];
export const STATUS_TYPES = ['burn', 'poison', 'freeze', 'slow', 'stun', 'levitate', 'blind', 'shrink', 'weaken'];
export const SHAPES = ['orb', 'shard', 'spear', 'ring', 'cube', 'star', 'disc', 'crescent', 'bird', 'meteor', 'blade', 'bolt', 'skull'];
export const PATHS = ['straight', 'wave', 'spiral', 'zigzag', 'boomerang'];
export const BUFF_STATS = ['speed', 'jump', 'damage', 'regen', 'manaRegen', 'lifesteal'];
export const SUMMON_KINDS = ['turret', 'orbiter', 'creature'];
// creatures a summon can call (they fight for the caster); weight = how strong one is (pricing)
export const CREATURES = ['skeleton', 'skeleton_archer', 'ghoul', 'wraith', 'giant_spider', 'spiderling', 'wolf', 'golem', 'slime', 'bat', 'treant', 'spirit'];
const CREATURE_WEIGHT = { golem: 1.5, treant: 1.4, giant_spider: 1.3, wraith: 1.1, skeleton_archer: 1, ghoul: 1, spirit: 1, wolf: 0.9, skeleton: 0.8, slime: 0.7, bat: 0.5, spiderling: 0.4 };
export const CREATURE_BUDGET = 150; // count * level * duration of one summon
export const BARRIER_SHAPES = ['dome', 'bubble', 'ward'];
export const BARRIER_AT = ['self', 'aim', 'ally'];
export const BLOCKS = ['enemy', 'all'];
export const SUPPORT_KINDS = ['heal', 'haste', 'mana', 'cleanse', 'revive', 'aura'];
export const SUPPORT_TARGETS = ['allies', 'self', 'ally'];
export const ILLUSION_KINDS = ['decoy', 'mirror', 'invisible', 'army', 'fakewall'];
const ILLUSION_COUNT = { decoy: [1, 3, 1], mirror: [2, 4, 3], invisible: [1, 1, 1], army: [3, 12, 8], fakewall: [1, 1, 1] };
export const MORPH_PARTS = ['wings', 'scorpion_tail', 'claws', 'horns', 'spider_legs', 'tentacles', 'extra_arms'];
export const MORPH_MATERIALS = ['core', 'solid', 'glass', 'metal', 'stone'];
export const BLINK_DIRS = ['forward', 'back', 'up', 'aim', 'random'];
// grab (telekinesis): what the caster looks at. auto = the enemy or the item in the crosshair (never a friend).
export const GRAB_TARGETS = ['auto', 'actor', 'item'];
export const GRAB_MODES = ['pull', 'hold', 'throw'];
const GRAB_FORCE = { pull: 0, hold: 10, throw: 22 };
export const WALL_SHAPES = ['line', 'ring'];
export const AT_VALUES = ['self', 'aim'];
export const LIGHT_AT = ['aim', 'self', 'follow'];
export const LIGHT_KINDS = ['orb', 'wisp', 'flare', 'halo', 'spot'];
export const ELEMENTS = ['fire', 'ice', 'lightning', 'arcane', 'nature', 'shadow', 'holy', 'water', 'earth', 'wind', 'void', 'blood', 'chaos'];

export const ELEMENT_COLORS = {
  fire: ['#ff6a1a', '#ffd23a'], ice: ['#7fdcff', '#ffffff'], lightning: ['#9ab8ff', '#ffffff'],
  arcane: ['#b45cff', '#ff9cf5'], nature: ['#5fe04a', '#d8ff7a'], shadow: ['#5a2a8a', '#1a0a2a'],
  holy: ['#ffe9a0', '#ffffff'], water: ['#2f8cff', '#9fe6ff'], earth: ['#a8743a', '#e0c080'],
  wind: ['#c8fff0', '#ffffff'], void: ['#3a0066', '#ff2bd6'], blood: ['#c0102a', '#ff6070'],
  chaos: ['#ff2bd6', '#2bffea'],
};

// Cinematic look and sound. Claude can pick these; the native game draws them, the browser ignores them.
export const TRAILS = ['auto', 'ribbon', 'sparks', 'smoke', 'none'];
export const SKIES = ['none', 'darken', 'storm', 'blood', 'golden'];
export const SFX = ['auto', 'roar', 'crackle', 'chime', 'boom', 'whisper', 'choir', 'thunder', 'shatter', 'splash', 'howl'];

// Look fields (all optional): core = how projectile cores look, impact = the shape of blasts and hits,
// accent = a third color for sparks and rims, density = particle amount, trailLength, glow = brightness of
// cores and halos, charge = wind-up before the release (0 = instant, 1 = long; omitted = from the spell's power).
export const CORES = ['auto', 'sharp', 'soft', 'smoky', 'crystal', 'void'];
export const IMPACTS = ['auto', 'burst', 'pillar', 'ring', 'crater', 'implode', 'geyser'];

function normVfx(v) {
  const r = v && typeof v === 'object' ? v : {};
  const out = {
    intensity: num(r.intensity, 0.5, 2, 1),
    trail: pick(r.trail, TRAILS, 'auto'),
    sky: pick(r.sky, SKIES, 'none'),
    sfx: pick(r.sfx, SFX, 'auto'),
    core: pick(r.core, CORES, 'auto'),
    impact: pick(r.impact, IMPACTS, 'auto'),
    density: num(r.density, 0.3, 2, 1),
    trailLength: num(r.trailLength, 0.3, 3, 1),
    glow: num(r.glow, 0.3, 2, 1),
  };
  const accent = color(r.accent, null);
  if (accent) out.accent = accent;
  const charge = num(r.charge, 0, 1, null);
  if (charge !== null) out.charge = charge;
  return out;
}

// ---------- cast animation (CASTFX) ----------
// Optional "cast_anim": how the caster moves while casting. Each style has a hand-made base curve in the game
// (game/scripts/cast_anim.gd); keys only adjust it. Angles are radians, offsets from the caster's casting pose.
// Kept in step with game/scripts/spell_rules.gd (norm_cast_anim).
export const CAST_STYLES = ['thrust', 'sweep', 'overhead', 'circle', 'raise', 'slam', 'twirl', 'push', 'pull', 'channel'];
export const CAST_EASES = ['in', 'out', 'inout', 'linear'];
export const CAST_DURATION = { thrust: 0.55, sweep: 0.7, overhead: 0.8, circle: 1.0, raise: 0.9, slam: 0.8, twirl: 0.9, push: 0.6, pull: 0.7, channel: 1.4 };
export const CAST_LIMITS = {
  arm: { pitch: [-1, 1.6], yaw: [-1, 1], roll: [-1, 1] },
  staff: { pitch: [-1.2, 1.3], yaw: [-0.8, 0.8], roll: [-1.6, 1.6] },
  body: { lean: [-0.35, 0.4], twist: [-0.5, 0.5] },
};
export const CAST_MAX_KEYS = 6;
const r3 = (x) => Math.round(x * 1000) / 1000;
const isObj = (v) => !!v && typeof v === 'object' && !Array.isArray(v);

export function normCastAnim(v) {
  if (!isObj(v)) return null;
  const style = pick(typeof v.style === 'string' ? v.style.trim().toLowerCase() : v.style, CAST_STYLES, null);
  if (!style) return null;
  const out = { style, duration: r3(num(v.duration, 0.3, 1.5, CAST_DURATION[style])) };
  const keys = [];
  for (const k of Array.isArray(v.keys) ? v.keys.slice(0, CAST_MAX_KEYS) : []) {
    if (!isObj(k)) continue;
    const t = num(k.t, 0, 1, null);
    if (t === null) continue;
    const key = { t: r3(t) };
    for (const g of Object.keys(CAST_LIMITS)) {
      const src = isObj(k[g]) ? k[g] : {};
      key[g] = {};
      for (const f of Object.keys(CAST_LIMITS[g])) key[g][f] = r3(num(src[f], CAST_LIMITS[g][f][0], CAST_LIMITS[g][f][1], 0));
    }
    key.ease = pick(k.ease, CAST_EASES, 'inout');
    keys.push(key);
  }
  keys.sort((a, b) => a.t - b.t);
  if (keys.length) out.keys = keys;
  return out;
}

// A fitting style for spells without one (old spells, the offline forge). Same as CastAnim.style_for (game).
export function castStyleFor(spell) {
  const s = spell && typeof spell === 'object' ? spell : {};
  const e = Array.isArray(s.effects) && isObj(s.effects[0]) ? s.effects[0] : {};
  const el = typeof s.element === 'string' ? s.element.toLowerCase() : '';
  switch (e.type) {
    case 'projectile':
      if (el === 'fire' || el === 'earth') return 'overhead';
      if (el === 'ice' || el === 'water') return 'push';
      if (el === 'wind') return 'sweep';
      if (el === 'void' || el === 'shadow') return 'pull';
      return 'thrust';
    case 'beam': return 'channel';
    case 'explosion': return e.at === 'self' ? (el === 'wind' ? 'push' : 'slam') : (el === 'fire' ? 'overhead' : 'thrust');
    case 'zone': return Number(e.pull) > 0 ? 'pull' : 'circle';
    case 'chain': return 'thrust';
    case 'rain': return 'raise';
    case 'wall': return e.shape === 'ring' ? 'circle' : 'slam';
    case 'summon': return e.kind === 'creature' ? 'slam' : e.kind === 'orbiter' ? 'circle' : 'raise';
    case 'shield': case 'barrier': return 'circle';
    case 'blink': case 'illusion': return 'twirl';
    case 'grab': return e.mode === 'throw' ? 'sweep' : 'pull';
    case 'heal': case 'support': case 'buff': case 'light': case 'morph': return 'raise';
  }
  return 'thrust';
}

export const MAX_DEPTH = 3;

const num = (v, min, max, def) => {
  const n = typeof v === 'number' ? v : parseFloat(v);
  if (!Number.isFinite(n)) return def;
  return Math.min(max, Math.max(min, n));
};
const int = (v, min, max, def) => Math.round(num(v, min, max, def));
const pick = (v, list, def) => (typeof v === 'string' && list.includes(v) ? v : def);
const bool = (v, def = false) => (typeof v === 'boolean' ? v : def);
const color = (v, def) => (typeof v === 'string' && /^#[0-9a-fA-F]{6}$/.test(v.trim()) ? v.trim().toLowerCase() : def);
const str = (v, max, def) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : def);

function normStatus(s) {
  if (!s || typeof s !== 'object') return null;
  const type = pick(s.type, STATUS_TYPES, null);
  if (!type) return null;
  return { type, duration: num(s.duration, 0.3, 6, 2), strength: num(s.strength, 0.1, 1, 0.5) };
}

function normList(list, depth, colors) {
  if (!Array.isArray(list) || depth > MAX_DEPTH) return [];
  return list.slice(0, 6).map((e) => normEffect(e, depth, colors)).filter(Boolean);
}

export function normEffect(e, depth = 1, colors = ['#ffffff', '#ffffff']) {
  if (!e || typeof e !== 'object') return null;
  const type = pick(e.type, EFFECT_TYPES, null);
  if (!type) return null;
  const c = color(e.color, colors[0]);
  const base = {
    type,
    color: c,
    delay: num(e.delay, 0, 5, 0),
    repeat: int(e.repeat, 1, 8, 1),
    interval: num(e.interval, 0.05, 2, 0.25),
  };
  // optional: this effect looks like another element (a fire bolt that bursts into ice)
  const style = pick(typeof e.style === 'string' ? e.style.toLowerCase() : e.style, ELEMENTS, null);
  if (style) base.style = style;
  // optional per-effect look overrides (see normVfx)
  const core = pick(e.core, CORES, 'auto');
  if (core !== 'auto') base.core = core;
  const impact = pick(e.impact, IMPACTS, 'auto');
  if (impact !== 'auto') base.impact = impact;
  // optional custom look of this effect only (layers, surface, form; wins over the spell's)
  if (e.vfx && typeof e.vfx === 'object') {
    const x = normVfxExt(e.vfx);
    if (Object.keys(x).length) base.vfx = x;
  }
  const st = normStatus(e.status);
  switch (type) {
    case 'projectile':
      return {
        ...base,
        count: int(e.count, 1, 24, 1),
        spread: num(e.spread, 0, 360, e.count > 1 ? 20 : 0),
        speed: num(e.speed, 3, 90, 30),
        size: num(e.size, 0.1, 3, 0.4),
        damage: num(e.damage, 0, 60, 12),
        gravity: num(e.gravity, -1, 3, 0),
        homing: num(e.homing, 0, 1, 0),
        bounces: int(e.bounces, 0, 6, 0),
        pierce: bool(e.pierce),
        lifetime: num(e.lifetime, 0.3, 10, 3),
        knockback: num(e.knockback, -30, 40, 3),
        path: pick(e.path, PATHS, 'straight'),
        shape: pick(e.shape, SHAPES, 'orb'),
        trail: bool(e.trail, true),
        status: st,
        onHit: normList(e.onHit, depth + 1, colors),
        onExpire: normList(e.onExpire, depth + 1, colors),
      };
    case 'beam':
      return {
        ...base,
        duration: num(e.duration, 0.1, 5, 1.5),
        range: num(e.range, 4, 70, 30),
        width: num(e.width, 0.05, 2.5, 0.3),
        dps: num(e.dps, 0, 90, 30),
        knockback: num(e.knockback, -20, 20, 0),
        status: st,
      };
    case 'explosion':
      return {
        ...base,
        at: pick(e.at, AT_VALUES, depth > 1 ? 'aim' : 'aim'),
        radius: num(e.radius, 0.5, 14, 4),
        damage: num(e.damage, 0, 80, 20),
        knockback: num(e.knockback, -40, 50, 10),
        status: st,
      };
    case 'zone':
      return {
        ...base,
        at: pick(e.at, AT_VALUES, 'aim'),
        radius: num(e.radius, 1, 12, 4),
        duration: num(e.duration, 0.5, 14, 5),
        dps: num(e.dps, 0, 35, 8),
        heal: num(e.heal, 0, 25, 0),
        pull: num(e.pull, -40, 40, 0),
        lift: num(e.lift, 0, 20, 0),
        status: st,
      };
    case 'chain':
      return {
        ...base,
        jumps: int(e.jumps, 1, 8, 3),
        range: num(e.range, 3, 25, 10),
        damage: num(e.damage, 0, 45, 15),
        status: st,
        onHit: normList(e.onHit, depth + 1, colors),
      };
    case 'rain':
      return {
        ...base,
        at: pick(e.at, AT_VALUES, 'aim'),
        count: int(e.count, 1, 40, 12),
        radius: num(e.radius, 1, 14, 5),
        duration: num(e.duration, 0.1, 6, 2),
        damage: num(e.damage, 0, 40, 8),
        size: num(e.size, 0.1, 3, 0.5),
        speed: num(e.speed, 5, 80, 30),
        shape: pick(e.shape, SHAPES, 'shard'),
        status: st,
        onHit: normList(e.onHit, depth + 1, colors),
      };
    case 'wall':
      return {
        ...base,
        at: pick(e.at, AT_VALUES, 'aim'),
        shape: pick(e.shape, WALL_SHAPES, 'line'),
        length: num(e.length, 1, 22, 8),
        height: num(e.height, 0.5, 9, 3),
        thickness: num(e.thickness, 0.2, 3, 0.8),
        duration: num(e.duration, 1, 16, 6),
        hp: num(e.hp, 10, 300, 80),
        dps: num(e.dps, 0, 30, 0),
        status: st,
      };
    case 'summon': {
      const kind = pick(e.kind, SUMMON_KINDS, 'turret');
      if (kind === 'creature') {
        const out = {
          ...base,
          kind,
          at: pick(e.at, AT_VALUES, 'aim'),
          creature: pick(typeof e.creature === 'string' ? e.creature.toLowerCase() : e.creature, CREATURES, 'skeleton'),
          count: int(e.count, 1, 6, 2),
          duration: num(e.duration, 5, 60, 20),
          level: num(e.level, 0.5, 2, 1),
        };
        // a summon may keep at most CREATURE_BUDGET creature-seconds (times their level)
        const cost = out.count * out.level * out.duration;
        if (cost > CREATURE_BUDGET) out.duration = Math.round(Math.max(5, CREATURE_BUDGET / (out.count * out.level)) * 10) / 10;
        return out;
      }
      return {
        ...base,
        kind,
        at: pick(e.at, AT_VALUES, kind === 'orbiter' ? 'self' : 'aim'),
        count: int(e.count, 1, 8, kind === 'orbiter' ? 3 : 1),
        duration: num(e.duration, 1, 20, 8),
        interval: num(e.interval, 0.2, 4, 1),
        damage: num(e.damage, 0, 30, 8),
        size: num(e.size, 0.15, 2, 0.4),
        status: st,
        fire: normList(e.fire, depth + 1, colors),
      };
    }
    case 'heal':
      return { ...base, amount: num(e.amount, 1, 60, 20), duration: num(e.duration, 0, 8, 0) };
    case 'shield':
      return {
        ...base,
        amount: num(e.amount, 5, 80, 30),
        duration: num(e.duration, 1, 12, 5),
        reflect: bool(e.reflect),
      };
    case 'blink':
      return { ...base, distance: num(e.distance, 2, 30, 10), direction: pick(e.direction, BLINK_DIRS, 'forward') };
    case 'light':
      return {
        ...base,
        at: pick(e.at, LIGHT_AT, 'aim'),
        kind: pick(e.kind, LIGHT_KINDS, 'orb'),
        radius: num(e.radius, 2, 40, 10),
        energy: num(e.energy, 0.2, 8, 2),
        duration: num(e.duration, 1, 120, 20),
        flicker: num(e.flicker, 0, 1, 0.2),
        pulse: num(e.pulse, 0, 2, 0),
        shadows: bool(e.shadows),
        blind: num(e.blind, 0, 1, 0),
      };
    case 'buff':
      return {
        ...base,
        stat: pick(e.stat, BUFF_STATS, 'speed'),
        amount: num(e.amount, 0.1, 1.5, 0.5),
        duration: num(e.duration, 1, 15, 6),
      };
    case 'barrier': {
      // dome: a half sphere on the ground; bubble: a sphere around one wizard (moves with them); ward: a glowing line.
      // Friends walk through; it stops projectiles of enemies (blocks "all": every projectile).
      const shape = pick(e.shape, BARRIER_SHAPES, 'dome');
      return {
        ...base,
        shape,
        at: pick(e.at, BARRIER_AT, shape === 'ward' ? 'aim' : 'self'),
        radius: num(e.radius, 1.5, 10, shape === 'bubble' ? 1.6 : 4),
        length: num(e.length, 2, 20, 8),
        duration: num(e.duration, 2, 20, 8),
        hp: num(e.hp, 20, 400, 120),
        blocks: pick(e.blocks, BLOCKS, 'enemy'),
        absorb: bool(e.absorb),
      };
    }
    case 'support': {
      const kind = pick(e.kind, SUPPORT_KINDS, 'heal');
      const out = {
        ...base,
        kind,
        target: pick(e.target, SUPPORT_TARGETS, kind === 'aura' || kind === 'revive' ? 'allies' : 'self'),
        radius: num(e.radius, 2, 15, 8),
        amount: num(e.amount, 1, 60, 25),
        duration: num(e.duration, 0, 20, { haste: 6, aura: 8 }[kind] || 0),
      };
      if (kind === 'aura') out.stat = pick(e.stat, BUFF_STATS, 'regen');
      return out;
    }
    case 'illusion': {
      const kind = pick(e.kind, ILLUSION_KINDS, 'decoy');
      const [lo, hi, def] = ILLUSION_COUNT[kind];
      const out = {
        ...base,
        kind,
        count: int(e.count, lo, hi, def),
        duration: num(e.duration, 2, 20, 8),
      };
      if (kind === 'fakewall') { out.at = pick(e.at, AT_VALUES, 'aim'); out.length = num(e.length, 2, 16, 8); }
      return out;
    }
    case 'grab': {
      const mode = pick(e.mode, GRAB_MODES, 'pull');
      return {
        ...base,
        target: pick(e.target, GRAB_TARGETS, 'auto'),
        mode,
        range: num(e.range, 4, 30, 20),
        duration: num(e.duration, 0.5, 4, 2),
        force: num(e.force, 0, 40, GRAB_FORCE[mode]),
        strength: num(e.strength, 0.1, 1, 0.6),
      };
    }
    case 'morph': {
      const parts = [];
      for (const p of Array.isArray(e.parts) ? e.parts.slice(0, 8) : [e.parts]) {
        const v = pick(typeof p === 'string' ? p.trim().toLowerCase() : p, MORPH_PARTS, null);
        if (v && !parts.includes(v) && parts.length < 3) parts.push(v);
      }
      return {
        ...base,
        parts: parts.length ? parts : ['wings'],
        duration: num(e.duration, 5, 60, 20),
        material: pick(e.material, MORPH_MATERIALS, 'solid'),
      };
    }
  }
  return null;
}

// Rough "power" estimate used to set mana cost and cooldown and to clamp absurd spells.
function statusPower(s) {
  if (!s) return 0;
  const w = { burn: 6, poison: 6, freeze: 9, stun: 10, slow: 4, levitate: 6, blind: 5, shrink: 5, weaken: 5 }[s.type] || 4;
  return w * s.duration * (0.5 + s.strength);
}
function listPower(list) { return (list || []).reduce((a, e) => a + effectPower(e), 0); }
export function effectPower(e) {
  let p = 0;
  switch (e.type) {
    case 'projectile':
      p = e.count * (e.damage + statusPower(e.status) * 0.6) * (e.pierce ? 1.4 : 1) * (1 + e.homing * 0.5) * (1 + e.bounces * 0.15);
      p += e.count * (listPower(e.onHit) * 0.7 + listPower(e.onExpire) * 0.5);
      break;
    case 'beam': p = e.dps * e.duration * 0.8 + statusPower(e.status); break;
    case 'explosion': p = e.damage * (1 + e.radius / 7) + statusPower(e.status) + Math.abs(e.knockback) * 0.2; break;
    case 'zone': p = (e.dps * e.duration * (0.5 + e.radius / 8)) * 0.6 + e.heal * e.duration * 0.7 + Math.abs(e.pull) * 0.3 + statusPower(e.status); break;
    case 'chain': p = e.damage * (1 + e.jumps * 0.5) + statusPower(e.status) + listPower(e.onHit) * e.jumps * 0.5; break;
    case 'rain': p = e.count * (e.damage * 0.55 + statusPower(e.status) * 0.2 + listPower(e.onHit) * 0.4); break;
    case 'wall': p = 6 + e.length * e.height * 0.25 + e.dps * e.duration * 0.3; break;
    case 'summon':
      if (e.kind === 'creature') p = e.count * e.level * e.duration * 0.7 * (CREATURE_WEIGHT[e.creature] || 1);
      else p = e.kind === 'turret'
        ? e.count * (e.duration / e.interval) * Math.max(4, listPower(e.fire)) * 0.35
        : e.count * e.damage * e.duration * 0.25;
      break;
    case 'heal': p = e.amount * 0.9; break;
    case 'shield': p = e.amount * 0.5 * (e.reflect ? 1.6 : 1); break;
    case 'blink': p = 6 + e.distance * 0.3; break;
    case 'buff': p = 6 + e.amount * e.duration * 2; break;
    case 'light': p = 3 + e.radius * 0.1 + e.duration * 0.04 + e.blind * 14; break;
    case 'barrier':
      p = 6 + e.hp * 0.12 + e.duration * 0.6 + (e.shape === 'ward' ? e.length * 0.5 : e.radius) * (e.blocks === 'all' ? 0.8 : 1) + (e.absorb ? 14 : 0);
      break;
    case 'support': {
      const many = e.target === 'allies' ? 1.3 : 1;
      p = { heal: e.amount * 0.9 * many, haste: (6 + e.amount * e.duration * 0.04) * many, mana: e.amount * 0.6 * many,
        cleanse: 8 * many, revive: 30 + e.amount * 0.3, aura: 8 + e.amount * e.duration * 0.05 }[e.kind] || 0;
      break;
    }
    case 'illusion':
      p = { decoy: 8 + e.count * e.duration * 0.8, mirror: 12 + e.count * e.duration * 1.5, invisible: 10 + e.duration * 2,
        army: 10 + e.count * e.duration * 0.35, fakewall: 5 + (e.length || 8) * e.duration * 0.08 }[e.kind] || 0;
      break;
    case 'grab':
      p = 10 + e.range * 0.4 + e.strength * 16 + (e.mode === 'hold' ? e.duration * 4 + e.force * 0.4 : e.mode === 'throw' ? 8 + e.force * 0.7 : 0);
      break;
    case 'morph':
      p = 10 + e.parts.reduce((a, k) => a + (k === 'wings' || k === 'scorpion_tail' ? 1.2 : 1), 0) * e.duration * 0.3;
      break;
  }
  return p * e.repeat;
}

function scaleDamage(list, f) {
  for (const e of list) {
    for (const k of ['damage', 'dps']) if (typeof e[k] === 'number') e[k] = Math.round(e[k] * f * 10) / 10;
    for (const k of ['onHit', 'onExpire', 'fire']) if (Array.isArray(e[k])) scaleDamage(e[k], f);
  }
}

export const POWER_CAP = 230;

// A grab must not be spammed (pull a foe off a cliff, throw it into a wall): each one sets a floor on the cooldown.
export function grabCooldown(list) {
  let cd = 0;
  for (const e of list || []) {
    if (e.type === 'grab') cd = Math.max(cd, 1.5 + e.strength * 2 + (e.mode === 'throw' ? 1.5 : e.mode === 'hold' ? 1 : 0));
    for (const k of ['onHit', 'onExpire', 'fire']) if (Array.isArray(e[k])) cd = Math.max(cd, grabCooldown(e[k]));
  }
  return cd;
}
// Weapon enchantments hit too often for a grab: it is removed from them.
function noGrab(list) {
  const out = list.filter((e) => e.type !== 'grab');
  for (const e of out) for (const k of ['onHit', 'onExpire', 'fire']) if (Array.isArray(e[k])) e[k] = noGrab(e[k]);
  return out;
}

export function normalizeSpell(raw, incantation = '') {
  const r = raw && typeof raw === 'object' ? raw : {};
  const element = pick(typeof r.element === 'string' ? r.element.toLowerCase() : r.element, ELEMENTS, 'arcane');
  const defColors = ELEMENT_COLORS[element];
  const colors = [
    color(Array.isArray(r.colors) ? r.colors[0] : null, defColors[0]),
    color(Array.isArray(r.colors) ? r.colors[1] : null, defColors[1]),
  ];
  let effects = normList(r.effects, 1, colors);
  if (!effects.length) {
    effects = [normEffect({ type: 'projectile', damage: 12, speed: 35, color: colors[0] }, 1, colors)];
  }
  let power = listPower(effects);
  if (power > POWER_CAP) {
    scaleDamage(effects, POWER_CAP / power);
    power = listPower(effects);
  }
  const computedMana = Math.round(8 + power * 0.38);
  const claudeMana = num(r.manaCost, 5, 100, computedMana);
  const manaCost = Math.round(Math.min(100, Math.max(5, computedMana, claudeMana * 0.8)));
  const cooldown = Math.round(Math.min(15, Math.max(0.35, num(r.cooldown, 0.3, 15, 0), 0.3 + power / 70, grabCooldown(effects))) * 10) / 10;
  const spell = {
    name: str(r.name, 40, 'Nameless Weave'),
    meaning: str(r.meaning, 32, ''),
    flavor: str(r.flavor, 140, ''),
    incantation: str(r.incantation, 200, incantation || ''),
    element,
    colors,
    // look: the element look fields plus the custom layers / surface / form (see vfx-ext.js)
    vfx: { ...normVfx(r.vfx), ...normVfxExt(r.vfx) },
    manaCost,
    cooldown,
    power: Math.round(power),
    effects,
  };
  const sound = normSound(r.sound);
  if (sound) spell.sound = sound;
  const castAnim = normCastAnim(r.cast_anim);
  if (castAnim) spell.cast_anim = castAnim;
  return spell;
}

export function normalizeIncantation(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s']/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 240);
}

// ---------- weapon enchantments ----------
// An enchantment adds spell effects to a weapon: onHit runs at the target on every hit,
// onSwing runs from the wielder on every attack (costs a little mana per swing).
export const ENCHANT_HIT_CAP = 45;
export const ENCHANT_SWING_CAP = 28;
export const ENCHANT_COST = 30;

// Weapons hit often, so their statuses must be short.
function capStatuses(list) {
  for (const e of list) {
    if (e.status) e.status.duration = Math.min(e.status.duration, ['freeze', 'stun'].includes(e.status.type) ? 0.7 : 2.5);
    for (const k of ['onHit', 'onExpire', 'fire']) if (Array.isArray(e[k])) capStatuses(e[k]);
  }
}

export function normalizeEnchant(raw, incantation = '') {
  const r = raw && typeof raw === 'object' ? raw : {};
  const element = pick(typeof r.element === 'string' ? r.element.toLowerCase() : r.element, ELEMENTS, 'arcane');
  const defColors = ELEMENT_COLORS[element];
  const colors = [
    color(Array.isArray(r.colors) ? r.colors[0] : null, defColors[0]),
    color(Array.isArray(r.colors) ? r.colors[1] : null, defColors[1]),
  ];
  // depth 2: enchant effects are already one level "inside" the weapon hit
  let onHit = noGrab(normList(r.onHit, 2, colors)).slice(0, 3);
  let onSwing = noGrab(normList(r.onSwing, 2, colors)).slice(0, 2);
  if (!onHit.length && !onSwing.length) onHit = [normEffect({ type: 'explosion', radius: 1.5, damage: 6, knockback: 4 }, 2, colors)];
  capStatuses(onHit); capStatuses(onSwing);
  // many projectiles on every swing would flood the screen
  for (const e of onSwing) if (e.type === 'projectile') e.count = Math.min(e.count, 7);
  let hitPower = listPower(onHit);
  if (hitPower > ENCHANT_HIT_CAP) { scaleDamage(onHit, ENCHANT_HIT_CAP / hitPower); hitPower = listPower(onHit); }
  let swingPower = listPower(onSwing);
  if (swingPower > ENCHANT_SWING_CAP) { scaleDamage(onSwing, ENCHANT_SWING_CAP / swingPower); swingPower = listPower(onSwing); }
  const passive = r.passive && typeof r.passive === 'object' && BUFF_STATS.includes(r.passive.stat)
    ? { stat: r.passive.stat, amount: num(r.passive.amount, 0.05, 0.4, 0.15) } : null;
  return {
    kind: 'enchant',
    name: str(r.name, 40, 'Strange Enchantment'),
    meaning: str(r.meaning, 32, ''),
    flavor: str(r.flavor, 140, ''),
    incantation: str(r.incantation, 200, incantation || ''),
    element,
    colors,
    vfx: normVfx(r.vfx),
    bonusDamage: Math.round(num(r.bonusDamage, 0, 15, 4)),
    onHit,
    onSwing,
    swingMana: onSwing.length ? Math.round(Math.min(25, 2 + swingPower * 0.35)) : 0,
    passive,
    power: Math.round(hitPower + swingPower),
  };
}
