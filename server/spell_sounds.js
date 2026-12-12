// Per-spell generated sounds (ElevenLabs Sound Effects API).
// After a spell is forged, startSpellSounds() turns its "sound" prompts into short mp3 files in
// data/sounds/<soundId>_<kind>.mp3. It never blocks the forge: the spell is returned at once and
// the files arrive a few seconds later. The game polls GET /api/sounds/<soundId>.json and then
// downloads GET /api/sounds/<soundId>_<kind>.mp3 (see handleSoundRequest).
//
// Env: ELEVENLABS_API_KEY (missing = no sounds, silently), SPELL_SOUNDS=0 turns generation off.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const API = 'https://api.elevenlabs.io/v1/sound-generation';
const FORMAT = 'mp3_44100_96'; // 12 KB/s: cast + impact + flight stay under ~90 KB
export const KINDS = ['cast', 'impact', 'flight'];
const DURATION = { cast: 1.3, impact: 2.2, flight: 3.0 };
const MAX_BYTES = 150 * 1024;   // per spell, all kinds together (multiplayer sends them to other players)
const MAX_PARALLEL = 2;
const FILE_RE = /^([0-9a-f]{12})_(cast|impact|flight)\.mp3$/;

let dir = path.join(process.cwd(), 'data', 'sounds');
const jobs = new Map();   // soundId -> {pending: Set<kind>, failed: Set<kind>}
let running = 0;
const queue = [];
let warned = false;

export function configure({ dataDir } = {}) {
  if (dataDir) dir = path.join(dataDir, 'sounds');
}

export function soundsEnabled() {
  if (process.env.SPELL_SOUNDS === '0') return false;
  return Boolean(process.env.ELEVENLABS_API_KEY);
}

// Stable id from the spellbook key (normalized incantation).
export function soundId(key) {
  return crypto.createHash('sha1').update(String(key)).digest('hex').slice(0, 12);
}

const fileOf = (id, kind) => path.join(dir, `${id}_${kind}.mp3`);
const urlOf = (id, kind) => `/api/sounds/${id}_${kind}.mp3`;

function readyUrls(id, kinds) {
  const out = {};
  for (const k of kinds) if (fs.existsSync(fileOf(id, k))) out[k] = urlOf(id, k);
  return out;
}

function slot(fn) {
  return new Promise((resolve, reject) => {
    const go = () => {
      running++;
      fn().then(resolve, reject).finally(() => { running--; const n = queue.shift(); if (n) n(); });
    };
    if (running < MAX_PARALLEL) go(); else queue.push(go);
  });
}

async function request(text, kind, loop) {
  const body = { text, duration_seconds: DURATION[kind], prompt_influence: 0.45 };
  if (loop) { body.loop = true; body.model_id = 'eleven_text_to_sound_v2'; }
  const res = await fetch(`${API}?output_format=${FORMAT}`, {
    method: 'POST',
    headers: { 'xi-api-key': process.env.ELEVENLABS_API_KEY || '', 'Content-Type': 'application/json', Accept: 'audio/mpeg' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(45000),
  });
  if (!res.ok) {
    const detail = (await res.text().catch(() => '')).slice(0, 200);
    const err = new Error(`HTTP ${res.status} ${detail}`);
    err.status = res.status;
    throw err;
  }
  return Buffer.from(await res.arrayBuffer());
}

async function generateOne(id, kind, text) {
  let buf;
  try {
    buf = await request(text, kind, kind === 'flight');
  } catch (e) {
    // the loop option needs a newer model: try once more without it (the game crossfades the loop)
    if (kind === 'flight' && e.status >= 400 && e.status < 500 && e.status !== 401) buf = await request(text, kind, false);
    else throw e;
  }
  if (buf.length < 200 || buf.length > MAX_BYTES) throw new Error(`bad audio size ${buf.length}`);
  fs.mkdirSync(dir, { recursive: true });
  const tmp = fileOf(id, kind) + '.part';
  fs.writeFileSync(tmp, buf);
  fs.renameSync(tmp, fileOf(id, kind));
  return buf.length;
}

/**
 * Starts generating the spell's sounds in the background. Sets spell.soundId at once (when the spell
 * has sound prompts and generation is on) and calls onReady(urls) when all files are done, where urls
 * is {cast?: "/api/sounds/..mp3", impact?, flight?}. Returns the soundId or null.
 */
export function startSpellSounds(spell, key, onReady = () => {}) {
  const prompts = spell && spell.sound;
  if (!prompts || typeof prompts !== 'object') return null;
  const kinds = KINDS.filter((k) => typeof prompts[k] === 'string' && prompts[k].length >= 3);
  if (!kinds.length) return null;
  const id = soundId(key || spell.name || '');
  const have = readyUrls(id, kinds);
  if (Object.keys(have).length === kinds.length) {
    spell.soundId = id;
    spell.soundUrls = have;
    setImmediate(() => onReady(have));
    return id;
  }
  if (!soundsEnabled()) {
    if (!warned && process.env.SPELL_SOUNDS !== '0') {
      warned = true;
      console.log('[sounds] ELEVENLABS_API_KEY is not set: spells use the built-in sounds');
    }
    return null;
  }
  spell.soundId = id;
  if (jobs.has(id)) return id;
  const job = { pending: new Set(kinds.filter((k) => !have[k])), failed: new Set() };
  jobs.set(id, job);
  const t0 = Date.now();
  Promise.all([...job.pending].map((kind) => slot(() => generateOne(id, kind, prompts[kind]))
    .catch((e) => { job.failed.add(kind); console.warn(`[sounds] ${kind} for "${spell.name}" failed: ${e.message}`); })
    .finally(() => job.pending.delete(kind))))
    .then(() => {
      const urls = readyUrls(id, kinds);
      console.log(`[sounds] "${spell.name}": ${Object.keys(urls).join(', ') || 'none'} (${Date.now() - t0} ms)`);
      onReady(urls);
      setTimeout(() => jobs.delete(id), 60000);
    });
  return id;
}

/** Handles GET /api/sounds/<id>.json and GET /api/sounds/<id>_<kind>.mp3. Returns true if it answered. */
export function handleSoundRequest(req, res, url) {
  if (!url.pathname.startsWith('/api/sounds/') || req.method !== 'GET') return false;
  const name = url.pathname.slice('/api/sounds/'.length);
  const status = /^([0-9a-f]{12})\.json$/.exec(name);
  if (status) {
    const id = status[1];
    const job = jobs.get(id);
    const sounds = readyUrls(id, KINDS);
    res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify({ id, pending: Boolean(job && job.pending.size), sounds }));
    return true;
  }
  const m = FILE_RE.exec(name);
  if (!m) { res.writeHead(404); res.end('not found'); return true; }
  const file = fileOf(m[1], m[2]);
  fs.stat(file, (err, st) => {
    if (err || !st.isFile()) { res.writeHead(404); res.end('not found'); return; }
    res.writeHead(200, { 'Content-Type': 'audio/mpeg', 'Content-Length': st.size, 'Cache-Control': 'public, max-age=86400' });
    fs.createReadStream(file).pipe(res);
  });
  return true;
}
