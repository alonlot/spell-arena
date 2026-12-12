// Spell forge through the Anthropic Messages API (the online server: players need no Claude account).
//
// - The model is picked at run time: env FORGE_MODEL if set, else the newest model from the Models API
//   whose id contains FORGE_MODEL_FAMILY (default "opus"). The choice is cached.
// - The big system prompt (server/prompt.js) is the same one the `claude -p` path uses, sent as one
//   cached block (prompt caching), so every forge after the first one pays only a tenth for it.
// - The reply is the spell JSON as text, like the CLI path. A spell is recursive (onHit inside onHit) and
//   has open-ended look fields, which JSON-schema structured outputs cannot describe (no recursive
//   schemas, every object closed), so the server extracts the JSON and runs the same normalizeSpell
//   as every other path. One retry on malformed JSON.
// - Every failure becomes a ForgeError with a short code; server/forge.js then uses the offline forge.
import Anthropic from '@anthropic-ai/sdk';

export class ForgeError extends Error {
  constructor(code, message, extra = {}) {
    super(message);
    this.code = code;          // refusal | max_tokens | rate_limit | auth | overloaded | api | connection | bad_json | no_model
    Object.assign(this, extra);
  }
}

/** Text of the JSON object in a reply (tolerates ``` fences and prose around it). */
export function extractJson(text) {
  const t = String(text || '').replace(/```(?:json)?/gi, '');
  const a = t.indexOf('{');
  const b = t.lastIndexOf('}');
  if (a < 0 || b <= a) throw new ForgeError('bad_json', 'no JSON in the reply');
  try {
    return JSON.parse(t.slice(a, b + 1));
  } catch (e) {
    throw new ForgeError('bad_json', `the reply is not valid JSON (${e.message.slice(0, 80)})`);
  }
}

/** Newest model whose id contains `family` (Models API entries: {id, created_at}). */
export function pickNewest(models, family) {
  const f = String(family || '').toLowerCase();
  const list = models.filter((m) => m && typeof m.id === 'string' && m.id.toLowerCase().includes(f));
  list.sort((a, b) => (Date.parse(b.created_at) || 0) - (Date.parse(a.created_at) || 0));
  return list.length ? list[0].id : null;
}

export class ApiForge {
  /**
   * opts: apiKey, baseURL (tests point it at a mock), model (pinned), family, maxTokens, effort,
   * timeoutMs, maxRetries
   */
  constructor(opts = {}) {
    this.family = opts.family || process.env.FORGE_MODEL_FAMILY || 'opus';
    this.pinned = opts.model || process.env.FORGE_MODEL || '';
    this.maxTokens = Number(opts.maxTokens || process.env.FORGE_MAX_TOKENS) || 8000;
    this.effort = opts.effort || process.env.FORGE_EFFORT || 'low';
    const co = {
      timeout: Number(opts.timeoutMs || process.env.FORGE_TIMEOUT_MS) || 90000,
      maxRetries: opts.maxRetries ?? 1,
    };
    if (opts.apiKey) co.apiKey = opts.apiKey;
    if (opts.baseURL) co.baseURL = opts.baseURL;
    this.client = new Anthropic(co);
    this.model = this.pinned || null;
    this._picking = null;
  }

  /** The model to use (FORGE_MODEL, or the newest of the family from the Models API; cached). */
  async pickModel() {
    if (this.model) return this.model;
    if (!this._picking) {
      this._picking = (async () => {
        const all = [];
        try {
          for await (const m of this.client.models.list()) all.push(m);
        } catch (e) {
          throw mapError(e);
        }
        const id = pickNewest(all, this.family);
        if (!id) throw new ForgeError('no_model', `no model id contains "${this.family}" (set FORGE_MODEL or FORGE_MODEL_FAMILY)`);
        this.model = id;
        console.log(`  Forge model: ${id} (newest "${this.family}" model; set FORGE_MODEL to pin one)`);
        return id;
      })().finally(() => { this._picking = null; });
    }
    return this._picking;
  }

  /**
   * One Messages API call. Returns {text, usage, model}. Throws ForgeError.
   * system: the big stable prompt (cached); user: the incantation line.
   */
  async ask(system, user) {
    const model = await this.pickModel();
    let res;
    try {
      res = await this.client.messages.create({
        model,
        max_tokens: this.maxTokens,
        system: [{ type: 'text', text: system, cache_control: { type: 'ephemeral' } }],
        messages: [{ role: 'user', content: user }],
        ...(this.effort && this.effort !== 'none' ? { output_config: { effort: this.effort } } : {}),
      });
    } catch (e) {
      const fe = mapError(e);
      // the pinned or picked model is gone: pick again next time
      if (e instanceof Anthropic.NotFoundError && !this.pinned) this.model = null;
      throw fe;
    }
    const usage = res.usage || {};
    if (res.stop_reason === 'refusal') {
      const why = res.stop_details && res.stop_details.explanation ? `: ${String(res.stop_details.explanation).slice(0, 120)}` : '';
      throw new ForgeError('refusal', `the forge declined these words${why}`, { usage, model });
    }
    if (res.stop_reason === 'max_tokens') {
      throw new ForgeError('max_tokens', 'the spell was too long for the token limit', { usage, model });
    }
    const text = (res.content || []).filter((b) => b.type === 'text').map((b) => b.text).join('');
    return { text, usage, model: res.model || model };
  }

  /** Forge: ask, extract the JSON (one stricter retry on malformed JSON). Returns {raw, usage[], model}. */
  async forgeJson(system, user) {
    const usages = [];
    const first = await this.ask(system, user);
    usages.push(first.usage);
    try {
      return { raw: extractJson(first.text), usages, model: first.model };
    } catch (e) {
      if (!(e instanceof ForgeError) || e.code !== 'bad_json') throw e;
    }
    const again = await this.ask(system, `${user}\nYour last reply was not valid JSON. Output ONLY the JSON object.`);
    usages.push(again.usage);
    try {
      return { raw: extractJson(again.text), usages, model: again.model };
    } catch (e) {
      e.usages = usages;
      throw e;
    }
  }
}

/** SDK errors -> ForgeError (typed classes, most specific first). */
export function mapError(e) {
  if (e instanceof ForgeError) return e;
  if (e instanceof Anthropic.RateLimitError) return new ForgeError('rate_limit', 'the Claude API is rate limited, try again in a moment', { status: 429 });
  if (e instanceof Anthropic.AuthenticationError) return new ForgeError('auth', 'the server API key was refused', { status: 401 });
  if (e instanceof Anthropic.PermissionDeniedError) return new ForgeError('auth', 'the server API key may not use this model', { status: 403 });
  if (e instanceof Anthropic.NotFoundError) return new ForgeError('no_model', 'the model was not found', { status: 404 });
  if (e instanceof Anthropic.BadRequestError) return new ForgeError('api', `bad request: ${String(e.message).slice(0, 160)}`, { status: 400 });
  if (e instanceof Anthropic.APIConnectionTimeoutError) return new ForgeError('connection', 'the Claude API timed out');
  if (e instanceof Anthropic.APIConnectionError) return new ForgeError('connection', 'cannot reach the Claude API');
  if (e instanceof Anthropic.InternalServerError) return new ForgeError('overloaded', `the Claude API had an error (${e.status})`, { status: e.status });
  if (e instanceof Anthropic.APIError) return new ForgeError('api', `Claude API error ${e.status}: ${String(e.message).slice(0, 160)}`, { status: e.status });
  return new ForgeError('api', String((e && e.message) || e).slice(0, 200));
}

// ---------------------------------------------------------------- cost
// USD per million tokens. Defaults are the published prices of the current Opus model at the time of
// writing; set FORGE_PRICE_* when you pick another model (or when the prices change).
export function prices() {
  const n = (k, d) => (Number.isFinite(Number(process.env[k])) && process.env[k] !== '' && process.env[k] !== undefined ? Number(process.env[k]) : d);
  return {
    input: n('FORGE_PRICE_INPUT', 4),
    output: n('FORGE_PRICE_OUTPUT', 20),
    cacheRead: n('FORGE_PRICE_CACHE_READ', 0.2),
    cacheWrite: n('FORGE_PRICE_CACHE_WRITE', 5),
  };
}

/** USD of one response.usage. */
export function usageCost(u, p = prices()) {
  if (!u) return 0;
  return ((u.input_tokens || 0) * p.input + (u.output_tokens || 0) * p.output
    + (u.cache_read_input_tokens || 0) * p.cacheRead + (u.cache_creation_input_tokens || 0) * p.cacheWrite) / 1e6;
}
