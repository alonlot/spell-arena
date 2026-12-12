// Spell Arena server: the spell forge, speech-to-text and the online room list for the game.
// It also serves the old browser version of the game (public/).
//
// Local development:  npm start              (forge with `claude -p`, only this computer can connect)
// Online server:      see deploy/ and the README "Run your own server" (Claude API key, HOST=0.0.0.0,
//                     PUBLIC_SERVER=1, SERVER_CODE, limits). Every setting is explained in .env.example.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { transcribe, warmup, speechReady } from './server/transcribe.js';
import { startSpellSounds, handleSoundRequest, soundsEnabled, configure as configureSounds } from './server/spell_sounds.js';
import { normalizeSpell, normalizeEnchant, normalizeIncantation } from './public/js/spell-schema.js';
import { Forge } from './server/forge.js';
import { Books } from './server/books.js';
import { Lobby } from './server/lobby.js';
import { clientIp, playerId, codeOk, makeLimits, takeBoth } from './server/guard.js';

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

const forge = new Forge({ dataDir: DATA });
const books = new Books(DATA);
const lobby = new Lobby();
const limits = makeLimits();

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
  if (!limits.forgeDay.take(pid || ip)) {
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

function needsCode(p) {
  // free without a code: health, the room list, static files
  return p.startsWith('/api/') && p !== '/api/health' && p !== '/api/rooms' && !p.startsWith('/api/sounds/');
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  const p = url.pathname;
  const ip = clientIp(req);
  const pid = playerId(req);
  try {
    if (p.startsWith('/api/') && !limits.otherIp.take(ip).ok) { tooMany(res, 5, 'requests'); return; }
    if (p === '/api/health') {
      sendJson(res, 200, { ok: true, version: VERSION, needsCode: Boolean(process.env.SERVER_CODE), forge: forge.backend,
        speech: speechReady(), public: books.public });
      return;
    }
    // the room list: dedicated servers send heartbeats (POST), players read it (GET)
    if (p === '/api/rooms') {
      if (req.method === 'GET') {
        if (!codeOk(req)) { sendJson(res, 401, { error: 'This server needs an access code.' }); return; }
        sendJson(res, 200, { rooms: lobby.list() });
        return;
      }
      if (req.method === 'POST' || req.method === 'DELETE') {
        if (!lobby.allowed(req, ip)) { sendJson(res, 403, { error: 'not allowed to register rooms' }); return; }
        const body = await readJson(req, 4096);
        if (req.method === 'DELETE') { sendJson(res, 200, { ok: lobby.remove(body.id) }); return; }
        try { sendJson(res, 200, { room: lobby.heartbeat(body, ip) }); } catch (e) { sendJson(res, 400, { error: e.message }); }
        return;
      }
    }
    if (needsCode(p) && !codeOk(req)) {
      sendJson(res, 401, { error: 'This server needs an access code (wrong or missing code).' });
      return;
    }
    if (handleSoundRequest(req, res, url)) return;
    if ((p === '/api/spell' || p === '/api/enchant') && req.method === 'POST') {
      await handleForge(req, res, url, ip, pid);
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
      sendJson(res, 200, { model: forge.modelName(), forge: forge.describe(), backend: forge.backend, claude: forge.status, spells: Object.keys(b.spell).length,
        enchantments: Object.keys(b.enchant).length, speech: speechReady(), budget: forge.backend === 'api' ? forge.spend.status() : null });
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

server.listen(PORT, HOST, () => {
  if (process.env.NO_STT !== '1') warmup();
  const local = HOST === '127.0.0.1' || HOST === 'localhost';
  console.log(`\n  Spell Arena server is running at  http://${HOST === '0.0.0.0' ? 'localhost' : HOST}:${PORT}${local ? '  (this computer only)' : ''}\n`);
  console.log(`  Spell forge: ${forge.describe()}${forge.backend === 'api' ? `, daily cap $${forge.spend.cap}` : ''}`);
  console.log(`  Spellbooks:  ${books.public ? 'one per player + a shared forge cache' : 'shared'} in ${DATA}`);
  console.log(`  Access code: ${process.env.SERVER_CODE ? 'required' : 'none'} · room registration: ${lobby.secret ? 'with LOBBY_SECRET' : 'private network only'}`);
  console.log(`  Sounds:      ${soundsEnabled() ? 'generated per spell (ElevenLabs)' : 'built-in (set ELEVENLABS_API_KEY for generated spell sounds)'}\n`);
});
