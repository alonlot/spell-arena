import * as THREE from 'three';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';
import { ShaderPass } from 'three/addons/postprocessing/ShaderPass.js';
import { Physics } from './physics.js';
import { VFX } from './vfx.js';
import { World } from './world.js';
import { Audio } from './audio.js';
import { UI } from './ui.js';
import { Voice } from './voice.js';
import { SpellSystem } from './spells.js';
import { Player } from './player.js';
import { Bot } from './bot.js';
import { KITS } from './presets.js';
import { normalizeSpell, normalizeIncantation, normalizeEnchant, ENCHANT_COST } from './spell-schema.js';
import { MiniMap } from './minimap.js';
import { Pickup, WEAPONS } from './weapons.js';
import { heightAt, slopeAt, WATER_Y, CASTLE } from './terrain.js';
import { inBounds } from './physics.js';

const ENCHANT_RE = /^(please\s+)?(enchant|imbue|infuse|bless|curse|empower|enchantment)\b|\benchant(ment)?\b/i;

const $ = (id) => document.getElementById(id);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const SLOT_COUNT = 6;

class Game {
  constructor() {
    this.renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance' });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 1.5));
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.05;
    $('app').appendChild(this.renderer.domElement);

    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(75, 1, 0.05, 900);
    this.scene.add(this.camera);

    this.composer = new EffectComposer(this.renderer);
    this.composer.addPass(new RenderPass(this.scene, this.camera));
    // Replace NaN pixels before bloom; bloom would blur one bad pixel into a black block.
    this.composer.addPass(new ShaderPass({
      uniforms: { tDiffuse: { value: null } },
      vertexShader: 'varying vec2 vUv; void main() { vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: 'uniform sampler2D tDiffuse; varying vec2 vUv; void main() { vec4 c = texture2D(tDiffuse, vUv); if (any(isnan(c)) || any(isinf(c))) c = vec4(0.0, 0.0, 0.0, 1.0); gl_FragColor = c; }',
    }));
    this.bloom = new UnrealBloomPass(new THREE.Vector2(256, 256), 0.8, 0.45, 0.85);
    this.composer.addPass(this.bloom);
    this.composer.addPass(new OutputPass());

    this.physics = new Physics();
    this.vfx = new VFX(this.scene);
    this.world = new World(this.scene, this.physics, this.vfx);
    this.audio = new Audio();
    this.spells = new SpellSystem(this);
    this.ui = new UI(this);
    this.player = new Player(this);
    this.actors = [this.player];
    this.pickups = [];
    this.minimap = new MiniMap(this.world, $('minimap'), $('bigmap-canvas'));
    this.mapOpen = false;
    this.voice = new Voice({
      onInterim: (t) => this.ui.ptt('live', `🗣 ${esc(t) || '<i>listening…</i>'}`),
      onFinal: (t) => this.onSpoken(t),
      onError: (msg) => { this.ui.ptt('bad', esc(msg)); this.pttHeld = false; },
    });

    this.slots = new Array(SLOT_COUNT).fill(null);
    this.slotUsed = new Array(SLOT_COUNT).fill(0);
    this.selected = 0;
    this.book = {};
    this.enchants = {};
    this.newKeys = new Set();
    this.mode = 'menu';
    this.state = 'menu'; // menu | playing | paused | dead
    this.keys = {};
    this.sens = 1;
    this.wave = 0;
    this.kills = 0;
    this.intermission = 0;
    this.weavingCount = 0;
    this.pttHeld = false;
    this.time = 0;
    this.respawns = [];

    this.bindInput();
    this.resize();
    window.addEventListener('resize', () => this.resize());
    this.loadBook();
    this.ui.pttIdle();
    this.last = performance.now();
    this.renderer.setAnimationLoop(() => this.frame());
  }

  // ---------- setup ----------
  async loadBook() {
    try {
      const [b, s] = await Promise.all([fetch('/api/spellbook').then((r) => r.json()), fetch('/api/status').then((r) => r.json())]);
      for (const [k, spell] of Object.entries(b.spells || {})) this.book[k] = { ...normalizeSpell(spell, spell.incantation), createdAt: spell.createdAt || 0 };
      for (const [k, en] of Object.entries(b.enchantments || {})) this.enchants[k] = { ...normalizeEnchant(en, en.incantation), createdAt: en.createdAt || 0 };
      // pre-fill slots with the most recent spells
      const recent = Object.values(this.book).sort((a, b2) => a.createdAt - b2.createdAt);
      recent.slice(-SLOT_COUNT).forEach((sp, i) => { this.slots[i] = sp; });
      this.player.writePage(recent[recent.length - 1] || null, recent.length);
      $('status-line').innerHTML = `Spell forge: <code>claude -p --model ${esc(s.model)}</code> · ${Object.keys(this.book).length} spells and ${Object.keys(this.enchants).length} enchantments in your spellbook`
        + (this.voice.supported ? '' : '<br>⚠ This browser has no speech recognition. Use Chrome or Edge for voice, or press Enter to type spells.');
    } catch {
      $('status-line').textContent = 'Cannot reach the spell server. Start it with: npm start';
    }
  }

  resize() {
    const w = window.innerWidth, h = window.innerHeight;
    this.renderer.setSize(w, h);
    this.composer.setSize(w, h);
    this.bloom.setSize(w, h);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    const pr = this.renderer.getPixelRatio();
    this.vfx.setScale((h * pr) / (2 * Math.tan(THREE.MathUtils.degToRad(this.camera.fov / 2))));
  }

  bindInput() {
    const canvas = this.renderer.domElement;
    document.addEventListener('keydown', (e) => {
      if (this.typing) {
        if (e.code === 'Escape') this.closeTypebox(false);
        return;
      }
      if (e.code === 'Tab' || (e.code === 'KeyB' && (this.state === 'playing' || this.bookOpen))) { e.preventDefault(); if (!e.repeat) this.toggleBook(); return; }
      if (e.code === 'KeyM' && !e.repeat && (this.state === 'playing' || this.mapOpen)) { this.toggleMap(); return; }
      if (e.code === 'Escape' && this.mapOpen) { this.toggleMap(); return; }
      this.keys[e.code] = true;
      if (this.state !== 'playing') return;
      if (e.code === 'KeyV' && !e.repeat) this.pttDown();
      if (e.code === 'KeyE' && !e.repeat) this.takePickup();
      if (e.code === 'KeyQ' && !e.repeat) this.castSlot(this.selected);
      if (e.code.startsWith('Digit')) {
        const n = +e.code.slice(5) - 1;
        if (n >= 0 && n < SLOT_COUNT) this.selected = n;
      }
      if (e.code === 'Enter') { e.preventDefault(); this.openTypebox(); }
      if (e.code === 'Space') e.preventDefault();
    });
    document.addEventListener('keyup', (e) => {
      this.keys[e.code] = false;
      if (e.code === 'KeyV') this.pttUp();
    });
    window.addEventListener('blur', () => { this.keys = {}; this.pttUp(); });
    canvas.addEventListener('mousedown', (e) => {
      if (this.state === 'playing' && document.pointerLockElement !== canvas) { canvas.requestPointerLock(); return; }
      if (this.state !== 'playing') return;
      if (e.button === 0) { this.player.attack(); this.mouseHeld = true; }
      if (e.button === 2) this.castSlot(this.selected);
      if (e.button === 3 || e.button === 4) { e.preventDefault(); this.pttDown(); }
    });
    document.addEventListener('mouseup', (e) => {
      if (e.button === 0) this.mouseHeld = false;
      if (e.button === 3 || e.button === 4) { e.preventDefault(); this.pttUp(); }
    });
    canvas.addEventListener('auxclick', (e) => e.preventDefault());
    canvas.addEventListener('contextmenu', (e) => e.preventDefault());
    document.addEventListener('mousemove', (e) => {
      if (document.pointerLockElement === canvas && this.state === 'playing') this.player.look(e.movementX, e.movementY, this.sens);
    });
    document.addEventListener('wheel', (e) => {
      if (this.state !== 'playing') return;
      this.selected = (this.selected + (e.deltaY > 0 ? 1 : SLOT_COUNT - 1)) % SLOT_COUNT;
    }, { passive: true });
    document.addEventListener('pointerlockchange', () => {
      const locked = document.pointerLockElement === canvas;
      if (!locked && this.state === 'playing' && !this.typing && !this.bookOpen && !this.mapOpen) this.pause();
    });

    $('btn-battle').onclick = () => this.start('battle');
    $('btn-practice').onclick = () => this.start('practice');
    $('btn-resume').onclick = () => this.resume();
    $('btn-quit').onclick = () => this.toMenu();
    $('btn-retry').onclick = () => this.start(this.mode);
    $('btn-menu').onclick = () => this.toMenu();
    $('opt-tts').onchange = (e) => { this.audio.tts = e.target.checked; };
    $('opt-sens').oninput = (e) => { this.sens = +e.target.value; };
    document.querySelectorAll('#tabs .tab').forEach((t) => { t.onclick = () => { this.ui.bookTab = t.dataset.tab; this.ui.bookSel = null; this.ui.renderBook(); }; });
    $('typein').addEventListener('keydown', (e) => {
      if (e.code === 'Enter') { e.preventDefault(); this.closeTypebox(true); }
    });
  }

  // ---------- game flow ----------
  start(mode) {
    this.audio.init();
    this.mode = mode;
    this.clearBots();
    this.spells.clear();
    this.ui.clearNumbers();
    this.player.reset(this.world.playerSpawn[mode]);
    this.player.setWeapon({ type: 'staff', enchant: null });
    this.player.practiceImmortal = mode === 'practice';
    this.wave = 0; this.kills = 0; this.intermission = mode === 'battle' ? 6 : 0; this.respawns = [];
    this.resetPickups();
    if (mode === 'practice') this.spawnDummies();
    this.bookOpen = false; this.mapOpen = false;
    ['menu', 'pause', 'gameover', 'book', 'bigmap'].forEach((id) => $(id).classList.add('hidden'));
    this.ui.show(true);
    this.ui.pttIdle();
    this.state = 'playing';
    this.renderer.domElement.requestPointerLock();
    this.ui.feed(mode === 'battle'
      ? 'Knights and wizards march on Castle Greywatch. Speak your first spell!'
      : 'Practice in the castle yard. Weapons wait in the armory (<b>E</b> to take).');
  }

  pause() {
    this.state = 'paused';
    this.pttUp();
    $('pause').classList.remove('hidden');
  }

  resume() {
    $('pause').classList.add('hidden');
    this.state = 'playing';
    this.last = performance.now();
    this.renderer.domElement.requestPointerLock();
  }

  toMenu() {
    this.state = 'menu';
    this.mode = 'menu';
    this.clearBots();
    this.spells.clear();
    this.ui.clearNumbers();
    this.bookOpen = false; this.mapOpen = false;
    ['pause', 'gameover', 'book', 'bigmap'].forEach((id) => $(id).classList.add('hidden'));
    $('menu').classList.remove('hidden');
    this.ui.show(false);
    if (document.pointerLockElement) document.exitPointerLock();
  }

  clearBots() {
    for (const a of this.actors) if (a !== this.player) a.dispose();
    this.actors = [this.player];
  }

  spawnBot(opts) {
    const b = new Bot(this, opts);
    this.actors.push(b);
    this.vfx.burst({ pos: b.center, count: 50, color: '#' + b.orbColor.getHexString(), color2: '#ffffff', speed: 5, size: 0.9, life: 0.7 });
    this.vfx.ring(b.pos.clone().setY(0.1), '#' + b.orbColor.getHexString(), 2.5, 0.6);
    return b;
  }

  // A dry, flat, open spot on the terrain at a distance from the player.
  spawnPoint(minD = 26, maxD = 46, needLos = false) {
    const p0 = this.player.pos;
    for (let i = 0; i < 60; i++) {
      const a = Math.random() * Math.PI * 2, r = minD + Math.random() * (maxD - minD);
      const x = p0.x + Math.cos(a) * r, z = p0.z + Math.sin(a) * r;
      const p = new THREE.Vector3(x, 0, z);
      if (!inBounds(p, 8)) continue;
      const h = heightAt(x, z);
      if (h < WATER_Y + 0.3 || slopeAt(x, z) > 0.18 || Math.abs(h - p0.y) > 10) continue;
      if (!this.physics.freeSpot(x, z, 1.2)) continue;
      p.y = this.physics.groundAt(x, z, h + 0.5);
      if (needLos && !this.physics.lineOfSight(new THREE.Vector3(x, p.y + 1.6, z), this.player.center)) continue;
      return p;
    }
    // fallback: the road south of the castle gate
    return new THREE.Vector3(CASTLE.x + (Math.random() - 0.5) * 8, heightAt(CASTLE.x, CASTLE.z + CASTLE.hd + 20) + 0.2, CASTLE.z + CASTLE.hd + 20);
  }

  // A bot that cannot reach you steps out of a puff of smoke somewhere it can.
  relocateBot(bot) {
    const p = this.spawnPoint(bot.knight ? 8 : 14, bot.knight ? 16 : 26, true);
    this.vfx.burst({ pos: bot.center, count: 30, color: '#d8d0c0', color2: '#807870', speed: 3, size: 1.4, life: 0.8, additive: false });
    bot.pos.copy(p);
    bot.vel.set(0, 0, 0);
    this.vfx.burst({ pos: bot.center, count: 30, color: '#d8d0c0', color2: '#807870', speed: 3, size: 1.4, life: 0.8, additive: false });
  }

  nextWave() {
    this.wave++;
    const w = this.wave;
    const boss = w % 5 === 0;
    const tier = Math.min(2, Math.floor((w - 1) / 2));
    const total = boss ? 2 + Math.floor(w / 5) : Math.min(9, 1 + Math.ceil(w * 0.8));
    const knights = boss ? Math.floor(w / 5) : Math.max(1, Math.round(total * 0.45));
    if (boss) {
      const kit = [...KITS[2][Math.floor(Math.random() * 4)], ...KITS[2][Math.floor(Math.random() * 4)]];
      this.spawnBot({ pos: this.spawnPoint(), tier: 2 + Math.floor(w / 10), kit: [...new Set(kit)], boss: true });
      this.ui.feed(`<b style="color:#ff9a40">An Archmage marches on the castle!</b>`);
    }
    for (let i = 0; i < total - (boss ? 1 : 0); i++) {
      if (i < knights) this.spawnBot({ pos: this.spawnPoint(), tier, knight: true });
      else {
        const kitSet = KITS[tier];
        this.spawnBot({ pos: this.spawnPoint(), tier, kit: kitSet[Math.floor(Math.random() * kitSet.length)] });
      }
    }
    this.ui.feed(`<b>Wave ${w}</b>`);
  }

  spawnDummies() {
    for (const p of this.world.dummySpots) this.spawnDummyAt(p.clone());
  }

  spawnDummyAt(pos) {
    pos.y = this.physics.groundAt(pos.x, pos.z, pos.y + 1);
    const d = this.spawnBot({ pos, dummy: true });
    d.home = pos.clone();
    d.yaw = Math.random() * Math.PI * 2;
    return d;
  }

  // ---------- weapons ----------
  resetPickups() {
    for (const p of this.pickups) p.dispose();
    this.pickups = this.world.pickupSpots.map((s) => new Pickup(this.scene, { type: s.type, enchant: null }, s.pos));
  }

  nearestPickup() {
    let best = null, bd = 2.8;
    for (const p of this.pickups) {
      const d = Math.hypot(p.pos.x - this.player.pos.x, p.pos.z - this.player.pos.z);
      if (d < bd && Math.abs(p.pos.y - this.player.pos.y) < 2.5) { bd = d; best = p; }
    }
    return best;
  }

  takePickup() {
    const p = this.nearestPickup();
    if (!p || !this.player.alive) return;
    const old = this.player.weapon;
    this.player.setWeapon(p.weapon);
    p.dispose();
    this.pickups.splice(this.pickups.indexOf(p), 1);
    // drop what you held in its place
    const drop = new THREE.Vector3(this.player.pos.x, 0, this.player.pos.z);
    drop.y = this.physics.groundAt(drop.x, drop.z, this.player.pos.y + 0.5);
    this.pickups.push(new Pickup(this.scene, old, drop));
    this.audio.pickup();
    const d = WEAPONS[p.weapon.type];
    this.ui.feed(`You take the <b>${esc(d.name)}</b>${p.weapon.enchant ? ` (${esc(p.weapon.enchant.name)})` : ''}. Say <i>"enchant my ${esc(p.weapon.type)} with …"</i>`);
  }

  // ---------- enchanting ----------
  applyEnchant(en, source) {
    const p = this.player;
    if (p.mana < ENCHANT_COST) {
      this.ui.ptt('bad', `Enchanting needs ${ENCHANT_COST} mana`);
      this.audio.fizzle(p.handPos());
      return false;
    }
    p.mana -= ENCHANT_COST;
    p.setEnchant(en);
    const tip = p.tipPos();
    this.vfx.burst({ pos: tip, count: 24, color: en.colors[0], color2: en.colors[1], speed: 1.5, size: 0.12, life: 0.7 });
    this.vfx.flash(tip, en.colors[0], 5, 4, 0.4);
    this.audio.enchant(tip);
    this.ui.ptt('ok', `✦ <b>${esc(WEAPONS[p.weapon.type].name)}</b> is now <b>${esc(en.name)}</b>`);
    if (source) this.ui.enchantCard(en, source);
    return true;
  }

  async forgeEnchant(words, key) {
    if (this.enchants[key]) { this.applyEnchant(this.enchants[key], 'cache'); return; }
    this.weavingCount++;
    const t0 = performance.now();
    this.ui.ptt('weaving', `✧ The runesmith hears “${esc(words)}”…`);
    this.ui.weaving('#ffb040');
    this.player.weaveColor = new THREE.Color('#ffb040');
    this.audio.startHum();
    try {
      const res = await fetch('/api/enchant', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ incantation: words }) });
      const data = await res.json();
      if (!res.ok || !data.spell) throw new Error(data.error || 'enchant failed');
      const en = { ...normalizeEnchant(data.spell, words), createdAt: Date.now() };
      this.enchants[key] = en;
      this.newKeys.add('enchant:' + key);
      this.ui.toast(`✦ Enchantment written into your spellbook: <b>${esc(en.name)}</b>`);
      this.audio.pageTurn();
      if (data.source === 'fallback') this.ui.feed(`⚠ Claude unavailable: <i>${esc((data.error || '').slice(0, 120))}</i>`);
      if (this.state === 'playing' || this.state === 'paused') this.applyEnchant(en, data.source);
      void t0;
    } catch (err) {
      this.ui.ptt('bad', `The runes crack: ${esc(err.message)}`);
      this.audio.fizzle(this.player.handPos());
    } finally {
      this.weavingCount--;
      if (this.weavingCount === 0) { this.ui.weaving(null); this.player.weaveColor = null; this.audio.stopHum(); }
      setTimeout(() => { if (!this.pttHeld && this.weavingCount === 0) this.ui.pttIdle(); }, 3000);
    }
  }

  onBotDeath(bot) {
    if (bot.dummy) {
      this.respawns.push({ t: 2.5, pos: bot.home });
      return;
    }
    this.kills++;
    this.ui.feed(`☠ <b>${esc(bot.name)}</b> was defeated`);
  }

  onPlayerDeath(source) {
    this.state = 'dead';
    this.pttUp();
    setTimeout(() => {
      if (this.state !== 'dead') return;
      if (document.pointerLockElement) document.exitPointerLock();
      $('go-stats').innerHTML = `Slain by <b>${esc(source?.name || 'mysterious forces')}</b><br>Wave ${this.wave} · ${this.kills} foes defeated<br>${Object.keys(this.book).length} spells in your spellbook`;
      $('gameover').classList.remove('hidden');
    }, 1800);
  }

  // ---------- spells ----------
  castSlot(i) {
    const s = this.slots[i];
    if (!s) { this.ui.ptt('bad', 'Empty slot. Hold <b>V</b> and speak a spell to fill it.'); return; }
    this.castSpell(s, i);
  }

  castSpell(spell, slotIndex = -1) {
    const p = this.player;
    if (!p.alive) return false;
    if (!p.canAct()) { this.ui.ptt('bad', 'You cannot cast while stunned or frozen!'); return false; }
    const cd = p.cooldowns.get(spell.name);
    if (cd) { this.ui.ptt('bad', `<b>${esc(spell.name)}</b> is recharging (${cd.toFixed(1)}s)`); return false; }
    if (p.mana < spell.manaCost) {
      this.ui.ptt('bad', `Not enough mana for <b>${esc(spell.name)}</b> (${spell.manaCost})`);
      this.audio.fizzle(p.handPos());
      return false;
    }
    p.mana -= spell.manaCost;
    p.cooldowns.set(spell.name, spell.cooldown);
    if (slotIndex >= 0) this.slotUsed[slotIndex] = performance.now();
    this.player.castColor = new THREE.Color(spell.colors[0]);
    this.player.bookFlash = 0.8;
    this.spells.cast(p, spell);
    return true;
  }

  assignSlot(spell) {
    let i = this.slots.findIndex((s) => s && s.name === spell.name);
    if (i < 0) i = this.slots.findIndex((s) => !s);
    if (i < 0) {
      // replace the least recently used slot
      i = 0;
      for (let k = 1; k < SLOT_COUNT; k++) if (this.slotUsed[k] < this.slotUsed[i]) i = k;
    }
    this.slots[i] = spell;
    this.slotUsed[i] = performance.now();
    this.selected = i;
    return i;
  }

  pttDown() {
    if (this.pttHeld || this.state !== 'playing') return;
    if (!this.voice.supported) { this.ui.ptt('bad', 'No speech recognition here (use Chrome/Edge). Press <b>Enter</b> to type.'); return; }
    this.pttHeld = true;
    this.audio.silence();
    this.audio.blip(true);
    this.ui.ptt('live', '<i>listening…</i>');
    this.voice.start();
  }

  pttUp() {
    if (!this.pttHeld) return;
    this.pttHeld = false;
    this.audio.blip(false);
    this.voice.stop();
  }

  openTypebox() {
    this.typing = true;
    $('typebox').classList.remove('hidden');
    const inp = $('typein');
    inp.value = '';
    if (document.pointerLockElement) document.exitPointerLock();
    setTimeout(() => inp.focus(), 0);
  }

  closeTypebox(submit) {
    const text = $('typein').value.trim();
    $('typebox').classList.add('hidden');
    $('typein').blur();
    this.typing = false;
    this.keys = {};
    if (this.state === 'playing') this.renderer.domElement.requestPointerLock();
    if (submit && text) this.onSpoken(text);
  }

  toggleMap() {
    if (this.bookOpen) return;
    this.mapOpen = !this.mapOpen;
    $('bigmap').classList.toggle('hidden', !this.mapOpen);
    if (this.mapOpen) this.minimap.drawBig(this);
  }

  toggleBook() {
    if (this.state !== 'playing' && !this.bookOpen) return;
    if (this.mapOpen) this.toggleMap();
    this.bookOpen = !this.bookOpen;
    this.audio.pageTurn();
    $('book').classList.toggle('hidden', !this.bookOpen);
    if (this.bookOpen) {
      this.ui.renderBook();
      if (document.pointerLockElement) document.exitPointerLock();
    } else this.renderer.domElement.requestPointerLock();
  }

  async onSpoken(text) {
    const words = text.trim();
    const key = normalizeIncantation(words);
    if (!key) {
      this.ui.ptt('bad', 'No words heard. Hold <b>V</b> while you speak.');
      this.audio.fizzle(this.player.handPos());
      return;
    }
    if (ENCHANT_RE.test(words)) { this.forgeEnchant(words, key); return; }
    if (this.book[key]) {
      const sp = this.book[key];
      const i = this.assignSlot(sp);
      this.ui.ptt('ok', `✦ <b>${esc(sp.name)}</b>`);
      this.castSpell(sp, i);
      setTimeout(() => { if (!this.pttHeld && this.weavingCount === 0) this.ui.pttIdle(); }, 2500);
      return;
    }
    this.weavingCount++;
    const t0 = performance.now();
    this.ui.ptt('weaving', `✧ Weaving “${esc(words)}”…`);
    this.ui.weaving('#b45cff');
    this.player.weaveColor = new THREE.Color('#b45cff');
    this.audio.startHum();
    try {
      const res = await fetch('/api/spell', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ incantation: words }) });
      const data = await res.json();
      if (!res.ok || !data.spell) throw new Error(data.error || 'forge failed');
      const spell = { ...normalizeSpell(data.spell, words), createdAt: Date.now() };
      this.book[key] = spell;
      this.newKeys.add('spell:' + key);
      const i = this.assignSlot(spell);
      const count = Object.keys(this.book).length;
      this.player.writePage(spell, count);
      this.audio.pageTurn();
      this.ui.toast(`✦ Written into your spellbook: <b>${esc(spell.name)}</b> · page ${count}`);
      this.ui.card(spell, data.source, data.ms || performance.now() - t0);
      this.audio.forged();
      if (data.source === 'fallback') this.ui.feed(`⚠ Claude unavailable: <i>${esc((data.error || '').slice(0, 120))}</i>`);
      this.ui.ptt('ok', `✦ <b>${esc(spell.name)}</b> → slot ${i + 1}`);
      if (this.state === 'playing') this.castSpell(spell, i);
    } catch (err) {
      this.ui.ptt('bad', `The weave unravels: ${esc(err.message)}`);
      this.audio.fizzle(this.player.handPos());
    } finally {
      this.weavingCount--;
      if (this.weavingCount === 0) {
        this.ui.weaving(null);
        this.player.weaveColor = null;
        this.audio.stopHum();
      }
      setTimeout(() => { if (!this.pttHeld && this.weavingCount === 0) this.ui.pttIdle(); }, 3000);
    }
  }

  // ---------- loop ----------
  frame() {
    const now = performance.now();
    const dt = Math.min(0.05, (now - this.last) / 1000);
    this.last = now;
    this.time += dt;
    if (this.state === 'playing' || this.state === 'dead') this.update(dt);
    else if (this.state === 'menu') this.menuCamera(dt);
    if (this.state !== 'paused') {
      this.world.update(dt);
      for (const p of this.pickups) p.update(dt, this.vfx, this.camera.position);
      this.vfx.update(dt);
    }
    this.world.focus(this.state === 'menu' ? this.menuFocus : this.player.pos);
    if (this.state === 'playing' || this.state === 'dead') {
      this.minimap.drawMini(this);
      if (this.mapOpen && (this.frameN = (this.frameN || 0) + 1) % 10 === 0) this.minimap.drawBig(this);
    }
    this.composer.render();
  }

  menuCamera() {
    const t = this.time * 0.04 + 0.6;
    const cx = CASTLE.x, cz = CASTLE.z;
    this.camera.position.set(cx + Math.sin(t) * 75, 32 + Math.sin(t * 2) * 3, cz + Math.cos(t) * 75);
    this.camera.lookAt(cx, CASTLE.ground + 6, cz);
    this.menuFocus = new THREE.Vector3(cx, CASTLE.ground, cz);
  }

  update(dt) {
    this.player.update(dt, { keys: this.state === 'playing' && !this.typing ? this.keys : {} });
    for (const a of this.actors) if (a !== this.player) a.update(dt);
    for (const a of this.actors) if (a.removeMe) a.dispose();
    this.actors = this.actors.filter((a) => !a.removeMe);
    this.spells.update(dt);
    this.ui.update(dt);
    // hold to keep swinging
    if (this.mouseHeld && this.state === 'playing' && document.pointerLockElement) this.player.attack();
    const near = this.state === 'playing' ? this.nearestPickup() : null;
    this.ui.prompt(near ? `<kbd>E</kbd> Take <b>${esc(WEAPONS[near.weapon.type].name)}</b>${near.weapon.enchant ? ` · ${esc(near.weapon.enchant.name)}` : ''}` : null);

    if (this.mode === 'battle' && this.state === 'playing') {
      const enemies = this.actors.filter((a) => a.team === 'enemy').length;
      if (this.intermission > 0) {
        this.intermission -= dt;
        if (this.intermission <= 0) this.nextWave();
      } else if (enemies === 0) {
        this.intermission = 5;
        if (this.wave > 0) {
          this.ui.feed(`✦ <b>Wave ${this.wave} cleared!</b> You recover.`);
          this.player.heal(35);
          this.player.mana = this.player.maxMana;
        }
      }
    }
    if (this.mode === 'practice') {
      this.respawns = this.respawns.filter((r) => {
        r.t -= dt;
        if (r.t <= 0) { this.spawnDummyAt(r.pos); return false; }
        return true;
      });
    }
  }
}

window.game = new Game();
