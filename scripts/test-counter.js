// Tests the Archivist's counter-spells (server/counter.js): the prompt, cleaning (banned kinds, the power
// cap), the cache, errors, the route's answers; then POST /api/counter on a real server.js with a fake
// claude. Run: node scripts/test-counter.js
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Counter, handleCounter, cleanAsk, counterPrompt, cleanCounter } from '../server/counter.js';
import { makeLimits } from '../server/guard.js';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'counter-test-'));
let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`ok - ${name}`); };

const FIRE = { name: 'Pila Ignis', meaning: 'Ball of Fire', element: 'fire', effects: 'projectile 14 dmg, explosion r3.5, burn' };
const BEAM = { name: 'Radius Lucis', meaning: 'Beam of Light', element: 'holy', effects: 'beam 35 dps' };
const WARD = { name: 'Murus Aquae', meaning: 'Wall of Water', element: 'water', colors: ['#2f8cff', '#bfe6ff'], manaCost: 30, cooldown: 6,
  flavor: 'Fire? I have read about fire.', effects: [{ type: 'barrier', shape: 'bubble', at: 'self', radius: 3, duration: 8, hp: 160 }] };

function fakeForge() {
  return { offline: false, hasClaude: () => true, promptFiles: { spell: path.join(tmp, 'sys.txt') }, _slot: (fn) => fn() };
}

try {
  await test('asked spells are cleaned: at most 3, short strings, known elements', async () => {
    const list = cleanAsk([FIRE, { name: '' }, BEAM, { name: 'x'.repeat(90), element: 'plasma' }, FIRE, FIRE]);
    assert.equal(list.length, 3);
    assert.equal(list[2].name.length, 40);
    assert.equal(list[2].element, 'arcane');
    assert.deepEqual(cleanAsk('nope'), []);
  });

  await test('the prompt names the spells, the boss and the rules', async () => {
    const p = counterPrompt(cleanAsk([FIRE, BEAM]));
    assert.match(p, /Archivist/);
    assert.match(p, /1\. "Pila Ignis" \(Ball of Fire\), element fire/);
    assert.match(p, /2\. "Radius Lucis"/);
    assert.match(p, /No summon, no morph/);
  });

  await test('cleaning: banned kinds go (also nested), the normal limits hold, a counter of nothing is an error', async () => {
    const raw = { name: 'Ira Libri', meaning: 'Wrath of the Book', element: 'arcane', effects: [
      { type: 'summon', kind: 'creature', creature: 'wolf', count: 6 },
      { type: 'projectile', speed: 30, damage: 999, count: 24, onHit: [{ type: 'illusion', kind: 'invisible' }, { type: 'explosion', radius: 14, damage: 999 }] },
      { type: 'support', kind: 'revive' }] };
    const sp = cleanCounter(raw, cleanAsk([FIRE]));
    assert.equal(sp.effects.length, 1);
    assert.equal(sp.effects[0].type, 'projectile');
    assert.ok(sp.effects[0].onHit.every((e) => e.type !== 'illusion'));
    assert.ok(sp.effects[0].damage <= 60 && sp.manaCost <= 100, 'the normal limits apply');
    assert.deepEqual(sp.counters, ['Pila Ignis']);
    assert.throws(() => cleanCounter({ effects: [{ type: 'morph', parts: ['wings'] }] }, cleanAsk([FIRE])));
  });

  await test('a forge answer becomes a counter; the same spells again come from the cache (also after a restart)', async () => {
    let calls = 0;
    const run = async () => { calls++; return { text: 'Here it is: ' + JSON.stringify(WARD), cost: 0 }; };
    const c = new Counter({ forge: fakeForge(), dataDir: tmp, run });
    const limits = makeLimits();
    const r = await handleCounter({ spells: [FIRE, BEAM] }, { ip: '127.0.0.1', pid: '', limits, counter: c });
    assert.equal(r.status, 200);
    assert.equal(r.json.source, 'claude');
    assert.equal(r.json.spell.name, 'Murus Aquae');
    assert.equal(r.json.spell.effects[0].type, 'barrier');
    assert.equal(calls, 1);
    const again = await handleCounter({ spells: [FIRE, BEAM] }, { ip: '127.0.0.1', pid: '', limits, counter: c });
    assert.equal(again.json.source, 'cache');
    assert.equal(calls, 1);
    const c2 = new Counter({ forge: fakeForge(), dataDir: tmp, run });
    const third = await handleCounter({ spells: [FIRE, BEAM] }, { ip: '127.0.0.1', pid: '', limits, counter: c2 });
    assert.equal(third.json.source, 'cache', 'kept in DATA_DIR/counters.json');
  });

  await test('bad JSON once is asked again; errors and offline forges answer 503 (the game writes an offline counter)', async () => {
    let k = 0;
    const run = async () => ({ text: k++ === 0 ? '{ nope' : JSON.stringify(WARD), cost: 0 });
    const c = new Counter({ forge: fakeForge(), dataDir: '', run });
    const r = await c.counter(cleanAsk([BEAM]));
    assert.equal(r.source, 'claude');
    const bad = new Counter({ forge: fakeForge(), dataDir: '', run: async () => { throw new Error('claude timed out'); } });
    const limits = makeLimits();
    const e = await handleCounter({ spells: [BEAM] }, { ip: '127.0.0.1', pid: '', limits, counter: bad });
    assert.equal(e.status, 503);
    assert.match(e.json.error, /timed out/);
    const off = new Counter({ forge: { ...fakeForge(), hasClaude: () => false, offline: true }, dataDir: '' });
    assert.equal((await handleCounter({ spells: [BEAM] }, { ip: '127.0.0.1', pid: '', limits, counter: off })).status, 503);
    assert.equal((await handleCounter({ spells: [] }, { ip: '127.0.0.1', pid: '', limits, counter: off })).status, 400);
  });

  await test('the forge limits count new counters (a burst per player), not cached ones', async () => {
    process.env.FORGE_PER_MIN_PLAYER = '1';
    process.env.FORGE_BURST = '2';
    const limits = makeLimits();
    delete process.env.FORGE_PER_MIN_PLAYER;
    delete process.env.FORGE_BURST;
    const c = new Counter({ forge: fakeForge(), dataDir: '', run: async () => ({ text: JSON.stringify(WARD), cost: 0 }) });
    const ctx = { ip: '10.0.0.9', pid: '0123456789abcdef', limits, counter: c };
    const codes = [];
    for (let i = 0; i < 4; i++) codes.push((await handleCounter({ spells: [{ ...FIRE, name: `Ignis ${i}` }] }, ctx)).status);
    assert.deepEqual(codes.slice(0, 2), [200, 200]);
    assert.equal(codes[3], 429);
    assert.equal((await handleCounter({ spells: [{ ...FIRE, name: 'Ignis 0' }] }, ctx)).status, 200, 'cached answers are free');
  });

  await test('POST /api/counter on server.js (fake claude)', async () => {
    const PORT = 20000 + Math.floor(Math.random() * 20000);
    const data = fs.mkdtempSync(path.join(os.tmpdir(), 'counter-srv-'));
    const child = spawn(process.execPath, ['server.js'], {
      cwd: ROOT,
      env: { ...process.env, PORT: String(PORT), HOST: '127.0.0.1', NO_STT: '1', DATA_DIR: data, SPELL_SOUNDS: '0',
        CLAUDE_BIN: path.join(ROOT, 'scripts', 'fixtures', 'fake-claude.js'), FAKE_CLAUDE_MODE: 'ok' },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    let log = '';
    child.stdout.on('data', (d) => { log += d; });
    child.stderr.on('data', (d) => { log += d; });
    const base = `http://127.0.0.1:${PORT}`;
    try {
      for (let i = 0; i < 100; i++) {
        try { await fetch(base + '/api/health'); break; } catch { await new Promise((r) => setTimeout(r, 100)); }
      }
      const post = async (body) => {
        const r = await fetch(base + '/api/counter', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
        return { status: r.status, data: await r.json() };
      };
      const r = await post({ spells: [FIRE, BEAM], boss: 'archivist' });
      assert.equal(r.status, 200, log);
      assert.equal(r.data.source, 'claude');
      assert.ok(r.data.spell.name && r.data.spell.effects.length > 0);
      assert.ok(r.data.spell.power > 0, 'normalizeSpell ran');
      assert.equal((await post({ spells: [FIRE, BEAM] })).data.source, 'cache');
      assert.equal((await post({ spells: 'x' })).status, 400);
    } catch (e) {
      console.log(log);
      throw e;
    } finally {
      child.kill();
      fs.rmSync(data, { recursive: true, force: true });
    }
  });
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
console.log(`\n${n} counter tests passed`);
