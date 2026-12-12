// Spellbooks kept by the server.
// - Local mode (default): one shared book per kind in data/spellbook.json and data/enchantments.json,
//   as before. It is also the forge cache: the same words give the same spell.
// - Public mode (PUBLIC_SERVER=1, the online server): every player has their own book
//   (data/players/<player id>.json, by the x-player-id header) and a shared forge cache
//   (data/forge-cache.json) answers words that anybody forged before, so they cost nothing.
import fs from 'node:fs';
import path from 'node:path';

const load = (f) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return {}; } };

export const MAX_PER_PLAYER = Number(process.env.BOOK_MAX_PER_PLAYER) || 400;
export const MAX_CACHE = Number(process.env.FORGE_CACHE_MAX) || 20000;

export class Books {
  constructor(dataDir, isPublic = process.env.PUBLIC_SERVER === '1') {
    this.dir = dataDir;
    this.public = isPublic;
    this.files = { spell: path.join(dataDir, 'spellbook.json'), enchant: path.join(dataDir, 'enchantments.json') };
    this.shared = { spell: load(this.files.spell), enchant: load(this.files.enchant) };
    this.cacheFile = path.join(dataDir, 'forge-cache.json');
    this.cache = isPublic ? load(this.cacheFile) : null;   // "spell:<key>" -> spell
    this.playerDir = path.join(dataDir, 'players');
    if (isPublic) fs.mkdirSync(this.playerDir, { recursive: true });
    this.players = new Map();   // id -> {spell, enchant}
    this._timers = {};
  }

  _later(name, file, getData) {
    clearTimeout(this._timers[name]);
    this._timers[name] = setTimeout(() => fs.writeFile(file, JSON.stringify(getData(), null, 1), () => {}), 300);
  }

  /** The book of one caller: {spell: {...}, enchant: {...}}. */
  of(pid) {
    if (!this.public || !pid) return this.shared;
    let b = this.players.get(pid);
    if (!b) {
      const d = load(path.join(this.playerDir, pid + '.json'));
      b = { spell: d.spell || {}, enchant: d.enchant || {} };
      this.players.set(pid, b);
      if (this.players.size > 2000) this.players.delete(this.players.keys().next().value);
    }
    return b;
  }

  save(pid, kind) {
    if (!this.public || !pid) {
      this._later('shared:' + kind, this.files[kind], () => this.shared[kind]);
      return;
    }
    const b = this.of(pid);
    for (const k of ['spell', 'enchant']) {
      const keys = Object.keys(b[k]);
      // a full book forgets its oldest pages
      if (keys.length > MAX_PER_PLAYER) {
        keys.sort((x, y) => (b[k][x].createdAt || 0) - (b[k][y].createdAt || 0));
        for (const x of keys.slice(0, keys.length - MAX_PER_PLAYER)) delete b[k][x];
      }
    }
    this._later('p:' + pid, path.join(this.playerDir, pid + '.json'), () => b);
  }

  /** A spell forged before for these words (any player), or null. */
  cached(kind, key, pid) {
    const own = this.of(pid)[kind][key];
    if (own) return own;
    if (this.cache) return this.cache[kind + ':' + key] || null;
    return null;
  }

  remember(kind, key, spell, pid) {
    this.of(pid)[kind][key] = spell;
    this.save(pid, kind);
    if (this.cache) {
      this.cache[kind + ':' + key] = spell;
      const keys = Object.keys(this.cache);
      if (keys.length > MAX_CACHE) delete this.cache[keys[0]];
      this._later('cache', this.cacheFile, () => this.cache);
    }
  }

  /** Names in the caller's spellbook (the forge avoids names that sound alike). */
  names(pid) {
    return Object.values(this.of(pid).spell).map((sp) => sp && sp.name);
  }
}
