import { normalizeSpell, normalizeEnchant, EFFECT_TYPES, STATUS_TYPES, CORES, IMPACTS, LIGHT_KINDS, CREATURES, BARRIER_SHAPES, SUPPORT_KINDS, SUPPORT_TARGETS, ILLUSION_KINDS, MORPH_PARTS, BUFF_STATS, GRAB_TARGETS, GRAB_MODES } from '../../../public/js/spell-schema.js';
import { PARTICLE_KINDS, PHASES, MOTIONS, PRIMS } from '../../../public/js/vfx-ext.js';
import fs from 'node:fs';
// mulberry32: a small seeded generator without the strong step-to-step correlation of a plain LCG
let seed = 7; const rnd = () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const rv = () => { const r = rnd(); if (r < 0.1) return 'x'; if (r < 0.15) return null; if (r < 0.2) return true; if (r<0.25) return String(Math.round(rnd()*50)); return Math.round((rnd() * 400 - 100) * 100) / 100; };
const small = () => { const r = rnd(); if (r < 0.1) return 'x'; if (r < 0.15) return null; if (r < 0.2) return String(Math.round(rnd()*5)); return Math.round((rnd() * 12 - 4) * 1000) / 1000; };
const one = (list) => list[Math.floor(rnd() * list.length)];
const maybeBad = (list) => (rnd() < 0.15 ? 'bogus' : rnd() < 0.1 ? one(list).toUpperCase() + ' ' : one(list));
const cases = JSON.parse(fs.readFileSync(new URL('../../../scripts/vfx-surface-cases.json', import.meta.url), 'utf8'));
const colorRefs = ['c1', 'c2', 'c3', '#AbCdEf', '#abc', 'red', 7, null, '#12345g', ' C2 '];
const keys = ['level','count','spread','speed','size','damage','gravity','homing','bounces','lifetime','knockback','duration','range','width','dps','radius','heal','pull','lift','jumps','length','height','thickness','hp','interval','amount','distance','delay','repeat','energy','flicker','pulse','blind','force','strength'];
function layer() {
  const l = { kind: maybeBad(PARTICLE_KINDS) };
  if (rnd() < 0.8) l.phase = maybeBad(PHASES);
  if (rnd() < 0.7) l.motion = maybeBad(MOTIONS);
  for (const k of ['count', 'rate', 'life', 'lifetime', 'speed', 'spread', 'radius', 'alpha', 'gravity', 'drag', 'turbulence', 'spin', 'glow', 'duration']) if (rnd() < 0.35) l[k] = k === 'rate' || k === 'count' ? rv() : small();
  const r = rnd();
  if (r < 0.3) l.size = [small(), small()]; else if (r < 0.4) l.size = small(); else if (r < 0.45) l.size = [small()];
  if (rnd() < 0.6) l.colors = Array.from({ length: Math.floor(rnd() * 5) }, () => one(colorRefs)); else if (rnd() < 0.3) l.color = one(colorRefs);
  if (rnd() < 0.3) l.fade = maybeBad(['linear', 'late', 'in_out', 'flicker', 'pulse']);
  if (rnd() < 0.3) l.blend = maybeBad(['add', 'alpha']);
  if (rnd() < 0.2) l.orient = maybeBad(['auto', 'billboard', 'tumble', 'streak']);
  if (rnd() < 0.25) l.light = rnd() < 0.3 ? true : { energy: small(), range: rv() };
  return rnd() < 0.05 ? 'junk' : l;
}
function part() {
  const p = { prim: maybeBad(PRIMS) };
  if (rnd() < 0.5) p.pos = [small(), small(), small()].slice(0, 1 + Math.floor(rnd() * 3));
  if (rnd() < 0.4) p.rot = [rv(), rv(), rv()];
  if (rnd() < 0.5) p.scale = rnd() < 0.5 ? small() : [small(), small(), small()];
  if (rnd() < 0.5) p.color = one(colorRefs);
  if (rnd() < 0.5) p.material = maybeBad(['core', 'solid', 'glass', 'metal', 'stone']);
  if (rnd() < 0.3) p.spin = rnd() < 0.5 ? small() : [small(), rv(), small()];
  if (rnd() < 0.2) p.pulse = small();
  return p;
}
function surface() {
  const s = {};
  for (const slot of ['color', 'alpha', 'glow', 'distort']) {
    const r = rnd();
    if (r < 0.35) s[slot] = one(cases.valid)[1];
    else if (r < 0.5) s[slot] = one(cases.invalid)[1];
    else if (r < 0.6) s[slot] = one([2, 2.5, -3, 0.25, 20000]);
  }
  return s;
}
function ext(v) {
  if (rnd() < 0.5) v.layers = Array.from({ length: Math.floor(rnd() * 12) }, layer);
  if (rnd() < 0.5) v.surface = rnd() < 0.1 ? 'c1' : surface();
  if (rnd() < 0.4) v.form = Array.from({ length: Math.floor(rnd() * 11) }, part);
  return v;
}
function eff(d) { const e = { type: rnd() < 0.95 ? EFFECT_TYPES[Math.floor(rnd()*EFFECT_TYPES.length)] : 'bogus' };
  for (const k of keys) if (rnd() < 0.5) e[k] = rv();
  if (rnd() < 0.3) e.status = { type: STATUS_TYPES[Math.floor(rnd()*9)], duration: rv(), strength: rv() };
  if (rnd() < 0.3) e.pierce = rnd() < 0.5; if (rnd() < 0.2) e.style = 'FIRE'; if (rnd()<0.2) e.kind = rnd()<0.5?'orbiter':'turret';
  if (e.type === 'light' && rnd() < 0.6) e.kind = maybeBad(LIGHT_KINDS);
  if (e.type === 'summon' && rnd() < 0.4) { e.kind = 'creature'; if (rnd() < 0.8) e.creature = maybeBad(CREATURES); }
  if (e.type === 'barrier') { if (rnd() < 0.7) e.shape = maybeBad(BARRIER_SHAPES); if (rnd() < 0.5) e.at = maybeBad(['self', 'aim', 'ally']);
    if (rnd() < 0.5) e.blocks = maybeBad(['enemy', 'all']); if (rnd() < 0.5) e.absorb = rnd() < 0.6 ? true : 'yes'; }
  if (e.type === 'support') { if (rnd() < 0.8) e.kind = maybeBad(SUPPORT_KINDS); if (rnd() < 0.6) e.target = maybeBad(SUPPORT_TARGETS); if (rnd() < 0.4) e.stat = maybeBad(BUFF_STATS); }
  if (e.type === 'illusion' && rnd() < 0.85) e.kind = maybeBad(ILLUSION_KINDS);
  if (e.type === 'grab') { if (rnd() < 0.8) e.mode = maybeBad(GRAB_MODES); if (rnd() < 0.7) e.target = maybeBad(GRAB_TARGETS);
    if (rnd() < 0.3) e.strength = small(); if (rnd() < 0.2) e.force = rnd() < 0.5 ? 'strong' : -3; }
  if (e.type === 'morph') { const r = rnd(); e.parts = r < 0.1 ? maybeBad(MORPH_PARTS) : r < 0.15 ? 7 : Array.from({ length: Math.floor(rnd() * 6) }, () => rnd() < 0.1 ? ' Wings ' : maybeBad(MORPH_PARTS));
    if (rnd() < 0.5) e.material = maybeBad(['core', 'solid', 'glass', 'metal', 'stone']); }
  if (rnd() < 0.15) e.shadows = rnd() < 0.5;
  if (rnd()<0.3) e.at = rnd()<0.4?'self':rnd()<0.5?'aim':'follow'; if (rnd()<0.2) e.color = '#AbCdEf';
  if (rnd() < 0.2) e.core = maybeBad(CORES); if (rnd() < 0.2) e.impact = maybeBad(IMPACTS);
  if (rnd() < 0.2) e.vfx = rnd() < 0.2 ? { junk: 1 } : ext({});
  if (d < 4) for (const k of ['onHit','onExpire','fire']) if (rnd() < 0.3) e[k] = Array.from({length: 1+Math.floor(rnd()*3)}, () => eff(d+1));
  return e; }
function vfx() {
  const v = { intensity: rv(), trail: 'sparks' };
  for (const k of ['density', 'trailLength', 'glow', 'charge']) if (rnd() < 0.4) v[k] = small();
  if (rnd() < 0.4) v.core = maybeBad(CORES);
  if (rnd() < 0.4) v.impact = maybeBad(IMPACTS);
  if (rnd() < 0.3) v.sky = maybeBad(['none', 'darken', 'storm', 'blood', 'golden']);
  if (rnd() < 0.4) v.accent = one(['#FFaa00', ' #00ff00 ', '#abc', 'blue', '#-12345', 5]);
  if (rnd() < 0.2) v.extra = 'zzz';
  return ext(v);
}
function sound() {
  if (rnd() < 0.4) return undefined;
  if (rnd() < 0.1) return 'boom';
  const s = {};
  for (const k of ['cast', 'impact', 'flight', 'other']) if (rnd() < 0.6) s[k] = one(['big whoosh', '  low\u0001 <b>rumble</b>  of {stone}  ', 'ab', 'x'.repeat(200), 5, '   ', 'crackling\tfire\nand smoke']);
  return s;
}
// cast_anim (CASTFX): good, partial and hostile values
const CAST_STYLES = ['thrust', 'sweep', 'overhead', 'circle', 'raise', 'slam', 'twirl', 'push', 'pull', 'channel'];
function castPart(fields) { if (rnd() < 0.1) return one(['x', 5, null, [1, 2]]); const o = {}; for (const f of fields) if (rnd() < 0.7) o[f] = small(); return o; }
function castAnim() {
  const r = rnd();
  if (r < 0.25) return undefined;
  if (r < 0.3) return one(['slam', 7, null, [], true]);
  const c = {};
  if (rnd() < 0.9) c.style = rnd() < 0.1 ? 'moonwalk' : rnd() < 0.1 ? ' ' + one(CAST_STYLES).toUpperCase() + ' ' : one(CAST_STYLES);
  if (rnd() < 0.6) c.duration = rnd() < 0.5 ? small() : rv();
  if (rnd() < 0.6) c.keys = rnd() < 0.05 ? 'keys' : Array.from({ length: Math.floor(rnd() * 9) }, () => {
    if (rnd() < 0.08) return one(['k', 3, null]);
    const k = {};
    if (rnd() < 0.9) k.t = rnd() < 0.8 ? Math.round(rnd() * 1000) / 1000 : small();
    if (rnd() < 0.7) k.arm = castPart(['pitch', 'yaw', 'roll']);
    if (rnd() < 0.7) k.staff = castPart(['pitch', 'yaw', 'roll']);
    if (rnd() < 0.7) k.body = castPart(['lean', 'twist']);
    if (rnd() < 0.6) k.ease = maybeBad(['in', 'out', 'inout', 'linear']);
    return k;
  });
  return c;
}
const ins = [], outs = [];
const N = Number(process.env.SPELL_RULES_N) || 300;
if (process.env.SPELL_RULES_SEED) seed = Number(process.env.SPELL_RULES_SEED);
for (let i = 0; i < N; i++) {
  const s = { name: 'S' + i, element: rnd()<0.5?'Fire':'nope', manaCost: rv(), cooldown: rv(), colors: ['#112233', 'bad'], vfx: vfx(), sound: sound(),
    cast_anim: castAnim(), effects: Array.from({length: Math.floor(rnd()*8)}, () => eff(1)), onHit: Array.from({length: Math.floor(rnd()*4)}, () => eff(2)), onSwing: Array.from({length: Math.floor(rnd()*3)}, () => eff(2)), bonusDamage: rv(), passive: {stat:'speed', amount: rv()} };
  const kind = i % 3 === 0 ? 'enchant' : 'spell';
  const raw = JSON.parse(JSON.stringify(s));
  ins.push({ kind, s: raw }); outs.push(kind === 'enchant' ? normalizeEnchant(raw, '') : normalizeSpell(raw, ''));
}
const dir = process.argv[2];
fs.writeFileSync(dir + '/in.json', JSON.stringify(ins)); fs.writeFileSync(dir + '/js.json', JSON.stringify(outs));
