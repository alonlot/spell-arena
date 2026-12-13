// Checks that the spell validator turns any input (garbage, huge numbers, deep nesting)
// into a safe, balanced spell. Run: npm test
import assert from 'node:assert/strict';
import { normalizeSpell, normalizeIncantation, normalizeEnchant, POWER_CAP, normCastAnim, castStyleFor, CAST_STYLES, grabCooldown, CREATURES } from '../public/js/spell-schema.js';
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

// ---------- cast_anim (CASTFX)
test('cast_anim: a good one is kept, keys clamped and sorted', () => {
  const s = normalizeSpell({ element: 'fire', effects: [{ type: 'projectile' }], cast_anim: {
    style: ' Slam ', duration: 0.9, keys: [
      { t: 0.6, arm: { pitch: -0.5 }, staff: { pitch: 1.1 }, body: { lean: 0.3 }, ease: 'in' },
      { t: 0.3, arm: { pitch: 1.4, yaw: 0.2, roll: 0 }, staff: { pitch: -0.8, yaw: 0, roll: 0 }, body: { lean: -0.2, twist: 0.1 }, ease: 'out' },
    ] } });
  const c = s.cast_anim;
  assert.equal(c.style, 'slam');
  assert.equal(c.duration, 0.9);
  assert.deepEqual(c.keys.map((k) => k.t), [0.3, 0.6]);
  assert.deepEqual(c.keys[0].arm, { pitch: 1.4, yaw: 0.2, roll: 0 });
  assert.deepEqual(c.keys[1].arm, { pitch: -0.5, yaw: 0, roll: 0 });
  assert.deepEqual(c.keys[1].body, { lean: 0.3, twist: 0 });
  assert.equal(c.keys[1].ease, 'in');
});

test('cast_anim: style alone is enough; missing means none', () => {
  assert.deepEqual(normalizeSpell({ cast_anim: { style: 'twirl' } }).cast_anim, { style: 'twirl', duration: 0.9 });
  assert.equal(normalizeSpell({}).cast_anim, undefined);
  assert.equal(normalizeSpell({ cast_anim: null }).cast_anim, undefined);
  assert.equal(normCastAnim(undefined), null);
});

test('cast_anim: hostile values are clamped or dropped', () => {
  for (const bad of ['slam', 7, [], { style: 'moonwalk' }, { style: 3 }, { keys: [{ t: 0.5 }] }]) {
    assert.equal(normalizeSpell({ cast_anim: bad }).cast_anim, undefined, JSON.stringify(bad));
  }
  const keys = Array.from({ length: 20 }, (_, i) => ({ t: i % 2 ? 'x' : i / 20, arm: { pitch: 1e9, yaw: -1e9, roll: 'NaN' },
    staff: [1, 2, 3], body: { lean: -99, twist: 99, extra: 5 }, ease: 'bounce', evil: '<script>' }));
  keys.push('junk', null, { t: null }, { t: 2, arm: 'up' });
  const c = normCastAnim({ style: 'push', duration: 999, keys, more: { deep: true } });
  assert.equal(c.duration, 1.5);
  assert.equal(normCastAnim({ style: 'push', duration: -5 }).duration, 0.3);
  assert.equal(normCastAnim({ style: 'push', duration: 'soon' }).duration, 0.6);
  assert.ok(c.keys.length <= 6);
  for (const k of c.keys) {
    assert.deepEqual(Object.keys(k).sort(), ['arm', 'body', 'ease', 'staff', 't']);
    assert.deepEqual(k.arm, { pitch: 1.6, yaw: -1, roll: 0 });
    assert.deepEqual(k.staff, { pitch: 0, yaw: 0, roll: 0 });
    assert.deepEqual(k.body, { lean: -0.35, twist: 0.5 });
    assert.equal(k.ease, 'inout');
    assert.ok(k.t >= 0 && k.t <= 1);
  }
  assert.deepEqual(Object.keys(c).sort(), ['duration', 'keys', 'style']);
});

test('cast_anim: every spell of the offline forge gets a style', () => {
  for (const w of ['fireball', 'frost nova', 'lightning storm', 'heal me', 'summon skeletons', 'a beam of light', 'teleport', 'gibberish', 'wall of stone']) {
    const s = normalizeSpell(fallbackSpell(w), w);
    assert.ok(CAST_STYLES.includes(s.cast_anim.style), w);
  }
  assert.equal(castStyleFor({ element: 'arcane', effects: [{ type: 'beam' }] }), 'channel');
  assert.equal(castStyleFor({ element: 'fire', effects: [{ type: 'projectile' }] }), 'overhead');
  assert.equal(castStyleFor(null), 'thrust');
});

// ---------- SPELLS3: grab (telekinesis), element summons, reflect
test('grab: a good grab keeps its fields', () => {
  const s = normalizeSpell({ element: 'arcane', effects: [{ type: 'grab', target: 'item', mode: 'throw', range: 25, duration: 3, force: 30, strength: 0.9 }] });
  const g = s.effects[0];
  assert.equal(g.type, 'grab');
  assert.deepEqual([g.target, g.mode, g.range, g.duration, g.force, g.strength], ['item', 'throw', 25, 3, 30, 0.9]);
  // a full-strength throw is never cheap or fast: at least 1.5 + 0.9 * 2 + 1.5 s
  assert.ok(s.cooldown >= 4.8, `cooldown ${s.cooldown}`);
  assert.ok(s.manaCost >= 25, `mana ${s.manaCost}`);
  assert.ok(s.power > 0);
});

test('grab: missing fields get defaults that depend on the mode', () => {
  const [pull, hold, thr] = normalizeSpell({ effects: [{ type: 'grab' }, { type: 'grab', mode: 'hold' }, { type: 'grab', mode: 'throw' }] }).effects;
  assert.deepEqual([pull.target, pull.mode, pull.range, pull.duration, pull.force, pull.strength], ['auto', 'pull', 20, 2, 0, 0.6]);
  assert.equal(hold.force, 10);
  assert.equal(thr.force, 22);
  assert.ok(normalizeSpell({ effects: [{ type: 'grab' }] }).cooldown >= 2.7);
});

test('grab: hostile values are clamped or replaced', () => {
  const s = normalizeSpell({ effects: [{ type: 'grab', target: 'allies', mode: 'YEET', range: 1e9, duration: -4, force: 'max', strength: 50, damage: 1e6 }] });
  const g = s.effects[0];
  assert.deepEqual([g.target, g.mode, g.range, g.duration, g.force, g.strength], ['auto', 'pull', 30, 0.5, 0, 1]);
  assert.equal(g.damage, undefined, 'a grab has no damage field');
  const s2 = normalizeSpell({ effects: [{ type: 'grab', range: '7', strength: '0.05', mode: ['throw'] }] });
  assert.equal(s2.effects[0].range, 7);
  assert.equal(s2.effects[0].strength, 0.1);
  assert.equal(s2.effects[0].mode, 'pull');
  // Claude cannot buy a short cooldown for a grab
  assert.ok(normalizeSpell({ cooldown: 0.3, effects: [{ type: 'grab', mode: 'throw', strength: 1 }] }).cooldown >= 5);
  // a grab hidden in a projectile's onHit still sets the floor
  const nested = normalizeSpell({ cooldown: 0.3, effects: [{ type: 'projectile', onHit: [{ type: 'grab', mode: 'hold', strength: 1 }] }] });
  assert.ok(nested.cooldown >= 4.5, `nested cooldown ${nested.cooldown}`);
  assert.equal(grabCooldown([]), 0);
});

test('grab: weapon enchantments lose every grab', () => {
  const en = normalizeEnchant({ onHit: [{ type: 'grab' }, { type: 'explosion', radius: 2 }], onSwing: [{ type: 'projectile', onHit: [{ type: 'grab', mode: 'throw' }] }] });
  assert.deepEqual(en.onHit.map((e) => e.type), ['explosion']);
  assert.equal(en.onSwing[0].onHit.length, 0);
});

test('summon: the spirit creature and the element style', () => {
  assert.ok(CREATURES.includes('spirit'));
  const s = normalizeSpell({ element: 'fire', effects: [{ type: 'summon', kind: 'creature', creature: 'Spirit', count: 3, style: 'FIRE' }] });
  assert.equal(s.effects[0].creature, 'spirit');
  assert.equal(s.effects[0].style, 'fire');
  assert.equal(normalizeSpell({ effects: [{ type: 'summon', kind: 'creature', creature: 'fire spirit' }] }).effects[0].creature, 'skeleton');
});

test('shield reflect stays a plain bool', () => {
  assert.equal(normalizeSpell({ effects: [{ type: 'shield', reflect: 'yes' }] }).effects[0].reflect, false);
  assert.equal(normalizeSpell({ effects: [{ type: 'shield', reflect: true }] }).effects[0].reflect, true);
});

test('offline forge: grab words make a grab, fire spirits a fire summon', () => {
  const g = normalizeSpell(fallbackSpell('grab the weapon, player or flag I am looking at'));
  assert.equal(g.effects[0].type, 'grab');
  assert.equal(normalizeSpell(fallbackSpell('telekinesis: hurl that wolf')).effects[0].mode, 'throw');
  const f = normalizeSpell(fallbackSpell('spawn fire spirits to fight for me'));
  assert.deepEqual([f.effects[0].type, f.effects[0].creature, f.effects[0].style], ['summon', 'spirit', 'fire']);
  assert.equal(normalizeSpell(fallbackSpell('a black hole that pulls them in')).effects[0].type, 'zone');
  assert.ok(CAST_STYLES.includes(g.cast_anim.style));
  assert.equal(castStyleFor({ effects: [{ type: 'grab', mode: 'throw' }] }), 'sweep');
});

console.log(`\n${n} tests passed`);
