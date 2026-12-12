// Tests the Claude API forge (server/forge_api.js + server/forge.js) against a local mock of the
// Messages and Models APIs: success, refusal, max_tokens, 429, 500, malformed JSON, the model picker,
// the daily spend cap. No API key and no network needed. Run: node scripts/test-forge-api.js
import assert from 'node:assert/strict';
import http from 'node:http';
import os from 'node:os';
import fs from 'node:fs';
import path from 'node:path';
import { ApiForge, ForgeError, pickNewest, usageCost } from '../server/forge_api.js';
import { Forge } from '../server/forge.js';

const GOOD = {
  name: 'Pila Ignis', meaning: 'Ball of Fire', flavor: 'Warm.', element: 'fire', colors: ['#ff6020', '#ffd060'],
  manaCost: 20, cooldown: 1.5, effects: [{ type: 'projectile', speed: 40, damage: 12, onHit: [{ type: 'explosion', radius: 3, damage: 10 }] }],
};
const USAGE = { input_tokens: 40, output_tokens: 900, cache_read_input_tokens: 6000, cache_creation_input_tokens: 0 };

// ---------------------------------------------------------------- mock API
// The next replies for POST /v1/messages, in order. Each: {status, body, headers}.
let script = [];
const seen = [];   // request bodies of /v1/messages
let modelsCalls = 0;
const MODELS = [
  { type: 'model', id: 'test-opus-older', display_name: 'Older', created_at: '2025-01-01T00:00:00Z' },
  { type: 'model', id: 'test-sonnet-newest', display_name: 'Sonnet', created_at: '2026-11-01T00:00:00Z' },
  { type: 'model', id: 'test-opus-newest', display_name: 'Newest', created_at: '2026-10-01T00:00:00Z' },
  { type: 'model', id: 'test-haiku-x', display_name: 'Haiku', created_at: '2026-09-01T00:00:00Z' },
];

const message = (text, stop = 'end_turn', extra = {}) => ({
  id: 'msg_test', type: 'message', role: 'assistant', model: 'test-opus-newest',
  content: text === null ? [] : [{ type: 'text', text }], stop_reason: stop, stop_sequence: null, usage: USAGE, ...extra,
});
const apiError = (type, msg) => ({ type: 'error', error: { type, message: msg } });

const mock = http.createServer((req, res) => {
  let body = '';
  req.on('data', (c) => { body += c; });
  req.on('end', () => {
    const send = (status, obj, headers = {}) => {
      res.writeHead(status, { 'Content-Type': 'application/json', ...headers });
      res.end(JSON.stringify(obj));
    };
    if (req.method === 'GET' && req.url.startsWith('/v1/models')) {
      modelsCalls++;
      send(200, { data: MODELS, has_more: false, first_id: MODELS[0].id, last_id: MODELS[MODELS.length - 1].id });
      return;
    }
    if (req.method === 'POST' && req.url.startsWith('/v1/messages')) {
      seen.push({ body: JSON.parse(body), key: req.headers['x-api-key'] });
      const next = script.shift() || { status: 200, body: message(JSON.stringify(GOOD)) };
      send(next.status, next.body, next.headers || {});
      return;
    }
    send(404, apiError('not_found_error', 'no such path'));
  });
});
await new Promise((r) => mock.listen(0, '127.0.0.1', r));
const baseURL = `http://127.0.0.1:${mock.address().port}`;

const mkApi = (o = {}) => new ApiForge({ apiKey: 'test-key', baseURL, maxRetries: 0, family: 'opus', ...o });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'forge-api-test-'));
let dirs = 0;
const mkForge = (api, capUsd = 5) => {
  const dataDir = path.join(tmp, String(dirs++));
  fs.mkdirSync(dataDir);
  return new Forge({ backend: 'api', api, dataDir, capUsd });
};

let n = 0;
const test = async (name, fn) => { script = []; seen.length = 0; await fn(); n++; console.log(`ok - ${name}`); };

// ---------------------------------------------------------------- tests
await test('model picker: newest id with the family word, cached', async () => {
  assert.equal(pickNewest(MODELS, 'opus'), 'test-opus-newest');
  assert.equal(pickNewest(MODELS, 'haiku'), 'test-haiku-x');
  assert.equal(pickNewest(MODELS, 'nothing'), null);
  const api = mkApi();
  modelsCalls = 0;
  assert.equal(await api.pickModel(), 'test-opus-newest');
  assert.equal(await api.pickModel(), 'test-opus-newest');
  assert.equal(modelsCalls, 1, 'the choice is cached');
  const pinned = mkApi({ model: 'pinned-model-id' });
  assert.equal(await pinned.pickModel(), 'pinned-model-id');
  assert.equal(modelsCalls, 1, 'a pinned model needs no Models API call');
  await assert.rejects(mkApi({ family: 'zzz' }).pickModel(), (e) => e instanceof ForgeError && e.code === 'no_model');
});

await test('success: the request is right and the spell is normalized like the CLI path', async () => {
  const f = mkForge(mkApi());
  const r = await f.forge('a ball of fire');
  assert.equal(r.source, 'claude');
  assert.equal(r.spell.name, 'Pila Ignis');
  assert.equal(r.spell.effects[0].type, 'projectile');
  assert.ok(r.spell.power > 0 && r.spell.manaCost >= 5, 'normalizeSpell ran (power, costs)');
  assert.ok(r.cost > 0);
  const req = seen[0].body;
  assert.equal(seen[0].key, 'test-key');
  assert.equal(req.model, 'test-opus-newest');
  assert.equal(req.system[0].cache_control.type, 'ephemeral', 'the big system prompt is cached');
  assert.ok(req.system[0].text.includes('SPELL FORGE'), 'the same system prompt as the CLI path');
  assert.equal(req.messages.length, 1);
  assert.equal(req.messages[0].role, 'user', 'no assistant prefill');
  assert.ok(req.messages[0].content.includes('a ball of fire'));
  assert.equal(req.output_config.effort, 'low');
  assert.ok(req.max_tokens >= 4000);
});

await test('enchantments use the runesmith prompt', async () => {
  script = [{ status: 200, body: message(JSON.stringify({ name: 'Morsus Gelidus', element: 'ice', bonusDamage: 4, onHit: [{ type: 'explosion', radius: 1.8, damage: 5 }] })) }];
  const r = await mkForge(mkApi()).forge('enchant my sword with frost', 'enchant');
  assert.equal(r.source, 'claude');
  assert.equal(r.spell.name, 'Morsus Gelidus');
  assert.ok(seen[0].body.system[0].text.includes('RUNESMITH'));
});

await test('JSON inside prose or fences is still found', async () => {
  script = [{ status: 200, body: message('Here you go:\n```json\n' + JSON.stringify(GOOD) + '\n```') }];
  const r = await mkForge(mkApi()).forge('fire');
  assert.equal(r.source, 'claude');
  assert.equal(r.spell.name, 'Pila Ignis');
});

await test('refusal: offline spell, no crash, refusal reason kept', async () => {
  script = [{ status: 200, body: message(null, 'refusal', { stop_details: { category: null, explanation: 'not allowed' } }) }];
  const r = await mkForge(mkApi()).forge('a fire wall');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'refusal');
  assert.equal(r.spell.effects[0].type, 'projectile');
  assert.match(r.error, /declined/);
});

await test('max_tokens: offline spell (a cut JSON is never used)', async () => {
  script = [{ status: 200, body: message('{"name":"Pila Ign', 'max_tokens') }];
  const r = await mkForge(mkApi()).forge('ice shards');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'max_tokens');
  assert.equal(r.spell.element, 'ice', 'the offline forge still reads the words');
});

await test('429 rate limit: typed error -> offline spell', async () => {
  script = [{ status: 429, body: apiError('rate_limit_error', 'slow down'), headers: { 'retry-after': '0' } }];
  const r = await mkForge(mkApi()).forge('lightning');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'rate_limit');
});

await test('429 then success: the SDK retry is used when allowed', async () => {
  script = [{ status: 429, body: apiError('rate_limit_error', 'slow down'), headers: { 'retry-after': '0' } }];
  const r = await mkForge(mkApi({ maxRetries: 1 })).forge('lightning bolt');
  assert.equal(r.source, 'claude');
  assert.equal(seen.length, 2);
});

await test('500 server error: offline spell', async () => {
  script = [{ status: 500, body: apiError('api_error', 'boom') }];
  const r = await mkForge(mkApi()).forge('heal me');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'overloaded');
});

await test('401 bad key: offline spell with a clear message', async () => {
  script = [{ status: 401, body: apiError('authentication_error', 'invalid x-api-key') }];
  const r = await mkForge(mkApi()).forge('shield');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'auth');
});

await test('malformed JSON once: one stricter retry, then the spell', async () => {
  script = [{ status: 200, body: message('{"name": "Pila", effects: [oops') }, { status: 200, body: message(JSON.stringify(GOOD)) }];
  const r = await mkForge(mkApi()).forge('fireball');
  assert.equal(r.source, 'claude');
  assert.equal(seen.length, 2);
  assert.match(seen[1].body.messages[0].content, /not valid JSON/);
});

await test('malformed JSON twice: offline spell', async () => {
  script = [{ status: 200, body: message('no json here') }, { status: 200, body: message('{ still: broken }') }];
  const r = await mkForge(mkApi()).forge('fireball');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'bad_json');
});

await test('spend: usage is counted and the daily cap stops the API', async () => {
  const f = mkForge(mkApi(), 0.03);
  const one = usageCost(USAGE);
  assert.ok(one > 0.015 && one < 0.03, `one forge costs ${one}`);
  const a = await f.forge('fire one');
  assert.equal(a.source, 'claude');
  const b = await f.forge('fire two');
  assert.equal(b.source, 'claude');
  const before = seen.length;
  const c = await f.forge('fire three');
  assert.equal(c.source, 'fallback');
  assert.equal(c.code, 'budget');
  assert.equal(seen.length, before, 'no API call once the cap is reached');
  const st = f.spend.status();
  assert.equal(st.tokens.output, 1800);
  assert.equal(st.tokens.cacheRead, 12000);
  assert.ok(fs.existsSync(path.join(f.dataDir, 'spend.json')), 'spend is kept across restarts');
  const again = new Forge({ backend: 'api', api: mkApi(), dataDir: f.dataDir, capUsd: 0.03 });
  assert.equal(again.spend.ok(), false, 'a restarted server still knows today is spent');
});

await test('the same words at once share one API call', async () => {
  const f = mkForge(mkApi());
  const [a, b] = await Promise.all([f.forge('twin fire'), f.forge('Twin fire!')]);
  assert.equal(seen.length, 1);
  assert.equal(a.spell.name, b.spell.name);
});

await test('cannot reach the API: offline spell', async () => {
  const f = mkForge(new ApiForge({ apiKey: 'k', baseURL: 'http://127.0.0.1:9', maxRetries: 0, model: 'x', timeoutMs: 3000 }));
  const r = await f.forge('wind gust');
  assert.equal(r.source, 'fallback');
  assert.equal(r.code, 'connection');
});

mock.close();
fs.rmSync(tmp, { recursive: true, force: true });
console.log(`\n${n} forge API tests passed`);
