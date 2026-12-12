// Tests the online server's protection and room list by starting server.js (offline forge, no speech
// model): access code, rate limits, request size limits, per-player spellbooks, the forge cache, room
// heartbeats and their expiry. Run: node scripts/test-server.js
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'server-test-'));
const PORT = 20000 + Math.floor(Math.random() * 20000);
const CODE = 'open-sesame';
const SECRET = 'lobby-secret-123';
const child = spawn(process.execPath, ['server.js'], {
  cwd: ROOT,
  env: { ...process.env, PORT: String(PORT), HOST: '127.0.0.1', NO_STT: '1', FORGE_BACKEND: 'offline', DATA_DIR: tmp,
    SERVER_CODE: CODE, PUBLIC_SERVER: '1', LOBBY_SECRET: SECRET, ROOM_TTL_S: '2',
    FORGE_PER_MIN_IP: '60', FORGE_PER_MIN_PLAYER: '60', FORGE_BURST: '3', SPEECH_PER_MIN_IP: '60', SPELL_SOUNDS: '0' },
  stdio: ['ignore', 'pipe', 'pipe'],
});
let log = '';
child.stdout.on('data', (d) => { log += d; });
child.stderr.on('data', (d) => { log += d; });

const base = `http://127.0.0.1:${PORT}`;
const P1 = '0123456789abcdef';
const P2 = 'fedcba9876543210';
async function call(p, { method = 'GET', body, code = CODE, player = P1, headers = {} } = {}) {
  const h = { ...headers };
  if (code) h['x-server-code'] = code;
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
  await test('health needs no code and says a code is needed', async () => {
    const r = await call('/api/health', { code: '' });
    assert.equal(r.status, 200);
    assert.equal(r.data.needsCode, true);
    assert.equal(r.data.forge, 'offline');
  });

  await test('access code: missing or wrong -> 401, right -> 200', async () => {
    assert.equal((await call('/api/status', { code: '' })).status, 401);
    assert.equal((await call('/api/status', { code: 'nope' })).status, 401);
    assert.equal((await call('/api/spell', { method: 'POST', body: { incantation: 'fire' }, code: 'x' })).status, 401);
    assert.equal((await call('/api/rooms', { code: '' })).status, 401);
    assert.equal((await call('/api/status')).status, 200);
  });

  await test('forge (offline backend) and the per-player book', async () => {
    const r = await call('/api/spell', { method: 'POST', body: { incantation: 'a ball of fire' } });
    assert.equal(r.status, 200);
    assert.equal(r.data.source, 'fallback');
    assert.equal(r.data.spell.element, 'fire');
    const b1 = await call('/api/spellbook');
    const b2 = await call('/api/spellbook', { player: P2 });
    assert.equal(b1.status, 200);
    // offline spells are not written into books (as before: only Claude spells are kept)
    assert.deepEqual(b2.data.spells, {});
  });

  await test('request size limits: big JSON -> 413, long audio -> 413', async () => {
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

  await test('room list: heartbeat needs the lobby secret; rooms show and expire', async () => {
    const room = { name: 'Vale [test]', mode: 'dungeon', players: 2, max: 8, phase: 'lobby', port: 7855, version: 'v1' };
    assert.equal((await call('/api/rooms', { method: 'POST', body: room })).status, 403);
    const r = await call('/api/rooms', { method: 'POST', body: room, headers: { 'x-lobby-secret': SECRET } });
    assert.equal(r.status, 200);
    const id = r.data.room.id;
    assert.equal(r.data.room.address, '', 'a server on this computer: players use the lobby host');
    assert.equal(r.data.room.name, 'Vale test');
    const again = await call('/api/rooms', { method: 'POST', body: { ...room, id, players: 3 }, headers: { 'x-lobby-secret': SECRET } });
    assert.equal(again.data.room.id, id, 'a heartbeat with the id refreshes the same room');
    const list = await call('/api/rooms');
    assert.equal(list.data.rooms.length, 1);
    assert.equal(list.data.rooms[0].players, 3);
    assert.equal(list.data.rooms[0].mode, 'dungeon');
    await new Promise((res) => setTimeout(res, 2600));
    assert.equal((await call('/api/rooms')).data.rooms.length, 0, 'no heartbeat -> the room disappears');
    assert.equal((await call('/api/rooms', { method: 'POST', body: { ...room, port: 0 }, headers: { 'x-lobby-secret': SECRET } })).status, 400);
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
