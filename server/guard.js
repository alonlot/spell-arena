// Protection for an online server (the API key costs money): access code, rate limits, client ids.
import crypto from 'node:crypto';

/** The caller's address. Behind a reverse proxy set TRUST_PROXY=1 to read X-Forwarded-For. */
export function clientIp(req, trustProxy = process.env.TRUST_PROXY === '1') {
  if (trustProxy) {
    const xf = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
    if (xf) return xf;
  }
  return String(req.socket.remoteAddress || '').replace(/^::ffff:/, '');
}

/** A player's id (random, made by the game on first run): 16-32 hex characters, or "". */
export function playerId(req) {
  const id = String(req.headers['x-player-id'] || '').toLowerCase();
  return /^[0-9a-f]{16,32}$/.test(id) ? id : '';
}

/** true when the request carries the server code (or the server has none). Timing-safe. */
export function codeOk(req, code = process.env.SERVER_CODE || '') {
  if (!code) return true;
  const got = Buffer.from(String(req.headers['x-server-code'] || ''));
  const want = Buffer.from(code);
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}

/**
 * Token buckets: `rate` tokens per minute, at most `burst` saved up.
 * take(key) -> {ok, retryAfter (s)}. Old buckets are dropped now and then.
 */
export class Limiter {
  constructor(perMinute, burst = perMinute) {
    this.rate = perMinute / 60;
    this.burst = burst;
    this.b = new Map();
    this._sweep = Date.now();
  }

  take(key, now = Date.now()) {
    if (!(this.rate > 0)) return { ok: true, retryAfter: 0 };
    let b = this.b.get(key);
    if (!b) { b = { tokens: this.burst, t: now }; this.b.set(key, b); }
    b.tokens = Math.min(this.burst, b.tokens + ((now - b.t) / 1000) * this.rate);
    b.t = now;
    if (now - this._sweep > 600000) this._clean(now);
    if (b.tokens >= 1) { b.tokens -= 1; return { ok: true, retryAfter: 0 }; }
    return { ok: false, retryAfter: Math.ceil((1 - b.tokens) / this.rate) };
  }

  _clean(now) {
    this._sweep = now;
    for (const [k, b] of this.b) if (now - b.t > 3600000) this.b.delete(k);
  }
}

/** Count per key per UTC day (for example forges per player per day). */
export class DailyCount {
  constructor(max) { this.max = max; this.day = ''; this.n = new Map(); }

  take(key) {
    const d = new Date().toISOString().slice(0, 10);
    if (d !== this.day) { this.day = d; this.n.clear(); }
    if (!(this.max > 0)) return true;
    const c = this.n.get(key) || 0;
    if (c >= this.max) return false;
    this.n.set(key, c + 1);
    return true;
  }
}

const num = (k, d) => (process.env[k] !== undefined && process.env[k] !== '' && Number.isFinite(Number(process.env[k])) ? Number(process.env[k]) : d);

/** The limits of one server, from env (see .env.example). */
export function makeLimits() {
  return {
    forgeIp: new Limiter(num('FORGE_PER_MIN_IP', 6), num('FORGE_BURST', 4)),
    forgePlayer: new Limiter(num('FORGE_PER_MIN_PLAYER', 4), num('FORGE_BURST', 4)),
    forgeDay: new DailyCount(num('FORGE_PER_DAY_PLAYER', 150)),
    speechIp: new Limiter(num('SPEECH_PER_MIN_IP', 40), 10),
    speechPlayer: new Limiter(num('SPEECH_PER_MIN_PLAYER', 30), 8),
    otherIp: new Limiter(num('API_PER_MIN_IP', 240), 60),
  };
}

/** Check an IP bucket and a player bucket together. {ok, retryAfter}. */
export function takeBoth(ipLim, plLim, ip, pid) {
  const a = ipLim.take(ip);
  if (!a.ok) return a;
  return pid ? plLim.take(pid) : a;
}
