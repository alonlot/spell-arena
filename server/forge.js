// The spell forge: words -> a clean spell (or enchantment).
// Backends (env FORGE_BACKEND = api | cli | auto | offline):
//   api      Anthropic Messages API with the server's ANTHROPIC_API_KEY (server/forge_api.js)
//   cli      `claude -p` on this computer (local development, server/forge_cli.js)
//   offline  keyword spells (server/fallback.js), no Claude at all
//   auto     api if ANTHROPIC_API_KEY is set, else cli if `claude` is installed, else offline
// Every spell goes through the same normalizeSpell / normalizeEnchant (public/js/spell-schema.js),
// whatever backend made it. Any failure (and a used-up daily budget) gives the offline spell.
import fs from 'node:fs';
import path from 'node:path';
import { SYSTEM_PROMPT, ENCHANT_PROMPT, userPrompt, enchantPrompt } from './prompt.js';
import { fallbackSpell } from './fallback.js';
import { ApiForge, ForgeError, extractJson, usageCost } from './forge_api.js';
import { runClaude, cliAvailable, CLI_MODEL } from './forge_cli.js';
import { normalizeSpell, normalizeEnchant, normalizeIncantation } from '../public/js/spell-schema.js';

export function chooseBackend(env = process.env, hasCli = cliAvailable) {
  const want = String(env.FORGE_BACKEND || 'auto').toLowerCase();
  if (want === 'api' || want === 'cli' || want === 'offline') return want;
  if (env.ANTHROPIC_API_KEY) return 'api';
  if (hasCli()) return 'cli';
  return 'offline';
}

// ---------------------------------------------------------------- daily spend
/** Tokens and dollars of the forge per UTC day, kept in a file so a restart does not reset the cap. */
export class Spend {
  constructor(file, capUsd) {
    this.file = file;
    this.cap = capUsd;
    this.d = this._load();
  }

  static today() { return new Date().toISOString().slice(0, 10); }

  _load() {
    try {
      const d = JSON.parse(fs.readFileSync(this.file, 'utf8'));
      if (d && d.day === Spend.today()) return d;
    } catch { /* new day or no file */ }
    return { day: Spend.today(), usd: 0, forges: 0, input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };
  }

  _roll() {
    if (this.d.day !== Spend.today()) this.d = this._load();
  }

  add(usage) {
    this._roll();
    if (!usage) return;
    this.d.usd += usageCost(usage);
    this.d.input += usage.input_tokens || 0;
    this.d.output += usage.output_tokens || 0;
    this.d.cacheRead += usage.cache_read_input_tokens || 0;
    this.d.cacheWrite += usage.cache_creation_input_tokens || 0;
    if (this.file) {
      try { fs.writeFileSync(this.file, JSON.stringify(this.d)); } catch { /* read-only disk: keep counting in memory */ }
    }
  }

  forged() { this._roll(); this.d.forges++; }

  /** false once today's spend reached the cap (cap <= 0 = no cap). */
  ok() {
    this._roll();
    return !(this.cap > 0) || this.d.usd < this.cap;
  }

  status() {
    this._roll();
    return { day: this.d.day, usd: Math.round(this.d.usd * 10000) / 10000, cap: this.cap, forges: this.d.forges,
      tokens: { input: this.d.input, output: this.d.output, cacheRead: this.d.cacheRead, cacheWrite: this.d.cacheWrite } };
  }
}

// ---------------------------------------------------------------- the forge
export class Forge {
  /**
   * opts: backend, dataDir, api (an ApiForge, tests pass one with a mock baseURL), capUsd, parallel
   */
  constructor(opts = {}) {
    this.backend = opts.backend || chooseBackend();
    this.dataDir = opts.dataDir || null;
    this.parallel = opts.parallel || Number(process.env.SPELL_PARALLEL) || 3;
    this.api = this.backend === 'api' ? (opts.api || new ApiForge()) : null;
    const cap = opts.capUsd ?? (process.env.FORGE_DAILY_USD !== undefined && process.env.FORGE_DAILY_USD !== '' ? Number(process.env.FORGE_DAILY_USD) : 5);
    this.spend = new Spend(this.dataDir ? path.join(this.dataDir, 'spend.json') : null, cap);
    this.status = { ok: null, detail: 'not checked yet' };
    this.promptFiles = {};
    if (this.dataDir) {
      this.promptFiles = { spell: path.join(this.dataDir, 'system-prompt.txt'), enchant: path.join(this.dataDir, 'enchant-prompt.txt') };
      fs.writeFileSync(this.promptFiles.spell, SYSTEM_PROMPT);
      fs.writeFileSync(this.promptFiles.enchant, ENCHANT_PROMPT);
    }
    this._running = 0;
    this._queue = [];
    this._inflight = new Map();
  }

  /** Short words for logs and the status endpoint. */
  describe() {
    if (this.backend === 'api') return `Claude API (${this.api.model || (this.api.pinned || `newest "${this.api.family}" model`)})`;
    if (this.backend === 'cli') return `claude -p --model ${CLI_MODEL}`;
    return 'offline keyword spells (no Claude)';
  }

  /** The model's name for the status line (the CLI alias, the API model id, or "offline"). */
  modelName() {
    if (this.backend === 'api') return this.api.model || this.api.pinned || `newest ${this.api.family}`;
    if (this.backend === 'cli') return CLI_MODEL;
    return 'offline';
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
    try {
      let raw;
      let cost = 0;
      if (this.backend === 'offline') throw new ForgeError('offline', 'this server has no Claude forge (offline spells)');
      if (this.backend === 'api') {
        if (!this.spend.ok()) throw new ForgeError('budget', "the server's daily forge budget is used up; offline spells until tomorrow (UTC)");
        const system = kind === 'enchant' ? ENCHANT_PROMPT : SYSTEM_PROMPT;
        const user = kind === 'enchant' ? enchantPrompt(incantation) : userPrompt(incantation, avoid);
        let out;
        try {
          out = await this.api.forgeJson(system, user);
        } catch (e) {
          for (const u of e.usages || (e.usage ? [e.usage] : [])) this.spend.add(u);
          throw e;
        }
        for (const u of out.usages) { this.spend.add(u); cost += usageCost(u); }
        raw = out.raw;
      } else {
        const ask = kind === 'enchant' ? enchantPrompt : userPrompt;
        const r = await runClaude(ask(incantation, avoid), this.promptFiles[kind]);
        cost = r.cost;
        try { raw = extractJson(r.text); } catch {
          const again = await runClaude(`${ask(incantation, avoid)}\nYour last reply was not valid JSON. Output ONLY the JSON object.`, this.promptFiles[kind]);
          cost += again.cost;
          raw = extractJson(again.text);
        }
      }
      const spell = normalize(raw, incantation);
      spell.createdAt = Date.now();
      this.spend.forged();
      this.status = { ok: true, detail: this.describe() };
      return { spell, source: 'claude', ms: Date.now() - t0, cost };
    } catch (e) {
      if (!(e instanceof ForgeError && (e.code === 'offline' || e.code === 'budget'))) {
        this.status = { ok: false, detail: e.message };
        console.warn(`[forge] ${this.backend} failed for "${incantation}": ${e.message}`);
      }
      return { spell: offlineSpell(incantation, kind), source: 'fallback', ms: Date.now() - t0, error: e.message, code: e.code || 'error' };
    }
  }
}

export function offlineSpell(incantation, kind = 'spell') {
  return kind === 'enchant'
    ? normalizeEnchant({ name: 'Glimmering Edge', element: 'arcane', onHit: [{ type: 'explosion', radius: 1.5, damage: 5, knockback: 3 }] }, incantation)
    : normalizeSpell(fallbackSpell(incantation), incantation);
}
