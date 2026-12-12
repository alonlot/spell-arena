// Spell Arena server: serves the game and forges spells with `claude -p`.
// Zero runtime dependencies besides three.js (served to the browser).
import http from 'node:http';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { SYSTEM_PROMPT, ENCHANT_PROMPT, userPrompt, enchantPrompt } from './server/prompt.js';
import { fallbackSpell } from './server/fallback.js';
import { transcribe, warmup } from './server/transcribe.js';
import { startSpellSounds, handleSoundRequest, soundsEnabled, configure as configureSounds } from './server/spell_sounds.js';
import { normalizeSpell, normalizeEnchant, normalizeIncantation } from './public/js/spell-schema.js';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const PUBLIC = path.join(ROOT, 'public');
const THREE_DIR = path.join(ROOT, 'node_modules', 'three');
const DATA = path.join(ROOT, 'data');
const BOOK_FILE = path.join(DATA, 'spellbook.json');
const ENCHANT_FILE = path.join(DATA, 'enchantments.json');
const PROMPT_FILES = { spell: path.join(DATA, 'system-prompt.txt'), enchant: path.join(DATA, 'enchant-prompt.txt') };

const PORT = Number(process.env.PORT) || 5173;
const HOST = process.env.HOST || '127.0.0.1';
const MODEL = process.env.SPELL_MODEL || 'haiku';
const CLAUDE_BIN = process.env.CLAUDE_BIN || 'claude';
const TIMEOUT_MS = Number(process.env.SPELL_TIMEOUT_MS) || 60000;
const MAX_PARALLEL = Number(process.env.SPELL_PARALLEL) || 3;

fs.mkdirSync(DATA, { recursive: true });
configureSounds({ dataDir: DATA });
fs.writeFileSync(PROMPT_FILES.spell, SYSTEM_PROMPT);
fs.writeFileSync(PROMPT_FILES.enchant, ENCHANT_PROMPT);

// ---------- spellbook cache ----------
const load = (f) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return {}; } };
const books = { spell: load(BOOK_FILE), enchant: load(ENCHANT_FILE) };
const BOOK_FILES = { spell: BOOK_FILE, enchant: ENCHANT_FILE };
const saveTimers = {};
function saveBook(kind) {
  clearTimeout(saveTimers[kind]);
  saveTimers[kind] = setTimeout(() => fs.writeFile(BOOK_FILES[kind], JSON.stringify(books[kind], null, 1), () => {}), 300);
}

// ---------- claude -p ----------
const FULL_FLAGS = ['--tools', '', '--no-session-persistence', '--strict-mcp-config', '--disable-slash-commands'];
let useFullFlags = true;
let claudeStatus = { ok: null, detail: 'not checked yet' };

function runClaude(prompt, kind = 'spell') {
  return new Promise((resolve, reject) => {
    const args = ['-p', '--output-format', 'json', '--model', MODEL, '--system-prompt-file', PROMPT_FILES[kind]];
    if (useFullFlags) args.push(...FULL_FLAGS);
    const isWin = process.platform === 'win32';
    const child = spawn(CLAUDE_BIN, isWin ? args.map((a) => (/[\s"]|^$/.test(a) ? `"${a.replace(/"/g, '\\"')}"` : a)) : args, {
      cwd: os.tmpdir(),
      shell: isWin,
      env: process.env,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let out = '';
    let err = '';
    const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('claude timed out')); }, TIMEOUT_MS);
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    child.on('error', (e) => { clearTimeout(timer); reject(new Error(`cannot start "${CLAUDE_BIN}": ${e.message}`)); });
    child.on('close', (code) => {
      clearTimeout(timer);
      if (code !== 0 && useFullFlags && /unknown option|unrecognized/i.test(err)) {
        // Older Claude Code: retry with the minimal flag set.
        useFullFlags = false;
        runClaude(prompt, kind).then(resolve, reject);
        return;
      }
      let parsed;
      try { parsed = JSON.parse(out); } catch {
        reject(new Error(`claude exited ${code}: ${(err || out).trim().slice(0, 300)}`));
        return;
      }
      if (parsed.is_error) { reject(new Error(String(parsed.result || 'claude error').slice(0, 300))); return; }
      resolve({ text: String(parsed.result || ''), cost: parsed.total_cost_usd || 0 });
    });
    child.stdin.end(prompt);
  });
}

function extractJson(text) {
  const t = text.replace(/```(?:json)?/gi, '');
  const a = t.indexOf('{');
  const b = t.lastIndexOf('}');
  if (a < 0 || b <= a) throw new Error('no JSON in claude reply');
  return JSON.parse(t.slice(a, b + 1));
}

let running = 0;
const queue = [];
function withSlot(fn) {
  return new Promise((resolve, reject) => {
    const go = () => {
      running++;
      fn().then(resolve, reject).finally(() => { running--; const n = queue.shift(); if (n) n(); });
    };
    if (running < MAX_PARALLEL) go(); else queue.push(go);
  });
}

const inflight = new Map(); // same words spoken twice at once => one claude call
async function forge(incantation, kind = 'spell') {
  const key = kind + ':' + normalizeIncantation(incantation);
  if (inflight.has(key)) return inflight.get(key);
  const ask = kind === 'enchant' ? enchantPrompt : userPrompt;
  const normalize = kind === 'enchant' ? normalizeEnchant : normalizeSpell;
  const p = withSlot(async () => {
    const t0 = Date.now();
    try {
      // spells are cast by saying their name: tell the forge which names are taken
      const avoid = kind === 'spell' ? Object.values(books.spell).map((sp) => sp && sp.name) : undefined;
      const { text, cost } = await runClaude(ask(incantation, avoid), kind);
      let raw;
      try { raw = extractJson(text); } catch {
        // One repair attempt: ask again, stricter.
        const again = await runClaude(`${ask(incantation, avoid)}\nYour last reply was not valid JSON. Output ONLY the JSON object.`, kind);
        raw = extractJson(again.text);
      }
      const spell = normalize(raw, incantation);
      spell.createdAt = Date.now();
      claudeStatus = { ok: true, detail: `claude -p (${MODEL})` };
      return { spell, source: 'claude', ms: Date.now() - t0, cost };
    } catch (e) {
      claudeStatus = { ok: false, detail: e.message };
      console.warn(`[forge] claude failed for "${incantation}": ${e.message}`);
      const spell = kind === 'enchant'
        ? normalizeEnchant({ name: 'Glimmering Edge', element: 'arcane', onHit: [{ type: 'explosion', radius: 1.5, damage: 5, knockback: 3 }] }, incantation)
        : normalizeSpell(fallbackSpell(incantation), incantation);
      return { spell, source: 'fallback', ms: Date.now() - t0, error: e.message };
    }
  });
  inflight.set(key, p);
  try { return await p; } finally { inflight.delete(key); }
}

// Generated sounds of a spell (server/spell_sounds.js); a no-op without an ElevenLabs key.
function withSounds(spell, key) {
  startSpellSounds(spell, key, (urls) => {
    if (books.spell[key] === spell && Object.keys(urls).length) { spell.soundUrls = urls; saveBook('spell'); }
  });
}

// ---------- http ----------
const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml', '.ico': 'image/x-icon',
};

function sendJson(res, code, obj) {
  res.writeHead(code, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(obj));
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

function readBody(req, limit = 8192) {
  return new Promise((resolve, reject) => {
    let size = 0; const chunks = [];
    req.on('data', (c) => { size += c.length; if (size > limit) { reject(new Error('too large')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  try {
    if (handleSoundRequest(req, res, url)) return;
    if ((url.pathname === '/api/spell' || url.pathname === '/api/enchant') && req.method === 'POST') {
      const kind = url.pathname === '/api/enchant' ? 'enchant' : 'spell';
      const book = books[kind];
      const body = JSON.parse(await readBody(req) || '{}');
      const incantation = String(body.incantation || '').trim().slice(0, 240);
      const key = normalizeIncantation(incantation);
      if (!key) { sendJson(res, 400, { error: 'say something!' }); return; }
      if (!body.fresh && book[key]) {
        // a cached spell whose sounds were never made (no key back then, or a failure): try again
        if (kind === 'spell' && book[key].sound && !book[key].soundUrls) withSounds(book[key], key);
        sendJson(res, 200, { spell: book[key], source: 'cache', ms: 0 });
        return;
      }
      const result = await forge(incantation, kind);
      if (result.source === 'claude') {
        book[key] = result.spell;
        saveBook(kind);
        // generated sounds: sets spell.soundId now, the files arrive a few seconds later
        if (kind === 'spell') withSounds(result.spell, key);
      }
      console.log(`[${kind}] "${incantation}" -> ${result.spell.name} (${result.source}, ${result.ms} ms, power ${result.spell.power})`);
      sendJson(res, 200, result);
      return;
    }
    // Network games: the host cleans a spell (or enchantment) that came from another player,
    // with the same rules as a forged one. No Claude call, so it is fast.
    if (url.pathname === '/api/validate' && req.method === 'POST') {
      const body = JSON.parse(await readBody(req, 65536) || '{}');
      const raw = body.spell && typeof body.spell === 'object' ? body.spell : {};
      const words = typeof raw.incantation === 'string' ? raw.incantation : '';
      const spell = body.kind === 'enchant' ? normalizeEnchant(raw, words) : normalizeSpell(raw, words);
      // the id of the spell's generated sounds travels with it (the files come by their own message)
      if (body.kind !== 'enchant' && typeof raw.soundId === 'string' && /^[0-9a-f]{12}$/.test(raw.soundId)) spell.soundId = raw.soundId;
      sendJson(res, 200, { spell });
      return;
    }
    if (url.pathname === '/api/transcribe' && req.method === 'POST') {
      const chunks = [];
      let size = 0;
      for await (const c of req) { size += c.length; if (size > 4e6) throw new Error('recording too long'); chunks.push(c); }
      const t0 = Date.now();
      // spell pages send the book's names: "?hints=Radius Lucis|Telum Ignis"
      const hints = String(url.searchParams.get('hints') || '').split('|').map((h) => h.trim().slice(0, 40)).filter(Boolean).slice(0, 120);
      const text = await transcribe(Buffer.concat(chunks), hints);
      console.log(`[voice] "${text}" (${Date.now() - t0} ms)`);
      sendJson(res, 200, { text });
      return;
    }
    if (url.pathname === '/api/spellbook' && req.method === 'GET') {
      sendJson(res, 200, { spells: books.spell, enchantments: books.enchant });
      return;
    }
    if (url.pathname === '/api/spellbook' && req.method === 'DELETE') {
      const kind = url.searchParams.get('kind') === 'enchant' ? 'enchant' : 'spell';
      const key = normalizeIncantation(url.searchParams.get('incantation'));
      if (!key) { sendJson(res, 400, { error: 'which one?' }); return; }
      delete books[kind][key];
      saveBook(kind);
      sendJson(res, 200, { ok: true });
      return;
    }
    if (url.pathname === '/api/status') {
      sendJson(res, 200, { model: MODEL, claude: claudeStatus, spells: Object.keys(books.spell).length, enchantments: Object.keys(books.enchant).length });
      return;
    }
    if (req.method !== 'GET') { res.writeHead(405); res.end(); return; }
    if (url.pathname.startsWith('/vendor/three/')) {
      serveFile(res, THREE_DIR, decodeURIComponent(url.pathname.slice('/vendor/three/'.length)));
      return;
    }
    serveFile(res, PUBLIC, decodeURIComponent(url.pathname === '/' ? 'index.html' : url.pathname.slice(1)));
  } catch (e) {
    sendJson(res, 500, { error: e.message });
  }
});

server.listen(PORT, HOST, () => {
  if (process.env.NO_STT !== '1') warmup();
  console.log(`\n  Spell Arena is running at  http://${HOST === '0.0.0.0' ? 'localhost' : HOST}:${PORT}\n`);
  console.log(`  Spell forge: ${CLAUDE_BIN} -p --model ${MODEL}   (set SPELL_MODEL=sonnet for richer spells)`);
  console.log(`  Spellbook:   ${DATA} (${Object.keys(books.spell).length} spells, ${Object.keys(books.enchant).length} enchantments)`);
  console.log(`  Sounds:      ${soundsEnabled() ? 'generated per spell (ElevenLabs)' : 'built-in (set ELEVENLABS_API_KEY for generated spell sounds)'}\n`);
});
