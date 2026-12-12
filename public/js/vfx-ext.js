// Custom-look extension of a spell's "vfx" (and of any effect's "vfx"): AI-composed particle layers,
// surface formulas and composed projectile shapes, plus the spell-level "sound" prompts.
// normVfxExt() clamps and repairs everything so the game only ever receives safe, bounded values.
// The game clamps again (players in multiplayer can send anything), see game/scripts/vfx_layers.gd.
import { normSurface } from './vfx-surface.js';

export const PHASES = ['cast', 'flight', 'impact', 'linger'];
export const PARTICLE_KINDS = ['spark', 'ember', 'flame', 'smoke', 'mist', 'petal', 'leaf', 'feather', 'shard', 'crystal',
  'rune', 'ash', 'bubble', 'droplet', 'ring', 'star', 'snowflake', 'arc', 'dust', 'mote'];
export const MOTIONS = ['burst', 'spiral', 'orbit', 'rise', 'fall', 'swirl', 'trail', 'swarm', 'fountain', 'implode', 'vortex', 'wave'];
export const FADES = ['linear', 'late', 'in_out', 'flicker', 'pulse'];
export const BLENDS = ['add', 'alpha'];
export const ORIENTS = ['auto', 'billboard', 'tumble', 'streak'];
export const PRIMS = ['sphere', 'spike', 'ring', 'blade', 'horn', 'wing', 'cube', 'torus', 'crystal', 'tail', 'skull', 'eye', 'crown', 'rune'];
export const MATERIALS = ['core', 'solid', 'glass', 'metal', 'stone'];
export const MAX_LAYERS = 8;
export const MAX_PARTS = 8;
export const SOUND_KINDS = ['cast', 'impact', 'flight'];

const num = (v, min, max, def) => {
  const n = typeof v === 'number' ? v : parseFloat(v);
  if (!Number.isFinite(n)) return def;
  return Math.min(max, Math.max(min, n));
};
const r3 = (n) => Math.round(n * 1000) / 1000;
const pick = (v, list, def) => {
  const s = typeof v === 'string' ? v.trim().toLowerCase() : v;
  return list.includes(s) ? s : def;
};

// "c1" | "c2" | "c3" | "#rrggbb" (also accepts "#rgb")
export function colorRef(v, def = 'c1') {
  if (typeof v !== 'string') return def;
  const s = v.trim().toLowerCase();
  if (s === 'c1' || s === 'c2' || s === 'c3') return s;
  if (/^#[0-9a-f]{6}$/.test(s)) return s;
  if (/^#[0-9a-f]{3}$/.test(s)) return '#' + s[1] + s[1] + s[2] + s[2] + s[3] + s[3];
  return def;
}

const vec3 = (v, min, max, def) => {
  if (!Array.isArray(v)) return def;
  return [0, 1, 2].map((i) => r3(num(v[i], min, max, def[i])));
};

export function normLayer(l) {
  if (!l || typeof l !== 'object' || Array.isArray(l)) return null;
  const kind = pick(l.kind, PARTICLE_KINDS, null);
  if (!kind) return null;
  const out = {
    phase: pick(l.phase, PHASES, 'impact'),
    kind,
    motion: pick(l.motion, MOTIONS, 'burst'),
  };
  if (l.rate !== undefined && l.count === undefined) out.rate = Math.round(num(l.rate, 1, 300, 30));
  else out.count = Math.round(num(l.count, 1, 200, 24));
  out.life = r3(num(l.life ?? l.lifetime, 0.1, 4, 0.8));
  out.speed = r3(num(l.speed, 0, 30, 3));
  out.spread = r3(num(l.spread, 0, 1, 0.5));
  out.radius = r3(num(l.radius, 0, 8, 0.3));
  let size = l.size;
  if (typeof size === 'number' || typeof size === 'string') size = [size, num(size, 0.01, 4, 0.2) * 0.5];
  out.size = Array.isArray(size) ? [r3(num(size[0], 0.01, 4, 0.2)), r3(num(size[1], 0, 4, 0.1))] : [0.2, 0.1];
  const cols = Array.isArray(l.colors) ? l.colors : (l.color ? [l.color] : ['c1', 'c2']);
  out.colors = cols.slice(0, 3).map((c, i) => colorRef(c, i === 0 ? 'c1' : 'c2'));
  if (!out.colors.length) out.colors = ['c1'];
  out.alpha = r3(num(l.alpha, 0.05, 1, 1));
  out.fade = pick(l.fade, FADES, 'linear');
  out.gravity = r3(num(l.gravity, -20, 20, 0));
  out.drag = r3(num(l.drag, 0, 10, 1));
  out.turbulence = r3(num(l.turbulence, 0, 5, 0));
  out.spin = r3(num(l.spin, -20, 20, 0));
  out.glow = r3(num(l.glow, 0, 8, 1.5));
  out.blend = pick(l.blend, BLENDS, ['smoke', 'mist', 'dust', 'ash', 'leaf', 'feather', 'petal'].includes(kind) ? 'alpha' : 'add');
  out.orient = pick(l.orient, ORIENTS, 'auto');
  if (l.duration !== undefined) out.duration = r3(num(l.duration, 0.1, 15, 1));
  if (l.light) {
    const li = typeof l.light === 'object' ? l.light : {};
    out.light = { energy: r3(num(li.energy, 0.2, 8, 2)), range: r3(num(li.range, 1, 20, 6)) };
  }
  return out;
}

export function normPart(p) {
  if (!p || typeof p !== 'object' || Array.isArray(p)) return null;
  const prim = pick(p.prim, PRIMS, null);
  if (!prim) return null;
  const out = {
    prim,
    pos: vec3(p.pos, -3, 3, [0, 0, 0]),
    rot: vec3(p.rot, -360, 360, [0, 0, 0]),
    scale: Array.isArray(p.scale) ? vec3(p.scale, 0.05, 4, [1, 1, 1]) : r3(num(p.scale, 0.05, 4, 1)),
    color: colorRef(p.color, 'c1'),
    material: pick(p.material, MATERIALS, 'core'),
  };
  if (Array.isArray(p.spin)) out.spin = vec3(p.spin, -10, 10, [0, 0, 0]);
  else if (p.spin !== undefined) out.spin = r3(num(p.spin, -10, 10, 0));
  if (p.pulse !== undefined) out.pulse = r3(num(p.pulse, 0, 1, 0));
  return out;
}

// Returns only the extension fields (layers, surface, form) of a vfx object, cleaned.
// Merge the result into the normalized vfx: Object.assign(vfx, normVfxExt(raw.vfx)).
export function normVfxExt(vfx) {
  const v = vfx && typeof vfx === 'object' && !Array.isArray(vfx) ? vfx : {};
  const out = {};
  if (Array.isArray(v.layers)) {
    const layers = v.layers.slice(0, MAX_LAYERS * 2).map(normLayer).filter(Boolean).slice(0, MAX_LAYERS);
    if (layers.length) out.layers = layers;
  }
  const surface = normSurface(v.surface);
  if (surface) out.surface = surface;
  if (Array.isArray(v.form)) {
    const form = v.form.slice(0, MAX_PARTS * 2).map(normPart).filter(Boolean).slice(0, MAX_PARTS);
    if (form.length) out.form = form;
  }
  return out;
}

// Spell-level "sound": short sound-designer prompts for generated sounds. Returns null when empty.
export function normSound(s) {
  if (!s || typeof s !== 'object' || Array.isArray(s)) return null;
  const out = {};
  for (const k of SOUND_KINDS) {
    if (typeof s[k] !== 'string') continue;
    // printable text only, no control characters, collapsed spaces
    const t = s[k].replace(/[\u0000-\u001f\u007f<>{}]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 160);
    if (t.length >= 3) out[k] = t;
  }
  return Object.keys(out).length ? out : null;
}

// Convenience for normalizeSpell(): copies the cleaned extension fields from the raw spell onto the
// normalized one (spell.vfx gets layers/surface/form, spell.sound the prompts).
export function applyLookExt(raw, spell) {
  if (!raw || typeof raw !== 'object' || !spell) return spell;
  const ext = normVfxExt(raw.vfx);
  if (Object.keys(ext).length) spell.vfx = Object.assign(spell.vfx || {}, ext);
  const sound = normSound(raw.sound);
  if (sound) spell.sound = sound;
  return spell;
}
