import { normalizeSpell, normalizeEnchant, EFFECT_TYPES, STATUS_TYPES } from '../../../public/js/spell-schema.js';
import fs from 'node:fs';
let seed = 7; const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
const rv = () => { const r = rnd(); if (r < 0.1) return 'x'; if (r < 0.15) return null; if (r < 0.2) return true; if (r<0.25) return String(Math.round(rnd()*50)); return Math.round((rnd() * 400 - 100) * 100) / 100; };
const keys = ['count','spread','speed','size','damage','gravity','homing','bounces','lifetime','knockback','duration','range','width','dps','radius','heal','pull','lift','jumps','length','height','thickness','hp','interval','amount','distance','delay','repeat'];
function eff(d) { const e = { type: rnd() < 0.95 ? EFFECT_TYPES[Math.floor(rnd()*EFFECT_TYPES.length)] : 'bogus' };
  for (const k of keys) if (rnd() < 0.5) e[k] = rv();
  if (rnd() < 0.3) e.status = { type: STATUS_TYPES[Math.floor(rnd()*9)], duration: rv(), strength: rv() };
  if (rnd() < 0.3) e.pierce = rnd() < 0.5; if (rnd() < 0.2) e.style = 'FIRE'; if (rnd()<0.2) e.kind = rnd()<0.5?'orbiter':'turret';
  if (rnd()<0.3) e.at = rnd()<0.5?'self':'aim'; if (rnd()<0.2) e.color = '#AbCdEf';
  if (d < 4) for (const k of ['onHit','onExpire','fire']) if (rnd() < 0.3) e[k] = Array.from({length: 1+Math.floor(rnd()*3)}, () => eff(d+1));
  return e; }
const ins = [], outs = [];
for (let i = 0; i < 300; i++) {
  const s = { name: 'S' + i, element: rnd()<0.5?'Fire':'nope', manaCost: rv(), cooldown: rv(), colors: ['#112233', 'bad'], vfx: { intensity: rv(), trail: 'sparks' },
    effects: Array.from({length: Math.floor(rnd()*8)}, () => eff(1)), onHit: Array.from({length: Math.floor(rnd()*4)}, () => eff(2)), onSwing: Array.from({length: Math.floor(rnd()*3)}, () => eff(2)), bonusDamage: rv(), passive: {stat:'speed', amount: rv()} };
  const kind = i % 3 === 0 ? 'enchant' : 'spell';
  ins.push({ kind, s }); outs.push(kind === 'enchant' ? normalizeEnchant(s, '') : normalizeSpell(s, ''));
}
const dir = process.argv[2];
fs.writeFileSync(dir + '/in.json', JSON.stringify(ins)); fs.writeFileSync(dir + '/js.json', JSON.stringify(outs));
