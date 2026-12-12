// Tests the host's spell server by starting server.js (a fake claude, no speech model): health and the
// host self-test, rate limits, request size limits, per-player spellbooks for players who forge through
// the host, the shared forge cache. Run: node scripts/test-server.js
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'server-test-'));
const PORT = 20000 + Math.floor(Math.random() * 20000);
const child = spawn(process.execPath, ['server.js'], {
  cwd: ROOT,
  env: { ...process.env, PORT: String(PORT), HOST: '127.0.0.1', NO_STT: '1', DATA_DIR: tmp,
    CLAUDE_BIN: path.join(ROOT, 'scripts', 'fixtures', 'fake-claude.js'), FAKE_CLAUDE_MODE: 'ok',
    FORGE_PER_MIN_PLAYER: '60', FORGE_BURST: '3', SPELL_SOUNDS: '0' },
  stdio: ['ignore', 'pipe', 'pipe'],
});
let log = '';
child.stdout.on('data', (d) => { log += d; });
child.stderr.on('data', (d) => { log += d; });

const base = `http://127.0.0.1:${PORT}`;
const P1 = '0123456789abcdef';
const P2 = 'fedcba9876543210';
async function call(p, { method = 'GET', body, player = '', headers = {} } = {}) {
  const h = { ...headers };
  if (player) h['x-player-id'] = player;
  if (body !== undefined && !(body instanceof Uint8Array)) h['content-type'] = 'application/json';
  const r = await fetch(base + p, { method, headers: h, body: body === undefined ? undefined : body instanceof Uint8Array ? body : JSON.stringify(body) });
  let data = null;
  try { data = await r.json(); } catch { /* not json */ }
  return { status: r.status, data };
}

for (let i = 0; i < 100; i++) {
  try { await fetch(base + '/api/health'); break; } catch { await new Promise((r) => setTimeout(r, 100)); }
}

let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`ok - ${name}`); };
try {
  await test('health and the host self-test', async () => {
    const r = await call('/api/health');
    assert.equal(r.status, 200);
    assert.equal(r.data.claude, true);
    assert.match(r.data.forge, /claude -p/);
    const st = await call('/api/selftest', { method: 'POST', body: {} });
    assert.equal(st.data.ok, true);
  });

  await test('the host forges; a relayed player gets their own book; the cache is shared', async () => {
    const r = await call('/api/spell', { method: 'POST', body: { incantation: 'a ball of fire' } });
    assert.equal(r.data.source, 'claude');
    const mine = await call('/api/spellbook');
    assert.equal(Object.keys(mine.data.spells).length, 1, "the host's own book");
    const p = await call('/api/spell', { method: 'POST', body: { incantation: 'a ball of fire' }, player: P1 });
    assert.equal(p.data.source, 'cache', 'the same words again cost no claude call');
    const q = await call('/api/spell', { method: 'POST', body: { incantation: 'a wall of stone' }, player: P2 });
    assert.equal(q.data.source, 'claude');
    assert.equal(Object.keys((await call('/api/spellbook', { player: P1 })).data.spells).length, 1);
    assert.equal(Object.keys((await call('/api/spellbook', { player: P2 })).data.spells).length, 1);
    assert.equal(Object.keys((await call('/api/spellbook')).data.spells).length, 1, "friends' spells stay out of the host's book");
  });

  await test('request size limits: big JSON -> 413, long audio -> 413, bad JSON -> 400', async () => {
    const big = { incantation: 'x'.repeat(9000) };
    assert.equal((await call('/api/spell', { method: 'POST', body: big })).status, 413);
    const audio = new Uint8Array(16000 * 2 * 31);
    assert.equal((await call('/api/transcribe', { method: 'POST', body: audio, headers: { 'content-type': 'application/octet-stream' } })).status, 413);
    assert.equal((await call('/api/spell', { method: 'POST', body: '{not json' })).status, 400);
  });

  await test('forge rate limit per player (burst 3) -> 429 with Retry-After', async () => {
    let limited = null;
    for (let i = 0; i < 6; i++) {
      const r = await call('/api/spell', { method: 'POST', body: { incantation: `storm number ${i}` }, player: P2 });
      if (r.status === 429) { limited = r; break; }
    }
    assert.ok(limited, 'a burst of new spells gets limited');
    assert.ok(limited.data.retryAfter >= 1);
  });

  await test('validate (network games) works with the code', async () => {
    const r = await call('/api/validate', { method: 'POST', body: { spell: { name: 'X', effects: [{ type: 'explosion', radius: 999, damage: 9999 }] } } });
    assert.equal(r.status, 200);
    assert.ok(r.data.spell.effects[0].radius <= 14);
  });
} catch (e) {
  console.log(log);
  throw e;
} finally {
  child.kill();
  fs.rmSync(tmp, { recursive: true, force: true });
}
console.log(`\n${n} server tests passed`);
