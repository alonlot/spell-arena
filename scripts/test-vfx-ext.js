// Tests for the custom-look validators (surface formulas, particle layers, shapes, sound prompts).
// Run: node scripts/test-vfx-ext.js
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { validateExpr, normSurface, MAX_LEN } from '../public/js/vfx-surface.js';
import { normVfxExt, normSound, applyLookExt, normLayer, normPart } from '../public/js/vfx-ext.js';
import { VFX_EXT_DOCS, VFX_EXT_EXAMPLE } from '../server/prompt_vfx.js';
import { SYSTEM_PROMPT } from '../server/prompt.js';
import { normalizeSpell } from '../public/js/spell-schema.js';

let n = 0;
const test = (name, fn) => { fn(); n++; console.log(`ok - ${name}`); };
const cases = JSON.parse(fs.readFileSync(new URL('./vfx-surface-cases.json', import.meta.url), 'utf8'));

test('valid expressions pass', () => {
  for (const [slot, src] of cases.valid) {
    const r = validateExpr(src, slot);
    assert.ok(r.ok, `${slot}: ${src} -> ${r.error}`);
  }
});

test('invalid and malicious expressions are rejected', () => {
  for (const [slot, src] of cases.invalid) {
    const r = validateExpr(src, slot);
    assert.ok(!r.ok, `should reject ${slot}: ${src.slice(0, 80)}`);
    assert.equal(typeof r.error, 'string');
  }
});

test('hostile inputs never throw', () => {
  const weird = [null, undefined, 42, {}, [], 'x'.repeat(MAX_LEN + 1), '('.repeat(5000), 'sin('.repeat(2000),
    '\u0000c1', 'c1‮', 'ｃ1', 'c1\\n', '0x1F', '1e3', '1.2.3', '..5', 'c1..x', 'vec3(c1)'];
  for (const w of weird) {
    const r = validateExpr(w, 'color');
    assert.equal(typeof r.ok, 'boolean');
  }
  assert.equal(validateExpr('vec2(c1)', 'color').ok, false);
  assert.equal(validateExpr('vec3(c1)', 'color').ok, true);
  assert.equal(validateExpr('1.2.3', 'glow').ok, false);
});

test('normSurface keeps valid slots and drops the rest', () => {
  assert.equal(normSurface(null), null);
  assert.deepEqual(normSurface('c1'), { color: 'c1' });   // a lone formula is the color
  assert.equal(normSurface('evil(1)'), null);
  assert.equal(normSurface({ color: 'evil()' }), null);
  const s = normSurface({ color: 'mix(c1, c2, noise(p * 4.0))', alpha: 'uv', glow: 2, distort: 'x', junk: 'c1' });
  assert.deepEqual(s, { color: 'mix(c1, c2, noise(p * 4.0))', glow: '2' });
});

test('layers are clamped and repaired', () => {
  const l = normLayer({ phase: 'FLIGHT', kind: 'ember', motion: 'nope', rate: 1e6, life: -3, size: 99, colors: ['#ABC', 'red', 'c3', 'c1'], light: true, spin: 'x' });
  assert.equal(l.phase, 'flight');
  assert.equal(l.motion, 'burst');
  assert.equal(l.rate, 300);
  assert.equal(l.life, 0.1);
  assert.deepEqual(l.size, [4, 2]);
  assert.deepEqual(l.colors, ['#aabbcc', 'c2', 'c3']);
  assert.deepEqual(l.light, { energy: 2, range: 6 });
  assert.equal(l.spin, 0);
  assert.equal(normLayer({ kind: 'laser' }), null);
  const v = normVfxExt({ layers: Array.from({ length: 30 }, () => ({ kind: 'spark' })) });
  assert.equal(v.layers.length, 8);
});

test('form parts are clamped', () => {
  const p = normPart({ prim: 'Skull', pos: [99, 'a', -99], rot: [720], scale: [0, 9, 1], color: 'blue', material: 'gold', spin: [1, 50, -50] });
  assert.deepEqual(p.pos, [3, 0, -3]);
  assert.deepEqual(p.rot, [360, 0, 0]);
  assert.deepEqual(p.scale, [0.05, 4, 1]);
  assert.equal(p.color, 'c1');
  assert.equal(p.material, 'core');
  assert.deepEqual(p.spin, [1, 10, -10]);
  assert.equal(normPart({ prim: 'dragon' }), null);
  const v = normVfxExt({ form: Array.from({ length: 20 }, () => ({ prim: 'sphere' })) });
  assert.equal(v.form.length, 8);
});

test('sound prompts are cleaned', () => {
  assert.equal(normSound(null), null);
  assert.equal(normSound({ cast: 'ab' }), null);
  const s = normSound({ cast: '  big\u0000 <b>whoosh</b>  ', impact: 'x'.repeat(500), flight: 3, extra: 'no' });
  assert.equal(s.cast, 'big b whoosh /b');
  assert.equal(s.impact.length, 160);
  assert.equal(s.flight, undefined);
});

test('prompt text is compact and its example is fully valid', () => {
  assert.ok(VFX_EXT_DOCS.length < 3600, `docs are ${VFX_EXT_DOCS.length} chars`);
  assert.ok(SYSTEM_PROMPT.length < 12500, `system prompt is ${SYSTEM_PROMPT.length} chars`);
  const json = JSON.parse(VFX_EXT_EXAMPLE.slice(VFX_EXT_EXAMPLE.indexOf('{')));
  const spell = applyLookExt(json, { vfx: {} });
  assert.equal(spell.vfx.layers.length, json.vfx.layers.length);
  assert.equal(spell.vfx.form.length, json.vfx.form.length);
  assert.deepEqual(Object.keys(spell.vfx.surface), Object.keys(json.vfx.surface));
  assert.deepEqual(spell.sound, json.sound);
  for (const l of json.vfx.layers) assert.equal(normLayer(l).kind, l.kind);
});

test('normalizeSpell keeps the custom look, per-effect looks and sounds', () => {
  const json = JSON.parse(VFX_EXT_EXAMPLE.slice(VFX_EXT_EXAMPLE.indexOf('{')));
  json.effects[0].onHit[0].vfx = { layers: [{ phase: 'linger', kind: 'mist', rate: 20 }], junk: 1, core: 'void' };
  json.effects[0].vfx = { nothing: true };
  const s = normalizeSpell(json, 'x');
  assert.equal(s.vfx.layers.length, json.vfx.layers.length);
  assert.equal(s.vfx.form.length, json.vfx.form.length);
  assert.equal(s.vfx.accent, '#f0ff9a');
  assert.equal(s.vfx.core, 'soft');
  assert.deepEqual(Object.keys(s.vfx.surface).sort(), ['color', 'distort', 'glow']);
  assert.deepEqual(s.sound, json.sound);
  assert.equal(s.effects[0].vfx, undefined);
  assert.deepEqual(Object.keys(s.effects[0].onHit[0].vfx), ['layers']);
  const bad = normalizeSpell({ vfx: { surface: { color: 'evil(1)' }, layers: 'x', form: [{ prim: 'dragon' }] }, sound: 5 });
  assert.equal(bad.vfx.surface, undefined);
  assert.equal(bad.vfx.layers, undefined);
  assert.equal(bad.vfx.form, undefined);
  assert.equal(bad.sound, undefined);
});

console.log(`\n${n} tests passed`);
