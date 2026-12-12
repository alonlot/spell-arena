// The spell forge: words -> a clean spell (or enchantment), with `claude -p` (Claude Code on this
// computer, logged in). Without it (not installed, not logged in, an error, a timeout) the words get an
// offline keyword spell (server/fallback.js). Env FORGE_BACKEND=offline turns Claude off.
// Every spell goes through the same normalizeSpell / normalizeEnchant (public/js/spell-schema.js).
import fs from 'node:fs';
import path from 'node:path';
import { SYSTEM_PROMPT, ENCHANT_PROMPT, userPrompt, enchantPrompt } from './prompt.js';
import { fallbackSpell } from './fallback.js';
import { runClaude, cliAvailable, CLI_MODEL, CLAUDE_BIN } from './forge_cli.js';
import { normalizeSpell, normalizeEnchant, normalizeIncantation } from '../public/js/spell-schema.js';

/** Text of the JSON object in a reply (tolerates ``` fences and prose around it). */
export function extractJson(text) {
  const t = String(text || '').replace(/```(?:json)?/gi, '');
  const a = t.indexOf('{');
  const b = t.lastIndexOf('}');
  if (a < 0 || b <= a) throw new Error('no JSON in the reply');
  return JSON.parse(t.slice(a, b + 1));
}

export function offlineSpell(incantation, kind = 'spell') {
  return kind === 'enchant'
    ? normalizeEnchant({ name: 'Glimmering Edge', element: 'arcane', onHit: [{ type: 'explosion', radius: 1.5, damage: 5, knockback: 3 }] }, incantation)
    : normalizeSpell(fallbackSpell(incantation), incantation);
}

export class Forge {
  constructor({ dataDir, parallel } = {}) {
    this.offline = String(process.env.FORGE_BACKEND || '').toLowerCase() === 'offline';
    this.parallel = parallel || Number(process.env.SPELL_PARALLEL) || 3;
    this.status = { ok: null, detail: 'not checked yet' };
    this.promptFiles = { spell: path.join(dataDir, 'system-prompt.txt'), enchant: path.join(dataDir, 'enchant-prompt.txt'),
      test: path.join(dataDir, 'selftest-prompt.txt') };
    fs.writeFileSync(this.promptFiles.spell, SYSTEM_PROMPT);
    fs.writeFileSync(this.promptFiles.enchant, ENCHANT_PROMPT);
    fs.writeFileSync(this.promptFiles.test, 'You check that this program can reach you. Answer with one word.');
    this._running = 0;
    this._queue = [];
    this._inflight = new Map();
    this._cli = { t: 0, ok: false };
  }

  /** Is `claude` installed? (looked up again every 20 s, so installing it while the game runs works) */
  hasClaude() {
    if (this.offline) return false;
    if (Date.now() - this._cli.t > 20000) this._cli = { t: Date.now(), ok: cliAvailable() };
    return this._cli.ok;
  }

  describe() {
    if (this.offline) return 'offline keyword spells (FORGE_BACKEND=offline)';
    return this.hasClaude() ? `claude -p --model ${CLI_MODEL}` : `offline keyword spells ("${CLAUDE_BIN}" not found)`;
  }

  /** A tiny real forge call: is Claude Code installed and logged in? {ok, detail, ms} */
  async selftest() {
    const t0 = Date.now();
    if (this.offline) return { ok: false, detail: 'FORGE_BACKEND=offline', ms: 0 };
    this._cli.t = 0;
    if (!this.hasClaude()) return { ok: false, missing: true, detail: `"${CLAUDE_BIN}" was not found on this computer`, ms: 0 };
    try {
      const r = await runClaude('Reply with exactly the word: ready', this.promptFiles.test, 60000);
      const ok = /ready/i.test(r.text) || r.text.trim().length > 0;
      this.status = { ok, detail: this.describe() };
      return { ok, detail: ok ? 'claude -p answered' : 'claude -p gave an empty answer', ms: Date.now() - t0 };
    } catch (e) {
      this.status = { ok: false, detail: e.message };
      return { ok: false, detail: e.message, ms: Date.now() - t0 };
    }
  }

  _slot(fn) {
    return new Promise((resolve, reject) => {
      const go = () => {
        this._running++;
        fn().then(resolve, reject).finally(() => { this._running--; const n = this._queue.shift(); if (n) n(); });
      };
      if (this._running < this.parallel) go(); else this._queue.push(go);
    });
  }

  /** The words -> {spell, source: "claude"|"fallback", ms, error?, cost?}. Never throws. */
  async forge(incantation, kind = 'spell', avoid = undefined) {
    const key = kind + ':' + normalizeIncantation(incantation);
    if (this._inflight.has(key)) return this._inflight.get(key);
    const p = this._slot(() => this._forgeNow(incantation, kind, avoid));
    this._inflight.set(key, p);
    try { return await p; } finally { this._inflight.delete(key); }
  }

  async _forgeNow(incantation, kind, avoid) {
    const t0 = Date.now();
    const normalize = kind === 'enchant' ? normalizeEnchant : normalizeSpell;
    const ask = kind === 'enchant' ? enchantPrompt : userPrompt;
    try {
      if (!this.hasClaude()) throw new Error(this.offline ? 'the forge is set to offline' : `"${CLAUDE_BIN}" is not installed on the host`);
      const r = await runClaude(ask(incantation, avoid), this.promptFiles[kind]);
      let cost = r.cost;
      let raw;
      try { raw = extractJson(r.text); } catch {
        // One repair attempt: ask again, stricter.
        const again = await runClaude(`${ask(incantation, avoid)}\nYour last reply was not valid JSON. Output ONLY the JSON object.`, this.promptFiles[kind]);
        cost += again.cost;
        raw = extractJson(again.text);
      }
      const spell = normalize(raw, incantation);
      spell.createdAt = Date.now();
      this.status = { ok: true, detail: this.describe() };
      return { spell, source: 'claude', ms: Date.now() - t0, cost };
    } catch (e) {
      this.status = { ok: false, detail: e.message };
      console.warn(`[forge] no Claude spell for "${incantation}": ${e.message}`);
      return { spell: offlineSpell(incantation, kind), source: 'fallback', ms: Date.now() - t0, error: e.message };
    }
  }
}
