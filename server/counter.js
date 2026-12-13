// Counter-spells for the Archivist boss (POST /api/counter). The boss has read the players' spellbooks: the
// host's game sends the spells they cast most, and the spell forge (the same `claude -p` path, system prompt,
// limits and normalizeSpell rules as /api/spell) writes ONE spell that answers them in a fair, readable way:
// a water ward against fire, a reflecting shield against projectiles, a slowing hush against beams.
//   body {spells: [{name, meaning, element, effects}] (1-3, most used first), boss: "archivist"}
//   -> 200 {spell, source: "claude" | "cache", ms}   or 4xx/5xx {error} (the game then writes an offline counter)
// Counters are cached by the spells they answer (memory and DATA_DIR/counters.json), so a party that keeps
// its favourite spells meets the same answer without a new forge call.
import fs from 'node:fs';
import path from 'node:path';
import { runClaude } from './forge_cli.js';
import { extractJson } from './forge.js';
import { takeBoth, isLoopback } from './guard.js';
import { normalizeSpell, ELEMENTS } from '../public/js/spell-schema.js';

export const BOSSES = {
  archivist: 'the Archivist, a huge undead librarian-archmage who floats above the floor of his library with a chained grimoire',
};
/** Kinds a boss never gets from a counter: they would hide him, multiply him or make the fight unreadable. */
const BANNED = new Set(['summon', 'morph', 'illusion', 'blink']);
const MAX_CACHE = 300;

const clip = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n);

/** The asked spells, cleaned: at most 3, short strings only. */
export function cleanAsk(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const s of list) {
    if (!s || typeof s !== 'object') continue;
    const name = clip(s.name, 40);
    if (!name) continue;
    const el = clip(s.element, 12).toLowerCase();
    out.push({ name, meaning: clip(s.meaning, 40), element: ELEMENTS.includes(el) ? el : 'arcane', effects: clip(s.effects, 160) });
    if (out.length >= 3) break;
  }
  return out;
}

export function counterKey(boss, list) {
  return boss + '|' + list.map((s) => `${s.name.toLowerCase()}/${s.element}`).join('|');
}

export function counterPrompt(list, boss = 'archivist') {
  const who = BOSSES[boss] || BOSSES.archivist;
  const lines = list.map((s, i) => `${i + 1}. "${s.name}"${s.meaning ? ` (${s.meaning})` : ''}, element ${s.element}${s.effects ? `: ${s.effects}` : ''}`);
  return `This time the caster is not a player. It is ${who}, the boss at the end of a dungeon.
He has read the players' spellbooks. These are the spells they cast most (most used first):
${lines.join('\n')}
Forge ONE spell that he casts to ANSWER these spells, above all the first one: a fair, readable counter that a player can see
coming and play around. Good answers: a water ward against fire, a reflecting shield against projectiles, a slowing hush
(a zone) against beams, an earth wall against lightning, a cleansing light against poison, frost against wind, a wind blast
against clouds and zones.
Rules:
- A defensive answer (barrier, shield, ward) stays on him ("at":"self"); an attacking answer flies at the players.
- No summon, no morph, no illusion, no blink, no revive. Normal power: the engine caps it like every spell.
- The flavor line is his dry remark about the spell he answers (for example "Fire? I have read about fire.").
- The name is short real Latin, 1-3 words, and the meaning is its plain English.
Return only the JSON spell.`;
}

function strip(list, depth = 0) {
  if (!Array.isArray(list) || depth > 3) return [];
  const out = [];
  for (const e of list) {
    if (!e || typeof e !== 'object') continue;
    const t = String(e.type || '').toLowerCase();
    if (BANNED.has(t)) continue;
    if (t === 'support' && String(e.kind || '') === 'revive') continue;
    const c = { ...e };
    for (const k of ['onHit', 'onExpire', 'fire']) if (Array.isArray(c[k])) c[k] = strip(c[k], depth + 1);
    out.push(c);
  }
  return out;
}

/** A forged reply -> a clean counter spell (the normal rules), or throws when nothing usable is left. */
export function cleanCounter(raw, list) {
  const r = raw && typeof raw === 'object' ? { ...raw } : {};
  r.effects = strip(r.effects);
  if (!r.effects.length) throw new Error('the counter had no usable effects');
  const spell = normalizeSpell(r, `counter to ${list.map((s) => s.name).join(', ')}`);
  spell.counters = list.map((s) => s.name);
  return spell;
}

export class Counter {
  /** forge: the server's Forge (its queue, its Claude check and its system prompt file). run: runClaude (tests swap it). */
  constructor({ forge, dataDir, run = runClaude }) {
    this.forge = forge;
    this.run = run;
    this.file = dataDir ? path.join(dataDir, 'counters.json') : '';
    this.cache = new Map();
    this.inflight = new Map();
    if (this.file && fs.existsSync(this.file)) {
      try {
        for (const [k, v] of Object.entries(JSON.parse(fs.readFileSync(this.file, 'utf8')))) this.cache.set(k, v);
      } catch { /* a broken cache file is ignored */ }
    }
  }

  cached(boss, list) {
    return this.cache.get(counterKey(boss, list)) || null;
  }

  _save() {
    if (!this.file) return;
    while (this.cache.size > MAX_CACHE) this.cache.delete(this.cache.keys().next().value);
    try { fs.writeFileSync(this.file, JSON.stringify(Object.fromEntries(this.cache))); } catch { /* read-only data dir */ }
  }

  /** -> {spell, source: "claude", ms} or {error, ms}. Never throws. */
  async counter(list, boss = 'archivist') {
    const key = counterKey(boss, list);
    if (this.inflight.has(key)) return this.inflight.get(key);
    const p = this._now(list, boss, key);
    this.inflight.set(key, p);
    try { return await p; } finally { this.inflight.delete(key); }
  }

  async _now(list, boss, key) {
    const t0 = Date.now();
    try {
      if (!this.forge.hasClaude()) throw new Error(this.forge.offline ? 'the forge is set to offline' : 'claude is not installed on the host');
      const ask = counterPrompt(list, boss);
      const sys = this.forge.promptFiles.spell;
      const r = await this.forge._slot(() => this.run(ask, sys));
      let raw;
      try { raw = extractJson(r.text); } catch {
        const again = await this.forge._slot(() => this.run(`${ask}\nYour last reply was not valid JSON. Output ONLY the JSON object.`, sys));
        raw = extractJson(again.text);
      }
      const spell = cleanCounter(raw, list);
      spell.createdAt = Date.now();
      this.cache.set(key, spell);
      this._save();
      return { spell, source: 'claude', ms: Date.now() - t0 };
    } catch (e) {
      console.warn(`[counter] no counter for ${list.map((s) => s.name).join(', ')}: ${e.message}`);
      return { error: e.message, ms: Date.now() - t0 };
    }
  }
}

/** The route: -> {status, json}. ctx {ip, pid, limits, counter}. */
export async function handleCounter(body, { ip, pid, limits, counter }) {
  const boss = BOSSES[String(body?.boss || 'archivist')] ? String(body?.boss || 'archivist') : 'archivist';
  const list = cleanAsk(body?.spells);
  if (!list.length) return { status: 400, json: { error: 'no spells to answer' } };
  const hit = body?.fresh ? null : counter.cached(boss, list);
  if (hit) return { status: 200, json: { spell: hit, source: 'cache', ms: 0 } };
  // only real forges count against the limits, like new spells
  const lim = takeBoth(limits.forgeIp, limits.forgePlayer, ip, pid);
  if (!lim.ok) return { status: 429, json: { error: `Too many new spells. Wait ${lim.retryAfter} s.`, retryAfter: lim.retryAfter } };
  if ((pid || !isLoopback(ip)) && !limits.forgeDay.take(pid || ip)) return { status: 429, json: { error: 'too many forges today' } };
  const r = await counter.counter(list, boss);
  if (!r.spell) return { status: 503, json: { error: r.error || 'no counter', ms: r.ms } };
  console.log(`[counter] ${list.map((s) => s.name).join(', ')} -> ${r.spell.name} (${r.source}, ${r.ms} ms, power ${r.spell.power})`);
  return { status: 200, json: { spell: r.spell, source: r.source, ms: r.ms } };
}
