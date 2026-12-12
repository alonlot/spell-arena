// Room list for online play. Dedicated Godot servers (game --dedicated) register here and send a
// heartbeat every few seconds; the game lists the rooms and joins one by its address and UDP port.
// A room that stops sending heartbeats for ROOM_TTL_S seconds disappears.
//
// Who may register: when LOBBY_SECRET is set, only callers that send it (header x-lobby-secret);
// without it only callers on this computer or a private network (a game server next to this one).
import crypto from 'node:crypto';

const MODES = ['coop', 'dungeon', 'pvp', 'practice'];
const MAX_ROOMS = 200;

const clean = (s, n) => String(s ?? '').replace(/[\u0000-\u001f[\]<>]/g, '').trim().slice(0, n);
const int = (v, lo, hi, d) => { const x = Math.round(Number(v)); return Number.isFinite(x) ? Math.min(hi, Math.max(lo, x)) : d; };

export function isPrivateIp(ip) {
  const a = String(ip || '').replace(/^::ffff:/, '');
  return a === '127.0.0.1' || a === '::1' || a === 'localhost' || /^10\./.test(a) || /^192\.168\./.test(a)
    || /^172\.(1[6-9]|2\d|3[01])\./.test(a) || /^f[cd][0-9a-f]{2}:/i.test(a) || /^fe80:/i.test(a);
}

export class Lobby {
  constructor({ ttlS = Number(process.env.ROOM_TTL_S) || 30, secret = process.env.LOBBY_SECRET || '' } = {}) {
    this.ttl = ttlS * 1000;
    this.secret = secret;
    this.rooms = new Map();   // id -> room
  }

  /** May this caller register rooms? */
  allowed(req, ip) {
    if (this.secret) {
      const got = Buffer.from(String(req.headers['x-lobby-secret'] || ''));
      const want = Buffer.from(this.secret);
      return got.length === want.length && crypto.timingSafeEqual(got, want);
    }
    return isPrivateIp(ip);
  }

  /**
   * Register or refresh a room. body: {id?, name, mode, players, max, phase, port, address?, version}.
   * address "" = the same host as this lobby server (the game uses the server's address then).
   * Returns the room (with its id) or throws.
   */
  heartbeat(body, ip, now = Date.now()) {
    this.sweep(now);
    let id = clean(body.id, 40);
    if (!/^[A-Za-z0-9_-]{6,40}$/.test(id)) id = '';
    const port = Math.round(Number(body.port));
    if (!(port >= 1 && port <= 65535)) throw new Error('a port 1-65535 is required');
    let address = clean(body.address, 120);
    if (address && !/^[A-Za-z0-9.:-]+$/.test(address)) throw new Error('bad address');
    // a game server on a private network (next to the lobby, or in the same Docker network) without a
    // public address: players use the lobby's own host name
    if (!address && !isPrivateIp(ip)) address = ip;
    const room = id && this.rooms.get(id);
    if (!room && this.rooms.size >= MAX_ROOMS) throw new Error('too many rooms');
    const r = room || { id: id || crypto.randomBytes(9).toString('base64url'), created: now };
    r.name = clean(body.name, 40) || 'Spell Arena room';
    r.mode = MODES.includes(body.mode) ? body.mode : 'coop';
    r.players = int(body.players, 0, 64, 0);
    r.max = int(body.max, 1, 64, 8);
    r.phase = body.phase === 'game' ? 'game' : 'lobby';
    r.port = port;
    r.address = address;
    r.version = clean(body.version, 40);
    r.last = now;
    this.rooms.set(r.id, r);
    return r;
  }

  remove(id) { return this.rooms.delete(String(id)); }

  sweep(now = Date.now()) {
    for (const [id, r] of this.rooms) if (now - r.last > this.ttl) this.rooms.delete(id);
  }

  /** Rooms for the game's list (newest heartbeat first is not needed: sorted by players, then name). */
  list(now = Date.now()) {
    this.sweep(now);
    return [...this.rooms.values()]
      .map(({ id, name, mode, players, max, phase, address, port, version }) => ({ id, name, mode, players, max, phase, address, port, version }))
      .sort((a, b) => b.players - a.players || a.name.localeCompare(b.name));
  }
}
