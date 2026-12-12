// Checks that the spell validator turns any input (garbage, huge numbers, deep nesting)
// into a safe, balanced spell. Run: npm test
import assert from 'node:assert/strict';
import { normalizeSpell, normalizeIncantation, normalizeEnchant, POWER_CAP } from '../public/js/spell-schema.js';
import { fallbackSpell } from '../server/fallback.js';
import { PRESETS } from '../public/js/presets.js';

let n = 0;
const test = (name, fn) => { fn(); n++; console.log(`ok - ${name}`); };

test('garbage input gives a default projectile', () => {
  for (const raw of [null, 42, 'x', [], { effects: 'nope' }, { effects: [{ type: 'teleport-everyone' }] }]) {
    const s = normalizeSpell(raw, 'blah');
    assert.equal(s.effects.length, 1);
    assert.equal(s.effects[0].type, 'projectile');
    assert.ok(s.manaCost >= 5 && s.manaCost <= 100);
  }
});

test('numbers are clamped and power is capped', () => {
  const s = normalizeSpell({
    name: 'x'.repeat(200), colors: ['red', '#00FF00'],
    effects: [{ type: 'projectile', count: 9999, damage: 1e9, speed: -5, homing: 7, onHit: [{ type: 'explosion', radius: 1e6, damage: 1e6 }] }],
  });
  const p = s.effects[0];
  assert.equal(s.name.length, 40);
  assert.equal(s.colors[1], '#00ff00');
  assert.equal(p.count, 24);
  assert.ok(p.damage <= 60 && p.speed >= 3 && p.homing <= 1);
  assert.ok(p.onHit[0].radius <= 14);
  assert.ok(s.power <= POWER_CAP * 1.2, `power ${s.power}`);
  assert.equal(s.manaCost, 100);
});

test('nesting is limited to 3 levels', () => {
  let e = { type: 'explosion' };
  for (let i = 0; i < 10; i++) e = { type: 'projectile', onHit: [e] };
  const s = normalizeSpell({ effects: [e] });
  let depth = 0, cur = s.effects[0];
  while (cur) { depth++; cur = cur.onHit && cur.onHit[0]; }
  assert.ok(depth <= 3, `depth ${depth}`);
});

test('every effect type normalizes', () => {
  const types = ['projectile', 'beam', 'explosion', 'zone', 'chain', 'rain', 'wall', 'summon', 'heal', 'shield', 'blink', 'buff'];
  const s = normalizeSpell({ effects: types.map((type) => ({ type })) });
  assert.equal(s.effects.length, 6); // max 6 effects per list
  const s2 = normalizeSpell({ effects: types.slice(6).map((type) => ({ type })) });
  assert.deepEqual(s2.effects.map((e) => e.type), types.slice(6));
});

test('incantation keys are normalized', () => {
  assert.equal(normalizeIncantation('  FIREBALL!!  '), 'fireball');
  assert.equal(normalizeIncantation('Ice, ice... baby'), 'ice ice baby');
});

test('fallback and presets are valid spells', () => {
  for (const words of ['fire storm', 'heal me', 'zzz']) {
    const s = normalizeSpell(fallbackSpell(words), words);
    assert.ok(s.effects.length >= 1);
    // a short Latin name (noun + genitive), never the spoken English words
    assert.match(s.name, /^[A-Z][a-z]+ [A-Z][a-z]+$/);
    assert.ok(!s.name.toLowerCase().includes(words.split(' ')[0]), s.name);
  }
  assert.ok(Object.keys(PRESETS).length >= 10);
  for (const p of Object.values(PRESETS)) assert.match(p.name, /^[A-Z][a-z]+( [A-Z][a-z]+)?$/);
});

test('enchantments are clamped and statuses are short', () => {
  const en = normalizeEnchant({
    name: 'Doom', bonusDamage: 999, passive: { stat: 'speed', amount: 9 },
    onHit: [{ type: 'explosion', damage: 1e6, radius: 1e6, status: { type: 'freeze', duration: 60, strength: 1 } }, { type: 'chain' }, { type: 'zone' }, { type: 'beam' }],
    onSwing: [{ type: 'projectile', count: 99, damage: 999 }],
  }, 'enchant my sword with doom');
  assert.equal(en.kind, 'enchant');
  assert.ok(en.bonusDamage <= 15);
  assert.ok(en.onHit.length <= 3);
  assert.ok(en.onHit[0].status.duration <= 0.7, `freeze ${en.onHit[0].status.duration}`);
  assert.ok(en.passive.amount <= 0.4);
  assert.ok(en.swingMana > 0 && en.swingMana <= 25);
});

test('look fields are clamped and defaulted', () => {
  const s = normalizeSpell({
    vfx: { core: 'crystal', impact: 'geyser', accent: '#ABCDEF', density: 9, trailLength: -3, glow: '1.5', charge: 4, sky: 'bogus' },
    effects: [{ type: 'projectile', core: 'void', impact: 'nope', onHit: [{ type: 'explosion', impact: 'implode' }] }],
  });
  assert.deepEqual(s.vfx, { intensity: 1, trail: 'auto', sky: 'none', sfx: 'auto', core: 'crystal', impact: 'geyser',
    density: 2, trailLength: 0.3, glow: 1.5, accent: '#abcdef', charge: 1 });
  assert.equal(s.effects[0].core, 'void');
  assert.equal(s.effects[0].impact, undefined);
  assert.equal(s.effects[0].onHit[0].impact, 'implode');
  const d = normalizeSpell({ vfx: { accent: 'red' } });
  assert.equal(d.vfx.accent, undefined);
  assert.equal(d.vfx.charge, undefined);
  assert.equal(d.vfx.core, 'auto');
});

test('light effects are clamped', () => {
  const s = normalizeSpell({ effects: [{ type: 'light', at: 'follow', kind: 'spot', radius: 999, energy: -1, duration: 1e5, blind: 3, shadows: 'yes' },
    { type: 'light', at: 'nowhere', kind: 'sun' }] });
  const [a, b] = s.effects;
  assert.deepEqual([a.at, a.kind, a.radius, a.energy, a.duration, a.blind, a.shadows], ['follow', 'spot', 40, 0.2, 120, 1, false]);
  assert.deepEqual([b.at, b.kind, b.radius, b.flicker, b.pulse], ['aim', 'orb', 10, 0.2, 0]);
});

test('barrier, support, illusion and morph are clamped', () => {
  const s = normalizeSpell({ effects: [
    { type: 'barrier', shape: 'ward', hp: 1e6, radius: -3, absorb: 'yes', blocks: 'friends' },
    { type: 'support', kind: 'aura', amount: 900, stat: 'flying' },
    { type: 'illusion', kind: 'army', count: 99, duration: 0 },
    { type: 'morph', parts: [' WINGS ', 'claws', 'claws', 'gills', 'horns', 'tentacles'], duration: 999, material: 'jelly' },
    { type: 'summon', kind: 'creature', creature: 'Dragon', count: 6, level: 2, duration: 60 },
  ] });
  const [b, su, il, m, c] = s.effects;
  assert.deepEqual([b.shape, b.at, b.hp, b.radius, b.absorb, b.blocks], ['ward', 'aim', 400, 1.5, false, 'enemy']);
  assert.deepEqual([su.kind, su.target, su.amount, su.stat, su.duration], ['aura', 'allies', 60, 'regen', 8]);
  assert.deepEqual([il.kind, il.count, il.duration], ['army', 12, 2]);
  assert.deepEqual([m.parts, m.duration, m.material], [['wings', 'claws', 'horns'], 60, 'solid']);
  assert.deepEqual([c.kind, c.creature, c.count, c.level], ['creature', 'skeleton', 6, 2]);
  assert.ok(c.count * c.level * c.duration <= 151, 'creature budget');
  assert.ok(s.manaCost <= 100 && s.power > 100);
});

test('garbage enchantment gives a safe default', () => {
  for (const raw of [null, 'x', { onHit: 'no' }]) {
    const en = normalizeEnchant(raw, 'enchant it');
    assert.equal(en.kind, 'enchant');
    assert.ok(Array.isArray(en.onHit) && Array.isArray(en.onSwing));
    assert.ok(en.colors.length === 2);
  }
});

console.log(`\n${n} tests passed`);
