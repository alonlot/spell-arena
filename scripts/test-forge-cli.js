// Tests the `claude -p` forge (server/forge.js + server/forge_cli.js) with a fake claude program
// (scripts/fixtures/fake-claude.js): a good answer, JSON in prose, malformed JSON (one retry), an
// error answer, a crash, a timeout, claude not installed, the host self-test. Run: node scripts/test-forge-cli.js
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
process.env.CLAUDE_BIN = path.join(here, 'fixtures', 'fake-claude.js');
process.env.SPELL_TIMEOUT_MS = '2500';
const { Forge } = await import('../server/forge.js');

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'forge-cli-test-'));
const forge = new Forge({ dataDir: tmp });
const mode = (m) => { process.env.FAKE_CLAUDE_MODE = m; };

let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`ok - ${name}`); };

await test('a good answer becomes a clean spell (same rules as every path)', async () => {
  mode('ok');
  const r = await forge.forge('a ball of fire');
  assert.equal(r.source, 'claude');
  assert.equal(r.spell.name, 'Pila Ignis');
  assert.ok(r.spell.power > 0, 'normalizeSpell ran');
});

await test('JSON inside prose and fences is found', async () => {
  mode('prose');
  assert.equal((await forge.forge('fire two')).source, 'claude');
});

await test('malformed JSON once: one stricter retry', async () => {
  mode('badjson_once');
  process.env.FAKE_CLAUDE_STATE = path.join(tmp, 'state');
  assert.equal((await forge.forge('fire three')).source, 'claude');
});

await test('malformed JSON twice: offline spell', async () => {
  mode('badjson');
  const r = await forge.forge('ice shards');
  assert.equal(r.source, 'fallback');
  assert.equal(r.spell.element, 'ice', 'the offline forge reads the words');
});

await test('an error answer (not logged in): offline spell with the reason', async () => {
  mode('error');
  const r = await forge.forge('lightning');
  assert.equal(r.source, 'fallback');
  assert.match(r.error, /Not logged in/);
});

await test('a crash: offline spell', async () => {
  mode('crash');
  const r = await forge.forge('heal me');
  assert.equal(r.source, 'fallback');
  assert.match(r.error, /boom|exited/);
});

await test('a timeout: offline spell', async () => {
  mode('slow');
  const r = await forge.forge('wind gust');
  assert.equal(r.source, 'fallback');
  assert.match(r.error, /timed out/);
});

await test('the same words at once share one call', async () => {
  mode('ok');
  const [a, b] = await Promise.all([forge.forge('twin fire'), forge.forge('Twin fire!')]);
  assert.equal(a, b);
});

await test('host self-test: ok with a working claude, a clear message without one', async () => {
  mode('ok');
  const ok = await forge.selftest();
  assert.equal(ok.ok, true);
  const missing = new Forge({ dataDir: tmp });
  process.env.CLAUDE_BIN = '/nonexistent/claude';
  // CLAUDE_BIN is read once at import: check the "not installed" path through hasClaude
  missing._cli = { t: Date.now(), ok: false };
  missing.hasClaude = () => false;
  const r = await missing.forge('fire');
  assert.equal(r.source, 'fallback');
  assert.match(r.error, /not installed/);
  const st = await missing.selftest();
  assert.equal(st.ok, false);
  assert.equal(st.missing, true);
});

fs.rmSync(tmp, { recursive: true, force: true });
console.log(`\n${n} forge (claude -p) tests passed`);
