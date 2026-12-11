import * as THREE from 'three';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';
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
import { normalizeSpell, normalizeIncantation } from './spell-schema.js';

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
    this.voice = new Voice({
      onInterim: (t) => this.ui.ptt('live', `🗣 ${esc(t) || '<i>listening…</i>'}`),
      onFinal: (t) => this.onSpoken(t),
      onError: (msg) => { this.ui.ptt('bad', esc(msg)); this.pttHeld = false; },
    });

    this.slots = new Array(SLOT_COUNT).fill(null);
    this.slotUsed = new Array(SLOT_COUNT).fill(0);
    this.selected = 0;
    this.book = {};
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
      for (const [k, spell] of Object.entries(b.spells || {})) this.book[k] = normalizeSpell(spell, spell.incantation);
      // pre-fill slots with the most recent spells
      Object.values(this.book).slice(-SLOT_COUNT).forEach((sp, i) => { this.slots[i] = sp; });
      $('status-line').innerHTML = `Spell forge: <code>claude -p --model ${esc(s.model)}</code> · ${Object.keys(this.book).length} spells in your spellbook`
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
      if (e.code === 'Tab') { e.preventDefault(); if (!e.repeat) this.toggleBook(); return; }
      this.keys[e.code] = true;
      if (this.state !== 'playing') return;
      if (e.code === 'KeyV' && !e.repeat) this.pttDown();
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
      if (e.button === 0) this.castSlot(this.selected);
      if (e.button === 3 || e.button === 4) { e.preventDefault(); this.pttDown(); }
    });
    document.addEventListener('mouseup', (e) => {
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
      if (!locked && this.state === 'playing' && !this.typing && !this.bookOpen) this.pause();
    });

    $('btn-battle').onclick = () => this.start('battle');
    $('btn-practice').onclick = () => this.start('practice');
    $('btn-resume').onclick = () => this.resume();
    $('btn-quit').onclick = () => this.toMenu();
    $('btn-retry').onclick = () => this.start(this.mode);
    $('btn-menu').onclick = () => this.toMenu();
    $('opt-tts').onchange = (e) => { this.audio.tts = e.target.checked; };
    $('opt-sens').oninput = (e) => { this.sens = +e.target.value; };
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
    this.player.reset();
    this.player.practiceImmortal = mode === 'practice';
    this.wave = 0; this.kills = 0; this.intermission = mode === 'battle' ? 3 : 0; this.respawns = [];
    if (mode === 'practice') this.spawnDummies();
    ['menu', 'pause', 'gameover', 'book'].forEach((id) => $(id).classList.add('hidden'));
    this.ui.show(true);
    this.ui.pttIdle();
    this.state = 'playing';
    this.renderer.domElement.requestPointerLock();
    this.ui.feed(mode === 'battle' ? 'Enemy wizards approach. Speak your first spell!' : 'Practice: try any spell on the dummies.');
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
    ['pause', 'gameover', 'book'].forEach((id) => $(id).classList.add('hidden'));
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

  spawnPoint(minDistFromPlayer = 22) {
    for (let i = 0; i < 30; i++) {
      const a = Math.random() * Math.PI * 2, r = 30 + Math.random() * 10;
      const p = new THREE.Vector3(Math.cos(a) * r, 0, Math.sin(a) * r);
      if (p.distanceTo(this.player.pos) < minDistFromPlayer) continue;
      let ok = true;
      for (const c of this.physics.colliders) if (this.physics.footprint(c, p.x, p.z).dist < 1.2 && c.y1 > 0.5) ok = false;
      if (ok) return p;
    }
    return new THREE.Vector3(0, 0, -30);
  }

  nextWave() {
    this.wave++;
    const boss = this.wave % 5 === 0;
    const tier = Math.min(2, Math.floor((this.wave - 1) / 2));
    const count = boss ? 1 + Math.floor(this.wave / 5) : Math.min(6, 1 + Math.floor(this.wave * 0.6));
    if (boss) {
      const kit = [...KITS[2][Math.floor(Math.random() * 4)], ...KITS[2][Math.floor(Math.random() * 4)]];
      this.spawnBot({ pos: this.spawnPoint(), tier: 2 + Math.floor(this.wave / 10), kit: [...new Set(kit)], boss: true });
      this.ui.feed(`<b style="color:#ff9a40">An Archmage has entered the arena!</b>`);
    }
    for (let i = 0; i < count - (boss ? 1 : 0); i++) {
      const kitSet = KITS[tier];
      this.spawnBot({ pos: this.spawnPoint(), tier, kit: kitSet[Math.floor(Math.random() * kitSet.length)] });
    }
    this.ui.feed(`<b>Wave ${this.wave}</b>`);
  }

  spawnDummies() {
    const spots = [[0, 0, 4], [-7, 0, 2], [7, 0, 2], [0, 0, -12]];
    for (const [x, y, z] of spots) this.spawnDummyAt(new THREE.Vector3(x, y, z));
  }

  spawnDummyAt(pos) {
    const d = this.spawnBot({ pos, dummy: true });
    d.home = pos.clone();
    return d;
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
      $('go-stats').innerHTML = `Slain by <b>${esc(source?.name || 'mysterious forces')}</b><br>Wave ${this.wave} · ${this.kills} wizards defeated<br>${Object.keys(this.book).length} spells in your spellbook`;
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
    this.player.staffColor.set(spell.colors[0]);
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

  toggleBook() {
    if (this.state !== 'playing' && !this.bookOpen) return;
    this.bookOpen = !this.bookOpen;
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
      const spell = normalizeSpell(data.spell, words);
      this.book[key] = spell;
      const i = this.assignSlot(spell);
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
      this.world.update(dt, this.time);
      this.vfx.update(dt);
    }
    this.composer.render();
  }

  menuCamera() {
    const t = this.time * 0.05;
    this.camera.position.set(Math.sin(t) * 34, 9 + Math.sin(t * 2) * 2, Math.cos(t) * 34);
    this.camera.lookAt(0, 2, 0);
  }

  update(dt) {
    this.player.update(dt, { keys: this.state === 'playing' && !this.typing ? this.keys : {} });
    for (const a of this.actors) if (a !== this.player) a.update(dt);
    for (const a of this.actors) if (a.removeMe) a.dispose();
    this.actors = this.actors.filter((a) => !a.removeMe);
    this.spells.update(dt);
    this.ui.update(dt);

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
