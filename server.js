// Spell Arena server: the spell forge (`claude -p`) and speech-to-text for the game.
// The game starts it by itself on the computer that hosts (scripts/local_server.gd) and relays the
// requests of the other players of the match over the game connection, so it only listens on this
// computer (HOST=127.0.0.1). For development: npm start. It also serves the old browser version (public/).
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { transcribe, warmup, speechReady, speechProgress } from './server/transcribe.js';
import { CLI_MODEL } from './server/forge_cli.js';
import { startSpellSounds, handleSoundRequest, soundsEnabled, configure as configureSounds } from './server/spell_sounds.js';
import { normalizeSpell, normalizeEnchant, normalizeIncantation } from './public/js/spell-schema.js';
import { Forge } from './server/forge.js';
import { Books } from './server/books.js';
import { Counter, handleCounter } from './server/counter.js';
import { clientIp, playerId, makeLimits, takeBoth, isLoopback } from './server/guard.js';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const PUBLIC = path.join(ROOT, 'public');
const THREE_DIR = path.join(ROOT, 'node_modules', 'three');
const DATA = process.env.DATA_DIR ? path.resolve(process.env.DATA_DIR) : path.join(ROOT, 'data');

const PORT = Number(process.env.PORT) || 5173;
const HOST = process.env.HOST || '127.0.0.1';
const VERSION = 'spell-arena-server-1';
const SPEECH_PARALLEL = Number(process.env.SPEECH_PARALLEL) || 2;
const SPEECH_QUEUE = Number(process.env.SPEECH_QUEUE) || 8;
const MAX_AUDIO_BYTES = 16000 * 2 * (Number(process.env.SPEECH_MAX_SECONDS) || 30);

fs.mkdirSync(DATA, { recursive: true });
configureSounds({ dataDir: DATA });

// LOG_FILE: the game starts this server as a child process and reads its log from this file.
if (process.env.LOG_FILE) {
  const out = fs.createWriteStream(process.env.LOG_FILE, { flags: 'w' });
  for (const k of ['log', 'warn', 'error']) {
    const orig = console[k].bind(console);
    console[k] = (...a) => { orig(...a); out.write(a.map(String).join(' ') + '\n'); };
  }
}
const forge = new Forge({ dataDir: DATA });
const books = new Books(DATA);
const limits = makeLimits();
const counter = new Counter({ forge, dataDir: DATA });   // the Archivist boss's counter-spells

// Generated sounds of a spell (server/spell_sounds.js); a no-op without an ElevenLabs key.
function withSounds(spell, key, pid) {
  startSpellSounds(spell, key, (urls) => {
    if (books.of(pid).spell[key] === spell && Object.keys(urls).length) { spell.soundUrls = urls; books.save(pid, 'spell'); }
  });
}

// Speech-to-text runs on the CPU: a few at a time, a short queue, then "busy".
let speechRunning = 0;
const speechWaiting = [];
function speechSlot(fn) {
  if (speechRunning >= SPEECH_PARALLEL && speechWaiting.length >= SPEECH_QUEUE) return null;
  return new Promise((resolve, reject) => {
    const go = () => {
      speechRunning++;
      fn().then(resolve, reject).finally(() => { speechRunning--; const n = speechWaiting.shift(); if (n) n(); });
    };
    if (speechRunning < SPEECH_PARALLEL) go(); else speechWaiting.push(go);
  });
}

// ---------- http ----------
const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml', '.ico': 'image/x-icon',
};

function sendJson(res, code, obj, headers = {}) {
  res.writeHead(code, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
  res.end(JSON.stringify(obj));
}

function tooMany(res, retryAfter, what) {
  sendJson(res, 429, { error: `Too many ${what}. Wait ${retryAfter} s.`, retryAfter }, { 'Retry-After': String(retryAfter) });
}

function serveFile(res, base, rel) {
  const file = path.normalize(path.join(base, rel));
  if (!file.startsWith(base + path.sep) && file !== base) { res.writeHead(403); res.end(); return; }
  fs.stat(file, (err, st) => {
    if (err || !st.isFile()) { res.writeHead(404); res.end('not found'); return; }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-cache' });
    fs.createReadStream(file).pipe(res);
  });
}

class HttpError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

function readBody(req, limit = 8192) {
  return new Promise((resolve, reject) => {
    if (Number(req.headers['content-length']) > limit) { reject(new HttpError(413, 'request too large')); return; }
    let size = 0; const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > limit) { reject(new HttpError(413, 'request too large')); req.destroy(); } else chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

async function readJson(req, limit) {
  const text = (await readBody(req, limit)).toString('utf8');
  try { return JSON.parse(text || '{}'); } catch { throw new HttpError(400, 'bad JSON'); }
}

async function handleForge(req, res, url, ip, pid) {
  const kind = url.pathname === '/api/enchant' ? 'enchant' : 'spell';
  const body = await readJson(req, 4096);
  const incantation = String(body.incantation || '').trim().slice(0, 240);
  const key = normalizeIncantation(incantation);
  if (!key) { sendJson(res, 400, { error: 'say something!' }); return; }
  const cached = body.fresh ? null : books.cached(kind, key, pid);
  if (cached) {
    if (books.of(pid)[kind][key] !== cached) books.remember(kind, key, cached, pid);
    // a cached spell whose sounds were never made (no key back then, or a failure): try again
    if (kind === 'spell' && cached.sound && !cached.soundUrls) withSounds(cached, key, pid);
    sendJson(res, 200, { spell: cached, source: 'cache', ms: 0 });
    return;
  }
  // only real forges count against the limits (cache answers are free)
  const lim = takeBoth(limits.forgeIp, limits.forgePlayer, ip, pid);
  if (!lim.ok) { tooMany(res, lim.retryAfter, 'new spells'); return; }
  if ((pid || !isLoopback(ip)) && !limits.forgeDay.take(pid || ip)) {
    sendJson(res, 429, { error: 'You forged many spells today. New words get offline spells until tomorrow; your book still works.' });
    return;
  }
  const result = await forge.forge(incantation, kind, kind === 'spell' ? books.names(pid) : undefined);
  if (result.source === 'claude') {
    books.remember(kind, key, result.spell, pid);
    // generated sounds: sets spell.soundId now, the files arrive a few seconds later
    if (kind === 'spell') withSounds(result.spell, key, pid);
  }
  console.log(`[${kind}] "${incantation}" -> ${result.spell.name} (${result.source}, ${result.ms} ms, power ${result.spell.power}${result.cost ? `, $${result.cost.toFixed(4)}` : ''})`);
  const out = { spell: result.spell, source: result.source, ms: result.ms };
  if (result.error) out.error = result.error;
  sendJson(res, 200, out);
}

async function handleTranscribe(req, res, url, ip, pid) {
  const lim = takeBoth(limits.speechIp, limits.speechPlayer, ip, pid);
  if (!lim.ok) { tooMany(res, lim.retryAfter, 'voice requests'); return; }
  const pcm = await readBody(req, MAX_AUDIO_BYTES);
  // spell pages send the book's names: "?hints=Radius Lucis|Telum Ignis"
  const hints = String(url.searchParams.get('hints') || '').split('|').map((h) => h.trim().slice(0, 40)).filter(Boolean).slice(0, 120);
  const t0 = Date.now();
  const job = speechSlot(() => transcribe(pcm, hints));
  if (!job) { sendJson(res, 503, { error: 'The speech server is busy. Try again.' }, { 'Retry-After': '2' }); return; }
  const text = await job;
  console.log(`[voice] "${text}" (${Date.now() - t0} ms)`);
  sendJson(res, 200, { text });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  const p = url.pathname;
  const ip = clientIp(req);
  const pid = playerId(req);
  try {
    if (p.startsWith('/api/') && !isLoopback(ip) && !limits.otherIp.take(ip).ok) { tooMany(res, 5, 'requests'); return; }
    if (p === '/api/health') {
      sendJson(res, 200, { ok: true, version: VERSION, pid: process.pid, forge: forge.describe(), claude: forge.hasClaude(),
        speech: speechReady(), speechProgress: speechProgress() });
      return;
    }
    // host check (setup screen): a tiny real claude -p call
    if (p === '/api/selftest' && req.method === 'POST') {
      sendJson(res, 200, await forge.selftest());
      return;
    }
    if (handleSoundRequest(req, res, url)) return;
    if ((p === '/api/spell' || p === '/api/enchant') && req.method === 'POST') {
      await handleForge(req, res, url, ip, pid);
      return;
    }
    if (p === '/api/counter' && req.method === 'POST') {
      const r = await handleCounter(await readJson(req, 8192), { ip, pid, limits, counter });
      sendJson(res, r.status, r.json);
      return;
    }
    // Network games: the host cleans a spell (or enchantment) that came from another player,
    // with the same rules as a forged one. No Claude call, so it is fast.
    if (p === '/api/validate' && req.method === 'POST') {
      const body = await readJson(req, 65536);
      const raw = body.spell && typeof body.spell === 'object' ? body.spell : {};
      const words = typeof raw.incantation === 'string' ? raw.incantation : '';
      const spell = body.kind === 'enchant' ? normalizeEnchant(raw, words) : normalizeSpell(raw, words);
      // the id of the spell's generated sounds travels with it (the files come by their own message)
      if (body.kind !== 'enchant' && typeof raw.soundId === 'string' && /^[0-9a-f]{12}$/.test(raw.soundId)) spell.soundId = raw.soundId;
      sendJson(res, 200, { spell });
      return;
    }
    if (p === '/api/transcribe' && req.method === 'POST') {
      await handleTranscribe(req, res, url, ip, pid);
      return;
    }
    if (p === '/api/spellbook' && req.method === 'GET') {
      const b = books.of(pid);
      sendJson(res, 200, { spells: b.spell, enchantments: b.enchant });
      return;
    }
    if (p === '/api/spellbook' && req.method === 'DELETE') {
      const kind = url.searchParams.get('kind') === 'enchant' ? 'enchant' : 'spell';
      const key = normalizeIncantation(url.searchParams.get('incantation'));
      if (!key) { sendJson(res, 400, { error: 'which one?' }); return; }
      delete books.of(pid)[kind][key];
      books.save(pid, kind);
      sendJson(res, 200, { ok: true });
      return;
    }
    if (p === '/api/status') {
      const b = books.of(pid);
      sendJson(res, 200, { model: CLI_MODEL, forge: forge.describe(), claude: forge.status, spells: Object.keys(b.spell).length,
        enchantments: Object.keys(b.enchant).length, speech: speechReady() });
      return;
    }
    if (req.method !== 'GET') { res.writeHead(405); res.end(); return; }
    if (p.startsWith('/vendor/three/')) {
      serveFile(res, THREE_DIR, decodeURIComponent(p.slice('/vendor/three/'.length)));
      return;
    }
    serveFile(res, PUBLIC, decodeURIComponent(p === '/' ? 'index.html' : p.slice(1)));
  } catch (e) {
    if (!res.headersSent) sendJson(res, e.status || 500, { error: e.message });
  }
});
server.requestTimeout = 120000;
server.headersTimeout = 20000;

// Started by the game: quit when the game is gone (a crash must not leave the server running).
const PARENT = Number(process.env.PARENT_PID) || 0;
if (PARENT) {
  setInterval(() => {
    try { process.kill(PARENT, 0); } catch (e) {
      if (e.code === 'ESRCH') { console.log('The game is gone: stopping the spell server.'); process.exit(0); }
    }
  }, 3000).unref();
}

server.on('error', (e) => {
  console.error(`Cannot start the spell server on ${HOST}:${PORT}: ${e.message}`);
  process.exit(e.code === 'EADDRINUSE' ? 3 : 1);
});

server.listen(PORT, HOST, () => {
  if (process.env.NO_STT !== '1') warmup();
  const local = HOST === '127.0.0.1' || HOST === 'localhost';
  console.log(`\n  Spell Arena server is running at  http://${HOST === '0.0.0.0' ? 'localhost' : HOST}:${PORT}${local ? '  (this computer only)' : ''}\n`);
  console.log(`  Spell forge: ${forge.describe()}   (set SPELL_MODEL=sonnet for richer spells)`);
  console.log(`  Spellbook:   ${DATA} (${Object.keys(books.shared.spell).length} spells, ${Object.keys(books.shared.enchant).length} enchantments)`);
  console.log(`  Sounds:      ${soundsEnabled() ? 'generated per spell (ElevenLabs)' : 'built-in (set ELEVENLABS_API_KEY for generated spell sounds)'}\n`);
});
